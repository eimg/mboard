import Foundation

/// Horizontal offsets in Swift characters. A visible window edge alone is
/// not a word, line or document boundary.
enum TextMovement: String, CaseIterable {
    case lineStart, lineEnd, previousWord, left, right, nextWord, textStart, textEnd

    private var forward: Bool {
        switch self {
        case .lineEnd, .right, .nextWord, .textEnd: true
        default: false
        }
    }

    func offset(left: String, right: String, complete: Bool) -> Int? {
        let visible = forward ? right : left
        // Some hosts expose the entire field. Keep local taps independent
        // of its size. If this slice runs out, use the bounded walk.
        let side = complete ? visible : String(forward ? visible.prefix(256) : visible.suffix(256))
        let sign = forward ? 1 : -1
        switch self {
        case .textStart, .textEnd:
            return complete ? sign * side.count : nil
        case .lineStart, .lineEnd:
            let length = forward ? side.prefix { !$0.isNewline }.count : side.reversed().prefix { !$0.isNewline }.count
            return complete || length < side.count ? sign * length : nil
        case .left, .right, .previousWord, .nextWord:
            // Keep stacks, kinzi and killed finals together. For unspaced
            // Myanmar use one written unit, not a guessed dictionary word.
            let units = TranslationDraft.Units(side[...])
            let ordered = forward ? Array(units) : units.reversed()
            guard let first = ordered.first else { return complete ? 0 : nil }
            var length = first.count
            if self == .previousWord || self == .nextWord {
                let run = ordered.drop { $0.first?.isWhitespace == true }
                guard let head = run.first else { return complete ? sign * side.count : nil }
                length = ordered.prefix(ordered.count - run.count).reduce(0) { $0 + $1.count }
                func word(_ unit: Substring) -> Bool {
                    guard let scalar = unit.unicodeScalars.first else { return false }
                    return !Language.isBurmeseWordScalar(scalar) && CharacterSet.alphanumerics.contains(scalar)
                }
                length += word(head) ? run.prefix(while: word).reduce(0) { $0 + $1.count } : head.count
            }
            // A clipped edge can split a stack or continue the same word.
            if !complete && length == side.count && (self == .previousWord || self == .nextWord ||
                first.unicodeScalars.contains(where: Language.isBurmeseWordScalar)) { return nil }
            return sign * length
        }
    }

    @MainActor
    func move(from anchor: HostContext, in host: BurmeseEditHost, stop: () -> Bool) async -> Bool {
        guard let document = anchor.document, anchor.selection?.isEmpty != false, !stop(),
              host.context == anchor, host.hasText else { return false }
        guard let steps = offset(left: anchor.before ?? "", right: anchor.after ?? "", complete: false) else {
            let field = TranslationField(anchor: anchor, local: .move(self))
            guard case .selected = await field.capture(in: host, stopReading: stop) else { return false }
            return true
        }
        guard steps != 0 else { return true }
        let left = anchor.before ?? "", right = anchor.after ?? ""
        let crossed = forward ? String(right.prefix(steps)) : String(left.suffix(-steps))
        let field = TranslationField(anchor: anchor, local: .move(self))
        var utf16 = false
        if crossed.count > 1 && crossed.unicodeScalars.contains(where: Language.isBurmeseWordScalar) {
            // NSString can group a stack differently from Swift.
            await field.traverse(crossed, forward: forward, in: host, utf16: &utf16)
        } else {
            let correction = SpacebarCursorDrag.move(steps, document: document, in: host)
            // Do not issue another tap against a provisional Unicode position.
            var adjusted = false
            for delay: UInt64 in [16_000_000, 32_000_000, 48_000_000] {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return false }
                if let correction, !adjusted { adjusted = correction.finish(in: host) }
                if correction == nil && host.context != anchor || adjusted { break }
            }
        }
        let target = host.context
        guard !Task.isCancelled, target != anchor,
              target.matchesCaret(in: anchor, before: forward ? left + crossed : String(left.dropLast(-steps)),
                                  after: forward ? String(right.dropFirst(steps)) : crossed + right) else { return false }
        if stop() {
            await field.traverse(crossed, forward: !forward, in: host, utf16: &utf16)
            return false
        }
        return true
    }
}

@MainActor
enum TextEditing {
    enum Scan {
        case read, move(TextMovement)
        case delete((Deletion.Window) -> Void)
    }
    static let byteLimit = 128 << 10

    static func copyAll(from anchor: HostContext, in host: BurmeseEditHost, fullAccess: () -> Bool,
                        stop: () -> Bool, write: (String) -> Bool) async -> Bool {
        guard fullAccess(), !stop() else { return false }
        let field = TranslationField(anchor: anchor, local: .read)
        guard case .selected(let text) = await field.capture(in: host, stopReading: stop),
              !Task.isCancelled, !stop(), fullAccess(), host.context == anchor, host.hasText else { return false }
        return write(text)
    }

    /// The first read snapshots the source. Recheck both the anchor and
    /// the complete field before committing the same tap.
    @MainActor struct Deletion {
        let anchor: HostContext
        let source: String
        private let window: Window

        // UIKit can clip the end at a paragraph boundary even in a short draft.
        // Only bridge two overlapping views, never a chain of partial windows.
        enum Window: Equatable {
            case whole
            case overlap(visible: String, prefix: String, tail: String)

            init?(source: String, lineStart: String?, end: HostContext) {
                guard let visible = end.before, !visible.isEmpty else { return nil }
                if HostContext.sameText(visible, source) {
                    self = .whole
                    return
                }
                guard let lineStart, source.dropLast(visible.count).last == "\n",
                      source.utf8.suffix(visible.utf8.count).elementsEqual(visible.utf8) else { return nil }
                // If the windows meet exactly at the break, retain the first
                // character seen on its right. Never exhaust the end window.
                var prefix = lineStart
                var tail = source.dropFirst(lineStart.count)
                if tail.utf8.count == visible.utf8.count, let first = tail.first {
                    prefix.append(first)
                    tail = tail.dropFirst()
                }
                guard !tail.isEmpty, tail.count < visible.count,
                      (prefix + tail).utf8.elementsEqual(source.utf8) else { return nil }
                self = .overlap(visible: visible, prefix: prefix, tail: String(tail))
            }
        }

        private init(anchor: HostContext, source: String, window: Window) {
            self.anchor = anchor
            self.source = source
            self.window = window
        }

        static func prepare(from anchor: HostContext, in host: BurmeseEditHost, stop: () -> Bool) async -> Self? {
            var window: Window?
            let field = TranslationField(anchor: anchor, local: .delete { window = $0 })
            guard !stop(), case .selected(let text) = await field.capture(in: host, stopReading: stop),
                  let window, !stop(), !Task.isCancelled, host.context == anchor,
                  host.hasText, text.utf16.count <= 4096, !text.contains("\0") else { return nil }
            return Self(anchor: anchor, source: text, window: window)
        }

        func commit(in host: BurmeseEditHost, eligible: () -> Bool, stop: () -> Bool,
                    beginWrite: () -> Void) async -> HostContext? {
            var checked: Window?
            let field = TranslationField(anchor: anchor, source: source, local: .delete { checked = $0 })
            guard eligible(), !stop(), host.context == anchor,
                  case .selected = await field.capture(in: host, replacing: source, stopReading: stop),
                  checked == window, !Task.isCancelled, !stop(), eligible(), host.hasText else { return nil }
            let end = host.context
            guard end.document == anchor.document, end.selection?.isEmpty != false, end.after?.isEmpty != false else { return nil }
            switch window {
            case .whole:
                guard HostContext.sameText(end.before, source) else { return nil }
                beginWrite()
                guard eligible(), VerifiedSuffixDeletion.remove(source, anchoredAt: end, in: host, wholeField: true) else { return nil }
            case .overlap(let visible, let prefix, let tail):
                guard HostContext.sameText(end.before, visible) else { return nil }
                beginWrite()
                guard eligible(), VerifiedSuffixDeletion.remove(tail, anchoredAt: end, in: host) else { return nil }
                // Give the editor a chance to refresh its cached left context
                // at the known end, with a verified part of the draft still visible.
                let overlap = String(visible.dropLast(tail.count))
                func remaining() -> HostContext? {
                    let current = host.context
                    guard eligible(), !stop(), !Task.isCancelled, current.document == end.document,
                          current.selection?.isEmpty != false, current.after?.isEmpty != false, host.hasText,
                          let seen = current.before, seen.utf8.count >= overlap.utf8.count,
                          prefix.utf8.suffix(seen.utf8.count).elementsEqual(seen.utf8) else { return nil }
                    return current
                }
                if let current = remaining(), !HostContext.sameText(current.before, prefix) {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if let settled = remaining(), !HostContext.sameText(settled.before, prefix) {
                        host.moveCaret(byUTF16: 1)
                        try? await Task.sleep(nanoseconds: 120_000_000)
                    }
                }
                guard let refreshed = remaining() else { return nil }
                guard HostContext.sameText(refreshed.before, prefix),
                      VerifiedSuffixDeletion.remove(prefix, anchoredAt: refreshed, in: host, wholeField: true) else {
                    // Reattach the tail only at the verified cut, never in a changed field.
                    if remaining() == refreshed { host.insert(tail) }
                    return nil
                }
            }
            func empty() -> HostContext? {
                let current = host.context
                guard eligible(), current.document == anchor.document, current.selection?.isEmpty != false,
                      current.before?.isEmpty != false, current.after?.isEmpty != false, !host.hasText else { return nil }
                return current
            }
            guard empty() != nil else { return nil }
            try? await Task.sleep(nanoseconds: 100_000_000)
            return Task.isCancelled ? nil : empty()
        }
    }
}
