import Foundation

/// A bounded search over the typed part only. Unwritten letters cost nothing.
/// Keep the weights and edit limits in sync with Android's EnglishPrefix.
struct EnglishPrefix {
    private let key: String
    private let input: [UInt8]
    private let edits: Int

    private let wholeWord: Bool

    init?(_ source: String, wholeWord: Bool = false) {
        // Preserve deliberate internal capitals in names like MBoard.
        guard source.dropFirst().allSatisfy(\.isLowercase) || source.allSatisfy(\.isUppercase) else { return nil }
        key = source.lowercased()
        guard (3...18).contains(key.utf8.count), key.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
        input = Array(key.utf8)
        self.wholeWord = wholeWord
        edits = input.count >= 7 ? 2 : 1
    }

    // Horizontal and diagonal neighbors on staggered QWERTY rows, indexed a...z.
    private static let neighbors = [
        "qwsz", "vghn", "xdfv", "serfcx", "wsdr", "drtgvc", "ftyhbv", "gyujnb", "ujko",
        "huikmn", "jiolm", "kop", "njk", "bhjm", "iklp", "ol", "wa", "edft", "awedxz",
        "rfgy", "yhji", "cfgb", "qase", "zsdc", "tghu", "asx"
    ].map { Array($0.utf8) }

    // Follow equal runs directly. Only branch at a mismatch, at most twice.
    private func cost(_ word: [UInt8], _ start: Int, _ offset: Int, _ remaining: Int) -> Int {
        var i = start, j = offset
        while i < input.count && j < word.count && input[i] == word[j] { i += 1; j += 1 }
        if i == input.count {
            if !wholeWord { return 0 }
            return word.count - j <= remaining ? 14 * (word.count - j) : 100
        }
        guard remaining > 0, input.count - i <= word.count - j + remaining else { return 100 }
        let repeated = i > 0 && input[i] == input[i - 1]
        var best = 100
        if repeated || input.count > 3 {
            best = (repeated ? 10 : 15) + cost(word, i + 1, j, remaining - 1)
        }
        guard j < word.count else { return best }
        let nearby = Self.neighbors[Int(input[i]) - 97].contains(word[j])
        if nearby || input.count > 3 {
            // More evidence if the letters after a slip still agree.
            let edge = i == 0 || i == input.count - 1 ? 2 : 0
            best = min(best, (nearby ? 11 : 18) + edge + cost(word, i + 1, j + 1, remaining - 1))
        }
        if input.count > 3 {
            best = min(best, 14 + cost(word, i, j + 1, remaining - 1))
        }
        if i + 1 < input.count && j + 1 < word.count && input[i] == word[j + 1] && input[i + 1] == word[j] {
            best = min(best, 10 + cost(word, i + 2, j + 2, remaining - 1))
        }
        return best
    }

    private func distance(_ word: [UInt8]) -> Int {
        guard word.count >= max(3, input.count - edits) else { return 100 }
        // With one edit at least one of the first two letters must survive.
        if edits == 1 && word[0] != input[0] && word[1] != input[1] &&
            word[0] != input[1] && word[1] != input[0] { return 100 }
        return cost(word, 0, 0, edits)
    }

    func matches(_ key: String) -> Bool {
        key.utf8.allSatisfy { (97...122).contains($0) } && distance(Array(key.utf8)) < 100
    }

    fileprivate func singleEdit(_ word: String) -> Int {
        guard abs(word.utf8.count - input.count) <= 1 else { return 100 }
        return cost(Array(word.utf8), 0, 0, 1)
    }

    fileprivate static let words = Completions.bundledWords("EnglishSpelling")
    static let prefixes = Dictionary(grouping: words, by: { $0.utf8.first! })
    private static let vocabulary = (Completions.english.filter { $0.allSatisfy(\.isLetter) } + words)
        .map { Array($0.utf8) }
    private static let known = Set(words)

    struct Match {
        let word: String
        let learned: Bool
        let contextual: Bool
        let score: Int
    }

    func corrections(exactCount: Int, context: [String],
                     learned: [String], associations: Set<String>) -> [Match] {
        let valid = Self.known.contains(key) || Completions.isEverydayEnglish(key)
        var results = [Match]()
        var seen = Set<String>()
        func add(_ word: String, cost: Int, learned: Bool = false, contextual: Bool = false) {
            guard cost > 0, cost < 100, !valid || contextual else { return }
            let normalized = Completions.key(word)
            guard seen.insert(normalized).inserted else { return }
            let bonus = (contextual ? 16 : 0) + (learned ? 5 : 0) + (Completions.isEverydayEnglish(word) ? 3 : 0)
            results.append(Match(word: word, learned: learned, contextual: contextual, score: cost - bonus))
        }
        for word in learned {
            let lower = Completions.key(word)
            guard lower.utf8.allSatisfy({ (97...122).contains($0) }) else { continue }
            add(word, cost: distance(Array(lower.utf8)), learned: true,
                contextual: associations.contains(lower) || context.contains(lower))
        }
        for word in context where word.utf8.allSatisfy({ (97...122).contains($0) }) {
            add(word, cost: distance(Array(word.utf8)), contextual: true)
        }
        // Keep a full row of exact completions unless history or context supplies evidence.
        if !valid && exactCount < 3 {
            for word in Self.vocabulary {
                let cost = distance(word)
                // With a literal match, only a swap, repeat or internal adjacent slip
                // merits a slot. Do not suggest deleting the last key of a good prefix.
                if cost > 0 && cost < 100 && (exactCount == 0 || cost <= 11) {
                    add(String(decoding: word, as: UTF8.self), cost: cost)
                }
            }
        }
        // Stable ties retain personal rank, phrase order and corpus frequency.
        return Array(results.sorted { $0.score < $1.score }.prefix(2))
    }
}

/// Search dictionary boundaries, never combinations of the entire vocabulary.
/// Keep the thresholds and ranking in sync with Android's EnglishSpacing.
enum EnglishSpacing {
    // The frequency list excludes one- and two-letter words and some greetings.
    private static let extras = """
    a i am an as at be by do go he hi if in is it me my no of oh ok on or so to up us we ya
    hello goodbye download offline password reply update
    """.split(whereSeparator: \.isWhitespace).map(String.init)
    private static let words = extras + EnglishPrefix.words
    private static let ranks = Dictionary(words.enumerated().map { ($0.element, $0.offset) },
                                          uniquingKeysWith: min)
    private static let initials = Dictionary(grouping: words, by: { $0.utf8.first! })

    static func known(_ key: String) -> Bool {
        ranks[key] != nil || ["notebook", "somehow", "sunflower", "waterfall"].contains(key)
    }

    static func split(_ key: String, atEnd: Bool, context: [String]) -> String? {
        guard (4...32).contains(key.utf8.count), key.utf8.allSatisfy({ (97...122).contains($0) }),
              !known(key) else { return nil }
        let bytes = Array(key.utf8)
        func part(_ start: Int, _ end: Int) -> String { String(decoding: bytes[start..<end], as: UTF8.self) }
        func rarity(_ word: String) -> Int { min(6, (ranks[word] ?? 6000) / 250) }
        var best: String?
        var lowest = Int.max
        func offer(_ head: String, _ last: String, _ score: Int) {
            guard score < lowest else { return }
            lowest = score
            best = head + " " + last
        }

        // Charge a small penalty for another boundary. An attested phrase
        // outweighs frequency alone, especially for very short fragments.
        func finish(_ first: String, _ middle: String?, _ offset: Int) {
            let head = middle.map { first + " " + $0 } ?? first
            let tail = part(offset, bytes.count)
            let next = NextWordContext.englishWords(after: middle ?? first, previous: middle == nil ? nil : first)
            let base = rarity(first) + (middle.map { 5 + rarity($0) } ?? 0) - (context.contains(first) ? 5 : 0)
            func consider(_ last: String, _ penalty: Int) {
                let linked = next.contains(last)
                guard linked || (bytes.count >= 5 && last.count >= 2 && (middle == nil || bytes.count >= 8)) else { return }
                offer(head, last, base + rarity(last) + penalty - (linked ? 12 : 0))
            }
            if ranks[tail] != nil {
                consider(tail, 0)
                return
            }
            guard atEnd else { return }
            for word in next where word.hasPrefix(tail) && ranks[word] != nil {
                consider(word, 25)
            }
            guard tail.count >= 3, bytes.count >= 6 else { return }
            for word in initials[bytes[offset]] ?? [] where word.hasPrefix(tail) {
                consider(word, 25)
            }
        }
        for i in 1...min(18, bytes.count - 1) {
            let first = part(0, i)
            guard ranks[first] != nil else { continue }
            finish(first, nil, i)
            if i + 2 < bytes.count {
                for j in (i + 2)...min(i + 18, bytes.count - 1) {
                    let middle = part(i, j)
                    if ranks[middle] != nil { finish(first, middle, j) }
                }
            }
        }
        // Only try a typo when the other word is intact. Count the whole
        // misspelled word so a partial match cannot silently drop letters.
        guard best == nil, atEnd, bytes.count >= 8 else { return best }
        // A one-edit spelling correction like "seperate" is more plausible
        // than repairing a fragment and also inventing a word boundary.
        if let single = EnglishPrefix(key, wholeWord: true),
           initials[bytes[0]]?.contains(where: { single.singleEdit($0) < 100 }) == true { return nil }
        for i in 3...min(18, bytes.count - 3) {
            let left = part(0, i), right = part(i, bytes.count)
            let repairLeft = ranks[right] != nil
            guard repairLeft || ranks[left] != nil else { continue }
            let damaged = repairLeft ? left : right
            guard damaged.count >= 4, let search = EnglishPrefix(damaged, wholeWord: true) else { continue }
            for word in initials[bytes[repairLeft ? 0 : i]] ?? [] {
                let edit = search.singleEdit(word)
                guard edit < 100 else { continue }
                let first = repairLeft ? word : left, last = repairLeft ? right : word
                let linked = NextWordContext.englishWords(after: first, previous: nil).contains(last)
                let lengthChange = word.utf8.count == damaged.utf8.count ? 0 : 4
                offer(first, last, edit + lengthChange + rarity(first) + rarity(last) - (linked ? 12 : 0))
            }
        }
        return best
    }
}
