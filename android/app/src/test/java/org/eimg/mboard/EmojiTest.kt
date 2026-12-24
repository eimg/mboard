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
        val thumbs = catalog.variants(catalog.search("👍").single())
        assertEquals(6, thumbs.size)
        assertTrue(thumbs.any { it.glyph == "👍🏾" })
        assertEquals(listOf("😁", "👍🏾"), catalog.recent(listOf("😁", "🤠", "👍🏾", "😁")).map { it.glyph })
        assertTrue(catalog.variants(catalog.search("🤝").first()).size > 6)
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
