import CoreGraphics
import XCTest
@testable import MBoardCore

final class CoreTests: XCTestCase {
    func testRegionalPwoInventoryAndHolds() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("android/app/src/test/resources/Pwo.tsv")
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            let fields = line.split(separator: "\t")
            let language = try XCTUnwrap(RegionalLanguage(rawValue: String(fields[0])))
            let required = Set(fields[1].unicodeScalars)
            XCTAssertFalse(language.hasDictionary)
            XCTAssertTrue(required.allSatisfy(RegionalLanguage.isLetterOrMark))
            for numbers in [false, true] {
                let rows = language.rows(shift: false, numberRow: numbers)
                XCTAssertEqual(rows.map(\.count), language == .easternPwo ? [10, 10, 10, 8] : [10, 10, 7])
                let keys = rows.flatMap { $0 }
                let outputs = keys.flatMap { [$0.text] + $0.alternatives }
                for scalar in required { XCTAssertTrue(outputs.contains(String(scalar)), String(scalar)) }
                for (key, digit) in zip(rows[0], language.digits) {
                    XCTAssertEqual(key.alternatives.last == String(digit), !numbers)
                }
                let shifted = language.rows(shift: true, numberRow: numbers).flatMap { $0 }
                for (key, upper) in zip(keys, shifted) where key.text != upper.text {
                    XCTAssertEqual(key.alternatives.first, upper.text)
                }
                if language == .westernPwo {
                    XCTAssertEqual(keys.first { $0.text == "ထ" }?.alternatives.first, "ၦ")
                    XCTAssertEqual(keys.first { $0.text == "ၪ" }?.alternatives, ["ျ", "ၪ့"])
                }
            }
        }
    }

    func testRegionalMonDirectKeysAndStacks() {
        for numbers in [false, true] {
            let rows = RegionalLanguage.mon.rows(shift: false, numberRow: numbers)
            XCTAssertEqual(rows.map { $0.map(\.text).joined(separator: " ") }, [
                "ဆ တ န မ အ ပ က ၚ သ စ ဟ", "ေ ျ ိ ် ါ ဴ ြ ု ူ း ဍ", "ဖ ထ ခ လ ဘ ည ာ ယ"
            ])
            let upper = RegionalLanguage.mon.rows(shift: true, numberRow: numbers)
            XCTAssertEqual(upper.map { $0.map(\.text).joined(separator: " ") }, [
                "ၛ ဝ ဣ ၟ ဳ ၠ ဥ ၝ ဿ ဏ ဨ", "ဗ ှ ီ ္ ွ ံ ဲ ဒ ဓ ဂ ဵ", "ဇ ဌ ဃ ဠ ၜ ဉ ၞ ဋ"
            ])
            let ra = RegionalLanguage.monRa()
            XCTAssertEqual(ra.text, "ရ")
            XCTAssertTrue(ra.singleRowHold)
            let choices = ra.alternatives
            let leading = ra.leadingHoldChoices
            XCTAssertEqual(choices.first, "။")
            XCTAssertEqual(Array(choices.suffix(leading) + choices.dropLast(leading)),
                           ["၊", "။", "၎", "ၐ", "ၑ", "ဎ", "ဩ"])
            XCTAssertEqual(rows[0][7].alternatives, ["ၝ", "င", "ၚ်", "ၚ်္"] + (numbers ? [] : ["၈"]))
            XCTAssertEqual(rows[0][10].alternatives, ["ဨ"])
            XCTAssertEqual(rows[1][3].alternatives.first, "္")
            XCTAssertTrue(["္ၚ", "္တ", "္က"].allSatisfy(rows[1][3].alternatives.contains))
        }
    }

    func testRegionalShanSlideChoicesPreserveShortHoldsAndDigits() throws {
        for numbers in [false, true] {
            let keys = RegionalLanguage.shan.rows(shift: false, numberRow: numbers).flatMap { $0 }
            let ca = try XCTUnwrap(keys.first { $0.text == "ၸ" })
            let nya = try XCTUnwrap(keys.first { $0.text == "ၺ" })
            XCTAssertEqual(ca.alternatives, numbers ? ["ꩡ", "ၹ"] : ["ꩡ", "ၹ", "႑"])
            XCTAssertEqual(nya.alternatives, ["ၾ", "႟"])
            XCTAssertEqual(ca.alternatives[ca.defaultIndex], "ꩡ")
            XCTAssertEqual(nya.alternatives[nya.defaultIndex], "ၾ")
        }
        let period = KeyboardLayout.burmesePeriod(regional: .shan)
        XCTAssertEqual(period.alternatives[period.defaultIndex], ".")
        XCTAssertEqual(period.alternatives, ["ꧦ"] + KeyboardLayout.burmesePeriod().alternatives)
        for language in [RegionalLanguage.mon, .karen] {
            XCTAssertFalse(KeyboardLayout.burmesePeriod(regional: language).alternatives.contains("ꧦ"))
        }
    }

    func testEnglishFieldShortcutsAndLiteralAddressSpaces() {
        let cases: [(EnglishFieldLayout, String, String, Bool)] = [
            (.text, ",", ".", true), (.email, "@", ".", false),
            (.url, "/", ".", false), (.social, "@", "#", true),
            (.numbers, ",", ".", false), (.decimal, ",", ".", false)
        ]
        for (layout, leading, trailing, sentenceEnding) in cases {
            XCTAssertEqual(layout.letterPunctuation.leading, leading)
            XCTAssertEqual(layout.letterPunctuation.trailing.text, trailing)
            XCTAssertEqual(layout.usesSentenceShortcuts, sentenceEnding)
        }
    }

    func testDecimalFieldUsesLocaleSeparatorOnFirstSymbolPage() {
        for (identifier, separator) in [("en_US", "."), ("de_DE", ","), ("ar_EG@numbers=arab", "٫")] {
            let locale = Locale(identifier: identifier)
            let keys = EnglishFieldLayout.decimal.firstSymbolPunctuation(locale: locale)
            XCTAssertEqual(keys.trailing.text, separator)
            XCTAssertNotEqual(keys.leading, separator)
            XCTAssertEqual(EnglishFieldLayout.numbers.firstSymbolPunctuation(locale: locale).trailing.text, ".")
        }
    }

    func testMixedWordSpaceUsesTheScriptsAtTheCaret() {
        let id = UUID()
        func needsSpace(_ left: String, _ key: String, _ language: Language, selection: String? = nil) -> Bool {
            language.needsWordSpace(before: key, at: HostContext(document: id, before: left, after: "", selection: selection))
        }
        for key in ["မ", "ေ", "က္က", "၎င်း", "၏"] {
            XCTAssertTrue(needsSpace("Café", key, .burmese), key)
        }
        for left in ["က", "မြန်မာ", "ကျောင်း", "၏"] {
            XCTAssertTrue(needsSpace(left, "A", .english), left)
        }
        for key in ["။", "၊", "၁", " ", "\n"] {
            XCTAssertFalse(needsSpace("Hello", key, .burmese), key)
        }
        for left in ["က ", "က။", "က၁", "🙂", "", "Hello"] {
            XCTAssertFalse(needsSpace(left, "a", .english), left)
        }
        for accent in ["v̀", "v́", "ø̀", "ǿ", "V̀", "V́", "Ø̀", "Ǿ", "ā", "ī", "ō", "ū", "Ā", "Ī", "Ō", "Ū"] {
            XCTAssertTrue(needsSpace(accent, "က", .burmese))
            XCTAssertTrue(needsSpace("က", accent, .english))
        }
        XCTAssertFalse(needsSpace("hello ", "က", .burmese))
        XCTAssertFalse(needsSpace("hello", "က", .burmese, selection: "world"))
        XCTAssertFalse(needsSpace("က", "န", .burmese))
    }

    func testSpacebarDragCountsOnlyHorizontalSteps() {
        var drag = SpacebarCursorDrag(document: UUID(), point: CGPoint(x: 100, y: 50))
        XCTAssertEqual(drag.steps(to: CGPoint(x: 95, y: 50)), 0)
        XCTAssertEqual(drag.steps(to: CGPoint(x: 90, y: 52)), -1)
        XCTAssertEqual(drag.steps(to: CGPoint(x: 70, y: 52)), -2)
        XCTAssertEqual(drag.steps(to: CGPoint(x: 82, y: 80)), 0)
        XCTAssertEqual(drag.steps(to: CGPoint(x: 82, y: 20)), 0)
        XCTAssertEqual(drag.steps(to: CGPoint(x: 90, y: 20)), 0)
        XCTAssertEqual(drag.steps(to: CGPoint(x: 102, y: 20)), 2)
    }

    // Keep committed units separate from the current marked segment, as in the extension.
    private func run(_ keys: [String]) -> [UInt32] {
        var committed = ""
        var core = BurmeseComposition()
        for key in keys {
            if core.startsNewSegment(key) { committed += core.text; core = BurmeseComposition() }
            core.append(key)
        }
        return (committed + core.text).unicodeScalars.map(\.value)
    }

    func testDoubleSpaceUsesTheActiveLanguageAndOnlyAnOwnedSpace() {
        let document = UUID(), other = UUID()
        let now = Date(timeIntervalSinceReferenceDate: 100)
        func context(_ left: String?, _ right: String? = nil, selection: String? = nil, id: UUID? = nil) -> HostContext {
            HostContext(document: id ?? document, before: left, after: right, selection: selection)
        }
        func pair(_ first: HostContext, _ second: HostContext, _ language: Language = .english,
                  delay: TimeInterval = 0.2) -> String? {
            var shortcut = DoubleSpaceShortcut()
            XCTAssertNil(shortcut.separator(for: language, at: first, now: now))
            return shortcut.separator(for: language, at: second, now: now.addingTimeInterval(delay))
        }

        XCTAssertEqual(pair(context("hello"), context("hello ")), ". ")
        XCTAssertEqual(pair(context("ကျောင်း"), context("ကျောင်း "), .burmese), "။ ")
        XCTAssertEqual(pair(context("ပအိုဝ်ႏ"), context("ပအိုဝ်ႏ "), .burmese), "။ ")
        XCTAssertEqual(pair(context("ခွိုꩻ"), context("ခွိုꩻ "), .burmese), "။ ")
        XCTAssertEqual(pair(context("123"), context("123 ")), ". ")
        XCTAssertEqual(pair(context("long paragraph"), context("paragraph ")), ". ")
        XCTAssertNil(pair(context("hello"), context("hello "), delay: 1))
        XCTAssertNil(pair(context("hello"), context("hello ", id: other)))
        XCTAssertNil(pair(context("hello"), context("hello ", selection: "selected")))
        XCTAssertNil(pair(context("hello", "there"), context("hello ", "elsewhere")))
        XCTAssertNil(pair(context("hello", "café"), context("hello ", "cafe\u{301}")))
        XCTAssertNil(pair(context("hello"), context("other ")))
        XCTAssertNil(pair(context(nil), context(" ")))
        var shortcut = DoubleSpaceShortcut()
        XCTAssertNil(shortcut.separator(for: .english, at: context("hello"), now: now))
        shortcut.selectionChanged(to: context("hello "))
        shortcut.selectionChanged(to: context("he", "llo "))
        XCTAssertNil(shortcut.separator(for: .english, at: context("hello "), now: now.addingTimeInterval(0.2)))
        for prior in ["", " ", "hello.", "ပြီး။", "hello!"] {
            XCTAssertNil(pair(context(prior), context(prior + " ")))
        }
    }

    func testReferenceSequences() {
        XCTAssertEqual(run(["ေ","က","ျ","ာ","င","်","း"]), [0x1000,0x103B,0x1031,0x102C,0x1004,0x103A,0x1038])
        XCTAssertEqual(run(["င","်","္","က"]), [0x1004,0x103A,0x1039,0x1000])
        XCTAssertEqual(run(["င်္","က"]), [0x1004,0x103A,0x1039,0x1000])
        XCTAssertEqual(run(["က","ေ","်"]), [0x1000,0x200C,0x1031,0x103A])
        XCTAssertEqual(run(["က","္","က"]), [0x1000,0x1039,0x1000])
    }
    func testMarkedDeletion() {
        var core = BurmeseComposition()
        core.append("ေ")
        XCTAssertEqual(core.text.unicodeScalars.map(\.value), [0x200C,0x1031])
        core.append("က")
        core.backspace()
        XCTAssertEqual(core.text, "က")
        core.backspace()
        XCTAssertTrue(core.isEmpty)
    }

    func testMyanSanCombiningOrdersProduceIdenticalScalars() {
        for marks in [["ိ","ု","့"], ["ိ","့","ု"], ["ု","ိ","့"],
                      ["ု","့","ိ"], ["့","ိ","ု"], ["့","ု","ိ"]] {
            XCTAssertEqual(run(["က"] + marks), [0x1000,0x102D,0x102F,0x1037])
        }
        for (keys, word) in [
            (["က","ိ","ု"], "ကို"), (["က","ု","ိ"], "ကို"),
            (["ခ","ြ","ံ","ု"], "ခြုံ"), (["ခ","ြ","ုံ"], "ခြုံ"),
            (["ေ","က","ွ","ြ","း"], "ကြွေး"), (["ေ","က","ြ","ွ","း"], "ကြွေး"),
            (["ပ","ု","ေ","ဏ","္","ဏ","း","မ"], "ပုဏ္ဏေးမ"),
            (["က","ှ","ွ","ျ"], "ကျွှ"), (["က","်","့"], "က့်"),
            (["က","ု","မ","ိ"], "ကုမိ"), (["က","ု","ု","ိ"], "ကို")
        ] {
            XCTAssertEqual(run(keys), word.unicodeScalars.map(\.value), keys.description)
        }
    }

    func testMyanSanLetterSequencesAndDirectKeys() {
        for (keys, expected) in [
            (["စ","ျ"], [0x1008]), (["ေ","စ","ျ"], [0x1008,0x1031]),
            (["ဥ","ီ"], [0x1026]), (["ေ","သ","ြ","ာ","်"], [0x102A]),
            (["ဈ"], [0x1008]), (["ဦ"], [0x1026]), (["ဪ"], [0x102A])
        ] {
            XCTAssertEqual(run(keys), expected.map(UInt32.init), keys.description)
        }
    }
    func testCommittedDeletionOnlyRestoresVerifiedCluster() {
        XCTAssertEqual(BurmeseDeletion.retainedScalars(before: "Aကျိ", afterHostDelete: "A"), "ကျ")
        XCTAssertEqual(BurmeseDeletion.retainedScalars(before: "ကေ", afterHostDelete: ""), "က")
        // Swift treats the Pa’O tone as a separate grapheme. Restore nothing after a single-mark delete.
        XCTAssertEqual(BurmeseDeletion.removedSuffix(before: "ခွိုꩻ", after: "ခွို"), "ꩻ")
        XCTAssertNil(BurmeseDeletion.retainedScalars(before: "ခွိုꩻ", afterHostDelete: "ခွို"))
        XCTAssertNil(BurmeseDeletion.retainedScalars(before: "Aကျိ", afterHostDelete: "Aကျ"))
        XCTAssertNil(BurmeseDeletion.retainedScalars(before: "ကျိ", afterHostDelete: "unrelated"))
        XCTAssertNil(BurmeseDeletion.retainedScalars(before: "x👩🏽‍💻", afterHostDelete: "x"))
    }

    func testBoundedHostDeletion() {
        XCTAssertEqual(BurmeseDeletion.removedSuffix(before: "xကေ", after: "xက"), "ေ")
        XCTAssertEqual(BurmeseDeletion.removedSuffix(before: "xကေ", after: "x"), "ကေ")
        XCTAssertEqual(BurmeseDeletion.removedSuffix(before: "xကေ", after: "wx"), "ကေ")
        XCTAssertNil(BurmeseDeletion.removedSuffix(before: "xကေ", after: "xကေ"))
        XCTAssertNil(BurmeseDeletion.removedSuffix(before: "xကေ", after: "other"))
    }
    func testCompletionOnlyAppendsMissingScalars() {
        XCTAssertTrue(Completions.matches(before: "Hi He", language: .english).contains(Completion(title:"Hello",suffix:"llo")))
        XCTAssertTrue(Completions.matches(before: "သူကျော", language: .burmese).contains(Completion(title:"ကျောင်း",suffix:"င်း")))
        XCTAssertTrue(Completions.matches(before: "unknownword", language: .english).isEmpty)
        XCTAssertTrue(Completions.matches(before: " ", language: .burmese).isEmpty)
    }
    func testEnglishAccentsAndOptionalNumberRow() {
        for shift in [false, true] {
            let rows = KeyboardLayout.letters(.english, shift: shift)
            let expected = shift
                ? ["A": "ĂÀÁĀÄÂÃ", "E": "ÉÈĒÊË", "I": "ÍÌÏÎĪ", "O": "ÖÒŌÓÔØÕØ̀Ǿ", "U": "ŬÙÚÜÛŪ",
                   "C": "Ç", "N": "Ñ", "S": "ẞ", "V": "V̀V́", "T": "Ṭ"]
                : ["a": "ăàáāäâã", "e": "éèēêë", "i": "íìïîī", "o": "öòōóôøõø̀ǿ", "u": "ŭùúüûū",
                   "c": "ç", "n": "ñ", "s": "ß", "v": "v̀v́", "t": "ṭ"]
            let accented = rows.joined().filter { !$0.alternatives.isEmpty }
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: accented.map { ($0.text, $0.alternatives.joined()) }), expected)
            let v = accented.first { $0.text.lowercased() == "v" }
            XCTAssertEqual(v?.alternatives, shift ? ["V̀", "V́"] : ["v̀", "v́"])
            XCTAssertTrue(v?.holdOnly == true)
            XCTAssertEqual(rows[0][8].alternatives.count, 9)
            XCTAssertTrue(accented.allSatisfy { $0.defaultIndex == 0 && $0.singleRowHold })
            for language in [Language.english, .burmese] {
                for key in KeyboardLayout.letters(language, shift: shift).joined() {
                    XCTAssertEqual(Set(key.alternatives).count, key.alternatives.count)
                    if language == .english || shift {
                        XCTAssertFalse(key.alternatives.contains { $0.contains(where: \.isNumber) })
                    }
                }
            }
        }
        for (language, expected) in [(Language.burmese, "၁၂၃၄၅၆၇၈၉၀"), (.english, "1234567890")] {
            let digits = KeyboardLayout.numberKeys(language, punctuation: false)
            XCTAssertEqual(digits.map(\.text).joined(), expected)
            for (key, ascii) in zip(digits, "1234567890") {
                XCTAssertEqual(key.alternatives, language == .burmese ? [String(ascii)] : [])
            }
        }
        XCTAssertEqual(KeyboardLayout.numberKeys(.english, punctuation: true).map(\.text).joined(), "!@#$%^&*()")
    }

    func testEnglishCapitalizationUsesTheInsertionPointAndFieldMode() {
        for before in ["", "  ", "Hello. ", "Really?  ", "Done!” ", "ဟုတ်ပါတယ်။ ", "Hello\n", "Hi. “"] {
            XCTAssertTrue(EnglishCapitalization.sentences.shouldShift(before: before), before)
        }
        for before in ["a", "Hello ", "hello.", "3.14 ", "Say “", "example.com"] {
            XCTAssertFalse(EnglishCapitalization.sentences.shouldShift(before: before), before)
        }
        XCTAssertTrue(EnglishCapitalization.words.shouldShift(before: "First "))
        XCTAssertFalse(EnglishCapitalization.words.shouldShift(before: "Fir"))
        XCTAssertTrue(EnglishCapitalization.allCharacters.shouldShift(before: "ab"))
        XCTAssertFalse(EnglishCapitalization.none.shouldShift(before: ""))
    }

    func testEnglishWordsInBurmeseSentences() {
        let mode = EnglishCapitalization.sentences
        for prefix in ["ကျောင်း", "ကျောင်း ", "က၊", "ကို “", "ဒီမှာ App ", "ဒီမှာ App Store သုံး"] {
            XCTAssertTrue(mode.shouldShift(before: prefix), prefix)
        }
        XCTAssertTrue(mode.shouldShift(before: "Try ", after: " သုံးပါ"))
        for prefix in ["ကAp", "ဒီမှာ Don’", "ဒီမှာ Don'", "က။ This ", "က\nThis ", "က! This "] {
            XCTAssertFalse(mode.shouldShift(before: prefix), prefix)
        }
        XCTAssertFalse(mode.shouldShift(before: "Try ", after: "this. က"))
        XCTAssertTrue(EnglishCapitalization.words.shouldShift(before: "က"))
        XCTAssertFalse(EnglishCapitalization.none.shouldShift(before: "က "))
    }

    func testLongPressDelayDefaultsToShortAndPreservesSavedChoices() {
        let suite = "MBoardLongPressTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(LongPressDelay(defaults: defaults), .short)
        for delay in LongPressDelay.allCases {
            defaults.set(delay.rawValue, forKey: LongPressDelay.preferenceKey)
            XCTAssertEqual(LongPressDelay(defaults: defaults), delay)
        }
        defaults.set("unknown", forKey: LongPressDelay.preferenceKey)
        XCTAssertEqual(LongPressDelay(defaults: defaults), .short)
        XCTAssertEqual(LongPressDelay.short.duration, 0.20)
        XCTAssertEqual(LongPressDelay.normal.duration, 0.35)
        XCTAssertEqual(LongPressDelay.long.duration, 0.50)
        for original in [0.35, 0.4, 0.5] {
            XCTAssertEqual(LongPressDelay.normal.duration(relativeTo: original), original)
            XCTAssertLessThan(LongPressDelay.short.duration(relativeTo: original), original)
            XCTAssertGreaterThan(LongPressDelay.long.duration(relativeTo: original), original)
        }
    }

    func testHapticsDefaultToEveryKeypressAndPreserveSavedChoices() {
        let suite = "MBoardHapticTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(HapticMode(defaults: defaults), .everyKeypress)
        for mode in HapticMode.allCases {
            defaults.set(mode.rawValue, forKey: HapticMode.preferenceKey)
            XCTAssertEqual(HapticMode(defaults: defaults), mode)
        }
    }

    func testHapticStrengthIsIndependentOfFeedbackMode() throws {
        XCTAssertEqual(HapticStrength.gentle.lightImpactIntensity, 0.65)
        XCTAssertNil(HapticStrength.normal.lightImpactIntensity)
        for mode in HapticMode.allCases {
            var preferences = KeyboardPreferences(haptics: mode)
            XCTAssertEqual(preferences.activeChoices(legacy: nil).hapticStrength, .gentle)
            for strength in LegacyHapticStrength.allCases {
                preferences.hapticFeedbackStrength = strength
                let data = try JSONEncoder().encode(preferences)
                let saved = try JSONDecoder().decode(KeyboardPreferences.self, from: data)
                let choices = saved.activeChoices(legacy: nil)
                XCTAssertEqual(choices.haptics, mode)
                XCTAssertEqual(choices.hapticStrength, strength == .normal ? .normal : .gentle)
                var custom = saved
                for (input, expected) in [(0, 10), (44, 45), (101, 100), (65, 65)] {
                    custom.hapticPercent = input
                    let roundTrip = try JSONDecoder().decode(KeyboardPreferences.self, from: JSONEncoder().encode(custom))
                    let result = roundTrip.activeChoices(legacy: nil)
                    XCTAssertEqual(result.haptics, mode)
                    XCTAssertEqual(result.hapticStrength.percent, expected)
                }
            }
        }
    }

    func testChosenCapitalizationStyleInProse() {
        let mode = EnglishCapitalization.sentences
        for style in [CapitalizationStyle.sentenceStarts, .firstEnglishWord, .everyEnglishWord] {
            for prefix in ["", "Done. ", "က။", "က။ ", "က\n"] {
                XCTAssertTrue(mode.shouldShift(before: prefix, style: style), prefix)
            }
            for prefix in ["က။ See ", "က\nSee ", "Hello ", "က Team’s", "က 2.5. Next "] {
                XCTAssertFalse(mode.shouldShift(before: prefix, style: style), prefix)
            }
            for prefix in ["ဒီနေ့", "ဒီနေ့ ", "ဒီနေ့၊", "ဒီနေ့၊ “", "ဒီနေ့ Team ကို ", "က 2.5 "] {
                XCTAssertEqual(mode.shouldShift(before: prefix, style: style), style != .sentenceStarts, prefix)
            }
            for (prefix, suffix) in [("ဒီနေ့ Team ", ""), ("ဒီနေ့ Team, ", "က"), ("Try ", " က"),
                                     ("က Version 2.5 ", ""), ("Version ", "2.5 က")] {
                XCTAssertEqual(mode.shouldShift(before: prefix, after: suffix, style: style), style == .everyEnglishWord)
            }
            XCTAssertTrue(EnglishCapitalization.words.shouldShift(before: "First ", style: style))
            XCTAssertTrue(EnglishCapitalization.allCharacters.shouldShift(before: "Fi", style: style))
            XCTAssertFalse(EnglishCapitalization.none.shouldShift(before: "", style: style))
        }
        for mode in [EnglishCapitalization.sentences, .words, .allCharacters] {
            XCTAssertFalse(mode.shouldShift(before: "", style: .off))
        }
    }

    func testCapitalizationPreferencePreservesExistingChoice() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(CapitalizationStyle(defaults: defaults), .everyEnglishWord)
        defaults.set(true, forKey: "autoCapitalize")
        XCTAssertEqual(CapitalizationStyle(defaults: defaults), .everyEnglishWord)
        defaults.set(false, forKey: "autoCapitalize")
        XCTAssertEqual(CapitalizationStyle(defaults: defaults), .off)
        for style in CapitalizationStyle.allCases {
            defaults.set(style.rawValue, forKey: CapitalizationStyle.preferenceKey)
            XCTAssertEqual(CapitalizationStyle(defaults: defaults), style)
        }
    }

    func testPhotoThemeFilesFollowSavedEdits() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let catalog = directory.appendingPathComponent("color-themes.json")
        let first = ThemePhoto(averageRGB: 0)
        let second = ThemePhoto(averageRGB: 0xFFFFFF)
        var theme = CustomColorTheme(photo: first)
        let other = CustomColorTheme(name: "Keep")
        try other.write(to: catalog)
        try theme.write(photoData: Data([1]), to: catalog)
        theme.photo?.x = 0.75
        try theme.write(to: catalog)
        let framed = theme
        theme.photo = second
        XCTAssertThrowsError(try theme.write(to: catalog)) {
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoSuchFile)
        }
        XCTAssertEqual(try CustomColorTheme.load(from: catalog), [other, framed])
        XCTAssertEqual(try Data(contentsOf: first.file(in: directory)), Data([1]))
        try theme.write(photoData: Data([2]), to: catalog)
        XCTAssertFalse(files.fileExists(atPath: first.file(in: directory).path))
        XCTAssertEqual(try Data(contentsOf: second.file(in: directory)), Data([2]))
        XCTAssertEqual(try CustomColorTheme.load(from: catalog), [other, theme])
        try theme.write(deleting: true, to: catalog)
        XCTAssertFalse(files.fileExists(atPath: second.file(in: directory).path))
        XCTAssertEqual(try CustomColorTheme.load(from: catalog), [other])
    }

    func testPhotoThemeRecoveryOnlyRemovesUnreferencedCopiesAfterAnInterruption() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let catalog = directory.appendingPathComponent("color-themes.json")
        let current = ThemePhoto(averageRGB: 0)
        let saved = CustomColorTheme(photo: current)
        try saved.write(photoData: Data([1]), to: catalog)
        let validCatalog = try Data(contentsOf: catalog)
        // A replacement can be interrupted on either side of publishing the catalog.
        let leftover = ThemePhoto(averageRGB: 0).file(in: directory)
        let unrelated = directory.appendingPathComponent("theme-photo-other.jpg")
        let folder = ThemePhoto(averageRGB: 0).file(in: directory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([2]).write(to: leftover)
        try Data([3]).write(to: unrelated)

        try Data("broken".utf8).write(to: catalog)
        CustomColorTheme.recoverPhotos(from: catalog)
        XCTAssertEqual(try Data(contentsOf: leftover), Data([2]))
        try files.removeItem(at: catalog)
        CustomColorTheme.recoverPhotos(from: catalog)
        XCTAssertEqual(try Data(contentsOf: leftover), Data([2]))

        try validCatalog.write(to: catalog)
        CustomColorTheme.recoverPhotos(from: catalog)
        XCTAssertFalse(files.fileExists(atPath: leftover.path))
        XCTAssertEqual(try Data(contentsOf: current.file(in: directory)), Data([1]))
        XCTAssertEqual(try Data(contentsOf: unrelated), Data([3]))
        XCTAssertTrue(files.fileExists(atPath: folder.path))
        XCTAssertEqual(try CustomColorTheme.load(from: catalog), [saved])
    }

    func testPhotoCropFillsViewportAndRespectsPosition() {
        var photo = ThemePhoto(averageRGB: 0x102030)
        let portrait = CGSize(width: 100, height: 200)
        let wide = CGSize(width: 200, height: 100)
        XCTAssertEqual(photo.crop(image: portrait, viewport: wide), CGRect(x: 0, y: 0.375, width: 1, height: 0.25))
        photo.y = 1
        XCTAssertEqual(photo.crop(image: portrait, viewport: wide).maxY, 1)
        photo.x = 0
        XCTAssertEqual(photo.crop(image: wide, viewport: portrait), CGRect(x: 0, y: 0, width: 0.25, height: 1))
        XCTAssertEqual(photo.crop(image: wide, viewport: wide), CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testDamagedPreferenceDoesNotEraseUnrelatedChoicesOnNextSave() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data(#"""
        {"languages":["shn"],"paO":true,"englishEnabled":false,"numberRow":true,
         "haptics":"unknown","onDemandDictation":1,"tapSoundVolume":"soft"}
        """#.utf8)
        try data.write(to: file)
        var preferences = KeyboardPreferences.load(from: file)
        XCTAssertNil(preferences.onDemandDictation)
        XCTAssertNil(preferences.haptics)
        XCTAssertEqual(try Data(contentsOf: file), data)
        preferences.themeBehindToolbar = true
        try preferences.save(to: file)
        let updated = KeyboardPreferences.load(from: file)
        XCTAssertEqual(updated.languages, ["shn", RegionalLanguage.paO.rawValue])
        XCTAssertNil(updated.paO)
        XCTAssertEqual(updated.englishEnabled, false)
        XCTAssertEqual(updated.numberRow, true)
        XCTAssertEqual(updated.tapSoundVolume, .soft)
        XCTAssertNil(updated.onDemandDictation)
        XCTAssertEqual(updated.themeBehindToolbar, true)
    }

    func testAppKeyboardPreferencesOverrideOnlyExplicitChoices() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertNil(KeyboardPreferences.legacyChoices(defaults: defaults))
        defaults.set("off", forKey: HapticMode.preferenceKey)
        XCTAssertEqual(KeyboardPreferences.legacyChoices(defaults: defaults)?.haptics, .off)
        defaults.removeObject(forKey: HapticMode.preferenceKey)
        defaults.set("long", forKey: LongPressDelay.preferenceKey)
        XCTAssertEqual(KeyboardPreferences.legacyChoices(defaults: defaults)?.longPressDelay, .long)
        defaults.set("off", forKey: HapticMode.preferenceKey)
        defaults.set(true, forKey: "numberRow")
        XCTAssertEqual(KeyboardPreferences.legacyChoices(defaults: defaults)?.numberRow, true)
        defaults.removeObject(forKey: "numberRow")
        defaults.set("taller", forKey: KeyboardHeight.preferenceKey)
        XCTAssertEqual(KeyboardPreferences.legacyChoices(defaults: defaults)?.keyboardHeight, .taller)
        defaults.set(true, forKey: "numberRow")
        defaults.set(false, forKey: "autoCapitalize")
        defaults.set(true, forKey: "showKeyAlternatives")
        let legacy = KeyboardPreferences.legacyChoices(defaults: defaults)
        let fresh = KeyboardPreferences().activeChoices(legacy: nil)
        XCTAssertFalse(fresh.correctsAA)
        XCTAssertFalse(fresh.themeBehindToolbar)
        XCTAssertEqual(fresh.alternateGesture, .longPress)
        XCTAssertEqual(fresh.haptics, .everyKeypress)
        XCTAssertEqual(fresh.hapticStrength, .gentle)
        XCTAssertEqual(fresh.tapSound, .off)
        XCTAssertEqual(fresh.tapSoundVolume, .normal)
        XCTAssertEqual(fresh.longPressDelay, .short)
        XCTAssertFalse(fresh.paliSanskrit)
        XCTAssertTrue(fresh.languages.isEmpty)
        XCTAssertFalse(fresh.numberRow)
        XCTAssertFalse(fresh.emojiRow)
        XCTAssertEqual(fresh.keyboardHeight, .default)
        XCTAssertEqual(fresh.keycapFontSize, .default)
        let migrated = KeyboardPreferences().activeChoices(legacy: legacy)
        XCTAssertEqual(migrated.capitalization, .off)
        XCTAssertTrue(migrated.keyAlternatives)

        // An existing app file contains only the original two choices.
        try Data(#"{"capitalization":"firstEnglishWord","keyAlternatives":false}"#.utf8).write(to: file)
        var preferences = KeyboardPreferences.load(from: file)
        var choices = preferences.activeChoices(legacy: legacy)
        XCTAssertEqual(choices.capitalization, .firstEnglishWord)
        XCTAssertEqual(choices.keycapFontSize, .default)
        XCTAssertEqual(choices.tapSound, .off)
        XCTAssertFalse(choices.keyAlternatives)
        XCTAssertTrue(choices.numberRow)
        XCTAssertEqual(choices.keyboardHeight, .taller)

        XCTAssertEqual(choices.haptics, .off)
        XCTAssertEqual(choices.hapticStrength, .gentle)
        preferences.hapticFeedbackStrength = .normal
        XCTAssertEqual(choices.longPressDelay, .long)
        XCTAssertEqual(choices.alternateGesture, .longPress)
        XCTAssertFalse(choices.correctsAA)
        preferences.paliSanskrit = true
        preferences.paO = true
        preferences.languages = ["shn"]
        preferences.taAng = true // Legacy Boolean alongside an existing regional selection.
        preferences.correctsAA = true
        preferences.alternateGesture = .doubleTap
        preferences.haptics = .alternatesOnly
        preferences.tapSound = true
        preferences.keycapFontSize = .smaller
        preferences.numberRow = false
        preferences.emojiRow = true
        try preferences.save(to: file)
        choices = KeyboardPreferences.load(from: file).activeChoices(legacy: legacy)
        XCTAssertFalse(choices.numberRow)
        XCTAssertTrue(choices.emojiRow)
        XCTAssertEqual(choices.keyboardHeight, .taller)
        XCTAssertEqual(choices.haptics, .alternatesOnly)
        XCTAssertEqual(choices.hapticStrength, .normal)
        XCTAssertEqual(choices.tapSound, .system)
        preferences.tapSoundMode = .mboard
        try preferences.save(to: file)
        XCTAssertEqual(KeyboardPreferences.load(from: file).activeChoices(legacy: legacy).tapSound, .mboard)
        XCTAssertEqual(KeyboardPreferences.load(from: file).activeChoices(legacy: legacy).tapSoundVolume, .normal)
        XCTAssertEqual(choices.keycapFontSize, .smaller)
        XCTAssertTrue(choices.paliSanskrit)
        XCTAssertEqual(choices.languages, ["shn", RegionalLanguage.taAng.rawValue, RegionalLanguage.paO.rawValue])
        preferences = KeyboardPreferences.load(from: file)
        XCTAssertNil(preferences.paO)
        preferences.languages?.remove(RegionalLanguage.paO.rawValue)
        XCTAssertNil(preferences.taAng)
        preferences.languages?.remove(RegionalLanguage.taAng.rawValue)
        try preferences.save(to: file)
        XCTAssertEqual(KeyboardPreferences.load(from: file).activeChoices(legacy: nil).languages, ["shn"])
        XCTAssertTrue(choices.correctsAA)
        XCTAssertEqual(choices.alternateGesture, .doubleTap)
        XCTAssertEqual(choices.longPressDelay, .long)
        preferences.tapSoundVolume = .soft
        preferences.longPressDelay = .short
        preferences.keyboardHeight = .default
        preferences.tapSoundMode = .off
        try preferences.save(to: file)
        choices = KeyboardPreferences.load(from: file).activeChoices(legacy: legacy)
        XCTAssertEqual(choices.keyboardHeight, .default)
        XCTAssertEqual(choices.tapSound, .off)
        XCTAssertEqual(choices.tapSoundVolume, .soft)
        XCTAssertFalse(choices.numberRow)
        XCTAssertEqual(choices.capitalization, .firstEnglishWord)
        XCTAssertFalse(choices.keyAlternatives)
        XCTAssertTrue(defaults.bool(forKey: "numberRow"))
        XCTAssertEqual(choices.longPressDelay, .short)
    }

    func testBurmeseSlideChoicesAndDigitAccess() {
        for numbers in [false, true] {
            let standard = KeyboardLayout.letters(.burmese, shift: false, numberRow: numbers)
            let rows = KeyboardLayout.letters(.burmese, shift: false, numberRow: numbers, paliSanskrit: true)
            for (normal, extended) in zip(standard.joined(), rows.joined()) {
                XCTAssertEqual(normal.text, extended.text)
                XCTAssertEqual(normal.alternatives.first, extended.alternatives.first)
                XCTAssertTrue(Set(normal.alternatives).isSubset(of: extended.alternatives))
                XCTAssertEqual(Set(extended.alternatives).count, extended.alternatives.count)
            }
            let basic = Dictionary(uniqueKeysWithValues: standard.joined().map { ($0.text, $0.alternatives) })
            XCTAssertEqual(basic["တ"], ["ဏ္ဍ", "တ္တ", "တ္ထ"])
            XCTAssertEqual(basic["န"], ["ဣ", "န္တ", "န္ထ", "န္ဒ", "န္ဓ", "န္န"])
            XCTAssertEqual(basic["သ"], ["ဿ"])
            XCTAssertEqual(basic["ူ"], ["ဓ", "ူး", "ူ့"])
            XCTAssertEqual(basic["အ"], ["ဤ"])
            XCTAssertEqual(basic["ုံ"], numbers ? ["ုံး"] : ["ုံး", "၄"])
            XCTAssertEqual(basic["င"]?[1], "င်္")
            XCTAssertEqual(KeyboardLayout.letters(.burmese, shift: true, numberRow: numbers)[0][3].text,
                           numbers ? "င်္" : "၄")
            for key in ["ဈ", "ထ", "ခ", "ာ", "ယ"] {
                XCTAssertTrue(Set(basic[key]!).isDisjoint(with: "![]{}.,/?".map(String.init)))
            }
            XCTAssertFalse(basic["မ"]!.contains("မ္ဖ"))
            XCTAssertFalse(basic["ရ"]!.contains("ရ်္"))
            for (key, values) in [("ော", ["ေါ်","ော့","ေါ့"]), ("ါ", ["ဲ့"]), ("ြ", ["ြီ","ြီး"]),
                                  ("ိ", ["ိုင်","ိုက်"])] {
                XCTAssertTrue(Set(values).isSubset(of: basic[key]!))
            }
            for (index, key) in rows[0].enumerated() {
                let digit = KeyboardLayout.shifted[0][index]
                XCTAssertEqual(key.alternatives.filter { $0.contains(where: \.isNumber) }, numbers ? [] : [digit])
                if !numbers { XCTAssertEqual(key.alternatives.last, digit) }
            }
            let choices = Dictionary(uniqueKeysWithValues: rows.joined().map { ($0.text, $0.alternatives) })
            XCTAssertEqual(choices["တ"], ["ဏ္ဍ", "တ္တ", "တ္ထ", "တွ"])
            XCTAssertEqual(choices["န"], ["ဣ", "န္တ", "န္တွ", "န္ထ", "န္ဒ", "န္ဓ", "န္န"])
            XCTAssertEqual(choices["အ"], ["ဤ"])
            XCTAssertEqual(choices["ဝ"], numbers ? ["ွ", "ကျပ်"] : ["ွ", "ကျပ်", "၂"])
            XCTAssertEqual(choices["ရ"], ["ၒ", "ၓ", "ၖ", "ၗ", "ရ်္", "ၑ"] + (numbers ? [] : ["၇"]))
            XCTAssertTrue(choices["လ"]!.suffix(4).elementsEqual(["ၔ", "ၕ", "ၘ", "ၙ"]))
            XCTAssertTrue(choices["ယ"]!.contains("ၐ"))
            XCTAssertEqual(choices["မ"], ["၎င်း", "မ္ပ", "မ္ဖ", "မ္ဗ", "မ္ဘ", "မ္မ"])
            XCTAssertEqual(choices["စ"], ["ဏ", "စ္စ", "စ္ဆ", "ဏ္ဋ", "ဏ္ဌ", "ဏ္ဍ", "ဏ္ဏ"])
            for (key, shortcut) in [("က","က္လ"), ("ု","ဒ္မ"), ("န","န္တွ"), ("ဟ","ဟ္မ"),
                                    ("ဟ","ဟ္ဝ"), ("သ","သ္တ"), ("သ","သ္န"), ("သ","သ္မ"),
                                    ("င","င်္ဂ"), ("ျ","ျွ"), ("ြ","ြှ"), ("ိ","ို့"), ("း","င်း")] {
                XCTAssertTrue(choices[key]!.contains(shortcut))
                XCTAssertEqual(run(["ေ", "က", shortcut]), run(["ေ", "က"] + shortcut.unicodeScalars.map(String.init)), shortcut)
            }
        }
        for (keys, word) in [(["သ","မ္ဖ","ပ္ပ","လ","ာ","ပ"], "သမ္ဖပ္ပလာပ"),
                             (["က","တွ","ာ"], "ကတွာ"), (["ဟ","ု","တွ","ာ"], "ဟုတွာ"),
                             (["ဂ","န္ထ","ဝ","င်"], "ဂန္ထဝင်"),
                             (["ဗ","ြ","ဟ္မ","ာ"], "ဗြဟ္မာ"), (["မ","င်္ဂ","လ","ာ"], "မင်္ဂလာ"),
                             (["ေ","က","ြွ","း"], "ကြွေး"), (["က","ို","င်း"], "ကိုင်း"),
                             (["ဘ","ူး"], "ဘူး"), (["သ","ူ့"], "သူ့"), (["သ","ုံး"], "သုံး")] {
            XCTAssertEqual(run(keys), word.unicodeScalars.map(\.value))
        }
    }

    func testBurmeseOutputsRemainReachableWithExtensions() {
        for numbers in [false, true] {
            func outputs(pali: Bool, paO: Bool) -> Set<String> {
                var values = Set<String>()
                for shift in [false, true] {
                    let rows = KeyboardLayout.myanmarRows(shift: shift, numberRow: numbers,
                                                          paliSanskrit: pali, regional: paO ? .paO : nil)
                    for key in rows.joined() {
                        values.insert(key.text)
                        values.formUnion(key.alternatives)
                    }
                }
                return values
            }
            let standard = outputs(pali: false, paO: false)
            for pali in [false, true] {
                for paO in [false, true] {
                    let values = outputs(pali: pali, paO: paO)
                    XCTAssertTrue(standard.isSubset(of: values))
                    XCTAssertTrue(values.isDisjoint(with: ["ႎ", "ဴ", "ႇ", "ႈ"]))
                    XCTAssertEqual(values.contains("ႏ"), paO)
                }
            }
        }
    }

    func testKeyboardLanguagesAndLegacyEnglishChoice() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = KeyboardPreferences()
        XCTAssertEqual(settings.activeChoices(legacy: nil).layouts, [.burmese, .english])
        defaults.set("burmeseOnly", forKey: "language")
        func choices() -> KeyboardPreferences.Choices {
            settings.activeChoices(legacy: KeyboardPreferences.legacyChoices(defaults: defaults))
        }
        XCTAssertEqual(choices().layouts, [.burmese])
        let taAng = TypingLayout.regional(.taAng)
        func toggle(_ layout: TypingLayout, _ enabled: Bool) -> Bool {
            let current = choices()
            return settings.setLayout(layout, enabled: enabled, current: current)
        }
        settings.paliSanskrit = true
        XCTAssertFalse(toggle(taAng, true))
        XCTAssertFalse(toggle(.burmese, false))
        XCTAssertEqual(choices().layouts, [taAng])
        XCTAssertEqual(TypingLayout.saved(in: choices().layouts, defaults: defaults), taAng)
        XCTAssertFalse(toggle(.english, true))
        XCTAssertEqual(choices().layouts, [.english, taAng])
        XCTAssertEqual(TypingLayout.saved(in: choices().layouts, defaults: defaults), taAng)
        XCTAssertFalse(toggle(taAng, false))
        XCTAssertEqual(TypingLayout.saved(in: choices().layouts, defaults: defaults), .english)
        XCTAssertFalse(choices().activePali)
        XCTAssertTrue(choices().paliSanskrit)
        XCTAssertFalse(toggle(.regional(.paO), true))
        XCTAssertTrue(choices().activePali)
        XCTAssertFalse(toggle(.regional(.paO), false))
        XCTAssertTrue(toggle(.english, false))
        XCTAssertEqual(choices().layouts, [.burmese])
        XCTAssertTrue(choices().activePali)
        XCTAssertTrue(toggle(.burmese, false))
        XCTAssertEqual(TypingLayout.saved(in: choices().layouts, defaults: defaults), .burmese)
        settings.burmeseEnabled = false
        settings.languages = ["unknown"]
        XCTAssertEqual(choices().layouts, [.burmese])
    }

    func testTaAngKeyboard() {
        let language = RegionalLanguage.taAng
        XCTAssertEqual(language.title, "ဟံမ်းတအာင်း")
        XCTAssertFalse(language.hasDictionary)
        XCTAssertTrue(language.fourRows)
        for numbers in [false, true] {
            for pali in [false, true] {
                let standard = KeyboardLayout.letters(.burmese, shift: false, numberRow: numbers, paliSanskrit: pali)
                let rows = language.rows(shift: false, numberRow: numbers, paliSanskrit: pali)
                XCTAssertEqual(rows[0].map(\.text), ["ဈ", "ဝ", "ဋ", "ဴ", "ော", "ဪ", "ရ", "ဂ", "ဟ", "၏"])
                XCTAssertEqual(rows[0][3].alternatives, ["ုံ"] + standard[0][3].alternatives)
                XCTAssertEqual(rows[1][8].text, "ႎ")
                XCTAssertEqual(rows[1][8].alternatives, ["သ"] + standard[1][8].alternatives)
                let shifted = language.rows(shift: true, numberRow: numbers, paliSanskrit: pali)
                XCTAssertEqual(shifted[0][3].text, numbers ? "င်္" : "၄")
                for (key, upper) in zip(rows.dropFirst().joined(), shifted.dropFirst().joined()) {
                    XCTAssertEqual(key.alternatives[key.defaultIndex], upper.text, key.text)
                }
                XCTAssertEqual(rows[2][5].alternatives, standard[2][5].alternatives + ["ႇ"])
                XCTAssertEqual(rows[2][7].alternatives, standard[2][7].alternatives)
                XCTAssertEqual(rows[2][9].alternatives, ["ႏ"] + standard[2][9].alternatives + ["ႈ"])
                XCTAssertEqual(rows[3][5].alternatives, ["ႇ"] + standard[3][5].alternatives)
                XCTAssertEqual(rows[3][7].alternatives, ["ႈ"] + standard[3][7].alternatives)
            }
        }
        for tone in ["ႇ", "ႈ", "ႏ"] {
            XCTAssertTrue(BurmeseComposition.canCompose(tone))
            XCTAssertEqual(run(["ေ", "ႎ", tone]), ("ႎေ" + tone).unicodeScalars.map(\.value))
        }
        XCTAssertEqual(run(["က", "ု", "ဴ", "ျ"]), "ကျဴု".unicodeScalars.map(\.value))
        XCTAssertEqual(run(["က", "ဲ", "ဴ", "ေ", "ႎ"]), "ကဴႎေ".unicodeScalars.map(\.value))
    }

    func testPaOTopRowAndShortcuts() {
        XCTAssertEqual(RegionalLanguage.paO.title, "ပအိုဝ်ႏ")
        XCTAssertFalse(RegionalLanguage.paO.hasDictionary)
        XCTAssertTrue(RegionalLanguage.paO.fourRows)
        for numbers in [false, true] {
            for pali in [false, true] {
                let standard = KeyboardLayout.letters(.burmese, shift: false, numberRow: numbers, paliSanskrit: pali)
                let rows = RegionalLanguage.paO.rows(shift: false, numberRow: numbers, paliSanskrit: pali)
                XCTAssertEqual(rows[0].map(\.text), ["ဈ", "ဝ", "ႏ", "ုံ", "ော", "ဪ", "ရ", "ဂ", "ဟ", "ꩻ"])
                XCTAssertEqual(rows.dropFirst().joined().map(\.text), standard.dropFirst().joined().map(\.text))
                XCTAssertEqual(rows.dropFirst().joined().map(\.alternatives), standard.dropFirst().joined().map(\.alternatives))
                for (i, key) in rows[0].enumerated() {
                    var expected = standard[0][i].alternatives
                    if i == 2 || i == 9 { expected.insert(standard[0][i].text, at: 0) }
                    if i == 6 || i == 7 {
                        expected.insert(i == 6 ? "့ႏ" : "ုဲ", at: expected.count - (numbers ? 0 : 1))
                    }
                    XCTAssertEqual(key.alternatives, expected)
                }
                let shifted = RegionalLanguage.paO.rows(shift: true, numberRow: numbers, paliSanskrit: pali)
                XCTAssertEqual(shifted[0].map(\.text), numbers ? KeyboardLayout.topShift : KeyboardLayout.shifted[0])
            }
        }
        for tone in ["ꩻ", "ႏ"] {
            XCTAssertTrue(BurmeseComposition.canCompose(tone))
            XCTAssertTrue(Language.isBurmeseWordScalar(tone.unicodeScalars.first!))
        }
        XCTAssertEqual(run(["န", "ီ", "ခ", "ွ", "ိ", "ု", "ꩻ", "ပ", "အ", "ို", "ဝ", "်", "ႏ"]),
                       "နီခွိုꩻပအိုဝ်ႏ".unicodeScalars.map(\.value))
        XCTAssertEqual(run(["က", "့ႏ", "က", "ုဲ"]), "က့ႏကုဲ".unicodeScalars.map(\.value))
        XCTAssertEqual(run(["က", "့", "ꩻ"]), "က့ꩻ".unicodeScalars.map(\.value))
    }

    func testReferenceLayout() {
        let rows = KeyboardLayout.letters(.burmese, shift: false)
        XCTAssertEqual(rows.map(\.count), [10,10,10,8])
        XCTAssertEqual(rows[0][3].alternatives[rows[0][3].defaultIndex], "ုံး")
        XCTAssertEqual(KeyboardLayout.shifted[2][3], "္")
        for row in rows.indices {
            for col in rows[row].indices {
                let key = rows[row][col]
                XCTAssertEqual(Set(key.alternatives).count, key.alternatives.count)
                let original = row == 0 ? KeyboardLayout.topHolds[col] : [KeyboardLayout.shifted[row][col]]
                XCTAssertTrue(key.alternatives.starts(with: original))
                XCTAssertEqual(key.defaultIndex, 0)
            }
        }
    }
}
