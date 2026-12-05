import CoreGraphics
import XCTest
@testable import MBoardCore

final class CoreTests: XCTestCase {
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
        XCTAssertFalse(needsSpace("hello ", "က", .burmese))
        XCTAssertFalse(needsSpace("hello", "က", .burmese, selection: "world"))
        XCTAssertFalse(needsSpace("က", "န", .burmese))
    }

    func testSpacebarDragStepsThroughVisibleCharactersAndReversesAtEdges() {
        let id = UUID()
        func context(_ before: String, _ after: String) -> HostContext {
            HostContext(document: id, before: before, after: after, selection: nil)
        }
        let syllable = "ကို"
        let emoji = "👩🏽‍💻"
        var drag = SpacebarCursorDrag(document: id, x: 100)
        XCTAssertEqual(drag.steps(to: 95, in: context(syllable + emoji, "")), 0)
        XCTAssertEqual(drag.steps(to: 90, in: context(syllable + emoji, "")), -1)
        XCTAssertEqual(drag.steps(to: 70, in: context(syllable, emoji)), -1)
        XCTAssertEqual(drag.steps(to: 50, in: context("", syllable + emoji)), 0)
        XCTAssertEqual(drag.steps(to: 70, in: context("", syllable + emoji)), 2)
        let other = HostContext(document: UUID(), before: "abc", after: "xyz", selection: nil)
        XCTAssertEqual(drag.steps(to: 10, in: other), 0)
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
        XCTAssertEqual(pair(context("123"), context("123 ")), ". ")
        XCTAssertEqual(pair(context("long paragraph"), context("paragraph ")), ". ")
        XCTAssertNil(pair(context("hello"), context("hello "), delay: 1))
        XCTAssertNil(pair(context("hello"), context("hello ", id: other)))
        XCTAssertNil(pair(context("hello"), context("hello ", selection: "selected")))
        XCTAssertNil(pair(context("hello", "there"), context("hello ", "elsewhere")))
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
    func testEnglishReferenceHolds() {
        let rows = KeyboardLayout.letters(.english, shift: false)
        XCTAssertEqual(rows.map(\.count), [10, 9, 7])
        for (key, expected) in [(rows[0][2], "é"), (rows[1][0], "à"), (KeyboardLayout.period, ",")] {
            XCTAssertEqual(key.alternatives[key.defaultIndex], expected)
        }
        XCTAssertTrue(rows[0][2].alternatives.contains("é"))
    }

    func testEnglishAccentsAndOptionalNumberRow() {
        for shift in [false, true] {
            let rows = KeyboardLayout.letters(.english, shift: shift)
            XCTAssertTrue(rows[0][6].alternatives.contains(shift ? "Ü" : "ü"))
            XCTAssertTrue(rows[1][1].alternatives.contains(shift ? "ẞ" : "ß"))
            XCTAssertTrue(rows[0][7].alternatives.contains(shift ? "İ" : "ı"))
            XCTAssertEqual(rows[0][2].alternatives[rows[0][2].defaultIndex], shift ? "É" : "é")
            for language in [Language.english, .burmese] {
                for key in KeyboardLayout.letters(language, shift: shift).joined() {
                    XCTAssertEqual(Set(key.alternatives).count, key.alternatives.count)
                    XCTAssertFalse(key.alternatives.contains { $0.contains(where: \.isNumber) })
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

    func testBurmeseNumberRowShiftOffersCharactersAndSymbols() {
        let base = KeyboardLayout.letters(.burmese, shift: false, numberRow: true)
        let shifted = KeyboardLayout.letters(.burmese, shift: true, numberRow: true)
        XCTAssertEqual(shifted.map(\.count), [10, 10, 10, 8])
        XCTAssertEqual(shifted[0].map(\.text), ["ဍ္ဎ", "ကျပ်", "ဋ္ဌ", "င်္", "ေါ", "ဩ", "ၒ", "ၔ", "ၐ", "၏"])
        for (key, original) in zip(shifted[0], base[0]) {
            XCTAssertEqual(key.text, original.alternatives.first ?? original.text)
            XCTAssertTrue(key.alternatives.isEmpty)
        }
        XCTAssertEqual(Array(shifted.dropFirst()).map { $0.map(\.text) },
                       Array(KeyboardLayout.shifted.dropFirst()))
        let numbers = KeyboardLayout.numberKeys(.burmese, punctuation: true)
        XCTAssertEqual(numbers.map(\.text).joined(), "!@#$%^&*()")
        XCTAssertTrue(numbers.allSatisfy { $0.alternatives.isEmpty })
        XCTAssertFalse((numbers + shifted.flatMap { $0 }).contains { $0.text.contains(where: \.isNumber) })
        XCTAssertEqual(KeyboardLayout.letters(.burmese, shift: true).map { $0.map(\.text) }, KeyboardLayout.shifted)
        for shift in [false, true] {
            XCTAssertEqual(KeyboardLayout.letters(.english, shift: shift, numberRow: true).map { $0.map(\.text) },
                           KeyboardLayout.letters(.english, shift: shift).map { $0.map(\.text) })
        }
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

    func testSavedClearThemeUsesItsStoredColorAndKeycaps() throws {
        let saved = #"{"id":"62956469-2DC1-49DB-978B-FF842573A143","name":"Night","rgb":255,"clearBackground":true,"showsKeycaps":false,"keyStyle":"dark"}"#
        let theme = try JSONDecoder().decode(CustomColorTheme.self, from: Data(saved.utf8))
        XCTAssertEqual(KeyboardTheme.custom(theme).id, "62956469-2DC1-49DB-978B-FF842573A143")
        XCTAssertEqual(theme.title, "Night")
        XCTAssertEqual(theme.rgb, 0x0000FF)
        XCTAssertFalse(theme.showsKeycaps)
        XCTAssertEqual(theme.keyStyle, .dark)
        XCTAssertEqual(theme.activeStyle, .auto)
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
        XCTAssertEqual(fresh.longPressDelay, .short)
        XCTAssertFalse(fresh.numberRow)
        XCTAssertEqual(fresh.keyboardHeight, .default)
        let migrated = KeyboardPreferences().activeChoices(legacy: legacy)
        XCTAssertEqual(migrated.capitalization, .off)
        XCTAssertTrue(migrated.keyAlternatives)

        // An existing app file contains only the original two choices.
        try Data(#"{"capitalization":"firstEnglishWord","keyAlternatives":false}"#.utf8).write(to: file)
        var preferences = KeyboardPreferences.load(from: file)
        var choices = preferences.activeChoices(legacy: legacy)
        XCTAssertEqual(choices.capitalization, .firstEnglishWord)
        XCTAssertFalse(choices.keyAlternatives)
        XCTAssertTrue(choices.numberRow)
        XCTAssertEqual(choices.keyboardHeight, .taller)

        XCTAssertEqual(choices.haptics, .off)
        XCTAssertEqual(choices.longPressDelay, .long)
        XCTAssertEqual(choices.alternateGesture, .longPress)
        XCTAssertFalse(choices.correctsAA)
        preferences.correctsAA = true
        preferences.alternateGesture = .doubleTap
        preferences.haptics = .alternatesOnly
        preferences.numberRow = false
        try preferences.save(to: file)
        choices = KeyboardPreferences.load(from: file).activeChoices(legacy: legacy)
        XCTAssertFalse(choices.numberRow)
        XCTAssertEqual(choices.keyboardHeight, .taller)
        XCTAssertEqual(choices.haptics, .alternatesOnly)
        XCTAssertTrue(choices.correctsAA)
        XCTAssertEqual(choices.alternateGesture, .doubleTap)
        XCTAssertEqual(choices.longPressDelay, .long)
        preferences.longPressDelay = .short
        preferences.keyboardHeight = .default
        try preferences.save(to: file)
        choices = KeyboardPreferences.load(from: file).activeChoices(legacy: legacy)
        XCTAssertEqual(choices.keyboardHeight, .default)
        XCTAssertFalse(choices.numberRow)
        XCTAssertEqual(choices.capitalization, .firstEnglishWord)
        XCTAssertFalse(choices.keyAlternatives)
        XCTAssertTrue(defaults.bool(forKey: "numberRow"))
        XCTAssertEqual(choices.longPressDelay, .short)
    }

    func testShanPanglongLayout() {
        let base = KeyboardLayout.letters(.shan, shift: false)
        let shifted = KeyboardLayout.letters(.shan, shift: true)
        XCTAssertEqual(base.map(\.count), [10, 10, 8])
        XCTAssertEqual(Language.shan.letterRowCount, base.count)
        XCTAssertEqual(base.map { $0.map(\.text) }, KeyboardLayout.shanBase)
        XCTAssertEqual(shifted.map { $0.map(\.text) }, KeyboardLayout.shanShifted)
        XCTAssertEqual(base[0].map(\.text).joined(), "ၸတၼမႄပၵငသၺ")
        for (key, alternate) in zip(base.joined(), KeyboardLayout.shanShifted.joined()) {
            XCTAssertEqual(key.alternatives, [alternate])
        }
        XCTAssertTrue(shifted.joined().allSatisfy(\.alternatives.isEmpty))
        XCTAssertEqual(KeyboardLayout.numberKeys(.shan, punctuation: false).map(\.text).joined(), "1234567890")
        XCTAssertEqual(Language(rawValue: "shn"), .shan)
        XCTAssertEqual(Language.shan.lettersLabel, "ၵၶ")
    }

    func testShanNeedsSpaceAfterLatinWord() {
        let context = HostContext(document: UUID(), before: "MBoard", after: "", selection: "")
        XCTAssertTrue(Language.shan.needsWordSpace(before: "ၵ", at: context))
        XCTAssertNil(NextWordContext(at: HostContext(document: UUID(), before: "မႂ်ႇ ", after: "", selection: ""),
                                     language: .shan, pendingEnglishSpace: false)?
                        .suggestions(shift: false, allCaps: false).first)
    }

    func testReferenceLayout() {
        let rows = KeyboardLayout.letters(.burmese, shift: false)
        XCTAssertEqual(rows.map(\.count), [10,10,10,8])
        XCTAssertEqual(rows[0][3].alternatives[rows[0][3].defaultIndex], "င်္")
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
