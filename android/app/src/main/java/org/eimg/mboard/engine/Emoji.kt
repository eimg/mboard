package org.eimg.mboard.engine

/** Unicode Emoji 18 and English/Myanmar CLDR 48. No vendor images. */
internal class Emoji(val category: String, val glyph: String, val name: String, keywords: String) {
    private val codepoints = glyph.codePoints().toArray()
    val toned = codepoints.any { it in 0x1f3fb..0x1f3ff }
    private val bare = buildString {
        codepoints.forEach { if (it !in 0x1f3fb..0x1f3ff && it != 0xfe0f) appendCodePoint(it) }
    }
    val family: String = when (bare) {
        "🫱‍🫲" -> "🤝"
        "👩‍🤝‍👩" -> "👭"
        "👩‍🤝‍👨" -> "👫"
        "👨‍🤝‍👨" -> "👬"
        "🧑‍❤‍💋‍🧑" -> "💏"
        "🧑‍❤‍🧑" -> "💑"
        "🧑‍🐰‍🧑" -> "👯"
        "👨‍🐰‍👨" -> "👯‍♂"
        "👩‍🐰‍👩" -> "👯‍♀"
        "🧑‍🫯‍🧑" -> "🤼"
        "👨‍🫯‍👨" -> "🤼‍♂"
        "👩‍🫯‍👩" -> "🤼‍♀"
        else -> bare
    }
    private val terms = if (toned) emptyList() else (keywords + " | " + name).lowercase().split(" | ")
    private val words = terms.flatMap { tokens.split(it) }.filter { it.isNotBlank() }.toSet()

    fun rank(query: String, parts: List<String>): Int = when {
        name.equals(query, true) -> 0
        query in terms -> 1
        parts.all { it in words } -> 2
        parts.all { part ->
            when {
                part.any(Char::isMyanmarWord) -> terms.any { part in it }
                part in exactOnly -> part in words
                else -> words.any { it.startsWith(part) }
            }
        } -> 3
        else -> -1
    }

    companion object {
        val tokens = Regex("[^\\p{L}\\p{N}\\p{M}]+")
        private val exactOnly = setOf("ok", "lol", "rofl", "lmao")
    }
}

// Some fonts have a standalone symbol but don't recognize its emoji presentation
// selector. Keep the full Unicode sequence for insertion. Never split a joined emoji.
internal fun supportsEmoji(glyph: String, hasGlyph: (String) -> Boolean) =
    hasGlyph(glyph) || (glyph.endsWith('\uFE0F') && glyph.codePointCount(0, glyph.length) == 2 &&
        hasGlyph(glyph.dropLast(1)))

internal class EmojiCatalog(rows: Sequence<String>, common: List<String>, supported: (String) -> Boolean) {
    private val entries = rows.mapNotNull {
        val cell = it.split('\t')
        if (cell.size != 5 || !supported(cell[1])) null else Emoji(cell[0], cell[1], cell[2], cell[3])
    }.toList()
    private val glyphs = entries.associateBy { it.glyph }
    private val families = entries.groupBy { it.family }.filterValues { it.size > 1 }
    private val main = (common.mapNotNull(glyphs::get) + entries.filterNot { it.toned }).distinctBy { it.glyph }
    val categories = entries.map { it.category }.distinct().associateWith { name ->
        main.filter { it.category == name }
    }.filterValues { it.isNotEmpty() }

    fun variants(emoji: Emoji) = families[emoji.family].orEmpty()
    fun recent(saved: List<String>) = saved.distinct().mapNotNull(glyphs::get).take(8)

    fun typingRow(saved: List<String>): List<Emoji> {
        val defaults = listOf("😂", "❤️", "😍", "🙏", "👍", "🤣", "😭", "🥰")
        val history = recent(saved)
        // Show only the latest tone per family. Older fonts can also lack
        // a starter glyph, so fall back to other supported favorites.
        return (history + recent(defaults) + main.take(8)).distinctBy { it.family }.take(8)
    }

    fun search(raw: String): List<Emoji> {
        val query = raw.lowercase().replace("\u200C", "").trim()
        glyphs[query]?.let { return listOf(it) }
        val parts = Emoji.tokens.split(query).filter(String::isNotEmpty)
        if (parts.isEmpty()) return emptyList()
        val buckets = Array(4) { mutableListOf<Emoji>() }
        for (e in main) {
            val rank = e.rank(query, parts)
            if (rank >= 0) buckets[rank] += e
        }
        return buckets.flatMap { it }
    }
}

/** In-memory local composer for search. It has no reference to the host editor. */
internal class EmojiQuery : Editor {
    private var committed = ""
    private var marked = ""
    val text get() = committed + marked
    private val session = Session(this).apply { begin(0, false) }
    fun input(value: String, aa: Boolean, literal: Boolean = false) {
        if (text.length + value.length > 64) return
        if (literal) session.commitLiteral(value) else session.type(value, aa, text)
    }
    fun erase() = session.backspace()
    fun seal() = session.finish()
    fun clear() { session.begin(0, false); committed = ""; marked = "" }
    override fun mark(value: String): Boolean {
        marked = value
        return true
    }
    override fun finish() { committed += marked; marked = "" }
    override fun commit(value: String) { committed += value }
    override fun delete() {
        if (committed.isNotEmpty()) committed = committed.take(committed.offsetByCodePoints(committed.length, -1))
    }
}

/** Exact typing phrases only. Keep broad picker searches out of the host editor. */
internal class EmojiSuggestions(lines: List<String>) {
    private val phrases = lines.associate { it.substringBefore('\t') to it.substringAfter('\t') }

    fun match(at: Window, my: Boolean): String? {
        if (!at.atEnd || at.left.isEmpty()) return null
        val left = at.left
        val last = left.last()
        if (if (my) last !in 'က'..'ဿ' else !last.isLatinLetter()) return null
        for (i in maxOf(0, left.length - 48)..left.lastIndex) {
            if (if (my) left[i] !in 'က'..'ဪ' else !left[i].isLatinLetter()) continue
            if (i == 0) {
                if (!at.hasStart) continue
            } else {
                val prior = left[i - 1]
                // Allow joined Burmese words, except inside a stack or after negation.
                val joined = my && prior in 'က'..'ဿ' && prior != '္' && prior != 'မ'
                if (!joined && !prior.isWhitespace() && prior !in "၊။([{\"“‘") continue
            }
            phrases[left.substring(i).lowercase()]?.let { return it }
        }
        return null
    }

    fun adding(glyph: String, words: List<Candidate>, at: Window): List<Candidate> {
        if (words.any { it.kind == Offer.SHORTCUT || it.kind == Offer.CALC || it.title == glyph }) return words
        val literal = words.filter { it.keep }
        val others = words.filterNot { it.keep }
        val slots = 2 - literal.size
        // Keep corrections beside the literal, even if the row is full.
        if (others.drop(slots).any { it.kind == Offer.WORD && !it.input.startsWith(at.left.takeLast(it.before)) })
            return words
        return others.take(slots) + Candidate(glyph, kind = Offer.EMOJI) + literal
    }
}
