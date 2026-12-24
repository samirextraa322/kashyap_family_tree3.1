package com.example.kashyap_mobile

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

/**
 * The family book's file: a private cache place that Dart writes, then the
 * system "create document" window or the share sheet. The pages themselves are
 * drawn and written by Dart.
 */
class FamilyBookChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private companion object {
        const val SAVE_REQUEST = 4410
    }

    // Under shared_cards so the existing FileProvider paths cover it.
    private val dir = File(activity.cacheDir, "shared_cards/book")
    private var pending: MethodChannel.Result? = null
    private var pendingFile: File? = null

    init {
        MethodChannel(messenger, "kashyap/family_book").setMethodCallHandler { call, result ->
            when (call.method) {
                "newFile" -> newFile(result)
                "discard" -> {
                    ownFile(call.argument<String>("path"))?.delete()
                    result.success(null)
                }
                "save" -> save(
                    ownFile(call.argument<String>("path")),
                    call.argument<String>("fileName") ?: "family-book.pdf",
                    result
                )
                "share" -> share(
                    ownFile(call.argument<String>("path")),
                    call.argument<String>("chooserTitle"),
                    result
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun newFile(result: MethodChannel.Result) {
        try {
            if (!dir.exists() && !dir.mkdirs()) throw IllegalStateException()
            dir.listFiles()?.forEach { if (it.isFile && it != pendingFile) it.delete() }
            result.success(File(dir, "family-book-${UUID.randomUUID()}.pdf").absolutePath)
        } catch (_: Exception) {
            result.error("BOOK", "Could not make the book", null)
        }
    }

    /** Only a finished book in our own cache folder may be saved or shared. */
    private fun ownFile(path: String?): File? {
        if (path == null) return null
        return try {
            val file = File(path).canonicalFile
            if (file.parentFile == dir.canonicalFile) file else null
        } catch (_: Exception) {
            null
        }
    }

    private fun save(file: File?, fileName: String, result: MethodChannel.Result) {
        if (file == null || !file.isFile) {
            result.error("BOOK", "Could not save the book", null)
            return
        }
        if (pending != null) {
            result.error("BUSY", "File dialog already open", null)
            return
        }
        pending = result
        pendingFile = file
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/pdf"
                putExtra(Intent.EXTRA_TITLE, fileName)
            }, SAVE_REQUEST)
        } catch (_: Exception) {
            pending = null
            pendingFile = null
            result.error("BOOK", "Could not save the book", null)
        }
    }

    private fun share(file: File?, chooserTitle: String?, result: MethodChannel.Result) {
        if (file == null || !file.isFile) {
            result.error("BOOK", "Could not share the book", null)
            return
        }
        try {
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.sharedcards", file)
            val clip = ClipData.newUri(activity.contentResolver, null, uri)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "application/pdf"
                putExtra(Intent.EXTRA_STREAM, uri)
                clipData = clip
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            // The chooser always opens, so no package query is needed for PDF.
            activity.startActivity(Intent.createChooser(send, chooserTitle).apply {
                clipData = clip
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.error("NO_APP", "No app available to share", null)
        } catch (_: Exception) {
            result.error("BOOK", "Could not share the book", null)
        }
    }

    /** True when the result was for the book's save window. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != SAVE_REQUEST) return false
        val result = pending
        val file = pendingFile
        pending = null
        pendingFile = null
        val uri = data?.data
        if (result == null) {
            // The activity was recreated while the window was open.
            return true
        }
        if (resultCode != Activity.RESULT_OK || uri == null || file == null) {
            file?.delete()
            result.success(false)
            return true
        }
        Thread {
            try {
                val output = activity.contentResolver.openOutputStream(uri, "w")
                    ?: throw IllegalStateException()
                output.use { out -> file.inputStream().use { it.copyTo(out) } }
                activity.runOnUiThread { result.success(true) }
            } catch (_: Exception) {
                activity.runOnUiThread { result.error("BOOK", "Could not save the book", null) }
            } finally {
                file.delete()
            }
        }.start()
        return true
    }
}
