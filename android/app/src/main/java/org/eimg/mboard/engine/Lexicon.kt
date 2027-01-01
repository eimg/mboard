package org.eimg.mboard.engine

internal data class WordContext(val word: String, val previous: String? = null,
    val earlier: String? = null, val joined: Boolean = false)

/** Loaded once on the dictionary worker. Neither the engine nor its tests need Android. */
internal class Lexicon(private val predictions: PrefixTable?, read: (String) -> List<String>) {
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
    private val spacing = EnglishSpacing(rankedSpellings, ::continuationsFor)

    private fun continuationsFor(context: String) = nextWords[context].orEmpty() + corpus[context].orEmpty()

    fun knownBurmese(word: String) = word in conversational || myanmar.binarySearch(word) >= 0

    // Segment only a short, completed run on the dictionary worker. Use the
    // same ranked buckets and costs as Swift, with no second dictionary index.
    fun burmeseParts(run: String): List<String>? {
        if (run.length !in 4..24 || !run.all(Char::isMyanmarWord)) return null
        data class Path(val cost: Int, val parts: List<String>)
        val paths = arrayOfNulls<Path>(run.length + 1)
        paths[0] = Path(0, emptyList())
        for (i in run.indices) {
            val path = paths[i] ?: continue
            if (path.parts.size == 3 || i > 0 && run[i - 1] == '္') continue
            for ((rank, word) in burmeseRanked[run[i]].orEmpty().withIndex()) {
                if (!run.startsWith(word, i)) continue
                val end = i + word.length
                if (end < run.length && run[end] !in burmeseRanked) continue
                val cost = path.cost + 10000 + (if (word in conversational) 0 else 1000) + minOf(rank, 300)
                if (cost < (paths[end]?.cost ?: Int.MAX_VALUE)) paths[end] = Path(cost, path.parts + word)
            }
        }
        val parts = paths.last()?.parts ?: return null
        return parts.takeIf { it.size >= 2 && it.distinct().size == it.size }
    }

    fun learnBurmese(history: History, word: String, previous: String?, day: Long, typed: Boolean,
                     earlier: String? = null, joined: Boolean = false): Boolean {
        if (!knownBurmese(word)) {
            val parts = burmeseParts(word)
            if (parts != null) {
                var last = previous
                var prior = earlier
                for ((i, part) in parts.withIndex()) {
                    history.learn(part, last, day, typed, earlier = prior, joined = i > 0 || joined, inferred = true)
                    prior = last
                    last = part
                }
                return true
            }
            if (typed) return false
        }
        history.learn(word, previous, day, typed, earlier = earlier, joined = joined)
        return true
    }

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
        var keepSingles = false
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
            val learned = history.ranked(prefix, runContext?.previous, day, common, earlier = runContext?.earlier,
                joined = runContext?.joined == true).take(3).toList()
            learned.forEach { offer(it.text) }
            for (word in burmeseRanked[run[i]].orEmpty()) {
                if (found.size == 3) break
                offer(word)
            }
            if (i == 0 && at.atEnd && at.left.dropLast(run.length).endsWith(' ')) {
                // Score the complete spaced run only. Never infer a new word inside a stack.
                val left = at.left.dropLast(run.length)
                val words = rerank(left, prefix, found.keys.toList(), learned, my = true)
                found.clear()
                words.forEach(::offer)
            }
            if (prefix.length == 1 && learned.count { it.text in found } >= 2) keepSingles = true
            if (found.size >= 3) break
            val n = myanmar.binarySearch(prefix)
            var j = if (n < 0) -1 - n else n + 1
            while (j < myanmar.size && found.size < 3 && myanmar[j].startsWith(prefix)) {
                offer(myanmar[j++])
            }
            // Keep the longest matching prefix. Don't restart inside a complete phrase.
            if (found.isNotEmpty() || prefix in conversational) break
        }
        val result = found.values.toMutableList()
        if (!keepSingles && at.atEnd && owned != null && run.endsWith(owned.word)) {
            val pair = history.joinedBurmese(owned.word, day)
            if (pair != null && result.none { it.input.drop(it.before) == pair.input.drop(pair.before) }) {
                result.add(minOf(1, result.size), pair)
            }
        }
        return result.take(3)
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
        val plain = key.length in 3..18 && key.all { it in 'a'..'z' }
        val plainCase = token.drop(1).all(Char::isLowerCase) || token.all(Char::isUpperCase)
        val search = when {
            !plain -> null
            last.isNotEmpty() -> if (key.length >= 4 && key !in spelling) EnglishPrefix(key, wholeWord = true) else null
            plainCase -> EnglishPrefix(key)
            else -> null
        }
        val ranked = history.ranked(key, owned?.previous ?: prior, day, common, earlier = owned?.earlier,
            joined = owned?.joined == true, fuzzy = search.takeIf { last.isEmpty() })
        val learned = if (search == null) ranked.take(3).toList() else ranked.toList()
        val personal = learned.map { it.text }.filter { it.startsWith(key, true) }.take(3)
        val phrase = phrases.firstOrNull {
            it.count { c -> c == ' ' } == 1 && key.length > it.indexOf(' ') &&
                (last.isEmpty() || key.length == it.length - 1) && it.replace(" ", "").startsWith(key)
        }
        val direct = listOfNotNull(typos[key], contractions[key], phrase)
        val correct = plain && key.length >= 4 && key !in spelling
        val swap = if (correct) lengths[key.length].orEmpty().firstOrNull { swapped(key, it) } else null
        val context = if (prior == null) emptyList() else {
            val previous = left.trimEnd(' ').substringAfterLast('\n').lowercase().split(' ').takeLast(2)
            (previous.size downTo 1).flatMap { continuationsFor(previous.takeLast(it).joinToString(" ")) }
        }
        val exact = (personal.asSequence() + context.asSequence() + prefixes[key[0]].orEmpty().asSequence())
            .filter { !it.equals(token, true) && it.startsWith(key, true) }.distinct().take(3).toList()
        val split = if (plainCase && direct.isEmpty() && key !in spelling && exact.isEmpty() &&
            personal.none { it.equals(token, true) }) {
            (pairs[key]?.takeIf { correct } ?: spacing.split(key, last.isEmpty(), context))
                ?.split(' ')?.joinToString(" ") { if (it == "i") "I" else it }
        } else null
        if (search == null || direct.isNotEmpty() || split != null || swap != null ||
            learned.any { it.text.equals(token, true) }) {
            personal.forEach(::add)
            direct.forEach(::add)
            split?.let(::add)
            swap?.let(::add)
        } else {
            val fuzzy = search.corrections(spelling, common, frequent, exact.size, context, learned)
            val best = fuzzy.firstOrNull()
            if (best != null) {
                // Context can promote a correction above an unrelated exact prefix.
                if (exact.isNotEmpty() && (personal.isNotEmpty() || !best.contextual || exact.first() in context)) {
                    add(exact.first())
                }
                add(best.word)
                if (exact.isEmpty()) fuzzy.getOrNull(1)?.let { add(it.word) }
            }
        }
        exact.forEach(::add)
        // A straight completion only extends the typed prefix. Keep the exact spelling
        // available whenever an offer would change it or fewer than three matches exist.
        val choices = words.take(3)
        val keep = choices.size < 3 || choices.any { !it.startsWith(token) }
        // Never reorder a correction, word split, contraction or explicit change of case.
        val ordered = if (at.atEnd && left.endsWith(' ') && plainCase && choices.all { it.startsWith(token) })
            rerank(left, token, choices, learned, my = false, caps = allCaps)
        else choices
        val result = ordered.take(if (keep) 2 else 3).map { Candidate(it, it, first.length, last.length) }
        return if (keep) result + Candidate.keep(token) else result
    }

    private fun rerank(left: String, prefix: String, base: List<String>, learned: List<History.Score>,
                       my: Boolean, caps: Boolean = false): List<String> {
        val table = predictions ?: return base
        val tokens = left.takeLast(128).substringAfterLast('\n').trimEnd(' ').lowercase()
            .replace('’', '\'').split(' ').filter { it.isNotEmpty() }
        val last = tokens.lastOrNull() ?: return base
        val pair = if (tokens.size > 1) tokens.takeLast(2).joinToString(" ") else null
        val needle = prefix.lowercase().replace('’', '\'')
        fun matches(word: String) = word.length > prefix.length && word.startsWith(needle, true)
        val model = (pair?.let(table::words).orEmpty() + table.words(last)).filter(::matches)
        val bundled = if (my) continuations[last].orEmpty()
            else pair?.let(::continuationsFor).orEmpty().ifEmpty { continuationsFor(last) }
        val built = bundled.distinct().take(3).filter(::matches)
        if (model.isEmpty() && built.isEmpty()) return base
        val personal = base.filter { title ->
            learned.any { it.text.equals(title, true) && (it.single > 0 || it.pair > 0) }
        }
        val result = mutableListOf<String>()
        fun add(word: String?) {
            if (word == null || result.size == 3 || result.any { it.equals(word, true) }) return
            val suffix = word.drop(prefix.length)
            result += base.firstOrNull { it.equals(word, true) }
                ?: (prefix + if (caps) suffix.uppercase() else suffix)
        }
        add(personal.firstOrNull())
        add(model.firstOrNull())
        add(built.firstOrNull())
        add(base.firstOrNull())
        personal.forEach(::add)
        model.forEach(::add)
        built.forEach(::add)
        base.forEach(::add)
        return result
    }

    private fun swapped(a: String, b: String): Boolean {
        if (a.length != b.length) return false
        val i = a.indices.firstOrNull { a[it] != b[it] } ?: return false
        return i < a.lastIndex && a[i] == b[i + 1] && a[i + 1] == b[i] &&
            a.regionMatches(i + 2, b, i + 2, a.length - i - 2)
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
            "how are you", "on my way", "see you soon", "see you tomorrow", "see you tonight", "be right back",
            "looking forward to", "for your help", "for your time", "nice to meet", "have a good",
            "have a nice", "i love you")
    }
}
