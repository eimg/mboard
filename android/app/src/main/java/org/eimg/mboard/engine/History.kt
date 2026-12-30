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
    val names get() = words.values.map { it.word }.distinct().sorted()
    fun copy() = History().also { copy ->
        for ((key, w) in words) {
            copy.words[key] = Word(w.word, w.uses, w.weight, w.date, w.regional, w.context.toMutableMap())
        }
    }

    fun forget(name: String) {
        words.entries.removeAll { it.value.word.equals(name, ignoreCase = true) }
        for (word in words.values) word.context.keys.removeAll { link ->
            link.split(' ').any { it.removePrefix("+").equals(name, ignoreCase = true) }
        }
    }
    fun clear() = words.clear()

    // A leading + distinguishes a continuation with no intervening space.
    private fun link(previous: String, joined: Boolean) = (if (joined) "+" else "") + previous.lowercase()

    private fun valid(text: String) = text.length in 1..48 && (text.all(Char::isMyanmarWord) ||
        (text.first().isLatinLetter() && text.last().isLatinLetter() &&
            text.all { it.isLatinLetter() || it in "'’" }))

    fun learn(text: String, previous: String?, day: Long, typed: Boolean = false, explicit: Boolean = false,
        regional: RegionalLanguage? = null, earlier: String? = null, joined: Boolean = false) {
        if (!valid(text) || text.length == 1 && !text.first().isMyanmarWord()) return
        if (!explicit && text.lowercase() in Lexicon.typos && text == text.lowercase()) return
        val key = key(text, regional)
        val old = words.remove(key)
        val factor = old?.decay(day) ?: 1.0
        val increment = if (typed) 0.3 else if (explicit) 1.5 else 1.0
        val spelling = if (!explicit && old != null && old.word.any(Char::isUpperCase) &&
            (text == text.uppercase() || text == text.lowercase())) old.word else text
        val item = Word(spelling, ((old?.uses ?: 0).coerceAtMost(254) + 1).coerceAtLeast(if (typed) 1 else 3),
            (old?.weight ?: 0.0) * factor + increment, day, regional)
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
        return words.values.asSequence().filter { word ->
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
            if (word.weight * factor < 0.25 || prediction && single == 0.0 && double == 0.0) null
            else Score(word.word, double, single, word.weight * factor, word.date)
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
        words.clear()
        words.putAll(fresh)
    }
}
