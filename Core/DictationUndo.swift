import Foundation

/// Own only the latest verified insertion while its field and caret stay unchanged.
/// This record is in memory and applies to both built-in and companion dictation.
struct DictationUndo {
    private struct Insertion {
        let id: UUID
        let text: String
        let caret: HostContext
        let shortcutSession: UUID?
    }
    private var insertion: Insertion?

    mutating func record(_ text: String, from before: HostContext, to after: HostContext, wasEmpty: Bool,
                         shortcutSession: UUID? = nil) {
        insertion = nil
        guard !text.isEmpty, before.document != nil, before.selection?.isEmpty != false,
              before.before != nil || wasEmpty || (before.after?.isEmpty == false && after.before == text),
              before != after,
              after.before?.hasSuffix(text) == true,
              after.matchesCaret(in: before, before: (before.before ?? "") + text, after: before.after ?? "")
        else { return }
        insertion = Insertion(id: UUID(), text: text, caret: after, shortcutSession: shortcutSession)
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
        return VerifiedSuffixDeletion.remove(insertion.text, anchoredAt: insertion.caret, in: host)
    }
}
