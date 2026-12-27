import Foundation

extension Language {
    static func isBurmeseWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        RegionalLanguage.isLetterOrMark(scalar) || BurmeseComposition.isExtensionTone(scalar) ||
            (0x104C...0x104F).contains(scalar.value) || ((0x1000...0x109F).contains(scalar.value) &&
            (CharacterSet.letters.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar)))
    }

    func needsWordSpace(before key: String, at context: HostContext) -> Bool {
        guard context.document != nil, context.selection?.isEmpty != false,
              let left = context.before, let last = left.last, let first = key.first,
              let lastScalar = left.unicodeScalars.last, let firstScalar = key.unicodeScalars.first else { return false }
        switch self {
        case .english:
            return Self.isBurmeseWordScalar(lastScalar) && EnglishToken.isLetter(first)
        case .burmese:
            return Self.isBurmeseWordScalar(firstScalar) && EnglishToken.isLetter(last)
        }
    }
}

extension String {
    // A hypothetical UTF-16 offset may bisect a surrogate pair. Decode each
    // side only for comparing host windows, never to rewrite the source text.
    func caretSplit(atUTF16Offset offset: Int) -> (String, String) {
        (String(decoding: utf16.prefix(offset), as: UTF16.self),
         String(decoding: utf16.dropFirst(offset), as: UTF16.self))
    }
}

/// Convert drag distance to visible characters, regardless of the host’s caret units.
struct SpacebarCursorDrag {
    let document: UUID
    private var anchor: CGPoint
    private static let pointsPerCharacter: CGFloat = 10

    init(document: UUID, point: CGPoint) {
        self.document = document
        anchor = point
    }

    mutating func steps(to point: CGPoint) -> Int {
        let dx = point.x - anchor.x, dy = point.y - anchor.y
        // Discard sideways drift during a vertical drag. A turn can then
        // start moving horizontally from the finger’s new position.
        if abs(dy) > abs(dx) {
            if abs(dy) >= Self.pointsPerCharacter { anchor = point }
            return 0
        }
        let steps = Int(dx / Self.pointsPerCharacter)
        guard steps != 0 else { return 0 }
        anchor.x += CGFloat(steps) * Self.pointsPerCharacter
        anchor.y = point.y
        return steps
    }

    struct Correction {
        let start: HostContext
        let partialLeft: String
        let partialRight: String
        let targetLeft: String
        let targetRight: String
        let remaining: Int

        @MainActor func finish(in host: BurmeseEditHost) -> Bool {
            let current = host.context
            guard !atDestination(current), current != start,
                  current.matchesCaret(in: start, before: partialLeft, after: partialRight) else { return false }
            host.moveCaret(byUTF16: remaining)
            return true
        }

        func atDestination(_ context: HostContext) -> Bool {
            context.matchesCaret(in: start, before: targetLeft, after: targetRight)
        }
    }

    /// WebKit moves by characters. UIKit text views can initially report that
    /// same destination, then publish the actual UTF-16 position a frame later.
    @discardableResult @MainActor static func move(_ steps: Int, document: UUID, in host: BurmeseEditHost) -> Correction? {
        let start = host.context
        guard steps != 0, start.document == document, start.selection?.isEmpty != false else { return nil }
        let left = start.before ?? "", right = start.after ?? ""
        let forward = steps > 0
        let crossed = forward ? String(right.prefix(steps)) : String(left.suffix(-steps))
        let count = crossed.count
        guard count > 0 else { return nil }
        let direction = forward ? 1 : -1
        host.moveCaret(byUTF16: direction * count)
        let units = crossed.utf16
        guard units.count > count else { return nil }
        let targetLeft = forward ? left + crossed : String(left.dropLast(count))
        let targetRight = forward ? String(right.dropFirst(count)) : crossed + right
        let (head, tail) = crossed.caretSplit(atUTF16Offset: forward ? count : units.count - count)
        let correction = Correction(start: start,
                                    partialLeft: (forward ? left : targetLeft) + head,
                                    partialRight: tail + (forward ? targetRight : right),
                                    targetLeft: targetLeft, targetRight: targetRight,
                                    remaining: direction * (units.count - count))
        return correction.finish(in: host) ? nil : correction
    }

}

/// Only a pair of Space key taps at the same insertion point can end a sentence.
struct DoubleSpaceShortcut {
    private var first: (time: Date, language: Language, context: HostContext)?

    private func followsFirstSpace(_ context: HostContext) -> Bool {
        guard let first, let prefix = first.context.before, let left = context.before,
              context.document == first.context.document, HostContext.sameText(context.after, first.context.after),
              context.selection?.isEmpty != false, left.last == " " else { return false }
        // iOS may slide its surrounding-text window after inserting a space.
        let expected = (prefix + " ").unicodeScalars.suffix(64)
        let visible = left.unicodeScalars.suffix(64)
        let length = min(expected.count, visible.count)
        return length >= 2 && expected.suffix(length).elementsEqual(visible.suffix(length))
    }

    mutating func selectionChanged(to context: HostContext) {
        if !followsFirstSpace(context) { first = nil }
    }

    mutating func separator(for language: Language, at context: HostContext,
                            now: Date = Date()) -> String? {
        let completesPair = first.map {
            $0.language == language && (0...0.45).contains(now.timeIntervalSince($0.time))
        } == true && followsFirstSpace(context)
        first = nil
        if completesPair { return language == .english ? ". " : "။ " }
        guard context.document != nil, context.selection?.isEmpty != false,
              let last = context.before?.last else { return nil }
        if last.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) })
            || ")]}’”\"'".contains(last) {
            first = (now, language, context)
        }
        return nil
    }
}

extension CapitalizationStyle {
    static let preferenceKey = "capitalizationStyle"

    init(defaults: UserDefaults) {
        if let value = defaults.string(forKey: Self.preferenceKey), let style = Self(rawValue: value) {
            self = style
        } else {
            let wasEnabled = defaults.object(forKey: "autoCapitalize") as? Bool ?? true
            self = wasEnabled ? KeyboardPreferences.defaultCapitalization : .off
        }
    }
}

extension KeyboardPreferences {
    static func legacyChoices(defaults: UserDefaults) -> Self? {
        // Older keyboards encoded English availability in the active language.
        // Keep the legacy value available after a regional switch rewrites "language".
        if defaults.string(forKey: "language") == "burmeseOnly" {
            defaults.set(true, forKey: "legacyEnglishDisabled")
            defaults.set(Language.burmese.rawValue, forKey: "language")
        }
        let englishDisabled = defaults.bool(forKey: "legacyEnglishDisabled")
        guard englishDisabled || defaults.object(forKey: CapitalizationStyle.preferenceKey) != nil ||
            defaults.object(forKey: "autoCapitalize") != nil ||
            defaults.object(forKey: "showKeyAlternatives") != nil ||
            defaults.object(forKey: "numberRow") != nil ||
            defaults.object(forKey: KeyboardHeight.preferenceKey) != nil ||
            defaults.object(forKey: LongPressDelay.preferenceKey) != nil ||
            defaults.object(forKey: HapticMode.preferenceKey) != nil else { return nil }
        return Self(capitalization: CapitalizationStyle(defaults: defaults),
                    keyAlternatives: defaults.bool(forKey: "showKeyAlternatives"),
                    numberRow: defaults.bool(forKey: "numberRow"),
                    englishEnabled: englishDisabled ? false : nil,
                    keyboardHeight: KeyboardHeight(defaults: defaults),
                    haptics: HapticMode(defaults: defaults), longPressDelay: LongPressDelay(defaults: defaults))
    }
}

enum EnglishCapitalization {
    case none, words, sentences, allCharacters

    private static func containsBurmeseInSentence<S: BidirectionalCollection>(_ scalars: S, stopAtOtherLetter: Bool = false) -> Bool
        where S.Element == Unicode.Scalar {
        for index in scalars.indices {
            let scalar = scalars[index]
            if scalar == "." {
                // A decimal point separates digits in either scan direction.
                let next = scalars.index(after: index)
                guard index != scalars.startIndex, next != scalars.endIndex,
                      CharacterSet.decimalDigits.contains(scalars[scalars.index(before: index)]),
                      CharacterSet.decimalDigits.contains(scalars[next]) else { break }
                continue
            }
            if CharacterSet.newlines.contains(scalar) || "!?။…".unicodeScalars.contains(scalar) { break }
            if Language.isBurmeseWordScalar(scalar) { return true }
            if stopAtOtherLetter && CharacterSet.letters.contains(scalar) { break }
        }
        return false
    }

    func shouldShift(before text: String, after: String = "", style: CapitalizationStyle = .everyEnglishWord) -> Bool {
        guard style != .off else { return false }
        switch self {
        case .none: return false
        case .allCharacters: return true
        case .words, .sentences:
            var context = text[...]
            let quotes = "\"'“‘([{"
            while let last = context.last, quotes.contains(last) { context.removeLast() }
            guard let last = context.last else { return true }
            if last == "။" { return true }
            let afterBurmese = context.unicodeScalars.last.map(Language.isBurmeseWordScalar) == true
            guard last.isWhitespace || afterBurmese || last == "၊" else { return false }
            if self == .words { return true }
            while let space = context.last, space.isWhitespace {
                if space.isNewline { return true }
                context.removeLast()
            }
            while let closing = context.last, "\"'”’)]}".contains(closing) { context.removeLast() }
            guard let preceding = context.last else { return true }
            if ".!?။…".contains(preceding) { return true }
            switch style {
            case .off, .sentenceStarts: return false
            case .firstEnglishWord:
                return Self.containsBurmeseInSentence(context.unicodeScalars.reversed(), stopAtOtherLetter: true)
            case .everyEnglishWord:
                return last == "၊" || Self.containsBurmeseInSentence(context.unicodeScalars.reversed()) ||
                    Self.containsBurmeseInSentence(after.unicodeScalars)
            }
        }
    }
}
