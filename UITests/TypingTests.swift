import CoreImage
import Network
import XCTest

extension XCUIApplication {
    func mboardTab(_ title: String) -> XCUIElement {
        if tabBars.firstMatch.exists { return tabBars.buttons[title] }
        // A floating iPad tab exposes nested buttons with the same label.
        return buttons.matching(identifier: title).firstMatch
    }

    func openKeyboardInformation() {
        let table = tables.firstMatch
        let info = table.cells["appInformation"]
        for _ in 0..<12 where !info.isHittable { table.swipeUp() }
        XCTAssertTrue(info.isHittable)
        info.tap()
    }
}

final class TypingTests: XCTestCase {
    private let translationSample = "ဒီနေ့ ရာသီဥတု အရမ်းကောင်းတယ်။ မနက်ဖြန် သူငယ်ချင်းတွေနဲ့ ပန်းခြံထဲမှာ လမ်းလျှောက်ဖို့ စီစဉ်ထားတယ်။ ပြီးရင် အားလုံးအတူတူ ထမင်းစားကြမယ်။ ညနေကျရင် အိမ်ပြန်လာမယ်။"

    func translationTestGroup() throws -> String {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"],
              TranslationModel(root: URL(fileURLWithPath: group)
                .appendingPathComponent("Library/Application Support/Translation/English")).installed else {
            throw XCTSkip("Requires a simulator with the shared English pack installed.")
        }
        return group
    }

    // Whole-sentence fixtures with independent reference translations. A
    // missing, duplicated or reordered section must fail even in the middle.
    private func longDraft(_ count: Int) -> (source: String, english: String) {
        let examples = [
            ("မနက်ဖြန် မနက်ကိုးနာရီမှာ တွေ့ကြမယ်။", "We will meet tomorrow at 9 am."),
            ("ဒီနေ့ ရုံးမသွားဘူး။", "I won't go to work today."),
            ("ရန်ကုန်ကနေ မန္တလေးကို သွားချင်ပါတယ်။", "I want to go from Yangon to Mandalay."),
            ("ကိုအောင်ကို ဖုန်းဆက်ပေးပါလား။", "Please call Ko Aung."),
            ("Zoom meeting ကို Friday မှာ လုပ်မယ်။", "Zoom meeting will be held on Friday."),
            ("ဒီဇင်ဘာလ ဆယ်ရက်နေ့မှာ ပြန်လာမယ်။", "He will return on December 10th.")
        ]
        let fill: (Int, [Int])
        switch count {
        case 500: fill = (17, [0, 1, 2, 1, 2, 3])
        case 1_000: fill = (39, [0, 1, 0, 1, 2, 1, 3])
        default: fill = (83, [0, 1, 0, 4, 1, 4])
        }
        let indices = (0..<fill.0).map { $0 % examples.count } + fill.1
        var source = "", english = ""
        for (i, index) in indices.enumerated() {
            let gap = i == 0 ? "" : (i.isMultiple(of: 7) ? "\n" : " ")
            source += gap + examples[index].0
            english += gap + examples[index].1
        }
        XCTAssertEqual(source.count, count)
        return (source, english)
    }

    private func checkAddedNotice(_ app: XCUIApplication, capture: Bool = false) {
        let notice = app.buttons["အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertFalse(notice.isEnabled)
        XCTAssertFalse(app.buttons["Undo translation"].exists)
        XCTAssertTrue(app.buttons["Space"].isHittable)
        if capture { captureComposition(app, "Add Below confirmation") }
    }

    func scrollTranslation(_ scroll: XCUIElement) {
        // Stop mid-result so the screenshot captures text at both edges.
        let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.66))
        let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.32))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func checkLongDraft(_ size: Int, extraSentence: Bool = false) throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        var sample = longDraft(size)
        if extraSentence {
            sample.source += " မနက်ဖြန် မနက်ကိုးနာရီမှာ တွေ့ကြမယ်။"
            sample.english += " We will meet tomorrow at 9 am."
            XCTAssertGreaterThan(sample.source.count, 2_000)
            XCTAssertFalse(TranslationDraft.oversized(sample.source))
        }
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = sample.source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertEqual(field.value as? String, sample.source)
        let typingTop = app.buttons["toolbarTranslate"].frame.minY
        var progressTop: CGFloat = 0
        let start = Date()
        app.buttons["toolbarTranslate"].tap()
        if size == 500 {
            XCTAssertTrue(app.staticTexts["translationProgress"].waitForExistence(timeout: 15))
            let close = app.buttons["cancelTranslation"]
            progressTop = close.frame.minY
            XCTAssertGreaterThanOrEqual(close.frame.height, 44)
            XCTAssertLessThan(close.frame.maxY, app.staticTexts["translationProgress"].frame.minY)
            XCTAssertFalse(app.buttons["copyTranslation"].exists)
            captureComposition(app, "Long translation progress")
        }
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 75), app.debugDescription)
        print("Long draft", size, "preview seconds", Date().timeIntervalSince(start))
        XCTAssertEqual(preview.label, sample.english)
        if size == 500 {
            let close = app.buttons["cancelTranslation"].frame
            let action = app.buttons["appendTranslation"].frame
            let initialHeight = action.maxY + 8 - (progressTop - 12)
            if app.frame.height > app.frame.width, app.frame.height >= 640, initialHeight <= 315 {
                XCTAssertEqual(progressTop - close.minY, 345 - initialHeight, accuracy: 2)
            }
            captureComposition(app, "Long toolbar preview")
            let scroll = app.scrollViews.containing(.staticText, identifier: "translationPreview").firstMatch
            let start = preview.frame.minY
            scrollTranslation(scroll)
            XCTAssertLessThan(preview.frame.minY, start)
            XCTAssertTrue(app.buttons["copyTranslation"].isHittable)
            XCTAssertTrue(app.buttons["cancelTranslation"].isHittable)
            XCTAssertEqual(app.buttons["cancelTranslation"].frame.minY, close.minY, accuracy: 1)
            XCTAssertEqual(app.buttons["appendTranslation"].frame.minY, action.minY, accuracy: 1)
            captureComposition(app, "Scrolled toolbar preview")
        }
        XCTAssertEqual(field.value as? String, sample.source)
        XCTAssertTrue(app.buttons["replaceTranslation"].exists)
        XCTAssertFalse(app.buttons["replaceTranslation"].isEnabled)
        app.buttons["appendTranslation"].tap()
        let appended = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", sample.source + "\n\n" + sample.english), object: field)
        wait(for: [appended], timeout: 35)
        checkAddedNotice(app, capture: size == 500)
        if size == 500 {
            XCTAssertEqual(app.buttons["toolbarTranslate"].frame.minY, typingTop, accuracy: 1)
            XCTAssertTrue(app.buttons["အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"].waitForNonExistence(timeout: 5))
        }
    }

    func testCancelLongTranslationScanRestoresEnd() throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let source = (0..<100).map { String(format: "%03d", $0) + " မြန်မာစာကို ရေးကြမယ်။" }.joined(separator: "\n")
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["toolbarTranslate"].tap()
        let cancel = app.buttons["cancelTranslationCapture"]
        let deadline = Date().addingTimeInterval(5)
        while !cancel.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.04) }
        XCTAssertTrue(cancel.exists)
        cancel.tap()
        XCTAssertTrue(app.buttons["key.က"].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, source)
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, source + "က")
    }

    func testCancelTranslationDuringDecodingAndRestart() throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let sample = longDraft(500)
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = sample.source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let translate = app.buttons["toolbarTranslate"]
        let preview = app.staticTexts["translationPreview"]
        let typingTop = translate.frame.minY
        for _ in 0..<3 {
            translate.tap()
            XCTAssertTrue(app.staticTexts["translationProgress"].waitForExistence(timeout: 15))
            XCTAssertFalse(preview.exists)
            app.buttons["cancelTranslation"].tap()
            XCTAssertTrue(translate.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, sample.source)
        }
        translate.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 75), app.debugDescription)
        XCTAssertEqual(preview.label, sample.english)
        app.buttons["cancelTranslation"].tap()
        XCTAssertTrue(translate.waitForExistence(timeout: 5))
        XCTAssertEqual(translate.frame.minY, typingTop, accuracy: 1)
        XCTAssertEqual(field.value as? String, sample.source)
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, sample.source + "က")
    }

    func testTallerKeepsLongTranslationAtTypingHeight() throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let sample = longDraft(500)
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = sample.source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        openKeyboardPreferences(in: app)
        let taller = preferenceChoice("keyboardHeight.taller", in: app)
        let restoreDefault = !taller.isSelected
        if restoreDefault { taller.tap() }
        returnToPractice(in: app)
        addTeardownBlock {
            guard restoreDefault else { return }
            if app.buttons["cancelTranslation"].exists { app.buttons["cancelTranslation"].tap() }
            self.openKeyboardPreferences(in: app)
            self.preferenceChoice("keyboardHeight.default", in: app).tap()
            self.returnToPractice(in: app)
        }
        let translate = app.buttons["toolbarTranslate"]
        let typingTop = translate.frame.minY
        translate.tap()
        XCTAssertTrue(app.staticTexts["translationProgress"].waitForExistence(timeout: 15))
        let close = app.buttons["cancelTranslation"]
        let progressTop = close.frame.minY
        XCTAssertTrue(app.staticTexts["translationPreview"].waitForExistence(timeout: 75))
        XCTAssertEqual(close.frame.minY, progressTop, accuracy: 1)
        close.tap()
        XCTAssertTrue(translate.waitForExistence(timeout: 5))
        XCTAssertEqual(translate.frame.minY, typingTop, accuracy: 1)
        XCTAssertEqual(field.value as? String, sample.source)
    }

    func testLongDraft500() throws { try checkLongDraft(500) }
    func testLongDraft1000() throws { try checkLongDraft(1_000) }
    func testLongDraft2000() throws { try checkLongDraft(2_000) }
    func testStackedDraftBeyond2000SwiftCharacters() throws { try checkLongDraft(2_000, extraSentence: true) }

    @MainActor func testPreserveOriginalWhenTranslationSpansSentences() async throws {
        let group = try translationTestGroup()
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        try enableDictationAccess(in: app)
        let source = "မနက်ဖြန်လာမယ် စောင့်ပေးပါနော်"
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for english in ["I'll come tomorrow. Please wait for me.", "I'll come tomorrow.\nPlease wait for me."] {
            XCTAssertEqual(field.value as? String, source)
            let request = try bridge.begin(includesWholeField: true, supportsLongDrafts: true)
            defer { bridge.finish(request) }
            var reply: TranslationBridge.Reply?
            for _ in 0..<50 {
                reply = bridge.takeReply(request)
                if reply != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(reply, .selected(source))
            try bridge.publish(english, for: request)
            let append = app.buttons["appendTranslation"]
            XCTAssertTrue(append.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["replaceTranslation"].isEnabled)
            if !english.contains("\n") {
                app.buttons["cancelTranslation"].tap()
                continue
            }
            append.tap()
            checkAddedNotice(app)
            XCTAssertEqual(field.value as? String, source + "\n\n" + english)
        }
    }

    @MainActor func testLongShortcutPreviewAndBlankLine() async throws {
        let group = try translationTestGroup()
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        let sample = longDraft(2_000)
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        try enableDictationAccess(in: app)
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = sample.source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertEqual(field.value as? String, sample.source)
        let request = try bridge.begin(includesWholeField: true, supportsLongDrafts: true)
        defer { bridge.finish(request) }
        var reply: TranslationBridge.Reply?
        for _ in 0..<250 {
            reply = bridge.takeReply(request)
            if reply != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(bridge.isReading(request))
        XCTAssertEqual(reply, .selected(sample.source))
        try bridge.publish(sample.english, for: request)
        let append = app.buttons["appendTranslation"]
        XCTAssertTrue(append.waitForExistence(timeout: 5))
        XCTAssertTrue(bridge.wasReceived(request))
        XCTAssertTrue(app.buttons["replaceTranslation"].exists)
        XCTAssertFalse(app.buttons["replaceTranslation"].isEnabled)
        let preview = app.staticTexts["translationPreview"]
        XCTAssertEqual(preview.label, sample.english)
        let copy = app.buttons["copyTranslation"]
        XCTAssertTrue(copy.isHittable)
        let scroll = app.scrollViews.containing(.staticText, identifier: "translationPreview").firstMatch
        XCTAssertEqual(preview.frame.minY - scroll.frame.minY, 10, accuracy: 1)
        XCTAssertGreaterThan(scroll.frame.minY, copy.frame.maxY)
        XCTAssertLessThan(scroll.frame.maxY, append.frame.minY)
        captureComposition(app, "Long shortcut preview")
        let start = preview.frame.minY
        scrollTranslation(scroll)
        XCTAssertLessThan(preview.frame.minY, start)
        captureComposition(app, "Scrolled shortcut preview")
        copy.tap()
        XCTAssertEqual(copy.label, "Translation copied")
        XCTAssertEqual(field.value as? String, sample.source)
        XCTAssertEqual(preview.label, sample.english)
        XCTAssertTrue(append.isHittable)
        append.tap()
        let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", sample.source + "\n\n" + sample.english), object: field)
        await fulfillment(of: [added], timeout: 25)
        checkAddedNotice(app)
        app.buttons["key.က"].tap()
        XCTAssertFalse(app.buttons["အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"].exists)
    }

    @MainActor func testMultiSentenceTranslation() async throws {
        let group = try translationTestGroup()
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        continueAfterFailure = false
        let sample = translationSample + " ဒီတစ်ခါတော့ အချိန်နည်းနည်းပိုရလို့ စိတ်အေးအေးနဲ့ နားနိုင်မယ်။ နောက်တစ်ပတ်လည်း ပြန်သွားချင်တယ်။"
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        try enableDictationAccess(in: app)
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = sample
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertEqual(field.value as? String, sample)
        let button = app.buttons["toolbarTranslate"]
        button.tap()
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15), app.debugDescription)
        let output = preview.label
        XCTAssertEqual(field.value as? String, sample)
        XCTAssertTrue(app.buttons["replaceTranslation"].exists)
        app.buttons["appendTranslation"].tap()
        let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", sample + "\n\n" + output), object: field)
        await fulfillment(of: [added], timeout: 5)
        XCTAssertFalse(app.buttons["Undo translation"].waitForExistence(timeout: 1))

        // Start the shortcut with the same original in a fresh field.
        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("Burmese", in: app)
        let request = try bridge.begin(includesWholeField: true)
        defer { bridge.finish(request) }
        var reply: TranslationBridge.Reply?
        for _ in 0..<35 {
            reply = bridge.takeReply(request)
            if reply != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(reply, .selected(sample))
        try bridge.publish("First sentence. Second sentence. Third sentence. Last sentence.", for: request)
        XCTAssertTrue(app.buttons["appendTranslation"].waitForExistence(timeout: 5))
        app.buttons["appendTranslation"].tap()
        let combined = sample + "\n\nFirst sentence. Second sentence. Third sentence. Last sentence."
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", combined), object: field)], timeout: 5)
        XCTAssertFalse(app.buttons["Undo translation"].waitForExistence(timeout: 1))
    }

    private func continuousDraft(_ size: Int) -> String {
        let phrase: String
        switch size {
        case 241: phrase = "အခါခါ အလကား လာရတာပါ "
        case 300: phrase = "မမ က အလကား ရတာပါ "
        default: phrase = "ရန်ကုန်ကနေ မန္တလေးကို သွားချင်ပါတယ် မနက်ဖြန် မနက်ကိုးနာရီမှာ တွေ့ကြမယ် "
        }
        return String(String(repeating: phrase, count: size / phrase.count + 1).prefix(size - 1)) + "က"
    }

    private func checkContinuousDraft(_ size: Int, numberedList: Bool = false) throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let sample: String
        if size > 2_000 {
            sample = (0..<100).map { String(format: "%03d", $0) + String(repeating: "က", count: 17) }.joined() + "က"
        } else if numberedList {
            let numbers = (1...65).map { String(format: "%03d", $0) }.joined(separator: ", ")
            // Measure the boundary in written units. စာရင်း occupies more
            // Swift characters than the two syllables shown to the user.
            sample = TranslationDraft.Units(("စာရင်း " + numbers)[...]).prefix(size).joined()
        } else {
            sample = continuousDraft(size)
        }
        XCTAssertEqual(numberedList ? Array(TranslationDraft.Units(sample[...])).count : sample.count, size)
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = sample
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertEqual(field.value as? String, sample)
        app.buttons["toolbarTranslate"].tap()
        if size > 2_000 {
            XCTAssertTrue(app.buttons["စာလုံးရေ ၂၀၀၀ အထိသာရပါသည်"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["replaceTranslation"].exists)
            XCTAssertFalse(app.buttons["appendTranslation"].exists)
            XCTAssertEqual(field.value as? String, sample)
            return
        }
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 80))
        let output = preview.label
        XCTAssertFalse(output.isEmpty)
        XCTAssertNotEqual(output, sample)
        XCTAssertEqual(field.value as? String, sample)
        XCTAssertTrue(app.buttons["replaceTranslation"].exists)
        app.buttons["appendTranslation"].tap()
        let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", sample + "\n\n" + output), object: field)
        wait(for: [added], timeout: 30)
        checkAddedNotice(app)
    }

    func testVisibleLongListUsesAddBelow() throws { try checkContinuousDraft(241, numberedList: true) }
    func testContinuousDraft241() throws { try checkContinuousDraft(241) }
    func testContinuousDraft300() throws { try checkContinuousDraft(300) }
    func testContinuousDraft500() throws { try checkContinuousDraft(500) }
    func testContinuousDraft1000() throws { try checkContinuousDraft(1_000) }
    func testContinuousDraft2000() throws { try checkContinuousDraft(2_000) }
    func testOversizedDraftRefused() throws { try checkContinuousDraft(2_001) }

    func testLongDraftWithTrailingBlankLine() throws {
        try checkDraftAtEnd(longDraft(2_000).source + "\n\n", overLimit: false)
    }

    func testOversizedDraftAcrossParagraphs() throws {
        let draft = (0..<180).map { String(format: "%03d", $0) + " မြန်မာစာကို ရေးကြမယ်။\n" }.joined()
        try checkDraftAtEnd(draft, overLimit: true)
    }

    func testShortMultilineDraftUsesAddBelow() throws {
        try checkDraftAtEnd("ဒီနေ့\nလာမယ်", overLimit: false)
    }

    func testMultilinePreviewAndInsertionPreserveBlankLines() throws {
        let source = "မင်္ဂလာပါ။ နေကောင်းလား။\nဒီနေ့ ရုံးမသွားဘူး။\n\nကိုအောင်ကို ဖုန်းဆက်ပေးပါလား။"
        let english = "Hello. How are you doing?\nI won't go to work today.\n\nPlease call Ko Aung."
        try checkDraftAtEnd(source, overLimit: false, expectedEnglish: english)
    }

    private func checkDraftAtEnd(_ draft: String, overLimit: Bool, expectedEnglish: String? = nil) throws {
        _ = try translationTestGroup()
        XCTAssertEqual(TranslationDraft.oversized(draft), overLimit)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = draft
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertEqual(field.value as? String, draft)
        app.buttons["toolbarTranslate"].tap()
        let expected = app.buttons[overLimit ? "စာလုံးရေ ၂၀၀၀ အထိသာရပါသည်" : "appendTranslation"]
        let failed = app.buttons["စာကိုဖတ်လို့မရပါ၊ ပြန်စမ်းကြည့်ပါ"]
        let deadline = Date().addingTimeInterval(overLimit ? 24 : 75)
        while !expected.exists && !failed.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertFalse(failed.exists)
        XCTAssertTrue(expected.exists)
        XCTAssertEqual(app.buttons["replaceTranslation"].exists, !overLimit)
        XCTAssertEqual(field.value as? String, draft)
        if let expectedEnglish {
            XCTAssertEqual(app.staticTexts["translationPreview"].label, expectedEnglish)
            expected.tap()
            let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", draft + "\n\n" + expectedEnglish), object: field)
            wait(for: [added], timeout: 10)
            checkAddedNotice(app)
        } else if !overLimit { app.buttons["cancelTranslation"].tap() }
    }

    func testHighlightedTranslationIsRefusedWithoutEditing() throws {
        let app = XCUIApplication()
        _ = try translationTestGroup()
        let sample = translationSample
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = sample
        app.launchEnvironment["MBOARD_TEST_RANGE"] = "all"
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["toolbarTranslate"].tap()
        XCTAssertTrue(app.buttons["Select မလုပ်ဘဲ တစ်ချက်တို့ပြီး ပြန်စမ်းပါ"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["replaceTranslation"].exists)
        XCTAssertFalse(app.buttons["appendTranslation"].exists)
        XCTAssertEqual(field.value as? String, sample)
    }

    func testVisibleShortDraftInSafari() throws {
        XCUIApplication().launch()
        try checkSafariDraft("ဒီနေ့ ရုံးမသွားဘူး။", replace: true)
    }

    func testMultiSentenceTranslationInSafari() throws {
        try checkSafariDraft(translationSample)
    }

    func testLongDraft2000InSafari() throws {
        let sample = longDraft(2_000)
        XCUIApplication().launch()
        try checkSafariDraft(sample.source, expected: sample.english)
    }

    private func openSafariDraft(_ translationSample: String) throws -> (XCUIApplication, XCUIElement) {
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>textarea{font:18px system-ui;width:95%;height:90px}</style>
        <textarea aria-label="Draft" onclick="this.setSelectionRange(this.value.length,this.value.length)">\(translationSample)</textarea>
        <textarea aria-label="Limited draft" maxlength="\(translationSample.utf16.count + 5)"
            onclick="this.setSelectionRange(this.value.length,this.value.length)">\(translationSample)</textarea>
        """
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "Safari typing fixture")
        let ready = expectation(description: "Local form is available")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, error in
                guard error == nil else { connection.cancel(); return }
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n" + html
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        addTeardownBlock { listener.cancel() }
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.terminate()
        safari.open(try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)/")))
        let field = safari.textViews["Draft"]
        XCTAssertTrue(field.waitForExistence(timeout: 12))
        field.tap()
        selectKeyboard("Burmese", in: safari)
        return (safari, field)
    }

    private func checkSafariDraft(_ translationSample: String, expected: String? = nil, replace: Bool = false) throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let (safari, field) = try openSafariDraft(translationSample)
        let button = safari.buttons["toolbarTranslate"]
        button.tap()
        let preview = safari.staticTexts["translationPreview"]
        if expected != nil || replace {
            let failed = safari.buttons["စာကိုဖတ်လို့မရပါ၊ ပြန်စမ်းကြည့်ပါ"]
            let end = Date().addingTimeInterval(75)
            while !preview.exists && !failed.exists && Date() < end { Thread.sleep(forTimeInterval: 0.4) }
            XCTAssertFalse(failed.exists)
        }
        XCTAssertTrue(preview.waitForExistence(timeout: expected == nil ? 25 : 1), safari.debugDescription)
        let original = try XCTUnwrap(field.value as? String)
        let output = preview.label
        XCTAssertEqual(original, translationSample)
        if replace {
            XCTAssertTrue(safari.buttons["replaceTranslation"].exists)
            safari.buttons["replaceTranslation"].tap()
            let undo = safari.buttons["speechPreview"]
            XCTAssertTrue(undo.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, output)
            XCTAssertEqual(undo.label, "Undo translation")
            undo.tap()
            XCTAssertEqual(field.value as? String, original)
            let restricted = safari.textViews["Limited draft"]
            restricted.tap()
            button.tap()
            XCTAssertTrue(preview.waitForExistence(timeout: 15))
            safari.buttons["replaceTranslation"].tap()
            XCTAssertTrue(safari.buttons["အစားထိုး၍ မရပါ။ မူရင်းစာကို စစ်ဆေးပါ"].waitForExistence(timeout: 5))
            XCTAssertEqual(restricted.value as? String, original)
            XCTAssertFalse(safari.buttons["Undo translation"].exists)
            return
        }
        if let expected { XCTAssertEqual(output, expected) }
        XCTAssertTrue(safari.buttons["replaceTranslation"].exists)
        safari.buttons["appendTranslation"].tap()
        let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original + "\n\n" + output), object: field)
        wait(for: [added], timeout: 25)
        XCTAssertEqual(field.value as? String, original + "\n\n" + output)
        XCTAssertFalse(safari.buttons["Undo translation"].exists)
        if expected != nil { return }

        // The second field has room for only five additional UTF-16 units.
        let restricted = safari.textViews["Limited draft"]
        restricted.tap()
        button.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        safari.buttons["appendTranslation"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        let limited = try XCTUnwrap(restricted.value as? String)
        XCTAssertTrue(limited.hasPrefix(original))
        XCTAssertLessThanOrEqual(limited.utf16.count, original.utf16.count + 5)
        XCTAssertFalse(safari.buttons["Undo translation"].exists)
    }

    /// Opt-in capture of the shipping typing and emoji UI with invented sample text.
    func testCaptureAppStoreScreenshots() throws {
        let appearance = ProcessInfo.processInfo.environment["MBOARD_STORE_APPEARANCE"]
        try XCTSkipUnless(appearance == "light" || appearance == "dark", "App Store asset capture only")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for letter in ["h", "e", "l", "l", "o"] {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + letter)).firstMatch.tap()
        }
        app.buttons["Space"].tap()
        selectKeyboard("Burmese", in: app)
        for letter in ["မ", "ြ", "န", "်", "မ", "ာ"] { app.buttons["key." + letter].tap() }
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, "Hello မြန်မာ ")
        XCTAssertTrue(app.buttons["speechMic"].exists)
        captureComposition(app, appearance == "dark" ? "02-burmese-dark" : "01-burmese-light")
        if appearance == "light" {
            openEmoji(in: app)
            XCTAssertTrue(app.buttons["emoji.search.query"].waitForExistence(timeout: 4))
            captureComposition(app, "03-emoji")
            app.terminate()
            let notes = ["မနက်ဖြန် မနက်ကိုးနာရီမှာ တွေ့ကြမယ်။", "ဒီနေ့ စာကြည့်တိုက်မှာ စာအုပ်အသစ်တစ်အုပ် ဖတ်ခဲ့တယ်။",
                         "ဈေးသွားရင် သစ်သီးနဲ့ ဟင်းသီးဟင်းရွက် ဝယ်ခဲ့ပါ။", "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။"]
            let newest = try XCTUnwrap(Calendar.current.date(bySettingHour: 9, minute: 40, second: 0, of: Date()))
            let entries: [[String: Any]] = notes.enumerated().map { index, text in
                ["id": UUID().uuidString, "text": text,
                 "created": newest.timeIntervalSinceReferenceDate - Double(index) * 86_400]
            }
            app.launchArguments = ["-lastMBoardTab", "notes"]
            app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = String(
                decoding: try JSONSerialization.data(withJSONObject: entries), as: UTF8.self)
            app.launch()
            XCTAssertTrue(app.staticTexts["transcript"].firstMatch.waitForExistence(timeout: 5))
            captureComposition(app, "04-voice-notes")
        }
    }

    @MainActor func testCaptureStoreTranslation() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MBOARD_STORE_APPEARANCE"] == "light")
        let group = try XCTUnwrap(ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"])
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for key in ["ေ", "န", "က", "ော", "င", "်", "း", "လ", "ာ", "း"] {
            app.buttons["key." + key].tap()
        }
        XCTAssertEqual(field.value as? String, "နေကောင်းလား")
        let request = try bridge.begin(includesWholeField: true)
        defer { bridge.finish(request) }
        XCTAssertTrue(app.buttons["speechPreview"].waitForExistence(timeout: 5))
        XCTAssertEqual(bridge.takeReply(request), .selected("နေကောင်းလား"))
        try bridge.publish("How are you?", for: request)
        XCTAssertTrue(app.buttons["replaceTranslation"].waitForExistence(timeout: 5))
        captureComposition(app, "05-translation")
        app.buttons["cancelTranslation"].tap()
    }

    private func installTextReplacementFixtures(_ fixtures: [(String, String)]) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.terminate()
        func openReplacements() {
            settings.activate()
            if settings.buttons["Save"].exists { settings.navigationBars.firstMatch.buttons.firstMatch.tap() }
            if !settings.navigationBars["Text Replacement"].waitForExistence(timeout: 1) {
                if settings.navigationBars["Keyboards"].exists { settings.buttons["BackButton"].tap() }
                let general = settings.cells.containing(.staticText, identifier: "General").firstMatch
                if general.exists { general.tap() }
                let keyboard = settings.cells.containing(.staticText, identifier: "Keyboard").firstMatch
                if settings.navigationBars["General"].exists {
                    for _ in 0..<4 where !keyboard.isHittable { settings.swipeUp() }
                }
                if keyboard.exists { keyboard.tap() }
                let replacements = settings.cells.containing(.staticText, identifier: "Text Replacement").firstMatch
                XCTAssertTrue(replacements.waitForExistence(timeout: 3), settings.debugDescription)
                replacements.tap()
            }
            XCTAssertTrue(settings.navigationBars["Text Replacement"].waitForExistence(timeout: 8), settings.debugDescription)
        }
        openReplacements()
        for (input, output) in fixtures {
            // Clean up only this fixture's entries after an interrupted run.
            let previousRow = settings.cells.containing(.staticText, identifier: output).firstMatch
            while previousRow.exists {
                previousRow.swipeLeft()
                settings.buttons["Delete"].firstMatch.tap()
            }
            settings.buttons["Add"].tap()
            let phraseField = settings.textFields["Phrase"]
            XCTAssertTrue(phraseField.waitForExistence(timeout: 3), settings.debugDescription)
            phraseField.tap()
            if settings.buttons["MBoard Menu"].exists {
                settings.buttons["Next keyboard"].firstMatch.press(forDuration: 0.8)
                let systemEnglish = settings.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'English (US)' ")).firstMatch
                XCTAssertTrue(systemEnglish.waitForExistence(timeout: 3), settings.debugDescription)
                systemEnglish.tap()
            }
            phraseField.typeText(output)
            XCTAssertEqual(phraseField.value as? String, output)
            settings.textFields["Shortcut"].tap()
            settings.textFields["Shortcut"].typeText(input)
            XCTAssertEqual(settings.textFields["Shortcut"].value as? String, input)
            settings.buttons["Save"].tap()
            addTeardownBlock {
                openReplacements()
                let row = settings.cells.containing(.staticText, identifier: output).firstMatch
                if row.waitForExistence(timeout: 3) {
                    row.swipeLeft()
                    settings.buttons["Delete"].firstMatch.tap()
                }
            }
        }
    }

    private func visibleMenuItem(_ title: String, in app: XCUIApplication) -> XCUIElement {
        // UIKit includes the subtitle in the accessibility label of a menu action.
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND identifier != 'hideKeyboard' AND identifier != 'toolbarThemes'", title)).firstMatch
        // Native menus may scroll on compact keyboard heights.
        for _ in 0..<4 {
            if item.exists && item.isHittable { return item }
            // The host's Cut/Copy menu can coexist with the keyboard menu.
            // Its collection uses menu items; our settings list contains buttons.
            guard let menu = app.collectionViews.allElementsBoundByIndex.first(where: {
                $0.buttons.firstMatch.exists
            }) else { break }
            // Native menu AX bounds include content clipped by the keyboard.
            // Start well inside the visible area instead of the usual bottom edge.
            menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(
                forDuration: 0.01, thenDragTo: menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
        }
        XCTAssertTrue(item.waitForExistence(timeout: 3), title)
        XCTAssertTrue(item.isHittable, title)
        return item
    }

    func menuChoice(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["MBoard Menu"].tap()
        return visibleMenuItem(title, in: app)
    }

    private func toggleNumberRow(in app: XCUIApplication) {
        setNumberRow(enabled: nil, in: app)
    }

    @discardableResult
    private func setNumberRow(enabled: Bool?, in app: XCUIApplication) -> Bool {
        openKeyboardPreferences(in: app)
        let previous = preferenceChoice("numberRow.on", in: app).isSelected
        let target = enabled ?? !previous
        preferenceChoice(target ? "numberRow.on" : "numberRow.off", in: app).tap()
        returnToPractice(in: app)
        return previous
    }

    @discardableResult
    private func setMenuChoice(_ title: String, enabled: Bool, in app: XCUIApplication) -> Bool {
        let choice = self.menuChoice(title, in: app)
        let previous = choice.isSelected
        // Choosing a row dismisses the menu without moving the host's caret.
        choice.tap()
        if previous == enabled {
            self.menuChoice(title, in: app).tap()
        }
        return previous
    }

    @discardableResult
    private func selectLongPressDelay(_ delay: String, in app: XCUIApplication) -> String {
        openKeyboardPreferences(in: app)
        let previous = ["short", "normal", "long"].first {
            preferenceChoice("longPressDelay." + $0, in: app).isSelected
        }
        XCTAssertNotNil(previous)
        let choice = preferenceChoice("longPressDelay." + delay, in: app)
        choice.tap()
        XCTAssertTrue(choice.isSelected)
        returnToPractice(in: app)
        return previous ?? "short"
    }

    private func openKeyboardPreferences(in app: XCUIApplication) {
        app.navigationBars.firstMatch.buttons["openKeyboardPreferences"].tap()
        XCTAssertTrue(app.navigationBars["Keyboard Preferences"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForNonExistence(timeout: 3))
    }

    private func openTypingTips(in app: XCUIApplication) {
        app.openKeyboardInformation()
        let tips = app.buttons["openTypingTips"]
        XCTAssertTrue(tips.waitForExistence(timeout: 4))
        tips.tap()
        XCTAssertTrue(app.navigationBars["Typing Tips"].waitForExistence(timeout: 3))
    }

    private func preferenceChoice(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let table = app.tables["keyboardPreferences"]
        let choice = table.descendants(matching: .any)[identifier]
        for _ in 0..<4 where !choice.isHittable {
            if choice.exists, !choice.frame.isEmpty {
                // A full swipe can skip past the same row in both directions in landscape.
                let distance = (choice.frame.midY - table.frame.midY) / table.frame.height
                let drag = min(0.65, max(-0.65, distance))
                let from = table.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 + drag / 2))
                let to = table.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 - drag / 2))
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
            } else if identifier.hasPrefix("capitalization.") {
                table.swipeDown()
            } else {
                table.swipeUp()
            }
        }
        XCTAssertTrue(choice.isHittable, identifier)
        return choice
    }

    private func returnToPractice(in app: XCUIApplication, language: String? = nil) {
        app.navigationBars["Keyboard Preferences"].buttons["closeKeyboardPreferences"].tap()
        // These tests type one line. Tap past its end to place the caret where
        // typing should resume after the practice field regains focus.
        let field = app.textViews["practice"]
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 24)).tap()
        if let language { selectKeyboard(language, in: app) }
        else { XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 5)) }
    }

    @discardableResult
    private func setCapitalization(_ style: String, in app: XCUIApplication) -> String {
        openKeyboardPreferences(in: app)
        let previous = CapitalizationStyle.allCases.map(\.rawValue).first {
            preferenceChoice("capitalization." + $0, in: app).isSelected
        }
        XCTAssertNotNil(previous)
        let choice = preferenceChoice("capitalization." + style, in: app)
        choice.tap()
        XCTAssertTrue(choice.isSelected)
        returnToPractice(in: app, language: "English")
        return previous ?? KeyboardPreferences.defaultCapitalization.rawValue
    }

    func testAcceptedTextReplacementPreservesSavedCaseOnSeparators() throws {
        continueAfterFailure = false
        let literalShortcut = "mbraw", literalPhrase = "keep i"
        installTextReplacementFixtures([(literalShortcut, literalPhrase)])
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let oldAutomatic = setMenuChoice("Auto Text Replacement", enabled: false, in: app)
        let oldSuggestions = setMenuChoice("Word Suggestions", enabled: true, in: app)
        // An accepted saved spelling must survive the next separator even when
        // automatic pronoun capitalization would normally change its final i.
        let oldCapitalization = setCapitalization("everyEnglishWord", in: app)
        addTeardownBlock {
            app.activate()
            field.tap()
            self.setMenuChoice("Auto Text Replacement", enabled: oldAutomatic, in: app)
            self.setMenuChoice("Word Suggestions", enabled: oldSuggestions, in: app)
            self.setCapitalization(oldCapitalization, in: app)
        }
        for separator in ["Space", "key.."] {
            for key in literalShortcut {
                app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(key))).firstMatch.tap()
            }
            let literal = app.buttons["completion." + literalPhrase]
            XCTAssertTrue(literal.waitForExistence(timeout: 3))
            literal.tap()
            let accepted = try XCTUnwrap(field.value as? String)
            app.buttons[separator].tap()
            XCTAssertEqual(field.value as? String, accepted + (separator == "Space" ? " " : "."))
            if separator != "Space" { app.buttons["Space"].tap() }
        }
    }

    func testSystemTextReplacementSuggestions() throws {
        continueAfterFailure = false
        let shortcut = "mbtrq", phrase = "MBoard replacement 🥰"
        let burmeseShortcut = "ကခဂ", burmesePhrase = "MBoard မြန်မာ 🥰"
        installTextReplacementFixtures([(shortcut, phrase), (burmeseShortcut, burmesePhrase)])

        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let oldAutomatic = setMenuChoice("Auto Text Replacement", enabled: false, in: app)
        addTeardownBlock {
            app.activate()
            field.tap()
            self.selectKeyboard("English", in: app)
            self.setMenuChoice("Auto Text Replacement", enabled: oldAutomatic, in: app)
        }
        func typeShortcut() {
            for key in shortcut {
                app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(key))).firstMatch.tap()
            }
        }
        typeShortcut()
        let expansion = app.buttons["completion." + phrase]
        let initiallyEnabled = expansion.waitForExistence(timeout: 5)
        if !initiallyEnabled {
            self.menuChoice("Word Suggestions", in: app).tap()
        }
        addTeardownBlock {
            if !initiallyEnabled {
                app.activate()
                field.tap()
                self.menuChoice("Word Suggestions", in: app).tap()
            }
        }
        XCTAssertTrue(expansion.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual((field.value as? String)?.lowercased(), shortcut)
        XCTAssertEqual(expansion.frame.midX, field.frame.midX, accuracy: 3)
        expansion.tap()
        XCTAssertEqual(field.value as? String, phrase)
        app.buttons["Space"].tap()
        typeShortcut()
        XCTAssertTrue(expansion.waitForExistence(timeout: 3))
        app.buttons["Space"].tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), phrase.lowercased() + " " + shortcut + " ")
        typeShortcut()
        XCTAssertTrue(expansion.waitForExistence(timeout: 3))
        let keep = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "completion." + shortcut)).firstMatch
        XCTAssertGreaterThan(keep.frame.midX, expansion.frame.midX)
        keep.tap()
        XCTAssertTrue(expansion.waitForNonExistence(timeout: 2))
        app.buttons["Space"].tap()
        typeShortcut()
        app.buttons["Switch to Burmese"].tap()
        XCTAssertTrue(expansion.waitForExistence(timeout: 3))
        expansion.tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), phrase.lowercased() + " " + shortcut + " " + shortcut + " " + phrase.lowercased())
        app.buttons["Space"].tap()
        for key in ["က", "ခ", "ဂ"] { app.buttons["key." + key].tap() }
        let burmeseExpansion = app.buttons["completion." + burmesePhrase]
        XCTAssertTrue(burmeseExpansion.waitForExistence(timeout: 3))
        burmeseExpansion.tap()
        XCTAssertTrue((field.value as? String)?.hasSuffix(burmesePhrase) == true)
        captureComposition(app, "System text replacement")

        // Disable and re-enable suggestions at the same caret.
        app.buttons["Space"].tap()
        app.buttons["Switch to English"].tap()
        typeShortcut()
        XCTAssertTrue(expansion.waitForExistence(timeout: 3))
        self.menuChoice("Word Suggestions", in: app).tap()
        XCTAssertTrue(expansion.waitForNonExistence(timeout: 2))
        self.menuChoice("Word Suggestions", in: app).tap()
        XCTAssertTrue(expansion.waitForExistence(timeout: 5))

        app.buttons["Space"].tap()
        setMenuChoice("Auto Text Replacement", enabled: true, in: app)
        app.buttons["Switch to Burmese"].tap()
        for key in ["က", "ခ", "ဂ"] { app.buttons["key." + key].tap() }
        let beforeBurmeseExpansion = try XCTUnwrap(field.value as? String)
        app.buttons["Space"].tap()
        XCTAssertTrue((field.value as? String)?.hasSuffix(burmesePhrase + " ") == true)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, beforeBurmeseExpansion)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, beforeBurmeseExpansion + " ")
        setMenuChoice("Auto Text Replacement", enabled: false, in: app)

        let html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>input,textarea{font:22px system-ui;width:90%;padding:10px;margin:15px 0}</style>
        <textarea aria-label="Replacement text" onclick="this.setSelectionRange(this.value.length,this.value.length)">\(burmeseShortcut)</textarea>
        <input aria-label="Limited replacement" maxlength="5" value="\(shortcut)" onclick="this.setSelectionRange(this.value.length,this.value.length)">
        """
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "Text replacement form")
        let ready = expectation(description: "Text replacement form is available")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, error in
                guard error == nil else { connection.cancel(); return }
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n" + html
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        addTeardownBlock { listener.cancel() }
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.open(try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)/")))
        let webField = safari.textViews["Replacement text"]
        XCTAssertTrue(webField.waitForExistence(timeout: 10))
        webField.tap()
        selectKeyboard("Burmese", in: safari)
        let webExpansion = safari.buttons["completion." + burmesePhrase]
        XCTAssertTrue(webExpansion.waitForExistence(timeout: 5))
        webExpansion.tap()
        XCTAssertEqual(webField.value as? String, burmesePhrase)
        let limited = safari.textFields["Limited replacement"]
        limited.tap()
        selectKeyboard("English", in: safari)
        let limitedExpansion = safari.buttons["completion." + phrase]
        XCTAssertTrue(limitedExpansion.waitForExistence(timeout: 5))
        limitedExpansion.tap()
        // WebKit reports the full requested phrase through the proxy even
        // though HTML maxlength clips the actual value. Respect the host's
        // limit; the extension cannot verify an atomic rollback in this case.
        XCTAssertEqual(limited.value as? String, "MBoar")
        XCTAssertEqual(webField.value as? String, burmesePhrase)
        captureComposition(safari, "Length-limited host clips replacement")
    }

    func testAutomaticTextReplacementInteractions() throws {
        continueAfterFailure = false
        let shortcut = "mbaut", phrase = "MBoard automatic phrase"
        installTextReplacementFixtures([(shortcut, phrase), ("mbdsp", "MBoard double space"), ("hello", "MBoard greeting")])
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let oldAutomatic = setMenuChoice("Auto Text Replacement", enabled: true, in: app)
        let oldSuggestions = setMenuChoice("Word Suggestions", enabled: true, in: app)
        addTeardownBlock {
            app.activate()
            field.tap()
            self.selectKeyboard("English", in: app)
            self.setMenuChoice("Auto Text Replacement", enabled: oldAutomatic, in: app)
            self.setMenuChoice("Word Suggestions", enabled: oldSuggestions, in: app)
        }
        func type(_ word: String, in host: XCUIApplication) {
            for key in word {
                host.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(key))).firstMatch.tap()
            }
        }
        type(shortcut, in: app)
        XCTAssertTrue(app.buttons["completion." + phrase].waitForExistence(timeout: 5))
        let original = try XCTUnwrap(field.value as? String)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, phrase + " ")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, original)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, original + " ")

        // Direct punctuation and Return preserve the typed shortcut.
        type(shortcut, in: app)
        app.buttons["key." + "."].tap()
        XCTAssertTrue((field.value as? String)?.lowercased().hasSuffix(shortcut + ".") == true)
        app.buttons["Space"].tap()
        type(shortcut, in: app)
        app.buttons["Return"].firstMatch.tap()
        XCTAssertTrue((field.value as? String)?.lowercased().hasSuffix(shortcut + "\n") == true)

        type("mbdsp", in: app)
        app.buttons["Space"].tap(withNumberOfTaps: 2, numberOfTouches: 1)
        XCTAssertTrue((field.value as? String)?.hasSuffix("MBoard double space. ") == true)
        type("mbdsp", in: app)
        app.buttons["Switch to Burmese"].tap()
        app.buttons["Space"].tap(withNumberOfTaps: 2, numberOfTouches: 1)
        XCTAssertTrue((field.value as? String)?.hasSuffix("MBoard double space။ ") == true)
        app.buttons["Switch to English"].tap()

        // Auto expansion is independent of visible suggestions and learning.
        setMenuChoice("Word Suggestions", enabled: false, in: app)
        type(shortcut, in: app)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch.exists)
        let beforeWithoutSuggestions = try XCTUnwrap(field.value as? String)
        app.buttons["Space"].tap()
        XCTAssertTrue((field.value as? String)?.hasSuffix(phrase + " ") == true)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, beforeWithoutSuggestions)
        app.buttons["Space"].tap()
        type(shortcut, in: app)
        app.buttons["Space"].tap()
        let afterExpansion = try XCTUnwrap(field.value as? String)
        type("x", in: app)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, afterExpansion)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, String(afterExpansion.dropLast()))
        app.buttons["Space"].tap()
        setMenuChoice("Word Suggestions", enabled: true, in: app)

        // Both a quoted keep choice and an accepted dictionary word veto auto expansion.
        type(shortcut, in: app)
        let keep = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "completion." + shortcut)).firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 3))
        keep.tap()
        let kept = try XCTUnwrap(field.value as? String)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, kept + " ")
        type("hel", in: app)
        let hello = app.buttons.matching(NSPredicate(format: "identifier =[c] 'completion.hello'")).firstMatch
        XCTAssertTrue(hello.waitForExistence(timeout: 4))
        hello.tap()
        let chosenWord = try XCTUnwrap(field.value as? String)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, chosenWord + " ")

        type(shortcut, in: app)
        app.buttons["Space"].tap()
        let beforeLanguageSwitch = try XCTUnwrap(field.value as? String)
        app.buttons["Switch to Burmese"].tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, String(beforeLanguageSwitch.dropLast()))
        app.buttons["Switch to English"].tap()
        let beforeSearch = try XCTUnwrap(field.value as? String)
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        type(shortcut, in: app)
        app.buttons["Space"].tap()
        XCTAssertEqual((app.buttons["emoji.search.query"].value as? String)?.lowercased(), shortcut + " ")
        XCTAssertEqual(field.value as? String, beforeSearch)
        app.buttons["emoji.search.done"].tap()

        // The saved auto preference reloads in another instance and stays disabled
        // for restricted field types, including manually chosen numeric letters.
        for keyboardType in [UIKeyboardType.emailAddress, .numbersAndPunctuation] {
            app.terminate()
            app.launchEnvironment["MBOARD_TEST_KEYBOARD_TYPE"] = String(keyboardType.rawValue)
            app.launch()
            field.tap()
            selectKeyboard("English", in: app)
            if app.buttons["Show letters"].exists { app.buttons["Show letters"].tap() }
            type(shortcut, in: app)
            app.buttons["Space"].tap()
            XCTAssertEqual((field.value as? String)?.lowercased(), shortcut + " ")
        }
        app.launchEnvironment.removeValue(forKey: "MBOARD_TEST_KEYBOARD_TYPE")
        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("English", in: app)
        type(shortcut, in: app)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, phrase + " ")

        let html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>input,textarea{font:22px system-ui;width:90%;padding:10px;margin:15px 0}</style>
        <textarea aria-label="Automatic replacement" onclick="this.setSelectionRange(this.value.length,this.value.length)">PRE \(shortcut)</textarea>
        <textarea aria-label="Automatic replacement before punctuation" onclick="this.setSelectionRange(this.value.length-1,this.value.length-1)">PRE \(shortcut)!</textarea>
        <textarea id="fixed" aria-label="Caret-constrained automatic replacement" onclick="this.setSelectionRange(this.value.length-1,this.value.length-1)">PRE \(shortcut)!</textarea>
        <input aria-label="Limited automatic replacement" maxlength="9" value="PRE \(shortcut)" onclick="this.setSelectionRange(this.value.length,this.value.length)">
        <script>
        document.addEventListener('selectionchange', () => {
            const field = document.getElementById('fixed');
            if (document.activeElement === field && field.value.endsWith(' !') && field.selectionStart === field.value.length) {
                field.setSelectionRange(field.value.length - 1, field.value.length - 1);
            }
        });
        </script>
        """
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "Automatic replacement form")
        let ready = expectation(description: "Automatic replacement form is available")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, error in
                guard error == nil else { connection.cancel(); return }
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n" + html
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        addTeardownBlock { listener.cancel() }
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.open(try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)/")))
        let web = safari.textViews["Automatic replacement"]
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        web.tap()
        selectKeyboard("English", in: safari)
        XCTAssertTrue(safari.buttons["completion." + phrase].waitForExistence(timeout: 5))
        safari.buttons["Space"].tap()
        XCTAssertEqual(web.value as? String, "PRE " + phrase + " ")
        safari.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(web.value as? String, "PRE " + shortcut)

        let beforePunctuation = safari.textViews["Automatic replacement before punctuation"]
        beforePunctuation.tap()
        XCTAssertTrue(safari.buttons["completion." + phrase].waitForExistence(timeout: 5))
        safari.buttons["Space"].tap()
        XCTAssertEqual(beforePunctuation.value as? String, "PRE " + phrase + " !")
        safari.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(beforePunctuation.value as? String, "PRE " + shortcut + "!")

        // A host can reject caret movement. Aborting undo must preserve the
        // insertion point and honor the same Backspace with an ordinary Delete.
        let constrained = safari.textViews["Caret-constrained automatic replacement"]
        constrained.tap()
        XCTAssertTrue(safari.buttons["completion." + phrase].waitForExistence(timeout: 5))
        safari.buttons["Space"].tap()
        XCTAssertEqual(constrained.value as? String, "PRE " + phrase + " !")
        safari.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(constrained.value as? String, "PRE " + phrase + "!")
        safari.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(constrained.value as? String, "PRE " + phrase.dropLast() + "!")

        let limited = safari.textFields["Limited automatic replacement"]
        limited.tap()
        XCTAssertTrue(safari.buttons["completion." + phrase].waitForExistence(timeout: 5))
        safari.buttons["Space"].tap()
        XCTAssertEqual(limited.value as? String, "PRE MBoar")
        safari.buttons["Delete"].firstMatch.tap()
        let limitedResult = try XCTUnwrap(limited.value as? String)
        XCTAssertTrue(["PRE " + shortcut, "PRE MBoa"].contains(limitedResult), "Backspace must restore the shortcut or delete one character without damaging the prefix: " + limitedResult)
    }

    private func captureComposition(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
    #if targetEnvironment(simulator)
    func testUnaddressedMessagesTyping() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
        app.open(try XCTUnwrap(URL(string: "sms:?body=MBoard%20")))
        let field = app.textFields["messageBodyField"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertEqual(field.value as? String, "MBoard ")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        defer { if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() } }
        for key in ["ေ","က","ျ","ာ","့"] { app.buttons["key." + key].tap() }
        XCTAssertEqual(field.value as? String, "MBoard ကျော့")
        captureComposition(app, "Messages composition")
        for keys in [["က","ု","ိ"], ["က","ိ","ု"]] {
            for key in keys { app.buttons["key." + key].tap() }
        }
        XCTAssertEqual(field.value as? String, "MBoard ကျော့ကိုကို")
        app.buttons["Space"].tap()
        for key in ["တ", "င", "်", "ေ", "က", "ြ"] { app.buttons["key." + key].tap() }
        XCTAssertEqual(field.value as? String, "MBoard ကျော့ကိုကို တင်ကြေ")
    }
    #endif

    func testBurmeseEditingInSafari() throws {
        continueAfterFailure = false
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>input,textarea{font:18px system-ui;width:95%;padding:6px;margin:8px 0}</style>
        <form onsubmit="event.preventDefault();document.querySelector('output').textContent=++count+' '+this.q.value">
        <input name="q" aria-label="Test search" type="search" enterkeyhint="search"></form>
        <textarea aria-label="Test text" onclick="if(!this.started){this.setSelectionRange(2,2);this.started=true}">A  Z</textarea><output></output><span id="state">Plain text</span>
        <textarea aria-label="Long text" id="longField" onclick="this.setSelectionRange(this.value.length,this.value.length)"></textarea>
        <input aria-label="Limited text" maxlength="10" value="example " onclick="this.setSelectionRange(this.value.length,this.value.length)">
        <script>let count=0;
        document.querySelector('#longField').value='paragraph '.repeat(40);
        const state=document.querySelector('#state');
        document.addEventListener('compositionstart',()=>state.textContent='Marked text');
        document.addEventListener('compositionend',()=>state.textContent='Plain text');</script>
        """
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "Safari typing fixture")
        let ready = expectation(description: "Local form is available")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, error in
                guard error == nil else { connection.cancel(); return }
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n" + html
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        defer { listener.cancel() }
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.terminate()
        safari.open(try XCTUnwrap(URL(string: "http://127.0.0.1:\(port.rawValue)/")))
        func type(_ keys: [String]) {
            for key in keys {
                if ["ီ", "ဓ", "ံ"].contains(key) { safari.buttons["Shift"].tap() }
                safari.buttons["key." + key].tap()
                XCTAssertTrue(safari.staticTexts["Plain text"].waitForExistence(timeout: 2), key)
            }
        }
        let search = safari.searchFields["Test search"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        selectKeyboard("Burmese", in: safari)
        type(["ေ", "က", "ျ", "ာ", "့"])
        XCTAssertEqual(search.value as? String, "ကျော့")
        captureComposition(safari, "Safari composition")
        safari.buttons["Search"].firstMatch.tap()
        XCTAssertTrue(safari.staticTexts["1 ကျော့"].waitForExistence(timeout: 4))
        XCTAssertTrue(safari.buttons["MBoard Menu"].waitForNonExistence(timeout: 4))

        let field = safari.textViews["Test text"]
        field.tap()
        selectKeyboard("Burmese", in: safari)
        type(["ေ", "က"])
        safari.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "A က Z")
        safari.buttons["Return"].firstMatch.tap()
        type(["က", "ု", "ိ"])
        safari.buttons["Space"].tap()
        type(["က", "ိ", "ု"])
        XCTAssertEqual(field.value as? String, "A က\nကို ကို Z")
        for (index, marks) in [["ံ", "ု"], ["ု", "ံ"]].enumerated() {
            safari.buttons["Space"].tap()
            type(["ဓ", "ာ", "တ", "်", "ပ"] + marks)
            let words = String(repeating: " ဓာတ်ပုံ", count: index + 1)
            XCTAssertEqual(field.value as? String, "A က\nကို ကို" + words + " Z")
        }

        let long = safari.textViews["Long text"]
        long.tap()
        type(["ေ", "က", "ျ", "ာ", "့", "က", "ု", "ိ", "ီ", "က", "ီ", "ု"])
        type(["စ", "ျ"])
        type(["အ", "ဆ", "င", "်", "ေ", "ပ", "ြ"])
        let paragraph = String(repeating: "paragraph ", count: 40) + "ကျော့ကီုကီုဈအဆင်ပြေ"
        XCTAssertEqual(long.value as? String, paragraph)
        type(["က", "ု", "ိ"])
        let space = safari.buttons["Space"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        space.press(forDuration: 0.6, thenDragTo: space.withOffset(CGVector(dx: -15, dy: 0)))
        safari.buttons["key.။"].tap()
        XCTAssertEqual(long.value as? String, paragraph + "။ကို")

        let limited = safari.textFields["Limited text"]
        limited.tap()
        for key in ["က", "ု"] { safari.buttons["key." + key].tap() }
        XCTAssertEqual(limited.value as? String, "example ကု")
        safari.buttons["key.ိ"].tap()
        XCTAssertEqual(limited.value as? String, "example ကု")
        safari.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(limited.value as? String, "example က")
        safari.buttons["key.ိ"].tap()
        XCTAssertEqual(limited.value as? String, "example ကိ")
        safari.buttons["Delete"].firstMatch.tap()
        safari.buttons["Delete"].firstMatch.tap()
        for key in ["က", "စ", "ျ"] { safari.buttons["key." + key].tap() }
        XCTAssertEqual(limited.value as? String, "example ကဈ")
    }

    func testWordSuggestionsRefreshWhenReturningToAnotherApp() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)

        func toggleSuggestions(in host: XCUIApplication) {
            self.menuChoice("Word Suggestions", in: host).tap()
        }
        func typePrefix() {
            for key in "thankyo" {
                app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(key))).firstMatch.tap()
            }
        }
        let suggestion = app.buttons.matching(NSPredicate(format: "identifier =[c] 'completion.thank you'")).firstMatch
        typePrefix()
        let initiallyEnabled = suggestion.waitForExistence(timeout: 3)
        if !initiallyEnabled { toggleSuggestions(in: app) }
        XCTAssertTrue(suggestion.waitForExistence(timeout: 3))

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.open(try XCTUnwrap(URL(string: "about:blank")))
        let address = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Address'")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        selectKeyboard("English", in: safari)
        toggleSuggestions(in: safari)

        app.activate()
        field.tap()
        selectKeyboard("English", in: app)
        defer { if initiallyEnabled { toggleSuggestions(in: app) } }
        app.buttons["Space"].tap()
        typePrefix()
        XCTAssertTrue((field.value as? String)?.lowercased().hasSuffix(" thankyo") == true)
        XCTAssertFalse(suggestion.waitForExistence(timeout: 3))
    }

    func testAutomaticReturnAvailabilityFollowsHostText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MBOARD_TEST_AUTOMATIC_RETURN"] = "1"
        app.launch()
        app.textViews["practice"].tap()
        selectKeyboard("English", in: app)
        let send = app.buttons["Send"]
        XCTAssertFalse(send.isEnabled)
        app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.a'")).firstMatch.tap()
        XCTAssertTrue(send.isEnabled)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertFalse(send.isEnabled)
    }

    func testNumericFieldKeepsManuallyChosenLettersAfterEmojiSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MBOARD_TEST_KEYBOARD_TYPE"] = String(UIKeyboardType.numbersAndPunctuation.rawValue)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["key.က"].tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch.waitForExistence(timeout: 1))
        app.buttons["Delete"].firstMatch.tap()
        app.buttons["Switch to English"].tap()
        app.buttons["key.1"].tap()
        app.buttons["Show letters"].tap()
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        app.buttons["emoji.search.done"].tap()
        app.buttons["key.a"].tap()
        XCTAssertEqual(field.value as? String, "1a")
    }

    func testEnglishEmailPunctuationRespectsExplicitLanguageChoice() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MBOARD_TEST_KEYBOARD_TYPE"] = String(UIKeyboardType.emailAddress.rawValue)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertTrue(app.buttons["key.၊"].exists)
        app.buttons["Switch to English"].tap()
        for key in ["a", "@", "b", ".", "c"] { app.buttons["key." + key].tap() }
        app.buttons["Space"].doubleTap()
        XCTAssertEqual(field.value as? String, "a@b.c  ")
    }

    private func openThemes(in app: XCUIApplication) {
        let table = app.tables.firstMatch
        let themes = table.cells["openThemes"]
        for _ in 0..<4 where !themes.isHittable { table.swipeUp() }
        themes.tap()
        XCTAssertTrue(app.navigationBars["Themes"].waitForExistence(timeout: 3))
    }

    func testThemesSheetNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        openThemes(in: app)
        let bar = app.navigationBars["Themes"]
        XCTAssertFalse(bar.buttons["BackButton"].exists)
        XCTAssertTrue(bar.buttons["Create Theme"].isHittable)
        XCTAssertLessThan(bar.buttons["closeThemes"].frame.maxX, bar.buttons["Create Theme"].frame.minX)
        captureComposition(app, "Themes sheet")
        bar.buttons["closeThemes"].tap()
        XCTAssertTrue(app.cells["openThemes"].waitForExistence(timeout: 5))
        captureComposition(app, "Keyboard after Themes")
        openThemes(in: app)
        app.navigationBars["Themes"].swipeDown()
        XCTAssertTrue(app.cells["openThemes"].waitForExistence(timeout: 5))
    }

    func testThemesSyncBetweenAppAndKeyboard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openThemes(in: app)
        let original = app.cells.allElementsBoundByIndex.first { $0.identifier.hasPrefix("theme.") && $0.isSelected }?.identifier
        XCTAssertNotNil(original)
        let toolbarSwitch = app.switches["Use Theme Behind Toolbar"].firstMatch
        let originalToolbar = try XCTUnwrap(toolbarSwitch.value as? String)
        defer {
            if let original {
                if !app.navigationBars["Themes"].exists {
                    app.terminate()
                    app.launch()
                    openThemes(in: app)
                }
                if toolbarSwitch.value as? String != originalToolbar { toolbarSwitch.tap() }
                app.cells[original].tap()
            }
        }
        app.cells["theme.jade"].tap()
        XCTAssertTrue(app.cells["theme.jade"].isSelected)
        if toolbarSwitch.value as? String == "1" { toolbarSwitch.tap() }
        let preview = app.cells["Jade keyboard preview"]
        let nativePreview = preview.screenshot().pngRepresentation
        toolbarSwitch.tap()
        XCTAssertNotEqual(preview.screenshot().pngRepresentation, nativePreview)
        captureComposition(app, "Theme gallery")
        app.navigationBars["Themes"].buttons["closeThemes"].tap()
        let field = app.textViews["practice"]
        for _ in 0..<4 where !field.isHittable { app.tables.firstMatch.swipeDown() }
        field.tap()
        let space = app.buttons["Space"]
        XCTAssertTrue(space.waitForExistence(timeout: 5))
        let jadeFrame = space.frame
        let logo = app.buttons["MBoard Menu"]
        // Sample the tile above the white/blue glyph, clear of the rounded corners.
        func logoHasBlueBackground() throws -> Bool {
            let image = CIImage(cgImage: try XCTUnwrap(logo.screenshot().image.cgImage))
            let scale = image.extent.height / logo.frame.height
            let sample = CGRect(x: image.extent.midX - 4.5 * scale, y: image.extent.midY + 9 * scale, width: 1, height: 1)
            var pixel = [UInt8](repeating: 0, count: 4)
            CIContext().render(image, toBitmap: &pixel, rowBytes: 4, bounds: sample,
                               format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return Int(pixel[2]) - Int(pixel[0]) > 100
        }
        XCTAssertTrue(try logoHasBlueBackground(), "Jade uses the light logo even in Dark Mode.")
        // A pixel in the empty corner of the microphone button should show the Jade canvas.
        let iconImage = CIImage(cgImage: try XCTUnwrap(app.buttons["speechMic"].screenshot().image.cgImage))
        var toolbarPixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(iconImage, toBitmap: &toolbarPixel, rowBytes: 4, bounds: CGRect(x: 2, y: 2, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        for (actual, expected) in zip(toolbarPixel, [0xB9, 0xD0, 0xC5]) {
            XCTAssertLessThanOrEqual(abs(Int(actual) - expected), 4)
        }
        let jadeOffset = jadeFrame.minY - logo.frame.maxY
        app.buttons["toolbarThemes"].tap()
        XCTAssertTrue(visibleMenuItem("Jade", in: app).isSelected)
        visibleMenuItem("System", in: app).tap()
        XCTAssertEqual(space.frame.height, jadeFrame.height, accuracy: 1)
        XCTAssertEqual(space.frame.width, jadeFrame.width, accuracy: 1)
        XCTAssertEqual(space.frame.minX, jadeFrame.minX, accuracy: 1)
        XCTAssertEqual(jadeOffset - (space.frame.minY - logo.frame.maxY), 4, accuracy: 1)
        captureComposition(app, "System toolbar and typing background")
        menuChoice("Themes", in: app).tap()
        visibleMenuItem("Jade", in: app).tap()
        captureComposition(app, "Jade typing keyboard")
        app.buttons["Show symbols"].tap()
        app.buttons["key.@"].tap()
        let previousFrame = space.frame
        let jadeSpace = space.screenshot().pngRepresentation
        menuChoice("Themes", in: app).tap()
        XCTAssertTrue(visibleMenuItem("Jade", in: app).isSelected)
        visibleMenuItem("Harbor", in: app).tap()
        XCTAssertTrue(app.buttons["Show letters"].exists)
        XCTAssertEqual(field.value as? String, "@")
        XCTAssertEqual(space.frame, previousFrame)
        XCTAssertNotEqual(space.screenshot().pngRepresentation, jadeSpace)
        XCTAssertFalse(try logoHasBlueBackground(), "Harbor uses the dark logo even in Light Mode.")
        captureComposition(app, "Harbor typing keyboard")
        let mic = app.buttons["speechMic"]
        if mic.label == "Dictation setup" {
            mic.tap()
            XCTAssertTrue(app.buttons["speechPreview"].waitForExistence(timeout: 3))
            XCTAssertTrue(app.buttons["Space"].isHittable)
            captureComposition(app, "Inline dictation notice in Harbor")
        }
        app.buttons["key.#"].tap()
        XCTAssertEqual(field.value as? String, "@#")
        app.terminate()
        app.launch()
        openThemes(in: app)
        XCTAssertTrue(app.cells["theme.harbor"].isSelected)
        XCTAssertEqual(toolbarSwitch.value as? String, "1")
    }

    func testPhotoThemeFramingAndTyping() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openThemes(in: app)
        let toolbarSwitch = app.switches["Use Theme Behind Toolbar"].firstMatch
        if toolbarSwitch.value as? String == "0" {
            toolbarSwitch.tap()
            addTeardownBlock {
                app.terminate()
                app.launch()
                self.openThemes(in: app)
                if toolbarSwitch.value as? String == "1" { toolbarSwitch.tap() }
            }
        }
        let original = try XCTUnwrap(app.cells.allElementsBoundByIndex.first {
            $0.identifier.hasPrefix("theme.") && $0.isSelected
        }?.identifier)
        app.buttons["Create Theme"].tap()
        let photoTitle = "Test photo " + UUID().uuidString.prefix(8)
        let name = app.textFields["Theme name"]
        name.tap()
        name.typeText(photoTitle + "\n")
        app.cells["chooseThemePhoto"].tap()
        let asset = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch
        XCTAssertTrue(asset.waitForExistence(timeout: 8), app.debugDescription)
        asset.tap()
        XCTAssertTrue(app.navigationBars["Position Photo"].waitForExistence(timeout: 10), app.debugDescription)
        let slider = app.sliders.firstMatch
        slider.adjust(toNormalizedSliderPosition: 0.8)
        let position = slider.value as? String
        captureComposition(app, "Photo framing")
        app.navigationBars.buttons["Done"].tap()
        app.switches["Show keycaps"].firstMatch.tap()
        app.navigationBars.buttons["Save"].tap()
        let saved = try XCTUnwrap(app.cells.allElementsBoundByIndex.first {
            $0.identifier.hasPrefix("theme.") && $0.isSelected
        }?.identifier)
        addTeardownBlock {
            app.terminate()
            app.launch()
            self.openThemes(in: app)
            app.cells[saved].buttons.firstMatch.tap()
            app.cells.containing(.staticText, identifier: "Delete Theme").firstMatch.tap()
            app.alerts.buttons["Delete"].tap()
            app.cells[original].tap()
        }
        app.navigationBars["Themes"].buttons["closeThemes"].tap()
        let field = app.textViews["practice"]
        for _ in 0..<4 where !field.isHittable { app.tables.firstMatch.swipeDown() }
        field.tap()
        XCTAssertTrue(app.buttons["Show symbols"].waitForExistence(timeout: 12))
        // Exercise the extension's menu, including releasing and reloading the saved photo.
        menuChoice("Themes", in: app).tap()
        XCTAssertTrue(visibleMenuItem(photoTitle, in: app).isSelected)
        visibleMenuItem("Jade", in: app).tap()
        menuChoice("Themes", in: app).tap()
        visibleMenuItem(photoTitle, in: app).tap()
        captureComposition(app, "Photo typing keyboard")
        let portraitSpaceWidth = app.buttons["Space"].frame.width
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let window = app.windows.firstMatch.frame
            return window.width > window.height && app.buttons["Space"].frame.width > portraitSpaceWidth
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 5), .completed)
        let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscape.name = "Landscape photo keyboard"
        landscape.lifetime = .keepAlways
        add(landscape)
        XCUIDevice.shared.orientation = .portrait
        app.buttons["Show symbols"].tap()
        app.buttons["key.@"].tap()
        XCTAssertEqual(field.value as? String, "@")
        app.terminate()
        app.launch()
        openThemes(in: app)
        XCTAssertTrue(app.cells[saved].isSelected)
        app.cells[saved].buttons.firstMatch.tap()
        app.cells.containing(.staticText, identifier: "Position Photo").firstMatch.tap()
        XCTAssertEqual(slider.value as? String, position)
        app.navigationBars.buttons["Done"].tap()
        app.cells.containing(.staticText, identifier: "Remove Photo").firstMatch.tap()
        XCTAssertTrue(app.cells["themeBackground"].exists)
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.cells[saved].isSelected)
    }

    func testCreateEditAndSwitchBorderlessColorTheme() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openThemes(in: app)
        let original = try XCTUnwrap(app.cells.allElementsBoundByIndex.first {
            $0.identifier.hasPrefix("theme.") && $0.isSelected
        }?.identifier)
        app.buttons["Create Theme"].tap()
        let background = app.cells["themeBackground"]
        let oldColor = background.value as? String
        background.tap()
        let grid = app.buttons["Grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        if !grid.isSelected { grid.tap() }
        let swatch = app.otherElements["light purple 84"]
        swatch.tap()
        let sample = app.otherElements["liveColorPreview"]
        XCTAssertTrue(sample.exists)
        XCTAssertLessThanOrEqual(sample.frame.maxY, swatch.frame.minY)
        captureComposition(app, "Live color preview")
        // Sample the exposed canvas just inside the left edge, between the toolbar and bottom corners.
        let previewImage = CIImage(cgImage: try XCTUnwrap(sample.screenshot().image.cgImage))
        var rgba = [UInt8](repeating: 0, count: 4)
        let samplePixel = CGRect(x: 2, y: floor(previewImage.extent.midY), width: 1, height: 1)
        CIContext().render(previewImage, toBitmap: &rgba, rowBytes: 4, bounds: samplePixel,
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        app.navigationBars["Background Color"].buttons["BackButton"].tap()
        XCTAssertEqual(String(format: "#%02X%02X%02X", rgba[0], rgba[1], rgba[2]), background.value as? String)
        XCTAssertNotEqual(background.value as? String, oldColor)
        app.buttons["Dark"].tap()
        let caps = app.switches["Show keycaps"].firstMatch
        caps.tap()
        XCTAssertTrue(app.buttons["Auto"].isSelected)
        app.buttons["Dark"].tap()
        let preview = app.cells.matching(NSPredicate(format: "label ENDSWITH ' keyboard preview'")).firstMatch
        let darkPreview = preview.screenshot().pngRepresentation
        app.buttons["Light"].tap()
        XCTAssertNotEqual(preview.screenshot().pngRepresentation, darkPreview)
        captureComposition(app, "Custom color editor")
        app.navigationBars.buttons["Save"].tap()
        let saved = try XCTUnwrap(app.cells.allElementsBoundByIndex.first {
            $0.identifier.hasPrefix("theme.") && $0.isSelected
        })
        let id = saved.identifier
        let title = try XCTUnwrap(saved.staticTexts.allElementsBoundByIndex.first?.label)
        defer {
            if !app.navigationBars["Themes"].exists {
                app.terminate()
                app.launch()
                openThemes(in: app)
            }
            app.cells[id].buttons.firstMatch.tap()
            app.cells.containing(.staticText, identifier: "Delete Theme").firstMatch.tap()
            app.alerts.buttons["Delete"].tap()
            let restore = app.cells[original]
            for _ in 0..<4 where !restore.isHittable { app.tables.firstMatch.swipeUp() }
            restore.tap()
        }
        app.navigationBars["Themes"].buttons["closeThemes"].tap()
        let field = app.textViews["practice"]
        for _ in 0..<4 where !field.isHittable { app.tables.firstMatch.swipeDown() }
        field.tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 12))
        menuChoice("Themes", in: app).tap()
        XCTAssertTrue(visibleMenuItem(title, in: app).isSelected)
        visibleMenuItem("System", in: app).tap()
        menuChoice("Themes", in: app).tap()
        visibleMenuItem(title, in: app).tap()
        captureComposition(app, "Borderless typing keyboard")
        app.buttons["Show symbols"].tap()
        app.buttons["key.@"].tap()
        XCTAssertEqual(field.value as? String, "@")
        app.terminate()
        app.launch()
        openThemes(in: app)
        XCTAssertTrue(app.cells[id].isSelected)
        app.cells[id].buttons.firstMatch.tap()
        XCTAssertEqual(caps.value as? String, "0")
        XCTAssertTrue(app.buttons["Light"].isSelected)
        caps.tap()
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.cells[id].isSelected)
    }

    func testIdleToolbarReturnsAfterSuggestionsAndDismissesWithText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let previous = setMenuChoice("Word Suggestions", enabled: true, in: app)
        let hide = app.buttons["hideKeyboard"]
        let space = app.buttons["Space"].frame
        let letter = app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.h'")).firstMatch
        letter.tap()
        let suggestion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 4))
        XCTAssertFalse(hide.exists)
        XCTAssertFalse(app.buttons["toolbarThemes"].exists)
        XCTAssertEqual(app.buttons["speechMic"].frame.width, 36, accuracy: 1)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(hide.waitForExistence(timeout: 3))
        setMenuChoice("Word Suggestions", enabled: false, in: app)
        letter.tap()
        XCTAssertTrue(hide.isHittable)
        XCTAssertEqual(space, app.buttons["Space"].frame)
        let text = field.value as? String
        XCTAssertEqual(text?.lowercased(), "h")
        hide.tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, text)
        field.tap()
        selectKeyboard("English", in: app)
        setMenuChoice("Word Suggestions", enabled: previous, in: app)
    }

    func testFlatLogoMenuAndHideKeyboard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let mic = app.buttons["speechMic"]
        XCTAssertTrue(mic.isHittable)
        XCTAssertGreaterThan(mic.frame.midX, field.frame.midX)
        let hide = app.buttons["hideKeyboard"]
        let menu = app.buttons["MBoard Menu"]
        let themes = app.buttons["toolbarThemes"]
        XCTAssertTrue(themes.isHittable)
        XCTAssertTrue(hide.isHittable)
        let translate = app.buttons["toolbarTranslate"]
        XCTAssertTrue(translate.isHittable)
        XCTAssertEqual(hide.frame.midX, field.frame.midX, accuracy: 1)
        for (left, right) in [(menu, themes), (themes, hide), (hide, translate), (translate, mic)] {
            XCTAssertEqual(left.frame.width, right.frame.width, accuracy: 1)
            XCTAssertEqual(left.frame.maxX, right.frame.minX, accuracy: 1)
        }
        captureComposition(app, "Idle toolbar")
        let toolbarBottom = mic.frame.maxY
        let spaceBottom = app.buttons["Space"].frame.maxY
        if mic.label == "Dictation setup" {
            mic.tap()
            let notice = app.buttons["speechPreview"]
            XCTAssertTrue(notice.waitForExistence(timeout: 3))
            XCTAssertFalse(notice.isEnabled)
            XCTAssertTrue(app.buttons["Space"].isHittable)
            XCTAssertEqual(app.buttons["Space"].frame.maxY, spaceBottom, accuracy: 1)
            XCTAssertLessThanOrEqual(notice.frame.maxY, toolbarBottom)
            XCTAssertFalse(hide.exists)
            XCTAssertFalse(themes.exists)
            XCTAssertEqual(mic.frame.width, 36, accuracy: 1)
            XCTAssertFalse(app.otherElements["speechSetupPanel"].exists)
        }
        app.buttons["key.က"].tap()
        XCTAssertFalse(app.buttons["speechPreview"].exists)
        menuChoice("Hide Keyboard", in: app).tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForNonExistence(timeout: 3))
        openTypingTips(in: app)
        app.navigationBars["Typing Tips"].buttons.firstMatch.tap()
        app.buttons["closeInformation"].tap()
        XCTAssertEqual(field.value as? String, "က")

        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 8))
        app.buttons["MBoard Menu"].tap()
        XCTAssertTrue(app.buttons["Word Suggestions"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Typing"].exists)
        XCTAssertFalse(app.staticTexts["Touch & Feedback"].exists)
        XCTAssertFalse(app.buttons["Long-Press Delay"].exists)
        XCTAssertFalse(app.buttons["Haptic Feedback"].exists)
        XCTAssertFalse(app.buttons["Clear for Both Languages"].exists,
                       "Clearing learned words requires a deliberate second step.")
        for title in ["Burmese Typing", "English Typing", "Auto-Capitalization", "Key Alternatives", "Number Row", "Keyboard Height", "About & Privacy"] {
            XCTAssertFalse(app.buttons[title].exists, title)
        }
        XCTAssertFalse(app.buttons["Settings…"].exists)
        captureComposition(app, "Flat keyboard menu")
        visibleMenuItem("Clear Learned Words", in: app).tap()
        XCTAssertTrue(app.buttons["Clear for Both Languages"].waitForExistence(timeout: 3))
    }

    func testEnglishKeyboardToggleAcrossLayersAndRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        let menu = app.buttons["MBoard Menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        let toEnglish = app.buttons["Switch to English"]
        let toBurmese = app.buttons["Switch to Burmese"]
        let wasEnglish = toBurmese.exists
        let wasEnabled = wasEnglish || toEnglish.exists
        let title = "English Keyboard"
        defer {
            if app.buttons["emoji.search.done"].exists { app.buttons["emoji.search.done"].tap() }
            if !menu.exists { field.tap() }
            if wasEnabled != (toEnglish.exists || toBurmese.exists) { menuChoice(title, in: app).tap() }
            if wasEnabled { selectKeyboard(wasEnglish ? "English" : "Burmese", in: app) }
        }
        if !wasEnabled { menuChoice(title, in: app).tap() }
        selectKeyboard("English", in: app)
        app.buttons["Show symbols"].tap()
        app.buttons["key.1"].tap()
        let text = field.value as? String
        XCTAssertEqual(text, "1")
        menuChoice(title, in: app).tap()
        let ka = app.buttons["key.က"]
        XCTAssertTrue(ka.waitForExistence(timeout: 3))
        XCTAssertFalse(toEnglish.exists)
        XCTAssertFalse(toBurmese.exists)
        XCTAssertEqual(field.value as? String, text)
        let wideSpace = app.buttons["Space"].frame.width
        app.buttons["Show symbols"].tap()
        XCTAssertFalse(toEnglish.exists)
        app.buttons["More symbols"].tap()
        XCTAssertFalse(toEnglish.exists)
        // Toggling while already in Burmese preserves the active symbol page.
        menuChoice(title, in: app).tap()
        XCTAssertTrue(toEnglish.isHittable)
        XCTAssertTrue(app.buttons["First symbols"].isHittable)
        XCTAssertLessThan(app.buttons["Space"].frame.width, wideSpace)
        menuChoice(title, in: app).tap()
        XCTAssertTrue(app.buttons["First symbols"].isHittable)
        app.buttons["Show letters"].tap()
        openEmoji(in: app)
        let query = app.buttons["emoji.search.query"]
        query.tap()
        let searchWasEnglish = toBurmese.exists
        if searchWasEnglish { toBurmese.tap() }
        app.buttons["Show symbols"].tap()
        toEnglish.tap()
        for letter in ["c", "a", "t"] { app.buttons["key." + letter].tap() }
        toBurmese.tap()
        XCTAssertEqual(query.value as? String, "cat")
        ka.tap()
        toEnglish.tap()
        XCTAssertEqual(query.value as? String, "catက")
        app.buttons["Delete"].firstMatch.tap()
        let cat = app.descendants(matching: .any)["emoji.item.🐱"].firstMatch
        XCTAssertTrue(cat.waitForExistence(timeout: 3))
        cat.tap()
        app.buttons["emoji.search.done"].tap()
        XCTAssertTrue(ka.isHittable)
        XCTAssertFalse(toEnglish.exists)
        XCTAssertEqual(field.value as? String, "1🐱")
        app.terminate()
        app.launch()
        field.tap()
        XCTAssertTrue(ka.waitForExistence(timeout: 8))
        XCTAssertFalse(toEnglish.exists)
        openEmoji(in: app)
        query.tap()
        XCTAssertTrue(toBurmese.isHittable)
        if !searchWasEnglish { toBurmese.tap() }
        app.buttons["Back to emoji list"].tap()
        app.buttons["Back to Keyboard"].tap()
        XCTAssertTrue(ka.isHittable)
        XCTAssertFalse(toEnglish.exists)
        let english = menuChoice(title, in: app)
        XCTAssertFalse(english.isSelected)
        english.tap()
        XCTAssertTrue(ka.isHittable)
        toEnglish.tap()
        XCTAssertTrue(toBurmese.isHittable)
    }

    func testBurmeseVoiceTypingGuide() {
        let app = XCUIApplication()
        app.launch()
        openTypingTips(in: app)
        let tips = app.tables["typingTips"]
        let guide = tips.descendants(matching: .any)["typingTips.dictation"]
        for _ in 0..<5 {
            tips.swipeUp()
            if guide.isHittable && guide.frame.maxY <= tips.frame.maxY { break }
        }
        XCTAssertTrue(guide.isHittable)
        XCTAssertTrue(guide.label.hasPrefix("အသံဖြင့် စာရေးရန်"))
        XCTAssertTrue(guide.label.contains("Full Access"))
        XCTAssertTrue(guide.label.contains("ကီးဘုတ်၏ မိုက်ခရိုဖုန်းခလုတ်ကို နှိပ်၍ ပြောပါ။"), guide.label)
        XCTAssertTrue(guide.label.contains("Allow Full Access"))
        XCTAssertFalse(guide.label.contains("MSpeech"))
        XCTAssertTrue(guide.label.contains("ခဏနားလျှင် စာထည့်ပေးပါမည်။"))
        captureComposition(app, "Burmese voice typing guide")
    }

    func testTypingTipsShowsSharedShortcutsInBurmese() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        app.launch()
        openTypingTips(in: app)
        let tips = app.tables["typingTips"]
        XCTAssertTrue(app.navigationBars["Typing Tips"].exists)
        XCTAssertFalse(tips.staticTexts["မြန်မာ"].exists)
        XCTAssertFalse(tips.staticTexts["English"].exists)
        let alternate = tips.descendants(matching: .any)["typingTips.burmese.hold"]
        let stacking = tips.descendants(matching: .any)["typingTips.burmese.stacking"]
        XCTAssertTrue(alternate.isHittable)
        XCTAssertTrue(stacking.isHittable)
        XCTAssertLessThanOrEqual(alternate.frame.width, 760)
        XCTAssertEqual(alternate.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 1)
        captureComposition(app, "Burmese typing tips in the app")

        let cursor = tips.descendants(matching: .any)["typingTips.cursor"]
        let sentence = tips.descendants(matching: .any)["typingTips.doubleSpace"]
        let lower = tips.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
        let middle = tips.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.47))
        for tip in [cursor, sentence] {
            for _ in 0..<5 where !tip.isHittable {
                lower.press(forDuration: 0.1, thenDragTo: middle, withVelocity: .slow, thenHoldForDuration: 0.2)
            }
            XCTAssertTrue(tip.isHittable)
        }
        XCTAssertEqual(cursor.label, "Cursor ရွှေ့ရန်. Space ကို ဖိထားပြီး ဘယ်ညာ ရွှေ့ပါ။")
        XCTAssertEqual(sentence.label, "Double-tap Space. Space ကို Double-tap နှိပ်လျှင် အင်္ဂလိပ်စာအတွက် Full Stop နှင့် Space ကို ရရှိပြီး မြန်မာစာအတွက် ပုဒ်မ နှင့် Space ကို ရရှိသည်။")
        captureComposition(app, "Shared Typing Tips")
        app.navigationBars["Typing Tips"].buttons.firstMatch.tap()
        app.buttons["closeInformation"].tap()
        let practice = app.textViews["practice"]
        let table = app.tables.firstMatch
        XCTAssertFalse(table.cells["getMSpeech"].exists)
        app.mboardTab("MSpeech").tap()
        XCTAssertTrue(app.buttons["record"].waitForExistence(timeout: 5))
        app.mboardTab("MBoard").tap()
        for _ in 0..<4 where !practice.isHittable { table.swipeDown() }
        XCTAssertTrue(practice.isHittable)
    }

    func selectKeyboard(_ language: String, in app: XCUIApplication) {
        // Remote keyboard buttons can appear after the practice field receives focus.
        let switches = app.buttons.matching(NSPredicate(format: "label IN %@", ["Switch to English", "Switch to Burmese"]))
        let globe = app.buttons["Next keyboard"].firstMatch
        if !switches.firstMatch.waitForExistence(timeout: 3), globe.exists {
            if (globe.value as? String)?.hasPrefix("MBoard") == true {
                globe.tap()
            } else {
                globe.press(forDuration: 0.8)
                // The app's MBoard tab can also match by label behind the keyboard picker.
                let choices = app.descendants(matching: .any).matching(
                    NSPredicate(format: "label BEGINSWITH 'MBoard,' OR (label == 'MBoard' AND elementType == %d)",
                                XCUIElement.ElementType.button.rawValue))
                let picker = choices.allElementsBoundByIndex.first(where: \.isHittable)
                picker?.tap()
            }
        }
        // On a cold launch, iPadOS can show the input view before exposing its controls to XCTest.
        XCTAssertTrue(switches.firstMatch.waitForExistence(timeout: 12), "Enable MBoard in the simulator keyboard settings.\n" + app.debugDescription)
        let toggle = app.buttons["Switch to " + language]
        if toggle.exists { toggle.tap() }
        let destination = language == "English" ? "Burmese" : "English"
        XCTAssertTrue(app.buttons["Switch to " + destination].waitForExistence(timeout: 3))
    }

    private func openEmoji(in app: XCUIApplication) {
        let comma = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["key.,", "key.၊"])).firstMatch
        comma.press(forDuration: 0.55)
    }

    func testDirectDictationNoticesStayInSuggestionStrip() throws {
        guard let preferencesFolder = ProcessInfo.processInfo.environment["MBOARD_PREFERENCES_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator preferences App Group path.")
        }
        let file = URL(fileURLWithPath: preferencesFolder).appendingPathComponent("keyboard-preferences.json")
        let previous = try? Data(contentsOf: file)
        addTeardownBlock {
            if let previous { try previous.write(to: file, options: .atomic) }
            else { try? FileManager.default.removeItem(at: file) }
        }
        var preferences = KeyboardPreferences.load(from: file)
        preferences.onDemandDictation = false
        try preferences.save(to: file)
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        setAccess(false)
        app.activate()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let mic = app.buttons["speechMic"]
        let notice = app.buttons["speechPreview"]
        let space = app.buttons["Space"]
        let originalFrame = space.frame
        mic.tap()
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        XCTAssertEqual(notice.label, "Allow Full Access ဖွင့်ပါ။")
        XCTAssertFalse(notice.isEnabled)
        XCTAssertTrue(space.isHittable)
        XCTAssertEqual(space.frame, originalFrame)
        XCTAssertFalse(app.otherElements["speechSetupPanel"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["key.a", "key.A"])).firstMatch.tap()
        XCTAssertFalse(notice.exists)
        captureComposition(app, "Dictation permission notice dismissed by typing")
        setAccess(true)
        app.activate()
        field.tap()
        selectKeyboard("English", in: app)
        mic.tap()
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        XCTAssertEqual(notice.label, "MBoard App တွင် အသံဖြင့် စာရေးရန် ဖွင့်ပါ")
        XCTAssertTrue(space.isHittable)
        XCTAssertFalse(app.otherElements["speechSetupPanel"].exists)
        captureComposition(app, "Dictation enable notice in suggestion strip")
    }

    func testDirectDictationSetupAndCredits() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        let table = app.tables.firstMatch
        XCTAssertFalse(table.cells["openBackTapGuide"].exists)
        let toggle = app.switches["onDemandDictation"]
        for _ in 0..<10 where !toggle.isHittable { table.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        let title = table.textViews["dictationOptionTitle"]
        let detail = table.textViews["dictationOptionDetail"]
        XCTAssertTrue(title.exists)
        XCTAssertTrue(detail.exists)
        XCTAssertGreaterThan(detail.frame.minY, title.frame.minY)
        captureComposition(app, "Burmese dictation option line spacing")
        app.openKeyboardInformation()
        let credits = app.buttons["credits"]
        for _ in 0..<8 where !credits.isHittable { app.swipeUp() }
        credits.tap()
        let conversion = app.staticTexts["modelConversion"]
        XCTAssertTrue(conversion.waitForExistence(timeout: 5))
        XCTAssertTrue(conversion.label.contains("4-bit"))
        captureComposition(app, "Quantized speech model credits")
    }

    func testSetupLinksFollowInstructionsAndPolicyOpensLocally() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        app.launch()
        let table = app.tables.firstMatch
        XCTAssertLessThanOrEqual(table.frame.width, 760)
        XCTAssertEqual(table.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 1)
        if UIDevice.current.userInterfaceIdiom == .pad && table.frame.width >= 600 && app.windows.firstMatch.frame.height >= 600 {
            XCTAssertGreaterThanOrEqual(app.textViews["practice"].frame.height, 192)
        }
        captureComposition(app, "Practice screen")
        let preferences = app.navigationBars.firstMatch.buttons["openKeyboardPreferences"]
        XCTAssertTrue(preferences.isHittable)
        XCTAssertEqual(preferences.label, "Keyboard Preferences")
        XCTAssertGreaterThan(preferences.frame.midX, app.navigationBars.firstMatch.frame.midX)
        XCTAssertEqual(table.cells.matching(identifier: "openKeyboardPreferences").count, 0)
        let settingsLink = table.cells["openSettings"]
        let path = table.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Settings → General → Keyboard → Keyboards")).firstMatch
        XCTAssertFalse(path.exists)
        XCTAssertFalse(table.staticTexts["Mboard ထည့်ရန်"].exists)
        let heading = table.descendants(matching: .any).matching(identifier: "setupHeading.1").firstMatch
        XCTAssertTrue(table.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Keyboard ထည့်ရန်")).firstMatch.exists)
        let instruction = table.textViews["setupInstruction.0"]
        XCTAssertTrue(instruction.exists)
        XCTAssertLessThan(app.textViews["practice"].frame.midY, heading.frame.midY)
        XCTAssertLessThan(heading.frame.midY, instruction.frame.minY)
        XCTAssertFalse(table.staticTexts["Haptic Feedback သုံးချင်ရင်"].exists)
        let languageTip = table.textViews["setupInstruction.2"]
        let access = table.textViews["setupInstruction.1"]
        XCTAssertTrue((access.value as? String ?? "").contains("အသံဖြင့် စာရေးခြင်း"))
        if #available(iOS 18, *) {
            XCTAssertTrue((access.value as? String ?? "").contains("Translate with MBoard Shortcut"))
        }
        XCTAssertTrue((access.value as? String ?? "").contains("Allow Full Access"))
        XCTAssertLessThanOrEqual(instruction.frame.maxY, access.frame.minY)
        XCTAssertLessThanOrEqual(access.frame.maxY, languageTip.frame.minY)
        XCTAssertLessThan(instruction.frame.midY, languageTip.frame.midY)
        XCTAssertLessThan(languageTip.frame.midY, settingsLink.frame.midY)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        XCTAssertEqual(languageTip.value as? String, "စာရိုက်တဲ့အခါ 🌐 ကို ဖိထားပြီး MBoard ကို ရွေးပါ။ English နဲ့ မြန်မာ ပြောင်းဖို့ Space ရဲ့ ဘယ်ဘက်က “abc” ဒါမှမဟုတ် “ကခ” ကို နှိပ်ပါ။")
        let guideText = NSAttributedString(string: languageTip.value as? String ?? "", attributes: [
            .font: UIFont.preferredFont(forTextStyle: .body), .paragraphStyle: paragraph
        ])
        let guideHeight = guideText.boundingRect(with: CGSize(width: languageTip.frame.width, height: .greatestFiniteMagnitude),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        XCTAssertGreaterThanOrEqual(languageTip.frame.height, ceil(guideHeight), "The entire wrapped guide must fit.")
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        XCTAssertTrue(settingsLink.staticTexts["\(device) Settings ဖွင့်ရန်"].exists)
        XCTAssertLessThan(settingsLink.frame.midY, table.cells["openThemes"].frame.midY)
        XCTAssertFalse(table.cells["openTypingTips"].exists)
        table.swipeUp()
        XCTAssertFalse(table.cells["support"].exists)
        XCTAssertFalse(table.cells["privacyPolicy"].exists)
        app.openKeyboardInformation()
        let policy = app.buttons["privacyPolicy"]
        for _ in 0..<4 where !policy.isHittable { app.swipeUp() }
        policy.tap()
        XCTAssertTrue(app.navigationBars["Privacy Policy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textViews["privacyPolicyText"].isHittable)
    }

    func testPracticeGuideFitsAtAccessibilityTextSize() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let table = app.tables.firstMatch
        let guide = table.textViews["setupInstruction.2"]
        for _ in 0..<8 where !guide.isHittable { table.swipeUp() }
        XCTAssertTrue(guide.exists)
        XCTAssertTrue((guide.value as? String ?? "").hasSuffix("ကို နှိပ်ပါ။"))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        let largeFont = UIFont.preferredFont(forTextStyle: .body, compatibleWith:
            UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge))
        let text = NSAttributedString(string: guide.value as? String ?? "", attributes: [
            .font: largeFont, .paragraphStyle: paragraph
        ])
        let requiredHeight = text.boundingRect(with: CGSize(width: guide.frame.width, height: .greatestFiniteMagnitude),
                                              options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
        XCTAssertGreaterThan(guide.frame.height, 150, "Larger text must increase the guide's height.")
        XCTAssertGreaterThanOrEqual(guide.frame.height, ceil(requiredHeight))
        let settings = table.cells["openSettings"]
        for _ in 0..<8 where !settings.isHittable { table.swipeUp() }
        XCTAssertTrue(settings.isHittable, "The end of the guide must remain reachable by scrolling.")
        XCTAssertLessThanOrEqual(guide.frame.maxY, settings.frame.minY)
        captureComposition(app, "Full guide at accessibility text size")
    }

    func testSupportOpensContactScreen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.openKeyboardInformation()
        XCTAssertTrue(app.navigationBars["Help & Info"].waitForExistence(timeout: 5))
        let email = app.descendants(matching: .any)["supportEmail"].firstMatch
        let issues = app.descendants(matching: .any)["supportIssues"].firstMatch
        XCTAssertEqual(email.label, "eimg@fairwayweb.com")
        XCTAssertEqual(issues.label, "GitHub Issues")
        XCTAssertEqual(app.buttons["copySupportEmail"].label, "Copy Email Address")
        captureComposition(app, "Support contacts")

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        issues.tap()
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 10))
    }

    func testSetupShortcutOpensSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        app.launch()
        let link = app.cells["openSettings"]
        if !link.isHittable { app.tables.firstMatch.swipeUp() }
        link.tap()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 5))
    }

    func testEmojiGridBackspaceDeletesOnceOnTapAndRepeatsOnHold() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for key in ["က", "မ", "လ", "က"] { app.buttons["key." + key].tap() }
        openEmoji(in: app)
        let delete = app.buttons["Delete"]
        delete.tap()
        XCTAssertEqual(field.value as? String, "ကမလ")
        delete.press(forDuration: 1.3)
        XCTAssertEqual(field.value as? String, "")
    }

    func testLongPressDelayStagesAndPersistence() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let field = app.textViews["practice"]
        app.launch()
        field.tap()
        selectKeyboard("Burmese", in: app)
        let original = selectLongPressDelay("short", in: app)
        addTeardownBlock {
            app.activate()
            if app.navigationBars["Keyboard Preferences"].exists { self.returnToPractice(in: app) }
            self.selectLongPressDelay(original, in: app)
        }
        for (delay, briefHold) in [("short", 0.28), ("normal", 0.45), ("long", 0.60)] {
            selectLongPressDelay(delay, in: app)
            app.buttons["key.က"].press(forDuration: 0.10)
            XCTAssertEqual(field.value as? String, "က")
            app.buttons["Delete"].tap()
            app.buttons["key.က"].press(forDuration: briefHold)
            XCTAssertEqual(field.value as? String, "ဥ")
            app.buttons["Delete"].tap()
            let start = app.buttons["key.က"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let fullHold = ["short": 0.55, "normal": 0.85, "long": 1.15][delay]!
            start.press(forDuration: fullHold, thenDragTo: start.withOffset(CGVector(dx: 54, dy: 0)))
            XCTAssertEqual(field.value as? String, "က္က", "Full alternatives must expand with the \(delay) delay.")
            for _ in 0..<4 where (field.value as? String)?.isEmpty == false { app.buttons["Delete"].tap() }
            XCTAssertEqual(field.value as? String, "")
        }
        app.buttons["Switch to English"].tap()
        openKeyboardPreferences(in: app)
        XCTAssertTrue(preferenceChoice("longPressDelay.long", in: app).isSelected)
        returnToPractice(in: app, language: "English")
        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("English", in: app)
        openKeyboardPreferences(in: app)
        XCTAssertTrue(preferenceChoice("longPressDelay.long", in: app).isSelected)
        returnToPractice(in: app, language: "English")
        let e = app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.e'")).firstMatch
        e.press(forDuration: 0.28)
        XCTAssertEqual((field.value as? String)?.lowercased(), "e")
        app.buttons["Delete"].tap()
        selectLongPressDelay("short", in: app)
        e.press(forDuration: 0.28)
        XCTAssertEqual((field.value as? String)?.lowercased(), "é")
        app.buttons["Show symbols"].tap()
        let before = field.value as? String
        selectLongPressDelay("normal", in: app)
        XCTAssertEqual(field.value as? String, before)
    }

    private func openSystemSwitch() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let accessSwitch = settings.switches["Allow Full Access"].firstMatch
        if !settings.wait(for: .runningForeground, timeout: 1) { settings.activate() }
        // The Settings landing page varies by iOS version. Some routes
        // lead through the system keyboard list before the MBoard switch.
        for _ in 0..<10 where !accessSwitch.exists {
            let keyboardSwitch = settings.switches["MBoard"].firstMatch
            if keyboardSwitch.exists && keyboardSwitch.value as? String == "0" {
                keyboardSwitch.tap()
                continue
            }
            let mboard = settings.cells.matching(NSPredicate(format: "label CONTAINS[c] 'MBoard'")).firstMatch
            let keyboards = settings.cells.containing(.staticText, identifier: "Keyboards").firstMatch
            if mboard.exists { mboard.tap() }
            else if keyboards.exists { keyboards.tap() }
            else if settings.cells["AddNewKeyboard"].exists { settings.cells["AddNewKeyboard"].tap() }
            else if settings.navigationBars["Settings"].exists || settings.navigationBars["General"].exists {
                let name = settings.navigationBars["General"].exists ? "Keyboard" : "General"
                let row = settings.cells.containing(.staticText, identifier: name).firstMatch
                for _ in 0..<4 where !row.isHittable { settings.swipeUp() }
                guard row.isHittable else { break }
                row.tap()
            } else { break }
        }
        XCTAssertTrue(accessSwitch.waitForExistence(timeout: 4), settings.debugDescription)
    }
    private func setAccess(_ enabled: Bool) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let accessSwitch = settings.switches["Allow Full Access"].firstMatch
        openSystemSwitch()
        if (accessSwitch.value as? String == "1") != enabled {
            // Settings can expose the whole row as a switch, especially in the iPad split view.
            let toggle = accessSwitch.switches.firstMatch
            if toggle.exists { toggle.tap() }
            else { accessSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap() }
            if enabled {
                let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
                let confirm = settings.buttons["Allow"].firstMatch
                if confirm.waitForExistence(timeout: 2) { confirm.tap() }
                else if springboard.buttons["Allow"].firstMatch.exists { springboard.buttons["Allow"].firstMatch.tap() }
            }
            XCTAssertEqual(accessSwitch.value as? String, enabled ? "1" : "0", settings.debugDescription)
        }
    }

    func enableDictationAccess(in app: XCUIApplication) throws {
        #if targetEnvironment(simulator)
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        app.launch()
        let settingsLink = app.cells["openSettings"]
        for _ in 0..<5 where !settingsLink.isHittable { app.tables.firstMatch.swipeUp() }
        settingsLink.tap()
        openSystemSwitch()
        let original = settings.switches["Allow Full Access"].firstMatch.value as? String == "1"
        addTeardownBlock { self.setAccess(original) }
        setAccess(true)
        #else
        throw XCTSkip("Full Access automation is restricted to the simulator.")
        #endif
    }

    #if targetEnvironment(simulator)
    func testPairedMSpeechSessionAppearsAndEndsInKeyboard() throws {
        guard ProcessInfo.processInfo.environment["MBOARD_PAIRED_SPEECH"] == "1" else {
            throw XCTSkip("Install both apps on the simulator and enable the paired test (see CONTRIBUTING.md).")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let companion = XCUIApplication(bundleIdentifier: "com.eimg.burmesespeech")
        app.launch()
        let settingsLink = app.cells["openSettings"]
        for _ in 0..<5 where !settingsLink.isHittable { app.tables.firstMatch.swipeUp() }
        settingsLink.tap()
        openSystemSwitch()
        let original = settings.switches["Allow Full Access"].firstMatch.value as? String == "1"
        addTeardownBlock { self.setAccess(original) }
        setAccess(true)
        companion.launch()
        if companion.buttons["appMenu"].waitForExistence(timeout: 3) {
            companion.buttons["appMenu"].tap()
            companion.buttons["appInformation"].tap()
            companion.buttons["backTapGuide"].tap()
            XCTAssertTrue(companion.navigationBars["Dictate with MBoard"].waitForExistence(timeout: 3))
            XCTAssertFalse(companion.buttons["keyboardSession"].exists)
            return
        }
        let session = companion.buttons["keyboardSession"]
        XCTAssertTrue(session.waitForExistence(timeout: 5))
        captureComposition(companion, "MSpeech recorder and keyboard action")
        session.tap()
        let end = companion.buttons["endKeyboardSession"]
        XCTAssertTrue(end.waitForExistence(timeout: 8), companion.debugDescription)
        XCTAssertTrue(companion.buttons["record"].isEnabled)
        XCTAssertGreaterThan(end.frame.minY, companion.buttons["appInformation"].frame.maxY)
        XCTAssertLessThan(end.frame.maxY, companion.buttons["record"].frame.minY)
        captureComposition(companion, "MSpeech keyboard session active")
        defer {
            companion.activate()
            if end.exists { end.tap() }
        }
        app.launch()
        app.textViews["practice"].tap()
        selectKeyboard("English", in: app)
        let mic = app.buttons["speechMic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertEqual(mic.label, "Dictate with MSpeech")
        companion.activate()
        XCTAssertTrue(companion.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(end.waitForExistence(timeout: 3), companion.debugDescription)
        end.tap()
        XCTAssertTrue(companion.buttons["keyboardSession"].waitForExistence(timeout: 5), companion.debugDescription)
        app.activate()
        app.textViews["practice"].tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label == %@", "Dictation setup"), evaluatedWith: mic)
        waitForExpectations(timeout: 10)

        companion.activate()
        session.tap()
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        let record = companion.buttons["record"]
        record.tap()
        expectation(for: NSPredicate(format: "label == %@", "အသံသွင်းခြင်း ရပ်ရန်"), evaluatedWith: record)
        waitForExpectations(timeout: 5)
        record.tap()
        XCTAssertTrue(session.waitForExistence(timeout: 10))
    }

    func testDirectDictationRecoversAfterTypingAndKeyboardDismissal() throws {
        guard ProcessInfo.processInfo.environment["MBOARD_DIRECT_DICTATION_TEST"] == "1",
              let folder = ProcessInfo.processInfo.environment["MBOARD_PREFERENCES_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator sample build, microphone permission and the preferences App Group path; see CONTRIBUTING.md.")
        }
        let directory = URL(fileURLWithPath: folder)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: directory.appendingPathComponent("dictation-test.mp3").path),
                          "Install a short speech fixture in the simulator preferences App Group.")
        var companion: DictationBridge?
        if let folder = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] {
            let peer = DictationBridge(directory: URL(fileURLWithPath: folder).appendingPathComponent("Library/Caches/MSpeech-v1"))
            try XCTSkipIf(peer.state() != nil, "End the companion session before direct-dictation testing.")
            companion = peer
        }
        continueAfterFailure = false
        let file = directory.appendingPathComponent("keyboard-preferences.json")
        let previous = try? Data(contentsOf: file)
        addTeardownBlock {
            if let previous { try previous.write(to: file, options: .atomic) }
            else { try? FileManager.default.removeItem(at: file) }
        }
        var preferences = KeyboardPreferences.load(from: file)
        preferences.onDemandDictation = true
        try preferences.save(to: file)
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let mic = app.buttons["speechMic"]
        func waitForMic(_ label: String) {
            expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: mic)
            waitForExpectations(timeout: 8)
        }
        waitForMic("Dictate with MBoard")
        mic.tap()
        waitForMic("Finish dictation") // Exercises real WebKit getUserMedia before substituting inference audio.
        XCTAssertFalse(app.buttons["hideKeyboard"].exists)
        XCTAssertEqual(mic.frame.width, 36, accuracy: 1)
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["key.a", "key.A"])).firstMatch.tap()
        let typed = field.value as? String ?? ""
        XCTAssertFalse(typed.isEmpty)
        XCTAssertEqual(mic.label, "Finish dictation", "Typing must preserve the active recording.")
        mic.tap()
        let insert = app.buttons["speechPreview"]
        expectation(for: NSPredicate(format: "label == %@", "Insert dictation"), evaluatedWith: insert)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(field.value as? String, typed, "Changed-caret completion must not insert automatically.")
        menuChoice("Hide Keyboard", in: app).tap()
        field.tap()
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        XCTAssertEqual(insert.label, "Insert dictation")
        insert.tap()
        expectation(for: NSPredicate(format: "value != %@", typed), evaluatedWith: field)
        waitForExpectations(timeout: 5)
        let recovered = field.value as? String ?? ""
        XCTAssertTrue(recovered.contains(typed), "Explicit insertion preserves the existing text at the current caret.")
        XCTAssertGreaterThan(recovered.count, typed.count)
        XCTAssertEqual(insert.label, "Undo dictation", "The consumed phrase offers Undo instead of another insertion.")
        XCTAssertFalse(app.buttons["hideKeyboard"].exists)
        waitForMic("Dictate with MBoard")
        mic.tap()
        waitForMic("Finish dictation")
        mic.tap()
        expectation(for: NSPredicate(format: "value != %@", recovered), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(insert.label, "Undo dictation", "An unchanged caret receives automatic insertion with Undo.")
        if let companion {
            // A live companion takes precedence while the interrupted direct phrase remains recoverable.
            let beforeHandoff = field.value as? String ?? ""
            waitForMic("Dictate with MBoard")
            mic.tap()
            waitForMic("Finish dictation")
            try companion.prepare()
            defer { companion.clear() }
            try companion.publish(.init(session: UUID(), phase: .ready, preview: "", expires: Date().addingTimeInterval(14)))
            waitForMic("Dictate with MSpeech")
            companion.clear()
            expectation(for: NSPredicate(format: "label == %@", "Insert dictation"), evaluatedWith: insert)
            waitForExpectations(timeout: 10)
            XCTAssertEqual(field.value as? String, beforeHandoff)
            insert.tap()
            expectation(for: NSPredicate(format: "value != %@", beforeHandoff), evaluatedWith: field)
            waitForExpectations(timeout: 5)
        }
        captureComposition(app, "Direct dictation recovered and automatically inserted")
    }

    @MainActor func testShortcutReservationBlocksLocalStartAndRecovers() async throws {
        guard let folder = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"],
              let preferencesFolder = ProcessInfo.processInfo.environment["MBOARD_PREFERENCES_TEST_GROUP"] else {
            throw XCTSkip("Requires an enabled keyboard and both simulator App Group paths.")
        }
        let peer = DictationBridge(directory: URL(fileURLWithPath: folder).appendingPathComponent("Library/Caches/MSpeech-v1"))
        try XCTSkipIf(peer.state() != nil, "End the companion session before reservation testing.")
        let file = URL(fileURLWithPath: preferencesFolder).appendingPathComponent("keyboard-preferences.json")
        let previous = try? Data(contentsOf: file)
        addTeardownBlock {
            if let previous { try previous.write(to: file, options: .atomic) }
            else { try? FileManager.default.removeItem(at: file) }
            peer.clear()
        }
        var preferences = KeyboardPreferences.load(from: file)
        preferences.onDemandDictation = true
        try preferences.save(to: file)
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let mic = app.buttons["speechMic"]
        func waitForMic(_ label: String) {
            expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: mic)
            waitForExpectations(timeout: 8)
        }
        waitForMic("Dictate with MBoard")
        let legacy = try await peer.keyboardWasReady(at: Date())
        XCTAssertTrue(legacy)
        let legacyReservation = try XCTUnwrap(peer.shortcutReservation())
        waitForMic("Starting dictation")
        XCTAssertFalse(mic.isEnabled)
        peer.releaseShortcutReservation(legacyReservation)
        waitForMic("Dictate with MBoard")
        let ready = try await peer.reserveMicrophone(at: Date())
        let reservation = try XCTUnwrap(ready)
        XCTAssertEqual(peer.shortcutReservation(), reservation)
        waitForMic("Starting dictation")
        XCTAssertFalse(mic.isEnabled)
        peer.releaseShortcutReservation(reservation)
        waitForMic("Dictate with MBoard")
        XCTAssertTrue(mic.isEnabled)
        let expiring = try await peer.reserveMicrophone(at: Date())
        XCTAssertNotNil(expiring)
        waitForMic("Starting dictation")
        waitForMic("Dictate with MBoard")
        XCTAssertNil(peer.shortcutReservation())
        let takeover = try await peer.reserveMicrophone(at: Date())
        XCTAssertNotNil(takeover)
        try peer.publish(.init(session: UUID(), phase: .ready, preview: "", expires: Date().addingTimeInterval(8)))
        waitForMic("Dictate with MSpeech")
        XCTAssertNil(peer.shortcutReservation(), "The live session replaces its startup reservation.")
        peer.clear()
        waitForMic("Dictate with MBoard")
        let editing = try await peer.reserveMicrophone(at: Date())
        XCTAssertNotNil(editing)
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["key.a", "key.A"])).firstMatch.tap()
        waitForMic("Dictate with MBoard")
        XCTAssertNil(peer.shortcutReservation())
        let closing = try await peer.reserveMicrophone(at: Date())
        XCTAssertNotNil(closing)
        menuChoice("Hide Keyboard", in: app).tap()
        XCTAssertNil(peer.shortcutReservation())
        field.tap()
        waitForMic("Dictate with MBoard")
        captureComposition(app, "Local dictation recovered after shortcut reservation")
    }

    @MainActor func testShortcutReadinessFollowsTheVisibleKeyboard() async throws {
        guard let folder = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Requires a simulator with MBoard enabled and Full Access.")
        }
        let peer = DictationBridge(directory: URL(fileURLWithPath: folder).appendingPathComponent("Library/Caches/MSpeech-v1"))
        let app = XCUIApplication()
        continueAfterFailure = false
        try enableDictationAccess(in: app)
        app.launch()
        let beforeFocus = Date()
        app.textViews["practice"].tap()
        selectKeyboard("English", in: app)
        let late = try await peer.keyboardWasReady(at: beforeFocus)
        XCTAssertFalse(late)
        let ready = try await peer.keyboardWasReady(at: Date())
        XCTAssertTrue(ready)
        if let reservation = peer.shortcutReservation() { peer.releaseShortcutReservation(reservation) }
        try XCTSkipIf(peer.state() != nil, "End any active MSpeech session before checking setup.")
        let mic = app.buttons["speechMic"]
        let setup = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Dictation setup"), object: mic)
        await fulfillment(of: [setup], timeout: 5)
        if mic.label == "Dictation setup" {
            mic.tap()
            XCTAssertTrue(app.buttons["speechPreview"].waitForExistence(timeout: 3))
            XCTAssertFalse(app.otherElements["speechSetupPanel"].exists)
            let whileNoticeIsVisible = try await peer.keyboardWasReady(at: Date())
            XCTAssertTrue(whileNoticeIsVisible)
        }
        XCUIDevice.shared.press(.home)
        let hidden = try await peer.keyboardWasReady(at: Date())
        XCTAssertFalse(hidden)
    }

    func testDictationUndoRemovesOnlyLatestPhraseAndDismissesAfterTyping() throws {
        guard let folder = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Pass the dictation App Group path for this simulator.")
        }
        let peer = DictationBridge(directory: URL(fileURLWithPath: folder).appendingPathComponent("Library/Caches/MSpeech-v1"))
        try XCTSkipIf(peer.state() != nil, "End any active companion session before testing Undo.")
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let oldSuggestions = setMenuChoice("Word Suggestions", enabled: false, in: app)
        defer {
            peer.clear()
            setMenuChoice("Word Suggestions", enabled: oldSuggestions, in: app)
        }
        try peer.prepare()
        let session = UUID()
        try peer.publish(.init(session: session, phase: .ready, preview: "", expires: Date().addingTimeInterval(14)))
        let letter = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["key.a", "key.A"])).firstMatch
        letter.tap()
        app.buttons["Space"].tap()
        let prefix = field.value as? String ?? ""
        XCTAssertFalse(prefix.isEmpty)
        let mic = app.buttons["speechMic"]
        func finishPhrase(_ text: String) throws {
            try peer.publish(.init(session: session, phase: .ready, preview: "", expires: Date().addingTimeInterval(14)))
            expectation(for: NSPredicate(format: "label == %@", "Dictate with MSpeech"), evaluatedWith: mic)
            waitForExpectations(timeout: 5)
            mic.tap()
            let command = try XCTUnwrap(peer.command())
            XCTAssertEqual(command.action, .start)
            try peer.save(text, for: command.id)
            try peer.publish(.init(session: session, phrase: command.id, phase: .finished,
                                   preview: "", expires: Date().addingTimeInterval(14)))
        }
        let undo = app.buttons["Undo dictation"]
        try finishPhrase("မြန်မာစာ")
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, prefix + "မြန်မာစာ")
        XCTAssertTrue(undo.isEnabled)
        captureComposition(app, "Dictation Undo in suggestion strip with Word Suggestions off")
        undo.tap()
        XCTAssertEqual(field.value as? String, prefix)
        XCTAssertFalse(undo.exists)

        try finishPhrase("ပထမ")
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, prefix + "ပထမ")
        try finishPhrase("ဒုတိယ")
        expectation(for: NSPredicate(format: "value == %@", prefix + "ပထမဒုတိယ"), evaluatedWith: field)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertEqual(field.value as? String, prefix + "ပထမ")
        XCTAssertFalse(undo.exists)

        try finishPhrase("စာ")
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        letter.tap()
        XCTAssertFalse(undo.exists, "Typing dismisses Undo without deleting the phrase.")
        XCTAssertTrue((field.value as? String ?? "").contains("ပထမစာ"))
    }

    func testBackTapUndoBetweenPhrasesAndAfterStopping() throws {
        guard let folder = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Pass the simulator dictation App Group path.")
        }
        let peer = DictationBridge(directory: URL(fileURLWithPath: folder).appendingPathComponent("Library/Caches/MSpeech-v1"))
        try XCTSkipIf(peer.state() != nil, "End any active companion session before testing Undo.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        try peer.prepare()
        defer { peer.clear() }

        let session = UUID()
        let undo = app.buttons["Undo dictation"]
        let mic = app.buttons["speechMic"]
        func listen() throws -> DictationBridge.State {
            let state = DictationBridge.State(session: session, phrase: UUID(), phase: .listening,
                                               preview: "", expires: Date().addingTimeInterval(14),
                                               externalStart: Date(), level: 0)
            try peer.publish(state)
            expectation(for: NSPredicate(format: "label == 'Finish dictation'"), evaluatedWith: mic)
            waitForExpectations(timeout: 5)
            return state
        }
        func finish(_ state: DictationBridge.State, text: String, expected: String) throws {
            var final = state
            final.phase = .finished
            final.preview = ""
            try peer.save(text, for: XCTUnwrap(state.phrase))
            try peer.publish(final)
            expectation(for: NSPredicate(format: "value == %@", expected), evaluatedWith: field)
            waitForExpectations(timeout: 5)
            XCTAssertTrue(undo.waitForExistence(timeout: 3))
        }

        try finish(listen(), text: "ပထမ", expected: "ပထမ")
        var second = try listen()
        XCTAssertTrue(undo.isHittable)
        XCTAssertTrue(mic.isEnabled)
        second.preview = "ဒု"
        try peer.publish(second)
        XCTAssertTrue(app.buttons["ဒု"].waitForExistence(timeout: 3))
        XCTAssertFalse(undo.exists)
        try finish(second, text: "ဒုတိယ", expected: "ပထမဒုတိယ")
        _ = try listen()
        XCTAssertTrue(undo.isHittable)
        undo.tap()
        XCTAssertEqual(field.value as? String, "ပထမ")
        XCTAssertFalse(undo.exists)
        XCTAssertEqual(mic.label, "Finish dictation")

        try finish(listen(), text: "စာ", expected: "ပထမစာ")
        _ = try listen()
        peer.clear() // Back Tap again while the microphone is waiting in silence.
        expectation(for: NSPredicate(format: "label != 'Finish dictation'"), evaluatedWith: mic)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(undo.isHittable)
        undo.tap()
        XCTAssertEqual(field.value as? String, "ပထမ")
        XCTAssertFalse(undo.exists)
    }

    func testMSpeechDraftFinalAndChangedCaret() throws {
        guard let folder = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Pass the dictation App Group path for this simulator as described in CONTRIBUTING.md.")
        }
        let peer = DictationBridge(directory: URL(fileURLWithPath: folder).appendingPathComponent("Library/Caches/MSpeech-v1"))
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)

        try XCTSkipIf(peer.state() != nil, "End any actual MSpeech session on the test simulator first.")
        try peer.prepare()
        defer { peer.clear() }
        let session = UUID()
        func publish(_ phase: DictationBridge.Phase, phrase: UUID? = nil, text: String = "", externalStart: Date? = nil, level: Int? = nil) throws {
            try peer.publish(.init(session: session, phrase: phrase, phase: phase, preview: text,
                                   expires: Date().addingTimeInterval(14), externalStart: externalStart, level: level))
        }
        func start(previous: UUID? = nil) throws -> UUID {
            let mic = app.buttons["speechMic"]
            XCTAssertTrue(mic.waitForExistence(timeout: 5))
            mic.tap()
            let command = try XCTUnwrap(peer.command())
            XCTAssertEqual(command.action, .start)
            XCTAssertEqual(command.previousPhrase, previous)
            XCTAssertEqual(command.session, session)
            return command.id
        }
        let toolbarMic = app.buttons["speechMic"]
        let space = app.buttons["Space"]
        let typingRow = space.frame
        func expectTypingLayout() {
            XCTAssertTrue(space.isHittable)
            XCTAssertEqual(space.frame.minY, typingRow.minY, accuracy: 1)
            XCTAssertEqual(space.frame.height, typingRow.height, accuracy: 1)
        }
        try publish(.ready)
        let id = try start()
        try publish(.listening, phrase: id, text: "မြန်", level: 1)
        let preview = app.buttons["speechPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertEqual(preview.label, "မြန်")
        XCTAssertEqual(app.buttons["speechMic"].label, "Finish dictation")
        XCTAssertEqual(field.value as? String ?? "", "")
        expectTypingLayout()
        let quietWave = app.buttons["speechMic"].screenshot().pngRepresentation
        try publish(.listening, phrase: id, text: "မြန်မာ", level: 8)
        XCTAssertTrue(app.buttons["မြန်မာ"].waitForExistence(timeout: 3))
        if !UIAccessibility.isReduceMotionEnabled {
            XCTAssertNotEqual(quietWave, app.buttons["speechMic"].screenshot().pngRepresentation)
        }
        captureComposition(app, "MBoard listening waveform")
        toolbarMic.tap()
        let stop = try XCTUnwrap(peer.command())
        XCTAssertEqual(stop.action, .stop)
        XCTAssertEqual(stop.id, id)
        try publish(.finishing, phrase: id, text: "မြန်မာ")
        XCTAssertTrue(app.buttons["Transcribing"].waitForExistence(timeout: 4))
        expectTypingLayout()
        try peer.save("မြန်မာစာ", for: id)
        try publish(.finished, phrase: id)
        let inserted = NSPredicate(format: "value == %@", "မြန်မာစာ")
        expectation(for: inserted, evaluatedWith: field)
        waitForExpectations(timeout: 4)
        try publish(.finished, phrase: id)
        XCTAssertEqual(field.value as? String, "မြန်မာစာ")
        let second = try start(previous: id)
        try publish(.listening, phrase: second, text: "စာ")
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.a'")).firstMatch.tap()
        let changed = field.value as? String ?? ""
        try peer.save("စမ်း", for: second)
        try publish(.finished, phrase: second)
        let pending = app.buttons["Insert dictation"]
        XCTAssertTrue(pending.waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, changed)
        pending.tap()
        XCTAssertEqual(field.value as? String, changed + "စမ်း")

        // A system shortcut may start the phrase while this keyboard already has focus.
        let shortcut = UUID()
        let invoked = Date()
        try publish(.listening, phrase: shortcut, text: "မြန်", externalStart: invoked)
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        expectTypingLayout()
        try publish(.finishing, phrase: shortcut, text: "မြန်", externalStart: invoked)
        XCTAssertTrue(app.buttons["Transcribing"].waitForExistence(timeout: 4))
        expectTypingLayout()
        try peer.save("ပါ", for: shortcut)
        try peer.publish(.init(session: session, phrase: shortcut, phase: .finished, preview: "",
                               expires: Date().addingTimeInterval(110), externalStart: invoked,
                               microphoneReleased: true, shortcutCompleted: true))
        expectation(for: NSPredicate(format: "value == %@", changed + "စမ်းပါ"), evaluatedWith: field)
        waitForExpectations(timeout: 4)

        // The shortcut can release the mic before the keyboard sees the final text.
        let released = UUID()
        let shortcutStart = Date()
        try peer.save("။", for: released)
        let completed = DictationBridge.State(session: session, phrase: released, phase: .finished, preview: "",
                                               expires: Date().addingTimeInterval(110), externalStart: shortcutStart,
                                               microphoneReleased: true, shortcutCompleted: true)
        try peer.publish(completed)
        let afterShortcut = changed + "စမ်းပါ။"
        expectation(for: NSPredicate(format: "value == %@", afterShortcut), evaluatedWith: field)
        waitForExpectations(timeout: 4)
        try peer.publish(completed)
        XCTAssertFalse(peer.hasResult(released))
        XCTAssertEqual(field.value as? String, afterShortcut)

        // A shortcut started in emoji has no typing caret until the picker closes.
        openEmoji(in: app)
        let backToTyping = app.buttons["Back to Keyboard"]
        XCTAssertTrue(backToTyping.waitForExistence(timeout: 3))
        let fromEmoji = UUID()
        try peer.save("စာ", for: fromEmoji)
        try peer.publish(.init(session: session, phrase: fromEmoji, phase: .finished, preview: "",
                               expires: Date().addingTimeInterval(110), externalStart: Date(),
                               microphoneReleased: true, shortcutCompleted: true))
        backToTyping.tap()
        XCTAssertTrue(pending.waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, afterShortcut)
        XCTAssertTrue(peer.hasResult(fromEmoji))

        // If the keyboard is reopened after the shortcut started, offer explicit insertion.
        try publish(.ready)
        let moved = UUID()
        let movedStart = Date()
        try publish(.listening, phrase: moved, text: "စာ", externalStart: movedStart)
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        menuChoice("Hide Keyboard", in: app).tap()
        try peer.save("စာ", for: moved)
        try peer.publish(.init(session: session, phrase: moved, phase: .finished, preview: "",
                               expires: Date().addingTimeInterval(110), externalStart: movedStart,
                               microphoneReleased: true, shortcutCompleted: true))
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.20)).tap()
        XCTAssertTrue(pending.waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, afterShortcut)

        // Reopening a field after a phrase started must require a deliberate insertion.
        try publish(.ready)
        let departed = try start()
        try publish(.listening, phrase: departed, text: "စာ")
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        menuChoice("Hide Keyboard", in: app).tap()
        try peer.save("ပြန်", for: departed)
        try publish(.finished, phrase: departed)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.20)).tap()
        XCTAssertTrue(pending.waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, afterShortcut)

        // The companion has switched to its own recorder. The pending text remains
        // explicitly insertable and the mic no longer starts a keyboard phrase.
        try peer.publish(.init(session: session, phrase: departed, phase: .finished, preview: "",
                               expires: Date().addingTimeInterval(110), microphoneReleased: true))
        XCTAssertTrue(pending.waitForExistence(timeout: 3))
        pending.tap()
        expectation(for: NSPredicate(format: "value CONTAINS %@", "ပြန်"), evaluatedWith: field)
        waitForExpectations(timeout: 4)
        let neighbors = try XCTUnwrap(field.value as? String).components(separatedBy: "ပြန်")
        XCTAssertEqual(neighbors.count, 2)
        XCTAssertEqual(neighbors.joined(), afterShortcut)
        let mic = app.buttons["speechMic"]
        mic.tap()
        XCTAssertTrue(app.buttons["Space"].isHittable)
        XCTAssertTrue(preview.isHittable)
        XCTAssertFalse(preview.isEnabled)
        XCTAssertFalse(app.otherElements["speechSetupPanel"].exists)

        // If the companion replaces a pending phrase during a press, releasing
        // must not claim the replacement. A fresh tap can still claim it.
        let firstPending = UUID()
        let replacement = UUID()
        try peer.save("ပထမ", for: firstPending)
        try publish(.finished, phrase: firstPending)
        XCTAssertTrue(pending.waitForExistence(timeout: 4))
        let beforePress = field.value as? String
        let replaced = expectation(description: "Companion published replacement")
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            defer { replaced.fulfill() }
            do {
                try peer.save("ဒုတိယ", for: replacement)
                try peer.publish(.init(session: session, phrase: replacement, phase: .finished,
                                       preview: "", expires: Date().addingTimeInterval(14)))
            } catch { XCTFail("Could not publish the replacement: \(error)") }
        }
        pending.press(forDuration: 3)
        wait(for: [replaced], timeout: 4)
        XCTAssertEqual(field.value as? String, beforePress)
        XCTAssertTrue(peer.hasResult(replacement))
        pending.tap()
        expectation(for: NSPredicate(format: "value CONTAINS %@", "ဒုတိယ"), evaluatedWith: field)
        waitForExpectations(timeout: 4)
        XCTAssertFalse(peer.hasResult(replacement))

        // A held Stop must never apply to the next recording or start a phrase after completion.
        let firstLive = UUID()
        let nextLive = UUID()
        try publish(.listening, phrase: firstLive, text: "ပထမ", externalStart: Date())
        XCTAssertTrue(app.buttons["ပထမ"].waitForExistence(timeout: 4))
        for phase in [DictationBridge.Phase.listening, .finished] {
            let previousCommand = peer.command()?.issued
            let switched = expectation(description: "Companion changed state during Stop")
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                defer { switched.fulfill() }
                do {
                    try peer.publish(.init(session: session, phrase: nextLive, phase: phase,
                                           preview: phase == .listening ? "ဒုတိယ" : "",
                                           expires: Date().addingTimeInterval(14)))
                } catch { XCTFail("Could not publish state: \(error)") }
            }
            toolbarMic.press(forDuration: 3)
            wait(for: [switched], timeout: 4)
            if let command = peer.command() { XCTAssertEqual(command.issued, previousCommand) }
            expectTypingLayout()
            if phase == .listening {
                toolbarMic.tap()
                let stopped = try XCTUnwrap(peer.command())
                XCTAssertEqual(stopped.action, .stop)
                XCTAssertEqual(stopped.id, nextLive)
            }
        }
        _ = try start(previous: nextLive)
    }
    #endif

    func testHapticModesPersistAcrossLanguagesAndRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let field = app.textViews["practice"]
        app.launch()
        openKeyboardPreferences(in: app)
        if UIDevice.current.userInterfaceIdiom == .pad {
            _ = preferenceChoice("longPressDelay.long", in: app)
            XCTAssertFalse(app.cells["haptics.everyKeypress"].exists)
            return
        }
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let accessSwitch = settings.switches["Allow Full Access"].firstMatch
        let original = try XCTUnwrap(["everyKeypress", "alternatesOnly", "off"].first {
            preferenceChoice("haptics." + $0, in: app).isSelected
        })
        let link = preferenceChoice("haptics.openFullAccess", in: app)
        XCTAssertEqual(link.label, "Full Access Setting ဖွင့်ရန်")
        link.tap()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 5))
        openSystemSwitch()
        let originalAccess = accessSwitch.value as? String == "1"
        addTeardownBlock {
            self.setAccess(originalAccess)
            app.launch()
            self.openKeyboardPreferences(in: app)
            self.preferenceChoice("haptics." + original, in: app).tap()
        }

        setAccess(false)
        app.launch()
        openKeyboardPreferences(in: app)
        for mode in ["everyKeypress", "off", "alternatesOnly"] {
            let choice = preferenceChoice("haptics." + mode, in: app)
            XCTAssertTrue(choice.isEnabled)
            choice.tap()
            XCTAssertTrue(choice.isSelected)
        }
        XCTAssertFalse(app.cells["haptics.reopenKeyboard"].exists)
        preferenceChoice("haptics.openFullAccess", in: app).tap()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 5))
        setAccess(true)
        app.launch()
        openKeyboardPreferences(in: app)
        XCTAssertEqual(preferenceChoice("haptics.openFullAccess", in: app).label, "Full Access Setting ဖွင့်ရန်")
        XCTAssertTrue(preferenceChoice("haptics.alternatesOnly", in: app).isSelected)
        returnToPractice(in: app, language: "Burmese")
        app.buttons["key.က"].press(forDuration: 0.55)
        XCTAssertEqual(field.value as? String, "ဥ")
        app.buttons["Switch to English"].tap()
        openKeyboardPreferences(in: app)
        XCTAssertTrue(preferenceChoice("haptics.alternatesOnly", in: app).isSelected)
        preferenceChoice("haptics.off", in: app).tap()
        app.terminate()
        app.launch()
        openKeyboardPreferences(in: app)
        XCTAssertTrue(preferenceChoice("haptics.off", in: app).isSelected)
        preferenceChoice("haptics.everyKeypress", in: app).tap()
        XCTAssertTrue(preferenceChoice("haptics.everyKeypress", in: app).isSelected)
        returnToPractice(in: app, language: "English")
        app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.a'")).firstMatch.tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "a")
    }

    func testDoubleTapDefaultAlternate() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openKeyboardPreferences(in: app)
        let original = try XCTUnwrap(["on", "burmeseOnly", "off"].first {
            preferenceChoice("doubleTapAlternates." + $0, in: app).isSelected
        })
        addTeardownBlock {
            app.launch()
            self.openKeyboardPreferences(in: app)
            self.preferenceChoice("doubleTapAlternates." + original, in: app).tap()
        }
        preferenceChoice("doubleTapAlternates.off", in: app).tap()
        returnToPractice(in: app, language: "Burmese")
        let field = app.textViews["practice"]
        let ka = app.buttons["key.က"]
        ka.doubleTap()
        XCTAssertEqual(field.value as? String, "ကက")
        openKeyboardPreferences(in: app)
        preferenceChoice("doubleTapAlternates.on", in: app).tap()
        returnToPractice(in: app, language: "Burmese")
        ka.doubleTap()
        XCTAssertEqual(field.value as? String, "ကကဥ")
        ka.tap()
        app.buttons["key.ိ"].tap()
        let composed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "ကကဥကိ"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [composed], timeout: 3), .completed)
        // Space the two primary taps by waiting for the first to commit.
        let wa = app.buttons["key.ဝ"]
        wa.tap()
        let firstWa = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value ENDSWITH %@", "ဝ"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [firstWa], timeout: 3), .completed)
        wa.tap()
        let secondWa = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value ENDSWITH %@", "ဝဝ"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [secondWa], timeout: 3), .completed)

        let hostValue = field.value as? String
        openEmoji(in: app)
        let query = app.buttons["emoji.search.query"]
        query.tap()
        ka.doubleTap()
        XCTAssertEqual(query.value as? String, "ဥ")
        app.buttons["emoji.search.done"].tap()
        XCTAssertEqual(field.value as? String, hostValue)

        app.buttons["Switch to English"].tap()
        app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.e'")).firstMatch.doubleTap()
        XCTAssertTrue((field.value as? String)?.lowercased().hasSuffix("é") == true)
        app.buttons["Space"].tap()
        app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.e'")).firstMatch.press(forDuration: 0.65)
        XCTAssertTrue((field.value as? String)?.lowercased().hasSuffix("é") == true)

        openKeyboardPreferences(in: app)
        preferenceChoice("doubleTapAlternates.burmeseOnly", in: app).tap()
        returnToPractice(in: app, language: "Burmese")
        ka.doubleTap()
        XCTAssertTrue((field.value as? String)?.hasSuffix("ဥ") == true)
        app.buttons["Switch to English"].tap()
        app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.e'")).firstMatch.doubleTap()
        XCTAssertTrue((field.value as? String)?.lowercased().hasSuffix("ee") == true)
    }

    func testNumberRowAndEnglishAlternates() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let originalDelay = selectLongPressDelay("short", in: app)
        defer { selectLongPressDelay(originalDelay, in: app) }
        let one = app.buttons["key.1"]
        func toggleRow() {
            self.toggleNumberRow(in: app)
        }
        let startedEnabled = one.exists
        if startedEnabled { toggleRow() }
        defer {
            XCUIDevice.shared.orientation = .portrait
            if (one.exists || app.buttons["numberRow.၁"].exists) != startedEnabled { toggleRow() }
        }

        func checkCommonSymbols(burmese: Bool) {
            let before = field.value as? String
            for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
                XCUIDevice.shared.orientation = orientation
                for symbol in "=%<>[]{}\\|" {
                    let key = app.buttons["key." + String(symbol)]
                    XCTAssertTrue(key.isHittable)
                    XCTAssertGreaterThan(key.frame.minY, app.buttons["key.@"].frame.maxY)
                    XCTAssertLessThan(key.frame.maxY, app.buttons["key.*"].frame.minY)
                }
                XCTAssertEqual(app.buttons["key.1"].exists, !burmese)
                XCTAssertTrue(app.buttons["More symbols"].isHittable)
                app.buttons["key.%"].tap()
                XCTAssertEqual(field.value as? String, (before ?? "") + "%")
                app.buttons["Delete"].tap()
                XCTAssertEqual(field.value as? String, before)
                let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                image.name = (burmese ? "Burmese" : "English") + " common symbols row"
                image.lifetime = .keepAlways
                add(image)
            }
            XCUIDevice.shared.orientation = .portrait
            app.buttons["More symbols"].tap()
            XCTAssertTrue(app.buttons["key.~"].isHittable)
            for kept in "=%[]" { XCTAssertTrue(app.buttons["key." + String(kept)].isHittable) }
            for removed in "<>{}\\|" { XCTAssertFalse(app.buttons["key." + String(removed)].exists) }
            for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
                XCUIDevice.shared.orientation = orientation
                for symbol in "≤≥≠±…—" { XCTAssertTrue(app.buttons["key." + String(symbol)].isHittable) }
                let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                image.name = (burmese ? "Burmese" : "English") + " more symbols"
                image.lifetime = .keepAlways
                add(image)
            }
            for symbol in "≤≥≠±…—" { app.buttons["key." + String(symbol)].tap() }
            XCTAssertEqual(field.value as? String, (before ?? "") + "≤≥≠±…—")
            for _ in "≤≥≠±…—" { app.buttons["Delete"].tap() }
            XCTAssertEqual(field.value as? String, before)
            XCUIDevice.shared.orientation = .portrait
            app.buttons["First symbols"].tap()
            XCTAssertTrue(app.buttons["key.%"].isHittable)
        }

        app.buttons["Show symbols"].tap()
        checkCommonSymbols(burmese: false)
        app.buttons["Show letters"].tap()

        func english(_ letter: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + letter)).firstMatch
        }
        english("e").press(forDuration: 0.55)
        XCTAssertEqual((field.value as? String)?.lowercased(), "é")
        english("n").press(forDuration: 0.55)
        english("c").press(forDuration: 0.55)
        XCTAssertEqual((field.value as? String)?.lowercased(), "éñç")
        let a = english("a").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        a.press(forDuration: 0.55, thenDragTo: a.withOffset(CGVector(dx: 54, dy: 0)))
        XCTAssertEqual((field.value as? String)?.lowercased(), "éñçá")
        toggleRow()
        one.tap()
        english("e").press(forDuration: 0.55)
        XCTAssertEqual((field.value as? String)?.lowercased(), "éñçá1é")
        app.buttons["Show symbols"].tap()
        checkCommonSymbols(burmese: false)
        app.buttons["Show letters"].tap()
        app.buttons["Shift"].tap()
        app.buttons["key.!"].tap()
        XCTAssertTrue(one.isHittable)
        app.buttons["Shift"].doubleTap()
        XCTAssertEqual(app.buttons["Shift"].value as? String, "Caps Lock")
        one.tap()
        XCTAssertTrue(app.buttons["key.A"].isHittable)
        let switchKey = app.buttons["Switch to Burmese"]
        XCTAssertEqual(app.buttons["Space"].frame.minX - switchKey.frame.maxX, 4, accuracy: 1)
        app.buttons["key.,"].tap()
        let beforeEmoji = field.value as? String
        openEmoji(in: app)
        app.buttons["Back to Keyboard"].tap()
        XCTAssertEqual(field.value as? String, beforeEmoji)
        switchKey.tap()
        toggleRow()
        let spaceWithRowOff = app.buttons["Space"].frame
        app.buttons["Show symbols"].tap()
        XCTAssertEqual(app.buttons["Space"].frame.minY, spaceWithRowOff.minY, accuracy: 1)
        checkCommonSymbols(burmese: true)
        app.buttons["Show letters"].tap()
        toggleRow()
        for key in ["၁", "၂", "၀", "၀"] { app.buttons["numberRow." + key].tap() }
        app.buttons["key.ဝ"].press(forDuration: 0.55)
        app.buttons["numberRow.၂"].press(forDuration: 0.55)
        XCTAssertTrue((field.value as? String ?? "").hasSuffix(",၁၂၀၀ကျပ်2"))
        let original = app.buttons["Space"].frame
        app.buttons["Show symbols"].tap()
        XCTAssertEqual(app.buttons["Space"].frame.minY, original.minY, accuracy: 1)
        XCTAssertFalse(app.buttons["numberRow.၁"].exists)
        XCTAssertTrue(app.buttons["key.၁"].isHittable)
        checkCommonSymbols(burmese: true)
        app.buttons["Show letters"].tap()
        XCTAssertTrue(app.buttons["numberRow.၁"].isHittable)
    }

    func testKeyboardHeightAcrossLayersSearchRotationAndRelaunch() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let field = app.textViews["practice"]
        func rotate(_ orientation: UIDeviceOrientation) {
            XCUIDevice.shared.orientation = orientation
            let transition = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return (frame.width > frame.height) == (orientation == .landscapeLeft)
            }, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [transition], timeout: 5), .completed)
        }
        func assertPreferencesFit() {
            let window = app.windows.firstMatch.frame
            let table = app.tables["keyboardPreferences"].frame
            XCTAssertLessThanOrEqual(table.width, min(760, window.width) + 1)
            XCTAssertEqual(table.midX, window.midX, accuracy: 1)
            XCTAssertTrue(preferenceChoice("keyboardHeight.taller", in: app).isHittable)
        }
        func choose(_ style: String) {
            openKeyboardPreferences(in: app)
            preferenceChoice("keyboardHeight." + style, in: app).tap()
            returnToPractice(in: app)
        }
        app.launch()
        field.tap()
        selectKeyboard("Burmese", in: app)
        openKeyboardPreferences(in: app)
        assertPreferencesFit()
        let original = try XCTUnwrap(["default", "taller"].first {
            preferenceChoice("keyboardHeight." + $0, in: app).isSelected
        })
        captureComposition(app, "Keyboard Height choices")
        returnToPractice(in: app)
        let oldNumbers = setNumberRow(enabled: false, in: app)
        let oldDelay = selectLongPressDelay("short", in: app)
        addTeardownBlock {
            rotate(.portrait)
            app.activate()
            if app.buttons["emoji.search.done"].exists { app.buttons["emoji.search.done"].tap() }
            if app.buttons["Back to Keyboard"].exists { app.buttons["Back to Keyboard"].tap() }
            if app.navigationBars["Keyboard Preferences"].exists { self.returnToPractice(in: app) }
            // Tapping an already focused field can open iOS's editing menu,
            // which interferes with the keyboard menu used to restore settings.
            if !app.buttons["MBoard Menu"].exists { field.tap() }
            choose(original)
            self.setNumberRow(enabled: oldNumbers, in: app)
            self.selectLongPressDelay(oldDelay, in: app)
        }

        var expectedEnglishHeight: CGFloat = 0
        app.buttons["key.က"].tap()
        for language in ["Burmese", "English"] {
            selectKeyboard(language, in: app)
            choose("default")
            let standard = app.buttons["Space"].frame.height
            choose("taller")
            let tall = app.buttons["Space"].frame.height
            XCTAssertEqual(tall, standard * 1.20, accuracy: 1)
            if language == "English" { expectedEnglishHeight = tall }
            captureComposition(app, language + " taller typing")
            self.toggleNumberRow(in: app)
            let withNumbers = app.buttons["Space"].frame
            XCTAssertEqual(withNumbers.height, tall, accuracy: 1)
            app.buttons["Show symbols"].tap()
            XCTAssertEqual(app.buttons["Space"].frame.minY, withNumbers.minY, accuracy: 1)
            // Reopen the symbol page when the host starts a new typing session.
            choose("default")
            XCTAssertTrue((field.value as? String)?.contains("က") == true)
            if app.buttons["Show symbols"].exists { app.buttons["Show symbols"].tap() }
            choose("taller")
            if app.buttons["Show symbols"].exists { app.buttons["Show symbols"].tap() }
            XCTAssertEqual(app.buttons["Space"].frame.minY, withNumbers.minY, accuracy: 1)
            app.buttons["More symbols"].tap()
            XCTAssertEqual(app.buttons["Space"].frame.minY, withNumbers.minY, accuracy: 1)
            app.buttons["Show letters"].tap()
            openEmoji(in: app)
            app.buttons["emoji.search.query"].tap()
            XCTAssertEqual(app.buttons["Space"].frame.height, withNumbers.height, accuracy: 2)
            let queryKey = language == "Burmese" ? app.buttons["key.က"]
                : app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.c'")).firstMatch
            queryKey.tap()
            XCTAssertEqual(app.buttons["Space"].frame.height, withNumbers.height, accuracy: 2)
            captureComposition(app, language + " taller emoji search")
            app.buttons["emoji.search.done"].tap()
            XCTAssertEqual(field.value as? String, "က")
            self.toggleNumberRow(in: app)
        }

        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("English", in: app)
        openKeyboardPreferences(in: app)
        XCTAssertTrue(preferenceChoice("keyboardHeight.taller", in: app).isSelected)
        returnToPractice(in: app)
        let portraitHeight = app.buttons["Space"].frame.height
        XCTAssertEqual(portraitHeight, expectedEnglishHeight, accuracy: 1)
        menuChoice("Hide Keyboard", in: app).tap()
        field.tap()
        XCTAssertEqual(app.buttons["Space"].frame.height, portraitHeight, accuracy: 1)

        openKeyboardPreferences(in: app)
        rotate(.landscapeLeft)
        assertPreferencesFit()
        XCTAssertTrue(preferenceChoice("keyboardHeight.taller", in: app).isSelected)
        captureComposition(app, "Keyboard Height choices after rotation")
        rotate(.portrait)
        assertPreferencesFit()
        returnToPractice(in: app)
        XCTAssertEqual(app.buttons["Space"].frame.height, portraitHeight, accuracy: 1)

        rotate(.landscapeLeft)
        let landscapeHeight = app.buttons["Space"].frame.height
        XCTAssertTrue(app.buttons["Delete"].firstMatch.isHittable)
        rotate(.portrait)
        choose("default")
        rotate(.landscapeLeft)
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertEqual(app.buttons["Space"].frame.height, landscapeHeight, accuracy: 1)
        }
        rotate(.portrait)
        choose("taller")
        XCTAssertEqual(app.buttons["Space"].frame.height, portraitHeight, accuracy: 1)
    }

    func testAppLayoutPreferencesAcrossGlobeSwitches() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launch()
        app.textViews["practice"].tap()
        let originalLanguage = app.buttons["Switch to English"].exists ? "Burmese" : "English"
        selectKeyboard("English", in: app)
        let menu = app.buttons["MBoard Menu"]
        let digit = app.buttons["key.1"]
        let originalNumbers = digit.exists
        openKeyboardPreferences(in: app)
        let originalHeight = preferenceChoice("keyboardHeight.taller", in: app).isSelected ? "taller" : "default"

        func apply(_ height: String, numbers: Bool) {
            preferenceChoice(numbers ? "numberRow.on" : "numberRow.off", in: app).tap()
            preferenceChoice("keyboardHeight." + height, in: app).tap()
            returnToPractice(in: app, language: "English")
        }
        addTeardownBlock {
            if !app.navigationBars["Keyboard Preferences"].exists { self.openKeyboardPreferences(in: app) }
            apply(originalHeight, numbers: originalNumbers)
            self.selectKeyboard(originalLanguage, in: app)
        }

        for (height, numbers) in [("default", false), ("taller", false), ("taller", true), ("default", true)] {
            if !app.navigationBars["Keyboard Preferences"].exists { openKeyboardPreferences(in: app) }
            apply(height, numbers: numbers)
            XCTAssertEqual(digit.exists, numbers)
            let top = menu.frame.minY
            let keyHeight = app.buttons["Space"].frame.height
            try XCTContext.runActivity(named: "Globe switch \(height) numbers \(numbers)") { _ in
                let globes = app.buttons.matching(NSPredicate(format: "label ==[c] 'Next keyboard'"))
                let globe = try XCTUnwrap(globes.allElementsBoundByIndex.filter(\.isHittable).min {
                    $0.frame.minY < $1.frame.minY
                })
                globe.tap()
                XCTAssertTrue(menu.waitForNonExistence(timeout: 4))
                selectKeyboard("English", in: app)
                XCTAssertEqual(digit.exists, numbers)
                XCTAssertEqual(menu.frame.minY, top, accuracy: 1)
                XCTAssertEqual(app.buttons["Space"].frame.height, keyHeight, accuracy: 1)
            }
        }
    }

    func testTabletTypingSizeSurvivesLayersSearchAndRotation() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launch()
        guard UIDevice.current.userInterfaceIdiom == .pad, app.windows.firstMatch.frame.width >= 1000 else {
            throw XCTSkip("Checks the spacious iPad layout.")
        }
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let startedWithNumbers = app.buttons["numberRow.၁"].exists
        func toggleNumbers() {
            self.toggleNumberRow(in: app)
        }
        if startedWithNumbers { toggleNumbers() }
        defer {
            XCUIDevice.shared.orientation = .portrait
            if app.buttons["emoji.search.done"].exists { app.buttons["emoji.search.done"].tap() }
            selectKeyboard("Burmese", in: app)
            if app.buttons["numberRow.၁"].exists != startedWithNumbers { toggleNumbers() }
        }

        for language in ["Burmese", "English"] {
            selectKeyboard(language, in: app)
            let plainHeight = app.buttons["Space"].frame.height
            XCTAssertGreaterThan(plainHeight, language == "Burmese" ? 55 : 70)
            captureComposition(app, language + " tablet typing")
            toggleNumbers()
            let withNumbers = app.buttons["Space"].frame
            XCTAssertEqual(withNumbers.height, plainHeight, accuracy: 1)
            app.buttons["Show symbols"].tap()
            XCTAssertEqual(app.buttons["Space"].frame.minY, withNumbers.minY, accuracy: 1)
            app.buttons["Show letters"].tap()

            openEmoji(in: app)
            app.buttons["emoji.search.query"].tap()
            let query = language == "Burmese" ? "က" : "c"
            for populated in [false, true] {
                if populated { app.buttons["key." + query].tap() }
                XCTAssertEqual(app.buttons["Space"].frame.height, withNumbers.height, accuracy: 2)
                XCTAssertTrue(app.buttons["emoji.search.done"].isHittable)
            }
            captureComposition(app, language + " tablet emoji search")
            app.buttons["emoji.search.done"].tap()
            XCTAssertEqual(field.value as? String, "")
            toggleNumbers()
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        // The host window can rotate before the remote keyboard finishes layout.
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            return frame.width > frame.height && app.buttons["Space"].isHittable
                && app.buttons["Delete"].firstMatch.isHittable
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["Space"].isHittable)
        XCTAssertGreaterThan(app.buttons["Space"].frame.height, 70)
        XCTAssertTrue(app.buttons["Delete"].firstMatch.isHittable)
        let landscapeImage = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscapeImage.name = "Tablet landscape typing"
        landscapeImage.lifetime = .keepAlways
        add(landscapeImage)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertGreaterThan(app.buttons["Space"].frame.height, 70)
        XCTAssertLessThanOrEqual(field.frame.maxY, app.tables.firstMatch.frame.maxY)
        // The wide screen's empty side margin should dismiss typing too.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 20, dy: field.frame.midY)).tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForNonExistence(timeout: 3))
        field.tap()
        XCTAssertTrue(app.buttons["Space"].waitForExistence(timeout: 3))
    }

    func testNumberRowInCompactBurmeseAndAfterRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let one = app.buttons["numberRow.၁"]
        let wasEnabled = one.exists
        if !wasEnabled {
            self.toggleNumberRow(in: app)
        }
        defer {
            XCUIDevice.shared.orientation = .portrait
            if !wasEnabled {
                self.toggleNumberRow(in: app)
            }
        }
        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertTrue(one.isHittable)
        func checkShiftedNumberRow() {
            let originalSpace = app.buttons["Space"].frame
            app.buttons["Shift"].tap()
            for symbol in "!@#$%^&*()" {
                XCTAssertTrue(app.buttons["numberRow." + String(symbol)].isHittable)
            }
            XCTAssertFalse(one.exists)
            XCTAssertFalse(app.buttons["key.ဈ"].exists)
            XCTAssertFalse(app.buttons["key.ဝ"].exists)
            for alternate in ["ဍ္ဎ", "ကျပ်", "ဋ္ဌ", "င်္", "ေါ", "ဩ", "ၒ", "ၔ", "ၐ", "၏"] {
                XCTAssertTrue(app.buttons["key." + alternate].isHittable)
            }
            XCTAssertTrue(app.buttons["key.ဥ"].isHittable)
            XCTAssertTrue(app.buttons["key.္"].isHittable)
            XCTAssertEqual(app.buttons["Space"].frame.minY, originalSpace.minY, accuracy: 1)
            XCTAssertEqual(app.buttons["Space"].frame.height, originalSpace.height, accuracy: 1)
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = "Burmese Shift alternatives and symbols"
            image.lifetime = .keepAlways
            add(image)
            app.buttons["Shift"].tap()
        }
        checkShiftedNumberRow()
        app.buttons["Shift"].tap()
        app.buttons["key.ကျပ်"].tap()
        XCTAssertEqual(field.value as? String, "ကျပ်")
        XCTAssertTrue(one.isHittable)
        app.buttons["Shift"].tap()
        app.buttons["numberRow.!"].tap()
        XCTAssertEqual(field.value as? String, "ကျပ်!")
        XCTAssertTrue(one.isHittable)
        let portrait = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        portrait.name = "Burmese Number Row and emoji shortcut"
        portrait.lifetime = .keepAlways
        add(portrait)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(one.isHittable)
        XCTAssertGreaterThan(app.buttons["MBoard Menu"].frame.minY, 45)
        checkShiftedNumberRow()
        one.tap()
        app.buttons["key.ဝ"].press(forDuration: 0.55)
        XCTAssertEqual(field.value as? String, "ကျပ်!၁ကျပ်")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Burmese Number Row in landscape"
        attachment.lifetime = .keepAlways
        add(attachment)
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        checkShiftedNumberRow()
        app.buttons["Shift"].tap()
        app.buttons["numberRow.@"].tap()
        XCTAssertEqual(app.buttons["emoji.search.query"].value as? String, "@")
        XCTAssertTrue(one.isHittable)
        one.tap()
        XCTAssertEqual(app.buttons["emoji.search.query"].value as? String, "@၁")
        XCTAssertEqual(field.value as? String, "ကျပ်!၁ကျပ်")
        app.buttons["emoji.search.done"].tap()
    }

    func testTapsBetweenVisibleKeysReachAnAdjacentKey() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        func key(_ letter: String) -> CGRect {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + letter)).firstMatch.frame
        }
        func tapGap(_ point: CGPoint, allowed: [String]) {
            let before = (field.value as? String ?? "").lowercased()
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            let after = (field.value as? String ?? "").lowercased()
            XCTAssertTrue(allowed.contains { after == before + $0 }, "Unexpected text after gap tap: " + after)
        }
        selectKeyboard("English", in: app)
        let e = key("e"), r = key("r"), d = key("d")
        tapGap(CGPoint(x: (e.maxX + r.minX) / 2, y: e.midY), allowed: ["e", "r"])
        tapGap(CGPoint(x: (max(e.minX, d.minX) + min(e.maxX, d.maxX)) / 2,
                       y: (e.maxY + d.minY) / 2), allowed: ["e", "d"])
        app.buttons["Space"].tap()
        app.buttons["Switch to Burmese"].tap()
        let na = key("န"), ma = key("မ")
        tapGap(CGPoint(x: (na.maxX + ma.minX) / 2, y: na.midY), allowed: ["န", "မ"])
    }

    func testMixedScriptSpacingInThePracticeField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let h = app.buttons["key.H"]
        (h.exists ? h : app.buttons["key.h"]).tap()
        app.buttons["key.e"].tap()
        let hello = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "completion.hello")).firstMatch
        let initiallyEnabled = hello.waitForExistence(timeout: 2)
        if !initiallyEnabled {
            self.menuChoice("Word Suggestions", in: app).tap()
            addTeardownBlock {
                app.activate()
                field.tap()
                self.menuChoice("Word Suggestions", in: app).tap()
            }
        }
        XCTAssertTrue(hello.waitForExistence(timeout: 4))
        hello.tap()
        func expect(_ value: String) {
            XCTAssertEqual((field.value as? String)?.lowercased(), value)
        }
        app.buttons["Switch to Burmese"].tap()
        expect("hello")
        app.buttons["key.ေ"].tap()
        app.buttons["key.က"].tap()
        expect("hello ကေ")
        app.buttons["Switch to English"].tap()
        expect("hello ကေ")
        app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.a")).firstMatch.tap()
        app.buttons["key.b"].tap()
        expect("hello ကေ ab")
        app.buttons["Switch to Burmese"].tap()
        app.buttons["key.န"].tap()
        expect("hello ကေ ab န")
        app.buttons["Switch to English"].tap()
        app.buttons["Space"].tap()
        app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.c")).firstMatch.tap()
        app.buttons["Switch to Burmese"].tap()
        app.buttons["key.။"].tap()
        expect("hello ကေ ab န c။")
    }

    func testTapSoundPersistsAcrossKeyboardLanguagesAndRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openKeyboardPreferences(in: app)
        let previous = preferenceChoice("tapSound.on", in: app).isSelected
        defer {
            preferenceChoice(previous ? "tapSound.on" : "tapSound.off", in: app).tap()
        }
        preferenceChoice("tapSound.on", in: app).tap()
        preferenceChoice("tapSound.guide", in: app).tap()
        let guide = app.navigationBars["ခလုတ်နှိပ်သံ ဖွင့်နည်း"]
        XCTAssertTrue(guide.waitForExistence(timeout: 3))
        let access = app.descendants(matching: .any)["tapSoundGuide.fullAccess"]
        XCTAssertEqual(access.label, "Full Access ကို ဖွင့်ထားရန် လိုအပ်ပါသည်။")
        XCTAssertEqual(access.value as? String, "Settings → General → Keyboard → Keyboards → MBoard → Allow Full Access")
        let sound = app.descendants(matching: .any)["tapSoundGuide.systemSound"]
        XCTAssertEqual(sound.label, "စနစ်၏ ခလုတ်နှိပ်သံကို ဖွင့်ထားရန် လိုအပ်ပါသည်။")
        XCTAssertEqual(sound.value as? String, UIDevice.current.userInterfaceIdiom == .pad
                       ? "Settings → Sounds → Keyboard Clicks" : "Settings → Sounds & Haptics → Keyboard Feedback → Sound")
        XCTAssertGreaterThanOrEqual(sound.frame.minY, access.frame.maxY)
        captureComposition(app, "Tap sound setup guide")
        guide.buttons.firstMatch.tap()
        XCTAssertTrue(preferenceChoice("tapSound.on", in: app).isSelected)
        returnToPractice(in: app, language: "Burmese")
        app.buttons["key.က"].tap()
        XCTAssertEqual(app.textViews["practice"].value as? String, "က")
        selectKeyboard("English", in: app)
        app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.a")).firstMatch.tap()
        XCTAssertTrue((app.textViews["practice"].value as? String ?? "").lowercased().hasSuffix("a"))
        app.terminate()
        app.launch()
        openKeyboardPreferences(in: app)
        XCTAssertTrue(preferenceChoice("tapSound.on", in: app).isSelected)
        preferenceChoice("tapSound.off", in: app).tap()
        XCTAssertTrue(preferenceChoice("tapSound.off", in: app).isSelected)
    }

    func testTapSoundGuideFitsAccessibilityText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        openKeyboardPreferences(in: app)
        let preferences = app.tables["keyboardPreferences"]
        let guide = preferences.cells["tapSound.guide"]
        for _ in 0..<16 where !guide.isHittable { preferences.swipeUp() }
        guide.tap()
        XCTAssertTrue(app.navigationBars["ခလုတ်နှိပ်သံ ဖွင့်နည်း"].waitForExistence(timeout: 3))
        let first = app.descendants(matching: .any)["tapSoundGuide.fullAccess"]
        XCTAssertGreaterThan(first.frame.height, 150)
        captureComposition(app, "Tap sound Full Access at accessibility size")
        let last = app.descendants(matching: .any)["tapSoundGuide.systemSound"]
        let table = app.tables.firstMatch
        for _ in 0..<5 where last.frame.maxY > table.frame.maxY { table.swipeUp() }
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThanOrEqual(last.frame.maxY, table.frame.maxY + 1)
        captureComposition(app, "Tap sound system setting at accessibility size")
    }

    func testKeycapFontSizeWhenKeyboardReopens() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openKeyboardPreferences(in: app)
        let previous = preferenceChoice("keycapFontSize.smaller", in: app).isSelected ? "smaller" : "default"
        defer {
            openKeyboardPreferences(in: app)
            preferenceChoice("keycapFontSize." + previous, in: app).tap()
        }
        func selectSize(_ size: String) {
            let choice = preferenceChoice("keycapFontSize." + size, in: app)
            choice.tap()
            XCTAssertTrue(choice.isSelected)
            returnToPractice(in: app, language: "Burmese")
        }

        selectSize("default")
        let key = app.buttons["key.က"]
        let usualFrame = key.frame
        let usualImage = key.screenshot().pngRepresentation
        app.buttons["Switch to English"].tap()
        let englishKey = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.a")).firstMatch
        let englishImage = englishKey.screenshot().pngRepresentation
        let switchToBurmese = app.buttons["Switch to Burmese"]
        let switchImage = switchToBurmese.screenshot().pngRepresentation
        openKeyboardPreferences(in: app)
        selectSize("smaller")
        XCTAssertEqual(key.frame, usualFrame)
        XCTAssertNotEqual(key.screenshot().pngRepresentation, usualImage)
        app.buttons["Switch to English"].tap()
        XCTAssertEqual(englishKey.screenshot().pngRepresentation, englishImage)
        XCTAssertEqual(switchToBurmese.screenshot().pngRepresentation, switchImage)
        switchToBurmese.tap()
        key.tap()
        XCTAssertEqual(app.textViews["practice"].value as? String, "က")
        openKeyboardPreferences(in: app)
        XCTAssertTrue(preferenceChoice("keycapFontSize.smaller", in: app).isSelected)
        selectSize("default")
        XCTAssertEqual(key.screenshot().pngRepresentation, usualImage)
    }

    func testOptionalKeyAlternativeHints() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let ka = app.buttons["key.က"]
        let startedWithNumbers = app.buttons["numberRow.၁"].exists
        func setHints(_ state: String, language: String = "Burmese") {
            openKeyboardPreferences(in: app)
            preferenceChoice("keyAlternatives." + state, in: app).tap()
            returnToPractice(in: app, language: language)
        }
        openKeyboardPreferences(in: app)
        let oldHints = ["on", "off"].first {
            preferenceChoice("keyAlternatives." + $0, in: app).isSelected
        } ?? "off"
        preferenceChoice("keyAlternatives.off", in: app).tap()
        returnToPractice(in: app, language: "Burmese")
        defer {
            XCUIDevice.shared.orientation = .portrait
            if app.buttons["emoji.search.done"].exists { app.buttons["emoji.search.done"].tap() }
            setHints(oldHints)
            if app.buttons["numberRow.၁"].exists != startedWithNumbers { self.toggleNumberRow(in: app) }
        }
        XCTAssertNil(ka.value)
        let originalSize = ka.frame.size
        ka.tap()
        setHints("on")
        XCTAssertEqual(field.value as? String, "က")
        XCTAssertEqual(ka.frame.size, originalSize)
        XCTAssertEqual(ka.value as? String, "Hold for ဥ")
        XCTAssertEqual(app.buttons["key.ဝ"].value as? String, "Hold for ကျပ်")
        XCTAssertEqual(app.buttons["key.။"].value as? String, "Hold for .")
        XCTAssertNil(app.buttons["key.၏"].value)
        captureComposition(app, "Burmese key alternative hints")
        ka.press(forDuration: 0.55)
        app.buttons["key.။"].press(forDuration: 0.55)
        XCTAssertEqual(field.value as? String, "ကဥ.")
        app.buttons["Shift"].tap()
        XCTAssertNil(app.buttons["key.ဥ"].value)
        XCTAssertEqual(app.buttons["key.။"].value as? String, "Hold for .")
        app.buttons["Shift"].tap()
        app.buttons["Show symbols"].tap()
        XCTAssertNil(app.buttons["key.."].value)
        app.buttons["Show letters"].tap()
        XCTAssertEqual(ka.value as? String, "Hold for ဥ")

        selectKeyboard("English", in: app)
        if app.buttons["Shift"].value as? String == "On" { app.buttons["Shift"].tap() }
        XCTAssertEqual(app.buttons["key.e"].value as? String, "Hold for é")
        XCTAssertNil(app.buttons["key.b"].value)
        captureComposition(app, "English key alternative hints")
        app.buttons["key.e"].press(forDuration: 0.55)
        app.buttons["Shift"].tap()
        XCTAssertEqual(app.buttons["key.E"].value as? String, "Hold for É")
        app.buttons["key.E"].press(forDuration: 0.55)
        XCTAssertEqual(field.value as? String, "ကဥ.éÉ")
        setHints("off", language: "English")
        XCTAssertNil(app.buttons["key.e"].value)
        setHints("on", language: "English")

        selectKeyboard("Burmese", in: app)
        if !app.buttons["numberRow.၁"].exists { self.toggleNumberRow(in: app) }
        XCTAssertEqual(app.buttons["numberRow.၂"].value as? String, "Hold for 2")
        app.buttons["numberRow.၂"].press(forDuration: 0.55)
        XCTAssertEqual(field.value as? String, "ကဥ.éÉ2")
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        XCTAssertEqual(ka.value as? String, "Hold for ဥ")
        ka.press(forDuration: 0.55)
        XCTAssertEqual(app.buttons["emoji.search.query"].value as? String, "ဥ")
        app.buttons["emoji.search.done"].tap()
        XCTAssertEqual(field.value as? String, "ကဥ.éÉ2")
        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertEqual(ka.value as? String, "Hold for ဥ")
        XCTAssertEqual(app.buttons["numberRow.၂"].value as? String, "Hold for 2")
        captureComposition(app, "Burmese hints with number row")
        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 5), .completed)
        XCTAssertEqual(ka.value as? String, "Hold for ဥ")
        let landscapeImage = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscapeImage.name = "Landscape key alternative hints"
        landscapeImage.lifetime = .keepAlways
        add(landscapeImage)
    }

    func testBurmesePunctuationHolds() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let originalDelay = selectLongPressDelay("short", in: app)
        defer { selectLongPressDelay(originalDelay, in: app) }
        let startedWithNumbers = app.buttons["numberRow.၁"].exists
        func toggleNumbers() {
            self.toggleNumberRow(in: app)
        }
        defer {
            if app.buttons["numberRow.၁"].exists != startedWithNumbers { toggleNumbers() }
        }
        var expected = ""
        for numbers in [false, true] {
            if app.buttons["numberRow.၁"].exists != numbers { toggleNumbers() }
            let period = app.buttons["key.။"]
            period.tap()
            expected += "။"
            period.press(forDuration: 0.55)
            expected += "."
            XCTAssertEqual(field.value as? String, expected)
            let start = period.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let cellWidth = min(60, max(51, period.frame.width + 14))
            for (index, value) in [",", "?", "!", ":", ";"].enumerated() {
                start.press(forDuration: 0.55, thenDragTo:
                    start.withOffset(CGVector(dx: -CGFloat(index + 1) * cellWidth, dy: 0)))
                expected += value
                XCTAssertEqual(field.value as? String, expected)
            }
        }
        app.buttons["Shift"].tap()
        app.buttons["key.။"].press(forDuration: 0.55)
        expected += "."
        XCTAssertEqual(field.value as? String, expected)
        app.buttons["Show symbols"].tap()
        app.buttons["key.."].tap()
        app.buttons["key.,"].tap()
        expected += ".,"
        XCTAssertEqual(field.value as? String, expected)
        app.buttons["Show letters"].tap()
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        app.buttons["key.။"].press(forDuration: 0.55)
        XCTAssertEqual(app.buttons["emoji.search.query"].value as? String, ".")
        app.buttons["emoji.search.done"].tap()
        XCTAssertEqual(field.value as? String, expected)
        captureComposition(app, "Burmese punctuation hold results")
    }

    func testBurmeseHoldAndSlideCompounds() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let originalDelay = selectLongPressDelay("short", in: app)
        defer { selectLongPressDelay(originalDelay, in: app) }

        let ka = app.buttons["key.က"]
        ka.press(forDuration: 0.6)
        XCTAssertEqual(field.value as? String, "ဥ")
        app.buttons["Space"].tap()
        app.buttons["key.တ"].tap()
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = ka.coordinate(withNormalizedOffset: center)
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: 54, dy: 0)))
        XCTAssertEqual(field.value as? String, "ဥ တက္က")

        // Slide across the lower row of the six-choice န menu.
        let na = app.buttons["key.န"].coordinate(withNormalizedOffset: center)
        na.press(forDuration: 0.6, thenDragTo: na.withOffset(CGVector(dx: 110, dy: 0)))
        XCTAssertEqual(field.value as? String, "ဥ တက္ကန္န")

        // Top-row holds choose characters and still allow sliding to a stacked consonant.
        let gaKey = app.buttons["key.ဂ"]
        gaKey.press(forDuration: 0.55)
        XCTAssertEqual(field.value as? String, "ဥ တက္ကန္နၔ")
        let ga = gaKey.coordinate(withNormalizedOffset: center)
        let cellWidth = min(60, max(51, gaKey.frame.width + 14))
        let menuRight = min(app.frame.maxX - 2, gaKey.frame.midX + 2.5 * cellWidth)
        let lastColumn = menuRight - cellWidth / 2 - gaKey.frame.midX
        ga.press(forDuration: 0.6, thenDragTo: ga.withOffset(CGVector(dx: lastColumn, dy: 0)))
        XCTAssertEqual(field.value as? String, "ဥ တက္ကန္နၔဂ္ဃ")
    }

    func testQuotedProductNameIsLearnedInOneTapAndCanBeForgotten() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let name = "ZqxBoard"
        func type(_ letters: String) {
            for letter in letters {
                let key = app.buttons["key." + String(letter)]
                if !key.exists { app.buttons["Shift"].tap() }
                key.tap()
            }
        }
        type(name)
        let quote = app.buttons["Keep " + name]
        XCTAssertTrue(quote.waitForExistence(timeout: 4))
        XCTAssertEqual(quote.frame.midX, field.frame.midX, accuracy: 3)
        quote.tap()
        XCTAssertEqual(field.value as? String, name)
        type("zqx")
        let learned = app.buttons["completion." + name]
        XCTAssertTrue(learned.waitForExistence(timeout: 4))
        learned.tap()
        XCTAssertEqual(field.value as? String, name + " " + name)
        type("zqx")
        XCTAssertTrue(learned.waitForExistence(timeout: 4))
        learned.press(forDuration: 1)
        visibleMenuItem("Forget This Suggestion", in: app).tap()
        XCTAssertFalse(learned.exists)
    }

    func testArithmeticSuggestionsInThePracticeField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let previous = setMenuChoice("Word Suggestions", enabled: true, in: app)
        defer { setMenuChoice("Word Suggestions", enabled: previous, in: app) }

        func typeEquation(_ equation: String) {
            app.buttons["Show symbols"].tap()
            for key in equation { app.buttons["key." + String(key)].tap() }
        }
        typeEquation("12+7=")
        XCTAssertEqual(field.value as? String, "12+7=")
        XCTAssertTrue(app.buttons["completion.19"].exists)
        app.buttons["completion.12+7=19"].tap()
        XCTAssertEqual(field.value as? String, "12+7=19")
        app.buttons["Space"].tap()

        selectKeyboard("Burmese", in: app)
        typeEquation("၁၂+၇=")
        XCTAssertTrue(app.buttons["completion.၁၂+၇=၁၉"].exists)
        app.buttons["completion.၁၉"].tap()
        XCTAssertEqual(field.value as? String, "12+7=19 ၁၉")
        app.buttons["Space"].tap()
        typeEquation("၆/၂=")
        XCTAssertTrue(app.buttons["completion.၃"].exists)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, "12+7=19 ၁၉ ၆/၂= ")
        XCTAssertFalse(app.buttons["completion.၃"].exists)
        typeEquation("၁/၃=")
        let fullAnswer = "၀.၃၃၃၃၃၃၃၃၃၃၃၃"
        let answer = app.buttons["completion." + fullAnswer]
        let equation = app.buttons["completion.၁/၃=" + fullAnswer]
        XCTAssertEqual(answer.label, fullAnswer)
        XCTAssertEqual(answer.frame.width, equation.frame.width, accuracy: 1)
        XCTAssertGreaterThan(answer.frame.width, field.frame.width / 3)
        captureComposition(app, "Burmese decimal suggestions")
        answer.tap()
        XCTAssertEqual(field.value as? String, "12+7=19 ၁၉ ၆/၂= " + fullAnswer)
        app.buttons["Space"].tap()
        setMenuChoice("Word Suggestions", enabled: false, in: app)
        typeEquation("၁+၁=")
        XCTAssertFalse(app.buttons["completion.၂"].exists)
        XCTAssertFalse(app.buttons["completion.၁+၁=၂"].exists)
        XCTAssertEqual(field.value as? String, "12+7=19 ၁၉ ၆/၂= " + fullAnswer + " ၁+၁=")
    }

    func testNextWordsInThePracticeField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let previous = setMenuChoice("Word Suggestions", enabled: true, in: app)
        defer { setMenuChoice("Word Suggestions", enabled: previous, in: app) }
        func tap(_ word: String) {
            let button = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "completion." + word)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 4), word)
            button.tap()
        }
        for letter in "thank" {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(letter))).firstMatch.tap()
        }
        app.buttons["Space"].tap()
        let prediction = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "completion.you")).firstMatch
        XCTAssertTrue(prediction.waitForExistence(timeout: 4))
        app.buttons["Show symbols"].tap()
        XCTAssertFalse(prediction.exists)
        app.buttons["Show letters"].tap()
        tap("you")
        tap("for")
        tap("your")
        tap("help")
        app.buttons["key.."].tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "thank you for your help.")
        app.buttons["Space"].tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["key.မ"].tap()
        app.buttons["key.န"].tap()
        tap("မနက်ဖြန်")
        app.buttons["Space"].tap()
        tap("ပြန်တွေ့မယ်")
        XCTAssertEqual((field.value as? String)?.lowercased(), "thank you for your help. မနက်ဖြန် ပြန်တွေ့မယ်")
    }

    func testEnglishCorrectionsAndPersonalContextStayCentered() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        func type(_ keys: String) {
            for key in keys {
                if key == " " { app.buttons["Space"].tap(); continue }
                let lower = app.buttons["key." + String(key)]
                (lower.exists ? lower : app.buttons["key." + key.uppercased()]).tap()
            }
        }
        func centered(_ word: String) -> XCUIElement {
            let candidate = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "completion." + word)).firstMatch
            XCTAssertTrue(candidate.waitForExistence(timeout: 4), word)
            XCTAssertEqual(candidate.frame.midX, field.frame.midX, accuracy: 3)
            XCTAssertGreaterThanOrEqual(candidate.frame.height, 44)
            return candidate
        }
        type("teh")
        centered("the").tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "the")
        type(" helo")
        _ = centered("hello")
        type(" ")
        XCTAssertTrue((field.value as? String)?.hasSuffix("helo ") == true)

        // Use a fresh shared prefix so prior simulator history cannot satisfy the assertions.
        let suffix = String((0..<3).map { _ in "bcdfghjklmnpqrstvwxyz".randomElement()! })
        let stem = "z" + suffix
        let first = stem + "a", second = stem + "o"
        for _ in 0..<3 { type("good " + first + " ") }
        for _ in 0..<4 { type("nice " + second + " ") }
        type("good " + stem)
        centered(first).tap()
        XCTAssertTrue((field.value as? String)?.hasSuffix("good " + first) == true)
        type(" nice " + stem)
        centered(second).tap()
        XCTAssertTrue((field.value as? String)?.hasSuffix("nice " + second) == true)
    }

    func testEnglishNumberRowDistinguishesAutomaticAndManualShift() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.textViews["practice"].tap()
        selectKeyboard("English", in: app)
        let startedWithNumbers = app.buttons["key.1"].exists
        func toggleNumbers() {
            self.toggleNumberRow(in: app)
        }
        let originalStyle = setCapitalization("sentenceStarts", in: app)
        if !startedWithNumbers { toggleNumbers() }
        defer {
            setCapitalization(originalStyle, in: app)
            if app.buttons["key.1"].exists != startedWithNumbers { toggleNumbers() }
        }
        XCTAssertEqual(app.buttons["Shift"].value as? String, "On")
        XCTAssertTrue(app.buttons["key.Q"].isHittable)
        XCTAssertTrue(app.buttons["key.1"].isHittable)
        app.buttons["Shift"].tap()
        XCTAssertTrue(app.buttons["key.q"].isHittable)
        app.buttons["key.a"].tap()
        app.buttons["Shift"].tap()
        XCTAssertTrue(app.buttons["key.!"].isHittable)
        app.buttons["key.!"].tap()
        app.buttons["Space"].tap()
        app.buttons["Switch to Burmese"].tap()
        app.buttons["Switch to English"].tap()
        XCTAssertEqual(app.buttons["Shift"].value as? String, "On")
        XCTAssertTrue(app.buttons["key.Q"].isHittable)
        XCTAssertTrue(app.buttons["key.1"].isHittable)
        app.buttons["key.B"].tap()
        app.buttons["Shift"].tap()
        XCTAssertTrue(app.buttons["key.!"].isHittable)
        app.buttons["Switch to Burmese"].tap()
        app.buttons["Switch to English"].tap()
        XCTAssertTrue(app.buttons["key.q"].isHittable)
        XCTAssertTrue(app.buttons["key.1"].isHittable)
        app.buttons["Shift"].doubleTap()
        XCTAssertEqual(app.buttons["Shift"].value as? String, "Caps Lock")
        XCTAssertTrue(app.buttons["key.1"].isHittable)
    }

    func testEnglishDoubleShiftLocksUntilTheNextShiftTap() {
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let shift = app.buttons["Shift"]
        shift.doubleTap()
        XCTAssertEqual(shift.value as? String, "Caps Lock")
        for key in ["key.H", "key.I", "Space", "key.M", "key.E"] { app.buttons[key].tap() }
        XCTAssertEqual(field.value as? String, "HI ME")
        shift.tap()
        app.buttons["key.a"].tap()
        shift.tap()
        app.buttons["key.B"].tap()
        app.buttons["key.c"].tap()
        XCTAssertEqual(field.value as? String, "HI MEaBc")
    }

    func testSpacingAfterAcceptingThankYou() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        func type(_ letters: String) {
            for letter in letters {
                app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(letter))).firstMatch.tap()
            }
        }
        func pickThankYou() {
            type("thankyo")
            let phrase = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "completion.thank you")).firstMatch
            XCTAssertTrue(phrase.waitForExistence(timeout: 3))
            // The blank corner above the title is part of the remote tap target.
            phrase.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.06)).tap()
        }
        pickThankYou()
        XCTAssertEqual((field.value as? String)?.lowercased(), "thank you")
        type("for")
        XCTAssertEqual((field.value as? String)?.lowercased(), "thank you for")
        app.buttons["Space"].tap()
        pickThankYou()
        app.buttons["key.,"].tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "thank you for thank you,")
    }

    func testCaseOverridesBelongToOneOccurrence() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let delete = app.buttons["Delete"].firstMatch
        let space = app.buttons["Space"]
        func key(_ text: String) { app.buttons["key." + text].tap() }
        key("S")
        delete.tap()
        key("i")
        space.tap()
        XCTAssertEqual(field.value as? String, "i ")

        key("i")
        space.tap()
        XCTAssertEqual(field.value as? String, "i I ")
        delete.tap()
        XCTAssertEqual(field.value as? String, "i i")
        space.tap()
        XCTAssertEqual(field.value as? String, "i i ")

        key("i")
        let keep = app.buttons["Keep i"]
        XCTAssertTrue(keep.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(keep.frame.midX, field.frame.midX)
        keep.tap()
        key(".")
        delete.tap()
        key(".")
        space.tap()
        app.buttons["Shift"].tap()
        key("i")
        space.tap()
        XCTAssertEqual(field.value as? String, "i i i. i ")
        for letter in "thankyo" { key(String(letter)) }
        let keepTypo = app.buttons["Keep thankyo"]
        XCTAssertTrue(keepTypo.waitForExistence(timeout: 3))
        keepTypo.tap()
        key("x")
        XCTAssertEqual(field.value as? String, "i i i. i thankyo x")
    }

    func testSettingsOptionsUseBurmeseCopy() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openKeyboardPreferences(in: app)
        let table = app.tables["keyboardPreferences"]
        XCTAssertFalse(table.descendants(matching: .any)["capitalization.existing"].exists)
        let capitalizationHeader = table.descendants(matching: .any)["keyboardPreferences.header.0"]
        XCTAssertEqual(preferenceChoice("capitalization.off", in: app).label, "ပိတ်ထားပါ")
        XCTAssertEqual(capitalizationHeader.label, "အင်္ဂလိပ်စာများစာလုံးကြီးနှင့်စခြင်း")
        XCTAssertEqual(preferenceChoice("capitalization.sentenceStarts", in: app).label, "အင်္ဂလိပ်စာကြောင်းသီးသန့်မှသာ စမည်")
        let capitalization = preferenceChoice("capitalization.firstEnglishWord", in: app)
        XCTAssertEqual(capitalization.label, "မြန်မာစာနောက် ပထမဆုံးအင်္ဂလိပ်စာလုံး")
        XCTAssertEqual(capitalization.value as? String, "ဒီနေ့ Team meeting")
        XCTAssertEqual(preferenceChoice("capitalization.everyEnglishWord", in: app).label, "မြန်မာနောက် အင်္ဂလိပ်စာလုံးတိုင်း")
        XCTAssertEqual(table.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'keyboardPreferences.footer.'")).count, 0)
        captureComposition(app, "Burmese Auto-Capitalization options")
        XCTAssertEqual(preferenceChoice("keyAlternatives.on", in: app).label, "ပင်မကီးဘုတ်တွင်ပြပါ")
        XCTAssertEqual(preferenceChoice("keyAlternatives.off", in: app).label, "ပင်မကီးဘုတ်တွင်မပြပါနှင့်")
        XCTAssertFalse(table.descendants(matching: .any)["keyAlternatives.existing"].exists)
        XCTAssertEqual(table.descendants(matching: .any)["keyboardPreferences.header.1"].label, "အစားထိုးအက္ခရာများ")
        captureComposition(app, "Burmese alternative hint options")

        XCTAssertEqual(preferenceChoice("doubleTapAlternates.on", in: app).label, "အသုံးပြုမည်")
        XCTAssertEqual(preferenceChoice("doubleTapAlternates.burmeseOnly", in: app).label, "မြန်မာအတွက်သာအသုံးပြုမည်")
        XCTAssertEqual(preferenceChoice("doubleTapAlternates.off", in: app).label, "အသုံးမပြုပါ")
        XCTAssertEqual(table.descendants(matching: .any)["keyboardPreferences.header.2"].label, "Double-tap နဲ့ အစားထိုးအက္ခရာရွေး")
        captureComposition(app, "Burmese double-tap options")
        XCTAssertEqual(preferenceChoice("numberRow.on", in: app).label, "ပင်မကီးဘုတ်တွင်ပြပါ")
        XCTAssertEqual(preferenceChoice("numberRow.off", in: app).label, "ပင်မကီးဘုတ်တွင်မပြပါနှင့်")
        XCTAssertEqual(table.descendants(matching: .any)["keyboardPreferences.header.3"].label, "၁၂၃ ဂဏန်းတန်း")
        XCTAssertEqual(preferenceChoice("keyboardHeight.default", in: app).label, "ပုံမှန်အတိုင်းထားမည်")
        XCTAssertEqual(preferenceChoice("keyboardHeight.taller", in: app).label, "ပိုမြှင့်ထားမည်")
        XCTAssertEqual(table.descendants(matching: .any)["keyboardPreferences.header.4"].label, "ကီးဘုတ်အမြင့်")
        captureComposition(app, "Burmese layout options")
        XCTAssertEqual(preferenceChoice("keycapFontSize.default", in: app).label, "ကြီးမည်")
        XCTAssertEqual(preferenceChoice("keycapFontSize.smaller", in: app).label, "သေးမည်")
        XCTAssertEqual(table.descendants(matching: .any)["keyboardPreferences.header.5"].label, "မြန်မာကီးစာလုံးအရွယ်အစား")
        captureComposition(app, "Burmese keycap font size choices")

        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertEqual(preferenceChoice("haptics.off", in: app).label, "ပိတ်ထားပါ")
            XCTAssertEqual(table.descendants(matching: .any)["keyboardPreferences.header.6"].label, "ခလုတ်နှိပ်ချိန်တုန်ခါမှု (Haptic Feedback)")
            XCTAssertEqual(preferenceChoice("haptics.alternatesOnly", in: app).label, "ဖိ၍ရွေးချိန်တွင်သာ")
            XCTAssertEqual(preferenceChoice("haptics.openFullAccess", in: app).label, "Full Access Setting ဖွင့်ရန်")
            captureComposition(app, "Full Access system settings link")
        }
        XCTAssertEqual(preferenceChoice("tapSound.off", in: app).label, "ပိတ်ထားမည်")
        XCTAssertEqual(preferenceChoice("tapSound.on", in: app).label, "ဖွင့်ထားမည်")
        let soundLink = preferenceChoice("tapSound.guide", in: app)
        XCTAssertEqual(soundLink.label, "ခလုတ်နှိပ်သံ ဖွင့်နည်း")
        XCTAssertGreaterThan(soundLink.frame.midY, app.cells["tapSound.on"].frame.midY)
        captureComposition(app, "Tap sound guide row")
        XCTAssertEqual(table.descendants(matching: .any)["keyboardPreferences.header.7"].label, "ခလုတ်နှိပ်သံ")
        XCTAssertEqual(preferenceChoice("longPressDelay.long", in: app).label, "ရှည်")
        captureComposition(app, "Burmese touch and feedback choices")
        XCTAssertEqual(preferenceChoice("aaCorrection.on", in: app).label, "ပြင်ပါ")
        XCTAssertEqual(preferenceChoice("aaCorrection.off", in: app).label, "မပြင်ပါနှင့်")
        let header = table.descendants(matching: .any)["keyboardPreferences.header.9"]
        XCTAssertEqual(header.label, "ရေးချ (ာ) နှင့် မောက်ချ (ါ) ကို အလိုအလျောက်")
        captureComposition(app, "Burmese vowel correction")
    }

    func testBurmeseAACorrectionPreferenceInPracticeField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openKeyboardPreferences(in: app)
        let original = preferenceChoice("aaCorrection.on", in: app).isSelected
        defer {
            openKeyboardPreferences(in: app)
            preferenceChoice(original ? "aaCorrection.on" : "aaCorrection.off", in: app).tap()
        }

        let field = app.textViews["practice"]
        for enabled in [true, false] {
            if !enabled { openKeyboardPreferences(in: app) }
            preferenceChoice(enabled ? "aaCorrection.on" : "aaCorrection.off", in: app).tap()
            returnToPractice(in: app, language: "Burmese")
            for key in ["ခ", "ာ", "က", "ါ"] { app.buttons["key." + key].tap() }
            let expected = enabled ? "ခါကာ" : "ခါကာခာကါ"
            XCTAssertEqual(field.value as? String, expected)

            openEmoji(in: app)
            let query = app.buttons["emoji.search.query"]
            query.tap()
            for key in ["ပ", "ော"] { app.buttons["key." + key].tap() }
            XCTAssertEqual(query.value as? String, enabled ? "ပေါ" : "ပော")
            app.buttons["emoji.search.done"].tap()
            XCTAssertEqual(field.value as? String, expected)
        }
    }

    func testAppCapitalizationPreferenceChangesShiftWhenKeyboardReopens() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)

        let previous = setCapitalization("off", in: app)
        defer { setCapitalization(previous, in: app) }
        XCTAssertTrue(app.buttons["key.t"].isHittable)
        setCapitalization("sentenceStarts", in: app)
        XCTAssertTrue(app.buttons["key.T"].isHittable)
        app.buttons["Switch to Burmese"].tap()
        app.buttons["key.က"].tap()
        app.buttons["Switch to English"].tap()
        XCTAssertTrue(app.buttons["key.t"].isHittable)

        setCapitalization("firstEnglishWord", in: app)
        app.buttons["key.T"].tap()
        app.buttons["Space"].tap()
        XCTAssertTrue(app.buttons["key.m"].isHittable)
        setCapitalization("everyEnglishWord", in: app)
        app.buttons["key.M"].tap()
        XCTAssertEqual(field.value as? String, "က T M")

        openKeyboardPreferences(in: app)
        let sentenceStarts = preferenceChoice("capitalization.sentenceStarts", in: app)
        let everyWord = preferenceChoice("capitalization.everyEnglishWord", in: app)
        sentenceStarts.tap()
        XCTAssertTrue(sentenceStarts.isSelected)
        XCTAssertFalse(everyWord.isSelected)
        everyWord.tap()
        for (style, example) in [("off", "hello. see you soon."), ("sentenceStarts", "The team meets today."),
                                 ("firstEnglishWord", "ဒီနေ့ Team meeting"), ("everyEnglishWord", "ဒီနေ့ Team Meeting")] {
            let choice = preferenceChoice("capitalization." + style, in: app)
            XCTAssertEqual(choice.value as? String, example)
            XCTAssertEqual(choice.isSelected, style == "everyEnglishWord")
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Auto-Capitalization choices"
        attachment.lifetime = .keepAlways
        add(attachment)
        returnToPractice(in: app, language: "English")
        XCTAssertEqual(field.value as? String, "က T M")
        app.buttons["Space"].tap()
        XCTAssertTrue(app.buttons["key.T"].isHittable)
    }

    func testCapitalizesStandalonePronounOnSpaceAndPunctuation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for key in "say i think it is i," {
            if key == " " { app.buttons["Space"].tap() }
            else { app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(key))).firstMatch.tap() }
        }
        XCTAssertEqual(field.value as? String, "Say I think it is I,")
    }

    func testMissingApostrophesInThePracticeField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for (keys, title) in [("im", "I'm"), ("dont", "don't")] {
            for key in keys {
                let button = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(key))).firstMatch
                button.tap()
            }
            let correction = app.buttons["completion." + title]
            XCTAssertTrue(correction.waitForExistence(timeout: 4))
            XCTAssertEqual(correction.frame.midX, field.frame.midX, accuracy: 3)
            correction.tap()
        }
        XCTAssertEqual(field.value as? String, "I'm don't")
        for key in "well" { app.buttons["key." + String(key)].tap() }
        XCTAssertTrue(app.buttons["completion.we'll"].waitForExistence(timeout: 4))
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, "I'm don't well ")
    }

    func testSentenceShortcutsAndSymbolPagesInBothLanguages() {
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["key.က"].tap()
        app.buttons["Space"].doubleTap()
        XCTAssertEqual(field.value as? String, "က။ ")
        app.buttons["Switch to English"].tap()
        let letter = app.buttons["key.Q"].exists ? "Q" : "q"
        app.buttons["key." + letter].tap()
        app.buttons["Space"].doubleTap()
        XCTAssertEqual(field.value as? String, "က။ " + letter + ". ")
        app.buttons["Show symbols"].tap()
        app.buttons["Space"].tap()
        app.buttons["key.1"].tap()
        app.buttons["key.2"].tap()
        app.buttons["Space"].tap()
        app.buttons["key.q"].tap()
        XCTAssertEqual(field.value as? String, "က။ " + letter + ".  12 q")
    }

    func testEmojiBackReturnsToActiveKeyboard() {
        let app = XCUIApplication()
        app.launch()
        app.textViews["practice"].tap()
        selectKeyboard("Burmese", in: app)
        openEmoji(in: app)
        let back = app.buttons["Back to Keyboard"]
        let backFrame = back.frame
        XCTAssertGreaterThan(app.buttons["emoji.search.query"].frame.width, backFrame.width)
        back.tap()
        XCTAssertTrue(app.buttons["Switch to English"].isHittable)
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        XCTAssertEqual(app.buttons["Back to emoji list"].frame.midX, backFrame.midX, accuracy: 1)
        XCTAssertEqual(app.buttons["Back to emoji list"].frame.width, backFrame.width, accuracy: 1)
        app.buttons["Switch to English"].tap()
        app.buttons["Back to emoji list"].tap()
        app.buttons["Back to Keyboard"].tap()
        XCTAssertTrue(app.buttons["Switch to Burmese"].isHittable)
    }

    func testEmojiSearchClearsVisibleHostSuggestions() {
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let lower = app.buttons["key.h"]
        (lower.exists ? lower : app.buttons["key.H"]).tap()
        app.buttons["key.e"].tap()
        let candidates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "completion."))
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 3))
        let original = field.value as? String
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        XCTAssertEqual(candidates.count, 0)
        app.buttons["key.c"].tap()
        XCTAssertEqual(app.buttons["emoji.search.query"].value as? String, "c")
        XCTAssertEqual(field.value as? String, original)
    }

    func testMovingHostCaretExitsEmojiSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for letter in "hello" {
            let key = app.buttons["key." + String(letter)]
            (key.exists ? key : app.buttons["key." + letter.uppercased()]).tap()
        }
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        app.buttons["key.c"].tap()
        XCTAssertEqual(app.buttons["emoji.search.query"].value as? String, "c")

        // Move from the end to the start without dismissing the keyboard.
        field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 6, dy: 24)).tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["emoji.search.query"].exists)
        let x = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.x")).firstMatch
        x.tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "xhello")
    }

    func testReturningToSameHostCaretExitsEmojiSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for text in ["", "hi"] {
            for character in text {
                let key = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(character))).firstMatch
                key.tap()
            }
            openEmoji(in: app)
            app.buttons["emoji.search.query"].tap()
            app.buttons["key.c"].tap()
            // Tap blank space on the first text line: the insertion point stays at its end.
            field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 160, dy: 24)).tap()
            XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 3))
            XCTAssertFalse(app.buttons["emoji.search.query"].exists)
            XCTAssertEqual((field.value as? String)?.lowercased(), text)
        }
    }

    func testSelectingHostTextExitsEmojiSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for character in "hi red go" {
            if character == " " { app.buttons["Space"].tap(); continue }
            let key = app.buttons["key." + String(character)]
            (key.exists ? key : app.buttons["key." + character.uppercased()]).tap()
        }
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 54, dy: 24)).doubleTap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["emoji.search.query"].exists)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual((field.value as? String)?.lowercased().split(separator: " "), ["hi", "go"])
    }

    func testDoneExitsEmptyAndPopulatedEmojiSearch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let menu = app.buttons["MBoard Menu"]
        let mic = app.buttons["speechMic"]
        let space = app.buttons["Space"]
        let normalKeyHeight = space.frame.height
        for query in ["", "cat"] {
            openEmoji(in: app)
            app.buttons["emoji.search.query"].tap()
            for letter in query { app.buttons["key." + String(letter)].tap() }
            app.buttons["Search"].tap()
            XCTAssertTrue(app.buttons["emoji.search.done"].isHittable)
            XCTAssertEqual(field.value as? String, "")
            XCTAssertFalse(menu.exists)
            XCTAssertFalse(mic.exists)
            XCTAssertEqual(space.frame.height, normalKeyHeight, accuracy: 2)
            let searchBottom = app.buttons["emoji.search.query"].frame.maxY
            let firstRow = app.buttons["key.1"].exists ? app.buttons["key.1"] : app.buttons["key.q"]
            XCTAssertEqual(firstRow.frame.minY - searchBottom, 8, accuracy: 1)
            app.buttons["emoji.search.done"].tap()
            XCTAssertTrue(menu.isHittable)
            XCTAssertTrue(mic.isHittable)
            XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 3))
            XCTAssertFalse(app.buttons["emoji.search.query"].exists)
            XCTAssertEqual(field.value as? String, "")
        }
        let h = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.h")).firstMatch
        h.tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), "h")
    }

    func testRepeatedEmojiTapsKeepTheirGridPosition() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        openEmoji(in: app)

        let grid = app.collectionViews["emoji.grid"]
        let glyph = "😂"
        let cell = grid.cells["emoji.item." + glyph]
        XCTAssertTrue(cell.waitForExistence(timeout: 3))
        // Resolve the screen position once, just as a user would tap the same spot.
        let point = cell.frame
        let spot = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.midX - app.frame.minX, dy: point.midY - app.frame.minY))
        for _ in 0..<3 { spot.tap() }
        XCTAssertEqual(field.value as? String, String(repeating: glyph, count: 3))
        XCTAssertEqual(cell.frame, point)
        let recent = grid.cells["emoji.recent." + glyph]
        XCTAssertTrue(recent.isHittable)
        let recentPosition = recent.frame
        recent.tap()
        XCTAssertEqual(recent.frame, recentPosition)
        XCTAssertEqual(cell.frame, point)

        app.buttons["emoji.category.Flags"].tap()
        XCTAssertTrue(grid.staticTexts["Flags"].isHittable)
        app.buttons["emoji.category.People & Body"].tap()
        let hand = grid.cells["emoji.item.👍"]
        XCTAssertTrue(hand.isHittable)
        let handPosition = hand.frame
        hand.press(forDuration: 1)
        let tone = grid.cells["emoji.item.👍🏽"]
        XCTAssertTrue(tone.waitForExistence(timeout: 3))
        tone.tap()
        XCTAssertTrue(hand.waitForExistence(timeout: 3))
        XCTAssertEqual(hand.frame, handPosition)
        XCTAssertEqual(field.value as? String, String(repeating: glyph, count: 4) + "👍🏽")

        app.buttons["Back to Keyboard"].tap()
        openEmoji(in: app)
        XCTAssertTrue(cell.waitForExistence(timeout: 3))
        XCTAssertEqual(cell.frame, point)
        XCTAssertEqual(grid.cells["emoji.recent.👍🏽"].frame, recentPosition)
        XCTAssertGreaterThan(recent.frame.midX, recentPosition.midX)
        spot.tap()
        XCTAssertEqual(field.value as? String, String(repeating: glyph, count: 4) + "👍🏽" + glyph)
    }

    func testRecentEmojiReorderOnlyAfterLeavingTheRow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        openEmoji(in: app)

        let grid = app.collectionViews["emoji.grid"]
        let laugh = grid.cells["emoji.item.😂"]
        XCTAssertTrue(laugh.waitForExistence(timeout: 3))
        let categoryPosition = laugh.frame
        laugh.tap()
        let recentLaugh = grid.cells["emoji.recent.😂"]
        let leftSlot = recentLaugh.frame
        grid.cells["emoji.item.😊"].tap()
        let recentSmile = grid.cells["emoji.recent.😊"]
        XCTAssertEqual(recentSmile.frame, leftSlot)
        let secondSlot = recentLaugh.frame
        XCTAssertGreaterThan(secondSlot.midX, leftSlot.midX)

        let tapPoint = app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: secondSlot.midX - app.frame.minX, dy: secondSlot.midY - app.frame.minY))
        tapPoint.tap()
        tapPoint.tap()
        XCTAssertEqual(field.value as? String, "😂😊😂😂")
        XCTAssertEqual(recentLaugh.frame, secondSlot)
        grid.swipeUp()
        XCTAssertFalse(recentLaugh.isHittable)
        app.buttons["emoji.category.Recently Used"].tap()
        XCTAssertEqual(recentLaugh.frame, leftSlot)

        recentSmile.tap()
        XCTAssertEqual(recentSmile.frame, secondSlot)
        app.buttons["emoji.category.Flags"].tap()
        app.buttons["emoji.category.Recently Used"].tap()
        XCTAssertEqual(recentSmile.frame, leftSlot)
        recentLaugh.tap()
        app.buttons["emoji.search.query"].tap()
        app.buttons["Back to emoji list"].tap()
        XCTAssertEqual(recentLaugh.frame, leftSlot)

        recentSmile.tap()
        app.buttons["Back to Keyboard"].tap()
        openEmoji(in: app)
        XCTAssertTrue(recentSmile.waitForExistence(timeout: 3))
        XCTAssertEqual(recentSmile.frame, leftSlot)
        XCTAssertEqual(laugh.frame, categoryPosition)
    }

    func testEmojiCommonSearchAndPersistentRecents() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        openEmoji(in: app)
        let search = app.buttons["emoji.search.query"]
        search.tap()
        for query in ["happy", "thanks", "love", "lol", "pink heart"] {
            for character in query {
                if character == " " { app.buttons["Space"].tap() }
                else { app.buttons["key." + String(character)].tap() }
            }
            let expected = ["happy": "😊", "thanks": "🙏", "love": "❤️", "lol": "😂", "pink heart": "🩷"][query]!
            let emoji = app.collectionViews["emoji.grid"].cells["emoji.item." + expected]
            XCTAssertTrue(emoji.waitForExistence(timeout: 3))
            XCTAssertTrue(emoji.isHittable)
            if query == "lol" { XCTAssertFalse(app.collectionViews["emoji.grid"].cells["emoji.item.🍭"].exists) }
            if query == "thanks" {
                emoji.press(forDuration: 0.8)
                app.buttons["Back to emoji search results"].tap()
                XCTAssertEqual(search.value as? String, query)
                XCTAssertTrue(emoji.waitForExistence(timeout: 3))
                XCTAssertTrue(app.buttons["Back to emoji list"].isHittable)
            }
            if query == "love" || query == "pink heart" {
                emoji.tap()
                XCTAssertEqual(field.value as? String, query == "love" ? "❤️" : "❤️🩷")
                XCTAssertTrue(search.exists, "Inserting a result keeps search available.")
                XCTAssertEqual(search.value as? String, query)
            }
            app.buttons["Clear emoji search"].tap()
            if query == "love" {
                app.buttons["Back to emoji list"].tap()
                XCTAssertTrue(app.collectionViews["emoji.grid"].cells["emoji.recent.❤️"].isHittable)
                search.tap()
            }
        }
        app.buttons["Back to emoji list"].tap()
        XCTAssertTrue(app.collectionViews["emoji.grid"].cells["emoji.recent.🩷"].isHittable)
        app.buttons["Back to Keyboard"].tap()
        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("English", in: app)
        openEmoji(in: app)
        let grid = app.collectionViews["emoji.grid"]
        XCTAssertTrue(grid.cells["emoji.recent.🩷"].waitForExistence(timeout: 3))
        XCTAssertTrue(grid.cells["emoji.recent.❤️"].isHittable)
        XCTAssertTrue(grid.cells["emoji.item.😂"].isHittable, "Common emoji remain near the front of the full list.")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Common emoji in the full scrollable list"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testCopyTranslationKeepsMultilinePreviewAndDraft() throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        let original = "မင်္ဂလာပါ။ နေကောင်းလား။\nဒီနေ့ ရုံးမသွားဘူး။\n\nကိုအောင်ကို ဖုန်းဆက်ပေးပါလား။"
        let expected = "Hello. How are you doing?\nI won't go to work today.\n\nPlease call Ko Aung."
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = original
        for enabled in [true, false] {
            if !enabled { app.terminate(); setAccess(false) }
            app.launch()
            let field = app.textViews["practice"]
            field.tap()
            selectKeyboard("Burmese", in: app)
            XCTAssertEqual(field.value as? String, original)
            app.buttons["toolbarTranslate"].tap()
            let copy = app.buttons["copyTranslation"]
            XCTAssertTrue(copy.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertEqual(copy.label, "Copy translation")
            let before = UIPasteboard.general.changeCount
            copy.tap()
            captureComposition(app, enabled ? "Copy with Full Access" : "Copy without Full Access")
            XCTAssertEqual(copy.label, "Translation copied")
            XCTAssertNotEqual(UIPasteboard.general.changeCount, before)
            XCTAssertEqual(field.value as? String, original)
            XCTAssertEqual(app.staticTexts["translationPreview"].label, expected)
            app.buttons["cancelTranslation"].tap()
            XCTAssertEqual(field.value as? String, original)
        }
    }

    func testShortDraftCanAlsoAddBelow() throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        let original = "ဒီနေ့ ရုံးမသွားဘူး။"
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = original
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["toolbarTranslate"].tap()
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        let result = preview.label
        XCTAssertTrue(app.buttons["replaceTranslation"].isEnabled)
        let copy = app.buttons["copyTranslation"]
        let initialFrame = copy.frame
        copy.tap()
        XCTAssertEqual(copy.label, "Translation copied")
        XCTAssertEqual(copy.frame, initialFrame)
        captureComposition(app, "Copied from toolbar")
        app.buttons["appendTranslation"].tap()
        checkAddedNotice(app)
        XCTAssertEqual(field.value as? String, original + "\n\n" + result)
    }

    func testTranslationAfterDeletingLetterFollowingFullStop() throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let source = "ဒီနေ့ ရုံးမသွားဘူး။"
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, source + "က")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, source)
        let translate = app.buttons["toolbarTranslate"]
        let preview = app.staticTexts["translationPreview"]
        translate.tap()
        // UIKit can report an empty proxy after deleting the next sentence.
        // A refusal must preserve the draft and allow a fresh caret to recover.
        if app.buttons["စာကိုဖတ်လို့မရပါ၊ ပြန်စမ်းကြည့်ပါ"].waitForExistence(timeout: 2) {
            print("Empty proxy after Delete. Repositioning the caret.")
            XCTAssertEqual(field.value as? String, source)
            XCTAssertFalse(app.buttons["replaceTranslation"].exists)
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            translate.tap()
        }
        XCTAssertTrue(preview.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertEqual(preview.label, "I won't go to work today.")
        XCTAssertEqual(field.value as? String, source)
        app.buttons["cancelTranslation"].tap()
    }

    private func idleBeforeTranslation(_ translate: XCUIElement, defaultSeconds: Int) {
        let seconds = ProcessInfo.processInfo.environment["MBOARD_TRANSLATION_IDLE_SECONDS"]
            .flatMap(Int.init) ?? defaultSeconds
        guard seconds > 0 else { return }
        print("Keyboard idle start", Date().timeIntervalSince1970)
        Thread.sleep(forTimeInterval: TimeInterval(seconds))
        print("Keyboard idle end", Date().timeIntervalSince1970)
        XCTAssertTrue(translate.isEnabled)
    }

    // Let the outgoing host finish backgrounding before testing the incoming
    // keyboard. Refocusing an already visible keyboard can hide the regression.
    func testTranslationAfterHostSwitchesAndIdle() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let raw = environment["MBOARD_TRANSLATION_HOST_CYCLES"],
              let cycles = Int(raw), cycles > 0 else {
            throw XCTSkip("Set MBOARD_TRANSLATION_HOST_CYCLES for the cross-app keyboard test.")
        }
        _ = try translationTestGroup()
        continueAfterFailure = false
        let source = "ထမင်းစားပြီးပြီလား"
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = source
        app.launch()
        let practice = app.textViews["practice"]
        practice.tap()
        selectKeyboard("Burmese", in: app)
        let (safari, draft) = try openSafariDraft(source)

        func check(_ host: XCUIApplication, _ field: XCUIElement, idle: Bool = false) {
            let translate = host.buttons["toolbarTranslate"]
            if !translate.waitForExistence(timeout: 1) { field.tap() }
            XCTAssertTrue(translate.waitForExistence(timeout: 4))
            Thread.sleep(forTimeInterval: 1)
            XCTAssertTrue(translate.isEnabled)
            if idle { idleBeforeTranslation(translate, defaultSeconds: 65) }
            translate.tap()
            let preview = host.staticTexts["translationPreview"]
            XCTAssertTrue(preview.waitForExistence(timeout: 12))
            XCTAssertEqual(preview.label, "Have you finished eating yet?")
            host.buttons["cancelTranslation"].tap()
            XCTAssertEqual(field.value as? String, source)
        }

        for cycle in 1...cycles {
            if cycle > 1 { safari.activate() }
            check(safari, draft)
            app.activate()
            check(app, practice, idle: cycle == cycles)
            print("Keyboard host cycle", cycle, Date().timeIntervalSince1970)
        }
    }

    func testOneWordTranslationAfterKeyboardReopens() throws {
        guard let raw = ProcessInfo.processInfo.environment["MBOARD_TRANSLATION_REOPENS"],
              let reopens = Int(raw), reopens > 0 else {
            throw XCTSkip("Set MBOARD_TRANSLATION_REOPENS for the keyboard lifetime test.")
        }
        _ = try translationTestGroup()
        continueAfterFailure = false
        let source = "မင်္ဂလာပါ"
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let translate = app.buttons["toolbarTranslate"]
        func translatedWord() -> String {
            translate.tap()
            let preview = app.staticTexts["translationPreview"]
            XCTAssertTrue(preview.waitForExistence(timeout: 12))
            let result = preview.label
            XCTAssertFalse(result.isEmpty)
            XCTAssertNotEqual(result, source)
            app.buttons["cancelTranslation"].tap()
            XCTAssertEqual(field.value as? String, source)
            return result
        }
        let initial = translatedWord()
        for cycle in 1...reopens {
            menuChoice("Hide Keyboard", in: app).tap()
            XCTAssertTrue(translate.waitForNonExistence(timeout: 4))
            field.tap()
            XCTAssertTrue(translate.waitForExistence(timeout: 4))
            print("Keyboard reopen", cycle, Date().timeIntervalSince1970)
        }
        idleBeforeTranslation(translate, defaultSeconds: 65)
        XCTAssertEqual(translatedWord(), initial)
    }

    // Keep one field and keyboard open so relaunches cannot mask retained state.
    func testRepeatedToolbarTranslation() throws {
        guard let value = ProcessInfo.processInfo.environment["MBOARD_TRANSLATION_CYCLES"],
              let cycles = Int(value), cycles > 0 else {
            throw XCTSkip("Set MBOARD_TRANSLATION_CYCLES for a sustained keyboard run.")
        }
        _ = try translationTestGroup()
        continueAfterFailure = false
        let source = "ထမင်းစားပြီးပြီလား"
        let english = "Have you finished eating yet?"
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let translate = app.buttons["toolbarTranslate"]
        let preview = app.staticTexts["translationPreview"]
        let key = app.buttons["key.က"]
        // Catch transient errors before the four-second notice disappears.
        let failed = app.buttons["စာကိုဖတ်လို့မရပါ၊ ပြန်စမ်းကြည့်ပါ"]
        let retry = app.buttons["retryTranslation"]
        for cycle in 1...cycles {
            let start = Date()
            translate.tap()
            while !preview.exists && Date().timeIntervalSince(start) < 12 {
                XCTAssertFalse(failed.exists, "Draft read failed on cycle \(cycle)")
                XCTAssertFalse(retry.exists, "Translation failed on cycle \(cycle)\n" + app.debugDescription)
                Thread.sleep(forTimeInterval: 0.08)
            }
            XCTAssertTrue(preview.exists, "Cycle \(cycle)\n" + app.debugDescription)
            let elapsed = Date().timeIntervalSince(start)
            XCTAssertEqual(preview.label, english)
            XCTAssertEqual(field.value as? String, source)
            if cycle.isMultiple(of: 3) {
                app.buttons["replaceTranslation"].tap()
                let undo = app.buttons["Undo translation"]
                if !undo.exists { XCTAssertTrue(undo.waitForExistence(timeout: 5)) }
                XCTAssertEqual(field.value as? String, english)
                undo.tap()
            } else {
                app.buttons["cancelTranslation"].tap()
            }
            XCTAssertTrue(translate.isHittable)
            XCTAssertEqual(field.value as? String, source)
            if cycle.isMultiple(of: 5) {
                key.tap()
                XCTAssertEqual(field.value as? String, source + "က")
                app.buttons["Delete"].firstMatch.tap()
                XCTAssertEqual(field.value as? String, source)
            }
            print("Translation cycle", cycle, "start", start.timeIntervalSince1970,
                  "preview seconds", elapsed, "end", Date().timeIntervalSince1970)
        }
        idleBeforeTranslation(translate, defaultSeconds: 0)
        translate.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        XCTAssertEqual(preview.label, english)
        app.buttons["appendTranslation"].tap()
        checkAddedNotice(app)
        key.tap()
        XCTAssertEqual(field.value as? String, source + "\n\n" + english + "က")
    }

    func testDirectTranslationReviewReplaceAndUndo() throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Use a simulator with the shared translation pack installed.")
        }
        let model = TranslationModel(root: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Application Support/Translation/English"))
        try XCTSkipUnless(model.installed, "Install the English pack in MBoard or MSpeech.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for key in ["က", "ိ", "ု"] { app.buttons["key." + key].tap() }
        let original = try XCTUnwrap(field.value as? String)
        let button = app.buttons["toolbarTranslate"]
        XCTAssertTrue(button.isHittable)
        let typingTop = button.frame.minY
        button.tap()
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 12), app.debugDescription)
        let output = preview.label
        XCTAssertFalse(output.isEmpty)
        XCTAssertNotEqual(output, original)
        XCTAssertEqual(field.value as? String, original)
        let language = app.buttons["translationLanguage"]
        if #available(iOS 18, *) {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: language)
            wait(for: [ready], timeout: 15)
            XCTAssertTrue(language.isHittable)
        }
        let cancel = app.buttons["cancelTranslation"].frame
        let replace = app.buttons["replaceTranslation"].frame
        XCTAssertEqual(cancel.minY - 12, typingTop - KeyboardSizing.topInset, accuracy: 2)
        XCTAssertGreaterThanOrEqual(cancel.height, 44)
        let append = app.buttons["appendTranslation"].frame
        XCTAssertEqual(append.width, replace.width, accuracy: 1)
        let copy = app.buttons["copyTranslation"].frame
        XCTAssertGreaterThanOrEqual(copy.width, 44)
        XCTAssertGreaterThanOrEqual(copy.height, 44)
        XCTAssertGreaterThan(copy.midX, append.midX)
        XCTAssertEqual(copy.midY, cancel.midY, accuracy: 1)
        XCTAssertEqual(app.frame.maxX - copy.maxX, cancel.minX, accuracy: 1)
        XCTAssertGreaterThan(append.width + replace.width, app.frame.width * 0.8)
        XCTAssertGreaterThanOrEqual(cancel.width, 44)
        XCTAssertLessThan(cancel.maxY, preview.frame.minY)
        XCTAssertLessThan(cancel.midX, replace.midX)
        if #available(iOS 18, *) {
            XCTAssertEqual(cancel.midY, language.frame.midY, accuracy: 2)
            XCTAssertEqual(language.frame.midX, app.frame.midX, accuracy: 2)
        }
        XCTAssertTrue(app.buttons["replaceTranslation"].isEnabled)
        captureComposition(app, "Direct translation")
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, original)
        button.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        app.buttons["replaceTranslation"].tap()
        let undo = app.buttons["speechPreview"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, output)
        XCTAssertEqual(undo.label, "Undo translation")
        XCTAssertFalse(app.buttons["အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"].exists)
        undo.tap()
        XCTAssertEqual(field.value as? String, original)
    }

    func testMissingTranslationModelOffersSetupWithoutEditing() throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Set the simulator App Group path.")
        }
        let model = TranslationModel(root: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Application Support/Translation/English"))
        try XCTSkipIf(model.installed, "Use a simulator without the translation pack.")
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["key.က"].tap()
        app.buttons["toolbarTranslate"].tap()
        let setup = app.buttons["requestTranslationSetup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["replaceTranslation"].exists)
        captureComposition(app, "Missing English model")
        setup.tap()
        XCTAssertTrue(app.buttons["downloadTranslationModel"].waitForExistence(timeout: 5))
    }

    func testTranslationSetupInMBoard() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        app.launch()
        let setup = app.cells["openTranslation"]
        for _ in 0..<5 where !setup.isHittable { app.tables.firstMatch.swipeUp() }
        setup.tap()
        XCTAssertTrue(app.staticTexts["Burmese ↔ English"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["downloadTranslationModel"].exists || app.buttons["Remove Model"].exists)
        if #available(iOS 18, *) {
            XCTAssertTrue(app.activityIndicators["loadingTranslationLanguages"].waitForNonExistence(timeout: 12))
        }
        captureComposition(app, "Translation setup")
        let guide = app.buttons["openTranslationGuide"]
        for _ in 0..<4 where !guide.isHittable { app.swipeUp() }
        guide.tap()
        XCTAssertTrue(app.navigationBars["ကီးဘုတ်တွင် ဘာသာပြန်ခြင်း"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["English ဘာသာပြန်စနစ်"].exists)
        XCTAssertTrue(app.staticTexts["ဘာသာပြန်ခြင်း"].exists)
        XCTAssertTrue(app.staticTexts["မြန်မာလို ဖတ်ရန်"].exists)
        if #available(iOS 18, *) { XCTAssertTrue(app.staticTexts["အခြားဘာသာစကား"].exists) }
        captureComposition(app, "Keyboard translation guide")
        let undo = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Undo'")).firstMatch
        for _ in 0..<6 where !undo.isHittable { app.swipeUp() }
        XCTAssertTrue(undo.isHittable)
        XCTAssertTrue(app.staticTexts["စာဆုံးရှုံးမှု"].exists)
        XCTAssertTrue(app.staticTexts["သတိပြုရန်"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '၂၀၀၀'")).firstMatch.exists)
        captureComposition(app, "Keyboard translation cautions")
        app.buttons["closeTranslationGuide"].tap()
        XCTAssertTrue(app.navigationBars["Translation"].waitForExistence(timeout: 4))
    }

    @MainActor func testTranslationProgressAndFailuresInSuggestionStrip() async throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator companion App Group path.")
        }
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        let app = XCUIApplication()
        continueAfterFailure = false
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let notice = app.buttons["speechPreview"]
        let space = app.buttons["Space"]
        let keys = space.frame
        func expectMessage(_ title: String) async {
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", title), object: notice)
            await fulfillment(of: [shown], timeout: 3)
            XCTAssertFalse(notice.isEnabled)
            XCTAssertEqual(space.frame, keys)
            XCTAssertTrue(space.isHittable)
            XCTAssertFalse(app.buttons["replaceTranslation"].exists)
        }
        try bridge.report(.missingModel, invoked: Date())
        await expectMessage("MSpeech တွင် English ရယူပါ")
        captureComposition(app, "Translation model notice")
        XCTAssertTrue(notice.waitForNonExistence(timeout: 5))

        let empty = try bridge.begin(includesWholeField: true)
        await expectMessage("စာကိုဖတ်လို့မရပါ၊ ပြန်စမ်းကြည့်ပါ")
        XCTAssertEqual(bridge.takeReply(empty), .noSelection)
        bridge.finish(empty)
        app.buttons["key.က"].tap()
        XCTAssertFalse(notice.exists)

        try bridge.report(.missingLanguage("Thai"), invoked: Date())
        await expectMessage("MSpeech တွင် Thai ရယူပါ")
        app.buttons["key.မ"].tap()
        XCTAssertFalse(notice.exists)
        let original = try XCTUnwrap(field.value as? String)
        let request = try bridge.begin(includesWholeField: true)
        await expectMessage("ဘာသာပြန်နေသည်…")
        XCTAssertEqual(bridge.takeReply(request), .selected(original))
        bridge.finish(request)
        await expectMessage("ဘာသာပြန်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ")
        XCTAssertEqual(field.value as? String, original)
    }

    @MainActor func testTranslationPreviewHidesSuggestionsUntilCancelled() async throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator companion App Group path.")
        }
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        let app = XCUIApplication()
        continueAfterFailure = false
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let previous = setMenuChoice("Word Suggestions", enabled: true, in: app)
        defer { if !previous { setMenuChoice("Word Suggestions", enabled: false, in: app) } }
        app.buttons.matching(NSPredicate(format: "identifier =[c] 'key.h'")).firstMatch.tap()
        let suggestion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 4))
        let draft = try XCTUnwrap(field.value as? String)
        let request = try bridge.begin(includesWholeField: true)
        defer { bridge.finish(request) }
        XCTAssertTrue(app.buttons["speechPreview"].waitForExistence(timeout: 4))
        XCTAssertEqual(bridge.takeReply(request), .selected(draft))
        try bridge.publish("Hello", for: request)
        let cancel = app.buttons["cancelTranslation"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        let peer = DictationBridge(directory: URL(fileURLWithPath: group).appendingPathComponent("Library/Caches/MSpeech-v1"))
        let reservation = try await peer.reserveMicrophone(at: Date())
        XCTAssertNil(reservation, "A dictation shortcut must not start behind the translation preview")
        // Let a debounced lookup triggered by the end of progress finish.
        XCTAssertFalse(suggestion.waitForExistence(timeout: 1))
        captureComposition(app, "Translation preview without suggestions")
        cancel.tap()
        XCTAssertTrue(suggestion.waitForExistence(timeout: 4))
        XCTAssertTrue(suggestion.isHittable)
        XCTAssertEqual(field.value as? String, draft)
    }

    @MainActor func testTranslationProtectsSelectionAndReviewsWholeDraft() async throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator companion App Group path.")
        }
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        let app = XCUIApplication()
        continueAfterFailure = false
        try enableDictationAccess(in: app)
        app.launch()
        openThemes(in: app)
        let originalTheme = try XCTUnwrap(app.cells.allElementsBoundByIndex.first {
            $0.identifier.hasPrefix("theme.") && $0.isSelected
        }?.identifier)
        defer {
            app.terminate()
            app.launch()
            openThemes(in: app)
            app.cells[originalTheme].tap()
            app.navigationBars["Themes"].buttons["closeThemes"].tap()
        }
        app.cells["theme.system"].tap()
        app.navigationBars["Themes"].buttons["closeThemes"].tap()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for character in "hi red go" {
            if character == " " { app.buttons["Space"].tap(); continue }
            let lower = app.buttons["key." + String(character)]
            (lower.exists ? lower : app.buttons["key." + character.uppercased()]).tap()
        }
        let original = try XCTUnwrap(field.value as? String)
        field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 54, dy: 24)).doubleTap()
        let selection = try bridge.begin(includesWholeField: true)
        var selectionReply: TranslationBridge.Reply?
        for _ in 0..<35 {
            selectionReply = bridge.takeReply(selection)
            if selectionReply != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        bridge.finish(selection)
        XCTAssertEqual(selectionReply, .noSelection)
        XCTAssertFalse(app.buttons["replaceTranslation"].exists)
        XCTAssertEqual(field.value as? String, original)
        func preview(_ english: String = "blue", addBelow: Bool = false) async throws {
            field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 24)).tap()
            let request = try bridge.begin(includesWholeField: true)
            defer { bridge.finish(request) }
            var reply: TranslationBridge.Reply?
            for _ in 0..<35 {
                reply = bridge.takeReply(request)
                if reply != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(reply, .selected(original))
            try bridge.publish(english, for: request)
            let action = app.buttons[addBelow ? "appendTranslation" : "replaceTranslation"]
            XCTAssertTrue(action.waitForExistence(timeout: 5))
            XCTAssertEqual(action.label, addBelow ? "အောက်မှာထည့်ပါ" : "အစားထိုးပါ")
            XCTAssertFalse(app.buttons["Space"].isHittable)
            XCTAssertTrue(bridge.wasReceived(request))
            XCTAssertEqual(field.value as? String, original)
        }
        try await preview()
        let text = app.staticTexts["translationPreview"]
        XCTAssertEqual(text.label, "blue")
        let actions = app.buttons["appendTranslation"].frame
        XCTAssertLessThan(app.buttons["cancelTranslation"].frame.maxY, text.frame.minY)
        XCTAssertGreaterThan(text.frame.height, 12)
        XCTAssertEqual(text.frame.midX, app.frame.midX, accuracy: 4)
        XCTAssertGreaterThan(actions.minY - text.frame.maxY, 24)
        // Sample clear space beside the centered title in the host's current appearance.
        func backgroundRGB(_ element: XCUIElement) throws -> [Int] {
            let image = CIImage(cgImage: try XCTUnwrap(element.screenshot().image.cgImage))
            var pixel = [UInt8](repeating: 0, count: 4)
            CIContext().render(image, toBitmap: &pixel, rowBytes: 4,
                               bounds: CGRect(x: 2, y: image.extent.midY, width: 1, height: 1),
                               format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return pixel.prefix(3).map(Int.init)
        }
        let systemPreview = try backgroundRGB(text)
        captureComposition(app, "Centered English translation")
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, original)
        // Tapping the already-focused caret here would reopen the host edit
        // menu over the theme picker on recent iOS versions.
        menuChoice("Themes", in: app).tap()
        visibleMenuItem("Harbor", in: app).tap()
        let harborSpace = try backgroundRGB(app.buttons["Space"])
        try await preview()
        for (channel, expected) in zip(try backgroundRGB(text), systemPreview) {
            XCTAssertLessThanOrEqual(abs(channel - expected), 5, "Translation should keep the system backdrop.")
        }
        captureComposition(app, "System translation preview with Harbor selected")
        field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 18, dy: 24)).doubleTap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                   object: app.buttons["replaceTranslation"])
        await fulfillment(of: [dismissed], timeout: 3)
        XCTAssertEqual(field.value as? String, original)
        XCTAssertEqual(try backgroundRGB(app.buttons["Space"]), harborSpace)
        captureComposition(app, "Harbor restored after translation")
        try await preview()
        app.buttons["replaceTranslation"].tap()
        let undo = app.buttons["Undo translation"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "blue")
        undo.tap()
        XCTAssertEqual(field.value as? String, original)
        XCTAssertFalse(undo.exists)
        let longResult = String(repeating: "A longer translation wraps onto several lines. ", count: 10) + "Last sentence."
        try await preview(longResult, addBelow: true)
        XCTAssertEqual(text.label, longResult)
        XCTAssertGreaterThan(text.frame.height, actions.minY - text.frame.minY)
        let scroll = app.scrollViews.containing(.staticText, identifier: "translationPreview").firstMatch
        let top = text.frame.minY
        scrollTranslation(scroll)
        XCTAssertLessThan(text.frame.minY, top)
        XCTAssertTrue(app.buttons["appendTranslation"].isHittable)
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, original)
    }

    @MainActor func testTranslateWholeFieldFromStartMiddleAndEnd() async throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator companion App Group path.")
        }
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        let app = XCUIApplication()
        continueAfterFailure = false
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for character in "hi red go" {
            if character == " " { app.buttons["Space"].tap(); continue }
            let lower = app.buttons["key." + String(character)]
            (lower.exists ? lower : app.buttons["key." + character.uppercased()]).tap()
        }
        for x: CGFloat? in [240, 8, 44, nil] {
            if let x {
                field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: 24)).tap()
            } else {
                // Invoke immediately after a Burmese key while its syllable is still active.
                selectKeyboard("Burmese", in: app)
                app.buttons["key.က"].tap()
            }
            let draft = try XCTUnwrap(field.value as? String)
            let request = try bridge.begin(includesWholeField: true)
            defer { bridge.finish(request) }
            var reply: TranslationBridge.Reply?
            for _ in 0..<35 {
                reply = bridge.takeReply(request)
                if reply != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(reply, .selected(draft))
            try bridge.publish("こんにちは", for: request)
            let replace = app.buttons["replaceTranslation"]
            XCTAssertTrue(replace.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, draft)
            replace.tap()
            let undo = app.buttons["Undo translation"]
            XCTAssertTrue(undo.waitForExistence(timeout: 3))
            XCTAssertEqual(field.value as? String, "こんにちは")
            undo.tap()
            XCTAssertEqual(field.value as? String, draft)
        }
    }

    @MainActor func testTranslationFromInsideABurmeseDraft() async throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator companion App Group path.")
        }
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for _ in 0..<4 {
            for key in ["က", "ိ", "ု"] { app.buttons["key." + key].tap() }
            app.buttons["Space"].tap()
        }
        field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 54, dy: 24)).tap()
        app.buttons["key.မ"].tap()
        let draft = try XCTUnwrap(field.value as? String)
        let marker = try XCTUnwrap(draft.range(of: "မ"))
        XCTAssertFalse(draft[..<marker.lowerBound].isEmpty)
        XCTAssertFalse(draft[marker.upperBound...].isEmpty)
        func preview(_ expected: String) async throws {
            let request = try bridge.begin(includesWholeField: true)
            defer { bridge.finish(request) }
            var reply: TranslationBridge.Reply?
            for _ in 0..<35 {
                reply = bridge.takeReply(request)
                if reply != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(reply, .selected(expected))
            try bridge.publish("Translation", for: request)
            let replace = app.buttons["replaceTranslation"]
            XCTAssertTrue(replace.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, expected)
        }
        try await preview(draft)
        app.buttons["cancelTranslation"].tap()
        app.buttons["key.လ"].tap()
        let edited = String(draft[..<marker.upperBound]) + "လ" + String(draft[marker.upperBound...])
        XCTAssertEqual(field.value as? String, edited, "Cancel must leave the caret inside the Burmese draft.")
        try await preview(edited)
        app.buttons["replaceTranslation"].tap()
        let undo = app.buttons["Undo translation"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "Translation")
        undo.tap()
        XCTAssertEqual(field.value as? String, edited)
    }

    func testBackspaceDeletesASelectionAndPreservesItsNeighbors() {
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        for character in "hi red go" {
            if character == " " { app.buttons["Space"].tap(); continue }
            let lower = app.buttons["key." + String(character)]
            (lower.exists ? lower : app.buttons["key." + character.uppercased()]).tap()
        }
        field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 54, dy: 24)).doubleTap()
        app.buttons["Delete"].firstMatch.tap()
        let remaining = (field.value as? String)?.lowercased().split(separator: " ")
        XCTAssertEqual(remaining, ["hi", "go"])

        app.buttons["Switch to Burmese"].tap()
        app.buttons["key.က"].tap()
        // Triple-tap the single paragraph to select it through the touch UI.
        field.tap(withNumberOfTaps: 3, numberOfTouches: 1)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue((field.value as? String ?? "").isEmpty)
    }

    func testBackspaceWhileVowelFirstSyllableIsActive() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for key in ["ေ", "က", "ျ"] { app.buttons["key." + key].tap() }
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "ကျ")
        app.buttons["key.ာ"].tap()
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, "ကျာ ")
    }

    func testSpaceSwipeSwitchesLanguagesWithoutInsertingText() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for key in ["ေ", "က", "ျ"] { app.buttons["key." + key].tap() }
        let composed = field.value as? String
        app.buttons["Space"].swipeLeft(velocity: .fast)
        XCTAssertTrue(app.buttons["Switch to Burmese"].waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, composed)
        app.buttons["Space"].swipeRight(velocity: .fast)
        XCTAssertTrue(app.buttons["Switch to English"].waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, composed)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, (composed ?? "") + " ")

        // Symbol layouts use the same language choice and return to letters.
        app.buttons["Show symbols"].tap()
        app.buttons["Space"].swipeRight(velocity: .fast)
        XCTAssertTrue(app.buttons["Switch to Burmese"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["key.q"].exists || app.buttons["key.Q"].exists)
        XCTAssertEqual(field.value as? String, (composed ?? "") + " ")

        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        app.buttons["key.c"].tap()
        app.buttons["Space"].swipeLeft(velocity: .fast)
        XCTAssertTrue(app.buttons["Switch to English"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons["emoji.search.query"].value as? String, "c")
        XCTAssertEqual(field.value as? String, (composed ?? "") + " ")
    }

    func testSpaceDragAcrossBurmeseInPracticeField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for key in ["မ", "က", "ု", "ိ"] { app.buttons["key." + key].tap() }
        let space = app.buttons["Space"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        space.press(forDuration: 0.6, thenDragTo: space.withOffset(CGVector(dx: -15, dy: 0)))
        app.buttons["key.။"].tap()
        XCTAssertEqual(field.value as? String, "မ။ကို")
        space.press(forDuration: 0.6, thenDragTo: space.withOffset(CGVector(dx: 15, dy: 0)))
        app.buttons["key.။"].tap()
        XCTAssertEqual(field.value as? String, "မ။ကို။")
    }

    func testBurmeseVerticalSpaceDragKeepsCursorInPlace() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for key in ["က", "ု", "ိ", "မ", "လ"] { app.buttons["key." + key].tap() }
        app.buttons["Return"].firstMatch.tap()
        app.buttons["key.မ"].tap()
        let space = app.buttons["Space"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        space.press(forDuration: 0.65, thenDragTo: space.withOffset(CGVector(dx: 2, dy: -28)))
        app.buttons["key.ဝ"].tap()
        XCTAssertEqual(field.value as? String, "ကိုမလ\nမဝ")
        space.press(forDuration: 0.65, thenDragTo: space.withOffset(CGVector(dx: 0, dy: 28)))
        app.buttons["key.စ"].tap()
        XCTAssertEqual(field.value as? String, "ကိုမလ\nမဝစ")
    }

    func testEnglishVerticalSpaceDragKeepsCursorInPlace() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        func type(_ character: String) {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + character)).firstMatch.tap()
        }
        func drag(_ dx: CGFloat, _ dy: CGFloat) {
            let space = app.buttons["Space"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            space.press(forDuration: 0.65, thenDragTo: space.withOffset(CGVector(dx: dx, dy: dy)))
        }
        for key in ["a", "b", "c"] { type(key) }
        drag(-15, 0)
        drag(0, 28)
        drag(0, -28)
        type("x")
        XCTAssertEqual((field.value as? String)?.lowercased(), "abxc")
        app.buttons["Return"].firstMatch.tap()
        type("y")
        drag(-25, 0)
        drag(0, 28)
        type("z")
        XCTAssertEqual((field.value as? String)?.lowercased(), "abxz\nyc")
    }

    func testVowelFirstTypingAfterNgaAsat() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for (key, expected) in [("အ","အ"), ("ဆ","အဆ"), ("င","အဆင"), ("်","အဆင်"),
                                ("ေ","အဆင်\u{200C}ေ"), ("ပ","အဆင်ပေ"), ("ြ","အဆင်ပြေ")] {
            app.buttons["key." + key].tap()
            XCTAssertEqual(field.value as? String, expected, key)
        }
        app.buttons["Space"].tap()
        for key in ["တ", "င", "်", "ေ", "က", "ြ"] { app.buttons["key." + key].tap() }
        XCTAssertEqual(field.value as? String, "အဆင်ပြေ တင်ကြေ")
        app.buttons["Space"].tap()
        for key in ["ေ", "အ", "ာ", "င", "်", "ေ", "မ", "ြ"] { app.buttons["key." + key].tap() }
        XCTAssertEqual(field.value as? String, "အဆင်ပြေ တင်ကြေ အောင်မြေ")
    }

    func testBurmeseLowerVowelAndAnusvaraInEitherOrder() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        var expected = ""
        for (keys, word) in [(["က"], "ကုံ"), (["မ"], "မုံ"), (["ဓ", "ာ", "တ", "်", "ပ"], "ဓာတ်ပုံ")] {
            for marks in [["ံ", "ု"], ["ု", "ံ"]] {
                for key in keys + marks {
                    if key == "ဓ" || key == "ံ" { app.buttons["Shift"].tap() }
                    app.buttons["key." + key].tap()
                }
                expected += word
                XCTAssertEqual(field.value as? String, expected)
                app.buttons["Space"].tap()
                expected += " "
                XCTAssertEqual(field.value as? String, expected)
            }
        }
    }

    func testBurmeseKyawWithDotBelow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        #if DEBUG && targetEnvironment(simulator)
        let plain = "plain "
        app.launchEnvironment["MBOARD_TEST_MARKED_RANGE"] = "1"
        #else
        let plain = ""
        #endif
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)

        let steps = [("ေ", "\u{200C}ေ"), ("က", "ကေ"), ("ျ", "ကျေ"), ("ာ", "ကျော"), ("့", "ကျော့")]
        for prefix in ["", "ကျော့"] {
            for (key, expected) in steps {
                app.buttons["key." + key].tap()
                XCTAssertEqual(field.value as? String, plain + prefix + expected)
            }
            if prefix.isEmpty { captureComposition(app, "Practice composition") }
        }
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, plain + "ကျော့ကျော့ ")
    }

    func testBurmeseAndEnglishInTextView() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.label, "စာရိုက်စမ်းရန်")
        field.tap()

        selectKeyboard("English", in: app)
        let previousCapitalization = setCapitalization("everyEnglishWord", in: app)
        let previousSuggestions = setMenuChoice("Word Suggestions", enabled: true, in: app)
        addTeardownBlock {
            app.activate()
            field.tap()
            self.setMenuChoice("Word Suggestions", enabled: previousSuggestions, in: app)
            self.setCapitalization(previousCapitalization, in: app)
        }

        let englishSwitch = app.buttons["Switch to English"]
        selectKeyboard("Burmese", in: app)
        XCTAssertTrue(englishSwitch.waitForExistence(timeout: 5), "Select the enabled MBoard keyboard in this simulator.")
        func tapKey(_ value: String) { app.buttons["key." + value].tap() }
        for key in ["ေ","က","ျ","ာ","င","်","း"] { tapKey(key) }
        XCTAssertEqual(field.value as? String, "ကျောင်း")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "ကျောင်")
        app.buttons["Space"].tap()
        englishSwitch.tap()
        tapKey("H")
        tapKey("e")
        let hello = app.buttons["completion.Hello"]
        XCTAssertTrue(hello.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(hello.frame.height, 44)
        hello.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        let mixedText = "ကျောင် Hello"
        XCTAssertEqual(field.value as? String, mixedText)

        let cKey = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.c")).firstMatch
        let normalKeyHeight = cKey.frame.height
        openEmoji(in: app)
        let search = app.buttons["emoji.search.query"]
        XCTAssertTrue(search.isHittable)
        XCTAssertFalse(cKey.isHittable)
        let grid = app.collectionViews["emoji.grid"]
        let firstEmoji = grid.descendants(matching: .any)["emoji.item.😀"].firstMatch
        XCTAssertTrue(firstEmoji.waitForExistence(timeout: 3))
        XCTAssertTrue(firstEmoji.isHittable)
        grid.swipeUp()
        XCTAssertFalse(firstEmoji.isHittable, "The initial picker should scroll through the full emoji catalog.")
        search.tap()
        XCTAssertTrue(cKey.isHittable)
        XCTAssertEqual(cKey.frame.height, normalKeyHeight, accuracy: 2)
        for letter in ["c", "a", "t"] {
            tapKey(letter)
        }
        XCTAssertEqual(field.value as? String, mixedText)
        let cat = app.descendants(matching: .any)["emoji.item.🐱"].firstMatch
        XCTAssertTrue(cat.waitForExistence(timeout: 3))
        XCTAssertTrue(cat.isHittable, "Emoji results should be visible above the search keys.")
        XCTAssertLessThan(cat.frame.maxY, search.frame.minY)
        cat.tap()
        XCTAssertEqual(field.value as? String, mixedText + "🐱")
        app.buttons["Back to emoji list"].tap()
        XCTAssertTrue(search.isHittable)
        XCTAssertFalse(firstEmoji.isHittable, "Returning from search should restore the scroll position.")
        app.buttons["Back to Keyboard"].tap()
        XCTAssertTrue(app.buttons["Switch to Burmese"].isHittable)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, mixedText)

        app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertFalse(cKey.isHittable)
        XCTAssertEqual(field.value as? String, mixedText)
        XCTAssertTrue(app.cells["openSettings"].isHittable)

        field.tap()
        XCTAssertTrue(cKey.waitForExistence(timeout: 3))
        let start = field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 12, dy: -10))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 130)))
        XCTAssertFalse(cKey.isHittable)
        XCTAssertEqual(field.value as? String, mixedText)
    }
}
