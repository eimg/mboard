import Foundation

/// Own only the latest verified insertion while its field and caret stay unchanged.
/// Dictation removes its insertion. Translation restores the original selection.
struct KeyboardEditUndo {
    private struct Insertion {
        let id: UUID
        let text: String
        let caret: HostContext
        let originalSelection: String?
        let shortcutSession: UUID?
    }
    private var insertion: Insertion?

    mutating func record(_ text: String, from before: HostContext, to after: HostContext, wasEmpty: Bool,
                         shortcutSession: UUID? = nil) {
        insertion = nil
        guard !text.isEmpty, before.document != nil, before.selection?.isEmpty != false,
              before.before != nil || wasEmpty || (before.after?.isEmpty == false && after.before == text),
              before != after else { return }
        recordVerified(text, from: before, to: after, shortcutSession: shortcutSession)
    }

    mutating func recordTranslation(_ text: String, from before: HostContext, to after: HostContext) {
        insertion = nil
        guard let source = before.selection, !source.isEmpty, !text.isEmpty,
              !source.utf8.elementsEqual(text.utf8) else { return }
        recordVerified(text, from: before, to: after, shortcutSession: nil)
    }

    private mutating func recordVerified(_ text: String, from before: HostContext, to after: HostContext,
                                         shortcutSession: UUID?) {
        guard after.before?.utf8.suffix(text.utf8.count).elementsEqual(text.utf8) == true,
              after.matchesCaret(in: before, before: (before.before ?? "") + text, after: before.after ?? "")
        else { return }
        insertion = Insertion(id: UUID(), text: text, caret: after, originalSelection: before.selection,
                              shortcutSession: shortcutSession)
    }

    var accessibilityLabel: String {
        insertion?.originalSelection?.isEmpty == false ? "Undo translation" : "Undo dictation"
    }

    /// Continuous dictation reopens the microphone before there is another draft.
    func isWaitingForNextDraft(_ state: DictationBridge.State?) -> Bool {
        guard let state, state.phase == .listening, state.externalStart != nil,
              state.phrase != nil, state.preview.isEmpty else { return false }
        return insertion?.shortcutSession == state.session
    }

    func available(at context: HostContext, eligible: Bool) -> UUID? {
        guard eligible, let insertion, insertion.caret == context else { return nil }
        return insertion.id
    }

    /// Once invalidated, returning to the old caret cannot resurrect Undo.
    @discardableResult
    mutating func observe(_ context: HostContext, eligible: Bool) -> Bool {
        guard insertion != nil, available(at: context, eligible: eligible) == nil else { return false }
        clear()
        return true
    }

    mutating func clear() { insertion = nil }

    @MainActor
    mutating func undo(_ id: UUID, in host: BurmeseEditHost, eligible: Bool) -> Bool {
        guard let insertion, insertion.id == id else { return false }
        clear()
        guard eligible, host.context == insertion.caret else { return false }
        if let source = insertion.originalSelection, !source.isEmpty {
            return TextReplacementMatch(input: insertion.text, replacement: source).replace(at: insertion.caret, in: host)
        }
        return VerifiedSuffixDeletion.remove(insertion.text, anchoredAt: insertion.caret, in: host)
    }
}
