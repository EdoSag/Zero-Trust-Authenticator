package dev.sagron.zerotrustauthenticator

import android.content.Intent
import android.os.Bundle
import dev.sagron.zt_keyboard_pick.ZtKeyboardPick

/**
 * The app as opened from the launcher, from a link, from the home screen
 * widget or the Quick Settings tile, or by ZT Keyboard's code chip (Core's
 * zt_keyboard_pick, [ZtKeyboardPick]).
 */
class MainActivity : CodeActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Not when Android rebuilds the screen from its saved state: the
        // scanner was asked for once, not every time.
        if (savedInstanceState == null) startAction = startActionOf(intent)
        super.onCreate(savedInstanceState)
    }

    /** The widget's scan button or the shortcut, with the app already open. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        startActionOf(intent)?.let { startAction = it }
    }

    private fun startActionOf(intent: Intent?): String? {
        if (intent == null || intent.action != ACTION_SCAN) return null
        // Reopened from the recent apps list: that is not a new request.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        return "scan"
    }

    /**
     * ZT Keyboard's code chip, or any `PICK_TEXT` (a code is the only text
     * this app hands out, so the keyboard's general "Insert from ZT apps"
     * key gets the same picker). Only another Zero-Trust app, signed with
     * this app's key, may ask ([ZtKeyboardPick.onCreate] checks it with the
     * core's `ZtSameSigner`); anyone else is answered nothing and the screen
     * closes before anything is shown.
     */
    override fun takeCodeRequest(): Map<String, String?>? {
        if (!ZtKeyboardPick.onCreate(this)) return null
        val request = ZtKeyboardPick.request(this) ?: return null
        return mapOf(
            "source" to "keyboard",
            "package" to request["forPackage"] as String?,
            "domain" to request["forDomain"] as String?,
            "appLabel" to request["forAppLabel"] as String?,
        )
    }

    /** The code and when it stops working; nothing else goes back. */
    override fun deliver(code: String?, validUntil: Long?) {
        ZtKeyboardPick.answer(this, code, validUntil?.let { mapOf("validUntil" to it) })
    }

    companion object {
        /** Opens the QR scanner (after unlocking). Harmless from anyone. */
        const val ACTION_SCAN = "dev.sagron.zerotrustauthenticator.action.SCAN"
    }
}
