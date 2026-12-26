package com.example.kashyap_mobile

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Two things only the phone itself can do: keep the page with a QR code out of screenshots, screen recordings
 * and the recent apps list, and ask for the phone's own PIN, pattern or fingerprint. Neither tells the app what
 * was typed.
 */
class PhoneGuardChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private companion object { const val UNLOCK = 4410 }
    private var waiting: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "kashyap/guard").setMethodCallHandler { call, result ->
            when (call.method) {
                "hideScreen" -> {
                    if (call.arguments == true) activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
                "unlock" -> unlock(call.argument<String>("title"), call.argument<String>("text"), result)
                else -> result.notImplemented()
            }
        }
    }

    /** "none" where the phone has no lock: the server's own rule then stands alone. */
    @Suppress("DEPRECATION")
    private fun unlock(title: String?, text: String?, result: MethodChannel.Result) {
        val keyguard = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        val ask = if (keyguard.isDeviceSecure) keyguard.createConfirmDeviceCredentialIntent(title, text) else null
        if (ask == null) { result.success("none"); return }
        if (waiting != null) { result.success("no"); return }
        waiting = result
        try {
            activity.startActivityForResult(ask, UNLOCK)
        } catch (error: Exception) {
            waiting = null
            result.success("no")
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != UNLOCK) return false
        waiting?.success(if (resultCode == Activity.RESULT_OK) "yes" else "no")
        waiting = null
        return true
    }
}
