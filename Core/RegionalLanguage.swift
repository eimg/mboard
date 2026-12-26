import Foundation

/// The enabled layouts and the last keyboard used for typing are separate choices.
enum TypingLayout: Equatable {
    case burmese, english, regional(RegionalLanguage)

    static let primary: [Self] = [.burmese, .english]
    static let all = primary + RegionalLanguage.allCases.map(Self.regional)

    var language: Language { self == .english ? .english : .burmese }
    var extra: RegionalLanguage? {
        if case .regional(let value) = self { return value }
        return nil
    }
    var supportsPali: Bool { language == .burmese && extra?.composer == nil }
    var code: String { extra?.rawValue ?? language.rawValue }
    var title: String { extra?.title ?? language.title }
    var name: String { extra?.name ?? (self == .english ? "English" : "Burmese") }
    var preference: String { extra?.preference ?? (self == .english ? "English" : "ဗမာ (မြန်မာ)") }

    static func saved(in enabled: [Self], defaults: UserDefaults = .standard) -> Self {
        let english = defaults.string(forKey: "language") == Language.english.rawValue
        let code = english ? Language.english.rawValue : defaults.string(forKey: "regionalKeyboard") ?? Language.burmese.rawValue
        if let layout = enabled.first(where: { $0.code == code }) { return layout }
        // The enabled list follows switch order, with Burmese first when available.
        let fallback = enabled.first ?? .burmese
        fallback.save(defaults: defaults)
        return fallback
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: "language")
        defaults.set(extra?.rawValue, forKey: "regionalKeyboard")
    }
}

/// Opt-in Myanmar-script keyboards. Burmese still owns the default layout.
enum RegionalLanguage: String, CaseIterable, Sendable {
    case shan = "shn", mon = "mnw", karen = "ksw"
    case easternPwo = "kjp", westernPwo = "pwo", taAng = "taAng", paO = "paO"

    // A nil composer selects the shared Burmese editing rules.
    var composer: RegionalLanguage? { self == .taAng || self == .paO ? nil : self }
    var hasDictionary: Bool { self == .shan || self == .mon || self == .karen }
    var fourRows: Bool { self == .easternPwo || composer == nil }

    var title: String {
        switch self {
        case .shan: return "တႆး"
        case .mon: return "မန်"
        case .karen: return "ကညီ"
        case .easternPwo: return "အရှေ့ပိုး"
        case .westernPwo: return "အနောက်ပိုး"
        case .taAng: return "ဟံမ်းတအာင်း"
        case .paO: return "ပအိုဝ်ႏ"
        }
    }

    var name: String {
        switch self {
        case .shan: return "Shan"
        case .mon: return "Mon"
        case .karen: return "S’gaw Karen"
        case .easternPwo: return "Eastern Pwo Karen"
        case .westernPwo: return "Western Pwo Karen"
        case .taAng: return "Ta’ang"
        case .paO: return "Pa’O"
        }
    }

    var preference: String {
        switch self {
        case .shan: return "ရှမ်း · တႆး"
        case .mon: return "မွန် · မန်"
        case .karen: return "စကောကရင် · ကညီ"
        case .easternPwo: return "အရှေ့ပိုးကရင် · ဖၠုံ"
        case .westernPwo: return "အနောက်ပိုးကရင် · ဖျိၩ့"
        case .taAng: return "တအာင်း"
        case .paO: return "ပအိုဝ်ႏ"
        }
    }

    private struct Map {
        let base: [String]
        let shift: [String]
        let extra: [String: String]
    }

    func rows(shift: Bool, numberRow: Bool, paliSanskrit: Bool = false) -> [[LetterKey]] {
        let map: Map
        switch self {
        case .taAng, .paO:
            return KeyboardLayout.myanmarRows(shift: shift, numberRow: numberRow, paliSanskrit: paliSanskrit, regional: self)
        case .shan:
            map = Map(base: [
                "ၸ တ ၼ မ ဢ ပ ၵ င ဝ ႁ",
                "ေ ႄ ိ ် ွ ႉ ႇ ု ူ ႈ",
                "ၽ ထ ၶ လ ယ ၺ ၢ"
            ], shift: [
                "ꩡ ၻ ꧣ ႞ ြ ၿ ၷ ရ သ ႀ",
                "ဵ ႅ ီ ႂ် ႂ ့ ႆ ံ ႊ း",
                "ꧤ ꩪ ꧠ ꩮ ျ ၾ ႃ"
            ], extra: [
                "ၸ": "ၹ",
                "ၺ": "႟",
                "်": "င် တ် ၼ် ပ် မ် ၵ်",
                "ိ": "ိူ",
                "ု": "ုင်",
                "ၢ": "ၢင် ၢႆ",
                "ႄ": "ႄႇ"
            ])
        case .mon:
            map = Map(base: [
                "ဆ တ န မ အ ပ က ၚ သ စ ဟ",
                "ေ ျ ိ ် ါ ဴ ြ ု ူ း ဍ",
                "ဖ ထ ခ လ ဘ ည ာ ယ"
            ], shift: [
                "ၛ ဝ ဣ ၟ ဳ ၠ ဥ ၝ ဿ ဏ ဨ",
                "ဗ ှ ီ ္ ွ ံ ဲ ဒ ဓ ဂ ဵ",
                "ဇ ဌ ဃ ဠ ၜ ဉ ၞ ဋ"
            ], extra: [
                "တ": "တ္တ တ္ထ",
                "အ": "ဤ ဧ ဩ ဪ",
                "ပ": "ပ္ပ",
                "က": "ဦ က္က က္ခ",
                "ၚ": "င ၚ် ၚ်္",
                "စ": "ဈ",
                "ေ": "ော ေါ ေဲ",
                "ိ": "ို",
                "်": "က် ၚ် န် မ် တ် ပ် ္ၚ ္တ ္က",
                "း": "့",
                "ု": "ုံ",
                "ဖ": "င",
                "ခ": "ၚ် ၚ်္"
            ])
        case .karen:
            map = Map(base: [
                "ပ န ယ မ က ါ ၢ ီ လဲၣ် ဧါ",
                "တ ခ ဆ လ ိ ု ူ ဲ မ့ၢ် လီၤ",
                "အ ဂ ၢ် ၣ် ၤ း စ"
            ], shift: [
                "ဒ် ဃ င ၡ ည ဒ ဖ မ် မး ်",
                "ဟ ရ ဧ ာ် ံ ့ ျ ှ ၣ ာ",
                "ဘ သ ထ ဝ ၠ ွ ြ"
            ], extra: [
                "တ": "တၢ်",
                "ပ": "ပှၤ",
                "က": "ကညီ",
                "အ": "အိၣ်",
                "လ": "လၢ",
                "န": "န့ၣ်",
                "မ": "မ့ၢ်",
                "ၢ": "ၢ်",
                "ဂ": "ဂ့ၤ",
                "စ": "စံး",
                "ခ": "ခါ"
            ])
        // Eastern Pwo Karen Unicode Team positions adapted to ten columns. See PwoKeyboards.txt.
        case .easternPwo:
            map = Map(base: [
                "ဍ ဝ ဏ ရ ၜ ဟ ္ ႋ ၯ ၰ",
                "ဆ တ န မ အ ပ က င သ စ",
                "ေ ျ ိ ် ါ ့ ြ ု ူ း",
                "ဖ ထ ခ လ ဘ ည ာ ယ"
            ], shift: [
                "ဎ ဠ ဋ ရ ္ၜ ဟ ္တ ႋ ၮ ၰ",
                "ဈ တ ၞ ၟ အ ါဲ ဥ ၚ ဴ စ",
                "ဗ ှ ီ ္ ွ ံ ဲ ဒ ဓ ဂ",
                "ဇ ဌ ဃ ၠ ယှ ဉ ာ ယ"
            ], extra: [
                "္": "္က ္ၚ ္စ ္ဍ",
                "ေ": "ော ေါ ေဲ",
                "ိ": "ို",
                "ု": "ုံ"
            ])
        // Western Pwo keeps the mobile consonant rows and puts compound tones on holds.
        case .westernPwo:
            map = Map(base: [
                "ဆ တ န မ အ ပ က င ၥ စ",
                "ၪ ၩ ီ ၫ ါ ့ ဲ ု ဒ ၧ",
                "ဖ ထ ခ လ ဘ ယ ၭ"
            ], shift: [
                "ၡ ဝ န မ အ ပ က ဧ ဟ ဏ",
                "ျ ှ ိ ၠ ွ ံ ြ ူ ဂ း",
                "ဇ ၦ ဎ ၨ ၬ ရ ည"
            ], extra: [
                "ၪ": "ၪ့",
                "ၩ": "ၩ့",
                "ၫ": "ၫ့"
            ])
        }
        return rows(map, shift: shift, numberRow: numberRow)
    }

    // Mon Anonta 1.0.5 (see RegionalWords-LICENSE).
    static func monRa() -> LetterKey {
        // Show ၊ first in Anonta's strip while keeping ။ on a short hold.
        var ra = LetterKey("ရ", alternatives: ["။", "၎", "ၐ", "ၑ", "ဎ", "ဩ", "၊"])
        ra.singleRowHold = true
        ra.leadingHoldChoices = 1
        return ra
    }

    var digits: String { self == .shan ? "႑႒႓႔႕႖႗႘႙႐" : "၁၂၃၄၅၆၇၈၉၀" }

    private func rows(_ map: Map, shift: Bool, numberRow: Bool) -> [[LetterKey]] {
        let numbers = digits.map(String.init)
        // Spaces followed by combining signs are part of the same Swift Character.
        func split(_ row: String) -> [String] {
            row.unicodeScalars.split(separator: " ").map(String.init)
        }
        return map.base.enumerated().map { row, line in
            let upper = split(map.shift[row])
            return split(line).enumerated().map { col, key in
                let alternate = upper[col]
                if shift { return LetterKey(alternate) }
                var choices = key == alternate ? [] : [alternate]
                choices += map.extra[key].map(split) ?? []
                if row == 0 && !numberRow && col < numbers.count { choices.append(numbers[col]) }
                var letter = LetterKey(key, alternatives: choices)
                letter.singleRowHold = row == 0
                return letter
            }
        }
    }

    static func isBase(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1000...0x102A, 0x103F, 0x1050...0x1051, 0x105A...0x105D, 0x1061, 0x1065...0x1066, 0x106E...0x1070,
             0x1075...0x1081,
             0xA9E0...0xA9E4, 0xAA60...0xAA6F: return true
        default: return false
        }
    }

    static func isLetterOrMark(_ scalar: Unicode.Scalar) -> Bool {
        isBase(scalar) || (0x102B...0x103E).contains(scalar.value) ||
            (0x105E...0x106D).contains(scalar.value) || (0x1082...0x108B).contains(scalar.value)
    }

    // Keep a pretyped vowel with its base, including a stack typed after it.
    // All other combinations preserve literal language-specific mark sequences.
    private var prebase: String.UnicodeScalarView { (self == .shan ? "ေႄ" : "ေ").unicodeScalars }

    // ော, ေါ and ေဲ each travel as a unit, whether tapped or picked from a hold.
    private func vowelLength(_ text: String.UnicodeScalarView) -> Int {
        guard let last = text.last else { return 0 }
        if prebase.contains(last) { return 1 }
        if self == .easternPwo || self == .mon,
           "ာါဲ".unicodeScalars.contains(last), text.dropLast().last == "ေ" { return 2 }
        return 0
    }

    // A tone, asat or virama can extend text committed by a suggestion or host.
    // Only an explicitly pretyped vowel or medial ra belongs on the next base.
    private func waitsForBase(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, first == "ြ" || prebase.contains(first) else { return false }
        return !text.unicodeScalars.contains(where: Self.isBase)
    }

    // Only these marks can start a new syllable in the middle of a run.
    // Keep ြ after a vowel available for the existing က + ော + ြ shortcut.
    private func leadingSign(_ first: Unicode.Scalar) -> Bool {
        switch self {
        case .shan: return first == "ေ" || first == "ႄ" || first == "ြ"
        case .easternPwo: return first == "ေ" || first == "ြ"
        case .karen, .westernPwo: return first == "ြ"
        case .mon, .taAng, .paO: return false // These use separate composition rules.
        }
    }

    private static func isMedial(_ c: Unicode.Scalar) -> Bool {
        "ျြွှၞၟၠႂ".unicodeScalars.contains(c)
    }

    // While both readings are possible, display the consonant-first spelling.
    // Remember where the sign began so an intervening medial can travel with
    // the vowel. Offset zero means there is no ambiguous suffix.
    func signOffset(_ previous: Int, in text: String, for key: String) -> Int {
        guard self == .shan || self == .karen, let first = key.unicodeScalars.first,
              let last = text.unicodeScalars.last else { return 0 }
        if previous > 0, Self.isMedial(first) { return previous }
        guard leadingSign(first) else { return 0 }
        if text.unicodeScalars.count == 1, Self.isBase(last) { return 1 }
        if self == .shan, prebase.contains(first), Self.isMedial(last),
           text.unicodeScalars.contains(where: Self.isBase) { return text.unicodeScalars.count }
        return 0
    }

    func pendingSign(_ text: String) -> Bool {
        text.unicodeScalars.first.map(leadingSign) == true && waitsForBase(text)
    }

    func boundary(_ text: String, _ key: String) -> Bool {
        let scalars = text.unicodeScalars
        guard !scalars.isEmpty else { return false }
        if scalars.count >= 64 { return true }
        // Start a new vowel after a completed syllable, including a medial
        // or stack. Keep a bare base for disambiguation and an open virama
        // for its lower consonant. Detached medials stay on committed text.
        if self == .mon, key.unicodeScalars.first == "ေ" {
            return scalars.contains("ေ") || scalars.last.map(Self.monFinal) == true ||
                (scalars.count > 1 && scalars.last != "္" && scalars.contains(where: Self.isBase))
        }
        guard let first = key.unicodeScalars.first else { return false }
        if leadingSign(first), let last = scalars.last {
            guard !waitsForBase(text), last != "္" else { return false }
            if first == "ြ", vowelLength(scalars) > 0 { return false }
            // A vowel, tone or final closes the preceding syllable. A bare
            // base, medial or stack can still take a consonant-first sign.
            return !Self.isBase(last) && !Self.isMedial(last)
        }
        guard Self.isBase(first) else { return false }
        if scalars.dropLast(vowelLength(scalars)).last == "္" { return false }
        return !waitsForBase(text)
    }

    static func monFinal(_ c: Unicode.Scalar) -> Bool {
        (0x102B...0x1038).contains(c.value) || c == "်"
    }

    // Anonta ordering, scoped to the owned syllable. The dictionary contains
    // both orders of tall AA with ဲ and ံ, and both ဥ္ and ဉ္, so keep those literal.
    private static func monOrdered(_ mark: Unicode.Scalar, in text: String, vowel: Int) -> String? {
        let scalars = text.unicodeScalars
        guard let last = scalars.last else { return nil }
        if last == "ဥ" {
            if mark == "ီ" { return String(scalars.dropLast()) + "ဦ" }
            if mark == "်" || mark == "ာ" { return String(scalars.dropLast()) + "ဉ" + String(mark) }
        }
        var offset = 0
        if "ျြွှ".unicodeScalars.contains(mark) {
            offset = vowel
            let before = scalars.dropLast(vowel)
            if mark == "ှ", before.last == "်",
               let base = before.dropLast().last, isBase(base) || base == "ာ" {
                offset += 1
            } else {
                if mark != "ှ" && before.last == "ှ" { offset += 1 }
                if (mark == "ျ" || mark == "ြ") && scalars.dropLast(offset).last == "ွ" { offset += 1 }
            }
        } else if mark == "်" && (last == "ေ" || scalars.dropLast(vowel).last == "ၚ") {
            offset = vowel
        } else if ("ဲံ".unicodeScalars.contains(last) && "ာုူိီဳဵ".unicodeScalars.contains(mark))
                    || ("ုူ".unicodeScalars.contains(last) && "ိီဳဵ".unicodeScalars.contains(mark))
                    || (last == "ံ" && mark == "ဲ") || (last == "း" && mark == "ဴ") {
            offset = 1
        }
        guard offset > 0 else { return nil }
        var result = text
        let index = scalars.index(scalars.endIndex, offsetBy: -offset)
        result.unicodeScalars.insert(mark, at: index)
        return result
    }

    static func monBackspace(_ text: String) -> String {
        let scalars = text.unicodeScalars
        let prefix = scalars.dropLast()
        if scalars.last == "ေ", let previous = prefix.last,
           isBase(previous) || "ျြွှၞၟၠ".unicodeScalars.contains(previous) {
            return String(prefix.dropLast()) + "ေ"
        }
        if prefix.last == "္", let last = scalars.last, isBase(last) { return String(prefix.dropLast()) }
        return String(prefix)
    }

    func append(_ key: String, to text: String, signOffset: Int = 0) -> String {
        var result = text
        if signOffset > 0, let base = key.unicodeScalars.first, Self.isBase(base) {
            let index = result.unicodeScalars.index(result.unicodeScalars.startIndex, offsetBy: signOffset)
            result.unicodeScalars.insert(base, at: index)
            return append(String(key.unicodeScalars.dropFirst()), to: result)
        }
        for scalar in key.unicodeScalars {
            let base = Self.isBase(scalar)
            let medial = Self.isMedial(scalar)
            let length = vowelLength(result.unicodeScalars)
            // Keep a pretyped vowel at the front until a base arrives. Otherwise
            // a medial such as ၠ hides it from waitsForBase. Replay the marks
            // on the new base in the same order as consonant-first input.
            let pendingVowel = result.unicodeScalars.first.map(prebase.contains) == true
            if pendingVowel && medial {
                result.unicodeScalars.append(scalar)
            } else if pendingVowel && base && waitsForBase(result) {
                result = append(result, to: String(scalar))
            } else if self == .mon, let ordered = Self.monOrdered(scalar, in: result, vowel: length) {
                result = ordered
            } else if base && waitsForBase(result) {
                result = String(scalar) + result
            } else if length > 0,
                      medial || scalar == "္" || (base && result.unicodeScalars.dropLast(length).last == "္") {
                let start = result.unicodeScalars.index(result.endIndex, offsetBy: -length)
                result.unicodeScalars.insert(scalar, at: start)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
