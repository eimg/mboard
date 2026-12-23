package org.eimg.mboard.engine

/** Same positions, mark order and short holds as Core/RegionalLanguage.swift. */
internal enum class RegionalLanguage(val code: String, val title: String, val label: String, val preference: String) {
    SHAN("shn", "တႆး", "Shan", "ရှမ်း · တႆး"),
    MON("mnw", "မန်", "Mon", "မွန် · မန်"),
    KAREN("ksw", "ကညီ", "S’gaw Karen", "စကောကရင် · ကညီ"),
    EASTERN_PWO("kjp", "အရှေ့ပိုး", "Eastern Pwo Karen", "အရှေ့ပိုးကရင် · ဖၠုံ"),
    WESTERN_PWO("pwo", "အနောက်ပိုး", "Western Pwo Karen", "အနောက်ပိုးကရင် · ဖျိၩ့");

    val hasDictionary get() = this != EASTERN_PWO && this != WESTERN_PWO
    val fourRows get() = this == EASTERN_PWO

    private class Keys(val base: List<String>, val shift: List<String>, val extra: Map<String, String>)

    private val keys by lazy { when (this) {
        SHAN -> Keys(listOf(
                "ၸ တ ၼ မ ဢ ပ ၵ င ဝ ႁ",
                "ေ ႄ ိ ် ွ ႉ ႇ ု ူ ႈ",
                "ၽ ထ ၶ လ ယ ၺ ၢ"
            ), listOf(
                "ꩡ ၻ ꧣ ႞ ြ ၿ ၷ ရ သ ႀ",
                "ဵ ႅ ီ ႂ် ႂ ့ ႆ ံ ႊ း",
                "ꧤ ꩪ ꧠ ꩮ ျ ၾ ႃ"
            ), mapOf(
                "ၸ" to "ၹ",
                "ၺ" to "႟",
                "်" to "င် တ် ၼ် ပ် မ် ၵ်",
                "ိ" to "ိူ",
                "ု" to "ုင်",
                "ၢ" to "ၢင် ၢႆ",
                "ႄ" to "ႄႇ"
            ))
        MON -> Keys(listOf(
                "ဆ တ န မ အ ပ က ၚ သ စ ဟ",
                "ေ ျ ိ ် ါ ဴ ြ ု ူ း ဍ",
                "ဖ ထ ခ လ ဘ ည ာ ယ"
            ), listOf(
                "ၛ ဝ ဣ ၟ ဳ ၠ ဥ ၝ ဿ ဏ ဨ",
                "ဗ ှ ီ ္ ွ ံ ဲ ဒ ဓ ဂ ဵ",
                "ဇ ဌ ဃ ဠ ၜ ဉ ၞ ဋ"
            ), mapOf(
                "တ" to "တ္တ တ္ထ",
                "အ" to "ဤ ဧ ဩ ဪ",
                "ပ" to "ပ္ပ",
                "က" to "ဦ က္က က္ခ",
                "ၚ" to "င ၚ် ၚ်္",
                "စ" to "ဈ",
                "ေ" to "ော ေါ ေဲ",
                "ိ" to "ို",
                "်" to "က် ၚ် န် မ် တ် ပ် ္ၚ ္တ ္က",
                "း" to "့",
                "ု" to "ုံ",
                "ဖ" to "င",
                "ခ" to "ၚ် ၚ်္"
            ))
        KAREN -> Keys(listOf(
                "ပ န ယ မ က ါ ၢ ီ လဲၣ် ဧါ",
                "တ ခ ဆ လ ိ ု ူ ဲ မ့ၢ် လီၤ",
                "အ ဂ ၢ် ၣ် ၤ း စ"
            ), listOf(
                "ဒ် ဃ င ၡ ည ဒ ဖ မ် မး ်",
                "ဟ ရ ဧ ာ် ံ ့ ျ ှ ၣ ာ",
                "ဘ သ ထ ဝ ၠ ွ ြ"
            ), mapOf(
                "တ" to "တၢ်",
                "ပ" to "ပှၤ",
                "က" to "ကညီ",
                "အ" to "အိၣ်",
                "လ" to "လၢ",
                "န" to "န့ၣ်",
                "မ" to "မ့ၢ်",
                "ၢ" to "ၢ်",
                "ဂ" to "ဂ့ၤ",
                "စ" to "စံး",
                "ခ" to "ခါ"
            ))
        // Eastern Pwo Karen Unicode Team positions adapted to ten columns. See PwoKeyboards.txt.
        EASTERN_PWO -> Keys(listOf(
                "ဍ ဝ ဏ ရ ၜ ဟ ္ ႋ ၯ ၰ",
                "ဆ တ န မ အ ပ က င သ စ",
                "ေ ျ ိ ် ါ ့ ြ ု ူ း",
                "ဖ ထ ခ လ ဘ ည ာ ယ"
            ), listOf(
                "ဎ ဠ ဋ ရ ္ၜ ဟ ္တ ႋ ၮ ၰ",
                "ဈ တ ၞ ၟ အ ါဲ ဥ ၚ ဴ စ",
                "ဗ ှ ီ ္ ွ ံ ဲ ဒ ဓ ဂ",
                "ဇ ဌ ဃ ၠ ယှ ဉ ာ ယ"
            ), mapOf(
                "္" to "္က ္ၚ ္စ ္ဍ",
                "ေ" to "ော ေါ ေဲ",
                "ိ" to "ို",
                "ု" to "ုံ"
            ))
        // Western Pwo keeps the mobile consonant rows and puts compound tones on holds.
        WESTERN_PWO -> Keys(listOf(
                "ဆ တ န မ အ ပ က င ၥ စ",
                "ၪ ၩ ီ ၫ ါ ့ ဲ ု ဒ ၧ",
                "ဖ ထ ခ လ ဘ ယ ၭ"
            ), listOf(
                "ၡ ဝ န မ အ ပ က ဧ ဟ ဏ",
                "ျ ှ ိ ၠ ွ ံ ြ ူ ဂ း",
                "ဇ ၦ ဎ ၨ ၬ ရ ည"
            ), mapOf(
                "ၪ" to "ၪ့",
                "ၩ" to "ၩ့",
                "ၫ" to "ၫ့"
            ))
    } }

    val digits get() = if (this == SHAN) "႑႒႓႔႕႖႗႘႙႐" else "၁၂၃၄၅၆၇၈၉၀"

    fun rows(shift: Boolean, numberRow: Boolean): List<List<Key>> = keys.base.mapIndexed { row, line ->
        val upper = keys.shift[row].split(' ')
        line.split(' ').mapIndexed { col, key ->
            val alternate = upper[col]
            if (shift) Key(alternate) else Key(key, buildList {
                if (alternate != key) add(alternate)
                keys.extra[key]?.let { addAll(it.split(' ')) }
                if (row == 0 && !numberRow && col < digits.length) add(digits[col].toString())
            }, singleRowHold = row == 0)
        }
    }

    companion object {
        fun monBackspace(text: String): String {
            val previous = text.getOrNull(text.lastIndex - 1)
            return when {
                text.endsWith('ေ') && previous != null && (base(previous) || previous in "ျြွှၞၟၠ") ->
                    text.dropLast(2) + 'ေ'
                previous == '္' && base(text.last()) -> text.dropLast(2)
                else -> text.dropLast(1)
            }
        }

        fun base(c: Char) = c in 'က'..'ဪ' || c == 'ဿ' || c in 'ၐ'..'ၑ' || c in 'ၚ'..'ၝ' || c == 'ၡ' ||
            c in 'ၥ'..'ၦ' || c in 'ၮ'..'ၰ' ||
            c in 'ၵ'..'ႁ' || c in '\uA9E0'..'\uA9E4' || c in '\uAA60'..'\uAA6F'
        fun letterOrMark(c: Char) = base(c) || c in 'ါ'..'ှ' || c in 'ၞ'..'ၭ' || c in 'ႂ'..'ႋ'
    }

    private fun prebase(c: Char?) = c == 'ေ' || this == SHAN && c == 'ႄ'

    // Keep both signs of ော, ေါ or ေဲ together when inserting a medial or stack.
    private fun vowelLength(text: String): Int = when {
        prebase(text.lastOrNull()) -> 1
        (this == EASTERN_PWO || this == MON) && text.getOrNull(text.length - 2) == 'ေ' &&
            text.last() in "ာါဲ" -> 2
        else -> 0
    }

    // Marks attached to already committed text must stay before the next base.
    private fun waitsForBase(text: String) =
        (prebase(text.firstOrNull()) || text.firstOrNull() == 'ြ') && text.none(::base)

    fun boundary(text: String, key: String): Boolean {
        // In ဆေရေ typed ေ ဆ ေ ရ, only the second ေ waits for ရ.
        if (this == MON && key.startsWith('ေ') && 'ေ' in text) return true
        if (text.isEmpty() || !base(key.first())) return false
        if (text.getOrNull(text.lastIndex - vowelLength(text)) == '္') return false
        return !waitsForBase(text)
    }

    // Anonta ordering. Keep tall AA with ဲ and ံ, and ဥ္ vs ဉ္, literal:
    // both spellings occur in the dictionary.
    private fun monOrdered(c: Char, text: String, vowel: Int): String? {
        val last = text.lastOrNull() ?: return null
        if (last == 'ဥ') {
            if (c == 'ီ') return text.dropLast(1) + 'ဦ'
            if (c == '်' || c == 'ာ') return text.dropLast(1) + 'ဉ' + c
        }
        var offset = 0
        if (c in "ျြွှ") {
            offset = vowel
            val before = text.getOrNull(text.lastIndex - vowel)
            val prior = text.getOrNull(text.lastIndex - vowel - 1)
            if (c == 'ှ' && before == '်' && prior != null && (base(prior) || prior == 'ာ')) {
                offset++
            } else {
                if (c != 'ှ' && before == 'ှ') offset++
                if (c in "ျြ" && text.getOrNull(text.lastIndex - offset) == 'ွ') offset++
            }
        } else if (c == '်' && (last == 'ေ' || text.getOrNull(text.lastIndex - vowel) == 'ၚ')) {
            offset = vowel
        } else if (last in "ဲံ" && c in "ာုူိီဳဵ" || last in "ုူ" && c in "ိီဳဵ" ||
            last == 'ံ' && c == 'ဲ' || last == 'း' && c == 'ဴ') {
            offset = 1
        }
        if (offset == 0) return null
        return text.dropLast(offset) + c + text.takeLast(offset)
    }

    fun append(text: String, key: String): String {
        var result = text
        for (c in key) {
            val vowel = vowelLength(result)
            val medial = c in "ျြွှၞၟၠႂ"
            // Keep the pretyped vowel visible until its base arrives, then
            // apply the same ordering as consonant-first input.
            if (prebase(result.firstOrNull())) {
                if (medial) {
                    result += c
                    continue
                }
                if (base(c) && waitsForBase(result)) {
                    result = append(c.toString(), result)
                    continue
                }
            }
            if (this == MON) {
                val ordered = monOrdered(c, result, vowel)
                if (ordered != null) {
                    result = ordered
                    continue
                }
            }
            val start = result.length - vowel
            result = when {
                base(c) && waitsForBase(result) -> c + result
                vowel > 0 && (medial || c == '္' || base(c) && result.getOrNull(start - 1) == '္') ->
                    result.substring(0, start) + c + result.substring(start)
                else -> result + c
            }
        }
        return result
    }
}
