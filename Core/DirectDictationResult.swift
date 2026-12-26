import Foundation

/// A phrase can insert automatically only at its original, continuously eligible caret.
/// Completed text stays in memory for an explicit, single-use insertion for two minutes.
struct DirectDictationResult {
    struct Phrase: Equatable {
        let id: UUID
        let text: String
        let expires: Date
        let recoveredOffline: Bool
    }

    private(set) var activePhrase: UUID?
    private var anchor: HostContext?
    private var completed: Phrase?

    mutating func begin(at context: HostContext) -> UUID {
        let id = UUID()
        activePhrase = id
        anchor = context
        completed = nil
        return id
    }

    mutating func observe(_ context: HostContext, eligible: Bool) {
        if !eligible || anchor != context { anchor = nil }
    }

    mutating func complete(_ text: String, phrase: UUID, recoveredOffline: Bool = false, now: Date = Date()) {
        guard activePhrase == phrase else { return }
        activePhrase = nil
        completed = text.isEmpty ? nil : Phrase(id: phrase, text: text, expires: now.addingTimeInterval(120),
                                               recoveredOffline: recoveredOffline)
    }

    func pending(now: Date = Date()) -> Phrase? {
        guard let completed, completed.expires > now else { return nil }
        return completed
    }

    mutating func discardExpired(now: Date = Date()) {
        if let completed, completed.expires <= now {
            self.completed = nil
            anchor = nil
        }
    }

    mutating func take(_ id: UUID, at context: HostContext, eligible: Bool,
                       automatically: Bool = false, now: Date = Date()) -> String? {
        discardExpired(now: now)
        guard eligible, let phrase = pending(now: now), phrase.id == id,
              !automatically || (!phrase.recoveredOffline && anchor == context) else { return nil }
        completed = nil
        anchor = nil
        return phrase.text
    }

    /// Cancel only the active recording, preserving any already completed phrase.
    mutating func cancel() {
        activePhrase = nil
        anchor = nil
    }

    mutating func reset() { self = Self() }
}
