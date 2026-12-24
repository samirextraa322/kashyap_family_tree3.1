package com.example.kashyap_mobile

import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Hands the invitation link the app was opened with to Dart, once. The link is a secret: it is never logged. */
class JoinLinkChannel(messenger: BinaryMessenger, start: Intent?) {
    private val channel = MethodChannel(messenger, "kashyap/join")
    private var waiting: String? = linkIn(start)

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "takeLink") {
                result.success(waiting)
                waiting = null
            } else {
                result.notImplemented()
            }
        }
    }

    /** A link tapped while the app is already open. */
    fun onNewIntent(intent: Intent) {
        linkIn(intent)?.let { channel.invokeMethod("link", it) }
    }

    private fun linkIn(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        // Reopened from the recent apps list: that link was already handed over.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        val link = intent.dataString ?: return null
        intent.data = null
        return link
    }
}
