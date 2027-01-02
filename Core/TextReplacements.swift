import Foundation

/// An in-memory projection of the system's mixed supplementary lexicon. UIKit
/// does not identify which entries came from Text Replacement in Settings.
struct TextReplacements {
    static let automaticPreferenceKey = "autoTextReplacement"
    struct Entry: Hashable {
        let input: String
        let replacement: String
    }

    private var entries: [String: [Entry]] = [:]
    private var lengths: [Int] = []

    init(_ supplied: [Entry] = []) {
        var sizes = Set<Int>()
        for entry in Set(supplied) {
            guard !entry.input.isEmpty, entry.input.count <= 64, entry.input.utf16.count <= 256,
                  !entry.input.contains(where: \.isWhitespace),
                  !entry.replacement.isEmpty, entry.replacement.utf16.count <= 4096,
                  entry.input != entry.replacement else { continue }
            entries[entry.input.lowercased(), default: []].append(entry)
            sizes.insert(entry.input.count)
        }
        lengths = sizes.sorted(by: >)
        for key in entries.keys {
            entries[key]?.sort {
                $0.input == $1.input ? $0.replacement < $1.replacement : $0.input < $1.input
            }
        }
    }

    func matches(at context: HostContext) -> [TextReplacementMatch] {
        guard context.document != nil, context.selection?.isEmpty != false,
              let before = context.before,
              context.after?.first.map({ $0.isWhitespace || ".,!?;:)]}”’\"'၊။".contains($0) }) ?? true
        else { return [] }
        let window = String(before.suffix(65))
        for length in lengths where window.count >= length {
            let input = String(window.suffix(length))
            let prefix = window.dropLast(length)
            guard prefix.last.map({ $0.isWhitespace || "([{“‘\"'".contains($0) }) ?? true,
                  let options = entries[input.lowercased()] else { continue }
            // Case-insensitive matching also finds a shortcut after automatic
            // sentence capitalization. Exact-case entries take precedence.
            let ranked = options.sorted { ($0.input == input ? 0 : 1) < ($1.input == input ? 0 : 1) }
            var seen = Set<String>()
            return Array(ranked.compactMap { entry in
                guard entry.replacement != input, seen.insert(entry.replacement).inserted else { return nil }
                return TextReplacementMatch(input: input, replacement: entry.replacement)
            }.prefix(2))
        }
        return []
    }
}

/// One automatic edit and one explicit choice at a verified caret. Neither is
/// persisted or fed into personal learning.
struct AutomaticTextReplacement {
    private struct Undo {
        let match: TextReplacementMatch
        let caret: HostContext
        var confirmed = false

        func applies(at context: HostContext) -> Bool {
            guard let left = caret.before, context.before?.hasSuffix(match.replacement + " ") == true else { return false }
            return context.matchesCaret(in: caret, before: left, after: caret.after ?? "")
        }
    }
    struct Expansion {
        let beforeSpace: HostContext
    }
    enum UndoResult { case unavailable, handled(restored: Bool) }
    private var undo: Undo?
    private var kept: HostContext?

    mutating func observe(_ context: HostContext) {
        if undo?.applies(at: context) != true { undo = nil }
        if kept != context { kept = nil }
    }

    mutating func cancelUndo() { undo = nil }

    func canUndo(at context: @autoclosure () -> HostContext) -> Bool {
        undo?.applies(at: context()) == true
    }

    /// Only invert a probe that reached the adjacent caret. The returned
    /// position must be observed again before dispatching any text edit.
    func returnCaret(from probe: HostContext, to caret: HostContext) -> HostContext? {
        guard let undo, undo.applies(at: caret), let left = caret.before,
              probe.document == caret.document, probe.selection?.isEmpty != false, probe != caret else { return nil }
        if let right = caret.after, let next = right.first {
            guard next.utf16.count == 1, probe.before?.last == next,
                  probe.matchesCaret(in: caret, before: left + String(next),
                                     after: String(right.dropFirst())) else { return nil }
            return caret
        }
        let crossed = probe.after ?? ""
        if (crossed == " " || crossed.isEmpty),
           probe.matchesCaret(in: caret, before: String(left.dropLast()), after: crossed) {
            return caret
        }

        // A length-limited WebKit input can echo the full insertion until
        // the caret moves. Allow an exact prefix ending inside the expansion
        // for ordinary Backspace, never for bulk Undo.
        let clipped = (probe.before ?? "") + crossed
        guard crossed.utf16.count == 1, clipped.utf8.count < left.utf8.count,
              clipped.utf8.count > left.utf8.count - undo.match.replacement.utf8.count - 1,
              left.utf8.starts(with: clipped.utf8) else { return nil }
        return HostContext(document: caret.document, before: clipped, after: caret.after, selection: nil)
    }

    /// Confirm only after a refreshed host read, not the proxy's optimistic
    /// snapshot immediately following insertText.
    mutating func confirmUndo(at context: HostContext) {
        guard undo?.applies(at: context) == true else { undo = nil; return }
        undo?.confirmed = true
    }

    mutating func keep(at context: HostContext) {
        undo = nil
        kept = context
    }

    func permitsExpansion(at context: HostContext) -> Bool { kept != context }

    @MainActor
    mutating func expand(_ matches: [TextReplacementMatch], at original: HostContext,
                         in host: BurmeseEditHost) -> Expansion? {
        observe(original)
        undo = nil
        // An ambiguous system pair needs an explicit suggestion tap.
        guard kept != original, matches.count == 1, let match = matches.first,
              match.replace(at: original, in: host) else { return nil }
        let beforeSpace = host.context
        host.insert(" ")
        let result = host.context
        if result.matchesCaret(in: beforeSpace, before: (beforeSpace.before ?? "") + " ", after: beforeSpace.after ?? "") {
            undo = Undo(match: match, caret: result)
        }
        return Expansion(beforeSpace: beforeSpace)
    }

    @MainActor
    mutating func undoExpansion(in host: BurmeseEditHost) -> UndoResult {
        guard let undo, undo.confirmed else { self.undo = nil; return .unavailable }
        let before = host.context
        self.undo = nil
        guard undo.applies(at: before) else { return .unavailable }
        // Verify the first deletion separately. A host that exposes a clipped
        // expansion must not turn one Backspace into speculative bulk deletion.
        host.deleteBackward()
        let after = host.context
        guard let left = before.before,
              after.matchesCaret(in: before, before: String(left.dropLast()), after: before.after ?? ""),
              after.before?.hasSuffix(undo.match.replacement) == true else { return .handled(restored: false) }
        let reverse = TextReplacementMatch(input: undo.match.replacement, replacement: undo.match.input)
        let restored = reverse.replace(at: after, in: host)
        if restored { kept = host.context }
        return .handled(restored: restored)
    }
}

struct TextReplacementMatch: Equatable {
    let input: String
    let replacement: String

    func confirmed(from original: HostContext, to result: HostContext) -> Bool {
        guard let left = original.before, left.hasSuffix(input) else { return false }
        return result.matchesCaret(in: original, before: String(left.dropLast(input.count)) + replacement,
                                   after: original.after ?? "")
    }

    /// UIKit replaces a selection in one edit. Length-limited fields can accept
    /// only a prefix, so use the same verified rollback as a suffix replacement.
    @MainActor
    func replaceSelection(at original: HostContext, in host: BurmeseEditHost) -> Bool {
        guard original.document != nil, !input.isEmpty, !replacement.isEmpty,
              original.selection?.utf8.elementsEqual(input.utf8) == true, host.context == original else { return false }
        let insertion = HostContext(document: original.document, before: original.before, after: original.after, selection: nil)
        host.insert(replacement)
        let result = host.context
        guard result.document == original.document, result.selection?.isEmpty != false else { return false }
        if result.before?.utf8.suffix(replacement.utf8.count).elementsEqual(replacement.utf8) == true,
           result.matchesCaret(in: original, before: (original.before ?? "") + replacement, after: original.after ?? "") {
            return true
        }
        return recoverInsertion(at: insertion, result: result, in: host)
    }

    /// Delete only a fully visible suffix, checking each scalar/grapheme deletion.
    /// No caret movement into Burmese clusters or emoji is required. A readable
    /// rejected/truncated insertion restores the original shortcut.
    @MainActor
    func replace(at original: HostContext, in host: BurmeseEditHost, wholeField: Bool = false) -> Bool {
        guard host.context == original, original.document != nil,
              original.selection?.isEmpty != false, let left = original.before,
              !input.isEmpty, !replacement.isEmpty,
              left.hasSuffix(input) else { return false }
        guard VerifiedSuffixDeletion.remove(input, anchoredAt: original, in: host) else { return false }
        let insertion = host.context
        if wholeField && host.hasText {
            host.insert(input)
            return false
        }
        host.insert(replacement)
        let result = host.context
        if confirmed(from: original, to: result), result.before?.hasSuffix(replacement) == true { return true }

        return recoverInsertion(at: insertion, result: result, in: host)
    }

    @MainActor
    private func recoverInsertion(at insertion: HostContext, result: HostContext, in host: BurmeseEditHost) -> Bool {
        if result == insertion {
            guard result.before?.isEmpty == false || result.after?.isEmpty == false || !host.hasText else { return false }
            host.insert(input)
            return false
        }
        // Identify exactly one accepted prefix, including the complete expansion
        // when it is longer than the proxy's visible window. Ambiguous/hidden
        // host context must never cause speculative deletions.
        var accepted: String?
        let scalars = replacement.unicodeScalars
        for end in Array(scalars.indices.dropFirst()) + [scalars.endIndex] {
            let prefix = String(scalars[..<end])
            guard result.matchesCaret(in: insertion, before: (insertion.before ?? "") + prefix,
                                      after: insertion.after ?? "") else { continue }
            guard accepted == nil else { return false }
            accepted = prefix
        }
        if accepted == replacement { return true }
        if let accepted, VerifiedSuffixDeletion.remove(accepted, anchoredAt: result, in: host) { host.insert(input) }
        return false
    }

}

/// Delete a verified suffix, checking every host edit and preserving neighboring text.
enum VerifiedSuffixDeletion {
    @MainActor
    static func remove(_ suffix: String, anchoredAt original: HostContext, in host: BurmeseEditHost,
                       wholeField: Bool = false) -> Bool {
        guard !suffix.isEmpty, original.document != nil, original.selection?.isEmpty != false,
              original.before?.hasSuffix(suffix) == true, host.context == original else { return false }
        var remaining = suffix
        var deleted = ""
        while !remaining.isEmpty {
            let before = host.context
            if wholeField {
                guard host.hasText, before.after?.isEmpty != false,
                      HostContext.sameText(before.before, remaining) else { return false }
            }
            guard before.document == original.document, before.selection?.isEmpty != false,
                  before.before?.hasSuffix(remaining) == true,
                  before.matchesCaret(in: original,
                                      before: String((original.before ?? "").dropLast(suffix.count)) + remaining,
                                      after: original.after ?? "") else { return false }
            host.deleteBackward()
            let after = host.context
            // UIKit uses nil at the start of a document, including when text
            // remains to the right. Accept that edge only with a verified right
            // boundary, or when the host explicitly reports an empty document.
            let atStart = original.before == suffix && remaining.count == 1
                && before.after?.isEmpty == false && after.after == before.after
            guard after.document == original.document, after.selection?.isEmpty != false,
                  let old = before.before, let new = after.before ?? (!host.hasText || atStart ? "" : nil),
                  let removed = BurmeseDeletion.removedSuffix(before: old, after: new),
                  after.matchesCaret(in: before, before: String(old.unicodeScalars.dropLast(removed.unicodeScalars.count)),
                                     after: before.after ?? "") else {
                // A host that rejects Delete has not changed the verified caret.
                if after == before, !deleted.isEmpty, !wholeField || host.hasText { host.insert(deleted) }
                return false
            }
            if wholeField {
                // Never treat a sliding suffix as proof of the remaining field.
                guard new.utf8.elementsEqual(old.utf8.dropLast(removed.utf8.count)),
                      host.hasText == !new.isEmpty else { return false }
            }
            guard remaining.unicodeScalars.suffix(removed.unicodeScalars.count).elementsEqual(removed.unicodeScalars) else {
                // A whole-grapheme deletion can include a neighboring scalar.
                // Restore that observed deletion and everything already removed.
                host.insert(removed + deleted)
                return false
            }
            remaining = String(remaining.unicodeScalars.dropLast(removed.unicodeScalars.count))
            deleted = removed + deleted
        }
        return true
    }
}
