import Foundation

private extension HostContext {
    // An editor can report either nil or "" at the end of a field. Require
    // the exact same visible bytes, document and unselected end position.
    func sameTranslationEnd(as other: HostContext) -> Bool {
        guard document != nil, document == other.document,
              selection?.isEmpty != false, other.selection?.isEmpty != false,
              after?.isEmpty != false, other.after?.isEmpty != false,
              let before, !before.isEmpty, let prior = other.before else { return false }
        return before.utf8.elementsEqual(prior.utf8)
    }
}

/// Own only the latest verified edit while its field and caret stay unchanged.
/// Restore replaced text when the edit overwrote a selection.
struct KeyboardEditUndo {
    private struct Insertion {
        let id: UUID
        let text: String
        let caret: HostContext
        let originalSelection: String?
        let shortcutSession: UUID?
        var pasted = false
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

    mutating func recordSavedText(_ text: String, from before: HostContext, to after: HostContext, wasEmpty: Bool) {
        insertion = nil
        if before.selection?.isEmpty != false {
            record(text, from: before, to: after, wasEmpty: wasEmpty)
        } else {
            recordTranslation(text, from: before, to: after)
        }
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
        // A UTF-16 window can start inside a grapheme. Check the neighbors
        // from before the edit too, even when the new window shows only text.
        guard let visible = after.before, visible.hasSuffix(text),
              ((before.before ?? "") + text).hasSuffix(text),
              (text + (before.after ?? "")).hasPrefix(text) else { return }
        // The proxy can expose only a sliding suffix. A shorter, length-limited
        // insert can look complete if it repeats text already before the caret.
        // Never offer to delete that earlier text or part of a joined grapheme.
        if let left = before.before, visible.utf8.count < left.utf8.count + text.utf8.count {
            var partial = Data(left.utf8.suffix(visible.utf8.count))
            partial.append(contentsOf: text.utf8.dropLast())
            guard partial.range(of: Data(visible.utf8)) == nil else { return }
        }
        insertion = Insertion(id: UUID(), text: text, caret: after, originalSelection: before.selection,
                              shortcutSession: shortcutSession)
    }

    mutating func recordPaste(_ text: String, from before: HostContext, to after: HostContext, wasEmpty: Bool) {
        recordSavedText(text, from: before, to: after, wasEmpty: wasEmpty)
        insertion?.pasted = true
    }

    var isPaste: Bool { insertion?.pasted == true }
    var isDeletion: Bool { insertion?.text.isEmpty == true }
    var isTranslation: Bool { !isPaste && !isDeletion && insertion?.originalSelection?.isEmpty == false }

    @MainActor
    mutating func recordDeletion(_ deletion: TextEditing.Deletion, at empty: HostContext, in host: BurmeseEditHost) {
        clear()
        guard empty.document != nil, empty.document == deletion.anchor.document,
              empty.selection?.isEmpty != false, empty.before?.isEmpty != false, empty.after?.isEmpty != false,
              empty == host.context, !host.hasText else { return }
        insertion = Insertion(id: UUID(), text: "", caret: empty, originalSelection: deletion.source, shortcutSession: nil)
    }

    var accessibilityHint: String {
        if insertion?.originalSelection?.isEmpty == false { return "Restore the previous text." }
        return isPaste ? "Remove the pasted text." : "Remove the inserted text."
    }

    /// Continuous dictation reopens the microphone before there is another draft.
    func isWaitingForNextDraft(_ state: DictationBridge.State?) -> Bool {
        guard let state, state.phase == .listening, state.externalStart != nil,
              state.phrase != nil, state.preview.isEmpty else { return false }
        return insertion?.shortcutSession == state.session
    }

    func available(at context: HostContext, eligible: Bool) -> UUID? {
        guard eligible, let insertion else { return nil }
        if isTranslation, insertion.caret.after?.isEmpty != false {
            return context.sameTranslationEnd(as: insertion.caret) ? insertion.id : nil
        }
        return insertion.caret == context ? insertion.id : nil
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
        let current = host.context
        let verified = available(at: current, eligible: eligible) == id
        clear()
        guard verified else { return false }
        if let source = insertion.originalSelection, !source.isEmpty {
            if insertion.text.isEmpty {
                guard !host.hasText, host.context == current else { return false }
                host.insert(source)
                let result = host.context
                return result.document == current.document && result.selection?.isEmpty != false &&
                    result.after?.isEmpty != false && HostContext.sameText(result.before, source) && host.hasText
            }
            return TextReplacementMatch(input: insertion.text, replacement: source).replace(at: current, in: host)
        }
        return VerifiedSuffixDeletion.remove(insertion.text, anchoredAt: insertion.caret, in: host)
    }
}

/// A proxy may expose only a sentence around its caret. Check both ends before
/// using that text as a whole draft, then return the caret to its original split.
@MainActor
struct TranslationField {
    let anchor: HostContext
    let source: String
    let canReplace: Bool
    let allowsLongDrafts: Bool
    let draftLimit: ReadingLimit
    let local: TextEditing.Scan?

    init(anchor: HostContext, source: String? = nil, canReplace: Bool = true,
         allowsLongDrafts: Bool = false, draftLimit: ReadingLimit = .draft, local: TextEditing.Scan? = nil) {
        self.local = local
        self.draftLimit = draftLimit
        self.allowsLongDrafts = allowsLongDrafts
        self.anchor = anchor
        self.source = source ?? ((anchor.before ?? "") + (anchor.after ?? ""))
        self.canReplace = canReplace
    }

    private func active(_ context: HostContext) -> Bool {
        !Task.isCancelled && anchor.document != nil && context.document == anchor.document
            && context.selection?.isEmpty != false
    }

    private func matches(_ context: HostContext, left: String, right: String) -> Bool {
        context.document == anchor.document && context.selection?.isEmpty != false
            && (context.before ?? "").utf8.elementsEqual(left.utf8)
            && (context.after ?? "").utf8.elementsEqual(right.utf8)
    }

    /// The keyboard proxy predicts a position immediately. UIKit and WebKit
    /// can publish a different Unicode boundary on the next host update.
    private func move(_ distance: Int, in host: BurmeseEditHost, crossing previous: HostContext? = nil) async {
        guard distance != 0, !Task.isCancelled else { return }
        host.moveCaret(byUTF16: distance)
        try? await Task.sleep(nanoseconds: 48_000_000)
        // A busy editor may still be publishing the old window. Wait once
        // for the same move, without sending another cursor command.
        if let previous {
            let current = host.context
            let crossed = distance < 0 ? current.after : current.before
            // At a paragraph boundary UIKit can publish the crossed suffix
            // before the preceding window. Give it time to arrive before
            // treating an empty left side as the start of the document.
            let possibleStart = distance < 0 && current.before?.isEmpty != false
            if active(current), current == previous || crossed?.isEmpty != false || possibleStart {
                try? await Task.sleep(nanoseconds: 72_000_000)
            }
        }
    }

    private func step(_ distance: Int, left: String, right: String, in host: BurmeseEditHost) async -> Bool {
        let previous = host.context
        guard !Task.isCancelled, previous.document == anchor.document, previous.selection?.isEmpty != false else { return false }
        await move(distance, in: host, crossing: local == nil ? nil : previous)
        guard !Task.isCancelled else { return false }
        let current = host.context
        if matches(current, left: left, right: right) { return true }
        if current.document == anchor.document, current.selection?.isEmpty != false, current != previous {
            // Undo only a move compatible with the text we crossed. Host edits
            // or another document taking focus must never trigger a reverse move.
            let oldLeft = previous.before ?? ""
            let newLeft = current.before ?? ""
            let oldRight = previous.after ?? ""
            let newRight = current.after ?? ""
            let oldText = oldLeft + oldRight
            let newText = newLeft + newRight
            let expectedMove = newLeft.utf16.count - oldLeft.utf16.count == distance
                || newLeft.count - oldLeft.count == distance
            let sameText = newText.utf8.elementsEqual(oldText.utf8)
            let hiddenRight = current.after == nil && previous.after == nil && newLeft == left
            // A sliding window can reveal an earlier prefix and hide its old
            // suffix. Require the visible text on both sides to fit that move.
            let slidLeft = distance < 0 && newRight.utf8.starts(with: oldLeft.utf8)
            let slidRight = distance > 0 && newLeft.utf8.suffix(oldRight.utf8.count).elementsEqual(oldRight.utf8)
            let clipped = !oldLeft.isEmpty && !oldRight.isEmpty && !newLeft.isEmpty && !newRight.isEmpty
                && newText.utf8.count <= oldText.utf8.count && (slidLeft || slidRight)
            if expectedMove && (sameText || hiddenRight) || clipped {
                await move(-distance, in: host)
            }
        }
        return false
    }

    private func cross(_ text: String, forward: Bool, left: String, right: String, in host: BurmeseEditHost) async -> Bool {
        let start = host.context
        let sign = forward ? 1 : -1
        if await step(sign * text.utf16.count, left: left, right: right, in: host) { return true }
        guard text.count != text.utf16.count, host.context == start else { return false }
        return await step(sign * text.count, left: left, right: right, in: host)
    }

    /// WebKit counts characters. UIKit may instead land partway through
    /// the window by counting UTF-16 units. Correct only that exact split.
    func traverse(_ chunk: String, forward: Bool, in host: BurmeseEditHost, utf16: inout Bool) async {
        let previous = host.context
        guard active(previous), !chunk.isEmpty else { return }
        if utf16 {
            await move((forward ? 1 : -1) * chunk.utf16.count, in: host, crossing: previous)
            return
        }
        let sign = forward ? 1 : -1
        // NSString groups some Myanmar syllables that Swift splits. WebKit
        // steps by these composed sequences, UIKit by UTF-16 units.
        var count = 0
        chunk.enumerateSubstrings(in: chunk.startIndex..<chunk.endIndex,
                                  options: [.byComposedCharacterSequences, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        await move(sign * count, in: host, crossing: previous)
        // Some hosts count Swift graphemes instead. Correct a shorter
        // composed-sequence move only at the exact intermediate split. It
        // may also be a UTF-16 split, so check that independently below.
        if local != nil, count < chunk.count, active(host.context), host.context != previous {
            let split = forward ? count : chunk.count - count
            let left = (forward ? previous.before ?? "" : "") + chunk.prefix(split)
            let right = chunk.dropFirst(split) + (forward ? "" : previous.after ?? "")
            if host.context.matchesCaret(in: previous, before: String(left), after: String(right)) {
                await move(sign * (chunk.count - count), in: host, crossing: host.context)
                count = chunk.count
            }
        }
        let units = chunk.utf16
        guard units.count > count, active(host.context), host.context != previous else { return }
        let (head, tail) = chunk.caretSplit(atUTF16Offset: forward ? count : units.count - count)
        let partialLeft = (forward ? previous.before ?? "" : "") + head
        let partialRight = tail + (forward ? "" : previous.after ?? "")
        if host.context.matchesCaret(in: previous, before: partialLeft, after: partialRight) {
            utf16 = true
            await move(sign * (units.count - count), in: host, crossing: host.context)
        }
    }

    /// Read to the start, then independently read forward to the end. A context
    /// window can cover several sentences in one direction and only one in the
    /// other. Never infer progress from an unchanged window.
    func capture(in host: BurmeseEditHost, replacing expected: String? = nil,
                 appending: Bool = false, stopReading: () -> Bool = { false },
                 restoredEnd: ((HostContext) -> Void)? = nil,
                 inspectedEnd: (Bool) -> Void = { _ in }) async -> TranslationBridge.Reply {
        guard active(anchor), host.context == anchor, host.hasText else { return .noSelection }
        let left = anchor.before ?? "", right = anchor.after ?? ""
        let stepLimit = allowsLongDrafts || local != nil ? 128 : 24
        let expectedBytes = expected.map { Data($0.utf8) }
        var prefix = "", draft = ""
        var lineStart: String?
        var steps = 0
        var utf16 = false
        // A partial window may end before an asat. Enforce the byte cap
        // throughout the scan and check syllables on the complete draft.
        func oversized(_ text: String) -> Bool {
            if local != nil { return text.utf8.count > TextEditing.byteLimit }
            return allowsLongDrafts ? text.utf8.count > draftLimit.bytes : TranslationBridge.reply(for: text) == .tooLong
        }
        // When reading backwards from the end we already know a suffix.
        // Ignore orphaned vowel signs at its left edge until the base arrives.
        // This can prove an over-limit draft before reaching the scan budget.
        func oversizedSuffix(_ suffix: String) -> Bool {
            guard local == nil, allowsLongDrafts, right.isEmpty else { return false }
            let complete = suffix.drop { character in
                guard let first = character.unicodeScalars.first else { return false }
                return (0x102B...0x103E).contains(first.value)
            }
            return draftLimit.count(String(complete)) == nil
        }

        // A user cancellation is cooperative. Finish validating the last move
        // before reversing it. Hard task cancellation means the field went away.
        while let visible = host.context.before, !visible.isEmpty {
            if stopReading() {
                await restore(prefix: prefix, traversed: "", in: host)
                return .noSelection
            }
            let old = host.context
            // WebKit can prepend extra whitespace to the first window of a
            // paragraph. Leave it for the next read at the actual boundary.
            let line = visible.drop(while: { $0.isWhitespace })
            let chunk = line.isEmpty ? (local == nil ? String(visible.suffix(1)) : visible) : String(line)
            let suffix = chunk + prefix
            let tooLong = oversized(suffix + right) || oversizedSuffix(suffix)
            if tooLong || steps >= stepLimit {
                await restore(prefix: prefix, traversed: "", in: host)
                return tooLong ? .tooLong : .noSelection
            }
            steps += 1
            await traverse(chunk, forward: false, in: host, utf16: &utf16)
            let next = host.context
            guard active(next), next != old else { return .noSelection }
            prefix = suffix
            let window = next.before ?? ""
            // A UTF-16 context window can begin inside a Burmese character.
            // Match the exact bytes even when the first scalar is a vowel sign.
            if let expectedBytes, expectedBytes.range(of: Data((window + prefix + right).utf8)) == nil,
               !(appending && window.first?.isNewline == true &&
                 expectedBytes.range(of: Data(("\n" + window.drop(while: { $0.isWhitespace }) + prefix + right).utf8)) != nil) {
                // A bounded window can slide over an earlier prefix. Undo the
                // move only if it exposed precisely the window we crossed.
                if next.after == chunk, next.before?.count == chunk.count, old.after?.isEmpty == false {
                    _ = await cross(prefix, forward: true, left: left, right: right, in: host)
                }
                return .noSelection
            }
            // UIKit can expose the newline alone before the caret and hide
            // it entirely on the right after stepping back. This includes
            // a blank first line. Local edits verify the break independently
            // on the forward pass and compare both reads before writing.
            if old.before == "\n", next.after == nil, local != nil || (expected == nil && !window.isEmpty) {
                continue
            }
            guard let seen = next.after, !seen.isEmpty,
                  (prefix + right).utf8.starts(with: seen.utf8.prefix((prefix + right).utf8.count)) else {
                // Only reverse a move into a hidden edge when the visible side
                // disappeared as expected. Never move back over an outside edit.
                if next.after == nil && old.after == nil && next.before?.isEmpty != false {
                    _ = await cross(prefix, forward: true, left: left, right: right, in: host)
                }
                return .noSelection
            }
        }
        let first = host.context
        guard await step(-1, left: "", right: first.after ?? "", in: host) else { return .noSelection }
        if appending, let expected, right.isEmpty, expected.utf8.elementsEqual(prefix.utf8) {
            // The second read walked from the end through the exact reviewed bytes.
            // Recheck the end without scrolling through every sentence a fourth time.
            await traverse(prefix, forward: true, in: host, utf16: &utf16)
            let last = host.context
            guard active(last), last.matchesCaret(in: anchor, before: expected, after: ""),
                  await step(1, left: last.before ?? "", right: "", in: host) else { return .noSelection }
            return .selected(expected)
        }
        // At an unselected end the backward pass saw the entire draft. Only
        // a preview may accept a resized window, and only after the independent
        // forward pass has verified exactly the same bytes.
        func verifiedEnd(_ context: HostContext) -> Bool {
            guard active(context), context.after?.isEmpty != false,
                  let tail = context.before, !tail.isEmpty else { return false }
            return draft.utf8.suffix(tail.utf8.count).elementsEqual(tail.utf8)
        }
        var canSettleEnd: Bool {
            restoredEnd != nil && expected == nil && right.isEmpty && prefix.utf8.elementsEqual(draft.utf8)
        }
        while true {
            var old = host.context
            if old.after?.isEmpty != false {
                try? await Task.sleep(nanoseconds: 60_000_000)
                old = host.context
            }
            guard active(old) else { return .noSelection }
            if stopReading() {
                await restore(prefix: prefix, traversed: draft, in: host)
                return .noSelection
            }
            guard let chunk = old.after, !chunk.isEmpty else {
                // UIKit can hide the line break at a paragraph boundary.
                // Only cross it when the new left window proves the exact byte.
                // Before exporting or deleting a field, give an apparently
                // unchanged boundary probe the same settling time as a walk.
                await move(1, in: host, crossing: local == nil ? nil : old)
                let next = host.context
                guard active(next) else { return .noSelection }
                if next == old { break }
                // The boundary probe itself can refresh the visible suffix.
                if canSettleEnd, verifiedEnd(old), verifiedEnd(next) { break }
                guard let seen = next.before, seen.last == "\n",
                      (draft + "\n").utf8.suffix(seen.utf8.count).elementsEqual(seen.utf8) else { return .noSelection }
                draft += "\n"
                // Unlike an ordinary window, the probe has already crossed
                // this byte. Include it when returning to the opening caret.
                if oversized(draft) || steps >= 2 * stepLimit {
                    await restore(prefix: prefix, traversed: draft, in: host)
                    return steps >= 2 * stepLimit ? .noSelection : .tooLong
                }
                steps += 1
                continue
            }
            if oversized(draft + chunk) || steps >= 2 * stepLimit {
                await restore(prefix: prefix, traversed: draft, in: host)
                return steps >= 2 * stepLimit ? .noSelection : .tooLong
            }
            if case .delete = local, draft.last == "\n", HostContext.sameText(old.before, draft) {
                // Both sides are visible here, including the beginning of the next line.
                lineStart = draft
            }
            steps += 1
            draft += chunk
            await traverse(chunk, forward: true, in: host, utf16: &utf16)
            let next = host.context
            guard active(next), next != old, let seen = next.before, !seen.isEmpty else { return .noSelection }
            if !draft.utf8.suffix(seen.utf8.count).elementsEqual(seen.utf8) {
                // A synthetic leading space is never copied into the source.
                // Require both the exact line and the original backward read.
                let line = seen.drop(while: { $0.isWhitespace })
                guard seen.first?.isNewline == true, !line.isEmpty,
                      draft.hasSuffix("\n" + line), prefix.utf8.starts(with: draft.utf8) else { return .noSelection }
            }
        }
        let end = host.context
        guard draft.utf8.starts(with: (prefix + right).utf8) else { return .noSelection }
        if local != nil {
            guard verifiedEnd(end), !draft.isEmpty else { return .noSelection }
            if stopReading() || (expected != nil && !HostContext.sameText(expected, draft)) {
                await restore(prefix: prefix, traversed: draft, in: host)
                return .noSelection
            }
            if case .delete(let inspect) = local {
                guard let window = TextEditing.Deletion.Window(source: draft, lineStart: lineStart, end: end) else {
                    await restore(prefix: prefix, traversed: draft, in: host)
                    return .noSelection
                }
                inspect(window)
            }
            if case .move(let movement) = local {
                let suffix = String(draft.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
                guard let offset = movement.offset(left: prefix, right: suffix, complete: true) else { return .noSelection }
                guard draft.prefix(prefix.count).utf8.elementsEqual(prefix.utf8) else { return .noSelection }
                let split = prefix.count + offset
                let left = String(draft.prefix(split)), right = String(draft.dropFirst(split))
                if !right.isEmpty { await traverse(right, forward: false, in: host, utf16: &utf16) }
                let target = host.context
                // UIKit paragraph windows omit a break on the right. The
                // forward pass already verified that exact newline.
                let hiddenBreak = right.first == "\n" && target.after == nil && !left.isEmpty
                guard active(target), target.matchesCaret(in: anchor, before: left, after: hiddenBreak ? "" : right)
                else { return .noSelection }
                if stopReading() {
                    await restore(prefix: prefix, traversed: left, in: host)
                    return .noSelection
                }
                return .selected(draft)
            }
        } else if allowsLongDrafts && draftLimit.count(draft) == nil {
            await restore(prefix: prefix, traversed: draft, in: host)
            return .tooLong
        }
        if let expected, draft.utf8.elementsEqual(expected.utf8) { return .selected(draft) }
        await restore(prefix: prefix, traversed: draft, in: host)
        var fullyVisible = end.before?.utf8.elementsEqual(draft.utf8) == true
        if let restoredEnd, canSettleEnd, !fullyVisible || end != anchor {
            guard verifiedEnd(anchor), verifiedEnd(end), !stopReading() else { return .noSelection }
            try? await Task.sleep(nanoseconds: 80_000_000)
            let settled = host.context
            guard verifiedEnd(settled), !stopReading() else { return .noSelection }
            fullyVisible = fullyVisible && settled.before?.utf8.elementsEqual(draft.utf8) == true
            restoredEnd(settled)
        } else {
            let restored = host.context
            guard active(restored), expected == nil,
                  restored == anchor || (right.isEmpty && prefix.utf8.elementsEqual(draft.utf8)
                     && restored.matchesCaret(in: anchor, before: draft, after: "")) else { return .noSelection }
        }
        inspectedEnd(fullyVisible)
        if local != nil { return .selected(draft) }
        if allowsLongDrafts {
            return draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .noSelection : .selected(draft)
        }
        return TranslationBridge.reply(for: draft)
    }

    private func restore(prefix: String, traversed: String, in host: BurmeseEditHost) async {
        guard active(host.context) else { return }
        let forward = traversed.utf16.count < prefix.utf16.count
        let longer = forward ? prefix : traversed
        let shorter = forward ? traversed : prefix
        guard longer.utf8.starts(with: shorter.utf8) else { return }
        let distance = String(longer.unicodeScalars.dropFirst(shorter.unicodeScalars.count))
        if local != nil, !distance.isEmpty {
            var utf16 = false
            await traverse(distance, forward: forward, in: host, utf16: &utf16)
            return
        }
        _ = await cross(distance, forward: forward, left: anchor.before ?? "", right: anchor.after ?? "", in: host)
    }

    func verified(in host: BurmeseEditHost) async -> Bool {
        guard case .selected(let text) = await capture(in: host) else { return false }
        return source.utf8.elementsEqual(text.utf8)
    }

    /// Never delete across proxy windows. The proxy can report an empty
    /// document after deleting the last visible sentence, even with text left.
    func replace(with result: String, in host: BurmeseEditHost, eligible: () -> Bool = { true }) async -> Bool {
        guard canReplace, !source.isEmpty, !result.isEmpty,
              case .selected = await capture(in: host, replacing: source), eligible() else { return false }
        let end = host.context
        guard active(end), matches(end, left: source, right: ""),
              VerifiedSuffixDeletion.remove(source, anchoredAt: end, in: host) else { return false }
        guard !host.hasText else {
            if active(host.context) { host.insert(source) }
            return false
        }
        host.insert(result)
        guard let inserted = await refreshedEnd(in: host, eligible: eligible) else { return false }
        if matches(inserted, left: result, right: "") { return true }
        if !host.hasText, inserted.before?.isEmpty != false {
            host.insert(source)
            return false
        }

        // A repeated prefix can also be the tail of a longer insertion. Check
        // both field boundaries before removing an apparent partial result.
        guard let visible = inserted.before, !visible.isEmpty else { return false }
        let readback = TranslationField(anchor: inserted, allowsLongDrafts: true, draftLimit: draftLimit)
        var fullyVisible = false
        guard case .selected(let actual) = await readback.capture(in: host, inspectedEnd: { fullyVisible = $0 }),
              active(host.context), eligible(), host.context == inserted else { return false }
        if actual.utf8.elementsEqual(result.utf8) { return true }
        guard fullyVisible, actual.utf8.elementsEqual(visible.utf8),
              result.utf8.starts(with: actual.utf8) else { return false }
        _ = TextReplacementMatch(input: actual, replacement: source).replace(at: inserted, in: host, wholeField: true)
        return false
    }

    /// WebKit may echo the complete insertion even when maxlength accepted
    /// only a prefix. Ask the editor for a fresh context before offering Undo.
    private func refreshedEnd(in host: BurmeseEditHost, eligible: () -> Bool) async -> HostContext? {
        let projected = host.context
        guard active(projected), eligible(), projected.after?.isEmpty != false else { return nil }
        if !host.hasText, projected.before?.isEmpty != false { return projected }
        try? await Task.sleep(nanoseconds: 80_000_000)
        let settled = host.context
        guard active(settled), settled.sameTranslationEnd(as: projected), eligible() else { return nil }
        await move(-1, in: host, crossing: settled)
        let inside = host.context
        guard active(inside), inside.after?.isEmpty == false, eligible() else { return nil }
        await move(1, in: host, crossing: inside)
        let end = host.context
        guard active(end), eligible(), end.after?.isEmpty != false else { return nil }
        return end
    }

    func appendTranslation(_ translation: String, in host: BurmeseEditHost, eligible: () -> Bool = { true }) async -> Bool {
        guard !translation.isEmpty else { return false }
        // Preserve existing paragraph breaks and only add the missing ones.
        let breaks = source.reversed().prefix(2).prefix(while: { $0.isNewline }).count
        let separator = String(repeating: "\n", count: 2 - breaks)
        return await append(separator + translation, in: host, eligible: eligible)
    }

    func append(_ addition: String, in host: BurmeseEditHost, eligible: () -> Bool = { true }) async -> Bool {
        guard !source.isEmpty, !addition.isEmpty,
              case .selected = await capture(in: host, replacing: source, appending: true), active(host.context), eligible(),
              host.context.matchesCaret(in: anchor, before: source, after: "") else { return false }
        let before = host.context
        host.insert(addition)
        // A length-limited editor can reject the entire edit. The original
        // window might already end with the translation, even after a refresh.
        guard let end = await refreshedEnd(in: host, eligible: eligible),
              !end.sameTranslationEnd(as: before), let tail = end.before, !tail.isEmpty else { return false }
        return (source + addition).utf8.suffix(tail.utf8.count).elementsEqual(tail.utf8)
    }
}
