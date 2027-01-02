package org.eimg.mboard.translation

import org.eimg.mboard.engine.RegionalLanguage
import org.eimg.mboard.engine.isLatinLetter
import org.eimg.mboard.engine.isMyanmarWord
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicBoolean

internal interface SentenceModel {
    fun tokens(input: String): Int
    fun infer(input: String, toBurmese: Boolean): String
}

internal data class Translation(val text: String, val uncertain: Boolean, val retried: Boolean)

/** Bound input before native inference. Retain explicit breaks and never split a Myanmar stack. */
internal object Passage {
    const val MAX_BYTES = 32768
    const val MAX_UNITS = 2000
    const val MAX_PASSES = 128
    private const val TOKENS = 128
    const val BREAKS = "\r\n\u000b\u000c\u0085\u2028\u2029"
    private const val END = ".!?။…"
    private const val PAUSE = ",၊:;—"
    private val lines = Regex("[$BREAKS]+")
    class Problem(val explanation: String, val oversized: Boolean = false) : IllegalArgumentException(explanation)
    private fun fail(): Nothing = throw Problem("Choose a shorter passage, up to 2,000 written units and 32 KiB.", oversized = true)

    fun toBurmese(text: String): Boolean =
        text.count { it.isLatinLetter() } > text.count { it.isMyanmarWord() }

    private fun base(c: Char) = RegionalLanguage.base(c) || c == 'ႎ' || c in 'ၒ'..'ၕ'
    private fun killed(text: String, next: Int): Boolean {
        var j = next + 1
        while (text.getOrNull(j) == '့') j++
        return text.getOrNull(j) == '်' && text.getOrNull(j + 1) != '္'
    }

    /** Returns UTF-16 boundaries. Keep combining marks, selectors, flags and ZWJ chains. */
    fun boundaries(text: String, limit: Int = MAX_UNITS): List<Int> {
        val indices = mutableListOf(0)
        scan(text, limit) { indices += it }
        return indices
    }

    // A live editor needs the count, without allocating a boxed list of every offset.
    private inline fun scan(text: String, limit: Int, boundary: (Int) -> Unit): Int {
        var count = 0
        var i = 0
        while (i < text.length) {
            val first = text.codePointAt(i)
            val local = base(text[i])
            if (first == '\r'.code && text.getOrNull(i + 1) == '\n') i++
            i += Character.charCount(first)
            if (first in 0x1F1E6..0x1F1FF && i < text.length && text.codePointAt(i) in 0x1F1E6..0x1F1FF) i += 2
            while (i < text.length) {
                val next = text.codePointAt(i)
                val type = Character.getType(next)
                val mark = type == Character.NON_SPACING_MARK.toInt() ||
                    type == Character.COMBINING_SPACING_MARK.toInt() ||
                    type == Character.ENCLOSING_MARK.toInt()
                if (mark || next in 0x1F3FB..0x1F3FF || next in 0xE0020..0xE007F ||
                    next == 0x200D || text[i - 1] == '\u200D' ||
                    local && (text[i] in 'ါ'..'ှ' ||
                        base(text[i]) && (text[i - 1] == '္' || killed(text, i)))) {
                    i += Character.charCount(next)
                } else break
            }
            if (++count > limit) fail()
            boundary(i)
        }
        return count
    }

    /** Long notes and readings. Keep paragraph breaks and Myanmar stacks at section edges. */
    fun sections(text: String, speech: Boolean = false): List<String> {
        val ends = boundaries(text, text.length)
        val sections = mutableListOf<String>()
        var start = 0
        while (start < ends.lastIndex) {
            var end = start
            var preferred = start
            var sentence = start
            var breaks = 0
            while (end < ends.lastIndex && end - start < 1000 && (speech || breaks < 48)) {
                if (ends[end + 1] - ends[start] > MAX_BYTES / 3) {
                    // A single combining sequence can exceed the conservative
                    // UTF-16 bound but still fit one UTF-8 synthesis request.
                    if (speech && end == start &&
                        text.substring(ends[start], ends[end + 1]).toByteArray().size <= MAX_BYTES) end++
                    break
                }
                end++
                val c = text[ends[end] - 1]
                if (c in BREAKS) breaks++
                if (c in BREAKS || c in END || c.isWhitespace()) preferred = end
                if (speech && (c in "။!?。！？" || (c == '.' && text.getOrNull(ends[end])?.isWhitespace() == true))) {
                    sentence = end
                }
            }
            if (end == start) fail()
            if (end < ends.lastIndex) {
                val middle = (start + end) / 2
                if (sentence > middle) end = sentence
                else if (preferred > middle) end = preferred
            }
            sections.add(text.substring(ends[start], ends[end]))
            start = end
        }
        return sections
    }

    data class Size(val units: Int, val bytes: Int)

    fun validate(text: String, units: Int = MAX_UNITS, bytes: Int = MAX_BYTES): Int {
        return measure(text, units, validateBytes(text, bytes)).units
    }

    // Whitespace and an empty field are valid intermediate edits.
    fun measureEdit(text: String, units: Int, bytes: Int): Size =
        measure(text, units, validateBytes(text, bytes, allowBlank = true))

    private fun measure(text: String, units: Int, length: Int): Size {
        var start = 0
        val count = scan(text, units) { end ->
            if (end - start > MAX_BYTES / 3 && length > MAX_BYTES &&
                text.substring(start, end).toByteArray().size > MAX_BYTES) fail()
            start = end
        }
        return Size(count, length)
    }

    fun validateBytes(text: String, limit: Int = MAX_BYTES, allowBlank: Boolean = false): Int {
        if (text.length > limit) fail()
        val encoded = text.toByteArray()
        if (encoded.size > limit) fail()
        if ((!allowBlank && text.isBlank()) || '\u0000' in text || encoded.decodeToString() != text) {
            throw Problem("Provide text without invalid or null characters.")
        }
        return encoded.size
    }

    private data class Piece(val text: String, val translate: Boolean)
    private fun split(text: String, model: SentenceModel, check: () -> Unit): List<Piece> {
        val result = mutableListOf<Piece>()
        var count = 0
        fun add(value: String, translate: Boolean) {
            if (value.isEmpty()) return
            if (translate && ++count > MAX_PASSES) fail()
            result += Piece(value, translate)
        }
        var start = 0
        while (start < text.length) {
            check()
            if (text[start].isWhitespace() || text[start] in BREAKS) {
                var i = start + 1
                while (i < text.length && (text[i].isWhitespace() || text[i] in BREAKS)) i++
                add(text.substring(start, i), false)
                start = i
                continue
            }
            var end = start + 1
            while (end < text.length && text[end] !in BREAKS) end++
            while (end > start && text[end - 1].isWhitespace()) end--
            val line = text.substring(start, end)
            fun fits(s: String): Boolean {
                check()
                return model.tokens(s) in 1..TOKENS
            }
            if (fits(line)) {
                add(line, true)
                start = end
                continue
            }
            val offsets = boundaries(line)
            var low = 0
            var high = offsets.lastIndex
            while (high - low > 1) {
                val mid = (low + high) / 2
                if (fits(line.substring(0, offsets[mid]))) low = mid else high = mid
            }
            if (low == 0) fail()
            val candidates = low downTo maxOf(1, low / 2)
            fun cut(predicate: (Char) -> Boolean) =
                candidates.firstOrNull { predicate(line[offsets[it] - 1]) }
            var stop = cut { it in END } ?: cut { it in PAUSE } ?: cut { it.isWhitespace() } ?: low
            while (stop > 0 && !fits(line.substring(0, offsets[stop]).trimEnd())) stop--
            if (stop == 0) fail()
            val part = line.substring(0, offsets[stop]).trimEnd()
            add(part, true)
            start += part.length
            if (start < end && !text[start].isWhitespace()) add(" ", false)
        }
        return result
    }

    fun translate(text: String, toBurmese: Boolean, model: SentenceModel,
                  cancelled: AtomicBoolean = AtomicBoolean(),
                  progress: (Int, Int) -> Unit = { _, _ -> }): Translation {
        validate(text)
        fun active() { if (cancelled.get()) throw CancellationException() }
        val parts = split(text, model, ::active)
        val total = parts.count { it.translate }
        var completed = 0
        var uncertain = false
        var retried = false
        var budget = MAX_PASSES - total
        val output = StringBuilder()
        fun decode(s: String): String {
            active()
            val result = model.infer(s, toBurmese).split(lines).map { it.trim() }
                .filter { it.isNotEmpty() }.joinToString(" ")
            if (result.isEmpty() || '\u0000' in result) throw Problem("No translation returned. Try a shorter passage.")
            return result
        }
        for (piece in parts) {
            active()
            val value = piece.text
            if (!piece.translate) {
                output.append(value)
                continue
            }
            progress(completed + 1, total)
            val hasSource = if (toBurmese) value.any { it.isLatinLetter() } else value.any { it.isMyanmarWord() }
            fun noTarget(s: String) = if (toBurmese) s.none { it.isMyanmarWord() } else s.none { it.isLatinLetter() }
            // Preserve standalone numbers, symbols and already-target-language lines.
            var result = if (hasSource) decode(value) else value
            if (hasSource && toBurmese && noTarget(result) && budget > 0 &&
                value.length <= 160 && value.last() != '.' && value.none { it in "@/" }) {
                val sentence = value.trimEnd('!', '?', '…') + "."
                if (model.tokens(sentence) in 1..TOKENS) {
                    budget--
                    retried = true
                    val retry = decode(sentence)
                    if (!noTarget(retry)) result = retry
                }
            }
            if (result == value || noTarget(result) || '\uFFFD' in result) uncertain = true
            output.append(result)
            completed++
            if (output.length > MAX_BYTES) fail()
        }
        active()
        val rendered = output.toString()
        if (rendered.toByteArray().size > MAX_BYTES) fail()
        return Translation(rendered, uncertain, retried)
    }
}
