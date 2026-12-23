package org.eimg.mboard.engine

internal interface Editor {
    fun mark(value: String): Boolean
    fun finish()
    fun commit(value: String)
    fun delete()
}

/** Own only the active marked syllable. Never replay an uncertain write. */
internal class Session(private val editor: Editor) {
    private var text = ""
    // Only the composing span contains the separator. The spelling stays
    // unchanged when a base arrives or Backspace restores the pending vowel.
    private var monAfterE = false
    private val markedText get() = if (monAfterE && text.startsWith('ေ')) "\u200C$text" else text
    var regional: RegionalLanguage? = null
    private var start = -1
    private var literal = true
    private var prior = ""
    // Retain the previous syllable for a possible ဝ → ွ revision. A following
    // mark still belongs to the new ဝ syllable if the user keeps typing.
    private var waPrefix = ""
    private var preceding = ""
    private val pendingEnds = mutableSetOf<Int>()
    val composing get() = text.isNotEmpty()
    val segment get() = text
    val previousSegmentLength get() = prior.length

    fun begin(cursor: Int, privateField: Boolean) {
        reset()
        start = cursor
        literal = privateField
    }

    private fun reset() {
        pendingEnds.clear()
        text = ""
        monAfterE = false
        prior = ""
        waPrefix = ""
        preceding = ""
    }

    fun finish() {
        if (markedText != text) editor.mark(text)
        release()
    }

    // On an external selection or field change the old span is no longer
    // ours to replace. Only end composition.
    fun release() {
        if (composing) {
            if (start >= 0) start += text.length
            reset()
            editor.finish()
        }
    }

    /** A confirmed live selection wins over any delayed callback. */
    fun align(at: Window?) {
        at ?: return
        if (composing && (!at.collapsed || !at.left.endsWith(markedText) ||
                start >= 0 && at.position != start + markedText.length)) release()
        start = at.position - markedText.length
    }

    fun confirms(left: Int, right: Int, from: Int, to: Int) =
        composing && left == right && right == to && from >= 0 &&
            (start < 0 || start == from) && to - from == markedText.length

    fun selection(left: Int, right: Int, from: Int, to: Int, live: Window? = null) {
        // A previous segment's callback can arrive after the next segment started.
        if (live != null && (minOf(left, right) != live.position ||
                maxOf(left, right) != live.position + live.selected.length)) {
            align(live)
            return
        }
        if (composing) {
            val sameSpan = left == right && right == to && from >= 0 && (start < 0 || start == from)
            if (sameSpan && to - from == markedText.length) {
                pendingEnds.clear()
            } else if (sameSpan && pendingEnds.remove(to)) {
                // Acknowledgement for an earlier edit delivered after the next tap.
                return
            } else release()
        }
        start = if (composing) from else minOf(left, right)
    }

    fun commitLiteral(key: String) {
        finish()
        editor.commit(key)
        if (start >= 0) start += key.length
    }

    fun type(key: String, correctAA: Boolean = false, context: String = "", mayReviseWa: Boolean = false,
             allowDigits: Boolean = true) {
        if (key.isEmpty()) return
        if (literal) return commitLiteral(key)
        regional?.let { language ->
            if (!RegionalLanguage.letterOrMark(key.first())) return commitLiteral(key)
            if (markedText.length >= 64 || language.boundary(text, key)) {
                val afterE = text.endsWith('ေ')
                finish()
                monAfterE = language == RegionalLanguage.MON && afterE
            } else if (!composing) {
                monAfterE = language == RegionalLanguage.MON && context.endsWith('ေ')
            }
            prior = text
            update(language.append(text, key))
            return
        }
        val digit = Burmese.digit(key)
        if (digit) {
            if (!allowDigits || !Burmese.acceptsDigit(text, key, preceding, context)) return commitLiteral(key)
        } else if (!Burmese.accepts(key)) return commitLiteral(key)
        if (text.length >= 64) finish()
        if (Burmese.boundary(text, key, preceding)) {
            if (mayReviseWa && key == "ဝ" && waPrefix.isEmpty() && (text.first() in 'က'..'ဪ' || text.first() == 'ႎ')) {
                waPrefix = text
            } else finish()
        }
        if (!composing) preceding = context.takeLast(32)
        prior = text
        update(append(text, key, correctAA))
        // Backspace after a completed number must not reopen ၀ as a letter.
        if (digit && text.length == 2 && text.startsWith('၀')) finish()
    }

    private fun append(segment: String, key: String, correctAA: Boolean): String =
        waPrefix + Burmese.append(segment.drop(waPrefix.length), key, correctAA, preceding)

    /** Revise the previous tap from its original input, including reordered vowels. */
    fun revise(at: Window, alternate: String, correctAA: Boolean): Boolean {
        if (!composing || !at.collapsed || start < 0 || at.position != start + text.length ||
            !at.left.endsWith(text) || alternate.isEmpty()) return false
        if (Burmese.accepts(alternate)) {
            if (prior == waPrefix) waPrefix = ""
            update(append(prior, alternate, correctAA))
        } else {
            // ၎င်း, ၌ and ၍ are literal symbols. Replace the marked tap in one
            // write, preserving any marks that were present before the tap.
            update(prior + alternate)
            finish()
        }
        return true
    }

    fun backspace() {
        if (!composing) {
            start = -1
            editor.delete()
        } else {
            val next = if (regional == RegionalLanguage.MON) RegionalLanguage.monBackspace(text) else text.dropLast(1)
            if (next == waPrefix) waPrefix = ""
            update(next)
        }
    }

    private fun update(next: String) {
        if (composing && start >= 0) pendingEnds.add(start + markedText.length)
        text = next
        if (!editor.mark(markedText)) {
            reset()
            start = -1
            editor.finish()
            literal = true
        } else if (next.isEmpty()) {
            reset()
            editor.finish()
        }
    }
}
