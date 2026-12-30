import Foundation

struct LearnedWords: Codable {
    private struct Choice: Codable {
        let word: String
        let language: String
        let weight: Double
        let lastPicked: Date

        // Optional fields keep existing selection-only history readable.
        var typedCount: Int?
        var picked: Bool?
        var personalCase: String?
        var predecessors: [String: Double]?
        var pairs: [String: Double]?

        func score(at time: Date) -> Double {
            let days = max(0, time.timeIntervalSince(lastPicked)) / 86_400
            return weight * pow(0.5, days / 30)
        }
    }

    private var choices = [Choice]()
    var addresses: AddressHistory?

    struct Ranking {
        var words = [String]()
        var associations = Set<String>()
        var personalCase = [String: String]()
    }

    // A single space separates two keys. A leading + marks a continuation
    // learned without a space, which must not change the user's spacing.
    struct Context: Equatable {
        let last: String
        let pair: String?
        init(_ previous: String, earlier: String? = nil, joined: Bool = false) {
            last = (joined ? "+" : "") + Completions.key(previous)
            pair = earlier.map { [last] in Completions.key($0) + " " + last }
        }
    }

    func ranking(for language: Language, regional: RegionalLanguage? = nil, previous: String? = nil,
                 earlier: String? = nil, joined: Bool = false, prediction: Bool = false,
                 prefix: String? = nil, fuzzy: EnglishPrefix? = nil, at time: Date = Date()) -> Ranking {
        let needle = prefix.map(Completions.key)
        let context = previous.map { Context($0, earlier: earlier, joined: joined) }
        var scored = [(choice: Choice, pair: Double, single: Double, score: Double)]()
        for choice in choices {
            if prediction {
                guard choice.language == Language.english.rawValue || choice.language == Language.burmese.rawValue,
                      let context, choice.predecessors?[context.last] != nil || context.pair.flatMap({ choice.pairs?[$0] }) != nil
                else { continue }
            } else if choice.language != (regional?.rawValue ?? language.rawValue) { continue }
            if let needle {
                let key = Completions.key(choice.word)
                if !key.hasPrefix(needle) && fuzzy?.matches(key) != true { continue }
            }
            let weight = choice.score(at: time)
            guard weight >= 0.25 else { continue }
            if choice.picked == false {
                let requiredUses = choice.language == Language.burmese.rawValue || Completions.isEverydayEnglish(choice.word) ? 2 : 3
                guard (choice.typedCount ?? 0) >= requiredUses else { continue }
            }
            let factor = weight / choice.weight
            let single = (context.flatMap { choice.predecessors?[$0.last] } ?? 0) * factor
            let pair = (context?.pair.flatMap { choice.pairs?[$0] } ?? 0) * factor
            if prediction && max(single, pair) < 0.25 { continue }
            scored.append((choice, pair >= 0.25 ? pair : 0, single >= 0.25 ? single : 0, weight))
        }
        scored.sort {
            ($0.pair, $0.single, $0.score, $0.choice.lastPicked) > ($1.pair, $1.single, $1.score, $1.choice.lastPicked)
        }
        var result = Ranking()
        for (choice, pair, single, _) in scored {
            if fuzzy != nil && max(pair, single) > 0 { result.associations.insert(Completions.key(choice.word)) }
            result.words.append(choice.word)
            if let spelling = choice.personalCase { result.personalCase[Completions.key(choice.word)] = spelling }
        }
        return result
    }

    func ranked(for language: Language, at time: Date = Date()) -> [String] {
        ranking(for: language, at: time).words
    }

    mutating func record(_ word: String, language: Language, regional: RegionalLanguage? = nil, previous: String? = nil,
                         earlier: String? = nil, joined: Bool = false, typed: Bool = false, intentionalCase: Bool = false, at time: Date = Date()) {
        guard !word.isEmpty, word.unicodeScalars.count <= 48, !word.contains(where: { $0.isWhitespace }) else { return }
        if typed && language == .burmese && !Completions.knownBurmese(word) { return }
        let key = Completions.key(word)
        // Repeated slips shouldn't train away their correction. An explicitly
        // capitalized name (such as Teh) or a suggestion tap can still qualify.
        if typed, language == .english, Completions.isCommonEnglishTypo(word),
           !(intentionalCase && word != word.lowercased()) { return }
        let index = choices.firstIndex { $0.language == (regional?.rawValue ?? language.rawValue) && Completions.key($0.word) == key }
        let old = index.map { choices.remove(at: $0) }
        let priorScore = old?.score(at: time) ?? 0
        let increment = typed ? 0.3 : (intentionalCase ? 1.5 : 1.0)
        let factor = priorScore / (old?.weight ?? 1)
        var contexts = old?.predecessors?.mapValues { $0 * factor } ?? [:]
        var pairs = old?.pairs?.mapValues { $0 * factor } ?? [:]
        if regional == nil, let previous, Self.eligible(previous) {
            let context = Context(previous, earlier: earlier.flatMap { Self.eligible($0) ? $0 : nil }, joined: joined)
            contexts[context.last, default: 0] += increment
            if let pair = context.pair { pairs[pair, default: 0] += increment }
        }
        if choices.count >= 4096 {
            // Prefer established words over single, unconfirmed typing runs.
            func value(_ item: Choice) -> Double {
                item.score(at: time) * (item.picked == false && (item.typedCount ?? 0) < 2 ? 0.25 : 1)
            }
            if let weakest = choices.indices.min(by: { value(choices[$0]) < value(choices[$1]) }) {
                choices.remove(at: weakest)
            }
        }
        // Bound persisted counts before adding. A damaged Int.max would
        // otherwise overflow before the saturation check can run.
        let previousCount = min(255, max(0, old?.typedCount ?? 0))
        let hasPick = !typed || (old.map { $0.picked ?? true } ?? false)
        choices.append(Choice(word: word, language: (regional?.rawValue ?? language.rawValue), weight: priorScore + increment, lastPicked: time,
                              typedCount: min(255, previousCount + (typed ? 1 : 0)), picked: hasPick,
                              personalCase: intentionalCase ? word : old?.personalCase,
                              predecessors: contexts.isEmpty ? nil : contexts, pairs: pairs.isEmpty ? nil : pairs))
        if previous != nil {
            bound(\.predecessors, limit: 8192, time: time)
            bound(\.pairs, limit: 4096, time: time)
        }
    }

    private static func eligible(_ word: String) -> Bool {
        guard !word.isEmpty, word.unicodeScalars.count <= 48 else { return false }
        return word.allSatisfy(EnglishToken.part) || Completions.knownBurmese(word)
    }

    private mutating func bound(_ path: WritableKeyPath<Choice, [String: Double]?>, limit: Int, time: Date) {
        let count = choices.reduce(0) { $0 + ($1[keyPath: path]?.count ?? 0) }
        guard count > limit else { return }
        var entries = [(index: Int, key: String, score: Double)]()
        for i in choices.indices {
            guard let links = choices[i][keyPath: path] else { continue }
            let factor = choices[i].score(at: time) / choices[i].weight
            for (key, weight) in links { entries.append((i, key, weight * factor)) }
        }
        // Evict in batches so a full table does not require sorting on every write.
        for entry in entries.sorted(by: { $0.score < $1.score }).prefix(count - limit + limit / 32) {
            choices[entry.index][keyPath: path]?.removeValue(forKey: entry.key)
        }
    }

    mutating func forget(_ word: String, language: Language, regional: RegionalLanguage? = nil) {
        let key = Completions.key(word)
        choices.removeAll { $0.language == (regional?.rawValue ?? language.rawValue) && Completions.key($0.word) == key }
        guard regional == nil else { return }
        for index in choices.indices {
            choices[index].predecessors?.removeValue(forKey: key)
            choices[index].predecessors?.removeValue(forKey: "+" + key)
            choices[index].pairs = choices[index].pairs?.filter { link, _ in
                !link.split(separator: " ").contains { $0 == key || $0 == "+" + key }
            }
        }
    }
}

// Submitting mutations synchronously orders a tap, a later forget/clear, and
// the next lookup. Persistence and ranking stay off the input thread.
final class LearnedWordStore: @unchecked Sendable {
    static let shared = LearnedWordStore()
    private static let queue = DispatchQueue(label: "com.eimg.mboard.learned-words")
    private let defaults: UserDefaults
    private let file: URL
    private let legacyKey = "learnedCompletions.v1"
    // Accessed on queue. Compare the coordinated file contents so changes from
    // another keyboard instance are visible even between two consecutive keys.
    private var decoded: (data: Data, words: LearnedWords)?

    init(defaults: UserDefaults = .standard, file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MBoard", isDirectory: true).appendingPathComponent("learned-words.json")) {
        self.defaults = defaults
        self.file = file
    }

    // All extension instances use the same transaction boundary, including clear and forget.
    // Read the current file inside the coordinated operation before applying a mutation.
    private func withStorage<T>(fallback: T, _ operation: (URL) throws -> T) -> T {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch { return fallback }
        var result = fallback
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &error) { url in
            do { result = try operation(url) } catch { return }
        }
        return error == nil ? result : fallback
    }

    private func load(from url: URL) throws -> LearnedWords {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            decoded = nil
            guard let legacy = defaults.object(forKey: legacyKey) else { return LearnedWords() }
            // Keep unreadable legacy data until the user explicitly clears it.
            guard let data = legacy as? Data else { throw CocoaError(.coderReadCorrupt) }
            return try JSONDecoder().decode(LearnedWords.self, from: data)
        }
        if let decoded, decoded.data == data { return decoded.words }
        let words = try JSONDecoder().decode(LearnedWords.self, from: data)
        decoded = (data, words)
        return words
    }

    private func save(_ words: LearnedWords, to url: URL) throws {
        let data = try JSONEncoder().encode(words)
        #if os(iOS)
        var destination = url
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try destination.setResourceValues(attributes)
        #else
        try data.write(to: url, options: .atomic)
        #endif
        decoded = (data, words)
        defaults.removeObject(forKey: legacyKey)
    }

    func snapshot() async -> LearnedWords {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                let result = self.withStorage(fallback: LearnedWords()) { try self.load(from: $0) }
                continuation.resume(returning: result)
            }
        }
    }

    func ranked(for language: Language) async -> [String] {
        await ranking(for: language).words
    }

    func ranking(for language: Language, regional: RegionalLanguage? = nil,
                 previous: String? = nil) async -> LearnedWords.Ranking {
        await snapshot().ranking(for: language, regional: regional, previous: previous)
    }

    func record(_ word: String, language: Language, regional: RegionalLanguage? = nil, previous: String? = nil,
                earlier: String? = nil, joined: Bool = false, typed: Bool = false, intentionalCase: Bool = false) {
        update {
            $0.record(word, language: language, regional: regional, previous: previous, earlier: earlier,
                      joined: joined, typed: typed, intentionalCase: intentionalCase)
        }
    }

    typealias Completion = @MainActor @Sendable (Bool) -> Void

    func forget(_ word: String, language: Language, regional: RegionalLanguage? = nil, completion: Completion? = nil) {
        update(completion: completion) { $0.forget(word, language: language, regional: regional) }
    }

    func recordAddress(_ value: String) {
        update {
            if $0.addresses == nil { $0.addresses = AddressHistory() }
            $0.addresses?.record(value)
        }
    }

    func removeAddress(_ value: String?, completion: @escaping Completion) {
        update(completion: completion) {
            if let value { $0.addresses?.forget(value) }
            else { $0.addresses = nil }
        }
    }

    func clear(completion: Completion? = nil) {
        // Clearing must still work when the previous file cannot be decoded.
        write(completion) { _ in LearnedWords() }
    }

    private func update(completion: Completion? = nil, _ change: @escaping @Sendable (inout LearnedWords) -> Void) {
        write(completion) { url in
            var words = try self.load(from: url)
            change(&words)
            return words
        }
    }

    private func write(_ completion: Completion?, words: @escaping @Sendable (URL) throws -> LearnedWords) {
        Self.queue.async {
            let saved = self.withStorage(fallback: false) { url in
                try self.save(words(url), to: url)
                return true
            }
            if let completion { DispatchQueue.main.async { completion(saved) } }
        }
    }
}
