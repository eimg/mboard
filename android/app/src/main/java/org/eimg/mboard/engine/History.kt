package org.eimg.mboard.engine

import java.io.DataInputStream
import java.io.DataOutputStream
import kotlin.math.pow

/** Accessed only on the single dictionary worker. No host excerpts are persisted. */
internal class History {
    private class Word(val word: String, var uses: Int, var weight: Double, var date: Long,
        val regional: RegionalLanguage? = null, val context: MutableMap<String, Double> = mutableMapOf()) {
        fun decay(day: Long) = 0.5.pow((day - date).coerceAtLeast(0) / 30.0)
    }
    private val words = linkedMapOf<String, Word>()
    private fun key(text: String, regional: RegionalLanguage?) = (regional?.code.orEmpty() + ":" + text.lowercase())

    // Unspaced Myanmar text may need several suffix lookups per key. Keep the
    // original order within each bucket so equal scores still break the same way.
    private var buckets: Map<Char, List<Word>>? = null
    private fun candidates(prefix: String, fuzzy: EnglishPrefix?): Collection<Word> {
        val first = prefix.firstOrNull() ?: return words.values
        if (fuzzy != null || !first.isMyanmarWord()) return words.values
        val index = buckets ?: words.values.groupBy { it.word.first() }.also { buckets = it }
        return index[first].orEmpty()
    }

    val names get() = words.values.map { it.word }.distinct().sorted()
    fun copy() = History().also { copy ->
        for ((key, w) in words) {
            copy.words[key] = Word(w.word, w.uses, w.weight, w.date, w.regional, w.context.toMutableMap())
        }
    }

    fun forget(name: String) {
        buckets = null
        words.entries.removeAll { it.value.word.equals(name, ignoreCase = true) }
        for (word in words.values) word.context.keys.removeAll { link ->
            (link.substringAfterLast(' ').let { it.startsWith('+') && it.drop(1) + word.word == name }) ||
                link.split(' ').any { it.removePrefix("+").equals(name, ignoreCase = true) }
        }
    }

    fun clear() {
        buckets = null
        words.clear()
    }

    // A leading + distinguishes a continuation with no intervening space.
    private fun link(previous: String, joined: Boolean) = (if (joined) "+" else "") + previous.lowercase()

    private fun valid(text: String) = text.length in 1..48 && (text.all(Char::isMyanmarWord) ||
        (text.first().isLatinLetter() && text.last().isLatinLetter() &&
            text.all { it.isLatinLetter() || it in "'’" }))

    fun learn(text: String, previous: String?, day: Long, typed: Boolean = false, explicit: Boolean = false,
        regional: RegionalLanguage? = null, earlier: String? = null, joined: Boolean = false, inferred: Boolean = false) {
        if (!valid(text) || text.length == 1 && !text.first().isMyanmarWord()) return
        if (!explicit && text.lowercase() in Lexicon.typos && text == text.lowercase()) return
        val key = key(text, regional)
        buckets = null
        val old = words.remove(key)
        val factor = old?.decay(day) ?: 1.0
        val increment = if (typed) 0.3 else if (explicit) 1.5 else 1.0
        val spelling = if (!explicit && old != null && old.word.any(Char::isUpperCase) &&
            (text == text.uppercase() || text == text.lowercase())) old.word else text
        // Preserve the full association while giving inferred parts less standalone influence.
        val wordScore = (old?.weight ?: 0.0) * factor + if (inferred && typed) 0.05 else increment
        val item = Word(spelling, ((old?.uses ?: 0).coerceAtMost(254) + 1).coerceAtLeast(if (typed) 1 else 3),
            wordScore, day, regional)
        old?.context?.forEach { (name, score) -> item.context[name] = score * factor }
        if (regional == null && previous != null && valid(previous)) {
            val prior = link(previous, joined)
            item.context[prior] = (item.context[prior] ?: 0.0) + increment
            if (earlier != null && valid(earlier)) {
                val pair = earlier.lowercase() + " " + prior
                item.context[pair] = (item.context[pair] ?: 0.0) + increment
            }
        }
        words[key] = item
        if (words.size > 4096) {
            val weakest = words.minBy { it.value.weight * it.value.decay(day) * if (it.value.uses == 1) 0.25 else 1.0 }
            words.remove(weakest.key)
        }
        if (previous != null) {
            bound(false, 8192, day)
            bound(true, 4096, day)
        }
    }

    private fun bound(pair: Boolean, limit: Int, day: Long) {
        val count = words.values.sumOf { word -> word.context.keys.count { (' ' in it) == pair } }
        if (count <= limit) return
        val entries = words.values.flatMap { word ->
            val factor = word.decay(day)
            word.context.filterKeys { (' ' in it) == pair }.map { (key, weight) -> Triple(word, key, weight * factor) }
        }
        for ((word, key) in entries.sortedBy { it.third }.take(count - limit + limit / 32)) word.context.remove(key)
    }

    class Score(val text: String, val pair: Double, val single: Double, val weight: Double, val date: Long)

    // A joined link is enough to reconstruct one repeated phrase. The
    // exact boundary is already handled by next-word predictions.
    fun joinedBurmese(prefix: String, day: Long): Candidate? {
        if (prefix.length !in 1..23 || !prefix.all(Char::isMyanmarWord)) return null
        var title: String? = null
        var best = 0.5
        var boundary: Pair<String, String>? = null
        var boundaryScore = 0.0
        var date = Long.MIN_VALUE
        for (word in words.values) {
            if (word.regional != null || !word.word.first().isMyanmarWord()) continue
            for ((key, value) in word.context) {
                if (!key.startsWith('+') || value < 0.5 || key.length - 1 == prefix.length ||
                    key.length - 1 + word.word.length !in prefix.length..24 ||
                    !key.regionMatches(1, prefix, 0, minOf(prefix.length, key.length - 1))) continue
                val score = value * word.decay(day)
                if (score < 0.5) continue
                val combined = key.drop(1) + word.word
                if (combined == prefix && score > boundaryScore) {
                    boundary = key.drop(1) to word.word
                    boundaryScore = score
                }
                if (combined == prefix || score < best || !combined.startsWith(prefix) || score == best &&
                    (word.date < date || word.date == date && combined <= title.orEmpty())) continue
                title = combined
                best = score
                date = word.date
            }
        }
        // Resume joined next-word prediction across a manually typed pair.
        boundary?.let { (first, second) ->
            ranked("", second, day, emptySet(), prediction = true, earlier = first, joined = true)
                .firstOrNull { it.text.first().isMyanmarWord() }?.let { return Candidate(it.text, kind = Offer.NEXT) }
        }
        return title?.let { Candidate(it, before = prefix.length) }
    }

    fun rank(prefix: String, previous: String?, day: Long, common: Set<String>,
        prediction: Boolean = false, regional: RegionalLanguage? = null, earlier: String? = null,
        joined: Boolean = false): List<String> =
        ranked(prefix, previous, day, common, prediction, regional, earlier, joined).take(3).map { it.text }.toList()

    fun ranked(prefix: String, previous: String?, day: Long, common: Set<String>,
        prediction: Boolean = false, regional: RegionalLanguage? = null, earlier: String? = null,
        joined: Boolean = false, fuzzy: EnglishPrefix? = null): Sequence<Score> {
        if (prediction && previous.isNullOrBlank()) return emptySequence()
        val prior = previous?.let { link(it, joined) }
        val pair = if (earlier == null) null else earlier.lowercase() + " " + prior
        return candidates(prefix, fuzzy).asSequence().filter { word ->
            word.regional == regional &&
                (word.word.startsWith(prefix, true) || fuzzy?.matches(word.word.lowercase()) == true) &&
                (!prediction || prior in word.context || pair in word.context) &&
                (regional != null || word.uses >= (if (word.word.first().isMyanmarWord() ||
                    word.word.lowercase() in common) 2 else 3))
        }.mapNotNull { word ->
            val factor = word.decay(day)
            fun score(key: String?) = ((word.context[key] ?: 0.0) * factor).takeIf { it >= 0.25 } ?: 0.0
            val single = score(prior)
            val double = score(pair)
            val weight = word.weight * factor
            if (weight < 0.25 && !(prediction && joined && maxOf(single, double) >= 0.5)) null
            else if (prediction && single == 0.0 && double == 0.0) null
            else Score(word.word, double, single, weight, word.date)
        }.sortedWith(compareByDescending<Score> { it.pair }.thenByDescending { it.single }
            .thenByDescending { it.weight }.thenByDescending { it.date })
    }

    fun save(stream: DataOutputStream) = with(stream) {
        writeInt(4)
        writeInt(words.size)
        for (w in words.values) {
            writeUTF(w.regional?.code.orEmpty())
            writeUTF(w.word)
            writeInt(w.uses)
            writeDouble(w.weight)
            writeLong(w.date)
            writeInt(w.context.size)
            w.context.forEach { (key, value) -> writeUTF(key); writeDouble(value) }
        }
    }

    fun load(stream: DataInputStream) = with(stream) {
        val version = readInt()
        require(version in 1..4)
        val fresh = linkedMapOf<String, Word>()
        var remainingLinks = 8192 + 4096
        repeat(readInt().also { require(it in 0..4096) }) {
            val code = if (version >= 3) readUTF() else ""
            val language = if (code.isEmpty()) null else RegionalLanguage.entries.single { it.code == code }
            val item = Word(readUTF(), readInt(), readDouble(), readLong(), language)
            require(valid(item.word) && item.uses > 0 && item.weight.isFinite())
            val links = readInt()
            require(links in 0..remainingLinks)
            remainingLinks -= links
            repeat(links) {
                val link = readUTF()
                val score = readDouble()
                require(link.length <= 98 && score.isFinite() && score >= 0)
                item.context[link] = score
            }
            // Legacy associations may include automatic shortcut expansions.
            if (version == 1) item.context.clear()
            fresh[key(item.word, item.regional)] = item
        }
        buckets = null
        words.clear()
        words.putAll(fresh)
    }
}
