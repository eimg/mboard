package org.eimg.mboard

import org.eimg.mboard.engine.*
import org.junit.Assert.assertEquals
import org.junit.Test

class SessionTest {
    private class Field : Editor {
        var value = "A  Z"
        var left = 2
        var right = 2
        var marked = -1
        var writes = 0
        var marks = 0
        var accept = true
        val session = Session(this).apply { begin(2, false) }

        fun select(a: Int, b: Int = a) {
            left = a
            right = b
            session.selection(a, b, marked, if (marked < 0) -1 else b)
        }

        override fun finish() { marked = -1 }
        override fun mark(value: String): Boolean {
            marks++
            if (marked < 0) marked = left
            left = marked
            commit(value)
            return accept
        }
        override fun commit(value: String) {
            writes++
            this.value = this.value.replaceRange(left, right, value)
            left += value.length
            right = left
        }
        override fun delete() {
            if (left == right && left > 0) left = value.offsetByCodePoints(left, -1)
            commit("")
        }
        fun tap(keys: String) = keys.split(" ").forEach {
            if (it == "⌫") session.backspace() else session.type(it, context = value.take(left))
            select(left)
        }
    }

    @Test fun regionalMarksAfterCommittedTextStayOnTheirOriginalBase() {
        for ((language, input, expected) in listOf(
            Triple(RegionalLanguage.SHAN, "မ ႂ်|ႇ သ", "မႂ်ႇသ"),
            Triple(RegionalLanguage.MON, "ဂ ် ှ", "ဂှ်"),
            Triple(RegionalLanguage.MON, "ဥ ီ", "ဦ"),
            Triple(RegionalLanguage.MON, "ဥ ာ", "ဉာ"),
            Triple(RegionalLanguage.MON, "ဥ ်", "ဉ်"),
            Triple(RegionalLanguage.MON, "က ု ိ", "ကို"),
            Triple(RegionalLanguage.MON, "ေ က ှ ွ ျ", "ကျွှေ"),
            Triple(RegionalLanguage.MON, "ေ စ ် ှ", "စှ်ေ"),
            Triple(RegionalLanguage.MON, "တ ္ ၚ", "တ္ၚ"),
            Triple(RegionalLanguage.MON, "ေ က", "ကေ"),
            Triple(RegionalLanguage.MON, "ေ ေ", "ေေ"),
            Triple(RegionalLanguage.MON, "ေ ေ ⌫", "ေ"),
            Triple(RegionalLanguage.MON, "ပ ါ ေ ရ ာ", "ပါရော"),
            Triple(RegionalLanguage.MON, "ပ ါ ရ ေ ာ", "ပါရော"),
            Triple(RegionalLanguage.MON, "ပ ါ ော ရ", "ပါရော"),
            Triple(RegionalLanguage.MON, "မ ု ေ ရ ာ", "မုရော"),
            Triple(RegionalLanguage.MON, "ဂ ှ ် ေ လ ဝ ်", "ဂှ်လေဝ်"),
            Triple(RegionalLanguage.MON, "ပ ေ ရ ၚ ်", "ပရေၚ်"),
            Triple(RegionalLanguage.MON, "ေ ပ ရ", "ပေရ"),
            Triple(RegionalLanguage.MON, "ပ ေ ရ", "ပရေ"),
            Triple(RegionalLanguage.MON, "ပ ါ ေ ၠ က ာ န်", "ပါကၠောန်"),
            Triple(RegionalLanguage.MON, "ပ ါ|ေ က ⌫ ရ ာ", "ပါရော"),
            Triple(RegionalLanguage.MON, "ပ ါ ေ ⌫", "ပါ"),
            Triple(RegionalLanguage.MON, "ပ ေ က ⌫ ရ", "ပရေ"),
            Triple(RegionalLanguage.MON, "တ ၠ ေ က ာ န်", "တၠကောန်"),
            Triple(RegionalLanguage.MON, "ဓ မ ္ မ ေ ဒ သ န ာ", "ဓမ္မဒေသနာ"),
            Triple(RegionalLanguage.MON, "ဂ ေ တ ေ က ာ ်", "ဂတေကော်"),
            Triple(RegionalLanguage.MON, "ပ ေ ၠ က ာ န်", "ပကၠောန်"),
            Triple(RegionalLanguage.MON, "ေ ဆ ေ ရ", "ဆေရေ"),
            Triple(RegionalLanguage.MON, "ဆ ေ ရ ေ", "ဆေရေ"),
            Triple(RegionalLanguage.MON, "ေ ဆ ေ က ⌫ ရ", "ဆေရေ"),
            Triple(RegionalLanguage.MON, "ေ ဆ ေ ⌫", "ဆေ"),
            Triple(RegionalLanguage.MON, "ေ ဆ ော", "ဆေော"),
            Triple(RegionalLanguage.MON, "ေ တ ော ဇ", "တေဇော"),
            Triple(RegionalLanguage.MON, "ေ သ ေ ၠ ပ", "သေပၠေ"),
            Triple(RegionalLanguage.MON, "ပ ဲ ါ", "ပဲါ"),
            Triple(RegionalLanguage.MON, "ဥ ္ စ", "ဥ္စ"),
            Triple(RegionalLanguage.MON, "က ံ ာ", "ကာံ"),
            Triple(RegionalLanguage.MON, "တ ္ ၚ ⌫", "တ"),
            Triple(RegionalLanguage.MON, "ေ က ⌫ ခ", "ခေ"),
            Triple(RegionalLanguage.MON, "တ|္ ၚ ဲ", "တ္ၚဲ"),
            Triple(RegionalLanguage.KAREN, "အ ိ|ၣ် တ", "အိၣ်တ"),
            Triple(RegionalLanguage.MON, "ေ က ္ က ာ", "က္ကော"),
            Triple(RegionalLanguage.MON, "ေ ၚ်္ ခ", "ၚ်္ခေ"),
            Triple(RegionalLanguage.MON, "ေ ၚ ် ္ ခ ⌫ ခ", "ၚ်္ခေ"),
            Triple(RegionalLanguage.MON, "ေ က ၠ ာ န် ⌫", "ကၠောန"),
            Triple(RegionalLanguage.MON, "ေ ၠ က ာ န်", "ကၠောန်"),
            Triple(RegionalLanguage.MON, "ော ၞ ဇ ်", "ဇၞော်"),
            Triple(RegionalLanguage.MON, "တ|္ၚ ⌫", "တ"),
            Triple(RegionalLanguage.MON, "က|ၠ ေ ခ", "ကၠေခ"),
            Triple(RegionalLanguage.KAREN, "တၢ် ဘ ျ ု း", "တၢ်ဘျုး"),
            Triple(RegionalLanguage.KAREN, "လ ံ ာ် ⌫", "လံာ"),
            Triple(RegionalLanguage.KAREN, "မ့ၢ် ဧါ ⌫", "မ့ၢ်ဧ"),
            Triple(RegionalLanguage.SHAN, "မ ႂ် ႇ သ ုင် ⌫", "မႂ်ႇသုင"),
            Triple(RegionalLanguage.SHAN, "ၼ ႆ ေ သ", "ၼႆသေ"),
            Triple(RegionalLanguage.SHAN, "ၼ ႆ ႄ လ ႈ", "ၼႆလႄႈ"),
            Triple(RegionalLanguage.SHAN, "ႄ တ ႉ ႄ တ ႉ", "တႄႉတႄႉ"),
            Triple(RegionalLanguage.SHAN, "ၼ ႆ ႄႇ လ", "ၼႆလႄႇ"),
            Triple(RegionalLanguage.SHAN, "တ ႄ ပ း", "တပႄး"),
            Triple(RegionalLanguage.SHAN, "ၸ ေ ြ တ း", "ၸတြေး"),
            Triple(RegionalLanguage.SHAN, "ြ ပ ေ ၵ ႃ ႉ", "ပြၵေႃႉ"),
            Triple(RegionalLanguage.SHAN, "ေ သ ၵ မ ် း", "သေၵမ်း"),
            Triple(RegionalLanguage.SHAN, "တ ႄ ႉ တ ႄ ႉ", "တႄႉတႄႉ"),
            Triple(RegionalLanguage.SHAN, "ၸ ဝ ် ႈ ြ ၽ ႃ း", "ၸဝ်ႈၽြႃး"),
            Triple(RegionalLanguage.KAREN, "ပ ဲ ြ တ ီ", "ပဲတြီ"),
            Triple(RegionalLanguage.KAREN, "တ က ြ တ ူ ၢ်", "တကတြူၢ်"),
            Triple(RegionalLanguage.KAREN, "ပ ဲ တ ြ ီ", "ပဲတြီ"),
            Triple(RegionalLanguage.EASTERN_PWO, "ၯ ာ င ် ႋ ေ က ြ ာ", "ၯာင်ႋကြော"),
            Triple(RegionalLanguage.EASTERN_PWO, "ၯ ာ င ် ႋ ော ၠ က", "ၯာင်ႋကၠော"),
            Triple(RegionalLanguage.EASTERN_PWO, "ၯ ာ င ် ႋ ြ က", "ၯာင်ႋကြ"),
            Triple(RegionalLanguage.EASTERN_PWO, "က ော ြ", "ကြော"),
            Triple(RegionalLanguage.WESTERN_PWO, "ခ ၧ ၪ့ ြ က", "ခၧၪ့ကြ"),
            Triple(RegionalLanguage.SHAN, "ႄ မ ႇ ⌫", "မႄ"),
            Triple(RegionalLanguage.MON, "ော ၚ်္ ခ", "ၚ်္ခော"),
            Triple(RegionalLanguage.MON, "က ေါ ၠ", "ကၠေါ"),
            Triple(RegionalLanguage.SHAN, "ႄ ွ ၵ", "ၵွႄ"),
            Triple(RegionalLanguage.EASTERN_PWO, "ော ၠ က", "ကၠော"),
            Triple(RegionalLanguage.EASTERN_PWO, "ော က ြ ⌫ ာ", "ကြော"),
            Triple(RegionalLanguage.EASTERN_PWO, "က ေဲ ္တ", "က္တေဲ"),
            Triple(RegionalLanguage.EASTERN_PWO, "ေါ က ္ က", "က္ကေါ"),
            Triple(RegionalLanguage.EASTERN_PWO, "ေ ၮ ၠ ႋ ⌫", "ၮၠေ"),
            Triple(RegionalLanguage.EASTERN_PWO, "ၯ ာ င ်|ႋ ၰ", "ၯာင်ႋၰ"),
            Triple(RegionalLanguage.WESTERN_PWO, "ခ ၧ ၪ့ ⌫", "ခၧၪ"),
            Triple(RegionalLanguage.WESTERN_PWO, "ခ ၧ|ၪ ့ ၥ", "ခၧၪ့ၥ"),
            Triple(RegionalLanguage.WESTERN_PWO, "ၦ ၨ ၬ ⌫", "ၦၨ"),
            Triple(RegionalLanguage.PA_O, "က ့ ႏ ⌫", "က့"),
            Triple(RegionalLanguage.TA_ANG, "ေ ႎ ႏ ⌫", "ႎေ"),
            Triple(RegionalLanguage.TA_ANG, "က ု ဴ ျ ႇ ⌫", "ကျဴု")
        )) {
            val field = Field()
            field.session.regional = language
            for (part in input.split('|')) {
                field.tap(part)
                field.session.finish()
            }
            assertEquals(input, "A $expected Z", field.value)
        }
        val shan = Field()
        shan.session.regional = RegionalLanguage.SHAN
        shan.tap("ၼ ႆ ႄ")
        assertEquals("A ၼႆ\u200Cႄ Z", shan.value)
        shan.tap("⌫")
        assertEquals("A ၼႆ Z", shan.value)
        shan.tap("ႄ လ ႈ")
        shan.session.finish()
        assertEquals("A ၼႆလႄႈ Z", shan.value)

        val field = Field()
        field.session.regional = RegionalLanguage.MON
        field.tap("က ေ ေ")
        assertEquals("A ကေ\u200Cေ Z", field.value)
        field.session.align(Window(1, field.left, field.value.take(field.left), " Z"))
        field.tap("ရ ⌫")
        assertEquals("A ကေ\u200Cေ Z", field.value)
        field.tap("ရ မ န ်")
        assertEquals("A ကေရေမန် Z", field.value)
    }

    @Test fun recordedUnicode() {
        val cases = javaClass.getResourceAsStream("/GboardBurmese.tsv")!!.bufferedReader()
            .readLines().filterNot { it.startsWith("#") }
        assertEquals(458, cases.size)
        val differences = cases.mapNotNull {
            val (keys, expected) = it.split('\t')
            val f = Field()
            f.tap(keys)
            f.session.finish()
            val want = expected.replace("{empty}", "").replace("{ZWNJ}", "\u200C")
            if (f.value == "A $want Z") null else "$keys -> ${f.value} expected $want"
        }
        assertEquals(emptyList<String>(), differences)
    }

    @Test fun spellingsOnlyChangeOwnedSequences() {
        for ((keys, expected) in listOf(
            "ဉ ပ ေ ဒ" to "ဥပဒေ",
            "ဉ ပ မ ာ" to "ဥပမာ",
            "ရ ာ သ ီ ဉ တ ု" to "ရာသီဥတု",
            "ဉ က ္ က ဋ္ဌ" to "ဥက္ကဋ္ဌ",
            "ဉ က္က ဋ္ဌ" to "ဥက္ကဋ္ဌ",
            "က ြ က ် ဉ" to "ကြက်ဥ",
            "ဉ ီ း" to "ဦး",
            "စ ဥ ့ ်" to "စဉ့်",
            "စ ဥ ် ့" to "စဉ့်",
            "ဉ ာ ဏ ်" to "ဉာဏ်",
            "ဉ တ ်" to "ဉတ်",
            "ဉ ုံ" to "ဉုံ",
            "၄ င ် း" to "၎င်း",
            "၄ င်း တ ို ့" to "၎င်းတို့",
            "၄ င ်" to "၄င်",
            "၁ ၄ င်း" to "၁၄င်း",
            "2 ၄ င်း" to "2၄င်း",
            "၄ င ် ⌫ း" to "၄ငး",
            "၀ င ်" to "ဝင်",
            "၀ မ ် း" to "ဝမ်း",
            "၀ မ်း" to "ဝမ်း",
            "၀ န ်" to "ဝန်",
            "ေ ၀" to "ဝေ",
            "၀ ို" to "ဝို",
            "၁ ၀ မ်း" to "၁၀မ်း",
            "၂ ဝ ၂ ၆" to "၂၀၂၆",
            "၂ ဝ" to "၂ဝ",
            "A ၂ ဝ ၃" to "A၂ဝ၃",
            "ဉ စ ္ စ ာ" to "ဥစ္စာ",
            "ဉ စ္စ ာ" to "ဥစ္စာ",
            "ဉ က ္ ခ" to "ဉက္ခ",
            "၀ မ ု ိ" to "၀မို",
            "၄ င ု ိ" to "၄ငို",
            "၀ ာ" to "ဝာ",
            "၁ ဝ ၂ ⌫ င ်" to "၁၀င်",
            "၂ ဝ ၂ ၀ မ်း" to "၂၀၂၀မ်း",
            "၀ ၄ င ် း" to "၀၄င်း",
            "၄ င်း ⌫ း" to "၎င်း",
            "၇ န ်" to "၇န်",
            "သ ္ သ" to "သ္သ",
        )) {
            val field = Field()
            field.tap(keys)
            field.session.finish()
            assertEquals(keys, "A $expected Z", field.value)
        }
        with(Field()) {
            tap("၄ င ်")
            session.finish()
            tap("း")
            assertEquals("A ၄င်း Z", value)
        }
    }

    @Test fun paliCompoundsAndMedialShortcuts() = with(Field()) {
        tap("သ မ္ဖ ပ္ပ လ ာ ပ ဗ ြ ဟ္မ ာ မ င်္ဂ လ ာ ေ က ြွ း က ို င်း")
        assertEquals("A သမ္ဖပ္ပလာပဗြဟ္မာမင်္ဂလာကြွေးကိုင်း Z", value)
        tap("မ္ဖ ⌫ ⌫ ⌫")
        assertEquals("A သမ္ဖပ္ပလာပဗြဟ္မာမင်္ဂလာကြွေးကိုင်း Z", value)
    }

    @Test fun everydayAndSanskritShortcutsRespectSyllableBoundaries() {
        for ((keys, expected) in listOf(
            "က တွ ာ" to "ကတွာ", "ဟ ု တွ ာ" to "ဟုတွာ", "ဂ န္ထ ဝ င်" to "ဂန္ထဝင်",
            "န ဲ့ ပ ြီး တ ော့ ပ ေါ့ ခ ေါ်" to "နဲ့ပြီးတော့ပေါ့ခေါ်",
            "သ ုံး န ိုင် လ ိုက် ပ ြီ" to "သုံးနိုင်လိုက်ပြီ",
            "န ီ ခ ွ ိ ု ꩻ ပ အ ိ ု ဝ ် ႏ" to "နီခွိုꩻပအိုဝ်ႏ",
            "က ့ႏ က ုဲ" to "က့ႏကုဲ", "က ့ႏ ⌫" to "က့",
            "က ့ ꩻ ⌫" to "က့", "ဝ ် ႏ ⌫" to "ဝ်",
            "က ု ဴ ျ" to "ကျဴု", "က ဲ ဴ ေ ႎ" to "ကဴႎေ",
            "က ဴ ႇ ⌫" to "ကဴ", "က ဴ ႈ ⌫ ⌫" to "က",
            "က ꩻ ၄ င်း" to "ကꩻ၎င်း", "ဝ ် ႏ ၀ င်" to "ဝ်ႏဝင်",
            "ေ ရ်္ က္က" to "ရ်္က္ကေ", "ေ ရ်္ က" to "ရ်္ကေ", "ရ်္ က ⌫ ခ" to "ရ်္ခ", "ေ ၑ ၐ ၖ" to "ၑေၐၖ"
        )) with(Field()) {
            tap(keys)
            assertEquals(keys, "A $expected Z", value)
        }
    }

    @Test fun mixedAndSingleInsertion() = with(Field()) {
        tap("ေ က ျ ာ ့")
        session.finish()
        session.finish()
        tap("a b")
        assertEquals("A ကျော့ab Z", value)
        assertEquals(7, writes)
    }

    @Test fun selectionReplacesOnlySelection() = with(Field()) {
        tap("က")
        select(0, 1)
        tap("ခ")
        select(1)
        tap("a")
        assertEquals("ခa က Z", value)
    }

    @Test fun privateAndRestart() = with(Field()) {
        tap("က")
        finish()
        session.begin(left, true)
        tap("ေ က ု ိ")
        assertEquals(1, marks)
        assertEquals("A ကေကုိ Z", value)
    }

    @Test fun ambiguousFailureNeverRetries() = with(Field()) {
        accept = false
        tap("က ု")
        assertEquals("A ကု Z", value)
        assertEquals(1, marks)
        assertEquals(2, writes)
    }

    @Test fun editorDropsMarkOrMovesCaret() = with(Field()) {
        tap("ေ")
        finish()
        select(left)
        tap("က")
        assertEquals("A \u200Cေက Z", value)
        select(0)
        tap("ခ")
        assertEquals("ခA \u200Cေက Z", value)
    }

    @Test fun freshFieldCannotInheritPendingVowel() = with(Field()) {
        tap("ေ")
        finish()
        value = ""
        left = 0
        right = 0
        session.begin(0, false)
        tap("က")
        assertEquals("က", value)
    }

    @Test fun repeatAcrossCompositionBoundary() = with(Field()) {
        tap("a ေ က ⌫ ⌫ ⌫")
        assertEquals("A  Z", value)
    }
}
