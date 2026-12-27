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
        for (word in words.values) word.context.remove(name.lowercase())
    }
    fun clear() = words.clear()

    fun learn(text: String, previous: String?, day: Long, typed: Boolean = false, explicit: Boolean = false,
        regional: RegionalLanguage? = null) {
        if (text.length !in 2..40 || !(text.all { it.isMyanmarWord() } ||
                (text.first().isLatinLetter() && text.last().isLatinLetter() &&
                    text.all { it.isLatinLetter() || it in "'’" }))) return
        if (!explicit && text.lowercase() in Lexicon.typos) return
        val key = key(text, regional)
        val old = words.remove(key)
        val factor = old?.decay(day) ?: 1.0
        val item = Word(text, (old?.uses ?: 0) + if (explicit) 3 else 1,
            (old?.weight ?: 0.0) * factor + if (typed) 0.3 else 1.0, day, regional)
        old?.context?.forEach { (name, score) -> item.context[name] = score * factor }
        if (previous != null && previous.length in 1..32 &&
            (text.first().isMyanmarWord() && previous.all(Char::isMyanmarWord) ||
                text.first().isLatinLetter() && previous.all(Char::isLatinLetter))) {
            val prior = previous.lowercase()
            item.context[prior] = (item.context[prior] ?: 0.0) + 1.0
            if (item.context.size > 6) item.context.remove(item.context.minBy { it.value }.key)
        }
        words[key] = item
        if (words.size > 256) {
            val weakest = words.minBy { it.value.weight * it.value.decay(day) }
            words.remove(weakest.key)
        }
    }

    fun rank(prefix: String, previous: String?, day: Long, common: Set<String>,
        prediction: Boolean = false, regional: RegionalLanguage? = null): List<String> {
        if (prediction && previous.isNullOrBlank()) return emptyList()
        val needle = prefix.lowercase()
        return words.values.asSequence().filter {
            // Regional history only contains confirmed suggestion picks, never typed passages.
            it.regional == regional && it.word.startsWith(needle, true) &&
                (regional != null || it.uses >= (if (it.word.lowercase() in common) 2 else 3)) &&
                (!prediction || previous?.lowercase() in it.context.keys)
        }.sortedByDescending { word ->
            (word.weight + 2 * (word.context[previous?.lowercase()] ?: 0.0)) * word.decay(day)
        }.take(3).map { it.word }.toList()
    }

    fun save(stream: DataOutputStream) = with(stream) {
        writeInt(3)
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
        require(version in 1..3)
        val fresh = linkedMapOf<String, Word>()
        repeat(readInt().also { require(it in 0..256) }) {
            val code = if (version >= 3) readUTF() else ""
            val language = if (code.isEmpty()) null else RegionalLanguage.entries.single { it.code == code }
            val item = Word(readUTF(), readInt(), readDouble(), readLong(), language)
            require(item.word.length in 2..40 && item.uses > 0 && item.weight.isFinite())
            repeat(readInt().also { require(it in 0..6) }) { item.context[readUTF()] = readDouble() }
            // Legacy associations may include automatic shortcut expansions.
            if (version == 1) item.context.clear()
            fresh[key(item.word, item.regional)] = item
        }
        words.clear()
        words.putAll(fresh)
    }
}
