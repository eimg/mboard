package org.eimg.mboard.engine

internal enum class Caps { OFF, SENTENCE, AFTER_BURMESE, MIXED }
internal enum class CapitalRequest { NONE, SENTENCE, WORDS, ALL }
internal enum class Field { PROSE, EMAIL, URL, PASSWORD, NUMBER, PHONE, DATE, LITERAL }

internal data class FieldRules(
    val field: Field = Field.PROSE,
    val sensitive: Boolean = false,
    val capitals: CapitalRequest = CapitalRequest.NONE,
    val decimal: Boolean = false,
    val signed: Boolean = false,
    val hostControlled: Boolean = false,
    val nameOrAddress: Boolean = false
) {
    val prose get() = !sensitive && field == Field.PROSE
    val canSuggest get() = field == Field.PROSE
    val canUseTools get() = prose && !nameOrAddress
    val assist get() = canUseTools && !hostControlled
    val addressField get() = !sensitive && (field == Field.EMAIL || field == Field.URL)
    // A request to disable learning still permits user-initiated offline dictation.
    val canDictate get() = field == Field.PROSE || field == Field.URL || field == Field.EMAIL
    val canInsertText get() = !sensitive && canDictate
    val numeric get() = field == Field.NUMBER || field == Field.PHONE || field == Field.DATE
}

internal fun Char.isExtensionTone() = this in "ꩻႏႇႈ"
internal fun Char.isMyanmarWord(): Boolean = RegionalLanguage.letterOrMark(this) || isExtensionTone() || this in '\u1000'..'\u103F' ||
    this in '\u104C'..'\u1059' || this in '\u105A'..'\u109F' && isLetter()
internal fun Char.isLatinLetter() = this in 'a'..'z' || this in 'A'..'Z' ||
    (code > 127 && Character.UnicodeScript.of(code) == Character.UnicodeScript.LATIN && isLetter())

internal object Typing {
    private const val END = ".!?။…\n\r"

    // A Rawang tone is part of its Latin base, including at a mixed-script boundary.
    private fun String.finalBase(): Char? {
        val last = lastOrNull() ?: return null
        return if (last == '\u0300' || last == '\u0301') {
            getOrNull(lastIndex - 1)?.takeIf { it.isLatinLetter() }
        } else last
    }

    fun endsInRawangTone(text: String): Boolean {
        val base = text.getOrNull(text.lastIndex - 1) ?: return false
        return when (text.last()) {
            '\u0300' -> base in "vVøØ"
            '\u0301' -> base in "vV"
            else -> false
        }
    }

    fun needsSpace(window: Window?, key: String): Boolean {
        if (window == null || !window.collapsed || key.isEmpty()) return false
        val a = window.left.finalBase() ?: return false
        val b = key.first()
        return a.isLatinLetter() && b.isMyanmarWord() || a.isMyanmarWord() && b.isLatinLetter()
    }

    fun upper(window: Window?, request: CapitalRequest, mode: Caps): Boolean {
        if (mode == Caps.OFF || request == CapitalRequest.NONE) return false
        if (request == CapitalRequest.ALL) return true
        if (window == null) return false
        val left = window.left.trimEnd { it in "\"'“‘([{" }
        val last = left.lastOrNull() ?: return window.hasStart
        if (last == '။' || last == '\n') return true
        if (!last.isWhitespace() && !last.isMyanmarWord() && last != '၊') return false
        if (request == CapitalRequest.WORDS) return true
        val text = left.trimEnd { it in " \t\"'”’)]}" }
        if (text.isEmpty()) return window.hasStart
        if (text.last() in END) return true
        if (mode == Caps.SENTENCE) return false
        fun mixed(s: String, indices: IntProgression): Boolean {
            for (i in indices) {
                val c = s[i]
                if (c in END && !(c == '.' && s.getOrNull(i - 1)?.isDigit() == true &&
                        s.getOrNull(i + 1)?.isDigit() == true)) break
                if (c.isMyanmarWord()) return true
                if (mode == Caps.AFTER_BURMESE && c.isLetter()) break
            }
            return false
        }
        return mixed(text, text.lastIndex downTo 0) ||
            mode == Caps.MIXED && mixed(window.right, window.right.indices)
    }

    fun pronoun(at: Window) = at.collapsed && at.left.endsWith("i") &&
        Lexicon.safeStart(at.left.dropLast(1), at.hasStart) && Shortcuts.rightBoundary(at.right) &&
        at.right.firstOrNull() !in listOf('\'', '’')

    fun spaceAfterWord(left: String) = left.finalBase()?.let {
        it.isLetterOrDigit() || it.isMyanmarWord() || it in ")]}’”\"'"
    } == true
}

/** No implicit word deletion. Only a second tap at the unchanged cursor qualifies. */
internal class SpacePair {
    private var anchor: Window? = null
    private var time = 0L
    fun clear() { anchor = null }
    fun cursorChanged(position: Int) { if (anchor?.position != position) clear() }
    fun tap(now: Long, at: Window): Boolean {
        val close = now - time in 0..450 && anchor?.matches(at) == true
        anchor = if (!close && at.collapsed && Typing.spaceAfterWord(at.left))
            at.bounded(48).afterInsertion(" ") else null
        time = now
        return close
    }
}
