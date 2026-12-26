package org.eimg.mboard

import org.eimg.mboard.engine.*
import org.junit.Assert.*
import org.junit.Test

class LayoutsTest {
    private val normal = Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), false, "Next")
    @Test fun accessToAllLayersAndCommands() {
        for (my in listOf(true, false)) for (layer in Layer.entries) for (shift in Shift.entries) {
            val rows = normal.copy(my = my, layer = layer, shift = shift).rows()
            val keys = rows.flatten()
            val switch = if (layer == Layer.NUMPAD) Command.DIGITS else Command.LANGUAGE
            for (c in listOf(Command.ENTER, Command.SPACE, Command.DELETE, switch)) {
                assertEquals(1, keys.count { it.command == c })
            }
            assertTrue(rows.all { it.isNotEmpty() && it.size <= 10 })
            assertTrue(keys.all { it.label.isNotBlank() && it.weight >= 1f })
        }
        val keys = normal.rows().flatten().associateBy { it.label }
        assertEquals("ုံး", keys.getValue("ုံ").choices.first())
        assertTrue("က္ခ" in keys.getValue("က").choices)
        assertEquals("္", keys.getValue("်").choices.first())
        for (shift in Shift.entries) {
            val accented = normal.copy(my = false, shift = shift).rows().dropLast(1)
                .flatten().filter { it.choices.isNotEmpty() }
            val expected = if (shift == Shift.OFF) mapOf(
                "a" to "ăàáāäâã", "e" to "éèēêë", "i" to "íìïîī", "o" to "öòōóôøõø̀ǿ", "u" to "ŭùúüûū",
                "c" to "ç", "n" to "ñ", "s" to "ß", "v" to "v̀v́", "t" to "ṭ"
            ) else mapOf(
                "A" to "ĂÀÁĀÄÂÃ", "E" to "ÉÈĒÊË", "I" to "ÍÌÏÎĪ", "O" to "ÖÒŌÓÔØÕØ̀Ǿ", "U" to "ŬÙÚÜÛŪ",
                "C" to "Ç", "N" to "Ñ", "S" to "ẞ", "V" to "V̀V́", "T" to "Ṭ"
            )
            assertEquals(expected, accented.associate { it.label to it.choices.joinToString("") })
            val v = accented.single { it.label == "v" || it.label == "V" }
            assertEquals(if (shift == Shift.OFF) listOf("v̀", "v́") else listOf("V̀", "V́"), v.choices)
            assertTrue(v.holdOnly)
            assertEquals(9, accented.single { it.label.equals("o", true) }.choices.size)
            assertTrue(accented.all { it.singleRowHold })
        }
        val numbers = normal.copy(numberRow = true).rows()
        assertEquals("1", numbers.first().first().choices.single())
    }

    @Test fun pwoInventoryAndHolds() {
        val lines = javaClass.getResourceAsStream("/Pwo.tsv")!!.bufferedReader().use { it.readLines() }
        for (line in lines) {
            val (code, required) = line.split('\t')
            val language = RegionalLanguage.entries.single { it.code == code }
            assertFalse(language.hasDictionary)
            assertTrue(required.all(RegionalLanguage::letterOrMark))
            for (numbers in listOf(false, true)) {
                val rows = language.rows(shift = false, numberRow = numbers)
                val widths = if (language == RegionalLanguage.EASTERN_PWO) listOf(10, 10, 10, 8) else listOf(10, 10, 7)
                assertEquals(widths, rows.map { it.size })
                val keys = rows.flatten()
                val outputs = keys.flatMap { listOf(it.label) + it.choices }
                for (c in required) assertTrue(c.toString(), c.toString() in outputs)
                for ((key, digit) in rows.first().zip(language.digits.toList())) {
                    assertEquals(!numbers, key.choices.lastOrNull() == digit.toString())
                }
                val shifted = language.rows(shift = true, numberRow = numbers).flatten()
                for ((key, upper) in keys.zip(shifted)) {
                    if (key.label != upper.label) assertEquals(upper.label, key.choices.first())
                }
                if (language == RegionalLanguage.WESTERN_PWO) {
                    assertEquals("ၦ", keys.single { it.label == "ထ" }.choices.first())
                    assertEquals(listOf("ျ", "ၪ့"), keys.single { it.label == "ၪ" }.choices)
                }
            }
        }
    }

    @Test fun monDirectKeysAndStacks() {
        for (numbers in listOf(false, true)) {
            val layout = normal.copy(regional = RegionalLanguage.MON, numberRow = numbers)
            val rows = layout.rows().drop(if (numbers) 1 else 0)
            val upper = layout.copy(shift = Shift.ONCE).rows().drop(if (numbers) 1 else 0)
            fun letters(lines: List<List<Key>>) = lines.take(3).map { row ->
                row.filter { it.command == Command.TYPE }.joinToString(" ") { it.label }
            }
            assertEquals(listOf("ဆ တ န မ အ ပ က ၚ သ စ ဟ", "ေ ျ ိ ် ါ ဴ ြ ု ူ း ဍ", "ဖ ထ ခ လ ဘ ည ာ ယ"), letters(rows))
            assertEquals(listOf("ၛ ဝ ဣ ၟ ဳ ၠ ဥ ၝ ဿ ဏ ဨ", "ဗ ှ ီ ္ ွ ံ ဲ ဒ ဓ ဂ ဵ", "ဇ ဌ ဃ ဠ ၜ ဉ ၞ ဋ"), letters(upper))
            val keys = rows.flatten().associate { it.label to it.choices }
            assertEquals(listOf("ၝ", "င", "ၚ်", "ၚ်္") + if (numbers) emptyList() else listOf("၈"), keys["ၚ"])
            assertEquals(listOf("ဨ"), keys["ဟ"])
            assertTrue(keys.getValue("်").containsAll(listOf("္ၚ", "္တ", "္က")))
            val ra = rows.last().single { it.label == "ရ" }
            assertTrue(ra.singleRowHold)
            assertEquals("။", ra.choices.first())
            assertEquals(listOf("၊", "။", "၎", "ၐ", "ၑ", "ဎ", "ဩ"),
                ra.choices.takeLast(ra.leadingHoldChoices) + ra.choices.dropLast(ra.leadingHoldChoices))
            assertEquals("္", keys["်"]?.first())
            for ((line, end) in listOf(rows.last() to "ရ", upper.last() to "။")) {
                val space = line.indexOfFirst { it.command == Command.SPACE }
                assertEquals("၊", line[space - 2].label)
                assertTrue(line[space - 2].emojiShortcut)
                assertEquals(Command.LANGUAGE, line[space - 1].command)
                assertEquals(end, line[space + 1].label)
            }
        }
    }

    @Test fun shanSlideChoicesPreserveShortHoldsAndDigits() {
        val punctuation = normal.rows().last().single { it.label == "။" }.choices
        for (numbers in listOf(false, true)) {
            val keys = normal.copy(regional = RegionalLanguage.SHAN, numberRow = numbers)
                .rows().flatten().associate { it.label to it.choices }
            assertEquals(if (numbers) listOf("ꩡ", "ၹ") else listOf("ꩡ", "ၹ", "႑"), keys["ၸ"])
            assertEquals(listOf("ၾ", "႟"), keys["ၺ"])
            assertEquals(punctuation + "ꧦ", keys["။"])
        }
        assertEquals(punctuation, normal.copy(regional = RegionalLanguage.KAREN).rows().last().single { it.label == "။" }.choices)
        assertEquals(punctuation, normal.copy(regional = RegionalLanguage.MON, shift = Shift.ONCE)
            .rows().last().single { it.label == "။" }.choices)
    }

    @Test fun burmeseOutputsRemainReachableWithExtensions() {
        fun Layout.outputs() = listOf(Shift.OFF, Shift.ONCE).flatMap { state ->
            copy(shift = state).rows().flatten().filter { it.command == Command.TYPE }
                .flatMap { it.choices + it.label }
        }.toSet()
        val flags = listOf(false, true)
        for (numbers in flags) {
            val base = normal.copy(numberRow = numbers)
            val standard = base.outputs()
            for (pali in flags) for (paO in flags) {
                val layout = base.copy(paliSanskrit = pali, regional = if (paO) RegionalLanguage.PA_O else null)
                val values = layout.outputs()
                assertEquals(layout.toString(), emptySet<String>(), standard - values)
                assertEquals(emptySet<String>(), values.intersect(setOf("ႎ", "ဴ", "ႇ", "ႈ")))
                assertEquals(paO, "ႏ" in values)
            }
        }
    }

    @Test fun paOTonesAndShortcutsChangeOnlyTheTopLetterRow() {
        for (pali in listOf(true, false)) for (numbers in listOf(true, false)) {
            val base = normal.copy(paliSanskrit = pali, numberRow = numbers)
            val paO = base.copy(regional = RegionalLanguage.PA_O)
            val index = if (numbers) 1 else 0
            val original = base.rows()
            val rows = paO.rows()
            assertEquals("ပအိုဝ်ႏ", rows.last().single { it.command == Command.SPACE }.label)
            run {
                val enabled = base.copy(regional = RegionalLanguage.TA_ANG)
                val keys = enabled.rows().drop(index)
                assertEquals("ဟံမ်းတအာင်း", keys.last().single { it.command == Command.SPACE }.label)
                assertEquals("ဈ ဝ ဋ ဴ ော ဪ ရ ဂ ဟ ၏".split(" "), keys[0].map { it.label })
                assertEquals(listOf("ုံ") + original[index][3].choices, keys[0][3].choices)
                assertEquals(original[index][6], keys[0][6])
                assertEquals(original[index][7], keys[0][7])
                assertEquals(0, keys.flatten().count { it.label == "ႏ" })
                assertEquals(1, keys.flatten().flatMap { it.choices }.count { it == "ႏ" })
                assertEquals("ႎ", keys[1][8].label)
                assertEquals(listOf("သ") + original[index + 1][8].choices, keys[1][8].choices)
                val shifted = enabled.copy(shift = Shift.ONCE).rows().drop(index)
                for (row in 1..3) for ((key, upper) in keys[row].zip(shifted[row])) {
                    if (key.command == Command.TYPE) assertEquals(key.label, upper.label, key.choices.firstOrNull())
                }
                assertEquals("သ", enabled.copy(shift = Shift.ONCE).rows()[index + 1][8].label)
                assertEquals(original[index + 2][5].choices + "ႇ", keys[2][5].choices)
                assertEquals(original[index + 2][7], keys[2][7])
                assertEquals(if (numbers) "င်္" else "၄", shifted[0][3].label)
                assertEquals(listOf("ႏ") + original[index + 2][9].choices + "ႈ", keys[2][9].choices)
                for ((key, tone) in listOf("ည" to "ႇ", "ယ" to "ႈ")) {
                    val prior = original[index + 3].single { it.label == key }
                    assertEquals(listOf(tone) + prior.choices, keys[3].single { it.label == key }.choices)
                }
            }
            val top = rows[index]
            assertEquals("ဈ ဝ ႏ ုံ ော ဪ ရ ဂ ဟ ꩻ".split(" "), top.map { it.label })
            assertEquals(original.drop(index + 1).dropLast(1), rows.drop(index + 1).dropLast(1))
            for ((i, key) in top.withIndex()) {
                val prior = original[index][i]
                val choices = prior.choices.toMutableList()
                if (i == 2 || i == 9) choices.add(0, prior.label)
                if (i == 6 || i == 7) choices.add(if (numbers) choices.size else choices.lastIndex,
                    if (i == 6) "့ႏ" else "ုဲ")
                assertEquals(choices, key.choices)
            }
            for (other in listOf(base.copy(shift = Shift.ONCE), base.copy(layer = Layer.SYMBOLS), base.copy(layer = Layer.NUMPAD))) {
                fun Layout.keys() = rows().flatten().filter { it.command != Command.SPACE }
                assertEquals(other.keys(), other.copy(regional = RegionalLanguage.PA_O).keys())
            }
        }
    }

    @Test fun paliSanskritExtendsOnlyTheBurmeseSlideMenus() {
        for (numbers in listOf(false, true)) {
            val layout = normal.copy(numberRow = numbers)
            val everyday = layout.rows().flatten().associate { it.label to it.choices }
            val extended = layout.copy(paliSanskrit = true).rows().flatten().associate { it.label to it.choices }
            assertEquals(everyday.keys, extended.keys)
            everyday.forEach { (label, choices) ->
                val more = extended.getValue(label)
                assertEquals(choices.firstOrNull(), more.firstOrNull())
                assertTrue(more.containsAll(choices))
                assertEquals(more.distinct(), more)
            }
            assertEquals("ဏ္ဍ တ္တ တ္ထ".split(' '), everyday["တ"])
            assertEquals("ဏ္ဍ တ္တ တ္ထ တွ".split(' '), extended["တ"])
            assertEquals("ဣ န္တ န္ထ န္ဒ န္ဓ န္န".split(' '), everyday["န"])
            assertEquals("ဣ န္တ န္တွ န္ထ န္ဒ န္ဓ န္န".split(' '), extended["န"])
            assertEquals(listOf("ဿ"), everyday["သ"])
            assertEquals(listOf("ဓ", "ူး", "ူ့"), everyday["ူ"])
            assertEquals(listOf("ဤ"), everyday["အ"])
            assertEquals(listOf("ဤ"), extended["အ"])
            assertEquals(if (numbers) listOf("ုံး") else listOf("ုံး", "၄"), everyday["ုံ"])
            assertEquals("င်္", everyday.getValue("င")[1])
            assertEquals(if (numbers) "င်္" else "၄", layout.copy(shift = Shift.ONCE).rows()[if (numbers) 1 else 0][3].label)
            for (key in listOf("ဈ", "ထ", "ခ", "ာ", "ယ")) {
                assertFalse(everyday.getValue(key).any { it in "![]{}.,/?" })
            }
            assertFalse("မ္ဖ" in everyday.getValue("မ"))
            assertFalse("ရ်္" in everyday.getValue("ရ"))
            assertTrue("မ္ဖ" in extended.getValue("မ"))
            assertEquals("ၒ ၓ ၖ ၗ ရ်္ ၑ".split(' ') + if (numbers) emptyList() else listOf("၇"), extended["ရ"])
            assertEquals("ၔ ၕ ၘ ၙ".split(' '), extended.getValue("လ").takeLast(4))
            assertTrue("ၐ" in extended.getValue("ယ"))
            for ((key, values) in mapOf("ော" to "ေါ် ော့ ေါ့", "ါ" to "ဲ့", "ြ" to "ြီ ြီး",
                    "ိ" to "ိုင် ိုက်")) {
                assertTrue(everyday.getValue(key).containsAll(values.split(' ')))
            }
        }
    }

    @Test fun numericAndEmail() {
        val pad = normal.copy(field = FieldRules(Field.NUMBER, decimal = true), decimalMark = ",")
        assertEquals("123456789,0⌫Next", pad.rows().flatten().joinToString("") { it.label })
        for (field in listOf(FieldRules(Field.NUMBER, true), FieldRules(Field.DATE, true),
            FieldRules(Field.PHONE, true), FieldRules(Field.NUMBER, true, decimal = true, signed = true))) {
            val rows = normal.copy(field = field).rows()
            assertEquals(listOf("123", "456", "789"), rows.take(3).map { row ->
                row.joinToString("") { it.label }
            })
            assertEquals("0", rows[3][1].label)
            assertEquals(1, rows.flatten().count { it.command == Command.DELETE })
            assertEquals(1, rows.flatten().count { it.command == Command.ENTER })
        }
        val email = normal.copy(field = FieldRules(Field.EMAIL))
        assertTrue(email.rows().last().any { it.label == "@" })
    }

    @Test fun adjustableHeightReservesHostSpaceAndKeepsTheToolbarFixed() {
        for ((width, height) in listOf(360 to 800, 480 to 320, 600 to 600, 840 to 1280)) {
            for (rows in 5..6) {
                val levels = (75..150 step 5).map { Dimensions.forWindow(width, height, rows, it) }
                assertTrue(levels.zipWithNext().all { (a, b) -> b.row >= a.row })
                assertEquals(1, levels.map { it.toolbar }.distinct().size)
                assertEquals(1, levels.map { it.font }.distinct().size)
                val largest = levels.last()
                val board = largest.row * rows + largest.toolbar + 4
                if (Dimensions.tablet(width, height)) assertTrue(board + Dimensions.SEARCH_RESULTS <= height * .55)
                else assertTrue(board < height * .70)
            }
        }
    }

    @Test fun tabletScalingKeepsRoomForSearchAndDoesNotMagnifyTallerLabels() {
        for (width in listOf(600, 720, 800, 1000, 1280, 1600)) {
            for (height in listOf(600, 640, 720, 800, 960, 1200, 1600)) {
                for (rows in 4..6) {
                    val normal = Dimensions.forWindow(width, height, rows, false)
                    val tall = Dimensions.forWindow(width, height, rows, true)
                    assertTrue(tall.row in normal.row..(normal.row * 1.2 + .5).toInt())
                    assertEquals(normal, tall.copy(row = normal.row))
                    assertTrue(tall.row * rows + tall.toolbar + 4 + 48 <= height * .55)
                }
            }
        }
        val portrait = Dimensions.forWindow(800, 1200, 5, false)
        assertEquals(56, portrait.row)
        assertEquals(67, Dimensions.forWindow(800, 1200, 5, true).row)
        assertEquals(portrait, Dimensions.forWindow(800, 1200, 6, false))
        val large = Dimensions.forWindow(1000, 1200, 5, false)
        assertTrue(large.font > portrait.font && large.keyScale > portrait.keyScale)
        assertEquals(large, Dimensions.forWindow(1500, 1200, 5, false))
    }

    @Test fun adaptiveBounds() {
        for (height in listOf(320, 390, 480, 730, 960, 1440)) {
            for (count in 4..6) {
                val sizes = Dimensions.forWindow(360, height, count, true)
                assertTrue(sizes.row >= 27)
                assertTrue(sizes.row * count + sizes.toolbar + 8 < height * 0.7)
            }
        }
    }
}
