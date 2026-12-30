package org.eimg.mboard.engine

import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode

internal enum class Offer {
    WORD, KEEP, NEXT, SHORTCUT, CALC, ADDRESS, EMOJI;

    // Reserve the last slot beside the best word when only two choices fit.
    val keepInPair get() = this == KEEP || this == EMOJI
}
internal class Candidate(
    val title: String, val input: String = title,
    val before: Int = 0, val after: Int = 0, val kind: Offer = Offer.WORD, val remembered: Boolean = false
) {
    val keep get() = kind == Offer.KEEP
    companion object {
        fun keep(text: String) = Candidate("“$text”", text, kind = Offer.KEEP)
    }
}

internal class Shortcut(val key: String, val value: String) {
    fun valid() = key.isNotBlank() && key.none { it.isWhitespace() || it.isISOControl() } &&
        key.codePointCount(0, key.length) <= 64 && key.length <= 256 &&
        value.isNotBlank() && value.length <= 4096 && '\u0000' !in value && key != value &&
        key.isWellFormedUtf16() && value.isWellFormedUtf16()
}

internal object Shortcuts {
    private const val OPEN = "([{\"'“‘"
    private const val CLOSE = ".,!?;:)]}”’\"'၊။"
    fun rightBoundary(right: String) = right.firstOrNull()?.let { it.isWhitespace() || it in CLOSE } != false

    fun replacements(at: Window, saved: List<Shortcut>): List<Candidate> {
        if (!at.collapsed || !rightBoundary(at.right)) return emptyList()
        val found = saved.filter {
            val index = at.left.length - it.key.length
            it.valid() && index >= 0 && at.left.endsWith(it.key, true) &&
                (if (index == 0) at.hasStart else at.left[index - 1].let { c -> c.isWhitespace() || c in OPEN })
        }.sortedWith(compareByDescending<Shortcut> { it.key.length }.thenByDescending { at.left.endsWith(it.key) })
        if (found.isEmpty()) return emptyList()
        val count = found.first().key.length
        return found.filter { it.key.length == count }.distinctBy { it.value }.take(2).map {
            Candidate(it.value, it.value, count, kind = Offer.SHORTCUT)
        }
    }
}

/** A bounded decimal expression, never code evaluation. */
internal object Calculator {
    private const val BOUNDARY = "([{\"“‘\"'"
    private val DIVISION = MathContext(12, RoundingMode.HALF_EVEN)
    private fun decimal(raw: String): BigDecimal? {
        if (raw.count { isDigit(it) } > 12) return null
        return ascii(raw).toBigDecimalOrNull()
    }

    private fun ascii(value: String) =
        value.map { it.digitToIntOrNull()?.digitToChar() ?: it }.joinToString("")

    private fun isDigit(c: Char) = c in '0'..'9' || c in '၀'..'၉' || c in '႐'..'႙'
    private fun isHorizontalSpace(c: Char) =
        c.isWhitespace() && c !in "\r\n\u000b\u000c\u0085\u2028\u2029"
    private fun isOperator(c: Char) = c in "+-*/×÷"
    private fun isBoundary(c: Char) = c.isWhitespace() || c in BOUNDARY

    private fun expressionStart(text: String): Int? {
        if (!text.endsWith("=")) return null
        var index = text.length - 1
        fun skipSpaceBack() {
            while (index > 0 && isHorizontalSpace(text[index - 1])) index--
        }
        fun parseNumberBack(): Boolean {
            var digits = 0
            var sawDot = false
            while (index > 0) {
                val character = text[index - 1]
                when {
                    isDigit(character) -> {
                        digits++
                        index--
                    }
                    character == '.' && !sawDot && digits > 0 -> {
                        sawDot = true
                        index--
                    }
                    else -> break
                }
            }
            if (digits == 0) return false
            if (index > 0 && text[index - 1] in "+-") {
                val beforeSign = text.getOrNull(index - 2)
                val signed = when {
                    beforeSign == null -> true
                    isOperator(beforeSign) || beforeSign in "\r\n\u000b\u000c\u0085\u2028\u2029" -> true
                    isBoundary(beforeSign) && !isHorizontalSpace(beforeSign) -> true
                    isHorizontalSpace(beforeSign) -> {
                        var look = index - 2
                        while (look > 0 && isHorizontalSpace(text[look - 1])) look--
                        look == 0 || !isDigit(text[look - 1])
                    }
                    else -> false
                }
                if (signed) index--
            }
            return true
        }
        skipSpaceBack()
        if (!parseNumberBack()) return null
        var sawOperator = false
        while (true) {
            val afterNumber = index
            skipSpaceBack()
            if (index == 0 || !isOperator(text[index - 1])) {
                index = afterNumber
                break
            }
            index--
            sawOperator = true
            skipSpaceBack()
            if (!parseNumberBack()) return null
        }
        return if (sawOperator) index else null
    }

    private fun localized(value: String, firstDigit: Char): String {
        val zero = when (firstDigit) {
            in '၀'..'၉' -> '၀'
            in '႐'..'႙' -> '႐'
            else -> return value
        }
        return value.map { if (it in '0'..'9') zero + (it - '0') else it }.joinToString("")
    }

    // Only shorten the visible label. TalkBack and insertion keep the full decimal.
    fun preview(title: String, fits: (String) -> Boolean): String {
        val answer = title.substringAfter('=')
        val longFraction = answer.substringAfter('.', "").length > 8
        if (!longFraction && fits(title)) return title
        if ('=' in title) return title.substringBefore('=') + "=…"
        val number = ascii(answer).toBigDecimalOrNull() ?: return title
        val firstDigit = answer.firstOrNull { it.isDigit() } ?: return title
        for (precision in (if (longFraction) 6 else 8) downTo 1) {
            val rounded = number.round(MathContext(precision, RoundingMode.HALF_EVEN)).stripTrailingZeros()
            val exponent = rounded.precision() - rounded.scale() - 1
            val amount = if (exponent in -3..5) rounded.toPlainString()
                else rounded.movePointLeft(exponent).toPlainString() + "e" + exponent
            val label = (if (number.compareTo(rounded) == 0) "" else "≈") + localized(amount, firstDigit)
            if (fits(label)) return label
        }
        return "…"
    }

    private fun evaluate(expression: String): Pair<String, Char>? {
        var index = 0
        fun skipSpace() {
            while (index < expression.length && isHorizontalSpace(expression[index])) index++
        }
        fun parseOperand(): Pair<BigDecimal, Char>? {
            skipSpace()
            val start = index
            if (index < expression.length && expression[index] in "+-") index++
            var digits = 0
            var sawDot = false
            var sawDigitAfterDot = false
            var firstDigit: Char? = null
            while (index < expression.length) {
                val character = expression[index]
                when {
                    isDigit(character) -> {
                        digits++
                        if (firstDigit == null) firstDigit = character
                        if (sawDot) sawDigitAfterDot = true
                        index++
                    }
                    character == '.' && !sawDot && digits > 0 -> {
                        sawDot = true
                        index++
                    }
                    else -> break
                }
            }
            val digit = firstDigit ?: return null
            if (digits == 0 || digits > 12 || sawDot && !sawDigitAfterDot) return null
            val value = decimal(expression.substring(start, index)) ?: return null
            return value to digit
        }

        val first = parseOperand() ?: return null
        // Keep products as fractions so recurring decimals cancel exactly.
        var total = BigDecimal.ZERO
        var denominator = BigDecimal.ONE
        var term = first.first
        var divisor = BigDecimal.ONE
        var divided = false
        var sawOperator = false
        fun addTerm() {
            total = total * divisor + term * denominator
            denominator *= divisor
        }
        while (true) {
            skipSpace()
            if (index >= expression.length) return null
            val op = expression[index++]
            if (op == '=') {
                if (index != expression.length || !sawOperator) return null
                addTerm()
                break
            }
            if (!isOperator(op)) return null
            val value = parseOperand()?.first ?: return null
            sawOperator = true
            when (op) {
                '*', '×' -> term *= value
                '/', '÷' -> {
                    if (value.signum() == 0) return null
                    divisor *= value
                    divided = true
                }
                else -> {
                    addTerm()
                    term = if (op == '-') -value else value
                    divisor = BigDecimal.ONE
                }
            }
        }
        val result = if (divided) total.divide(denominator, DIVISION) else total
        return result.stripTrailingZeros().toPlainString() to first.second
    }

    fun offers(at: Window): List<Candidate> {
        if (!at.collapsed || !at.left.endsWith("=") || !Shortcuts.rightBoundary(at.right)) return emptyList()
        val window = at.left.takeLast(65)
        val start = expressionStart(window) ?: return emptyList()
        val expression = window.substring(start)
        if (expression.length > 64 || !expression.endsWith("=")) return emptyList()
        if (start == 0 && at.position > window.length) return emptyList()
        if (start > 0 && !isBoundary(window[start - 1])) return emptyList()
        // Keep a trailing fragment from standing in for a longer calculation,
        // and avoid treating the last group of a spaced number as an operand.
        var prefix = start
        var sawSpace = false
        while (prefix > 0) {
            val previous = window[prefix - 1]
            if (previous in "\r\n\u000b\u000c\u0085\u2028\u2029") break
            if (!isHorizontalSpace(previous)) {
                if (previous in "+-−*/×÷^%") return emptyList()
                if (sawSpace && isDigit(previous)) {
                    val unsigned = expression.dropWhile { it in "+-" }
                    val group = unsigned.takeWhile { isDigit(it) }
                    if (expression.first() in "+-" || window[start - 1] != '\t' && group.length == 3)
                        return emptyList()
                }
                break
            }
            sawSpace = true
            prefix--
        }
        val (result, firstDigit) = evaluate(expression) ?: return emptyList()
        val answer = localized(result, firstDigit)
        return listOf(Candidate(answer, answer, expression.length, kind = Offer.CALC),
            Candidate(expression + answer, answer, kind = Offer.CALC))
    }
}
