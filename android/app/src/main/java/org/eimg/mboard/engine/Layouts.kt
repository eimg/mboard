package org.eimg.mboard.engine

import kotlin.math.roundToInt

internal enum class Layer { LETTERS, SYMBOLS, MORE, NUMPAD }
internal enum class Shift { OFF, AUTO, ONCE, LOCKED }
internal enum class Command { TYPE, SHIFT, DELETE, LANGUAGE, SPACE, ENTER, SYMBOLS, MORE, LETTERS, NUMPAD, DIGITS }
internal data class Key(
    val label: String, val choices: List<String> = emptyList(), val command: Command = Command.TYPE,
    val name: String = label, val weight: Float = 1f, val active: Boolean = false,
    val locked: Boolean = false, val emojiShortcut: Boolean = false, val numpadShortcut: Boolean = false,
    val singleRowHold: Boolean = false, val leadingHoldChoices: Int = 0, val holdOnly: Boolean = false,
    val holdWidthInCells: Int? = null
)

internal data class Layout(
    val my: Boolean, val layer: Layer, val shift: Shift, val field: FieldRules,
    val numberRow: Boolean, val action: String, val decimalMark: String = ".",
    val languageSwitch: Boolean = true, val myanmarDigits: Boolean = false,
    val paliSanskrit: Boolean = false,
    val regional: RegionalLanguage? = null, val nextLanguage: String? = null
) {
    val numeric get() = field.numeric
    fun rows(): List<List<Key>> = Layouts.rows(this)
}

internal data class Dimensions(val row: Int, val toolbar: Int, val font: Int, val keyScale: Float = 1f) {
    companion object {
        private const val MIN_TABLET_SIZE = 600
        const val MAX_TABLET_WIDTH = 1000
        const val WIDE_PANEL_WIDTH = 680
        const val SEARCH_RESULTS = 48

        fun tablet(width: Int, height: Int) = minOf(width, height) >= MIN_TABLET_SIZE

        fun forWindow(width: Int, height: Int, rows: Int, taller: Boolean): Dimensions =
            forWindow(width, height, rows, if (taller) 120 else 100)

        fun forWindow(width: Int, height: Int, rows: Int, heightPercent: Int): Dimensions {
            val percent = heightPercent.coerceIn(75, 150)
            if (tablet(width, height)) {
                val growth = (width.coerceAtMost(MAX_TABLET_WIDTH) - MIN_TABLET_SIZE).toFloat() /
                    (MAX_TABLET_WIDTH - MIN_TABLET_SIZE)
                val bar = 44 + (4 * growth).roundToInt()
                val desired = 48 + (16 * growth).roundToInt()
                // Keep typing and search rows identical. Reserve results before spending
                // spare height on larger keys, and keep at least 45% for the host.
                val fixed = bar + 4
                val limit = height * 55 / 100 - SEARCH_RESULTS
                val standard = minOf(desired, (minOf(height * 46 / 100, limit) - fixed) / rows)
                val size = minOf((standard * percent / 100f).roundToInt(), (limit - fixed) / rows)
                    .coerceAtLeast(minOf(27, standard))
                val font = minOf(22 + (6 * growth).roundToInt(), standard * 52 / 100)
                return Dimensions(size, bar, font, maxOf(1f, font / 21f))
            }

            val scale = ((width - 480) / 35).coerceIn(0, 14)
            val bar = (height / 12).coerceIn(34, 40) + scale / 2
            val desired = 44 + scale
            val standardBudget = if (height < 500) 62 else 43
            fun available(budget: Int) = ((height * budget / 100 - bar - 8) / rows).coerceAtLeast(27)
            val standard = minOf(desired, available(standardBudget))
            // Keep the previous 52dp Taller preset and reserve space for the host.
            val budget = if (height < 500) 62 else 43 + (percent - 100).coerceAtLeast(0) * 3 / 10
            val size = minOf(standard * percent / 100, available(budget)).coerceAtLeast(27)
            return Dimensions(size, bar, minOf(21 + scale / 2, standard * 52 / 100))
        }
    }
}

/** MBoard Core/KeyboardLegends.swift. The first alternate is the default. */
internal object Layouts {
    private val base = listOf(
        "ဈ ဝ ဋ ုံ ော ဪ ရ ဂ ဟ ၏", "ဆ တ န မ အ ပ က င သ စ",
        "ေ ျ ိ ် ါ ့ ြ ု ူ း", "ဖ ထ ခ လ ဘ ည ာ ယ"
    ).map { it.split(' ') }
    private val upper = listOf(
        "၁ ၂ ၃ ၄ ၅ ၆ ၇ ၈ ၉ ၀", "ဍ ဏ္ဍ ဣ ၎င်း ဤ ၌ ဥ ၍ ဿ ဏ",
        "ဗ ှ ီ ္ ွ ံ ဲ ဒ ဓ ဏ္ဌ", "ဇ ဌ ဃ ဠ ဎ ဉ ဦ ဧ"
    ).map { it.split(' ') }
    private val topShift = "ဍ္ဎ ကျပ် ဋ္ဌ င်္ ေါ ဩ ၒ ၔ ၐ".split(" ")
    // Keep the original top-row keys on a short hold of the corresponding tone.
    private val paOTones = mapOf("ဋ" to "ႏ", "၏" to "ꩻ")
    private val taAngKeys = mapOf("သ" to "ႎ", "ုံ" to "ဴ")
    private val taAngTones = mapOf("ည" to "ႇ", "ယ" to "ႈ", "း" to "ႏ")
    private val paOShortcuts = mapOf("ရ" to "့ႏ", "ဂ" to "ုဲ")
    // Include shifted compounds when sizing the base layer so switching Shift cannot move its baseline.
    val burmeseLegends = (base.flatten() + upper.flatten() + topShift + paOTones.values + taAngTones.values + taAngKeys.values).distinct()

    // Slide choices follow the default alternate. Keep the order in sync with KeyboardLegends.
    private val additionalHolds = mapOf(
        "ဈ" to "ဍ္ဍ",
        "ဋ" to "ဋ္ဋ",
        "ုံ" to "ိံ",
        "ော" to "ော် ေါ် ော့ ေါ့",
        "ရ" to "ၓ ၖ ၗ ရ်္ ၑ",
        "ဂ" to "ဂ္ဂ ဂ္ဃ",
        "ဟ" to "ဟ္မ ဟ္ဝ",
        "ဆ" to "ဍ္ဍ ဍ္ဎ",
        "တ" to "တ္တ တ္ထ တွ",
        "န" to "န္တ န္တွ န္ထ န္ဒ န္ဓ န္န",
        "မ" to "မ္ပ မ္ဖ မ္ဗ မ္ဘ မ္မ",
        "ပ" to "ပ္ပ ပ္ဖ",
        "က" to "က္က က္ခ က္လ",
        "င" to "င်္ င်္က င်္ခ င်္ဂ င်္ဃ",
        "သ" to "သ္တ သ္န သ္မ",
        "စ" to "စ္စ စ္ဆ ဏ္ဋ ဏ္ဌ ဏ္ဍ ဏ္ဏ",
        "ေ" to "ဗ္ဗ ဗ္ဘ",
        "ျ" to "ျွ ျှ ွှ",
        "ိ" to "ို ို့ ိုး ိုင် ိုက် ိံ",
        "်" to "က် င် စ် ည် တ် န် ပ် မ် ယ်",
        "ါ" to "ါ် ဲ့",
        "့" to "င့် ည့် န့် မ့်",
        "ြ" to "ြွ ြှ ြီ ြီး",
        "ု" to "ဒ္ဒ ဒ္ဓ ဒ္မ",
        "ူ" to "ူး ူ့",
        "း" to "င်း ည်း ဉ်း န်း မ်း",
        "ဖ" to "ဇ္ဇ ဇ္ဈ",
        "လ" to "လ္လ က္လ ၔ ၕ ၘ ၙ",
        "ည" to "ဉ္စ ဉ္ဆ ဉ္ဇ ဉ္ဈ",
        "ယ" to "ၐ"
    ).mapValues { it.value.split(' ') }
    // Filter only the slide choices. Shift and brief holds keep their existing positions.
    private val paliSanskritOnly = setOf(
        "ဍ္ဍ", "ဍ္ဎ", "ဋ္ဋ", "ိံ", "ဟ္ဝ", "တွ", "န္တွ", "မ္ဖ", "က္လ", "သ္တ", "သ္န", "သ္မ",
        "ဏ္ဋ", "ဒ္မ", "ဉ္ဆ", "ဉ္ဈ", "ၓ", "ၖ", "ၗ", "ရ်္", "ၑ", "ၔ", "ၕ", "ၘ", "ၙ", "ၐ"
    )
    private val everydayHolds = additionalHolds.mapValues { (_, values) -> values.filterNot(paliSanskritOnly::contains) }

    // First choice is the short hold. Keep in sync with iOS KeyboardLegends.
    // Keep each base and tone together as a single choice, including decomposed accents.
    private val accents = mapOf(
        'a' to listOf("ă", "à", "á", "ā", "ä", "â", "ã"), 'e' to listOf("é", "è", "ē", "ê", "ë"),
        'i' to listOf("í", "ì", "ï", "î", "ī"), 'o' to listOf("ö", "ò", "ō", "ó", "ô", "ø", "õ", "ø̀", "ǿ"),
        'u' to listOf("ŭ", "ù", "ú", "ü", "û", "ū"), 'v' to listOf("v̀", "v́"),
        'c' to listOf("ç"), 'n' to listOf("ñ"), 's' to listOf("ß"), 't' to listOf("ṭ")
    )
    private const val digits = "1234567890"
    private const val localDigits = "၁၂၃၄၅၆၇၈၉၀"
    private fun command(c: Command, label: String, name: String, width: Float, on: Boolean = false) =
        Key(label, command = c, name = name, weight = width, active = on)
    private val erase = command(Command.DELETE, "⌫", "Delete", 1.38f)
    private fun enter(label: String, width: Float = 1.8f) =
        command(Command.ENTER, label, if (label == "↵") "Return" else label, width, true)
    private fun characters(line: String) = line.map { Key(it.toString()) }
    private fun english(upper: Boolean) = listOf("qwertyuiop", "asdfghjkl", "zxcvbnm").map { line ->
        fun letter(s: String) = when {
            !upper -> s
            s == "ß" -> "ẞ"
            else -> s.uppercase()
        }
        line.map {
            Key(letter(it.toString()), accents[it].orEmpty().map(::letter), singleRowHold = true,
                leadingHoldChoices = when (it) {
                    'o' -> 2
                    'i', 'u' -> 1
                    else -> 0
                },
                holdOnly = it == 'v',
                holdWidthInCells = when (it) {
                    'a' -> 6
                    'o' -> 8
                    else -> null
                })
        }
    }
    fun myanmarRows(shift: Boolean, numbers: Boolean, paliSanskrit: Boolean, regional: RegionalLanguage? = null) =
        base.mapIndexed { row, keys ->
            val taAng = regional == RegionalLanguage.TA_ANG
            val paO = regional == RegionalLanguage.PA_O
            keys.mapIndexed letter@{ column, text ->
                val shifted = if (row == 0 && numbers) topShift.getOrNull(column) ?: text else upper[row][column]
                val taAngTone = if (taAng) taAngTones[text] else null
                if (shift) return@letter Key(if (taAng && text == "သ") text else taAngTone ?: shifted)
                val replacement = when {
                    taAng -> taAngKeys[text]
                    paO -> paOTones[text]
                    else -> null
                }
                Key(replacement ?: text, buildList {
                    if (replacement != null) add(text)
                    if (taAngTone != null) add(taAngTone)
                    // Shift preserves ကျပ် and kinzi even when the brief hold differs.
                    when {
                        text == "ဝ" -> { add("ွ"); add("ကျပ်") }
                        text == "ုံ" -> add("ုံး")
                        row == 0 -> topShift.getOrNull(column)?.let { add(it) }
                        else -> add(shifted)
                    }
                    val holds = if (paliSanskrit) additionalHolds else everydayHolds
                    addAll(holds[text].orEmpty())
                    if (paO) paOShortcuts[text]?.let { add(it) }
                    if (taAng && text == "့") add("ႇ")
                    if (taAng && text == "း") add("ႈ")
                    if (row == 0 && !numbers) add(shifted)
                }, singleRowHold = row == 0)
            }
        }

    val numpadKey = command(Command.NUMPAD, "Numpad", "Show numpad", 2f)
    private fun lettersKey(my: Boolean) = command(Command.LETTERS, if (my) "ကခဂ" else "ABC", "Letters", 1.5f)

    private fun numpad(layout: Layout): List<List<Key>> = with(layout) {
        val d = if (myanmarDigits) localDigits else digits
        val zero = d.last().toString()
        fun digit(text: String, choices: List<String> = emptyList()) = Key(text, choices, weight = 1.55f)
        fun row(operator: String, start: Int, end: Key) =
            listOf(Key(operator)) + d.substring(start, start + 3).map { digit(it.toString()) } + end
        val toggle = command(Command.DIGITS, if (myanmarDigits) "123" else "၁၂၃",
            if (myanmarDigits) "Use English digits" else "Use Myanmar digits", 1.5f, true)
        listOf(
            row("+", 0, Key("ကျပ်", listOf("Ks", "MMK", "$", "฿"))),
            row("-", 3, Key(",")),
            row("×", 6, Key("=")),
            listOf(Key("÷"), digit(zero.repeat(2), listOf(zero.repeat(3))), digit(zero), digit("."), erase.copy(weight = 1f)),
            listOf(lettersKey(my), command(Command.SYMBOLS, "!?#", "Symbols", 1.5f), toggle,
                command(Command.SPACE, regional?.title ?: if (my) "မြန်မာ" else "English", "Space", 4f), enter(action))
        )
    }

    private fun pad(layout: Layout): List<List<Key>> {
        val field = layout.field
        val lines = listOf("123", "456", "789").map(::characters)
        val delete = erase.copy(weight = 1f)
        val done = enter(layout.action, 1f)
        val zero = Key("0")
        // Keep digits in fixed columns, including in signed and decimal fields.
        val bottom = when {
            field.field == Field.PHONE -> listOf(
                listOf(Key("*"), zero, Key("#")), listOf(Key("+"), delete, done))
            field.field == Field.DATE -> listOf(
                listOf(Key("/"), zero, Key("-")), listOf(Key(":"), delete, done))
            field.signed && field.decimal -> listOf(
                listOf(Key("-"), zero, Key(layout.decimalMark)), listOf(delete, done))
            field.signed || field.decimal -> listOf(
                listOf(Key(if (field.decimal) layout.decimalMark else "-"), zero, delete), listOf(done))
            else -> listOf(listOf(delete, zero, done))
        }
        return lines + bottom
    }

    // The ordinary ten-letter row is stable across Shift, symbols and number rows.
    fun sizingRow(my: Boolean) = if (my) myanmarRows(false, false, paliSanskrit = false)[1] else english(false)[0]

    fun rows(layout: Layout): List<List<Key>> = with(layout) {
        if (numeric) return pad(this)
        if (layer == Layer.NUMPAD) return numpad(this)
        val letters = layer == Layer.LETTERS
        val more = layer == Layer.MORE
        val local = my && letters
        val rows = mutableListOf<List<Key>>()
        if (letters && numberRow) {
            rows += when {
                shift == Shift.ONCE -> characters("!@#$%^&*()")
                my -> (regional?.digits ?: localDigits).mapIndexed { i, digit -> Key(digit.toString(), listOf(digits[i].toString())) }
                else -> characters(digits)
            }
        }
        val lines = when {
            more -> listOf("~\u0060±•√π÷×\u00a7∆", "£¢€¥^°=≠…—", "%©®™✓\\|").map(::characters)
            !letters -> listOf(if (my) regional?.digits ?: localDigits else digits, "@#\$_&-+()/",
                "=%<>[]{}", "*\"':;!?").map(::characters)
            regional != null -> regional.rows(shift != Shift.OFF, numberRow, paliSanskrit)
            my -> myanmarRows(shift != Shift.OFF, numberRow, paliSanskrit)
            else -> english(shift != Shift.OFF)
        }
        rows += lines.dropLast(1).mapIndexed { index, line ->
            if (layer == Layer.SYMBOLS && index == 2) listOf(numpadKey) + line else line
        }
        val modifier = if (letters) Key("Shift", command = Command.SHIFT, weight = 1.35f,
            active = shift != Shift.OFF, locked = shift == Shift.LOCKED)
            else if (more) command(Command.MORE, "123", "First symbols", 1.4f)
            else command(Command.MORE, "÷×", "More symbols", 1.4f)
        rows += listOf(modifier) + lines.last() + erase
        val punctuation = when {
            more -> "≤"
            !letters -> ","
            field.field == Field.EMAIL -> "@"
            field.field == Field.URL -> "/"
            local -> "၊"
            else -> ","
        }
        val end = when {
            // Show ၊ first in Anonta's strip while keeping ။ on a short hold.
            letters && regional == RegionalLanguage.MON && shift == Shift.OFF ->
                Key("ရ", listOf("။", "၎", "ၐ", "ၑ", "ဎ", "ဩ", "၊"), singleRowHold = true, leadingHoldChoices = 1)
            more -> Key("≥")
            // Right-side grids fill from the bottom right, starting at the default.
            local -> Key("။", buildList {
                addAll(listOf(".", ",", "?", "!", ":", ";"))
                if (regional == RegionalLanguage.SHAN) add("ꧦ")
            })
            else -> Key(".", listOf(",", "?", "!", ":", ";", "@", "#", "/",
                "&", "%", "+", "\"", "-", "'", "(", ")"))
        }
        val spaceWeight = if (languageSwitch) 3.8f else 5f
        rows += listOfNotNull(
            if (letters) Key("?123", command = Command.SYMBOLS, name = "Symbols", weight = 1.5f, numpadShortcut = true)
            else lettersKey(my),
            Key(punctuation, emojiShortcut = letters && !field.sensitive),
            Key("Switch to " + (nextLanguage ?: if (my) "English" else "Burmese"),
                command = Command.LANGUAGE, weight = 1.2f, active = true).takeIf { languageSwitch },
            command(Command.SPACE, regional?.title ?: if (my) "မြန်မာ" else "English", "Space", spaceWeight),
            end, enter(action)
        )
        rows
    }
}
