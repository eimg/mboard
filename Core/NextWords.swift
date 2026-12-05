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

    func suggestions(shift: Bool, allCaps: Bool) -> [Completion] {
        let words: [String]
        switch language {
        case .english:
            words = Self.englishWords(after: lastWord, previous: previousWord)
        case .burmese:
            words = Self.burmese[lastWord] ?? []
        case .shan:
            words = []
        }
        return words.prefix(3).map { word in
            let title: String
            if language == .english && allCaps { title = word.uppercased() }
            else if language == .english && shift { title = word.prefix(1).uppercased() + word.dropFirst() }
            else { title = word }
            return Completion(title: title, suffix: (needsSpace ? " " : "") + title, action: .nextWord)
        }
    }

    private static let burmese = [
        "မင်္ဂလာပါ": ["နေကောင်းလား"],
        "ဟုတ်ကဲ့": ["ကျေးဇူးတင်ပါတယ်"],
        "မနက်ဖြန်": ["ပြန်တွေ့မယ်"],
        "နောက်မှ": ["ပြန်ခေါ်မယ်", "ပြန်တွေ့မယ်"]
    ]

    private static let phrases: [String: [String]] = {
        var result = [String: [String]]()
        for phrase in Completions.joinedPhrases + [
            "hello there", "hello again", "hi there", "hey there", "happy birthday",
            "good night", "good luck", "how are you", "on my way", "see you soon",
            "see you tomorrow", "be right back", "looking forward to", "for your help",
            "for your time", "nice to meet", "have a good", "have a nice", "i love you"
        ] {
            let words = phrase.split(separator: " ")
            result[words.dropLast().joined(separator: " "), default: []].append(String(words.last!))
        }
        return result
    }()

    private static let corpus: [String: [String]] = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "EnglishNextWords", withExtension: "tsv"),
              let table = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result = [String: [String]]()
        for line in table.split(separator: "\n") {
            let columns = line.split(separator: "\t")
            if let key = columns.first { result[String(key)] = columns.dropFirst().map(String.init) }
        }
        return result
    }()

    private static func englishWords(after last: String, previous: String?) -> [String] {
        for key in [previous.map { $0 + " " + last }, last].compactMap({ $0 }) {
            let preferred = phrases[key] ?? []
            let matches = preferred + (corpus[key] ?? []).filter { !preferred.contains($0) }
            if !matches.isEmpty { return matches }
        }
        return []
    }
}
