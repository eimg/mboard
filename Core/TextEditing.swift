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
    enum Scan { case read, move(TextMovement) }
    static let byteLimit = 128 << 10

    static func copyAll(from anchor: HostContext, in host: BurmeseEditHost, fullAccess: () -> Bool,
                        stop: () -> Bool, write: (String) -> Bool) async -> Bool {
        guard fullAccess(), !stop() else { return false }
        let field = TranslationField(anchor: anchor, local: .read)
        guard case .selected(let text) = await field.capture(in: host, stopReading: stop),
              !Task.isCancelled, !stop(), fullAccess(), host.context == anchor, host.hasText else { return false }
        return write(text)
    }

    /// Only a successful first read can produce the value held by the
    /// confirmation UI. Discard it on any subsequent change to the anchor.
    @MainActor struct Deletion {
        let anchor: HostContext
        let source: String

        private init(anchor: HostContext, source: String) {
            self.anchor = anchor
            self.source = source
        }

        static func prepare(from anchor: HostContext, in host: BurmeseEditHost, stop: () -> Bool) async -> Self? {
            let field = TranslationField(anchor: anchor, local: .read)
            var visible = false
            guard !stop(), case .selected(let text) = await field.capture(in: host, stopReading: stop,
                    inspectedEnd: { visible = $0 }), visible, !stop(), !Task.isCancelled, host.context == anchor,
                  host.hasText, text.utf16.count <= 4096, !text.contains("\0") else { return nil }
            return Self(anchor: anchor, source: text)
        }

        func confirm(in host: BurmeseEditHost, eligible: () -> Bool, stop: () -> Bool,
                     beginWrite: () -> Void) async -> HostContext? {
            let field = TranslationField(anchor: anchor, source: source, local: .read)
            guard eligible(), !stop(), host.context == anchor,
                  case .selected = await field.capture(in: host, replacing: source, stopReading: stop),
                  !Task.isCancelled, !stop(), eligible(), host.hasText else { return nil }
            let end = host.context
            guard end.document == anchor.document, end.selection?.isEmpty != false, end.after?.isEmpty != false,
                  HostContext.sameText(end.before, source) else { return nil }
            beginWrite()
            // Synchronous commit. No cancellation or task suspension between
            // individual verified deletes and any allowed recovery.
            guard eligible(), VerifiedSuffixDeletion.remove(source, anchoredAt: end, in: host, wholeField: true) else { return nil }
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
