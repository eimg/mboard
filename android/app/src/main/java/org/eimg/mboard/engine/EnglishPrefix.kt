package org.eimg.mboard.engine

/** Keep edit limits and weights in sync with Core/EnglishPrefix.swift. */
internal class EnglishPrefix(private val input: String, private val wholeWord: Boolean = false) {
    private val edits = if (input.length >= 7) 2 else 1

    companion object {
        // Horizontal and diagonal neighbors on staggered QWERTY rows, indexed a...z.
        private val neighbors = arrayOf(
            "qwsz", "vghn", "xdfv", "serfcx", "wsdr", "drtgvc", "ftyhbv", "gyujnb", "ujko",
            "huikmn", "jiolm", "kop", "njk", "bhjm", "iklp", "ol", "wa", "edft", "awedxz",
            "rfgy", "yhji", "cfgb", "qase", "zsdc", "tghu", "asx"
        )
    }

    // Follow equal runs directly. Only branch at a mismatch, at most twice.
    private fun cost(word: String, start: Int, offset: Int, remaining: Int): Int {
        var i = start
        var j = offset
        while (i < input.length && j < word.length && input[i] == word[j]) { i++; j++ }
        if (i == input.length) {
            if (!wholeWord) return 0
            return if (word.length - j <= remaining) 14 * (word.length - j) else 100
        }
        if (remaining == 0 || input.length - i > word.length - j + remaining) return 100
        val repeated = i > 0 && input[i] == input[i - 1]
        var best = 100
        if (repeated || input.length > 3) {
            best = (if (repeated) 10 else 15) + cost(word, i + 1, j, remaining - 1)
        }
        if (j == word.length) return best
        val nearby = word[j] in neighbors[input[i] - 'a']
        if (nearby || input.length > 3) {
            val edge = if (i == 0 || i == input.lastIndex) 2 else 0
            best = minOf(best, (if (nearby) 11 else 18) + edge + cost(word, i + 1, j + 1, remaining - 1))
        }
        if (input.length > 3) best = minOf(best, 14 + cost(word, i, j + 1, remaining - 1))
        if (i < input.lastIndex && j < word.lastIndex && input[i] == word[j + 1] && input[i + 1] == word[j]) {
            best = minOf(best, 10 + cost(word, i + 2, j + 2, remaining - 1))
        }
        return best
    }

    private fun distance(word: String): Int {
        if (word.length < maxOf(3, input.length - edits)) return 100
        if (wholeWord && word.length > input.length + edits) return 100
        // With one edit at least one of the first two letters must survive.
        if (edits == 1 && word[0] != input[0] && word[1] != input[1] &&
            word[0] != input[1] && word[1] != input[0]) return 100
        return cost(word, 0, 0, edits)
    }

    fun matches(word: String) = word.all { it in 'a'..'z' } && distance(word) < 100

    fun singleEdit(word: String): Int =
        if (kotlin.math.abs(word.length - input.length) > 1) 100 else cost(word, 0, 0, 1)

    class Match(val word: String, val contextual: Boolean, val score: Int)

    fun corrections(vocabulary: Set<String>, common: Set<String>, frequent: List<String>, exactCount: Int,
                    context: List<String>, learned: List<History.Score>): List<Match> {
        val valid = input in vocabulary
        val results = mutableListOf<Match>()
        val seen = mutableSetOf<String>()
        fun add(word: String, key: String, cost: Int, personal: Boolean = false, contextual: Boolean = false) {
            if (cost !in 1..99 || valid && !contextual || !seen.add(key)) return
            val bonus = (if (contextual) 16 else 0) + (if (personal) 5 else 0) + (if (key in common) 3 else 0)
            results += Match(word, contextual, cost - bonus)
        }
        for (entry in learned) {
            val key = entry.text.lowercase()
            if (key.all { it in 'a'..'z' }) add(entry.text, key, distance(key), personal = true,
                contextual = entry.pair > 0 || entry.single > 0 || key in context)
        }
        for (word in context) {
            if (word.all { it in 'a'..'z' }) add(word, word, distance(word), contextual = true)
        }
        if (!valid && exactCount < 3) {
            for (word in frequent.asSequence() + vocabulary.asSequence()) {
                val cost = distance(word)
                // With a literal match, only a swap, repeat or internal adjacent slip merits a slot.
                if (cost in 1..99 && (exactCount == 0 || cost <= 11) && word.all { it in 'a'..'z' }) {
                    add(word, word, cost)
                }
            }
        }
        // Stable ties retain personal rank, phrase order and corpus frequency.
        return results.sortedBy { it.score }.take(2)
    }
}

/** Keep dictionary boundaries, thresholds and ranking in sync with Core/EnglishPrefix.swift. */
internal class EnglishSpacing(ranked: List<String>, private val following: (String) -> List<String>) {
    private val extras = ("a i am an as at be by do go he hi if in is it me my no of oh ok on or so to up us we ya " +
        "hello goodbye download offline password reply update").split(' ')
    private val words = extras + ranked
    private val ranks = words.withIndex().associate { it.value to it.index }
    private val initials = words.groupBy { it.first() }
    private val compounds = setOf("notebook", "somehow", "sunflower", "waterfall")

    private fun rarity(word: String) = minOf(6, (ranks[word] ?: 6000) / 250)

    fun split(key: String, atEnd: Boolean, context: List<String>): String? {
        if (key.length !in 4..32 || key.any { it !in 'a'..'z' } ||
            key in ranks || key in compounds) return null
        var best: String? = null
        var lowest = Int.MAX_VALUE
        fun offer(head: String, last: String, score: Int) {
            if (score >= lowest) return
            lowest = score
            best = "$head $last"
        }

        // Prefer attested phrases, especially for very short fragments.
        fun finish(first: String, middle: String?, offset: Int) {
            val head = if (middle == null) first else "$first $middle"
            val tail = key.substring(offset)
            val next = following(head).ifEmpty { if (middle == null) emptyList() else following(middle) }
            val base = rarity(first) + (if (middle == null) 0 else 5 + rarity(middle)) -
                (if (first in context) 5 else 0)
            fun consider(last: String, penalty: Int) {
                val linked = last in next
                if (!linked && (key.length < 5 || last.length < 2 || middle != null && key.length < 8)) return
                offer(head, last, base + rarity(last) + penalty - (if (linked) 12 else 0))
            }
            if (tail in ranks) {
                consider(tail, 0)
                return
            }
            if (!atEnd) return
            for (word in next) if (word.startsWith(tail) && word in ranks) consider(word, 25)
            if (tail.length < 3 || key.length < 6) return
            for (word in initials[key[offset]].orEmpty()) if (word.startsWith(tail)) consider(word, 25)
        }
        for (i in 1..minOf(18, key.lastIndex)) {
            val first = key.take(i)
            if (first !in ranks) continue
            finish(first, null, i)
            for (j in i + 2..minOf(i + 18, key.lastIndex)) {
                val middle = key.substring(i, j)
                if (middle in ranks) finish(first, middle, j)
            }
        }
        // Require one intact word and one full-word edit.
        if (best != null || !atEnd || key.length < 8) return best
        // Prefer a one-edit spelling correction over both a split and a typo.
        if (key.length <= 18) {
            val single = EnglishPrefix(key, wholeWord = true)
            if (initials[key.first()].orEmpty().any { single.singleEdit(it) < 100 }) return null
        }
        for (i in 3..minOf(18, key.length - 3)) {
            val left = key.take(i)
            val right = key.drop(i)
            val repairLeft = right in ranks
            if (!repairLeft && left !in ranks) continue
            val damaged = if (repairLeft) left else right
            if (damaged.length !in 4..18) continue
            val search = EnglishPrefix(damaged, wholeWord = true)
            for (word in initials[damaged.first()].orEmpty()) {
                val edit = search.singleEdit(word)
                if (edit >= 100) continue
                val first = if (repairLeft) word else left
                val last = if (repairLeft) right else word
                val linked = last in following(first)
                val lengthChange = if (word.length == damaged.length) 0 else 4
                offer(first, last, edit + lengthChange + rarity(first) + rarity(last) - (if (linked) 12 else 0))
            }
        }
        return best
    }
}
