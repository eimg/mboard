package org.eimg.mboard

import org.eimg.mboard.translation.*
import org.eimg.mboard.speech.ReadingLimit
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicBoolean

class PassageTest {
    @Test fun readingSectionsRespectUnitAndByteLimitsWithoutSplittingStacks() {
        for (limit in listOf(ReadingLimit.KEYBOARD, ReadingLimit.READER)) {
            val text = "ကျောင်း".repeat(limit.units)
            assertEquals(limit.units, limit.validate(text))
            assertThrows(Passage.Problem::class.java) { limit.validate(text + "က") }
            assertThrows(Passage.Problem::class.java) { Passage.validate(text) }
            val parts = limit.sections(text)
            assertEquals(text, parts.joinToString(""))
            parts.forEach {
                assertTrue(it.endsWith("ကျောင်း"))
                Passage.validate(it)
            }
            val exact = ("က" + "့".repeat(9)).repeat(limit.bytes / 30) + "x".repeat(limit.bytes % 30)
            assertEquals(exact, limit.sections(exact).joinToString(""))
            assertThrows(Passage.Problem::class.java) { limit.validate(exact + "x") }
        }
        val first = "မြန်မာ ".repeat(300) + "ပြီးပါပြီ။"
        val mixed = first + "\n" + "Hello world ".repeat(150)
        val sections = ReadingLimit.KEYBOARD.sections(mixed)
        assertEquals(first, sections.first())
        assertEquals(mixed, sections.joinToString(""))
        // The last unit of a speech request must include its entire stack or final.
        val prefix = "က".repeat(999)
        for (unit in listOf("ႎန်", "တ္ၚဲ")) {
            val reading = prefix + unit + "က".repeat(1001)
            assertEquals(prefix + unit, ReadingLimit.KEYBOARD.sections(reading).first())
        }
        assertThrows(Passage.Problem::class.java) { ReadingLimit.READER.validate("က" + "့".repeat(11000)) }
    }

    @Test fun failedLanguagePassLeavesTheCompleteEnglishPreviewAvailable() {
        val pass = EnglishPass()
        val source = "မင်္ဂလာပါ"
        val english = Translation("Hello", uncertain = true, retried = false)
        assertThrows(java.util.concurrent.TimeoutException::class.java) {
            Direction(false, "ja").translate(source, { input, incoming ->
                pass.decode(input, incoming) { english }
            }, { _, _, _ -> throw java.util.concurrent.TimeoutException() })
        }
        val preview = Direction(false).translate(source, { input, incoming ->
            pass.decode(input, incoming) { error("Unexpected second English pass") }
        }, { _, _, _ -> error("English preview must stay local") })
        assertEquals(english, preview)
    }

    @Test fun changingTargetsReusesOnlyTheSameOutgoingSourceWithinOneReview() {
        var calls = 0
        val pass = EnglishPass()
        fun translate(route: Direction, text: String = "မင်္ဂလာပါ") = route.translate(text, { source, incoming ->
            pass.decode(source, incoming) {
                calls++
                Translation(if (incoming) "မြန်မာ" else "Hello", false, true)
            }
        }, { english, _, to -> Translation(english + to, false, false) })
        assertEquals("Hello", translate(Direction(false)).text)
        assertEquals("Helloja", translate(Direction(false, "ja")).text)
        assertTrue(translate(Direction(false, "fr")).retried)
        assertEquals(1, calls)
        assertEquals("မြန်မာ", translate(Direction(true)).text)
        translate(Direction(false), "ကျေးဇူးပါ")
        assertEquals(3, calls)
        assertThrows(CancellationException::class.java) {
            pass.decode("other", false) { throw CancellationException() }
        }
        assertEquals("fresh", pass.decode("other", false) { Translation("fresh", false, false) }.text)
    }

    private class Model(val result: (String) -> String = { " A \n B " }) : SentenceModel {
        val parts = mutableListOf<String>()
        override fun tokens(input: String) = Passage.boundaries(input).size - 1
        override fun infer(input: String, toBurmese: Boolean): String {
            check(tokens(input) in 1..128)
            parts += input
            return result(input)
        }
    }

    @Test fun preserveSeparatorsAndOnlyTranslateSource() {
        val model = Model()
        val result = Passage.translate("\n  နေ\t\r\n  \nက\u2028 123  \n", false, model)
        assertEquals("\n  A B\t\r\n  \nA B\u2028 123  \n", result.text)
        assertEquals(listOf("နေ", "က"), model.parts)
        assertTrue(result.uncertain)
        assertFalse(Passage.toBurmese("မင်္ဂလာပါ"))
        assertTrue(Passage.toBurmese("Thank you"))
    }

    @Test fun readerCountsWrittenUnitsBeforeRendering() {
        assertEquals(5, Passage.validate("ကျောင်း မြန်မာ။"))
        assertEquals(3, Passage.validate("မြန်\r\nမာ"))
        assertEquals(2000, Passage.validate("မြန်".repeat(2000)))
        for (text in listOf("မြန်".repeat(2001), "ကျောင်း".repeat(2000))) {
            val error = runCatching { Passage.validate(text) }.exceptionOrNull()
            assertTrue(error is Passage.Problem && error.oversized)
        }
    }

    @Test fun boundedSegmentationKeepsClustersAndSafeBoundaries() {
        for (unit in listOf("က္က", "င်္ဂ", "မျက်", "ကျောင်း", "ႎန်", "တ္ၚဲ", "👩🏽‍💻", "🇲🇲", "e\u0301")) {
            assertEquals(unit, listOf(0, unit.length), Passage.boundaries(unit))
        }
        val model = Model()
        val line = "က".repeat(100) + "။" + "က္က".repeat(110)
        assertEquals("A B A B", Passage.translate(line, false, model).text)
        assertTrue(model.parts.first().endsWith("။"))
        assertEquals(line, model.parts.joinToString(""))
        assertEquals(2, model.parts.size)
    }

    @Test fun recoveryDisclosedWhenModelEchoes() {
        val model = Model { if (it.endsWith(".")) "မင်္ဂလာပါ။" else it }
        val result = Passage.translate("Hello!", true, model)
        assertTrue(result.retried)
        assertEquals(listOf("Hello!", "Hello."), model.parts)
        assertFalse(result.uncertain)
        assertEquals("မင်္ဂလာပါ။", result.text)
        val same = Passage.translate("a@example.com", true, Model { it })
        assertTrue(same.uncertain)
        assertFalse(same.retried)
    }

    @Test fun rejectInvalidAndExcessiveWorkBeforeDecoding() {
        val model = Model()
        for (bad in listOf("", " ", "x\u0000y", "x\uD800", "a".repeat(2001),
            "x" + "ီ".repeat(11000), "က\n".repeat(129))) {
            assertThrows(Passage.Problem::class.java) { Passage.translate(bad, false, model) }
        }
        assertTrue(model.parts.isEmpty())
        val stop = AtomicBoolean(true)
        assertThrows(CancellationException::class.java) { Passage.translate("က", false, model, stop) }
        assertTrue(model.parts.isEmpty())
    }
}
