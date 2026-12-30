package org.eimg.mboard

import org.eimg.mboard.engine.*
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class EmojiTest {
    @Test fun searchBrowseAndVariants() {
        val dir = File("src/main/assets/language")
        val catalog = File(dir, "Emoji.tsv").useLines { rows ->
            EmojiCatalog(rows, File(dir, "Everyday.txt").readLines()) { it != "🤠" && it != "🥰" }
        }
        assertEquals(9, catalog.categories.size)
        val row = catalog.typingRow(listOf("👍🏾", "❤️", "👍🏻", "🤠"))
        assertEquals(8, row.distinct().size)
        assertEquals(listOf("👍🏾", "❤️"), row.take(2).map { it.glyph })
        assertEquals(8, row.distinctBy { it.family }.size)
        assertFalse(row.any { it.glyph == "🥰" || it.glyph == "👍" })
        assertEquals("👍", catalog.search("thumbs up").first().glyph)
        assertTrue(catalog.search("လက်မ").any { it.glyph == "👍" })
        assertTrue(catalog.search("lov").none { it.glyph == "🇸🇮" })
        assertFalse(catalog.search("thumb").any { it.toned })
        for ((query, glyph) in listOf("အသဲ" to "❤️", "လွမ်းတယ်" to "🥺", "သင်္ကြန်" to "💦", "မွေးနေ့" to "🥳")) {
            assertTrue(query, catalog.search(query).take(8).any { it.glyph == glyph })
        }
        val thumbs = catalog.variants(catalog.search("👍").single())
        assertEquals(6, thumbs.size)
        assertTrue(thumbs.any { it.glyph == "👍🏾" })
        assertEquals(listOf("😁", "👍🏾"), catalog.recent(listOf("😁", "🤠", "👍🏾", "😁")).map { it.glyph })
        assertTrue(catalog.variants(catalog.search("🤝").first()).size > 6)
    }
    @Test fun typingUsesExactPhrasesOnly() {
        val index = EmojiSuggestions(File("src/main/assets/language/EmojiSuggestions.tsv").readLines())
        fun match(text: String, my: Boolean) = index.match(Window(1, text.length, text, ""), my)
        assertEquals("❤️", match("အရမ်းချစ်တယ်", true))
        assertEquals("🙏", match("ကျေးဇူးပါ", true))
        assertEquals("🎂", match("A HAPPY Birthday", false))
        for (text in listOf("နှလုံး", "နှလုံးရောဂါ", "ချစ်တ", "မချစ်တယ်")) assertNull(match(text, true))
        for (text in listOf("this", "glove", "love ", "a@hello", "not.thanks")) assertNull(match(text, false))
        val at = Window(1, 4, "love", "")
        val words = listOf(Candidate("loves", before = 4), Candidate("loved", before = 4), Candidate.keep("love"))
        assertEquals(listOf("loves", "❤️", "“love”"), index.adding("❤️", words, at).map { it.title })
    }

    @Test fun standaloneSymbolsCanUseOlderFontsWithoutSplittingSequences() {
        val supported = setOf("❤", "🤼", "👋", "👯‍♂")
        assertTrue(supportsEmoji("❤️", supported::contains))
        assertTrue(supportsEmoji("👋", supported::contains))
        assertFalse(supportsEmoji("👯‍♂️", supported::contains))
        assertFalse(supportsEmoji("👋🏿", supported::contains))
        assertFalse(supportsEmoji("🫫", supported::contains))
    }

    @Test fun searchNeverCommitsIntoTheHost() {
        val query = EmojiQuery()
        query.input("ေ", false)
        query.input("က", false)
        assertEquals("ကေ", query.text)
        query.erase()
        query.seal()
        query.input("😀", false)
        query.erase()
        assertEquals("က", query.text)
        query.clear()
        assertTrue(query.text.isEmpty())
    }
}
