package org.eimg.mboard.engine

internal interface Editor {
    // Local-only editors have one lifetime. Android can synchronously restart input.
    val epoch: Long get() = 0L
    // Local editors own their span. A remote host may have moved or replaced it.
    fun canReplaceMark(start: Int, mark: String): Boolean = true
    fun stillAtCaret(position: Int): Boolean = true
    fun stillAtSelection(at: Window): Boolean = true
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
    private var afterRegionalLetter = false
    private var signOffset = 0
    private var monPrefix = ""
    private val monTail get() = text.drop(monPrefix.length)
    private var markedText = ""
    var regional: RegionalLanguage? = null
    private val regionalComposer get() = regional?.takeUnless { it.usesBurmeseComposition }
    val usesBurmeseComposition get() = regionalComposer == null
    private var start = -1
    private var literal = true
    private var prior = ""
    // Retain the previous syllable for a possible ဝ → ွ revision. A following
    // mark still belongs to the new ဝ syllable if the user keeps typing.
    private var waPrefix = ""
    private var preceding = ""
    private val pendingEnds = mutableSetOf<Int>()
    val composing get() = text.isNotEmpty()
    val expectedCaret get() = if (start < 0) -1 else start + markedText.length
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
        markedText = ""
        afterRegionalLetter = false
        signOffset = 0
        monPrefix = ""
        prior = ""
        waPrefix = ""
        preceding = ""
    }

    /** False if ending the old span changed the input or moved its caret. */
    fun finish(): Boolean {
        if (!composing) return true
        val epoch = editor.epoch
        val expected = if (start < 0) -1 else start + text.length
        if (markedText != text) {
            // A tool or language switch can arrive before onUpdateSelection.
            val owned = editor.canReplaceMark(start, markedText)
            if (epoch != editor.epoch) return false
            if (owned && markedText != text) {
                editor.mark(text)
                if (epoch != editor.epoch) return false
            }
        }
        return release() && editor.stillAtCaret(expected) && epoch == editor.epoch
    }

    // On an external selection or field change the old span is no longer
    // ours to replace. Only end composition.
    fun release(): Boolean {
        if (!composing) return true
        val epoch = editor.epoch
        if (start >= 0) start += text.length
        reset()
        editor.finish()
        return epoch == editor.epoch
    }

    /** A confirmed live selection wins over any delayed callback. */
    fun align(at: Window?, selectionReported: Boolean = false): Boolean {
        if (at == null) {
            if (!selectionReported) return true
            // We cannot locate the new range or verify it after releasing a mark.
            start = -1
            if (!composing) return true
            release()
            return false
        }
        val epoch = editor.epoch
        if (composing && (!at.collapsed || !at.left.endsWith(markedText) ||
                start >= 0 && at.position != start + markedText.length)) {
            // Ending the stale span can itself change the user's new selection.
            if (!release() || !editor.stillAtSelection(at) || epoch != editor.epoch) return false
        }
        start = at.position - markedText.length
        return true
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
            } else if (!release()) return
        }
        start = if (composing) from else minOf(left, right)
    }

    fun commitLiteral(key: String) {
        if (!finish()) return
        // An editor can report the actual selection from inside commitText.
        // Predict first so that an immediate callback or restart always wins.
        if (start >= 0) start += key.length
        editor.commit(key)
    }

    fun type(key: String, correctAA: Boolean = false, context: String = "", mayReviseWa: Boolean = false,
             allowDigits: Boolean = true) {
        if (key.isEmpty()) return
        if (literal) return commitLiteral(key)
        regionalComposer?.let { language ->
            if (!RegionalLanguage.letterOrMark(key.first())) return commitLiteral(key)
            return typeRegional(language, key, context)
        }
        val digit = Burmese.digit(key)
        if (digit) {
            if (!allowDigits || !Burmese.acceptsDigit(text, key, preceding, context)) return commitLiteral(key)
        } else if (!Burmese.accepts(key)) return commitLiteral(key)
        if (text.length >= 64 && !finish()) return
        if (Burmese.boundary(text, key, preceding)) {
            if (mayReviseWa && key == "ဝ" && waPrefix.isEmpty() && (text.first() in 'က'..'ဪ' || text.first() == 'ႎ')) {
                waPrefix = text
            } else if (!finish()) return
        }
        if (!composing) preceding = context.takeLast(32)
        prior = text
        // Backspace after a completed number must not reopen ၀ as a letter.
        val next = append(text, key, correctAA)
        update(next, finishAfterWrite = digit && next.length == 2 && next.startsWith('၀'))
    }

    private fun typeRegional(language: RegionalLanguage, key: String, context: String) {
        val tail = monTail
        // ဆ + ေ + ရ + ေ can finish as ဆေရေ. If another base follows,
        // both vowels were pretyped, as in ဂ + ေ + တ + ေ + က + ာ + ်.
        if (language == RegionalLanguage.MON && tail.length == 2 &&
            tail.last() == 'ေ' && RegionalLanguage.base(tail.first())) {
            if (monPrefix.length == 1 && key.startsWith('ေ')) {
                prior = text
                monPrefix += 'ေ'
                update(monPrefix + tail.first() + key)
                return
            }
            if (monPrefix.length == 2 && RegionalLanguage.base(key.first())) {
                prior = text
                monPrefix = monPrefix.dropLast(1) + tail
                update(monPrefix + language.append("ေ", key))
                return
            }
        }
        val resolvesSign = signOffset > 0 && RegionalLanguage.base(key.first())
        if (markedText.length >= 64 || !resolvesSign && language.boundary(tail, key)) {
            val previous = text.lastOrNull()
            if (!finish()) return
            afterRegionalLetter = previous?.let(RegionalLanguage::letterOrMark) == true
        } else if (!composing) {
            afterRegionalLetter = context.lastOrNull()?.let(RegionalLanguage::letterOrMark) == true
        }
        if (language != RegionalLanguage.MON) {
            prior = text
            val previous = signOffset
            signOffset = language.signOffset(previous, text, key)
            update(language.append(text, key, previous))
            return
        }
        // Keep a bare initial until we know which side owns the vowel.
        // ပ + ေ + ရ gives ပရေ, whereas ေ + ပ + ရ gives ပေရ.
        val first = key.first()
        if (text.length == 1 && RegionalLanguage.base(text.first()) && first == 'ေ') {
            monPrefix = text
        } else if (monPrefix.length == 1 && tail.startsWith('ေ') && !RegionalLanguage.base(first) &&
            (RegionalLanguage.monFinal(first) || first == '္' || tail.last() in "ာါဲ")) {
            monPrefix = ""
        }
        prior = text
        update(monPrefix + language.append(monTail, key))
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
            update(prior + alternate, finishAfterWrite = true)
        }
        return true
    }

    fun backspace() {
        if (!composing) {
            start = -1
            editor.delete()
        } else {
            signOffset = 0
            val next = if (regional == RegionalLanguage.MON) {
                val shorter = monPrefix + RegionalLanguage.monBackspace(monTail)
                if (shorter == monPrefix) monPrefix = ""
                shorter
            } else text.dropLast(1)
            if (next == waPrefix) waPrefix = ""
            update(next)
        }
    }

    private fun update(next: String, finishAfterWrite: Boolean = false) {
        if (composing && start >= 0) pendingEnds.add(start + markedText.length)
        text = next
        val separate = if (regional == RegionalLanguage.MON)
            (afterRegionalLetter || monPrefix.isNotEmpty()) && monTail.startsWith('ေ')
        else afterRegionalLetter && regional?.pendingSign(next) == true
        markedText = if (separate) "$monPrefix\u200C$monTail" else next
        val epoch = editor.epoch
        val accepted = editor.mark(markedText)
        if (epoch != editor.epoch) return
        if (!accepted) {
            reset()
            start = -1
            literal = true
            editor.finish()
        } else if (next.isEmpty()) {
            reset()
            editor.finish()
        } else if (finishAfterWrite) {
            // Only finish a successful write in the same editor generation.
            finish()
        }
    }
}
