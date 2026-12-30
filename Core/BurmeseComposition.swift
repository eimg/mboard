import Foundation

/// Only the current segment belongs to the keyboard. The caller discards
/// ownership at syllable boundaries and on external edits.
struct BurmeseComposition {
    private static let unboundE = "\u{200C}ေ"
    private static let uFollowers: Set<String> = ["ပ", "တ", "က", "စ", "က္က", "စ္စ", "ဿ"]
    private static let waFollowers: Set<String> = [
        "င", "မ", "န", "တ", "က", "ယ", "င်", "မ်", "န်", "တ်", "က်", "ယ်", "င်း", "မ်း", "န်း"
    ]
    private(set) var text = ""
    var regional: RegionalLanguage?
    // A first ဝ tap can become a medial on the preceding syllable. Keep that
    // syllable in the owned range, but compose subsequent marks on ဝ alone.
    private var waPrefix = ""

    private var signOffset = 0

    // Keep one bare consonant available while ေ could belong to either
    // side. ပ + ေ + ရ gives ပရေ, whereas ေ + ပ + ရ gives ပေရ.
    fileprivate private(set) var monPrefix = ""
    fileprivate var monTail: String {
        monPrefix.isEmpty ? text : String(text.unicodeScalars.dropFirst(monPrefix.unicodeScalars.count))
    }

    // ဆ + ေ + ရ + ေ can finish as ဆေရေ. If another base follows,
    // both vowels were pretyped, as in ဂ + ေ + တ + ေ + က + ာ + ်.
    private func monPair(_ key: String) -> (prefix: String, tail: String)? {
        guard !monPrefix.isEmpty, let first = key.unicodeScalars.first else { return nil }
        let tail = monTail.unicodeScalars
        guard tail.count == 2, tail.last == "ေ", let base = tail.first, RegionalLanguage.isBase(base) else {
            return nil
        }
        if monPrefix.unicodeScalars.count == 1, first == "ေ" {
            return (monPrefix + "ေ", String(base) + key)
        }
        if monPrefix.unicodeScalars.count == 2, RegionalLanguage.isBase(first) {
            return (String(monPrefix.unicodeScalars.dropLast()) + String(tail), RegionalLanguage.mon.append(key, to: "ေ"))
        }
        return nil
    }

    fileprivate var isBareMonBase: Bool {
        text.unicodeScalars.count == 1 && text.unicodeScalars.first.map(RegionalLanguage.isBase) == true
    }

    fileprivate var canKeepForWa: Bool {
        waPrefix.isEmpty && text.utf16.count < 64 && text.unicodeScalars.first.map(Self.isBase) == true
    }

    fileprivate mutating func beginWa() {
        waPrefix = text
        text += "ဝ"
    }

    // Read-only spelling context when the user resumes typing at an existing caret.
    private let precedingText: String

    init(precedingText: String = "") {
        self.precedingText = precedingText
    }

    var isEmpty: Bool { text.isEmpty }
    var isCompletedNumber: Bool {
        text.unicodeScalars.first == "၀" && text.unicodeScalars.count == 2 &&
            text.unicodeScalars.last.map { (0x1040...0x1049).contains($0.value) } == true
    }
    var isSingleBase: Bool {
        text.unicodeScalars.count == 1 && text.unicodeScalars.first.map(Self.isBase) == true
    }

    static func isExtensionTone(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "ꩻ" || scalar == "ႏ" || scalar == "ႇ" || scalar == "ႈ"
    }

    static func canCompose(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first else { return false }
        return (0x1000...0x103F).contains(first.value) || (0x1050...0x1059).contains(first.value)
            || first == "ႎ" || isExtensionTone(first)
    }

    static func isDigit(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, (0x1040...0x1049).contains(first.value) else { return false }
        return key.unicodeScalars.count == 1
    }

    // Only a single, newly typed digit may start a spelling. Never adopt a
    // digit from the host or turn the end of a number into a word.
    private static func allowsDigitSpelling(after left: String) -> Bool {
        guard let last = left.unicodeScalars.last else { return true }
        return last.properties.isWhitespace || (0x1000...0x103F).contains(last.value)
            || last == "ႎ" || isExtensionTone(last) || "၊။(“‘".unicodeScalars.contains(last)
    }

    private var numericWa: Bool {
        guard text == "ဝ", let last = precedingText.unicodeScalars.last,
              (0x1040...0x1049).contains(last.value) else { return false }
        // An identifier such as A၂ဝ၃ is ambiguous. Bound the look-behind.
        var digits = 0
        for c in precedingText.unicodeScalars.reversed() {
            if !(0x1040...0x1049).contains(c.value) {
                return c.properties.isWhitespace || "၊။(".unicodeScalars.contains(c)
            }
            digits += 1
            if digits == 32 { return false }
        }
        return true
    }

    func acceptsDigit(_ key: String, after left: String) -> Bool {
        numericWa || (key == "၀" && text == Self.unboundE)
            || ((key == "၀" || key == "၄") && Self.allowsDigitSpelling(after: left))
    }

    func startsNewSegment(_ key: String) -> Bool {
        guard !text.isEmpty else { return false }
        if regional == .mon, !monPrefix.isEmpty {
            return text.utf16.count >= 64 || (monPair(key) == nil && RegionalLanguage.mon.boundary(monTail, key))
        }
        if let regional {
            if signOffset > 0, key.unicodeScalars.first.map(RegionalLanguage.isBase) == true { return false }
            return regional.boundary(text, key)
        }
        if Self.isDigit(key) { return !numericWa && !(key == "၀" && text == Self.unboundE) }
        if key == "ေ" { return true }
        guard key.unicodeScalars.first.map(Self.isBase) == true else { return false }
        if text.utf8.count == 3 { // One Myanmar scalar.
            switch text.unicodeScalars.first {
            case "ဉ" where Self.uFollowers.contains(key): return false
            case "၄" where key == "င" || key == "င်" || key == "င်း": return false
            case "၀" where Self.waFollowers.contains(key): return false
            default: break
            }
        }
        return text != Self.unboundE && text.unicodeScalars.last != "္"
            && !hasPrebaseVowelAfterPrefix
    }

    // A pretyped ေ follows the next consonant after either kinzi or Sanskrit repha.
    private var hasPrebaseVowelAfterPrefix: Bool {
        let tail = text.unicodeScalars.suffix(4)
        return tail.elementsEqual("င်္ေ".unicodeScalars) || tail.elementsEqual("ရ်္ေ".unicodeScalars)
    }

    fileprivate static func isBase(_ scalar: Unicode.Scalar) -> Bool {
        return (0x1000...0x102A).contains(scalar.value) || scalar.value == 0x103F || scalar == "ႎ"
            || (0x1050...0x1055).contains(scalar.value)
    }

    mutating func append(_ key: String, correctingAA: Bool = false) {
        if regional == .mon {
            if let pair = monPair(key) {
                monPrefix = pair.prefix
                text = pair.prefix + pair.tail
                return
            }
            if isBareMonBase, key.unicodeScalars.first == "ေ" {
                monPrefix = text
            } else if monPrefix.unicodeScalars.count == 1, monTail.unicodeScalars.first == "ေ",
                      let first = key.unicodeScalars.first, !RegionalLanguage.isBase(first),
                      (RegionalLanguage.monFinal(first) || first == "္" ||
                       monTail.unicodeScalars.last.map { "ာါဲ".unicodeScalars.contains($0) } == true) {
                // A following vowel sign or stack can complete the preceding base (ရ + ေ + ာ).
                monPrefix = ""
            }
            text = monPrefix + RegionalLanguage.mon.append(key, to: monTail)
            return
        }
        if let regional {
            let previous = signOffset
            signOffset = regional.signOffset(previous, in: text, for: key)
            text = regional.append(key, to: text, signOffset: previous)
            return
        }
        if !waPrefix.isEmpty {
            var suffix = BurmeseComposition()
            suffix.text = String(text.unicodeScalars.dropFirst(waPrefix.unicodeScalars.count))
            suffix.append(key, correctingAA: correctingAA)
            text = waPrefix + suffix.text
            return
        }
        if Self.isDigit(key) {
            if numericWa { text = "၀" + key }
            else if text == Self.unboundE && key == "၀" { text = "ဝေ" }
            else { text += key }
            return
        }
        if text.isEmpty, key == "ဉ", precedingText.hasSuffix("ကြက်") {
            text = "ဥ"
            return
        }
        if key == "ေ" {
            text += Self.unboundE
            return
        }
        if key.unicodeScalars.count > 1, text == Self.unboundE, key.unicodeScalars.first.map(Self.isBase) == true {
            text = key + "ေ"
            return
        }
        // A multi-scalar shortcut at a pending stack is a literal key. Only
        // tapping one base completes the prebase stack transformation.
        if key.unicodeScalars.count > 1, pendingStackBase != nil {
            text += key
            return
        }
        for scalar in key.unicodeScalars {
            append(scalar)
            guard correctingAA else { continue }
            if scalar == "ါ" || scalar == "ာ" {
                correctAA(at: text.unicodeScalars.index(before: text.unicodeScalars.endIndex))
            } else if (0x103B...0x103E).contains(scalar.value) {
                // A late medial can move before the vowel and change its spelling.
                let tail = text.unicodeScalars
                if let vowel = tail.lastIndex(where: { $0 != "့" && $0 != "း" && $0 != "်" }),
                   tail[vowel] == "ါ" || tail[vowel] == "ာ" {
                    correctAA(at: vowel)
                }
            }
        }
    }

    private mutating func correctAA(at vowel: String.Index) {
        let prefix = text.unicodeScalars[..<vowel]
        // Only consult the host when the owned segment starts with vowel signs or medials.
        let left = prefix.first.map(Self.isBase) == true ? String(prefix) : precedingText + String(prefix)
        var scalars = left.unicodeScalars.reversed().makeIterator()
        var current = scalars.next()
        if current == "ေ" { current = scalars.next() }
        var medials = [Unicode.Scalar]()
        while let medial = current, (0x103B...0x103E).contains(medial.value) {
            medials.append(medial)
            current = scalars.next()
        }
        // ဩ also takes aa in the existing spelling sequence for ဪ.
        guard var base = current,
              (0x1000...0x1021).contains(base.value) || base == "ဿ" || base == "ဩ" else { return }
        // The upper consonant governs a stack. Kinzi precedes the consonant it modifies.
        while scalars.next() == "္", let upper = scalars.next(), Self.isBase(upper) {
            // Both vowel forms occur after these stacks (အဓိပ္ပာယ်, အဓိပ္ပါယ်,
            // ပုဏ္ဍါး, ဘဏ္ဍာရေး). Preserve the vowel the typist chose.
            if (upper == "ပ" && base == "ပ") || (upper == "ဏ" && base == "ဍ") { return }
            base = upper
        }
        let tall = medials.isEmpty ? "ခဂငဒပဝ".unicodeScalars.contains(base) : base == "ဒ" && medials == ["ွ"]
        let form: Unicode.Scalar = tall ? "ါ" : "ာ"
        if text.unicodeScalars[vowel] != form {
            text.unicodeScalars.replaceSubrange(vowel...vowel, with: [form])
        }
    }

    private mutating func append(_ scalar: Unicode.Scalar) {
        let isBase = Self.isBase(scalar)
        if isBase && text == Self.unboundE {
            text = (scalar == "ဥ" ? "ဉ" : String(scalar)) + "ေ"
            return
        }
        if isBase, hasPrebaseVowelAfterPrefix {
            replaceSuffix(1, with: String(scalar) + "ေ")
            return
        }
        if scalar == "္", text.unicodeScalars.last == "ေ",
           let base = text.unicodeScalars.dropLast().last, Self.isBase(base) {
            replaceSuffix(2, with: "\u{200C}ေ" + String(base) + "္")
            return
        }
        if isBase, let base = pendingStackBase {
            replaceSuffix(4, with: String(base) + "္" + String(scalar) + "ေ")
            return
        }
        // Match only the active segment, including the individual scalars
        // emitted by shortcuts such as င်း. Leave ambiguous prefixes literal.
        switch text.unicodeScalars.first {
        case "ဉ":
            switch scalar {
            case "ီ" where text == "ဉ": text = "ဦ"; return
            case "ပ", "ဿ": if text == "ဉ" { text = "ဥ" }
            case "ု" where text == "ဉတ": text = "ဥတ"
            case "က" where text == "ဉက္": text = "ဥက္"
            case "စ" where text == "ဉစ္": text = "ဥစ္"
            default: break
            }
        case "ဥ":
            if text == "ဥ" {
                if scalar == "ိ" || scalar == "ီ" { text = "ဦ"; return }
                if "ျြွှဲါာ္်".unicodeScalars.contains(scalar) { text = "ဉ" }
            } else if scalar == "်", text == "ဥ့" { text = "ဉ့" }
        case "၄" where scalar == "း" && text == "၄င်":
            text = "၎င်း"
            return
        case "၀":
            if text == "၀", "ါာိီုူေဲဴံျြွှ".unicodeScalars.contains(scalar) {
                text = "ဝ"
            } else if scalar == "်", text.unicodeScalars.count == 2,
                      let final = text.unicodeScalars.last, "ငမနတကယ".unicodeScalars.contains(final) {
                text = "ဝ" + String(final)
            }
        default: break
        }
        // An unbound sequence has no syllable to reorder.
        guard hasEditableBase else {
            text.unicodeScalars.append(scalar)
            return
        }
        let medial = (0x103B...0x103E).contains(scalar.value)
        let closed = text.unicodeScalars.contains("ါ") || text.unicodeScalars.contains("ာ")
            || text.range(of: "့်", options: .literal) != nil || text.range(of: "့့", options: .literal) != nil
        let endsSpelling = ["့်", "့့"].contains { text.unicodeScalars.suffix(2).elementsEqual($0.unicodeScalars) }
        if (closed && !medial) || endsSpelling {
            text.unicodeScalars.append(scalar)
        } else {
            if let conflicts = Self.replacedMarks(for: scalar) {
                var index = text.unicodeScalars.endIndex
                while index > text.unicodeScalars.startIndex {
                    let previous = text.unicodeScalars.index(before: index)
                    let mark = text.unicodeScalars[previous]
                    guard Self.editableMarks.contains(mark) else { break }
                    if conflicts.contains(mark) { text.unicodeScalars.remove(at: previous) }
                    index = previous
                }
            }
            var position = text.unicodeScalars.endIndex
            while position > text.unicodeScalars.startIndex {
                let previous = text.unicodeScalars.index(before: position)
                guard Self.movesBefore(scalar, text.unicodeScalars[previous]) else { break }
                position = previous
            }
            text.unicodeScalars.insert(scalar, at: position)
        }

        // These key sequences denote individual Myanmar letters in MyanSan.
        switch scalar.value {
        case 0x103B, 0x103C:
            let base: Unicode.Scalar = scalar == "ျ" ? "စ" : "သ"
            if let index = text.unicodeScalars.lastIndex(of: scalar), index > text.unicodeScalars.startIndex {
                let previous = text.unicodeScalars.index(before: index)
                if text.unicodeScalars[previous] == base {
                    let letter: Unicode.Scalar = scalar == "ျ" ? "ဈ" : "ဩ"
                    text.unicodeScalars.replaceSubrange(previous...index, with: [letter])
                }
            }
        case 0x103A where text.unicodeScalars.suffix(4).elementsEqual("ဩော်".unicodeScalars):
            replaceSuffix(4, with: "ဪ")
        default: break
        }
    }

    // An incomplete digit spelling may turn into a literal digit and a
    // separate syllable. Its marks must still compose on the second base.
    private var hasEditableBase: Bool {
        let scalars = text.unicodeScalars
        guard let first = scalars.first else { return false }
        if first == "၄" || first == "၀" { return scalars.dropFirst().first.map(Self.isBase) == true }
        return Self.isBase(first)
    }

    /// A trailing sign outside the editable run seals the scalars before it.
    /// The virama and prebase vowel can still participate in stacking.
    var canStillChangeTail: Bool {
        if regional != nil { return true }
        guard let last = text.unicodeScalars.last else { return false }
        if text == "၀" || text == "၄" { return true }
        if !hasEditableBase, last != "ေ", last != "္", !Self.isBase(last) { return false }
        if Self.isBase(last) || last == "္" || pendingStackBase != nil { return true }
        return Self.editableMarks.contains(last) || last == "ါ" || last == "ာ"
    }

    private var pendingStackBase: Unicode.Scalar? {
        let tail = text.unicodeScalars.suffix(4)
        guard tail.count == 4, tail.starts(with: "\u{200C}ေ".unicodeScalars),
              tail.last == "္", let base = tail.dropLast().last, Self.isBase(base) else { return nil }
        return base
    }

    private mutating func replaceSuffix(_ count: Int, with replacement: String) {
        text.unicodeScalars.removeLast(count)
        text += replacement
    }

    // Only the marks in the current editable run can replace one another.
    private static let editableMarks = "ျြွှိီဴုူဲံ့ေ်".unicodeScalars

    private static func replacedMarks(for incoming: Unicode.Scalar) -> String.UnicodeScalarView? {
        switch incoming {
        case "ျ", "ြ", "ွ", "ှ": return String(incoming).unicodeScalars
        case "ိ", "ီ", "ဴ": return "ိီဴဲ်".unicodeScalars
        case "ု", "ူ": return "ုူ".unicodeScalars
        case "ဲ", "်": return "ိီဴဲံ်".unicodeScalars
        case "ံ": return "ဲံ်".unicodeScalars
        default: return nil
        }
    }

    private static func movesBefore(_ incoming: Unicode.Scalar, _ previous: Unicode.Scalar) -> Bool {
        switch incoming {
        case "ျ": return "ြွှေိီဴုူဲံ့ါာ".unicodeScalars.contains(previous)
        case "ြ": return "ွှေိီဴုူဲံ့ါာ".unicodeScalars.contains(previous)
        case "ွ": return "ှေိီဴုူဲံ့ါာ".unicodeScalars.contains(previous)
        case "ှ": return "ေိီဴုူဲံ့ါာ်".unicodeScalars.contains(previous)
        case "ိ", "ီ", "ဴ": return "ုူံ့".unicodeScalars.contains(previous)
        case "ု", "ူ": return "ဲံ့".unicodeScalars.contains(previous)
        case "ဲ", "ံ": return previous == "့"
        case "့": return previous == "်"
        case "်": return "ျြွေုူ".unicodeScalars.contains(previous)
        default: return false
        }
    }

    mutating func backspace() {
        guard !text.isEmpty else { return }
        if regional == .mon {
            text = monPrefix + RegionalLanguage.monBackspace(monTail)
            if text == monPrefix { monPrefix = "" }
            return
        }
        signOffset = 0
        text.unicodeScalars.removeLast()
        if !waPrefix.isEmpty, text == waPrefix { waPrefix = "" }
    }
}

enum BurmeseDeletion {
    static func removedSuffix(before: String, after: String) -> String? {
        guard let last = before.last else { return nil }
        let old = before.unicodeScalars, new = after.unicodeScalars
        guard !old.elementsEqual(new) else { return nil }
        let count = old.count - new.count
        if count > 0, count <= last.unicodeScalars.count, old.dropLast(count).elementsEqual(new) {
            return String(old.suffix(count))
        }
        // A bounded proxy window can reveal more preceding text after deletion.
        // Accept only an unambiguous scalar or grapheme deletion at that boundary.
        let candidates = Set([1, last.unicodeScalars.count]).filter { length in
            let prefix = old.dropLast(length)
            return !prefix.isEmpty && new.count > prefix.count && new.suffix(prefix.count).elementsEqual(prefix)
        }
        guard candidates.count == 1, let length = candidates.first else { return nil }
        return String(old.suffix(length))
    }
    static func retainedScalars(before: String, afterHostDelete: String?) -> String? {
        guard let afterHostDelete, let removed = removedSuffix(before: before, after: afterHostDelete),
              removed.unicodeScalars.count > 1,
              let last = removed.unicodeScalars.last,
              (0x1000...0x109F).contains(last.value) || last.value == 0xAA7B || last.value == 0x200C
        else { return nil }
        return String(removed.unicodeScalars.dropLast())
    }
}

struct HostContext: Equatable {
    let document: UUID?
    let before: String?
    let after: String?
    let selection: String?

    // A host edit can change the scalar sequence without changing how Swift
    // compares the strings. Preserve nil for a window the host did not expose.
    static func sameText(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.utf8.elementsEqual(b.utf8)
    }

    func isHostEdit(after prior: Self) -> Bool {
        guard document != nil, document == prior.document, selection?.isEmpty != false,
              self != prior else { return false }
        let previous = (prior.before ?? "") + (prior.selection ?? "") + (prior.after ?? "")
        let current = (before ?? "") + (after ?? "")
        return !previous.utf8.elementsEqual(current.utf8)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.document == rhs.document && sameText(lhs.selection, rhs.selection)
            && sameText(lhs.before, rhs.before) && sameText(lhs.after, rhs.after)
    }
}

@MainActor
protocol BurmeseEditHost {
    var context: HostContext { get }
    var hasText: Bool { get }
    func insert(_ text: String)
    func mark(_ text: String)
    func unmark()
    func deleteBackward()
    func moveCaret(byUTF16 offset: Int)
}

/// Keep one active syllable. A native marked range protects input when the
/// host hides or truncates the text needed to verify an ordinary replacement.
@MainActor
struct BurmeseHostEditor {
    private var pending = BurmeseComposition()
    private(set) var isMarked = false
    private var hostOmitsMark = false
    private var filteredPrebase = false
    private var plainText: String { filteredPrebase ? "ေ" : pending.text }
    // A single base is immediately selectable. Its following marks can reorder in WebKit.
    private var committedPrefix = ""
    private var markedSuffix: String {
        String(pending.text.unicodeScalars.dropFirst(committedPrefix.unicodeScalars.count))
    }
    // Otherwise a shaper can draw the pending ေ in front of the previous
    // consonant. Keep the ZWNJ inside the replaceable mark, never in spelling.
    private var separatesPendingSign: Bool {
        guard let regional = pending.regional, committedPrefix.isEmpty else { return false }
        let leading = regional == .mon ? pending.monTail.unicodeScalars.first == "ေ" : regional.pendingSign(pending.text)
        guard leading else { return false }
        let previous = pending.monPrefix.unicodeScalars.last ?? markBoundary?.unicodeScalars.last
        return previous.map(RegionalLanguage.isLetterOrMark) == true
    }
    private var markedText: String {
        separatesPendingSign ? pending.monPrefix + "\u{200C}" + pending.monTail : markedSuffix
    }
    private var owner: HostContext?
    private var intermediateContexts: [HostContext] = []
    private var plainAnchor: String?
    private var emptyBoundary = false
    private var markBoundary: String?
    private var boundary: String? { markBoundary ?? (emptyBoundary ? "" : nil) }

    /// A host edit can move focus or create a selection before this key
    /// finishes. Callers with another edit to make must check the result.
    @discardableResult
    mutating func finish(in host: BurmeseEditHost) -> Bool {
        defer { self = BurmeseHostEditor() }
        guard isMarked else { return true }
        let context = host.context
        guard owner?.document == context.document else { return true }
        if owns(context), context.selection?.isEmpty != false, excludesMark(context) || separatesPendingSign {
            host.insert(markedSuffix)
        } else {
            host.unmark()
        }
        return sameTarget(afterFinishing: context, at: host.context)
    }

    private func continuesEdit(from original: HostContext, at current: HostContext) -> Bool {
        current.document == original.document && current.selection?.isEmpty != false &&
            sameRightBoundary(original.after, current.after)
    }

    private func sameTarget(afterFinishing original: HostContext, at current: HostContext) -> Bool {
        if original == current { return true }
        guard current.document == original.document, original.selection?.isEmpty != false,
              sameRightBoundary(original.after, current.after) else { return false }
        if let selection = current.selection, !selection.isEmpty {
            // Some hosts hide a selection of the marked range until unmark.
            // Require the exact range in the same surrounding text.
            return isMarked && owns(original) && !hostOmitsMark && HostContext.sameText(selection, markedText)
                && HostContext.sameText((current.before ?? "") + selection, original.before)
        }
        if sameLeftBoundary(original.before, current.before) { return true }
        guard isMarked, owns(original) else { return false }
        let omitted = excludesMark(original)
        let prefix = (omitted ? original.before : markBoundary) ?? ""
        let suffix = markedSuffix
        if sameLeftBoundary(prefix + suffix, current.before) { return true }
        // A length limit can let only the start of a hidden mark through,
        // shifting a bounded left window in the process.
        guard omitted else { return false }
        let scalars = suffix.unicodeScalars
        return scalars.indices.dropFirst().contains { end in
            sameLeftBoundary(prefix + String(scalars[..<end]), current.before)
        }
    }

    private func owns(_ context: HostContext) -> Bool {
        guard let owner else { return false }
        if owner == context { return true }
        guard owner.document == context.document, sameRightBoundary(owner.after, context.after),
              owner.selection?.isEmpty != false, context.selection?.isEmpty != false,
              sameLeftBoundary(owner.before, context.before) else { return false }
        if isMarked { return hostOmitsMark ? excludesMark(context) : endsWith(context.before, markedText) }
        return endsWith(context.before, plainText)
    }

    private func sameLeftBoundary(_ original: String?, _ current: String?) -> Bool {
        if HostContext.sameText(original, current) { return true }
        guard let original, !original.isEmpty, let current, !current.isEmpty else { return false }
        return endsWith(original, current) || endsWith(current, original)
    }

    private func sameRightBoundary(_ original: String?, _ current: String?) -> Bool {
        if HostContext.sameText(original, current) { return true }
        guard let original, !original.isEmpty, let current, !current.isEmpty else { return false }
        return original.utf8.starts(with: current.utf8) || current.utf8.starts(with: original.utf8)
    }

    /// The proxy can report a transient cursor position until UIKit delivers
    /// the edit. A matching notification may wait. A new key must verify the
    /// predicted position before writing anything else.
    private mutating func expectPlain(_ left: String?, at original: HostContext, in host: BurmeseEditHost,
                                      passing intermediate: [HostContext] = []) {
        filteredPrebase = false
        owner = HostContext(document: original.document, before: left, after: original.after, selection: nil)
        let observed = host.context
        intermediateContexts = (intermediate + [observed]).filter {
            $0.document == original.document && $0.selection?.isEmpty != false && !owns($0)
        }
    }

    private func isIntermediate(_ context: HostContext) -> Bool {
        // WebKit trims the far end of a long window when it delivers the
        // notification, even if the synchronous proxy exposed one more letter.
        intermediateContexts.contains {
            context.matchesCaret(in: $0, before: $0.before ?? "", after: $0.after ?? "")
        }
    }

    @discardableResult
    mutating func check(_ context: HostContext, in host: BurmeseEditHost) -> Bool {
        // Some fields strip the ZWNJ from a committed vowel-first placeholder.
        // Only adopt that exact projection at the original, unchanged caret.
        if !isMarked, !filteredPrebase, pending.text == "\u{200C}ေ", let anchor = plainAnchor,
           owner?.document == context.document, context.selection?.isEmpty != false,
           sameRightBoundary(owner?.after, context.after), HostContext.sameText(context.before, anchor + "ေ") {
            filteredPrebase = true
            owner = context
        }
        if isIntermediate(context) { return true }
        intermediateContexts.removeAll()
        if owner != nil, !owns(context) { return finish(in: host) }
        return true
    }

    /// UIKit omits the marked suffix from documentContextBeforeInput. Some
    /// hosts already include it, so compare against the captured boundary.
    func contextForSuggestions(_ raw: HostContext) -> HostContext {
        if isIntermediate(raw), let owner { return owner }
        guard owns(raw) else { return raw }
        let left: String
        if !committedPrefix.isEmpty, raw.before?.isEmpty != false {
            // A sealed prefix can still belong to this syllable after the host
            // stops exposing it. Count it once when suggesting the next mark.
            left = (plainAnchor ?? "") + committedPrefix
        } else {
            guard isMarked, excludesMark(raw) else { return raw }
            left = raw.before ?? ""
        }
        return HostContext(document: raw.document, before: left + (isMarked ? markedText : ""),
                           after: raw.after, selection: raw.selection)
    }

    private func excludesMark(_ context: HostContext) -> Bool {
        guard hostOmitsMark, sameLeftBoundary(markBoundary, context.before) else { return false }
        if HostContext.sameText(markBoundary, context.before) { return true }
        // If the host confirmed a mark, the left context can now include it.
        return !sameLeftBoundary((markBoundary ?? "") + markedText, context.before)
    }

    private func endsWith(_ left: String?, _ suffix: String) -> Bool {
        left?.unicodeScalars.suffix(suffix.unicodeScalars.count).elementsEqual(suffix.unicodeScalars) == true
    }

    /// A single-letter conversion can stage the new base before deleting the
    /// original. Both caret steps cross a standalone letter in either model.
    private mutating func replaceBase(_ next: BurmeseComposition, in host: BurmeseEditHost) {
        let original = host.context
        let left = original.before ?? "", right = original.after ?? ""
        // Staging after the old base makes acceptance observable even when the
        // entire left window is one character and the preceding letter repeats.
        host.insert(next.text)
        if host.context == original, confirmsRejectedInsert(next.text, at: original, in: host) {
            self = Self()
            return
        }
        let staged = host.context
        guard staged != original, endsWith(staged.before, next.text),
              staged.matchesCaret(in: original, before: left + next.text, after: right)
        else { self = Self(); return }
        host.moveCaret(byUTF16: -1)
        let between = host.context
        guard endsWith(between.before, plainText), between.after?.hasPrefix(next.text) == true,
              between.matchesCaret(in: original, before: left, after: next.text + right)
        else { self = Self(); return }
        host.deleteBackward()
        let deleted = host.context
        guard deleted.document == original.document, deleted.selection?.isEmpty != false,
              sameRightBoundary(between.after, deleted.after) else { self = Self(); return }
        host.moveCaret(byUTF16: 1)
        pending = next
        let prefix = String(left.unicodeScalars.dropLast())
        expectPlain(prefix + next.text, at: original, in: host)
    }

    /// When a deletion hides the left window, a reversible one-position move
    /// can expose the surviving scalar or grapheme on the right. Include a
    /// rejected delete among the possibilities. Require a unique observation.
    private func hiddenDeletion(before: String, at caret: HostContext, in host: BurmeseEditHost) -> String? {
        guard let cluster = before.last else { return nil }
        let right = caret.after ?? ""
        host.moveCaret(byUTF16: -1)
        let probe = host.context
        guard probe.document == caret.document, probe.selection?.isEmpty != false,
              let shifted = probe.after, shifted != right else { return nil }
        let counts = (0...cluster.unicodeScalars.count).filter { count in
            let survivor = before.unicodeScalars.dropLast(count)
            let edges = [survivor.last.map(String.init), String(survivor).last.map(String.init)]
            return edges.compactMap { $0 }.contains { edge in
                // Moving left can push the far end out of a bounded window.
                shifted.utf8.starts(with: edge.utf8) && sameRightBoundary(edge + right, shifted)
            }
        }
        // A bounded left window might not have shown the neighbor we
        // crossed. Return over it only if the right side still fits the move.
        if counts.isEmpty {
            let edges = [shifted.unicodeScalars.first.map(String.init), shifted.first.map(String.init)]
            guard edges.compactMap({ $0 }).contains(where: { sameRightBoundary($0 + right, shifted) })
            else { return nil }
        }
        host.moveCaret(byUTF16: 1)
        let restored = host.context
        guard counts.count == 1, let count = counts.first, count > 0,
              restored.document == caret.document, restored.selection?.isEmpty != false,
              HostContext.sameText(restored.after, caret.after) else { return nil }
        return String(before.unicodeScalars.suffix(count))
    }

    func restoreIfInsertRejected(_ original: String, replacement: String, at caret: HostContext,
                                 in host: BurmeseEditHost) -> Bool {
        guard host.context == caret, confirmsRejectedInsert(replacement, at: caret, in: host) else { return false }
        host.insert(original)
        return true
    }

    /// An unchanged proxy read after insertion can mean either rejection or
    /// lag. Move across one neighbor to distinguish those cases before
    /// restoring anything. A bounded, ambiguous observation proves neither.
    private func confirmsRejectedInsert(_ inserted: String, at caret: HostContext, in host: BurmeseEditHost) -> Bool {
        let left = caret.before ?? "", right = caret.after ?? ""
        if !host.hasText { return left.isEmpty && right.isEmpty }
        let forward = !right.isEmpty
        let edge = forward ? right.first : left.last
        guard let edge, let scalar = forward ? edge.unicodeScalars.first : edge.unicodeScalars.last,
              scalar.utf16.count == 1 else { return false }

        host.moveCaret(byUTF16: forward ? 1 : -1)
        let probe = host.context
        guard probe.document == caret.document, probe.selection?.isEmpty != false else { return false }
        let moved = probe != caret && [String(scalar), String(edge)].contains { step in
            let count = step.unicodeScalars.count
            let before = forward ? left + step : String(left.unicodeScalars.dropLast(count))
            let after = forward ? String(right.unicodeScalars.dropFirst(count)) : step + right
            return sameLeftBoundary(before, probe.before ?? "") && sameRightBoundary(after, probe.after ?? "")
        }
        host.moveCaret(byUTF16: forward ? -1 : 1)
        let restored = host.context
        return moved && restored == caret && !sameLeftBoundary(left + inserted, restored.before ?? "")
    }

    /// WebKit can report an entire insertion even after HTML maxlength clipped
    /// it. Reserve the space freed by the retained marks with standalone keys,
    /// insert only the new marks, then put the retained marks back. Moving over
    /// the stand-ins works in both grapheme and UTF-16 caret models.
    private mutating func insertBeforeRetainedMarks(_ addition: String, tail: String, slots: String, removed: String,
                                                    left: String, at insertion: HostContext, in host: BurmeseEditHost) {
        let count = slots.count
        let shared = String(removed.unicodeScalars.dropLast(tail.unicodeScalars.count))
        let prefix = left + shared, right = insertion.after ?? ""
        var intermediate = [insertion]
        let staged = shared + slots
        host.insert(staged)
        if host.context == insertion, confirmsRejectedInsert(staged, at: insertion, in: host) {
            host.insert(removed)
            self = Self()
            return
        }
        guard host.context.matchesCaret(in: insertion, before: prefix + slots, after: right),
              endsWith(host.context.before, slots) else { self = Self(); return }
        let endOfSlots = host.context
        intermediate.append(endOfSlots)
        host.moveCaret(byUTF16: -count)
        let position = host.context
        let moved = position != endOfSlots
        let beforeSlots: String?
        if moved {
            guard position.matchesCaret(in: insertion, before: prefix, after: slots + right),
                  position.after?.hasPrefix(slots) == true else { self = Self(); return }
            intermediate.append(position)
            host.insert(addition)
            let inserted = host.context
            guard continuesEdit(from: position, at: inserted) else { self = Self(); return }
            intermediate.append(inserted)
            beforeSlots = inserted.before
            host.moveCaret(byUTF16: count)
        } else {
            // The host left the caret after our stand-ins. Remove them from
            // that verified position and write the ordered marks together.
            guard !position.matchesCaret(in: insertion, before: prefix, after: slots + right)
            else { self = Self(); return }
            beforeSlots = prefix
        }
        // A clipped addition can change the left prefix. The verified slots
        // and fixed right boundary still identify exactly what to remove.
        for remaining in stride(from: count, through: 1, by: -1) {
            let atSlot = host.context
            intermediate.append(atSlot)
            guard atSlot.document == insertion.document, atSlot.selection?.isEmpty != false,
                  sameRightBoundary(insertion.after, atSlot.after),
                  endsWith(atSlot.before, String(slots.prefix(remaining))) else { self = Self(); return }
            host.deleteBackward()
            let afterDelete = host.context
            let rest = String(slots.prefix(remaining - 1))
            let confirmed = atSlot.before.flatMap { before in
                afterDelete.before.flatMap { BurmeseDeletion.removedSuffix(before: before, after: $0) }
            }
            guard confirmed == slots.first.map(String.init)
                    || beforeSlots.map({ afterDelete.matchesCaret(in: insertion, before: $0 + rest, after: right) }) == true
            else { self = Self(); return }
        }
        let atTail = host.context
        guard atTail.document == insertion.document, atTail.selection?.isEmpty != false,
              sameRightBoundary(insertion.after, atTail.after) else { self = Self(); return }
        intermediate.append(atTail)
        let replacement = moved ? tail : addition + tail
        host.insert(replacement)
        if !moved,
           restoreIfInsertRejected(tail, replacement: replacement, at: atTail, in: host) ||
           restorePartialInsert(replacement, deleted: [tail], left: prefix, at: atTail, in: host) {
            self = Self()
            return
        }
        expectPlain(prefix + addition + tail, at: insertion, in: host, passing: intermediate)
    }

    /// A length-limited field can accept only the beginning of a replacement.
    /// Undo exactly that observed prefix, retaining any neighboring scalars
    /// swallowed by a whole-grapheme delete, then restore the original tail.
    private func restorePartialInsert(_ replacement: String, deleted: [String], left: String,
                                      at insertion: HostContext, in host: BurmeseEditHost) -> Bool {
        let result = host.context
        let right = insertion.after ?? ""
        guard result != insertion, let visible = result.before,
              !result.matchesCaret(in: insertion, before: left + replacement, after: right) else { return false }
        // A bounded window can scroll as the prefix is inserted. Only one
        // proper prefix may account for both sides of the resulting caret.
        let scalars = replacement.unicodeScalars
        var acceptedCount: Int?
        for end in scalars.indices.dropFirst() {
            let prefix = String(scalars[..<end])
            if endsWith(visible, prefix), result.matchesCaret(in: insertion, before: left + prefix, after: right) {
                guard acceptedCount == nil else { return false }
                acceptedCount = prefix.unicodeScalars.count
            }
        }
        guard var remaining = acceptedCount else { return false }
        var before = visible
        var restore = deleted.reversed().joined()
        while remaining > 0 {
            host.deleteBackward()
            let current = host.context
            guard current.document == insertion.document, current.selection?.isEmpty != false,
                  sameRightBoundary(insertion.after, current.after),
                  let after = current.before ?? (!host.hasText ? "" : nil),
                  let removed = BurmeseDeletion.removedSuffix(before: before, after: after)
            else { return true }
            if removed.unicodeScalars.count > remaining {
                restore = String(removed.unicodeScalars.dropLast(remaining)) + restore
            }
            remaining -= removed.unicodeScalars.count
            before = current.before ?? ""
        }
        host.insert(restore)
        return true
    }

    /// The proxy may move a caret by graphemes even when it accepts a scalar
    /// Backspace. Rewrite from the end and account for each observed deletion.
    private mutating func writeFromEnd(_ next: BurmeseComposition, keepMarked: Bool = false, in host: BurmeseEditHost) {
        let original = host.context
        guard let before = original.before, endsWith(before, plainText) else { return }
        let old = plainText.unicodeScalars, new = next.text.unicodeScalars
        let shared = zip(old, new).prefix { $0 == $1 }.count
        var remaining = old.count - shared
        // If the proxy can prove an insertion point immediately before the
        // final mark, this order needs no deletion, even in fields that stop
        // reporting left context after Backspace. A one-step round trip is
        // reversible for both scalar and grapheme cursor movement. UIKit can
        // fail to expose a caret before ေ, Shan ႄ or ံ inside a syllable. At a
        // readable boundary, rewrite those marks from the end.
        if remaining == 1, new.count > old.count, old.last == new.last,
           let last = old.last, (keepMarked || (last != "ေ" && last != "ႄ" && last != "ံ")),
           let cluster = before.last, cluster.unicodeScalars.count > 1 {
            let suffix = String(last)
            let target = String(before.unicodeScalars.dropLast())
            host.moveCaret(byUTF16: -suffix.utf16.count)
            let position = host.context
            if position.document == original.document, position.selection?.isEmpty != false,
               sameLeftBoundary(target, position.before ?? ""),
               position.after?.utf8.starts(with: suffix.utf8) == true,
               sameRightBoundary(suffix + (original.after ?? ""), position.after) {
                let addition = String(new.dropFirst(shared).dropLast())
                host.insert(addition)
                guard continuesEdit(from: position, at: host.context) else { self = Self(); return }
                host.moveCaret(byUTF16: suffix.utf16.count)
                pending = next
                expectPlain(target + addition + suffix, at: original, in: host)
                return
            }
            guard position.document == original.document, position.selection?.isEmpty != false,
                  position.after?.utf8.starts(with: String(cluster).utf8) == true else {
                self = Self(); return
            }
            host.moveCaret(byUTF16: suffix.utf16.count)
            guard owns(host.context) else { self = Self(); return }
        }
        var left = before
        var replacement = String(new.dropFirst(shared))
        var deleted: [String] = []
        var insertionPoint: HostContext?
        var lostLeftWindow = false
        while remaining > 0 {
            host.deleteBackward()
            let read = host.context
            guard read.document == original.document, read.selection?.isEmpty != false,
                  sameRightBoundary(original.after, read.after) else { self = Self(); return }
            let atStart = plainAnchor == "" && left.unicodeScalars.count == 1
            let removed: String
            if let observed = read.before ?? (!host.hasText || atStart && read.after?.isEmpty == false ? "" : nil),
               let suffix = BurmeseDeletion.removedSuffix(before: left, after: observed) {
                removed = suffix
                left = observed
            } else if read.before == nil, let suffix = hiddenDeletion(before: left, at: read, in: host) {
                removed = suffix
                left.unicodeScalars.removeLast(suffix.unicodeScalars.count)
                lostLeftWindow = true
            } else {
                self = Self()
                return
            }
            let count = removed.unicodeScalars.count
            if count > remaining {
                replacement = String(removed.unicodeScalars.dropLast(remaining)) + replacement
            }
            deleted.append(removed)
            insertionPoint = read
            remaining -= count
        }
        pending = next
        filteredPrebase = false
        if (lostLeftWindow || keepMarked) && !replacement.isEmpty {
            // Resume with an owned native range after the confirmed removal.
            // A grapheme delete may also have swallowed a preceding neighbor.
            let owned = min(new.count, replacement.unicodeScalars.count)
            let neighbor = String(replacement.unicodeScalars.dropLast(owned))
            if !neighbor.isEmpty { host.insert(neighbor) }
            let start = host.context
            guard continuesEdit(from: original, at: start) else { self = Self(); return }
            committedPrefix = String(new.dropLast(owned))
            markBoundary = start.before
            host.mark(markedText)
            let marked = host.context
            guard continuesEdit(from: start, at: marked) else { self = Self(); return }
            owner = marked
            hostOmitsMark = HostContext.sameText(marked.before, markBoundary)
            isMarked = true
            return
        }
        let retained = old.dropFirst(shared)
        if let insertionPoint, !retained.isEmpty, new.count > old.count,
           new.suffix(retained.count).elementsEqual(retained),
           let base = old.first, base.properties.generalCategory == .otherLetter, base.utf16.count == 1 {
            let addition = String(new.dropFirst(shared).dropLast(retained.count))
            let slots = String(repeating: String(base), count: retained.count)
            insertBeforeRetainedMarks(addition, tail: String(retained), slots: slots, removed: deleted.reversed().joined(),
                                      left: left, at: insertionPoint, in: host)
            return
        }
        if !replacement.isEmpty {
            host.insert(replacement)
            if let insertionPoint, restoreIfInsertRejected(deleted.reversed().joined(), replacement: replacement,
                                                          at: insertionPoint, in: host) {
                self = Self()
                return
            }
            if let insertionPoint, restorePartialInsert(replacement, deleted: deleted, left: left,
                                                       at: insertionPoint, in: host) {
                self = Self()
                return
            }
        }
        expectPlain(left + replacement, at: original, in: host)
        // A proxy can deliver an intermediate window until the next key. The
        // next ownership check verifies this prediction before any more edits.
    }

    func mayComposeDigit(_ key: String) -> Bool {
        key == "၀" || key == "၄" || (pending.text == "ဝ" && BurmeseComposition.isDigit(key))
    }

    mutating func type(_ key: String, correctingAA: Bool = false, mayReviseWa: Bool = false,
                       regional layout: RegionalLanguage? = nil,
                       in host: BurmeseEditHost) {
        let regional = layout?.composer
        intermediateContexts.removeAll()
        guard check(host.context, in: host) else { return }
        let digit = BurmeseComposition.isDigit(key)
        if digit {
            let left = contextForSuggestions(host.context)
            guard left.selection?.isEmpty != false, let before = left.before ?? (!host.hasText ? "" : nil),
                  pending.acceptsDigit(key, after: before) else {
                guard finish(in: host) else { return }
                host.insert(key)
                return
            }
        }
        if !pending.isEmpty, pending.regional != regional {
            guard finish(in: host) else { return }
        }
        if pending.startsNewSegment(key) {
            if mayReviseWa, key == "ဝ", pending.canKeepForWa {
                var next = pending
                next.beginWa()
                apply(next, for: key, correctingAA: correctingAA, in: host)
                return
            }
            guard finish(in: host) else { return }
        }
        var next = pending
        if pending.isEmpty, key == "ဝ" || key == "ဉ" ||
           (correctingAA && key.unicodeScalars.first.map(BurmeseComposition.isBase) == false) {
            next = Self.newSegment(at: host.context)
        }
        next.regional = regional
        next.append(key, correctingAA: correctingAA)
        apply(next, for: key, correctingAA: correctingAA, in: host)
        // A completed number must stay numeric even after deleting its last digit.
        if digit, next.isCompletedNumber { finish(in: host) }
    }

    private static func newSegment(at context: HostContext) -> BurmeseComposition {
        BurmeseComposition(precedingText: context.selection?.isEmpty == false ? "" : context.before ?? "")
    }

    func segmentBeforeTap(_ key: String, at context: HostContext) -> BurmeseComposition {
        let continues = !pending.startsNewSegment(key) || (key == "ဝ" && pending.canKeepForWa)
        return owns(context) && !pending.isEmpty && continues ? pending : Self.newSegment(at: context)
    }

    /// Apply the alternate to the composition as it stood before the first tap.
    /// A key can add multiple scalars or reorder earlier marks, so a Backspace
    /// cannot reliably undo that key.
    mutating func reviseTap(_ key: String, following previous: BurmeseComposition,
                            correctingAA: Bool = false, in host: BurmeseEditHost) -> Bool {
        let context = host.context
        guard owns(context), context.selection?.isEmpty != false,
              isMarked || endsWith(context.before, plainText) && plainAnchor != nil else { return false }
        // A failed or filtered first tap must never duplicate the old syllable.
        if key == "ွ", previous.startsNewSegment("ဝ"),
           pending.text.unicodeScalars.last == "ဝ", pending.text != previous.text + "ဝ" { return false }
        if previous.startsNewSegment(key) {
            apply(previous, for: key, correctingAA: correctingAA, in: host)
            guard pending.text == previous.text, owns(host.context) else { return true }
            type(key, correctingAA: correctingAA, in: host)
        } else {
            var next = previous
            next.append(key, correctingAA: correctingAA)
            apply(next, for: key, correctingAA: correctingAA, in: host)
        }
        if !BurmeseComposition.canCompose(key) { finish(in: host) }
        return true
    }

    private mutating func apply(_ composition: BurmeseComposition, for key: String,
                                correctingAA: Bool, in host: BurmeseEditHost) {
        let context = host.context
        guard context.document != nil else { host.insert(key); return }
        var next = composition
        if isMarked, !next.text.unicodeScalars.starts(with: committedPrefix.unicodeScalars) {
            // A compound can replace the base itself. Finish the mark before editing that base.
            let active = pending
            let anchor = plainAnchor
            guard finish(in: host) else { return }
            guard endsWith(host.context.before, active.text) else { host.insert(key); return }
            pending = active
            plainAnchor = anchor
            writeFromEnd(next, keepMarked: true, in: host)
            return
        }
        if !isMarked, !committedPrefix.isEmpty, committedPrefix == pending.text,
           next.text.unicodeScalars.starts(with: committedPrefix.unicodeScalars) {
            markBoundary = context.before
            isMarked = true
        }
        if !isMarked, plainAnchor != nil, context.selection?.isEmpty != false, endsWith(context.before, plainText) {
            guard next.text != pending.text else { return }
            let visibleAnchor = String((context.before ?? "").unicodeScalars.dropLast(plainText.unicodeScalars.count))
            let readable = sameLeftBoundary(plainAnchor, visibleAnchor)
            // In a one-letter window deletion can reveal an identical neighbor.
            // Stage the replacement there. At a readable boundary, remove the
            // owned letter first so the substitution fits a full web field.
            if !readable, pending.isSingleBase, next.isSingleBase,
               context.before?.last?.unicodeScalars.count == 1 {
                replaceBase(next, in: host)
                return
            }
            if readable || !next.text.unicodeScalars.starts(with: pending.text.unicodeScalars) {
                writeFromEnd(next, keepMarked: !readable, in: host)
                return
            }
            // The window contains only the committed syllable. Keep the new
            // editable suffix native in case the next key needs to reorder it.
            committedPrefix = pending.text
            markBoundary = context.before
            isMarked = true
        }
        if !isMarked && !pending.isEmpty {
            // The proxy lost its anchor. This tap can only own a new range.
            finish(in: host)
            next = Self.newSegment(at: host.context)
            next.regional = composition.regional
            next.append(key, correctingAA: correctingAA)
        }
        if pending.isEmpty {
            markBoundary = context.before
            emptyBoundary = context.before == nil && (!host.hasText || context.selection?.isEmpty == false)
        }
        if isMarked, excludesMark(context) { markBoundary = context.before }
        pending = next
        isMarked = true
        // A bounded window can look identical before and after a repeated
        // syllable is confirmed. Replace the previous mark in one host edit
        // while we still know which range is active.
        if hostOmitsMark, !separatesPendingSign, committedPrefix.isEmpty, let anchor = markBoundary,
           !anchor.isEmpty, endsWith(anchor + markedText, anchor) {
            host.insert(markedText)
            plainAnchor = anchor
            isMarked = false
            expectPlain(anchor + pending.text, at: context, in: host)
            return
        }
        host.mark(markedText)
        let updated = host.context
        guard continuesEdit(from: context, at: updated) else { self = Self(); return }
        hostOmitsMark = HostContext.sameText(updated.before, markBoundary)
        if !pending.canStillChangeTail {
            let confirmed = markedText
            plainAnchor = plainAnchor ?? boundary
            host.unmark()
            isMarked = false
            committedPrefix = pending.text
            let left = hostOmitsMark ? updated.before.map { $0 + confirmed } : updated.before
            expectPlain(left, at: context, in: host)
            return
        }
        if owner != nil {
            owner = updated
            return
        }
        // Keep replaceable digits native. In Mon a leading virama belongs
        // to a stack on committed text. Also keep the mark if we cannot
        // verify both the syllable and a preceding neighbor. A grapheme
        // delete there can swallow the upper consonant or the neighbor.
        let protectMon = next.regional == .mon &&
            (next.isBareMonBase || next.text.unicodeScalars.first == "္" ||
                boundary?.isEmpty != false || hostOmitsMark)
        if next.text == "၄" || next.text == "၀" || protectMon || separatesPendingSign {
            owner = updated
            return
        }
        // Finish a readable native mark within this key event. A later host
        // selection or Backspace must operate on ordinary selectable text.
        if let boundary {
            let full = boundary + next.text
            let exposesRange = updated.before?.unicodeScalars.elementsEqual(full.unicodeScalars) == true
            let separateBoundary = boundary.isEmpty || full.count > 1
            // A single visible grapheme that absorbs the joiner cannot establish
            // a left boundary for replacement. Keep that provisional range.
            guard (hostOmitsMark || (exposesRange && separateBoundary)) && (key != "ေ" || separateBoundary) else {
                owner = updated
                return
            }
            host.unmark()
            plainAnchor = boundary
            isMarked = false
            // The proxy can report its old window until the next key event.
            // Verify the predicted caret against the next live context.
            expectPlain(full, at: context, in: host)
            return
        }
        owner = updated
    }

    mutating func backspace(in host: BurmeseEditHost) {
        let raw = host.context
        let owned = owns(raw)
        var next = pending
        next.backspace()
        // Mon can remove a stack or a consonant before ေ. Only rewrite a
        // verified owned range. Never try to adopt an earlier host syllable.
        let monRewrite = pending.regional == .mon &&
            !next.text.unicodeScalars.elementsEqual(pending.text.unicodeScalars.dropLast())
        if monRewrite, owned, !isMarked, plainAnchor != nil,
           raw.selection?.isEmpty != false, endsWith(raw.before, plainText) {
            let restoresVowel = next.monTail.unicodeScalars.first == "ေ"
            writeFromEnd(next, keepMarked: restoresVowel, in: host)
            if pending.isEmpty { self = Self() }
            return
        }
        // WebKit excludes the active mark from its surrounding text. An
        // ordinary delete followed by a repair can then insert the base twice.
        if isMarked, owned, raw.selection?.isEmpty != false,
           excludesMark(raw) || ((pending.regional == .mon || separatesPendingSign) &&
                next.text.unicodeScalars.starts(with: committedPrefix.unicodeScalars)) {
            pending = next
            host.mark(markedText)
            var updated = host.context
            guard continuesEdit(from: raw, at: updated) else { self = Self(); return }
            if markedText.isEmpty {
                host.unmark()
                updated = host.context
                guard continuesEdit(from: raw, at: updated) else { self = Self(); return }
                isMarked = false
                committedPrefix = ""
                if pending.isEmpty { self = BurmeseHostEditor(); return }
            }
            owner = updated
            return
        }
        // Leave real selections and edits outside the owned mark to the host.
        if isMarked, owner?.document == raw.document { host.unmark() }
        let active = pending
        let omitsMark = hostOmitsMark
        let expectedAnchor = plainAnchor ?? boundary
        let before = host.context
        let canDelete = sameTarget(afterFinishing: raw, at: before)
        self = BurmeseHostEditor()
        guard canDelete else { return }
        host.deleteBackward()
        let after = host.context
        guard before.document != nil, before.document == after.document, HostContext.sameText(before.after, after.after),
              before.selection?.isEmpty != false, after.selection?.isEmpty != false,
              let previous = before.before else { return }
        let ownsSuffix = owned && !active.isEmpty && expectedAnchor != nil && endsWith(previous, active.text)
        let deletedAtStart = ownsSuffix && expectedAnchor == "" && after.after?.isEmpty == false
        let left = after.before ?? (!host.hasText || deletedAtStart ? "" : nil)
        if ownsSuffix, let left, let removed = BurmeseDeletion.removedSuffix(before: previous, after: left) {
            // A joiner can make the preceding space or Latin letter part of
            // the same grapheme. Preserve that neighbor on a verified delete.
            let retained = removed.unicodeScalars.dropLast()
            if !retained.isEmpty { host.insert(String(retained)) }
        } else if let restore = BurmeseDeletion.retainedScalars(before: previous, afterHostDelete: left) {
            host.insert(restore)
        }
        // Continue composing only the surviving part of our own segment.
        // Pasted text, selections and moved carets are never adopted.
        guard ownsSuffix, let anchor = expectedAnchor else { return }
        let final = host.context
        guard !next.isEmpty, continuesEdit(from: before, at: final),
              endsWith(final.before, next.text) else { return }
        pending = next
        hostOmitsMark = omitsMark
        plainAnchor = anchor
        owner = final
    }
}
