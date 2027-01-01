package com.example.kashyap_mobile

import android.app.Activity
import android.app.Dialog
import android.app.NotificationManager
import android.app.UiModeManager
import android.widget.FrameLayout
import android.widget.MediaController
import android.widget.VideoView
import java.io.File
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Base64
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.UUID

class MainActivity : FlutterActivity() {
    companion object {
        private const val SHARED_CARDS_DIR = "shared_cards"
        private const val MAX_SHARED_CARD_BYTES = 5 * 1024 * 1024
        private const val PHOTO_EDGE = 2560
        private const val MAX_PHOTO_BYTES = 5 * 1024 * 1024
        private val PNG_SIGNATURE = byteArrayOf(
            0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A
        )
    }

    private var pending: MethodChannel.Result? = null
    private var photoPick = false
    private var manyPhotos = false
    // Only photos the person just chose may be read, and each one only once.
    private val chosenPhotos = java.util.Collections.synchronizedSet(mutableSetOf<String>())
    private var saveBytes: ByteArray? = null
    private var saveTag: String? = null
    private var saveRequest: Int? = null
    private var nextSaveRequest = 4500
    private var profilePick = false
    private var reelPick = false
    private var reelDialog: Dialog? = null
    private var voice: VoiceAudio? = null
    private var familyBook: FamilyBookChannel? = null
    private var joinLink: JoinLinkChannel? = null
    private var phoneGuard: PhoneGuardChannel? = null

    private fun playReel(bytes: ByteArray, result: MethodChannel.Result) {
        if (bytes.isEmpty() || bytes.size > 20 * 1024 * 1024 || reelDialog != null) {
            result.error("VIDEO", "Cannot open reel", null)
            return
        }
        val file = try {
            File.createTempFile("reel-", ".mp4", cacheDir)
        } catch (_: Exception) {
            result.error("VIDEO", "Cannot open reel", null)
            return
        }
        try {
            file.writeBytes(bytes)
            val dialog = Dialog(this)
            val player = VideoView(this)
            val frame = FrameLayout(this)
            frame.addView(player, FrameLayout.LayoutParams(-1, -1, android.view.Gravity.CENTER))
            val controls = MediaController(this)
            player.setMediaController(controls)
            player.setOnPreparedListener { media ->
                media.setVolume(0f, 0f)
                player.start()
                if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
                    android.util.Log.i("BansawaliReel", "Native reel playback started")
                }
                controls.show()
            }
            player.setOnErrorListener { _, _, _ -> dialog.dismiss(); true }
            dialog.setContentView(frame)
            dialog.setOnDismissListener {
                player.stopPlayback()
                file.delete()
                reelDialog = null
            }
            reelDialog = dialog
            dialog.show()
            dialog.window?.setLayout(-1, -1)
            player.setVideoPath(file.absolutePath)
            result.success(null)
        } catch (_: Exception) {
            reelDialog?.dismiss()
            file.delete()
            result.error("VIDEO", "Cannot open reel", null)
        }
    }

    // Leaving the app while typing can leave Flutter with the old keyboard height:
    // its keyboard animation never ends, and it then drops every later inset change.
    // On the way back, hand it the insets the window really has now.
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val view = findViewById<FlutterView>(FLUTTER_VIEW_ID) ?: return
        val refresh = Runnable { view.rootWindowInsets?.let { view.onApplyWindowInsets(it) } }
        view.post(refresh)
        // Once more after a keyboard that was still closing has settled.
        view.postDelayed(refresh, 500)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        joinLink?.onNewIntent(intent)
    }

    override fun onStop() {
        voice?.onBackground()
        super.onStop()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        voice?.onPermissionResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        voice?.releaseAll()
        reelDialog?.dismiss()
        super.onDestroy()
    }
    private fun tryStartIntents(intents: List<Intent>): Boolean {
        for (intent in intents) {
            try {
                startActivity(intent)
                return true
            } catch (_: Exception) {
                // Continue to the next vendor-specific or standard settings intent.
            }
        }
        return false
    }

    private fun vendorToken(): String =
        "${Build.MANUFACTURER.orEmpty()} ${Build.BRAND.orEmpty()}".lowercase()

    private fun batteryIntents(): List<Intent> {
        val vendor = vendorToken()
        val appLabel = try {
            applicationInfo.loadLabel(packageManager).toString()
        } catch (_: Exception) {
            packageName
        }
        val intents = mutableListOf<Intent>()
        if (vendor.contains("xiaomi") || vendor.contains("redmi") || vendor.contains("poco")) {
            intents.add(Intent().apply {
                component = ComponentName(
                    "com.miui.powerkeeper",
                    "com.miui.powerkeeper.ui.HiddenAppsConfigActivity"
                )
                putExtra("package_name", packageName)
                putExtra("package_label", appLabel)
            })
        } else if (vendor.contains("samsung")) {
            intents.add(Intent().apply {
                component = ComponentName(
                    "com.samsung.android.lool",
                    "com.samsung.android.sm.battery.ui.BatteryActivity"
                )
            })
            intents.add(Intent().apply {
                component = ComponentName(
                    "com.samsung.android.lool",
                    "com.samsung.android.sm.ui.battery.BatteryActivity"
                )
            })
            intents.add(Intent().apply {
                component = ComponentName(
                    "com.samsung.android.sm",
                    "com.samsung.android.sm.battery.ui.BatteryActivity"
                )
            })
        } else if (vendor.contains("oneplus") || vendor.contains("oppo") || vendor.contains("realme")) {
            intents.add(Intent().apply {
                component = ComponentName(
                    "com.oplus.battery",
                    "com.oplus.powermanager.fuelgaue.PowerUsageModelActivity"
                )
            })
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            intents.add(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        }
        return intents
    }

    private fun autostartIntents(): List<Intent> {
        val vendor = vendorToken()
        val components = when {
            vendor.contains("xiaomi") || vendor.contains("redmi") || vendor.contains("poco") -> listOf(
                ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity")
            )
            vendor.contains("realme") || vendor.contains("oppo") -> listOf(
                ComponentName("com.oplus.safecenter", "com.oplus.safecenter.permission.startup.StartupAppListActivity"),
                ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
                ComponentName("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
                ComponentName("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity")
            )
            vendor.contains("vivo") || vendor.contains("iqoo") -> listOf(
                ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"),
                ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
                ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManagerActivity")
            )
            vendor.contains("oneplus") -> listOf(
                ComponentName("com.oneplus.security", "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity"),
                ComponentName("com.oplus.safecenter", "com.oplus.safecenter.permission.startup.StartupAppListActivity")
            )
            vendor.contains("huawei") || vendor.contains("honor") -> listOf(
                ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
                ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"),
                ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity")
            )
            else -> emptyList()
        }
        return components.map { component -> Intent().apply { this.component = component } }
    }

    private fun openAppSettingsIntent(): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.fromParts("package", packageName, null)
        }

    private fun hasPngSignature(bytes: ByteArray): Boolean {
        if (bytes.size < PNG_SIGNATURE.size) return false
        for (i in PNG_SIGNATURE.indices) {
            if (bytes[i] != PNG_SIGNATURE[i]) return false
        }
        return true
    }

    private fun handleShareImage(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        val text = call.argument<String>("text")?.trim().orEmpty()
        val chooserTitle = call.argument<String>("chooserTitle")?.trim().orEmpty()
        if (bytes == null || bytes.isEmpty() || bytes.size > MAX_SHARED_CARD_BYTES || !hasPngSignature(bytes)) {
            result.error("INVALID", "Share image must be a PNG up to 5 MB", null)
            return
        }
        if (call.argument<Boolean>("memoryOnly") == true) {
            val uri = MemorySharedPicture.publish(this, bytes)
            try {
                val clip = ClipData.newUri(contentResolver, null, uri)
                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "image/png"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = clip
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                if (send.resolveActivity(packageManager) == null) {
                    MemorySharedPicture.discard(uri)
                    result.error("NO_APP", "No app available to share", null)
                    return
                }
                startActivity(Intent.createChooser(send, chooserTitle.ifEmpty { null }).apply {
                    clipData = clip
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                })
                result.success(true)
            } catch (_: Exception) {
                MemorySharedPicture.discard(uri)
                result.error("SHARE_FAILED", "Could not open share sheet", null)
            }
            return
        }
        Thread {
            var cardFile: File? = null
            try {
                val dir = File(cacheDir, SHARED_CARDS_DIR)
                if (!dir.exists() && !dir.mkdirs()) {
                    throw IllegalStateException("Could not create shared_cards directory")
                }
                dir.listFiles()?.forEach { existing ->
                    if (existing.isFile) {
                        existing.delete()
                    }
                }
                val file = File(dir, "event-card-${UUID.randomUUID()}.png")
                cardFile = file
                file.writeBytes(bytes)
                val uri = FileProvider.getUriForFile(this, "$packageName.sharedcards", file)
                runOnUiThread {
                    if (isFinishing || isDestroyed) {
                        file.delete()
                        result.error("SHARE_FAILED", "Could not open share sheet", null)
                        return@runOnUiThread
                    }
                    try {
                        val clip = ClipData.newUri(contentResolver, null, uri)
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "image/png"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            if (text.isNotEmpty()) {
                                putExtra(Intent.EXTRA_TEXT, text)
                            }
                            clipData = clip
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        if (sendIntent.resolveActivity(packageManager) == null) {
                            file.delete()
                            result.error("NO_APP", "No app available to share", null)
                            return@runOnUiThread
                        }
                        val chooser = Intent.createChooser(sendIntent, chooserTitle.ifEmpty { null }).apply {
                            clipData = clip
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(chooser)
                        result.success(true)
                    } catch (_: ActivityNotFoundException) {
                        file.delete()
                        result.error("NO_APP", "No app available to share", null)
                    } catch (_: Exception) {
                        file.delete()
                        result.error("SHARE_FAILED", "Could not open share sheet", null)
                    }
                }
            } catch (_: Exception) {
                cardFile?.delete()
                runOnUiThread {
                    result.error("SHARE_FAILED", "Could not open share sheet", null)
                }
            }
        }.start()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val voiceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kashyap/voice")
        val voiceAudio = VoiceAudio(this, voiceChannel)
        voice = voiceAudio
        voiceChannel.setMethodCallHandler(voiceAudio::handle)
        familyBook = FamilyBookChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        joinLink = JoinLinkChannel(flutterEngine.dartExecutor.binaryMessenger, intent)
        phoneGuard = PhoneGuardChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kashyap/appearance")
            .setMethodCallHandler { call, result ->
                if (call.method != "setNightMode") {
                    result.notImplemented()
                } else {
                    // The look chosen in the app, kept by Android for the screen
                    // it draws before the app starts. Older phones follow the phone.
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        getSystemService(UiModeManager::class.java)?.setApplicationNightMode(
                            when (call.arguments as? String) {
                                "light" -> UiModeManager.MODE_NIGHT_NO
                                "dark" -> UiModeManager.MODE_NIGHT_YES
                                else -> UiModeManager.MODE_NIGHT_AUTO
                            }
                        )
                    }
                    result.success(null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kashyap/share").setMethodCallHandler { call, result ->
            when (call.method) {
                "shareImage" -> handleShareImage(call, result)
                "shareText" -> {
                    val text = call.argument<String>("text")?.trim().orEmpty()
                    val chooserTitle = call.argument<String>("chooserTitle")?.trim().orEmpty()
                    if (text.isEmpty()) {
                        result.error("INVALID", "Share text is empty", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, text)
                        }
                        if (sendIntent.resolveActivity(packageManager) == null) {
                            result.error("NO_APP", "No app available to share", null)
                            return@setMethodCallHandler
                        }
                        val chooser = Intent.createChooser(sendIntent, chooserTitle.ifEmpty { null })
                        startActivity(chooser)
                        result.success(true)
                    } catch (_: ActivityNotFoundException) {
                        result.error("NO_APP", "No app available to share", null)
                    } catch (_: Exception) {
                        result.error("SHARE_FAILED", "Could not open share sheet", null)
                    }
                }
                // An article's source, handed to the phone's own browser.
                "openWeb" -> {
                    val url = Uri.parse(call.argument<String>("url")?.trim().orEmpty())
                    if (url.scheme != "https" && url.scheme != "http") {
                        result.error("INVALID", "Not a web address", null)
                        return@setMethodCallHandler
                    }
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, url).addCategory(Intent.CATEGORY_BROWSABLE))
                        result.success(true)
                    } catch (_: Exception) {
                        result.error("NO_APP", "No app available to open it", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kashyap/dialer").setMethodCallHandler { call, result ->
            if (call.method == "dial") {
                val raw = call.argument<String>("number")?.trim().orEmpty()
                if (!Regex("^\\+?[0-9]{3,20}$").matches(raw)) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                try {
                    val dialIntent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$raw"))
                    if (dialIntent.resolveActivity(packageManager) == null) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    startActivity(dialIntent)
                    result.success(true)
                } catch (_: Exception) {
                    // Never log the phone number.
                    result.success(false)
                }
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kashyap/oem_battery").setMethodCallHandler { call, result ->
            when (call.method) {
                "getDeviceBrand" -> result.success(mapOf(
                    "manufacturer" to (Build.MANUFACTURER ?: ""),
                    "brand" to (Build.BRAND ?: "")
                ))
                "openBatterySettings" -> result.success(tryStartIntents(batteryIntents()))
                "openAutostartSettings" -> result.success(tryStartIntents(autostartIntents()))
                "noticesAllowed" -> result.success(
                    getSystemService(NotificationManager::class.java)?.areNotificationsEnabled())
                "openNoticeSettings" -> result.success(tryStartIntents(listOf(
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName),
                    openAppSettingsIntent())))
                "openAppSettings" -> result.success(tryStartIntents(listOf(openAppSettingsIntent())))
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kashyap/chat_attachments").setMethodCallHandler { call, result ->
            if (call.method == "playReel") {
                val bytes = call.arguments as? ByteArray
                if (bytes == null) result.error("VIDEO", "Invalid reel", null)
                else playReel(bytes, result)
            }
            else if (call.method == "stopReel") {
                reelDialog?.dismiss()
                result.success(null)
            }
            else if (call.method == "cancelSave") {
                val tag = call.argument<String>("saveTag")
                if (tag != null && tag == saveTag) {
                    saveBytes?.fill(0); saveBytes = null; saveTag = null
                    val saving = pending; pending = null
                    val closing = saveRequest; saveRequest = null
                    if (closing != null) finishActivity(closing)
                    saving?.success(null)
                }
                result.success(null)
            }
            else if (call.method == "save") {
                if (pending != null) { result.error("BUSY", "File dialog already open", null) }
                else {
                    try {
                        val encoded = call.argument<String>("dataBase64") ?: throw IllegalArgumentException()
                        if (encoded.length > 6990508) throw IllegalArgumentException()
                        val bytes = Base64.decode(encoded, Base64.DEFAULT)
                        if (bytes.size > 5 * 1024 * 1024) throw IllegalArgumentException()
                        saveBytes = bytes; saveTag = call.argument<String>("saveTag"); pending = result
                        val request = nextSaveRequest
                        nextSaveRequest = if (request >= 65000) 4500 else request + 1
                        saveRequest = request
                        startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = call.argument<String>("mimeType") ?: "application/octet-stream"
                            putExtra(Intent.EXTRA_TITLE, call.argument<String>("fileName") ?: "attachment")
                        }, request)
                    } catch (error: Exception) { pending = null; saveBytes = null; saveTag = null; saveRequest = null; result.error("SAVE", "Attachment save unavailable", null) }
                }
            }
            else if (call.method == "readPhoto") {
                val chosen = call.arguments as? String
                if (chosen == null || !chosenPhotos.remove(chosen)) result.error("FILE", "This photo could not be opened", null)
                else readPhoto(Uri.parse(chosen), result)
            }
            else if (call.method == "pickPhoto" || call.method == "pickPhotos") {
                if (pending != null) { result.error("BUSY", "Attachment picker already open", null) }
                else {
                    pending = result; photoPick = true; manyPhotos = call.method == "pickPhotos"
                    try {
                        startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                            if (manyPhotos) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                        }, 4402)
                    } catch (error: Exception) { pending = null; photoPick = false; manyPhotos = false; result.error("PICKER", "Photo picker unavailable", null) }
                }
            }
            else if (call.method != "pick" && call.method != "pickProfile" && call.method != "pickReel") { result.notImplemented() }
            else if (pending != null) { result.error("BUSY", "Attachment picker already open", null) }
            else {
                pending = result
                reelPick = call.method == "pickReel"
                profilePick = call.method == "pickProfile"
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = if (reelPick) "video/mp4" else "*/*"
                    if (!reelPick) putExtra(Intent.EXTRA_MIME_TYPES, if (profilePick) arrayOf("image/png", "image/jpeg", "image/webp") else arrayOf("image/png", "image/jpeg", "image/webp", "application/pdf"))
                }
                try { startActivityForResult(intent, 4402) }
                catch (error: Exception) { pending = null; result.error("PICKER", "Attachment picker unavailable", null) }
            }
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (familyBook?.onActivityResult(requestCode, resultCode, data) == true) return
        if (phoneGuard?.onActivityResult(requestCode, resultCode) == true) return
        // A cancelled save may answer after another picker has opened. Never consume its result.
        val saving = requestCode == saveRequest
        if (requestCode != 4402 && !saving) return
        if (saving) saveRequest = null
        val result = pending ?: return
        pending = null
        val photo = photoPick
        val many = manyPhotos
        photoPick = false
        manyPhotos = false
        if (photo && many) {
            val clip = data?.clipData
            val chosen = when {
                resultCode != Activity.RESULT_OK -> emptyList()
                clip != null -> (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri?.toString() }
                else -> listOfNotNull(data?.data?.toString())
            }.distinct()
            chosenPhotos.addAll(chosen)
            result.success(chosen)
            return
        }
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { saveBytes = null; saveTag = null; result.success(null); return }
        if (saving) {
            val bytes = saveBytes; saveBytes = null; saveTag = null
            Thread {
                try {
                    if (bytes == null) throw IllegalArgumentException()
                    contentResolver.openOutputStream(uri, "w")?.use { it.write(bytes) } ?: throw IllegalArgumentException()
                    runOnUiThread { result.success(true) }
                } catch (error: Exception) { runOnUiThread { result.error("SAVE", "Attachment could not be saved", null) } }
            }.start()
            return
        }
        if (photo) {
            readPhoto(uri, result)
            return
        }
        val profile = profilePick
        val reel = reelPick
        Thread {
            try {
                val mime = contentResolver.getType(uri)
                if (mime !in (if (reel) listOf("video/mp4") else if (profile) listOf("image/png", "image/jpeg", "image/webp") else listOf("image/png", "image/jpeg", "image/webp", "application/pdf"))) throw IllegalArgumentException("Unsupported file format")
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val output = ByteArrayOutputStream()
                    val chunk = ByteArray(8192)
                    while (true) {
                        val count = input.read(chunk)
                        if (count < 0) break
                        if (output.size() + count > (if (reel) 20 else if (profile) 10 else 5) * 1024 * 1024) throw IllegalArgumentException("Image or attachment exceeds size limit")
                        output.write(chunk, 0, count)
                    }
                    output.toByteArray()
                } ?: throw IllegalArgumentException("Attachment unavailable")
                runOnUiThread { if (reel) result.success(bytes)
                    else result.success(mapOf("mimeType" to mime, "dataBase64" to Base64.encodeToString(bytes, Base64.NO_WRAP))) }
            } catch (error: Exception) { runOnUiThread { result.error("FILE", if (reel) "Choose an MP4 up to 20 MiB" else if (profile) "Choose a JPEG, PNG or WebP up to 10 MB" else "Choose a PNG, JPEG, WebP or PDF up to 5 MB", null) } }
        }.start()
    }

    private fun readPhoto(uri: Uri, result: MethodChannel.Result) {
        Thread {
            try {
                val encoded = Base64.encodeToString(smallerPhoto(uri), Base64.NO_WRAP)
                runOnUiThread { result.success(mapOf("mimeType" to "image/jpeg", "dataBase64" to encoded)) }
            } catch (error: Throwable) { runOnUiThread { result.error("FILE", "This photo could not be opened", null) } }
        }.start()
    }

    /** Phone photos are often far over the upload limit, so send an upright, smaller JPEG. */
    private fun smallerPhoto(uri: Uri): ByteArray {
        val source = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val longest = maxOf(info.size.width, info.size.height)
                if (longest > PHOTO_EDGE) {
                    val scale = PHOTO_EDGE.toDouble() / longest
                    decoder.setTargetSize(
                        maxOf(1, (info.size.width * scale).toInt()),
                        maxOf(1, (info.size.height * scale).toInt())
                    )
                }
            }
        } else olderPhoneBitmap(uri)
        // JPEG has no transparency: put see-through pictures on white.
        val flat = Bitmap.createBitmap(source.width, source.height, Bitmap.Config.ARGB_8888)
        Canvas(flat).apply { drawColor(Color.WHITE); drawBitmap(source, 0f, 0f, null) }
        source.recycle()
        try {
            for (quality in intArrayOf(88, 75, 60)) {
                val output = ByteArrayOutputStream()
                if (flat.compress(Bitmap.CompressFormat.JPEG, quality, output) && output.size() in 1..MAX_PHOTO_BYTES) {
                    return output.toByteArray()
                }
            }
        } finally { flat.recycle() }
        throw IllegalArgumentException("Photo is too large")
    }

    private fun olderPhoneBitmap(uri: Uri): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > PHOTO_EDGE) sample *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        val decoded = contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
            ?: throw IllegalArgumentException("Photo unavailable")
        val turn = contentResolver.openInputStream(uri)?.use {
            when (ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                else -> 0f
            }
        } ?: 0f
        if (turn == 0f) return decoded
        return Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, Matrix().apply { postRotate(turn) }, true)
    }
}
