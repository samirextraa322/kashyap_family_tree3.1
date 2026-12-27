package com.example.kashyap_mobile

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.FileNotFoundException
import java.util.UUID

/** A capability picture is streamed from RAM, never written to the cache or gallery. */
class MemorySharedPicture : ContentProvider() {
    companion object {
        private val lock = Any()
        private var current: Pair<Uri, ByteArray>? = null
        private val expiry = Handler(Looper.getMainLooper())

        fun publish(context: Context, bytes: ByteArray): Uri {
            val uri = Uri.parse("content://${context.packageName}.memorycards/${UUID.randomUUID()}")
            synchronized(lock) { current = uri to bytes }
            // Bound the lifetime even if the user leaves the chooser open.
            expiry.postDelayed({ discard(uri) }, 5 * 60 * 1000L)
            return uri
        }

        fun discard(uri: Uri) {
            synchronized(lock) { if (current?.first == uri) current = null }
        }

        private fun bytes(uri: Uri): ByteArray = synchronized(lock) {
            current?.takeIf { it.first == uri }?.second
                ?: throw FileNotFoundException("Picture unavailable")
        }
    }

    override fun onCreate() = true
    override fun getType(uri: Uri) = "image/png"
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?): Cursor {
        val size = bytes(uri).size
        val columns = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return MatrixCursor(columns).apply {
            addRow(columns.map<String, Any?> { when (it) {
                OpenableColumns.DISPLAY_NAME -> "bansaj.png"
                OpenableColumns.SIZE -> size
                else -> null
            } }.toTypedArray())
        }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("Read only")
        val data = bytes(uri)
        val pipe = ParcelFileDescriptor.createPipe()
        Thread {
            try {
                ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]).use { it.write(data) }
            } catch (_: Exception) { /* The receiver may close without reading. */ }
        }.start()
        return pipe[0]
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
}
