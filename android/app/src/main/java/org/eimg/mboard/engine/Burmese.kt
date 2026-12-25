package org.eimg.mboard.engine

/** Port of MBoard Core/BurmeseComposition.swift (MIT). All keys are BMP. */
internal object Burmese {
    private const val E = "\u200Cေ"
    private const val MARKS = "ျြွှိီဴုူဲံ့ေ်"
    private fun Char.base() = this in 'က'..'ဪ' || this in "ဿႎ" || this in 'ၐ'..'ၕ'
    // A pretyped ေ follows the next consonant after either kinzi or Sanskrit repha.
    private fun String.hasPrebaseVowelAfterPrefix() = endsWith("င်္ေ") || endsWith("ရ်္ေ")

    fun accepts(key: String) = key.first() in 'က'..'ဿ' || key.first() in 'ၐ'..'ၙ' ||
        key.first() == 'ႎ' || key.first().isExtensionTone()

    private val uFollowers = setOf("ပ", "တ", "က", "စ", "က္က", "စ္စ", "ဿ")
    private val waFollowers = setOf("င", "မ", "န", "တ", "က", "ယ", "င်", "မ်", "န်", "တ်", "က်", "ယ်", "င်း", "မ်း", "န်း")

    fun digit(key: String) = key.length == 1 && key[0] in '၀'..'၉'

    private fun numericWa(text: String, preceding: String): Boolean {
        if (text != "ဝ" || preceding.lastOrNull() !in '၀'..'၉') return false
        for (i in preceding.indices.reversed()) {
            val c = preceding[i]
            if (c !in '၀'..'၉') return c.isWhitespace() || c in "၊။("
        }
        return preceding.length < 32
    }

    fun acceptsDigit(text: String, key: String, preceding: String, left: String): Boolean {
        if (numericWa(text, preceding) || (key == "၀" && text == E)) return true
        if (key != "၀" && key != "၄") return false
        val last = left.lastOrNull() ?: return true
        return last.isWhitespace() || last in 'က'..'ဿ' || last == 'ႎ' || last.isExtensionTone() || last in "၊။(“‘"
    }

    fun boundary(text: String, key: String, preceding: String): Boolean {
        if (text.isEmpty()) return false
        if (digit(key)) return !numericWa(text, preceding) && !(key == "၀" && text == E)
        if (key == "ေ") return true
        if (!key.first().base() || text == E || text.endsWith("္") || text.hasPrebaseVowelAfterPrefix()) return false
        return when (text) {
            "ဉ" -> key !in uFollowers
            "၄" -> key != "င" && key != "င်" && key != "င်း"
            "၀" -> key !in waFollowers
            else -> true
        }
    }

    private fun pending(s: String) = s.takeLast(4).let {
        it.length == 4 && it.startsWith(E) && it[2].base() && it.last() == '္'
    }

    fun append(text: String, key: String, correctAA: Boolean = false, preceding: String = ""): String = when {
        digit(key) -> when {
            numericWa(text, preceding) -> "၀$key"
            text == E && key == "၀" -> "ဝေ"
            else -> text + key
        }
        text.isEmpty() && key == "ဉ" && preceding.endsWith("ကြက်") -> "ဥ"
        key == "ေ" -> text + E
        key.length > 1 && text == E && key.first().base() -> key + "ေ"
        key.length > 1 && pending(text) -> text + key
        else -> key.fold(text) { state, c ->
            val next = insert(state, c)
            if (correctAA && (c in "ါာ" || c in 'ျ'..'ှ')) correct(next, preceding) else next
        }
    }

    // Kinzi is separated by asat. A normal stack follows its upper consonant.
    private fun correct(next: String, preceding: String): String {
        val vowel = next.indexOfLast { it !in "့း်" }
        if (vowel < 0 || next[vowel] !in "ါာ") return next
        val prefix = next.take(vowel)
        val left = if (prefix.firstOrNull()?.base() == true) prefix else preceding + prefix
        var index = left.lastIndex
        if (left.getOrNull(index) == 'ေ') index--
        val end = index + 1
        while (index >= 0 && left[index] in 'ျ'..'ှ') index--
        if (index < 0) return next
        val medials = left.substring(index + 1, end)
        var base = left[index]
        if (base !in 'က'..'အ' && base !in "ဿဩ") return next
        while (index >= 2 && left[index - 1] == '္' && left[index - 2].base()) {
            val upper = left[index - 2]
            if (upper == 'ပ' && base == 'ပ' || upper == 'ဏ' && base == 'ဍ') return next
            base = upper
            index -= 2
        }
        val tall = if (medials.isEmpty()) base in "ခဂငဒပဝ" else base == 'ဒ' && medials == "ွ"
        return next.replaceRange(vowel, vowel + 1, if (tall) "ါ" else "ာ")
    }

    private fun insert(segment: String, c: Char): String {
        // Only the active segment can change. Match each scalar so the
        // င်း shortcut and individual taps give the same result.
        val s = when (segment) {
            "ဉ" -> when (c) {
                'ီ' -> return "ဦ"
                'ပ', 'ဿ' -> "ဥ"
                else -> segment
            }
            "ဉတ" -> if (c == 'ု') "ဥတ" else segment
            "ဉက္" -> if (c == 'က') "ဥက္" else segment
            "ဉစ္" -> if (c == 'စ') "ဥစ္" else segment
            "ဥ့" -> if (c == '်') "ဉ့" else segment
            "၄င်" -> if (c == 'း') return "၎င်း" else segment
            "၀" -> if (c in "ါာိီုူေဲဴံျြွှ") "ဝ" else segment
            "၀င", "၀မ", "၀န", "၀တ", "၀က", "၀ယ" -> if (c == '်') "ဝ" + segment.last() else segment
            else -> segment
        }
        if (c.base()) {
            if (s == E) return (if (c == 'ဥ') "ဉ" else c.toString()) + "ေ"
            if (s.hasPrebaseVowelAfterPrefix()) return s.dropLast(1) + c + "ေ"
            if (pending(s)) return s.dropLast(4) + s.takeLast(2) + c + "ေ"
        }
        if (c == '္' && s.endsWith("ေ") && s.getOrNull(s.length - 2)?.base() == true) {
            return s.dropLast(2) + E + s[s.length - 2] + c
        }
        if (s == "ဥ" && c in "ိီ") return "ဦ"
        // A literal digit can still be followed by an editable syllable.
        val baseIndex = if (s.startsWith('၄') || s.startsWith('၀')) 1 else 0
        if (s.getOrNull(baseIndex)?.base() != true) return s + c
        val out = StringBuilder(if (s == "ဥ" && c in "ျြွှဲါာ္်") "ဉ" else s)
        if (c == '်' && s.endsWith("ဩော")) return s.dropLast(3) + "ဪ"
        val sealed = 'ါ' in s || 'ာ' in s || "့်" in s || "့့" in s
        if (sealed && c !in 'ျ'..'ှ' || s.endsWith("့်") || s.endsWith("့့")) return s + c

        // Replacements cannot cross a base or a closed spelling.
        val conflicts = when (c) {
            in 'ျ'..'ှ' -> c.toString()
            'ိ', 'ီ', 'ဴ' -> "ိီဴဲ်"
            'ု', 'ူ' -> "ုူ"
            'ဲ', '်' -> "ိီဴဲံ်"
            'ံ' -> "ဲံ်"
            else -> ""
        }
        for (i in out.lastIndex downTo 0) {
            if (out[i] !in MARKS) break
            if (out[i] in conflicts) out.deleteCharAt(i)
        }
        val follows = when (c) {
            'ျ' -> "ြွှေိီဴုူဲံ့ါာ"
            'ြ' -> "ွှေိီဴုူဲံ့ါာ"
            'ွ' -> "ှေိီဴုူဲံ့ါာ"
            'ှ' -> "ေိီဴုူဲံ့ါာ်"
            'ိ', 'ီ', 'ဴ' -> "ုူံ့"
            'ု', 'ူ' -> "ဲံ့"
            'ဲ', 'ံ' -> "့"
            '့' -> "်"
            '်' -> "ျြွေုူ"
            else -> ""
        }
        var i = out.length
        while (i > 0 && out[i - 1] in follows) i--
        when {
            i > 0 && out[i - 1] == 'စ' && c == 'ျ' -> out[i - 1] = 'ဈ'
            i > 0 && out[i - 1] == 'သ' && c == 'ြ' -> out[i - 1] = 'ဩ'
            else -> out.insert(i, c)
        }
        return out.toString()
    }
}
