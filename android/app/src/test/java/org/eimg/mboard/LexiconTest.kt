package org.eimg.mboard

import org.eimg.mboard.engine.*
import org.junit.Assert.*
import org.junit.Test
import java.io.*

class LexiconTest {
    private val history = History()
    private fun at(s: String, right: String = "") = Window(1, s.length, s, right)
    private fun query(s: String, my: Boolean = false, right: String = "") =
        dictionary.lookup(at(s, right), my, Shift.OFF, history, 30).map { it.title }

    @Test fun numbersAndShortcutsDoNotRequireAColdDictionary() {
        fun direct(text: String) = Lexicon.direct(at(text), false, listOf(Shortcut("14", "fourteen")))
        assertTrue(direct("12")!!.isEmpty())
        assertEquals("fourteen", direct("14")!!.first().input)
        assertEquals("7", direct("3+4=")!!.first().input)
        assertNotNull(direct("!"))
        assertNull(direct("hello"))
        assertNull(direct("hello "))
        assertNull(Lexicon.direct(at("မြန်"), true, emptyList()))
    }

    @Test fun completionsContractionsAndSplits() {
        assertEquals("hello", query("hel").first())
        assertEquals("Hello", query("Helo").first())
        assertEquals("I'm", query("Im").first())
        assertEquals("we'll", query("well").first())
        assertEquals("thank you", query("thankyou").first())
        for ((typed, phrase) in mapOf("helloworld" to "hello world", "Hellowor" to "Hello world",
                "thisis" to "this is", "pleasesend" to "please send", "goodafternoon" to "good afternoon",
                "howareyou" to "how are you", "iloveyou" to "I love you", "iwantto" to "I want to",
                "letmekn" to "let me know", "SEEYOUTOM" to "SEE YOU TOMORROW",
                "hellowrold" to "hello world", "hellpworld" to "hello world", "goodmornign" to "good morning")) {
            val choices = query(typed)
            assertEquals("$typed -> $choices", phrase, choices.first())
            assertEquals("“$typed”", choices.last())
        }
        assertEquals("hello world", query("hello", right = "world!").first())
        assertFalse("hello world" in query("hello", right = "wor"))
        assertFalse("thank you" in query("thank", right = "yo"))
        for (word in listOf("something", "another", "together", "notebook", "keyboard", "everyone", "someone",
                "someon", "homework", "helloWorld", "MBoard")) {
            assertFalse(word, query(word).any { ' ' in it })
        }
        history.learn("helloworld", null, 30, explicit = true)
        assertFalse("hello world" in query("helloworld"))
        assertEquals("the", query("teh").first())
        assertEquals("“teh”", query("teh").last())
        val inside = dictionary.lookup(at("he", "lo"), false, Shift.OFF, history, 0).first()
        assertEquals("hello", inside.title)
        assertEquals(2, inside.before)
        assertEquals(2, inside.after)
        assertTrue(query("user@hel").isEmpty())
    }

    @Test fun correctionUsesLocalFrequencyAndKeepsTheLiteralChoice() {
        for ((typo, word) in mapOf("Restuarant" to "Restaurant", "xomputer" to "computer",
                "necesary" to "necessary", "DEFINATLY" to "DEFINITELY", "beuatifull" to "beautiful",
                "seperate" to "separate")) {
            val options = query(typo)
            assertTrue("$typo -> $options", word in options)
            assertEquals("“$typo”", options.last())
        }
        assertFalse("whether" in query("weather"))
        assertTrue(query("name@xomputer").isEmpty())
        assertTrue(query("https://beuatifull").isEmpty())
    }

    @Test fun typosBeforeTheEndOfAnEnglishPrefix() {
        for ((input, target) in mapOf("mir" to "morning", "mirn" to "morning", "mirni" to "morning",
                "Jeyb" to "Keyboard", "kyeb" to "keyboard", "keeyb" to "keyboard", "kybo" to "keyboard",
                "KRYBOAT" to "KEYBOARD", "hwl" to "hello", "how are yiu" to "you", "see you tin" to "tonight")) {
            val choices = query(input)
            assertTrue("$input -> $choices", target in choices)
            assertEquals("“${input.substringAfterLast(' ')}”", choices.last())
        }
        assertEquals("mirror", query("mir").first())
        assertEquals("morning", query("good mir").first())
        assertEquals("mirror", query("good\nmir").first())
        assertFalse("key" in query("keyb"))
        assertFalse("morning" in query("mi"))
        assertTrue(query("hel").all { it.startsWith("hel") })
        history.learn("Miranda", "call", 30, explicit = true)
        assertEquals("Miranda", query("call mur").first())
        history.forget("Miranda")
        assertFalse("Miranda" in query("call mur"))
    }

    @Test fun spacedPrefixesUseMappedContextWithoutDisplacingEdits() {
        assertEquals("table", query("book a t").first())
        assertEquals("Table", query("book a T").first())
        assertEquals("TABLE", query("book a TA").first())
        assertEquals("မှာ", query("ကျောင်း မ", true).first())
        assertFalse("table" in query("book a\nt"))
        assertFalse("table" in query("book a t", right = " end"))
        assertEquals("keyboard", query("book a jeyb").first())
        assertEquals("hello world", query("book a hellowrold").first())
        assertEquals("“hellowrold”", query("book a hellowrold").last())
        history.learn("ticket", "a", 30, earlier = "book")
        val personal = query("book a t")
        assertEquals("ticket", personal.first())
        assertTrue("table" in personal)
        val truncated = PrefixTable(java.nio.ByteBuffer.wrap("MBP1".toByteArray()))
        assertTrue(truncated.words("book a").isEmpty())
    }

    @Test fun repeatedBurmeseCompoundsKeepBoundariesAcrossReloadAndForget() {
        val run = "မနက်ဖြန်သွားမယ်"
        assertEquals(listOf("မနက်ဖြန်", "သွားမယ်"), dictionary.burmeseParts(run))
        assertEquals(listOf("မနက်ဖြန်", "အိမ်", "လာမယ်"), dictionary.burmeseParts("မနက်ဖြန်အိမ်လာမယ်"))
        for (bad in listOf("အိမ်္လာမယ်", "ကျောင်းကျောင်းကျောင်း", "အိမ်xလာမယ်", "အိမ်".repeat(9))) {
            assertFalse(dictionary.learnBurmese(history, bad, null, 30, typed = true))
        }
        assertTrue(history.names.isEmpty())
        dictionary.learnBurmese(history, run, null, 30, typed = true)
        assertNull(history.joinedBurmese("မ", 30))
        dictionary.learnBurmese(history, run, null, 30, typed = true)
        val bytes = ByteArrayOutputStream()
        history.save(DataOutputStream(bytes))
        val restored = History().also { it.load(DataInputStream(bytes.toByteArray().inputStream())) }
        assertEquals(setOf("မနက်ဖြန်", "သွားမယ်"), restored.names.toSet())
        fun lookup(text: String) = dictionary.lookup(at(text), true, Shift.OFF, restored, 30, owned = WordContext(text))
        for (prefix in listOf("မ", "မနက်ဖြန်သ")) {
            assertEquals(run, restored.joinedBurmese(prefix, 30)?.title)
            // The shorter word can already offer the same edit. Show it just once.
            val results = lookup(prefix).map { prefix.dropLast(it.before) + it.input }
            assertEquals(results.toString(), 1, results.count { it == run })
        }
        assertEquals("သွားမယ်", lookup("မနက်ဖြန်").first().input)
        assertFalse(run in query("မ", true))
        assertNull(restored.joinedBurmese("မ", 90))
        restored.forget("သွားမယ်")
        assertNull(restored.joinedBurmese("မ", 30))
        repeat(2) { dictionary.learnBurmese(restored, "မနက်ဖြန်အိမ်လာမယ်", null, 30, typed = true) }
        val third = lookup("မနက်ဖြန်အိမ်").single { it.kind == Offer.NEXT }
        assertEquals("လာမယ်", third.input)
        restored.forget("အိမ်")
        assertNull(restored.joinedBurmese("မနက်ဖြန်အိမ်", 30))
        for (word in listOf("သူတို့", "ဆိုတာ", "ဖြစ်ပါတယ်", "မကောင်းဘူး")) {
            assertTrue(dictionary.knownBurmese(word))
        }
    }

    @Test fun predictionsAndSpacing() {
        assertEquals("you", query("how are ").first())
        assertTrue("morning" in query("good "))
        assertEquals("ပြန်တွေ့မယ်", query("မနက်ဖြန် ", true).first())
        assertTrue(query("hello ", right = "x").isEmpty())
        val deferred = dictionary.lookup(at("how are"), false, Shift.OFF, history, 1, deferred = true)
        assertEquals(" you", deferred.first().input)
    }

    @Test fun personalContextsPrioritizeTheWholePhraseAndRememberSpacing() {
        repeat(8) { history.learn("Department", "Technology", 30, earlier = "Information") }
        history.learn("Page", "Technology", 30, earlier = "Fairway")
        history.learn("ကို", "Page", 30, earlier = "Technology")
        history.learn("meeting", "ဒီနေ့", 30)
        history.learn("သွားမယ်", "ကျောင်း", 30, joined = true)
        assertEquals("Page", query("Fairway Technology ").first())
        assertEquals("Department", query("Technology ").first())
        assertEquals("ကို", query("Technology Page ").first())
        assertEquals("meeting", query("ဒီနေ့ ", true).first())
        val joined = dictionary.lookup(at("ကျောင်း"), true, Shift.OFF, history, 30,
            owned = WordContext("ကျောင်း")).first()
        assertEquals(Offer.NEXT, joined.kind)
        assertEquals("သွားမယ်", joined.input)
        assertFalse("သွားမယ်" in query("ကျောင်း ", true))
        history.forget("Fairway")
        assertEquals("Department", query("Fairway Technology ").first())
        history.forget("Page")
        assertFalse("ကို" in query("Technology Page "))
    }

    @Test fun burmeseContinuationsUseKnownPhrasesAndConfirmedChoices() {
        val rows = File("src/main/assets/language/BurmeseNextWords.tsv").readLines().map { it.split('\t') }
        assertEquals(rows.size, rows.map { it.first() }.distinct().size)
        for (row in rows) {
            assertTrue(row.all { it in dictionary.common })
            assertEquals(row.drop(1), query(row.first() + " ", true))
            for (word in row.drop(1)) {
                val text = row.first() + " " + word.first()
                val match = dictionary.lookup(at(text), true, Shift.OFF, history, 30).first { it.title == word }
                assertEquals(1, match.before)
                assertEquals(word, match.input)
            }
        }
        assertNull(Lexicon.previousWord("ဒီနေ့", true))
        assertNull(Lexicon.previousWord("msg@ဒီနေ့ ", true))
        assertEquals("ဒီနေ့", Lexicon.previousWord("အခု ဒီနေ့ ", true))
        repeat(2) { history.learn("ဘာလုပ်နေလဲ", "ဒီနေ့", 30) }
        assertEquals("ဘာလုပ်နေလဲ", query("ဒီနေ့ ", true).first())
        assertFalse("ဘာလုပ်နေလဲ" in query("ဒီနေ့ ", false))
        history.forget("ဒီနေ့")
        assertEquals("အဆင်ပြေလား", query("ဒီနေ့ ", true).first())
    }

    @Test fun suggestionReplay() {
        val replay = System.getenv("MBOARD_REPLAY")?.let { File(it) }
        val file = replay?.resolve("queries.tsv") ?: File("src/test/resources/Suggestions.tsv")
        val lists = mutableMapOf<RegionalLanguage, RegionalWordList>()
        val output = StringBuilder()
        val lines = file.readLines()
        assertTrue(lines.isNotEmpty())
        for (line in lines) {
            val row = line.split('\t')
            val window = at(row[1])
            val matches = if (row[0] == "my") {
                dictionary.lookup(window, true, Shift.OFF, history, 0)
            } else {
                val lang = RegionalLanguage.entries.single { it.code == row[0] }
                lists.getOrPut(lang) {
                    RegionalWordList(File("src/main/assets/language/${lang.code}.txt").readLines())
                }.matches(window, history, lang, 0)
            }
            for (target in row.drop(2)) {
                assertTrue(line, if (target == "-") matches.isEmpty() else matches.any { it.title == target })
            }
            if (replay != null) {
                output.appendLine(matches.joinToString("\t") {
                    check(it.input.startsWith(window.left.takeLast(it.before)))
                    it.title + "=" + it.input.drop(it.before)
                })
            }
        }
        replay?.resolve("android.tsv")?.writeText(output.toString())
    }

    @Test fun burmesePhrasesAndBoundaries() {
        assertEquals("မင်္ဂလာပါ", query("မင်္ဂ", true).first())
        assertTrue("မြန်မာစာ" in query("မြန်မာ", true))
        assertTrue("ကျေးဇူး" in query("သူကျေး", true))
        assertTrue(query("မြန်", true, "မာစာ").isEmpty())
        history.learn("ႎေႏ", null, 30, explicit = true)
        assertEquals("ႎေႏ", query("ႎေ", true).firstOrNull())
        val marked = Window(1L, 1, "မ", "", "က")
        assertTrue(dictionary.lookup(marked, true, Shift.OFF, history, 0).isEmpty())
    }

    @Test fun calculatorIsDecimalBoundedAndPreservesDigitScript() {
        fun result(s: String) = Calculator.offers(at(s)).firstOrNull()?.input
        assertEquals("0.3", result("Cost 0.1 + 0.2="))
        assertEquals("၁၂", result("၃×4="))
        assertEquals("႑႙", result("႑႒+7="))
        assertEquals("-2", result("1-႓="))
        assertEquals("≈႐.႓႓႓႓႓", Calculator.preview(result("႑/႓=")!!) { it.length <= 8 })
        assertEquals("-3", result(" +6 ÷ -2 ="))
        assertEquals("0.333333333333", result("1/3="))
        assertEquals("6", result("1 +\n2*3="))
        assertEquals("6", result("1 +\n  2*3="))
        assertEquals("14", result("2+3*4="))
        assertEquals("1", result("2 + 3 - 4="))
        assertEquals("7", result("1+2*3="))
        assertEquals("7", result("1 +2*3="))
        assertEquals("13", result("2+3*4-1="))
        assertEquals("8", result("8/2*2="))
        assertEquals("၂၂", result("၁၂+၇+၃="))
        assertEquals("၇", result("၁ + ၂ × ၃="))
        assertEquals("-6", result("2*-3="))
        assertEquals("1.5", result("1+1/2="))
        assertEquals("1", result("2/3+1/3="))
        assertEquals("0", result("1/3*3-1="))
        assertEquals("၀", result("၁÷၃+၂÷၃-၁="))
        assertEquals("0", result("1/3-1/6-1/6="))
        assertEquals("0.00000000001", result("1/3*3-0.99999999999="))
        assertEquals("100000000002", result("200000000005/2="))
        assertEquals("-100000000004", result("-200000000007/2="))
        assertEquals("-0.666666666667", result("1/-3-1/3="))
        assertEquals("4", result("10-2*3="))
        assertEquals("6", result("12+7=19 1+2+3="))
        for (s in listOf("9÷0=", "1234567890123+5=", "1+2/0=", "1 − 2+3=",
                "12 345+2=", "91.2.5+5=", "ab3+1=", "3*=", "2^8=", "(1+2)*3=")) {
            assertNull(s, result(s))
        }
        assertEquals("2+2=4", Calculator.offers(at("2+2=")).last().title)
        val chained = Calculator.offers(at("စုစုပေါင်း 1+2*3="))
        assertEquals(6, chained.first().before)
        assertEquals("1+2*3=7", chained.last().title)
    }

    @Test fun shortcutBoundariesAndSavedCase() {
        val saved = listOf(Shortcut("BRB", "Be right back"), Shortcut("brb", "ခဏလေး"),
            Shortcut(";2", "✌️"))
        fun get(s: String, right: String = "") = Shortcuts.replacements(at(s, right), saved).map { it.input }
        assertEquals(listOf("ခဏလေး", "Be right back"), get("hey brb"))
        assertEquals("Be right back", get("(BRB", ")").first())
        assertTrue(get("x@brb").isEmpty())
        assertTrue(get("brb", "x").isEmpty())
        assertTrue(get("brb", "@example.com").isEmpty())
        assertEquals("✌️", get(";2").single())
        assertFalse(Shortcut("x y", "yes").valid())
        assertFalse(Shortcut("\uD83D", "yes").valid())
        assertFalse(Shortcut("yes", "ok\uDC00").valid())
        assertTrue(Shortcut("👍", "yes 😀").valid())
        assertFalse(Shortcut("a", "a".repeat(4097)).valid())
        assertTrue(Shortcuts.replacements(Window(1, 88, "BRB", ""), saved).isEmpty())
    }

    @Test fun regionalWordsAndLearningStayWithTheirKeyboard() {
        for (language in RegionalLanguage.entries.filter { it.hasDictionary }) {
            val keys = Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), false, "Next", regional = language)
                .rows().flatten().filter { it.command == Command.TYPE }
            val reachable = keys.flatMap { listOf(it.label) + it.choices }.mapNotNull { it.singleOrNull() }.toSet()
            val words = File("src/main/assets/language/${language.code}.txt").readLines()
            assertTrue(words.isNotEmpty() && words.all { word -> word.all { it in reachable } })
        }
        val karen = RegionalLanguage.KAREN
        history.learn("တၢ်", null, 10, regional = karen)
        val bytes = ByteArrayOutputStream()
        history.save(DataOutputStream(bytes))
        val restored = History()
        restored.load(DataInputStream(ByteArrayInputStream(bytes.toByteArray())))
        assertTrue(restored.rank("တ", null, 10, emptySet()).isEmpty())
        assertTrue(restored.rank("တ", null, 10, emptySet(), regional = RegionalLanguage.MON).isEmpty())
        val words = RegionalWordList(listOf("တၢ်ဘျုး", "တၢ်"))
        val result = words.matches(at("အိၣ်တ"), restored, karen, 10).first()
        assertEquals("တၢ်", result.title)
        assertEquals(1, result.before)
        assertTrue(words.matches(at("တ", "က"), restored, karen, 10).isEmpty())
    }

    @Test fun previousWordFileLoadsWithoutAnExtraLanguage() {
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).use {
            it.writeInt(2)
            it.writeInt(1)
            it.writeUTF("Hello")
            it.writeInt(3)
            it.writeDouble(3.0)
            it.writeLong(10L)
            it.writeInt(0)
        }
        history.load(DataInputStream(ByteArrayInputStream(bytes.toByteArray())))
        assertEquals(listOf("Hello"), history.rank("he", null, 10, emptySet()))
    }

    @Test fun learnedPrefixTracksMutationsAndRestores() {
        val history = History()
        fun checkWords(vararg expected: String) {
            assertEquals(expected.toList(), history.rank("မ", null, 30, emptySet()))
        }
        checkWords()
        history.learn("မနက်", null, 30)
        checkWords("မနက်")
        history.learn("မိုး", null, 30, explicit = true)
        checkWords("မိုး", "မနက်")
        history.learn("မနက်", null, 30)
        checkWords("မနက်", "မိုး")
        val bytes = ByteArrayOutputStream()
        history.save(DataOutputStream(bytes))
        history.forget("မနက်")
        checkWords("မိုး")
        history.load(DataInputStream(ByteArrayInputStream(bytes.toByteArray())))
        checkWords("မနက်", "မိုး")
        history.clear()
        checkWords()
    }

    @Test fun learningControlsDecayLimitsAndPersistence() {
        repeat(2) { history.learn("MyWord", "hey", 1, typed = true) }
        assertTrue(history.rank("my", "hey", 1, emptySet()).isEmpty())
        history.learn("MyWord", "hey", 1, typed = true)
        history.learn("MyOther", "this", 30, explicit = true)
        assertEquals("MyWord", history.rank("my", "hey", 30, emptySet()).first())
        assertEquals("MyOther", history.rank("my", null, 30, emptySet()).first())
        for (bad in listOf("john@example.com", "john8", "https://example", "a word", "teh")) {
            history.learn(bad, null, 30)
            assertFalse(bad in history.names)
        }
        val bytes = ByteArrayOutputStream()
        history.save(DataOutputStream(bytes))
        val restored = History()
        restored.load(DataInputStream(ByteArrayInputStream(bytes.toByteArray())))
        assertEquals(history.names, restored.names)
        restored.forget("MyWord")
        assertEquals(listOf("MyOther"), restored.names)
        for (i in 0..4096) {
            restored.learn("name" + ('a' + i / 676) + ('a' + i / 26 % 26) + ('a' + i % 26), null, 31, explicit = true)
        }
        assertEquals(4096, restored.names.size)
        restored.clear()
        assertTrue(restored.names.isEmpty())
    }

    companion object {
        private val dictionary by lazy {
            val folder = File("src/main/assets/language")
            val table = PrefixTable(java.nio.ByteBuffer.wrap(folder.resolve("PrefixPredictions.mbp").readBytes()))
            Lexicon(table) { folder.resolve(it).readLines() }
        }
    }
}
