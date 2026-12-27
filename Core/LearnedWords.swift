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

        func score(at time: Date) -> Double {
            let days = max(0, time.timeIntervalSince(lastPicked)) / 86_400
            return weight * pow(0.5, days / 30)
        }
    }

    private var choices = [Choice]()

    struct Ranking {
        var words = [String]()
        var personalCase = [String: String]()
    }

    func ranking(for language: Language, regional: RegionalLanguage? = nil, previous: String? = nil, at time: Date = Date()) -> Ranking {
        let context = previous.map(Completions.key)
        var scored = [(choice: Choice, contextScore: Double, score: Double)]()
        for choice in choices where choice.language == (regional?.rawValue ?? language.rawValue) {
            let weight = choice.score(at: time)
            guard weight >= 0.25 else { continue }
            if choice.picked == false {
                let requiredUses = Completions.isEverydayEnglish(choice.word) ? 2 : 3
                guard (choice.typedCount ?? 0) >= requiredUses else { continue }
            }
            let association = context.flatMap { choice.predecessors?[$0] } ?? 0
            let local = association * weight / choice.weight
            scored.append((choice, local >= 0.45 ? local : 0, weight))
        }
        scored.sort {
            ($0.contextScore, $0.score, $0.choice.lastPicked) > ($1.contextScore, $1.score, $1.choice.lastPicked)
        }
        var result = Ranking()
        for (choice, _, _) in scored {
            result.words.append(choice.word)
            if let spelling = choice.personalCase { result.personalCase[Completions.key(choice.word)] = spelling }
        }
        return result
    }

    func ranked(for language: Language, at time: Date = Date()) -> [String] {
        ranking(for: language, at: time).words
    }

    mutating func record(_ word: String, language: Language, regional: RegionalLanguage? = nil, previous: String? = nil,
                         typed: Bool = false, intentionalCase: Bool = false, at time: Date = Date()) {
        let key = Completions.key(word)
        // Repeated slips shouldn't train away their correction. An explicitly
        // capitalized name (such as Teh) or a suggestion tap can still qualify.
        if typed, language == .english, Completions.isCommonEnglishTypo(word),
           !(intentionalCase && word != word.lowercased()) { return }
        let index = choices.firstIndex { $0.language == (regional?.rawValue ?? language.rawValue) && Completions.key($0.word) == key }
        let old = index.map { choices.remove(at: $0) }
        let priorScore = old?.score(at: time) ?? 0
        let increment = typed ? 0.3 : 1.0
        var contexts = old?.predecessors?.mapValues { $0 * priorScore / (old?.weight ?? 1) } ?? [:]
        if let previous, language == .english {
            let predecessor = Completions.key(previous)
            contexts[predecessor, default: 0] += increment
            if contexts.count > 6, let weakest = contexts.min(by: { $0.value < $1.value }) {
                contexts.removeValue(forKey: weakest.key)
            }
        }
        if choices.count >= 256,
           let weakest = choices.indices.min(by: { choices[$0].score(at: time) < choices[$1].score(at: time) }) {
            choices.remove(at: weakest)
        }
        // Bound persisted counts before adding. A damaged Int.max would
        // otherwise overflow before the saturation check can run.
        let previousCount = min(255, max(0, old?.typedCount ?? 0))
        let hasPick = !typed || (old.map { $0.picked ?? true } ?? false)
        choices.append(Choice(word: word, language: (regional?.rawValue ?? language.rawValue), weight: priorScore + increment, lastPicked: time,
                              typedCount: min(255, previousCount + (typed ? 1 : 0)), picked: hasPick,
                              personalCase: intentionalCase ? word : old?.personalCase,
                              predecessors: contexts.isEmpty ? nil : contexts))
    }

    mutating func forget(_ word: String, language: Language, regional: RegionalLanguage? = nil) {
        let key = Completions.key(word)
        choices.removeAll { $0.language == (regional?.rawValue ?? language.rawValue) && Completions.key($0.word) == key }
        if language == .english {
            for index in choices.indices { choices[index].predecessors?.removeValue(forKey: key) }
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
        try data.write(to: url, options: .atomic)
        decoded = (data, words)
        defaults.removeObject(forKey: legacyKey)
    }

    func ranked(for language: Language) async -> [String] {
        await ranking(for: language).words
    }

    func ranking(for language: Language, regional: RegionalLanguage? = nil, previous: String? = nil) async -> LearnedWords.Ranking {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                let result = self.withStorage(fallback: LearnedWords.Ranking()) {
                    try self.load(from: $0).ranking(for: language, regional: regional, previous: previous)
                }
                continuation.resume(returning: result)
            }
        }
    }

    func record(_ word: String, language: Language, regional: RegionalLanguage? = nil, previous: String? = nil,
                typed: Bool = false, intentionalCase: Bool = false) {
        update { $0.record(word, language: language, regional: regional, previous: previous, typed: typed, intentionalCase: intentionalCase) }
    }

    typealias Completion = @MainActor @Sendable (Bool) -> Void

    func forget(_ word: String, language: Language, regional: RegionalLanguage? = nil, completion: Completion? = nil) {
        update(completion: completion) { $0.forget(word, language: language, regional: regional) }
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
