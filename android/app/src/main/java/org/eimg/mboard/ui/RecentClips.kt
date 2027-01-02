package org.eimg.mboard.ui

import android.app.KeyguardManager
import android.content.ClipboardManager
import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.SystemClock

/** Owned by the IME on its main thread. Never import the clipboard on startup, enable or field entry. */
internal class RecentClips(private val context: Context, private val main: Handler,
    private val prefs: Prefs, private val changed: () -> Unit) {
    class Clip(val text: String, val expires: Long, val copiedAt: Long)

    private val clipboard by lazy { context.getSystemService(ClipboardManager::class.java) }
    private val keyguard by lazy { context.getSystemService(KeyguardManager::class.java) }
    private val clips = mutableListOf<Clip>()
    private var listening = false
    private var restricted = false
    private var lastCopy = 0L
    private val expiry = Runnable { prune() }
    private val listener = ClipboardManager.OnPrimaryClipChangedListener { capture() }
    private val preference = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == null || key == Prefs.HISTORY) update()
    }

    fun start() {
        prefs.data.registerOnSharedPreferenceChangeListener(preference)
        update()
    }

    fun restrict(value: Boolean) {
        restricted = value
        update()
    }

    fun stop() {
        prefs.data.unregisterOnSharedPreferenceChangeListener(preference)
        listen(false)
        main.removeCallbacks(expiry)
        clips.clear()
    }

    private fun update() {
        listen(prefs.clipboardHistory && !restricted)
        if (!prefs.clipboardHistory && clips.isNotEmpty()) {
            clips.clear()
            publish()
        } else prune()
    }

    private fun listen(enable: Boolean) {
        if (listening == enable) return
        listening = false
        try {
            if (enable) {
                // Ignore delayed notifications for copies made before listening or in a private field.
                lastCopy = System.currentTimeMillis()
                clipboard.addPrimaryClipChangedListener(listener)
                listening = true
            } else clipboard.removePrimaryClipChangedListener(listener)
        } catch (_: SecurityException) {
            // Clipboard access may be restricted by device policy.
        }
    }

    private fun capture() {
        if (!listening || !prefs.clipboardHistory) return
        val clip = runCatching {
            if (keyguard.isDeviceLocked) {
                // Ignore a repeat notification after unlock without reading the locked clipboard.
                lastCopy = System.currentTimeMillis()
                return
            }
            val stamp = QuickPaste.recentText(clipboard.primaryClipDescription, lifetime = LIFETIME) ?: return
            // Android may notify again after classifying the same copy, even after Delete.
            if (stamp <= lastCopy) return
            lastCopy = stamp
            val data = clipboard.primaryClip ?: return
            if (QuickPaste.recentText(data.description, lifetime = LIFETIME) != stamp) return
            val text = data.keyboardText(4096) ?: return
            val age = System.currentTimeMillis() - stamp
            if (age !in 0 until LIFETIME) return
            Clip(text, SystemClock.elapsedRealtime() + LIFETIME - age, stamp)
        }.getOrNull() ?: return
        clips.removeAll { it.text == clip.text || it.expires <= SystemClock.elapsedRealtime() }
        clips.add(0, clip)
        if (clips.size > 10) clips.removeAt(clips.lastIndex)
        publish()
    }

    fun snapshot(): List<Clip> = if (prefs.clipboardHistory)
        clips.filter { it.expires > SystemClock.elapsedRealtime() } else emptyList()

    fun remove(text: String) {
        if (clips.removeAll { it.text == text }) publish()
    }

    fun remove(clip: Clip) {
        if (clips.removeAll { it === clip }) publish()
    }

    private fun prune() {
        if (clips.removeAll { it.expires <= SystemClock.elapsedRealtime() }) publish()
    }

    private fun publish() {
        main.removeCallbacks(expiry)
        clips.minOfOrNull { it.expires }?.let { main.postDelayed(expiry, it - SystemClock.elapsedRealtime()) }
        changed()
    }

    private companion object { const val LIFETIME = 3_600_000L }
}
