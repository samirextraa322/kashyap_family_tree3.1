package com.example.kashyap_mobile

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Voice messages (channel "kashyap/voice"): records AAC in an .m4a and plays one clip at a time.
 * Every call, listener and focus change runs on the main thread, so no locking is needed; clips
 * are at most 2 MB. Audio only touches the app cache for as long as it is recorded or played.
 */
class VoiceAudio(private val activity: Activity, private val channel: MethodChannel) {
    companion object {
        private const val PERMISSION_REQUEST = 4410
        private const val PREFIX = "voice-"
        private const val MAX_BYTES = 2 * 1024 * 1024
        private const val MAX_MILLIS = 300_000
    }

    private val audio = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var recorder: MediaRecorder? = null
    private var recording: File? = null
    private var startedAt = 0L
    private var player: MediaPlayer? = null
    private var playing: File? = null
    private var waiting: MethodChannel.Result? = null
    private var focusRequest: AudioFocusRequest? = null

    // A call or another app taking the sound ends recording (kept for the person to send) and pauses playing.
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
            if (recorder != null) {
                channel.invokeMethod("recordingStopped", finishRecording())
            } else if (player?.isPlaying == true) {
                player?.pause()
                channel.invokeMethod("playbackPaused", null)
            }
        }
    }

    init {
        sweep() // Left over only if the app was killed while recording or playing.
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(result)
            "stop" -> result.success(finishRecording())
            "cancel" -> { cancelRecording(); result.success(null) }
            "play" -> {
                val bytes = call.arguments as? ByteArray
                result.success(bytes != null && bytes.isNotEmpty() && bytes.size <= MAX_BYTES && play(bytes))
            }
            "pause" -> { if (player?.isPlaying == true) player?.pause(); result.success(null) }
            "resume" -> result.success(resume())
            "stopPlayback" -> { stopPlayback(); result.success(null) }
            "position" -> {
                val current = player
                result.success(
                    if (current == null) null
                    else mapOf("position" to current.currentPosition, "duration" to current.duration)
                )
            }
            "openSettings" -> result.success(openSettings())
            "releaseAll" -> { releaseAll(); result.success(null) }
            else -> result.notImplemented()
        }
    }

    private fun start(result: MethodChannel.Result) {
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            result.success(beginRecording())
            return
        }
        if (waiting != null) {
            result.success("failed")
            return
        }
        waiting = result
        activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION_REQUEST)
    }

    fun onPermissionResult(requestCode: Int, grants: IntArray) {
        if (requestCode != PERMISSION_REQUEST) return
        val result = waiting ?: return
        waiting = null
        result.success(
            if (grants.isNotEmpty() && grants[0] == PackageManager.PERMISSION_GRANTED) beginRecording() else "denied"
        )
    }

    private fun beginRecording(): String {
        if (recorder != null) return "recording"
        if (audio.mode == AudioManager.MODE_IN_CALL || audio.mode == AudioManager.MODE_IN_COMMUNICATION) return "failed"
        stopPlayback()
        return try {
            val file = File.createTempFile(PREFIX, ".m4a", activity.cacheDir)
            recording = file
            @Suppress("DEPRECATION")
            val next = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(activity) else MediaRecorder()
            recorder = next
            next.setAudioSource(MediaRecorder.AudioSource.MIC)
            next.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            next.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            next.setAudioChannels(1)
            next.setAudioSamplingRate(16000)
            next.setAudioEncodingBitRate(32000)
            // The app stops at five minutes; these are the backstops.
            next.setMaxDuration(MAX_MILLIS + 1000)
            next.setMaxFileSize(MAX_BYTES.toLong())
            next.setOutputFile(file.absolutePath)
            next.setOnInfoListener { _, what, _ ->
                if (what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED ||
                    what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_FILESIZE_REACHED
                ) {
                    channel.invokeMethod("recordingStopped", finishRecording())
                }
            }
            next.setOnErrorListener { _, _, _ ->
                cancelRecording()
                channel.invokeMethod("recordingStopped", null)
            }
            takeFocus(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
            next.prepare()
            next.start()
            startedAt = SystemClock.elapsedRealtime()
            "recording"
        } catch (_: Exception) {
            cancelRecording()
            "failed"
        }
    }

    /** The bytes and length of what was recorded, or null. The file is deleted either way. */
    private fun finishRecording(): Map<String, Any>? {
        val active = recorder ?: return null
        val file = recording
        recorder = null
        recording = null
        val millis = (SystemClock.elapsedRealtime() - startedAt).coerceAtMost(MAX_MILLIS.toLong()).toInt()
        return try {
            active.stop() // Throws when nothing was captured.
            val bytes = file?.readBytes()
            if (bytes == null || bytes.isEmpty() || bytes.size > MAX_BYTES) null
            else mapOf("bytes" to bytes, "durationMs" to millis)
        } catch (_: Exception) {
            null
        } finally {
            active.release()
            file?.delete()
            dropFocus()
        }
    }

    private fun cancelRecording() {
        val active = recorder
        recorder = null
        if (active != null) {
            try {
                active.stop()
            } catch (_: Exception) {
            }
            active.release()
            dropFocus()
        }
        recording?.delete()
        recording = null
    }

    private fun play(bytes: ByteArray): Boolean {
        if (recorder != null) return false
        stopPlayback()
        return try {
            val file = File.createTempFile(PREFIX, ".m4a", activity.cacheDir)
            playing = file
            file.writeBytes(bytes)
            val next = MediaPlayer()
            player = next
            next.setAudioAttributes(speech())
            next.setOnCompletionListener {
                stopPlayback()
                channel.invokeMethod("playbackDone", null)
            }
            next.setOnErrorListener { _, _, _ ->
                stopPlayback()
                channel.invokeMethod("playbackFailed", null)
                true
            }
            next.setDataSource(file.absolutePath)
            next.prepare()
            if (!takeFocus(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)) {
                stopPlayback()
                false
            } else {
                next.start()
                true
            }
        } catch (_: Exception) {
            stopPlayback()
            false
        }
    }

    private fun resume(): Boolean {
        val current = player ?: return false
        if (!takeFocus(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)) return false
        current.start()
        return true
    }

    private fun stopPlayback() {
        val current = player
        player = null
        if (current != null) {
            current.release()
            dropFocus()
        }
        playing?.delete()
        playing = null
    }

    private fun speech(): AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private fun takeFocus(gain: Int): Boolean {
        dropFocus()
        val answer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(gain)
                .setAudioAttributes(speech())
                .setOnAudioFocusChangeListener(focusListener)
                .build()
            focusRequest = request
            audio.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, gain)
        }
        return answer == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun dropFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { audio.abandonAudioFocusRequest(it) }
            focusRequest = null
        } else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(focusListener)
        }
    }

    private fun openSettings(): Boolean = try {
        activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.fromParts("package", activity.packageName, null)
        })
        true
    } catch (_: Exception) {
        false
    }

    /** The app went to the background: keep what was recorded, stop playing. */
    fun onBackground() {
        if (recorder != null) channel.invokeMethod("recordingStopped", finishRecording())
        if (player != null) {
            stopPlayback()
            channel.invokeMethod("playbackStopped", null)
        }
    }

    fun releaseAll() {
        cancelRecording()
        stopPlayback()
        sweep()
    }

    private fun sweep() {
        activity.cacheDir.listFiles()?.forEach { if (it.isFile && it.name.startsWith(PREFIX)) it.delete() }
    }
}
