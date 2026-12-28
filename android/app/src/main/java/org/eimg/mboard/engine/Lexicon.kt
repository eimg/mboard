package org.eimg.mboard.engine

import kotlin.math.abs

internal data class WordContext(val word: String, val previous: String? = null,
    val earlier: String? = null, val joined: Boolean = false)

/** Loaded once on the dictionary worker. Neither the engine nor its tests need Android. */
internal class Lexicon(read: (String) -> List<String>) {
    private val myanmar = read("BurmeseWords.txt").sorted()
    private val conversational = read("conversational.txt").toSet()
    private val burmeseRanked = read("BurmeseRanked.txt").groupBy { it.first() }
    private val continuations = read("BurmeseNextWords.tsv").associate {
        val row = it.split('\t')
        row.first() to row.drop(1)
    }
    private val corpus = read("EnglishNextWords.tsv").associate {
        val row = it.split('\t')
        row.first() to row.drop(1)
    }
    private val contractions = read("contractions.txt").associateBy { it.lowercase().replace("'", "") }
    private val frequent = read("english.txt")
    val common = frequent.map { it.lowercase() }.toSet() + conversational
    private val rankedSpellings = read("EnglishSpelling.txt")
    private val english = (frequent + contractions.values + rankedSpellings + corpus.keys.flatMap { it.split(' ') } +
        corpus.values.flatten() + typos.values + phrases.flatMap { it.split(' ') })
        .filter { it.length > 1 }.distinctBy { it.lowercase() }
    private val prefixes = english.groupBy { it.first().lowercaseChar() }
    // Retain frequency order for corrections, independently of the everyday prefix priorities.
    private val spelling = (rankedSpellings + english.map { it.lowercase() }).toSet()
    private val lengths = spelling.groupBy { it.length }
    private val pairs = corpus.flatMap { (context, following) ->
        if (' ' in context) emptyList() else following.map { context to it }
    }.associate { (a, b) -> (a + b).lowercase() to "$a $b" }
    private val nextWords = phrases.groupBy({ it.substringBeforeLast(" ") }, { it.substringAfterLast(" ") })

    private fun continuationsFor(context: String) = nextWords[context].orEmpty() + corpus[context].orEmpty()

    fun knownBurmese(word: String) = word in conversational || myanmar.binarySearch(word) >= 0

    fun lookup(
        at: Window, my: Boolean, shift: Shift, history: History, day: Long,
        shortcuts: List<Shortcut> = emptyList(), deferred: Boolean = false, owned: WordContext? = null
    ): List<Candidate> {
        direct(at, my, shortcuts)?.let { if (it.isNotEmpty() || owned == null) return it }
        val spaced = at.left.endsWith(' ')
        val next = mutableListOf<Candidate>()
        val seen = mutableSetOf<String>()
        if (at.atEnd && (spaced || deferred || owned != null)) {
            val tokens = at.left.substringAfterLast('\n').trimEnd(' ').split(' ').filter { it.isNotBlank() }
            val one = (owned?.word ?: tokens.lastOrNull())?.lowercase() ?: return emptyList()
            val earlier = owned?.previous ?: tokens.dropLast(1).lastOrNull()?.lowercase()
            val two = if (earlier == null) one else earlier.lowercase() + " " + one
            val joined = !spaced && one.first().isMyanmarWord()
            fun add(word: String, gap: Boolean) {
                if (next.size >= 3 || !seen.add(word.lowercase())) return
                val title = when {
                    word.first().isMyanmarWord() || shift == Shift.OFF -> word
                    shift == Shift.LOCKED -> word.uppercase()
                    else -> word.replaceFirstChar(Char::uppercaseChar)
                }
                next += Candidate(title, (if (gap) " " else "") + title, kind = Offer.NEXT)
            }
            history.rank("", one, day, common, prediction = true, earlier = earlier, joined = joined)
                .filter { it.first().isMyanmarWord() == my || it.first().isMyanmarWord() != one.first().isMyanmarWord() }
                .forEach { add(it, !spaced && !joined) }
            if (joined && next.size < 3) {
                history.rank("", one, day, common, prediction = true, earlier = earlier)
                    .filter { it.first().isLatinLetter() }.forEach { add(it, true) }
            }
            if (spaced || deferred) {
                val fallback = if (my && !deferred) continuations[one].orEmpty()
                    else continuationsFor(two).ifEmpty { continuationsFor(one) }
                fallback.forEach { add(it, !spaced) }
                return next
            }
        }
        val matches = if (my) burmese(at, history, day, owned) else latin(at, history, day, shift, owned)
        return (next + matches.filter { choice -> next.none { it.title == choice.title ||
            it.input == choice.input.drop(choice.before) } }).take(3)
    }

    private fun burmese(at: Window, history: History, day: Long, owned: WordContext?): List<Candidate> {
        val run = at.left.takeLast(48).takeLastWhile { it.isMyanmarWord() }
        if (run.isEmpty() || at.right.firstOrNull()?.isMyanmarWord() == true) return emptyList()
        val found = linkedMapOf<String, Candidate>()
        for (i in run.indices) {
            if (run[i] !in 'က'..'ဪ' && run[i] !in '၌'..'၏' && run[i] != 'ႎ') continue
            if (i > 0 && run[i - 1] == '္') continue
            val prefix = run.substring(i)
            fun offer(word: String) {
                if (word != prefix && word.startsWith(prefix) && !at.right.startsWith(word.drop(prefix.length))) {
                    found.putIfAbsent(word, Candidate(word, before = prefix.length))
                }
            }
            val runContext = owned?.takeIf { prefix == it.word }
            history.rank(prefix, runContext?.previous, day, common, earlier = runContext?.earlier,
                joined = runContext?.joined == true).forEach(::offer)
            for (word in burmeseRanked[run[i]].orEmpty()) {
                if (found.size == 3) break
                offer(word)
            }
            if (found.size >= 3) break
            val n = myanmar.binarySearch(prefix)
            var j = if (n < 0) -1 - n else n + 1
            while (j < myanmar.size && found.size < 3 && myanmar[j].startsWith(prefix)) {
                offer(myanmar[j++])
            }
            // Keep the longest matching prefix. Don't restart inside a complete phrase.
            if (found.isNotEmpty() || prefix in conversational) break
        }
        return found.values.take(3)
    }

    private fun latin(at: Window, history: History, day: Long, shift: Shift, owned: WordContext?): List<Candidate> {
        val first = at.left.takeLastWhile(::part)
        if (first.isEmpty()) return emptyList()
        val last = at.right.takeWhile(::part)
        val token = first + last
        if (token.length > 48 || !token.first().isLatinLetter()) return emptyList()
        val left = at.left.dropLast(first.length)
        if (!safeStart(left, at.hasStart) || !Shortcuts.rightBoundary(at.right.drop(last.length))) return emptyList()
        val key = token.lowercase().replace('’', '\'')
        val allCaps = shift == Shift.LOCKED || token.length > 1 && token == token.uppercase()
        val words = linkedSetOf<String>()
        fun add(word: String) {
            val label = when {
                allCaps -> word.uppercase()
                token[0].isUpperCase() -> word.replaceFirstChar(Char::uppercaseChar)
                else -> word
            }
            if (label != token && label.lowercase() !in words.map { it.lowercase() }) words.add(label)
        }
        val prior = previousWord(left)
        history.rank(key, owned?.previous ?: prior, day, common, earlier = owned?.earlier,
            joined = owned?.joined == true).forEach(::add)
        typos[key]?.let(::add)
        contractions[key]?.let(::add)
        phrases.firstOrNull {
            it.replace(" ", "").startsWith(key) && key.length > it.indexOf(' ') && it.count { c -> c == ' ' } == 1
        }?.let(::add)
        val correct = key.length in 4..18 && key !in spelling && key.all { it in 'a'..'z' }
        if (correct && words.size < 2) {
            pairs[key]?.let(::add)
            lengths[key.length].orEmpty().firstOrNull { swapped(key, it) }?.let(::add)
        }
        // Prefer a matching continuation of the preceding phrase before general frequency.
        if (prior != null) {
            val context = left.trimEnd(' ').substringAfterLast('\n').lowercase().split(' ').takeLast(2)
            for (count in context.size downTo 1) {
                for (word in continuationsFor(context.takeLast(count).joinToString(" "))) {
                    if (word.startsWith(key, true)) add(word)
                }
            }
        }
        for (word in prefixes[key[0]].orEmpty()) {
            if (words.size >= 3) break
            if (word.startsWith(key, true)) add(word)
        }
        if (correct && words.size < 2) {
            for (size in listOf(key.length, key.length + 1, key.length - 1)) {
                for (word in lengths[size].orEmpty()) {
                    if (words.size >= 2) break
                    if (oneEdit(key, word)) add(word)
                }
            }
            if (key.length >= 7 && words.size < 2) {
                val matrix = IntArray((key.length + 1) * (key.length + 3))
                for (size in key.length - 2..key.length + 2) {
                    for (word in lengths[size].orEmpty()) {
                        if (words.size >= 2) break
                        if (word.regionMatches(0, key, 0, 2) && withinTwo(key, word, matrix)) add(word)
                    }
                }
            }
        }
        // A straight completion only extends the typed prefix. Keep the exact spelling
        // available whenever an offer would change it or fewer than three matches exist.
        val choices = words.take(3)
        val keep = choices.size < 3 || choices.any { !it.startsWith(token) }
        val result = choices.take(if (keep) 2 else 3).map { Candidate(it, it, first.length, last.length) }
        return if (keep) result + Candidate.keep(token) else result
    }

    private fun swapped(a: String, b: String): Boolean {
        if (a.length != b.length) return false
        val i = a.indices.firstOrNull { a[it] != b[it] } ?: return false
        return i < a.lastIndex && a[i] == b[i + 1] && a[i + 1] == b[i] &&
            a.regionMatches(i + 2, b, i + 2, a.length - i - 2)
    }

    // Optimal string alignment distance. Reuse one bounded scratch matrix per lookup.
    private fun withinTwo(a: String, b: String, cells: IntArray): Boolean {
        val stride = b.length + 1
        for (j in b.indices) cells[j + 1] = j + 1
        for (i in 1..a.length) {
            val row = i * stride
            cells[row] = i
            for (j in 1..b.length) {
                val k = row + j
                val cost = if (a[i - 1] == b[j - 1]) 0 else 1
                cells[k] = minOf(cells[k - stride] + 1, cells[k - 1] + 1, cells[k - stride - 1] + cost)
                if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1])
                    cells[k] = minOf(cells[k], cells[k - 2 * stride - 2] + 1)
            }
        }
        return cells[a.length * stride + b.length] <= 2
    }

    private fun oneEdit(a: String, b: String): Boolean {
        if (abs(a.length - b.length) > 1) return false
        if (a.length > b.length) return oneEdit(b, a)
        for (i in a.indices) {
            if (a[i] != b[i]) {
                val next = if (a.length == b.length) i + 1 else i
                return a.regionMatches(next, b, i + 1, a.length - next)
            }
        }
        return a.length != b.length
    }

    companion object {
        /** Null requests dictionary ranking. Numbers and shortcuts need no dictionary startup. */
        fun direct(at: Window, my: Boolean, shortcuts: List<Shortcut>): List<Candidate>? {
            if (!at.collapsed || at.left.isEmpty()) return emptyList()
            val replacements = Shortcuts.replacements(at, shortcuts)
            if (replacements.isNotEmpty()) {
                return replacements + Candidate.keep(at.left.takeLast(replacements.first().before))
            }
            val tail = at.left.last()
            if (tail == '=') return Calculator.offers(at)
            val word = if (my) tail.isMyanmarWord() else part(tail)
            return if (word || tail == ' ' && at.atEnd) null else emptyList()
        }

        fun part(c: Char) = c.isLatinLetter() || c == '\'' || c == '’'
        fun safeStart(left: String, atStart: Boolean) = left.lastOrNull()?.let {
            it.isWhitespace() || it in "([{\"'“‘"
        } ?: atStart
        fun previousWord(left: String, my: Boolean = false): String? {
            // Never take part of a continuous Myanmar run as a separate previous word.
            if (my && !left.endsWith(' ')) return null
            val word = left.trimEnd(' ').substringAfterLast(' ').substringAfterLast('\n')
            if (word.length !in 1..32) return null
            return word.takeIf { if (my) it.all(Char::isMyanmarWord) else it.all(Char::isLatinLetter) }
        }

        val typos = mapOf("teh" to "the", "helo" to "hello", "thier" to "their",
            "recieve" to "receive", "adn" to "and", "becuase" to "because")
        private val phrases = listOf("thank you", "see you", "good morning", "how are", "are you",
            "can you", "let me", "call me", "miss you", "love you", "on my", "of course",
            "a lot", "for you", "see ya", "right now", "talk soon", "take care", "hello there",
            "hello again", "hi there", "hey there", "happy birthday", "good night", "good luck",
            "how are you", "on my way", "see you soon", "see you tomorrow", "be right back",
            "looking forward to", "for your help", "for your time", "nice to meet", "have a good",
            "have a nice", "i love you")
    }
}
