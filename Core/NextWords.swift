import Foundation

/// A whole-word lookup at the exposed end of a prose field.
struct NextWordContext: Equatable {
    let language: Language
    let lastWord: String
    let previousWord: String?
    let needsSpace: Bool

    init?(at caret: HostContext, language: Language, pendingEnglishSpace: Bool) {
        guard caret.document != nil, caret.selection?.isEmpty != false, caret.after?.isEmpty != false,
              let before = caret.before, !before.isEmpty else { return nil }
        needsSpace = language == .english && pendingEnglishSpace && before.last != " "
        guard needsSpace || before.last == " " else { return nil }

        // Discard a possibly partial token at the left edge of our lookup window.
        let window = before.suffix(128)
        let tail = window.startIndex == before.startIndex ? window : window.drop(while: { !$0.isWhitespace })
        let line = tail.split(omittingEmptySubsequences: false) { $0.isWhitespace && $0 != " " }.last
        let words = line?.split(separator: " ") ?? []
        guard let last = words.last else { return nil }
        self.language = language
        lastWord = Completions.key(String(last))
        previousWord = words.dropLast().last.map { Completions.key(String($0)) }
    }

    static func bundled(_ language: Language, last: String, previous: String?) -> [String] {
        switch language {
        case .english: return englishWords(after: last, previous: previous)
        case .burmese: return burmese[last] ?? []
        }
    }

    func suggestions(shift: Bool, allCaps: Bool, personal: [Completion] = []) -> [Completion] {
        let words = Self.bundled(language, last: lastWord, previous: previousWord)
        var seen = Set(personal.map { Completions.key($0.title) })
        return personal + words.filter { seen.insert(Completions.key($0)).inserted }.prefix(max(0, 3 - personal.count)).map { word in
            let title: String
            if language == .english && allCaps { title = word.uppercased() }
            else if language == .english && shift { title = word.prefix(1).uppercased() + word.dropFirst() }
            else { title = word }
            return Completion(title: title, suffix: (needsSpace ? " " : "") + title, action: .nextWord)
        }
    }

    static func personal(in history: LearnedWords, after word: String, earlier: String?, spaced: Bool,
                         shift: Bool, allCaps: Bool) -> [Completion] {
        let my = word.unicodeScalars.first.map(Language.isBurmeseWordScalar) == true
        let joined = my && !spaced
        var ranking = history.ranking(for: .english, previous: word, earlier: earlier,
                                          joined: joined, prediction: true)
        // A mixed-script choice normally follows a gap. Offer it after a
        // completed Burmese expression even before a space has been typed.
        if joined && ranking.words.count < 3 {
            let mixed = history.ranking(for: .english, previous: word, earlier: earlier, prediction: true)
            ranking.words += mixed.words.filter { $0.first.map(EnglishToken.isLetter) == true }
            ranking.personalCase.merge(mixed.personalCase) { old, _ in old }
        }
        return ranking.words.prefix(3).map { item in
            var title = ranking.personalCase[Completions.key(item)] ?? item
            let latin = title.first.map(EnglishToken.isLetter) == true
            if latin && allCaps { title = title.uppercased() }
            else if latin && shift { title = title.prefix(1).uppercased() + title.dropFirst() }
            let gap = !spaced && (!my || latin)
            return Completion(title: title, suffix: (gap ? " " : "") + title, learned: true, action: .nextWord)
        }
    }

    private static let burmese = table("BurmeseNextWords")

    private static let phrases: [String: [String]] = {
        var result = [String: [String]]()
        for phrase in Completions.joinedPhrases + [
            "how are you", "on my way", "see you soon",
            "see you tomorrow", "see you tonight", "be right back", "looking forward to", "for your help",
            "for your time", "nice to meet", "have a good", "have a nice", "i love you"
        ] {
            let words = phrase.split(separator: " ")
            result[words.dropLast().joined(separator: " "), default: []].append(String(words.last!))
        }
        return result
    }()

    private static let corpus = table("EnglishNextWords")

    private static func table(_ name: String) -> [String: [String]] {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: name, withExtension: "tsv"),
              let table = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result = [String: [String]]()
        for line in table.split(separator: "\n") {
            let columns = line.split(separator: "\t")
            if let key = columns.first { result[String(key)] = columns.dropFirst().map(String.init) }
        }
        return result
    }

    static func continuations(before text: String, token: EnglishToken) -> [String] {
        guard token.right.isEmpty, let last = token.previousWord(in: text) else { return [] }
        let prefix = text.dropLast(token.left.count).suffix(128)
        let words = prefix.reversed().prefix { !$0.isWhitespace || $0 == " " }.reversed().split(separator: " ")
        let single = englishWords(after: Completions.key(last), previous: nil)
        guard words.count >= 2 else { return single }
        let pair = Completions.key(String(words[words.count - 2])) + " " + Completions.key(last)
        return (phrases[pair] ?? []) + (corpus[pair] ?? []) + single
    }

    static func englishWords(after last: String, previous: String?) -> [String] {
        for key in [previous.map { $0 + " " + last }, last].compactMap({ $0 }) {
            let preferred = phrases[key] ?? []
            let matches = preferred + (corpus[key] ?? []).filter { !preferred.contains($0) }
            if !matches.isEmpty { return matches }
        }
        return []
    }
}
