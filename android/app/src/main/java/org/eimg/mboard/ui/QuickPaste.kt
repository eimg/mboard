package org.eimg.mboard.ui

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.SystemClock
import org.eimg.mboard.engine.isWellFormedUtf16
import java.net.IDN
import java.net.URI

/** Use supplied text even alongside a URI. Never open a provider or parse HTML. */
internal fun ClipData.keyboardText(limit: Int): String? {
    if (itemCount != 1) return null
    val item = getItemAt(0)
    if (item.intent != null) return null
    val raw = item.text ?: item.uri?.toString() ?: return null
    if (raw.length !in 1..limit) return null
    val text = raw.toString()
    if (text.isBlank() || '\u0000' in text || !text.isWellFormedUtf16()) return null
    if (item.text == null && !isWebLink(text)) return null
    return text
}

private fun isWebLink(text: String): Boolean = runCatching {
    val link = URI(text)
    if (!link.scheme.equals("https", true) && !link.scheme.equals("http", true)) return false
    if (!link.host.isNullOrEmpty()) return true
    // URI only recognizes ASCII domain names. Validate an international host without rewriting the paste.
    val authority = link.rawAuthority ?: return false
    val host = authority.substringBefore(':')
    if (host.none { it.code > 127 }) return false
    val ascii = IDN.toASCII(host, IDN.USE_STD3_ASCII_RULES)
    URI("https://" + ascii + authority.removePrefix(host)).host != null
}.getOrDefault(false)

/** Keep only the copy time. Listen for metadata changes only while an eligible editor is visible. */
internal class QuickPaste(private val context: Context, private val main: Handler, private val redraw: () -> Unit) {
    private val clipboard by lazy { context.getSystemService(ClipboardManager::class.java) }
    private var watching = false
    private var visibleSince = 0L
    private var previewUntil = 0L
    private val endPreview = Runnable { redraw() }

    // Only reuse text already captured by history during this visible input session.
    fun preview(history: RecentClips): String? {
        val stamp = offer ?: return null
        if (SystemClock.elapsedRealtime() >= previewUntil || System.currentTimeMillis() - stamp !in 0 until PREVIEW) return null
        return history.snapshot().firstOrNull()?.takeIf { it.copiedAt == stamp }?.text
    }

    private var dismissed: Long? = null
    var offer: Long? = null
        private set

    private val changed = ClipboardManager.OnPrimaryClipChangedListener {
        if (watching) {
            val previous = offer
            refresh()
            // Android can notify again after classification. Keep the fallback hint for the same copy.
            if (offer != previous) redraw()
        }
    }
    private val expire = Runnable {
        offer = null
        redraw()
    }

    fun watch(enabled: Boolean) {
        main.removeCallbacks(expire)
        main.removeCallbacks(endPreview)
        offer = null
        visibleSince = System.currentTimeMillis()
        if (watching != enabled) {
            watching = enabled
            // A managed device may deny clipboard access.
            try {
                if (enabled) clipboard.addPrimaryClipChangedListener(changed)
                else clipboard.removePrimaryClipChangedListener(changed)
            } catch (_: SecurityException) {
                watching = false
                return
            }
        }
        if (enabled) refresh()
    }

    private fun refresh() {
        val now = System.currentTimeMillis()
        val stamp = runCatching { recentText(clipboard.primaryClipDescription, now) }.getOrNull()
            ?.takeUnless { it == dismissed }
        // A classification callback for the same clip must never extend a deadline.
        if (stamp == offer) return
        main.removeCallbacks(expire)
        main.removeCallbacks(endPreview)
        previewUntil = 0L
        offer = stamp
        if (stamp == null) return
        val age = now - stamp
        if (stamp > visibleSince && age < PREVIEW) {
            previewUntil = SystemClock.elapsedRealtime() + (PREVIEW - age)
            main.postDelayed(endPreview, PREVIEW - age)
        }
        main.postDelayed(expire, LIFETIME - age)
    }

    fun dismiss() {
        dismissed = offer ?: return
        main.removeCallbacks(expire)
        main.removeCallbacks(endPreview)
        offer = null
    }

    /** Recheck the description on the actual returned clip to reject a replacement mid-tap. */
    fun take(timestamp: Long): String? {
        if (!watching || offer != timestamp) return null
        dismiss()
        return runCatching {
            if (recentText(clipboard.primaryClipDescription) != timestamp) return null
            val clip = clipboard.primaryClip ?: return null
            if (recentText(clip.description) != timestamp) return null
            clip.keyboardText(16_384)
        }.getOrNull()
    }

    companion object {
        private const val PREVIEW = 10_000L
        const val LIFETIME = 60_000L

        fun recentText(description: ClipDescription?, now: Long = System.currentTimeMillis(),
            lifetime: Long = LIFETIME): Long? {
            // A URI list may contain a web link or a caption. Inspect the item only on tap or for history.
            if (description == null || !description.hasMimeType("text/*") ||
                description.hasMimeType(ClipDescription.MIMETYPE_TEXT_INTENT) ||
                description.extras?.getBoolean(ClipDescription.EXTRA_IS_SENSITIVE) == true) return null
            return description.timestamp.takeIf { it > 0 && now - it in 0 until lifetime }
        }
    }
}
