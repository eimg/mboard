import Foundation

extension Language {
    static func isBurmeseWordScalar(_ scalar: Unicode.Scalar) -> Bool {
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

/// Convert drag distance to visible characters, regardless of the host’s caret units.
struct SpacebarCursorDrag {
    let document: UUID
    private var anchor: CGPoint
    private static let pointsPerCharacter: CGFloat = 10
    private static let pointsPerLine: CGFloat = 22

    init(document: UUID, point: CGPoint) {
        self.document = document
        anchor = point
    }

    enum Movement: Equatable {
        case characters(Int)
        case lines(Int)
    }

    static func column(in context: HostContext) -> Int {
        context.before?.reversed().prefix { !$0.isNewline }.count ?? 0
    }

    private static func charactersToLineEnd(in context: HostContext) -> Int {
        context.after?.prefix { !$0.isNewline }.count ?? 0
    }

    // UIKit can report only the current paragraph. Read the context again at its
    // edge, then at the adjacent line, before choosing the destination column.
    @MainActor static func moveLine(down: Bool, column: Int, document: UUID, in host: BurmeseEditHost) async -> Bool {
        func valid(_ context: HostContext) -> Bool {
            !Task.isCancelled && context.document == document && context.selection?.isEmpty != false
        }
        func moveAndSettle(_ offset: Int) async {
            guard offset != 0 else { return }
            let correction = move(offset, document: document, in: host)
            try? await Task.sleep(nanoseconds: 32_000_000)
            if !Task.isCancelled, correction?.finish(in: host) == true {
                try? await Task.sleep(nanoseconds: 32_000_000)
            }
        }

        let start = host.context
        guard valid(start), start.before?.isEmpty == false || start.after?.isEmpty == false else { return false }
        let approach = down ? charactersToLineEnd(in: start) : -Self.column(in: start)
        await moveAndSettle(approach)
        let edge = host.context
        guard valid(edge) else { return false }
        if approach != 0 {
            // Verify the crossed text before probing or undoing the approach.
            // A truncated window can reveal more of the same line at its edge.
            let crossed = down ? (start.after ?? "").prefix(approach) : (start.before ?? "").suffix(-approach)
            let arrived = down ? (edge.before ?? "").hasSuffix(crossed) : (edge.after ?? "").hasPrefix(crossed)
            guard edge != start, arrived else { return false }
        }
        let neighbor = down ? edge.after?.first : edge.before?.last
        if let neighbor, !neighbor.isNewline {
            await moveAndSettle(-approach)
            return false
        }
        if neighbor?.isNewline == true {
            await moveAndSettle(down ? 1 : -1)
        } else if down {
            // At the end of a UIKit paragraph the newline can be hidden until
            // we cross it. At the end of the field this one-unit move clamps.
            host.moveCaret(byUTF16: 1)
            try? await Task.sleep(nanoseconds: 32_000_000)
        } else {
            await moveAndSettle(-approach)
            return false
        }

        let adjacent = host.context
        guard valid(adjacent) else { return false }
        if adjacent == edge {
            await moveAndSettle(-approach)
            return false
        }
        if down {
            let atNextStart = neighbor?.isNewline == true && Self.column(in: adjacent) == 0
            guard adjacent.before?.last?.isNewline == true || atNextStart else {
                // A host can hide text after the caret even within a line.
                // Invert a verified one-unit probe using the same host units.
                if neighbor == nil, let last = adjacent.before?.last,
                   adjacent.matchesCaret(in: edge, before: (edge.before ?? "") + String(last), after: adjacent.after ?? "") {
                    host.moveCaret(byUTF16: -1)
                    try? await Task.sleep(nanoseconds: 32_000_000)
                    if !Task.isCancelled, host.context == edge { await moveAndSettle(-approach) }
                }
                return false
            }
        } else if charactersToLineEnd(in: adjacent) != 0 {
            return false
        }
        let align = down ? min(column, charactersToLineEnd(in: adjacent)) : -max(0, Self.column(in: adjacent) - column)
        await moveAndSettle(align)
        return valid(host.context)
    }

    mutating func movement(to point: CGPoint) -> Movement? {
        let dx = point.x - anchor.x, dy = point.y - anchor.y
        if abs(dy) > abs(dx) {
            let lines = Int(dy / Self.pointsPerLine)
            guard lines != 0 else { return nil }
            anchor.y += CGFloat(lines) * Self.pointsPerLine
            anchor.x = point.x
            return .lines(lines)
        }
        let characters = Int(dx / Self.pointsPerCharacter)
        guard characters != 0 else { return nil }
        anchor.x += CGFloat(characters) * Self.pointsPerCharacter
        anchor.y = point.y
        return .characters(characters)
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
        let units = crossed as NSString
        guard units.length > count else { return nil }
        let targetLeft = forward ? left + crossed : String(left.dropLast(count))
        let targetRight = forward ? String(right.dropFirst(count)) : crossed + right
        let split = forward ? count : units.length - count
        let correction = Correction(start: start,
                                    partialLeft: (forward ? left : targetLeft) + units.substring(to: split),
                                    partialRight: units.substring(from: split) + (forward ? targetRight : right),
                                    targetLeft: targetLeft, targetRight: targetRight,
                                    remaining: direction * (units.length - count))
        return correction.finish(in: host) ? nil : correction
    }

}

/// Only a pair of Space key taps at the same insertion point can end a sentence.
struct DoubleSpaceShortcut {
    private var first: (time: Date, language: Language, context: HostContext)?

    private func followsFirstSpace(_ context: HostContext) -> Bool {
        guard let first, let prefix = first.context.before, let left = context.before,
              context.document == first.context.document, context.after == first.context.after,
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
        guard defaults.object(forKey: CapitalizationStyle.preferenceKey) != nil ||
            defaults.object(forKey: "autoCapitalize") != nil ||
            defaults.object(forKey: "showKeyAlternatives") != nil ||
            defaults.object(forKey: "numberRow") != nil ||
            defaults.object(forKey: KeyboardHeight.preferenceKey) != nil ||
            defaults.object(forKey: LongPressDelay.preferenceKey) != nil ||
            defaults.object(forKey: HapticMode.preferenceKey) != nil else { return nil }
        return Self(capitalization: CapitalizationStyle(defaults: defaults),
                    keyAlternatives: defaults.bool(forKey: "showKeyAlternatives"),
                    numberRow: defaults.bool(forKey: "numberRow"),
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

struct LetterKey {
    let text: String
    let alternatives: [String]
    var defaultIndex = 0
    // Keep the original Gboard rows nearest the key when adding more choices.
    var originalHoldGrid: (columns: Int, count: Int)?

    init(_ text: String, alternatives: [String] = [], defaultIndex: Int = 0) {
        self.text = text
        self.alternatives = alternatives
        self.defaultIndex = defaultIndex
    }

    static func label(for value: String) -> String {
        guard let first = value.unicodeScalars.first,
              CharacterSet.nonBaseCharacters.contains(first) else { return value }
        return "◌" + value
    }
}

enum EnglishFieldLayout {
    case text, email, url, social, numbers, decimal

    var letterPunctuation: (leading: String, trailing: LetterKey) {
        switch self {
        case .email: return ("@", KeyboardLayout.period)
        case .url: return ("/", KeyboardLayout.period)
        case .social: return ("@", LetterKey("#"))
        case .text, .numbers, .decimal: return (",", KeyboardLayout.period)
        }
    }

    var usesSentenceShortcuts: Bool {
        switch self {
        case .email, .url, .numbers, .decimal: return false
        case .text, .social: return true
        }
    }

    var startsOnSymbols: Bool { self == .numbers || self == .decimal }

    func firstSymbolPunctuation(locale: Locale) -> (leading: String, trailing: LetterKey) {
        let separator = self == .decimal ? (locale.decimalSeparator ?? ".") : "."
        return (separator == "," ? "." : ",", LetterKey(separator))
    }
}

enum KeyboardLayout {
    // Parallel rows follow the observed Android layout, including multi-scalar keys.
    static let base = [
        ["ဈ", "ဝ", "ဋ", "ုံ", "ော", "ဪ", "ရ", "ဂ", "ဟ", "၏"],
        ["ဆ", "တ", "န", "မ", "အ", "ပ", "က", "င", "သ", "စ"],
        ["ေ", "ျ", "ိ", "်", "ါ", "့", "ြ", "ု", "ူ", "း"],
        ["ဖ", "ထ", "ခ", "လ", "ဘ", "ည", "ာ", "ယ"]
    ]
    static let shifted = [
        ["၁", "၂", "၃", "၄", "၅", "၆", "၇", "၈", "၉", "၀"],
        ["ဍ", "ဏ္ဍ", "ဣ", "၎င်း", "ဤ", "၌", "ဥ", "၍", "ဿ", "ဏ"],
        ["ဗ", "ှ", "ီ", "္", "ွ", "ံ", "ဲ", "ဒ", "ဓ", "ဏ္ဌ"],
        ["ဇ", "ဌ", "ဃ", "ဠ", "ဎ", "ဉ", "ဦ", "ဧ"]
    ]
    // Non-numeric choices on the Gboard top row, in keyboard order.
    static let topHolds = [["ဍ္ဎ"], ["ကျပ်"], ["ဋ္ဌ"], ["င်္"], ["ေါ"], ["ဩ"], ["ၒ"], ["ၔ"], ["ၐ"], []]

    // iOS Burmese stack shortcuts, grouped on the corresponding Gboard key.
    // Append only choices that the existing menu doesn't already offer.
    private static let additionalBurmeseHolds: [String: [String]] = [
        "ဈ": ["ဍ္ဍ"], "ဋ": ["ဋ္ဋ"], "ဂ": ["ဂ္ဂ", "ဂ္ဃ"],
        "ဆ": ["ဍ္ဍ", "ဍ္ဎ"], "တ": ["တ္တ", "တ္ထ"],
        "န": ["န္တ", "န္ထ", "န္ဒ", "န္ဓ", "န္န"],
        "မ": ["မ္ပ", "မ္ဗ", "မ္ဘ", "မ္မ"], "ပ": ["ပ္ပ", "ပ္ဖ"],
        "က": ["က္က", "က္ခ"], "င": ["င်္"],
        "စ": ["စ္စ", "စ္ဆ", "ဏ္ဋ", "ဏ္ဍ", "ဏ္ဌ", "ဏ္ဎ", "ဏ္ဏ"],
        "ေ": ["ဗ္ဗ", "ဗ္ဘ"], "ု": ["ဒ္ဒ", "ဒ္ဓ"],
        "ဖ": ["ဇ္ဇ", "ဇ္ဈ"], "လ": ["လ္လ"], "ည": ["ဉ္စ", "ဉ္ဆ", "ဉ္ဇ", "ဉ္ဈ"]
    ]

    static let period = LetterKey(".", alternatives: ["&", "%", "+", "\"", "-", ":", "'", "@", ";", "/", "(", ")", "#", "!", ",", "?"], defaultIndex: 14)
    static let burmesePeriod: LetterKey = {
        // Extend left from the trailing key: period stays over the finger,
        // with comma immediately beside it and the less frequent choices farther away.
        var key = LetterKey("။", alternatives: [";", ":", "!", "?", ",", "."], defaultIndex: 5)
        key.originalHoldGrid = (6, 6)
        return key
    }()
    // English letter variants from the iOS 27.2 simulator's Keyboard-en.plist.
    // Keep the captured Gboard accents first on A and E.
    private static let englishAccents: [Character: String] = [
        "a": "æãåāàáâäǎăą", "c": "çćčċ", "d": "ďð", "e": "ēêëèéěẽėę",
        "g": "ğġ", "h": "ħ", "i": "ìíîïǐĩīıį", "k": "ķ", "l": "łļľ",
        "n": "ñńņň", "o": "òóôöǒœøõōő", "r": "ř", "s": "ßşșśš",
        "t": "țťþ", "u": "ùúûüǔũūűůų", "w": "ŵ", "y": "ýŷÿ", "z": "źžż"
    ]

    static func numberKeys(_ language: Language, punctuation: Bool) -> [LetterKey] {
        if punctuation { return "!@#$%^&*()".map { LetterKey(String($0)) } }
        if language == .burmese {
            return zip(shifted[0], "1234567890").map { myanmar, ascii in
                LetterKey(myanmar, alternatives: [String(ascii)])
            }
        }
        return "1234567890".map { LetterKey(String($0)) }
    }

    private static func englishKey(_ char: Character, shift: Bool) -> LetterKey {
        var choices = (englishAccents[char] ?? "").map(String.init)
        let index: Int
        switch char {
        case "a": index = choices.firstIndex(of: "à") ?? 0
        case "e": index = choices.firstIndex(of: "é") ?? 0
        default: index = 0
        }
        if shift {
            choices = choices.map {
                switch $0 {
                case "ß": return "ẞ"
                case "ı": return "İ"
                default: return $0.uppercased()
                }
            }
        }
        var key = LetterKey(shift ? char.uppercased() : String(char), alternatives: choices,
                            defaultIndex: index)
        if char == "a" { key.originalHoldGrid = (4, 8) }
        return key
    }

    private static let englishLowercase = englishRows(shift: false)
    private static let englishUppercase = englishRows(shift: true)

    private static func englishRows(shift: Bool) -> [[LetterKey]] {
        ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { row in
            row.map { englishKey($0, shift: shift) }
        }
    }

    static func letters(_ language: Language, shift: Bool, numberRow: Bool = false) -> [[LetterKey]] {
        if language == .english { return shift ? englishUppercase : englishLowercase }
        return base.enumerated().map { row, letters in
            letters.enumerated().map { col, letter in
                if shift {
                    // Dedicated digits free the top character row for its
                    // default hold results. A key without an alternate stays put.
                    if row == 0 && numberRow { return LetterKey(topHolds[col].first ?? letter) }
                    return LetterKey(shifted[row][col])
                }
                let existing = row == 0 ? topHolds[col] : [shifted[row][col]]
                let additions = additionalBurmeseHolds[letter] ?? []
                return LetterKey(letter, alternatives: existing + additions)
            }
        }
    }

    static func symbols(_ language: Language, second: Bool) -> [[LetterKey]] {
        var rows = second ? ["~`±•√π÷×§∆", "£¢€¥^°=≠…—", "%©®™✓[]"]
                          : [language == .burmese ? "၁၂၃၄၅၆၇၈၉၀" : "1234567890", "@#$_&-+()/", "*\"':;!?"]
        if !second { rows.insert("=%<>[]{}\\|", at: 2) }
        return rows.map { $0.map { LetterKey(String($0)) } }
    }
}
