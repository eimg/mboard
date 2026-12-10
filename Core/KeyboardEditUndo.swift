import Foundation

/// Own only the latest verified insertion while its field and caret stay unchanged.
/// Dictation removes its insertion. Translation restores the original passage.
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

    mutating func recordFieldTranslation(_ text: String, source: String, document: UUID?, to after: HostContext) {
        let range = HostContext(document: document, before: nil, after: nil, selection: source)
        recordTranslation(text, from: range, to: after)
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

/// A proxy may expose only a sentence around its caret. Check both ends before
/// using that text as a whole draft, then return the caret to its original split.
@MainActor
struct TranslationField {
    let anchor: HostContext
    var source: String { (anchor.before ?? "") + (anchor.after ?? "") }

    private func matches(_ context: HostContext, left: String, right: String) -> Bool {
        context.document == anchor.document && context.selection?.isEmpty != false
            && (context.before ?? "").utf8.elementsEqual(left.utf8)
            && (context.after ?? "").utf8.elementsEqual(right.utf8)
    }

    private func move(_ distance: Int, in host: BurmeseEditHost) {
        if distance != 0 { host.moveCaret(byUTF16: distance) }
    }

    private func step(_ distance: Int, left: String, right: String, in host: BurmeseEditHost) -> Bool {
        let previous = host.context
        move(distance, in: host)
        if matches(host.context, left: left, right: right) { return true }
        if host.context.document == anchor.document, host.context.selection?.isEmpty != false, host.context != previous {
            move(-distance, in: host)
        }
        return false
    }

    // Some hosts count extended graphemes. Retry in that unit only after
    // confirming the failed UTF-16 move returned to the same position.
    private func cross(_ text: String, forward: Bool, left: String, right: String, in host: BurmeseEditHost) -> Bool {
        let start = host.context
        let sign = forward ? 1 : -1
        if step(sign * text.utf16.count, left: left, right: right, in: host) { return true }
        guard text.count != text.utf16.count, host.context == start else { return false }
        return step(sign * text.count, left: left, right: right, in: host)
    }

    func verified(in host: BurmeseEditHost) -> Bool {
        guard anchor.document != nil, anchor.selection?.isEmpty != false, host.context == anchor, host.hasText,
              case .selected = TranslationBridge.reply(for: source) else { return false }
        let left = anchor.before ?? ""
        let right = anchor.after ?? ""
        guard cross(left, forward: false, left: "", right: source, in: host) else { return false }
        guard step(-1, left: "", right: source, in: host),
              cross(source, forward: true, left: source, right: "", in: host) else {
            if matches(host.context, left: "", right: source) {
                _ = cross(left, forward: true, left: left, right: right, in: host)
            }
            return false
        }
        let endVerified = step(1, left: source, right: "", in: host)
        guard matches(host.context, left: source, right: ""),
              cross(right, forward: false, left: left, right: right, in: host) else { return false }
        return endVerified && host.context == anchor
    }

    func replace(with result: String, in host: BurmeseEditHost) -> Bool {
        guard !result.isEmpty, verified(in: host),
              cross(anchor.after ?? "", forward: true, left: source, right: "", in: host) else { return false }
        return TextReplacementMatch(input: source, replacement: result).replace(at: host.context, in: host, wholeField: true)
    }
}
