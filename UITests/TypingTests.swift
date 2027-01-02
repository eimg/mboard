import CryptoKit
import Network
import XCTest

extension XCUIApplication {
    func mboardTab(_ title: String) -> XCUIElement {
        if tabBars.firstMatch.exists { return tabBars.buttons[title] }
        // A floating iPad tab exposes nested buttons with the same label.
        return buttons.matching(identifier: title).firstMatch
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

    private func checkAddedNotice(_ app: XCUIApplication) {
        let notice = app.buttons["အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertFalse(notice.isEnabled)
        XCTAssertFalse(app.buttons["Undo"].exists)
        XCTAssertTrue(app.buttons["Space"].isHittable)
    }

    func scrollTranslation(_ scroll: XCUIElement) {
        let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.66))
        let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.32))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    func translateDraft(in app: XCUIApplication) {
        // Word suggestions can replace the shortcuts after typing a draft.
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        app.buttons["toolbarTranslate"].tap()
        let translate = app.buttons["workspaceTranslate"]
        XCTAssertTrue(translate.waitForExistence(timeout: 20))
        XCTAssertTrue(translate.isEnabled)
        XCTAssertTrue(app.buttons["workspaceListen"].isHittable)
        translate.tap()
    }

    private func waitForDraft(in app: XCUIApplication, timeout: TimeInterval = 8) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == true"),
                                              object: app.buttons["workspaceListen"])
        wait(for: [ready], timeout: timeout)
    }

    private func openPlayback(in app: XCUIApplication) {
        app.buttons["toolbarTranslate"].tap()
        let listen = app.buttons["workspaceListen"]
        waitForDraft(in: app)
        listen.press(forDuration: 0.8)
        app.buttons["Playback controls"].firstMatch.tap()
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
        let typingTop = app.buttons["speechMic"].frame.minY
        let start = Date()
        translateDraft(in: app)
        if size == 500 {
            XCTAssertTrue(app.staticTexts["translationProgress"].waitForExistence(timeout: 15))
            let close = app.buttons["cancelTranslation"]
            XCTAssertGreaterThanOrEqual(close.frame.height, 44)
            XCTAssertLessThan(close.frame.maxY, app.staticTexts["translationProgress"].frame.minY)
            XCTAssertTrue(app.buttons["proCopy"].exists)
            XCTAssertFalse(app.buttons["proCopy"].isEnabled)
            XCTAssertEqual(app.staticTexts["proPreview"].label, sample.source)
        }
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 75), app.debugDescription)
        print("Long draft", size, "preview seconds", Date().timeIntervalSince(start))
        XCTAssertEqual(preview.label, sample.english)
        app.buttons["proInsert"].tap()
        if size == 500 {
            let close = app.buttons["cancelTranslation"].frame
            let action = app.buttons["appendTranslation"].frame
            let scroll = app.scrollViews.containing(.staticText, identifier: "translationPreview").firstMatch
            let start = preview.frame.minY
            scrollTranslation(scroll)
            XCTAssertLessThan(preview.frame.minY, start)
            XCTAssertTrue(app.buttons["proCopy"].isHittable)
            XCTAssertTrue(app.buttons["cancelTranslation"].isHittable)
            XCTAssertEqual(app.buttons["cancelTranslation"].frame.minY, close.minY, accuracy: 1)
            XCTAssertEqual(app.buttons["appendTranslation"].frame.minY, action.minY, accuracy: 1)
        }
        XCTAssertEqual(field.value as? String, sample.source)
        XCTAssertTrue(app.buttons["replaceTranslation"].exists)
        XCTAssertFalse(app.buttons["replaceTranslation"].isEnabled)
        app.buttons["appendTranslation"].tap()
        let appended = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", sample.source + "\n\n" + sample.english), object: field)
        wait(for: [appended], timeout: 35)
        checkAddedNotice(app)
        if size == 500 {
            // The confirmation temporarily replaces toolbar shortcuts. The mic stays visible.
            XCTAssertEqual(app.buttons["speechMic"].frame.minY, typingTop, accuracy: 1)
            XCTAssertTrue(app.buttons["အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"].waitForNonExistence(timeout: 5))
        }
    }

    func testPreviewEditAndUndoLeaveHostUntouched() {
        continueAfterFailure = false
        // Keep a long paragraph intact across the editor's display-only breaks.
        let source = longDraft(2_000).source.replacingOccurrences(of: "\n", with: " ") + "\nသင်္ကြန်ပွဲတော် mixed English"
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["toolbarTranslate"].tap()
        waitForDraft(in: app, timeout: 25)
        app.staticTexts["proPreview"].tap()
        XCTAssertTrue(app.textViews["workspaceDraft"].waitForExistence(timeout: 3))
        app.buttons["key.က"].tap()
        app.buttons["Apply"].tap()
        XCTAssertTrue(app.buttons["workspaceUndo"].waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, source)
        XCTAssertEqual(app.staticTexts["proPreview"].label, source + " က")
        app.buttons["workspaceUndo"].tap()
        XCTAssertEqual(app.staticTexts["proPreview"].label, source)
    }

    func testLanguageToolsKeepsFirstLongDraftOpen() {
        continueAfterFailure = false
        let source = longDraft(2_000).source
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = source
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["toolbarTranslate"].tap()
        waitForDraft(in: app, timeout: 25)
        XCTAssertEqual(app.staticTexts["proPreview"].label, source)
        app.buttons["workspaceMore"].tap()
        visibleMenuItem("Clear Preview", in: app).tap()
        XCTAssertEqual(field.value as? String, source)
        restoreOriginalDraft(in: app)
        XCTAssertEqual(app.staticTexts["proPreview"].label, source)
        app.buttons["cancelTranslation"].tap()
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, source + "က")
    }

    func testCancelLongTranslationScanRestoresEnd() {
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
        let cancel = app.buttons["cancelTranslation"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["workspaceListen"].isEnabled)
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
        for attempt in 0..<3 {
            translateDraft(in: app)
            XCTAssertTrue(app.staticTexts["translationProgress"].waitForExistence(timeout: 15))
            XCTAssertFalse(preview.exists)
            let stop = app.buttons["workspaceTranslate"]
            XCTAssertEqual(stop.label, "Stop translation")
            XCTAssertTrue(stop.isHittable)
            XCTAssertFalse(app.buttons["translationLanguage"].isEnabled)
            if attempt == 0 {
                let location = stop.frame
                stop.tap()
                XCTAssertEqual(app.staticTexts["proPreview"].label, sample.source)
                XCTAssertTrue(app.buttons["translationLanguage"].isEnabled)
                XCTAssertFalse(app.buttons["workspaceUndo"].isEnabled)
                XCTAssertTrue(stop.frame.intersects(location))
                stop.tap()
                XCTAssertTrue(app.staticTexts["translationProgress"].waitForExistence(timeout: 15))
            }
            app.buttons["cancelTranslation"].tap()
            XCTAssertTrue(translate.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, sample.source)
        }
        translateDraft(in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 75), app.debugDescription)
        XCTAssertEqual(preview.label, sample.english)
        app.buttons["cancelTranslation"].tap()
        XCTAssertTrue(translate.waitForExistence(timeout: 5))
        XCTAssertEqual(translate.frame.minY, typingTop, accuracy: 1)
        XCTAssertEqual(field.value as? String, sample.source)
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, sample.source + "က")
    }

    func testLongDraft500() throws { try checkLongDraft(500) }
    func testStackedDraftBeyond2000SwiftCharacters() throws { try checkLongDraft(2_000, extraSentence: true) }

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
        let start = preview.frame.minY
        scrollTranslation(scroll)
        XCTAssertLessThan(preview.frame.minY, start)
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

    private func continuousDraft(_ size: Int) -> String {
        let phrase = "ရန်ကုန်ကနေ မန္တလေးကို သွားချင်ပါတယ် မနက်ဖြန် မနက်ကိုးနာရီမှာ တွေ့ကြမယ် "
        return String(String(repeating: phrase, count: size / phrase.count + 1).prefix(size - 1)) + "က"
    }

    private func checkContinuousDraft(_ size: Int, numberedList: Bool = false) throws {
        // Oversized input must be refused before loading a translation model.
        if size <= 2_000 { _ = try translationTestGroup() }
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
        if size > 2_000 { app.buttons["toolbarTranslate"].tap() }
        else { translateDraft(in: app) }
        if size > 2_000 {
            XCTAssertTrue(app.staticTexts[ReadingLimit.draft.message].waitForExistence(timeout: 8))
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
        app.buttons["proInsert"].tap()
        XCTAssertTrue(app.buttons["replaceTranslation"].exists)
        app.buttons["appendTranslation"].tap()
        let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", sample + "\n\n" + output), object: field)
        wait(for: [added], timeout: 30)
        checkAddedNotice(app)
    }

    func testVisibleLongListUsesAddBelow() throws { try checkContinuousDraft(241, numberedList: true) }
    func testContinuousDraft2000() throws { try checkContinuousDraft(2_000) }
    func testOversizedDraftRefused() throws { try checkContinuousDraft(2_001) }

    func testLongDraftWithTrailingBlankLine() throws {
        try checkDraftAtEnd(longDraft(2_000).source + "\n\n")
    }

    func testMultilinePreviewAndInsertionPreserveBlankLines() throws {
        let source = "မင်္ဂလာပါ။ နေကောင်းလား။\nဒီနေ့ ရုံးမသွားဘူး။\n\nကိုအောင်ကို ဖုန်းဆက်ပေးပါလား။"
        let english = "Hello. How are you doing?\nI won't go to work today.\n\nPlease call Ko Aung."
        try checkDraftAtEnd(source, expectedEnglish: english)
    }

    private func checkDraftAtEnd(_ draft: String, expectedEnglish: String? = nil) throws {
        _ = try translationTestGroup()
        XCTAssertFalse(TranslationDraft.oversized(draft))
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = draft
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertEqual(field.value as? String, draft)
        translateDraft(in: app)
        XCTAssertTrue(app.staticTexts["translationPreview"].waitForExistence(timeout: 75))
        app.buttons["proInsert"].tap()
        let expected = app.buttons["appendTranslation"]
        let failed = app.buttons["စာကိုဖတ်လို့မရပါ၊ ပြန်စမ်းကြည့်ပါ"]
        let deadline = Date().addingTimeInterval(75)
        while !expected.exists && !failed.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertFalse(failed.exists)
        XCTAssertTrue(expected.exists)
        XCTAssertTrue(app.buttons["replaceTranslation"].exists)
        XCTAssertEqual(field.value as? String, draft)
        if let expectedEnglish {
            XCTAssertEqual(app.staticTexts["translationPreview"].label, expectedEnglish)
            expected.tap()
            let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", draft + "\n\n" + expectedEnglish), object: field)
            wait(for: [added], timeout: 10)
            checkAddedNotice(app)
        } else { app.buttons["cancelTranslation"].tap() }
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
        XCTAssertTrue(app.buttons["workspaceListen"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["workspaceTranslate"].exists)
        XCTAssertFalse(app.buttons["proInsert"].exists)
        XCTAssertFalse(app.buttons["replaceTranslation"].exists)
        XCTAssertFalse(app.buttons["appendTranslation"].exists)
        XCTAssertEqual(field.value as? String, sample)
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

    private func previewSafariDraft(_ original: String) throws -> (XCUIApplication, XCUIElement, XCUIElement) {
        _ = try translationTestGroup()
        continueAfterFailure = false
        XCUIApplication().launch()
        let (safari, field) = try openSafariDraft(original)
        translateDraft(in: safari)
        let preview = safari.staticTexts["translationPreview"]
        let failed = safari.buttons["စာကိုဖတ်လို့မရပါ၊ ပြန်စမ်းကြည့်ပါ"]
        let end = Date().addingTimeInterval(75)
        while !preview.exists && !failed.exists && Date() < end { Thread.sleep(forTimeInterval: 0.4) }
        XCTAssertFalse(failed.exists)
        XCTAssertTrue(preview.exists, safari.debugDescription)
        XCTAssertEqual(field.value as? String, original)
        return (safari, field, preview)
    }

    func testVisibleShortDraftInSafari() throws {
        let original = "ဒီနေ့ ရုံးမသွားဘူး။"
        let (safari, field, preview) = try previewSafariDraft(original)
        let output = preview.label
        safari.buttons["proInsert"].tap()
        let undo = safari.buttons["speechPreview"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, output)
        XCTAssertEqual(undo.label, "Undo")
        undo.tap()
        XCTAssertEqual(field.value as? String, original)
        let restricted = safari.textViews["Limited draft"]
        restricted.tap()
        translateDraft(in: safari)
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        safari.buttons["proInsert"].tap()
        XCTAssertTrue(safari.buttons["အစားထိုး၍ မရပါ။ မူရင်းစာကို စစ်ဆေးပါ"].waitForExistence(timeout: 5))
        XCTAssertEqual(restricted.value as? String, original)
        XCTAssertFalse(safari.buttons["Undo"].exists)
    }

    func testLongDraft2000InSafari() throws {
        let (original, output) = longDraft(2_000)
        let (safari, field, preview) = try previewSafariDraft(original)
        XCTAssertEqual(preview.label, output)
        safari.buttons["proInsert"].tap()
        XCTAssertTrue(safari.buttons["replaceTranslation"].exists)
        safari.buttons["appendTranslation"].tap()
        let added = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original + "\n\n" + output), object: field)
        wait(for: [added], timeout: 25)
        XCTAssertEqual(field.value as? String, original + "\n\n" + output)
        XCTAssertFalse(safari.buttons["Undo"].exists)
    }

    /// Opt-in capture of the shipping typing and emoji UI with invented sample text.
    func testCaptureAppStoreScreenshots() throws {
        let appearance = ProcessInfo.processInfo.environment["MBOARD_STORE_APPEARANCE"]
        try XCTSkipUnless(appearance == "light" || appearance == "dark", "App Store asset capture only")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        if appearance == "light" {
            let folder = try XCTUnwrap(ProcessInfo.processInfo.environment["MBOARD_PREFERENCES_TEST_GROUP"])
            let file = URL(fileURLWithPath: folder).appendingPathComponent("keyboard-preferences.json")
            let previous = try? Data(contentsOf: file)
            addTeardownBlock {
                if let previous { try previous.write(to: file, options: .atomic) }
                else { try? FileManager.default.removeItem(at: file) }
            }
            var settings = KeyboardPreferences.load(from: file)
            settings.emojiRow = true
            settings.languages = Set(RegionalLanguage.allCases.map(\.rawValue))
            try settings.save(to: file)
        }
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        if appearance == "light" {
            selectKeyboard("Burmese", in: app)
            app.buttons["Switch to English"].tap()
            XCTAssertTrue(app.buttons["Switch to Shan"].waitForExistence(timeout: 5))
        } else { selectKeyboard("English", in: app) }
        for letter in ["h", "e", "l", "l", "o"] {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + letter)).firstMatch.tap()
        }
        app.buttons["Space"].tap()
        if appearance == "light" {
            // With the extra layouts enabled, English advances to Shan.
            app.buttons["Space"].swipeRight()
            XCTAssertTrue(app.buttons["Switch to English"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'emojiRow.'")).firstMatch.exists)
        } else { selectKeyboard("Burmese", in: app) }
        for letter in ["မ", "ြ", "န", "်", "မ", "ာ"] { app.buttons["key." + letter].tap() }
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, "Hello မြန်မာ ")
        XCTAssertTrue(app.buttons["speechMic"].exists)
        captureStoreImage(app, appearance == "dark" ? "02-burmese-dark" : "01-burmese-light")
        if appearance == "light" {
            app.buttons["Switch to English"].press(forDuration: 0.8)
            _ = visibleMenuItem("မန်", in: app)
            captureStoreImage(app, "02-languages")
            app.terminate()
            let notes = ["မနက်ဖြန် မနက်ကိုးနာရီမှာ တွေ့ကြမယ်။", "ဒီနေ့ စာကြည့်တိုက်မှာ စာအုပ်အသစ်တစ်အုပ် ဖတ်ခဲ့တယ်။",
                         "ဈေးသွားရင် သစ်သီးနဲ့ ဟင်းသီးဟင်းရွက် ဝယ်ခဲ့ပါ။", "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။"]
            let newest = try XCTUnwrap(Calendar.current.date(bySettingHour: 9, minute: 40, second: 0, of: Date()))
            let tablet = UIDevice.current.userInterfaceIdiom == .pad
            var entries: [[String: Any]] = notes.prefix(tablet ? 4 : 2).enumerated().map { index, text in
                ["id": UUID().uuidString, "text": text,
                 "created": newest.timeIntervalSinceReferenceDate - Double(index) * 86_400]
            }
            let digest = Data(SHA256.hash(data: Data(notes[0].utf8))).base64EncodedString()
            entries[0]["translations"] = ["en/" + digest: "Let’s meet tomorrow at nine in the morning."]
            app.launchArguments = ["-lastMBoardTab", "notes"]
            app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = String(
                decoding: try JSONSerialization.data(withJSONObject: entries), as: UTF8.self)
            app.launch()
            let toggle = app.buttons.matching(identifier: "toggleTranslation").firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.tap()
            XCTAssertTrue(app.staticTexts[tablet ? "fullTranslation" : "translationResult"].firstMatch.waitForExistence(timeout: 5))
            captureStoreImage(app, "04-voice-notes")
        }
    }

    @MainActor func testCaptureStoreTranslation() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MBOARD_STORE_APPEARANCE"] == "light")
        let group = try XCTUnwrap(ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"])
        let model = TranslationModel(root: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Application Support/Translation/English"))
        try XCTSkipUnless(model.installed, "Install the English model for the store capture.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        for key in ["ေ", "န", "က", "ော", "င", "်", "း", "လ", "ာ", "း"] {
            app.buttons["key." + key].tap()
        }
        XCTAssertEqual(field.value as? String, "နေကောင်းလား")
        let expand = app.buttons["expandToolbar"]
        if expand.waitForExistence(timeout: 1.5) { expand.tap() }
        translateDraft(in: app)
        XCTAssertTrue(app.staticTexts["translationPreview"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["workspaceListen"].exists)
        if #available(iOS 18, *) {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"),
                                                   object: app.buttons["workspaceListen"])
            wait(for: [ready], timeout: 15)
        }
        captureStoreImage(app, "05-translation")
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
            // The extension can finish loading after Settings has focused the field.
            if settings.buttons["MBoard Menu"].waitForExistence(timeout: 3) {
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
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND identifier != 'hideKeyboard' AND NOT (identifier BEGINSWITH 'toolbar')", title)).firstMatch
        // Native menus may scroll on compact keyboard heights.
        for _ in 0..<4 {
            // Let UIKit finish replacing the parent menu before reading collection frames.
            if item.waitForExistence(timeout: 0.5) && item.isHittable { return item }
            // On small phones the host's single-row edit menu can also
            // expose buttons. Scroll the keyboard's multi-row menu only.
            guard let menu = app.collectionViews.allElementsBoundByAccessibilityElement.first(where: {
                $0.exists && $0.frame.height > 64 && $0.buttons.firstMatch.exists
            }) else { break }
            // Native menu AX bounds include content clipped by the keyboard.
            // Start inside the visible area and stop before lifting. A flick
            // can scroll a newly hittable row away before XCTest taps it.
            menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(
                forDuration: 0.05, thenDragTo: menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)),
                withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(item.waitForExistence(timeout: 3), title)
        XCTAssertTrue(item.isHittable, title)
        return item
    }

    func menuChoice(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["MBoard Menu"].tap()
        return visibleMenuItem(title, in: app)
    }

    private func keyboardOption(_ title: String, in app: XCUIApplication) -> XCUIElement {
        menuChoice("Keyboard Options", in: app).tap()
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
        let choice = self.keyboardOption(title, in: app)
        let previous = choice.isSelected
        // Choosing a row dismisses the menu without moving the host's caret.
        choice.tap()
        if previous == enabled {
            self.keyboardOption(title, in: app).tap()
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

    private func preferenceChoice(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        visibleChoice(identifier, in: app.tables["keyboardPreferences"])
    }

    private func visibleChoice(_ identifier: String, in table: XCUIElement) -> XCUIElement {
        let choice = table.descendants(matching: .any)[identifier]
        // Give the shorter landscape viewport enough drags to reach the size controls.
        for _ in 0..<10 {
            if choice.isHittable { return choice }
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
        resumeTyping(in: app, language: language)
    }

    private func resumeTyping(in app: XCUIApplication, language: String? = nil) {
        // These tests type one line. Tap past its end to place the caret where
        // typing should resume after the practice field regains focus.
        let field = app.textViews["practice"]
        // A sliver below the navigation bar can be hittable but too short for our tap.
        let barBottom = app.navigationBars.firstMatch.frame.maxY
        let tapInset: CGFloat = 24
        for _ in 0..<4 {
            if field.isHittable && field.frame.maxY > barBottom + tapInset { break }
            app.tables.firstMatch.swipeDown()
        }
        let visibleTop = max(0, barBottom - field.frame.minY)
        guard field.isHittable, visibleTop + tapInset < field.frame.height else {
            return XCTFail("Practice field is offscreen")
        }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0))
            .withOffset(CGVector(dx: 0, dy: visibleTop + tapInset)).tap()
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
        // Complete a prefix without moving the caret. "hel" can rank "hey" and "help" first.
        type("hell", in: app)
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

    private func captureStoreImage(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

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

    func testMicrophoneAvailabilityAcrossTextFields() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for type in [UIKeyboardType.webSearch, .URL, .emailAddress, .numbersAndPunctuation] {
            app.launchEnvironment["MBOARD_TEST_KEYBOARD_TYPE"] = String(type.rawValue)
            app.launch()
            app.textViews["practice"].tap()
            let mic = app.buttons["speechMic"]
            XCTAssertTrue(mic.waitForExistence(timeout: 5))
            XCTAssertEqual(mic.isEnabled, type != .numbersAndPunctuation)
            if type == .webSearch {
                selectKeyboard("English", in: app)
                let previous = setMenuChoice("Word Suggestions", enabled: true, in: app)
                let upper = app.buttons["key.H"].exists
                app.buttons[upper ? "key.H" : "key.h"].tap()
                app.buttons["key.e"].tap()
                let hello = app.buttons[upper ? "completion.Hello" : "completion.hello"]
                XCTAssertTrue(hello.waitForExistence(timeout: 4))
                hello.tap()
                XCTAssertEqual((app.textViews["practice"].value as? String)?.lowercased(), "hello")
                setMenuChoice("Word Suggestions", enabled: previous, in: app)
            } else if type == .emailAddress || type == .URL {
                selectKeyboard("English", in: app)
                for letter in (type == .emailAddress ? "me@g" : "git") {
                    app.buttons["key." + String(letter)].tap()
                }
                let choice = app.buttons[type == .emailAddress ? "completion.gmail.com" : "completion.github.com"]
                XCTAssertTrue(choice.waitForExistence(timeout: 4))
                choice.tap()
                XCTAssertEqual(app.textViews["practice"].value as? String, type == .emailAddress ? "me@gmail.com" : "github.com")
                if type == .emailAddress {
                    for _ in "@gmail.com" { app.buttons["Delete"].firstMatch.tap() }
                    let saved = app.buttons["completion.me@gmail.com"]
                    XCTAssertTrue(saved.waitForExistence(timeout: 4))
                    saved.press(forDuration: 1)
                    visibleMenuItem("Forget This Suggestion", in: app).tap()
                    XCTAssertTrue(saved.waitForNonExistence(timeout: 3))
                }
                app.buttons["MBoard Menu"].tap()
                let handwriting = visibleMenuItem("လက်ရေး", in: app)
                XCTAssertFalse(app.buttons["Text editing"].exists)
                handwriting.tap()
                XCTAssertTrue(app.buttons["inkBack"].waitForExistence(timeout: 3))
            } else {
                XCTAssertFalse(app.buttons["toolbarHandwriting"].exists)
                _ = menuChoice("Customize Toolbar", in: app)
                XCTAssertFalse(app.buttons["Text editing"].exists)
            }
            app.terminate()
        }
    }

    private func openThemes(in app: XCUIApplication) {
        let table = app.tables.firstMatch
        let themes = table.cells["openThemes"]
        for _ in 0..<4 where !themes.isHittable { table.swipeUp() }
        themes.tap()
        XCTAssertTrue(app.navigationBars["Themes"].waitForExistence(timeout: 3))
    }

    func testThemesSyncBetweenAppAndKeyboard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openThemes(in: app)
        let original = app.cells.allElementsBoundByIndex.first { $0.identifier.hasPrefix("theme.") && $0.isSelected }?.identifier
        XCTAssertNotNil(original)
        defer {
            if let original {
                if !app.navigationBars["Themes"].exists {
                    app.terminate()
                    app.launch()
                    openThemes(in: app)
                }
                app.cells[original].tap()
            }
        }
        app.cells["theme.jade"].tap()
        XCTAssertTrue(app.cells["theme.jade"].isSelected)
        app.navigationBars["Themes"].buttons["closeThemes"].tap()
        let field = app.textViews["practice"]
        for _ in 0..<4 where !field.isHittable { app.tables.firstMatch.swipeDown() }
        field.tap()
        // Restoring Full Access after a clipboard test can switch to a system keyboard.
        selectKeyboard("Burmese", in: app)
        let space = app.buttons["Space"]
        XCTAssertTrue(space.waitForExistence(timeout: 5))
        app.buttons["Show symbols"].tap()
        app.buttons["key.@"].tap()
        menuChoice("Themes", in: app).tap()
        XCTAssertTrue(visibleMenuItem("Jade", in: app).isSelected)
        visibleMenuItem("Harbor", in: app).tap()
        XCTAssertTrue(app.buttons["Show letters"].exists)
        XCTAssertEqual(field.value as? String, "@")
        app.buttons["key.#"].tap()
        XCTAssertEqual(field.value as? String, "@#")
        app.terminate()
        app.launch()
        openThemes(in: app)
        XCTAssertTrue(app.cells["theme.harbor"].isSelected)
    }

    func testReadingVoiceDownload() throws {
        guard ProcessInfo.processInfo.environment["MBOARD_TEST_VOICE_DOWNLOAD"] == "1" else {
            throw XCTSkip("Requires a disposable simulator with network access")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        openOfflineTool("openReadingVoices", in: app)
        let first = app.buttons["download-htet-myat"]
        if first.waitForExistence(timeout: 3) {
            first.tap()
            XCTAssertTrue(app.buttons["select-htet-myat"].waitForExistence(timeout: 180))
        }
        let download = app.buttons["download-shoon"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        download.tap()
        let options = app.buttons["Options for Shoon"]
        XCTAssertTrue(options.waitForExistence(timeout: 180))
        XCTAssertTrue(app.buttons["select-htet-myat"].isSelected)
        app.buttons["select-shoon"].tap()
        XCTAssertTrue(app.buttons["select-shoon"].isSelected)
        options.tap()
        app.buttons["Remove Voice"].tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["select-htet-myat"].isSelected)
    }

    #if targetEnvironment(simulator)
    func testMissingVoiceOpensVoiceManagerWithoutDownloading() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["key.က"].tap()
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        app.buttons["toolbarTranslate"].tap()
        let listen = app.buttons["workspaceListen"]
        waitForDraft(in: app)
        listen.tap()
        XCTAssertTrue(app.buttons["speechVoice"].waitForExistence(timeout: 6))
        try XCTSkipIf(app.buttons["saveAudio"].exists, "Use a simulator without downloaded voices")
        app.buttons["requestVoiceSetup"].tap()
        XCTAssertTrue(app.buttons["download-htet-myat"].waitForExistence(timeout: 6))
        app.navigationBars["အသံထွက်ဖတ်ပြခြင်း"].buttons.firstMatch.tap()
        XCTAssertEqual(field.value as? String, "က")
    }

    func testReadAloudWithoutVoiceKeepsDraft() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        enableSimulatorKeyboardIfRequested(in: app)
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["toolbarTranslate"].tap()
        let listen = app.buttons["workspaceListen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 6))
        XCTAssertFalse(listen.isEnabled)
        // The host must forward taps in the clear space around the Close glyph.
        let close = app.buttons["cancelTranslation"]
        close.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.18)).tap()
        XCTAssertTrue(app.buttons["key.က"].waitForExistence(timeout: 3))
        app.buttons["key.က"].tap()
        let draft = try XCTUnwrap(field.value as? String)
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        app.buttons["toolbarTranslate"].tap()
        waitForDraft(in: app)
        listen.tap()
        XCTAssertTrue(app.buttons["speechVoice"].waitForExistence(timeout: 6))
        try XCTSkipIf(app.buttons["saveAudio"].exists, "Use a simulator without downloaded voices")
        XCTAssertTrue(app.staticTexts["voiceSetup"].exists)
        XCTAssertEqual(app.staticTexts["workspaceMode"].label, "Offline Mode")
        XCTAssertEqual(app.staticTexts["proPreview"].label, draft)
        XCTAssertTrue(app.buttons["proCopy"].isHittable)
        XCTAssertFalse(app.buttons["workspaceTranslate"].exists)
        XCTAssertFalse(app.buttons["speechPlay"].exists)
        XCTAssertTrue(app.buttons["speechVoice"].isEnabled)
        app.buttons["workspaceBack"].tap()
        XCTAssertEqual(app.staticTexts["proPreview"].label, draft)
        XCTAssertTrue(app.buttons["workspaceTranslate"].isHittable)
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, draft)
    }

    func testReadingVoiceKeyboard() throws {
        guard ProcessInfo.processInfo.environment["MBOARD_TEST_VOICE_KEYBOARD"] == "1" else {
            throw XCTSkip("Requires a disposable simulator with Shoon installed")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let text = "မင်္ဂလာပါ။ ဒီနေ့ ရာသီဥတု သာယာလှပါတယ်။ Have a nice day!"
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = text
        app.launch()
        openOfflineTool("openReadingVoices", in: app)
        let shoon = app.buttons["select-shoon"]
        XCTAssertTrue(shoon.waitForExistence(timeout: 20))
        shoon.tap()
        XCTAssertTrue(shoon.isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars["Offline Tools"].buttons.firstMatch.tap()
        enableSimulatorKeyboardIfRequested(in: app)
        let field = app.textViews["practice"]
        for _ in 0..<4 where !field.isHittable { app.tables.firstMatch.swipeDown() }
        field.tap()
        selectKeyboard("English", in: app)
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        openPlayback(in: app)
        let menu = app.buttons["speechVoice"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertTrue(menu.label.contains("Shoon"))
        let play = app.buttons["speechPlay"]
        play.tap()
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'အသံထွက်ဖတ်နေသည်'"), object: menu)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 45), .completed)
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        menu.tap()
        app.buttons["Htet Myat"].firstMatch.tap()
        XCTAssertTrue(menu.label.contains("Htet Myat"))
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, text)
    }
    #endif

    @MainActor func testReadAloudCopiedTextKeepsDraft() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        let draft = "ဒီနေ့"
        let copied = "မင်္ဂလာပါရှင်။ နေကောင်းလား။"
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = draft
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        UIPasteboard.general.string = copied
        defer { UIPasteboard.general.items = [] }
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        app.buttons["toolbarTranslate"].tap()
        XCTAssertTrue(app.staticTexts[draft].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts[copied].exists)
        app.buttons["proPaste"].tap()
        XCTAssertTrue(app.staticTexts[copied].waitForExistence(timeout: 6), app.debugDescription)
        app.buttons["workspaceListen"].tap()
        waitForReading(app, timeout: 35)
        XCTAssertTrue(app.buttons["speechPlay"].waitForExistence(timeout: 15))
        app.buttons["workspaceBack"].tap()
        let longPaste = String(repeating: "မြန်", count: 5_000)
        UIPasteboard.general.string = longPaste
        app.buttons["proPaste"].tap()
        let count = app.staticTexts["workspaceCount"]
        wait(for: [expectation(for: NSPredicate(format: "label == '5,000 / 5,000'"), evaluatedWith: count)], timeout: 8)
        UIPasteboard.general.string = longPaste + "က"
        app.buttons["proPaste"].tap()
        XCTAssertTrue(app.staticTexts["proStatus"].waitForExistence(timeout: 5))
        XCTAssertEqual(count.label, "5,000 / 5,000")
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, draft)
    }

    @MainActor func testKeyboardSavePersistsWithoutPlayback() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        let text = "Hello world. Save this whole passage."
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = text
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        openPlayback(in: app)
        let save = app.buttons["saveAudio"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        XCTAssertEqual(save.label, "Saved")
        XCTAssertTrue(app.buttons["speechPlay"].exists)
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, text)
        app.terminate()
        app.launch()
        let row = app.cells["openSavedAudio"]
        for _ in 0..<5 where !row.isHittable { app.tables.firstMatch.swipeUp() }
        row.tap()
        let card = app.otherElements.matching(identifier: "savedAudioCard").containing(.button, identifier: text).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.buttons["savedAudioMenu"].tap()
        app.buttons["Delete"].firstMatch.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons[text].firstMatch.waitForNonExistence(timeout: 4))
    }

    private func waitForReading(_ app: XCUIApplication, timeout: TimeInterval) {
        let status = NSPredicate(format: "value == 'အသံထွက်ဖတ်နေသည်'")
        let playing = XCTNSPredicateExpectation(predicate: status, object: app.buttons["speechVoice"])
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: timeout), .completed, app.debugDescription)
    }

    func testSystemVoiceReadsThaiDraftWithoutExporting() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let text = String(repeating: "สวัสดีครับ วันนี้คุณเป็นอย่างไรบ้าง ", count: 6)
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = text
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        openPlayback(in: app)
        XCTAssertTrue(app.buttons["speechPlay"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["saveAudio"].exists)
        app.buttons["speechPlay"].tap()
        waitForReading(app, timeout: 20)
        app.buttons["workspaceListen"].tap()
        XCTAssertTrue(app.buttons["workspaceTranslate"].waitForExistence(timeout: 4))
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, text)
    }

    func testReadAloudParagraphPlayback() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let text = "မနက်စောစော လမ်းလျှောက်ထွက်တော့ မိုးဖွဲဖွဲလေး ရွာနေတယ်။\nလမ်းထောင့်က လက်ဖက်ရည်ဆိုင်မှာ ခဏဝင်ထိုင်ရင်း သူငယ်ချင်းဟောင်းတစ်ယောက်နဲ့ ပြန်ဆုံခဲ့တယ်။\nအရင်က အကြောင်းတွေ ပြန်ပြောရင်း အချိန်ကုန်လို့ ကုန်မှန်းတောင် မသိလိုက်ဘူး။"
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = text
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        openPlayback(in: app)
        let play = app.buttons["speechPlay"]
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["workspaceCount"].exists)
        XCTAssertEqual(app.staticTexts["proPreview"].label, text)
        let save = app.buttons["saveAudio"]
        let idleSave = save.frame
        XCTAssertEqual(play.label, "Read Aloud")
        XCTAssertEqual(save.label, "Save Audio")
        XCTAssertTrue(play.isEnabled)
        XCTAssertFalse(app.buttons["speechPause"].exists)
        play.tap()
        // A prepared sentence can start before XCTest sees the spinner.
        waitForReading(app, timeout: 40)
        let pause = app.buttons["speechPause"], back = app.buttons["workspaceBack"]
        XCTAssertEqual(pause.label, "Pause")
        XCTAssertTrue(app.buttons["workspaceListen"].isHittable)
        for button in [pause, back, save] {
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertEqual(button.frame.height, button.frame.width, accuracy: 1)
        }
        XCTAssertLessThan(back.frame.maxX, pause.frame.minX)
        XCTAssertLessThan(pause.frame.maxX, save.frame.minX)
        XCTAssertEqual(idleSave.midX, save.frame.midX, accuracy: 1)
        pause.tap()
        XCTAssertEqual(pause.label, "Resume")
        let speed = app.buttons["speechSpeed"]
        speed.tap()
        app.buttons["1.2×"].firstMatch.tap()
        XCTAssertEqual(speed.value as? String, "1.2×")
        pause.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 60))
        XCTAssertFalse(app.staticTexts["Couldn’t play speech. Try again."].exists)
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, text)
    }

    func testCustomizeToolbar() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let close = app.buttons["Close toolbar editor"]
        let translate = app.buttons["toolbarTranslate"]
        let draft = field.value as? String
        let wide = UIDevice.current.userInterfaceIdiom == .pad && app.frame.width >= 680
        let count = wide ? 5 : 4
        func resetToolbar() {
            let reset = app.buttons["Reset to Default"]
            for _ in 0..<3 where !reset.isHittable {
                app.scrollViews.containing(.button, identifier: "toolbarChoice.saved").firstMatch.swipeUp()
            }
            reset.tap()
            close.tap()
        }
        if !translate.exists || !app.buttons["toolbarRefine"].exists {
            menuChoice("Customize Toolbar", in: app).tap()
            resetToolbar()
        }
        app.buttons["toolbarRefine"].press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["toolbarSlot.\(count - 2)"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["toolbarSlot.\(count - 2)"].isSelected)
        close.tap()
        translate.press(forDuration: 0.8)
        XCTAssertTrue(close.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(app.buttons["toolbarSlot.\(count - 1)"].isSelected)
        app.buttons["toolbarChoice.saved"].tap()
        close.tap()
        menuChoice("Hide Keyboard", in: app).tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForNonExistence(timeout: 3))
        field.tap()
        XCTAssertTrue(translate.waitForExistence(timeout: 4))
        XCTAssertLessThan(translate.frame.midX, app.buttons["toolbarSavedText"].frame.midX)
        translate.press(forDuration: 0.8)
        for index in 0..<count {
            app.buttons["toolbarSlot.\(index)"].tap()
            app.buttons["Remove button"].tap()
        }
        close.tap()
        XCTAssertFalse(translate.exists)
        XCTAssertFalse(app.buttons["toolbarSavedText"].exists)
        XCTAssertTrue(app.buttons["speechMic"].isHittable)
        menuChoice("Customize Toolbar", in: app).tap()
        app.buttons["toolbarSlot.0"].tap()
        let editing = app.buttons["toolbarChoice.textEditing"]
        if !editing.isHittable { app.scrollViews.containing(.button, identifier: "toolbarChoice.saved").firstMatch.swipeUp() }
        editing.tap()
        close.tap()
        app.buttons["toolbarTextEditing"].tap()
        XCTAssertTrue(app.buttons["editing.left"].waitForExistence(timeout: 3))
        app.buttons["Close text editing"].tap()
        app.buttons["toolbarTextEditing"].press(forDuration: 0.8)
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        let themes = app.buttons["toolbarChoice.themes"]
        if !themes.isHittable { app.scrollViews.containing(.button, identifier: "toolbarChoice.saved").firstMatch.swipeUp() }
        themes.tap()
        close.tap()
        app.buttons["toolbarThemes"].tap()
        XCTAssertTrue(app.buttons["System"].waitForExistence(timeout: 3))
        app.buttons["Close themes"].tap()
        app.buttons["toolbarThemes"].press(forDuration: 0.8)
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        resetToolbar()
        XCTAssertTrue(translate.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, draft)
    }

    func testHostPasteKeepsShortcutsUntilTyping() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let enabled = setMenuChoice("Word Suggestions", enabled: true, in: app)
        defer { if !enabled { setMenuChoice("Word Suggestions", enabled: false, in: app) } }
        for key in ["h", "e", "l"] {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + key)).firstMatch.tap()
        }
        let completion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch
        XCTAssertTrue(completion.waitForExistence(timeout: 4))
        let draft = try XCTUnwrap(field.value as? String)
        let start = field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 18, dy: 24))
        start.doubleTap()
        app.menuItems["Cut"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "")
        start.tap()
        let paste = app.menuItems["Paste"].firstMatch
        if !paste.waitForExistence(timeout: 2) { start.press(forDuration: 0.7) }
        paste.tap()
        XCTAssertEqual(field.value as? String, draft)
        XCTAssertFalse(completion.waitForExistence(timeout: 0.8))
        XCTAssertTrue(app.buttons["toolbarTranslate"].isHittable)
        app.buttons["key.l"].tap()
        XCTAssertTrue(completion.waitForExistence(timeout: 4))
        start.doubleTap()
        paste.tap()
        XCTAssertEqual(field.value as? String, draft)
        XCTAssertFalse(completion.waitForExistence(timeout: 0.8))
        XCTAssertTrue(app.buttons["toolbarTranslate"].isHittable)
        // An emoji query is local to the picker. It must not resume draft predictions.
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        app.buttons["key.l"].tap()
        app.buttons["Back to emoji list"].tap()
        app.buttons["Back to Keyboard"].tap()
        XCTAssertEqual(field.value as? String, draft)
        XCTAssertFalse(completion.waitForExistence(timeout: 0.8))
        XCTAssertTrue(app.buttons["toolbarTranslate"].isHittable)
        #else
        throw XCTSkip("Use synthetic clipboard data on the simulator.")
        #endif
    }

    #if targetEnvironment(simulator)
    func testTextEditingCopyPasteAndOneTapDeleteUndo() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        let clipboard = UIPasteboard.general
        defer { clipboard.items = [] }
        clipboard.string = "prior"
        let draft = "one က္က e\u{301}nd 👋🏽!"
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = draft
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        wait(for: [expectation(for: NSPredicate(format: "value == %@", draft), evaluatedWith: field)], timeout: 5)
        menuChoice("Text editing", in: app).tap()
        let copy = app.buttons["editing.copy"]
        let delete = app.buttons["editing.delete"]
        let paste = app.buttons["editing.paste"]
        let undo = app.buttons["editing.undo"]
        func ready(_ button: XCUIElement) {
            let available = NSPredicate(format: "exists == true AND isEnabled == true")
            wait(for: [expectation(for: available, evaluatedWith: button)], timeout: 8)
        }
        ready(copy)
        XCTAssertFalse(app.buttons["Cursor up"].exists)
        XCTAssertFalse(app.buttons["Cursor down"].exists)
        app.buttons["editing.left"].tap()
        ready(copy)
        // iOS may deny clipboard reads to the runner. Verify the revision
        // here and the exact UTF-8 bytes through the keyboard's Paste below.
        let prior = clipboard.changeCount
        copy.tap()
        ready(delete)
        XCTAssertNotEqual(clipboard.changeCount, prior)
        if copy.frame.maxY > delete.frame.minY {
            XCTAssertLessThan(copy.frame.midX, paste.frame.midX)
            XCTAssertLessThan(paste.frame.midX, delete.frame.midX)
        }
        paste.tap()
        ready(undo)
        let inserted = String(draft.dropLast()) + draft + "!"
        XCTAssertTrue((field.value as? String ?? "").utf8.elementsEqual(inserted.utf8))
        undo.tap()
        XCTAssertEqual(field.value as? String, draft)
        delete.tap()
        ready(undo)
        XCTAssertEqual(field.value as? String, "")
        XCTAssertTrue(app.staticTexts["Text editing"].exists)
        XCTAssertTrue(undo.isHittable)
        XCTAssertFalse(copy.isEnabled)
        XCTAssertFalse(delete.isEnabled)
        XCTAssertTrue(paste.isHittable)
        undo.tap()
        XCTAssertTrue((field.value as? String ?? "").utf8.elementsEqual(draft.utf8))
        XCTAssertFalse(undo.isEnabled)

        // Pasting immediately after deletion replaces the single Undo entry.
        delete.tap()
        ready(undo)
        paste.tap()
        ready(undo)
        XCTAssertEqual(field.value as? String, draft)
        undo.tap()
        XCTAssertEqual(field.value as? String, "")
        XCTAssertFalse(undo.isEnabled)
        app.buttons["Close text editing"].tap()
        XCTAssertTrue(app.buttons["Space"].waitForExistence(timeout: 3))
    }

    func testTextEditingDeleteAcrossParagraphs() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        let code = """
        function wrap<T>(n: T) {
            return [n];
        }

        wrap<number>(1);
        wrap<string>("abc");
        wrap<[number, number]>([1, 2]);
        """
        for draft in [code, "\n" + code, "\nhello"] {
            app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = draft
            app.launch()
            let field = app.textViews["practice"]
            field.tap()
            selectKeyboard("Burmese", in: app)
            XCTAssertEqual(field.value as? String, draft)
            menuChoice("Text editing", in: app).tap()
            app.buttons["editing.delete"].tap()
            let undo = app.buttons["editing.undo"]
            let available = NSPredicate(format: "exists == true AND isEnabled == true")
            wait(for: [expectation(for: available, evaluatedWith: undo)], timeout: 12)
            XCTAssertEqual(field.value as? String, "")
            undo.tap()
            XCTAssertTrue((field.value as? String ?? "").utf8.elementsEqual(draft.utf8))
            XCTAssertFalse(undo.isEnabled)
            app.buttons["Close text editing"].tap()
        }
    }
    #endif

    func testQuickPasteToolbarAndUndo() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        let clipboard = UIPasteboard.general
        defer { clipboard.items = [] }
        clipboard.items = []
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let saved = app.buttons["toolbarSavedText"]
        app.buttons["key.က"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 5), app.debugDescription)
        let space = app.buttons["Space"].frame
        let chevron = app.buttons["expandToolbar"]
        // Use the real edit menu so this test also works on simulator runtimes
        // that cannot display a cross-app paste authorization sheet.
        app.buttons["key.မ"].tap()
        app.buttons["key.မ"].tap()
        let sample = "မမ"
        XCTAssertEqual(field.value as? String, sample)
        field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 18, dy: 24)).doubleTap()
        let cut = app.menuItems["Cut"].firstMatch
        XCTAssertTrue(cut.waitForExistence(timeout: 3), app.debugDescription)
        cut.tap()
        XCTAssertEqual(field.value as? String, "")
        let paste = app.buttons["quickPaste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 4), "Cut should offer Paste in the open keyboard.")
        menuChoice("Hide Keyboard", in: app).tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForNonExistence(timeout: 3))
        field.tap()
        XCTAssertTrue(paste.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(paste.isHittable)
        XCTAssertTrue(saved.isHittable)
        XCTAssertEqual(space, app.buttons["Space"].frame)
        XCTAssertEqual(paste.label, "Paste")
        XCTAssertGreaterThanOrEqual(paste.frame.width, 44)
        for control in [saved, chevron, app.buttons["speechMic"]] {
            XCTAssertGreaterThanOrEqual(control.frame.width, 44)
        }
        XCTAssertLessThanOrEqual(saved.frame.maxX, paste.frame.minX)
        XCTAssertLessThanOrEqual(paste.frame.maxX, chevron.frame.minX)
        let hide = app.buttons["hideKeyboard"]
        XCTAssertFalse(hide.exists)
        paste.tap()
        let undo = app.buttons["speechPreview"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(undo.label, "Undo")
        XCTAssertEqual(field.value as? String, sample)
        XCTAssertFalse(saved.exists)
        XCTAssertLessThanOrEqual(undo.frame.maxX, chevron.frame.minX)
        chevron.tap()
        XCTAssertTrue(hide.isHittable)
        XCTAssertTrue(saved.isHittable)
        XCTAssertFalse(chevron.exists)
        XCTAssertFalse(undo.exists)
        app.buttons["toolbarTranslate"].press(forDuration: 0.8)
        let closeEditor = app.buttons["Close toolbar editor"]
        XCTAssertTrue(closeEditor.waitForExistence(timeout: 3))
        closeEditor.tap()
        XCTAssertFalse(undo.exists)
        XCTAssertEqual(field.value as? String, sample)
        for _ in sample { app.buttons["Delete"].tap() }
        XCTAssertTrue(saved.waitForExistence(timeout: 4))
        XCTAssertFalse(paste.exists)
        XCTAssertEqual(field.value as? String, "")

        selectKeyboard("English", in: app)
        let suggestions = setMenuChoice("Word Suggestions", enabled: true, in: app)
        defer { if !suggestions { setMenuChoice("Word Suggestions", enabled: false, in: app) } }
        for letter in ["h", "e", "l"] {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + letter)).firstMatch.tap()
        }
        // Learning and the system checker can change which words rank for "Hel".
        let completion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch
        XCTAssertTrue(completion.waitForExistence(timeout: 4))
        let draft = try XCTUnwrap(field.value as? String)
        XCTAssertEqual(draft.lowercased(), "hel")
        // A different app owns this clip. Some simulator runtimes deny it
        // before showing the permission sheet. Neither path may insert twice.
        clipboard.setItems([["public.utf8-plain-text": "first copy"]], options: [.localOnly: true])
        XCTAssertTrue(paste.waitForExistence(timeout: 4))
        XCTAssertFalse(completion.exists)
        chevron.tap()
        XCTAssertTrue(hide.isHittable)
        let external = "မင်္ဂလာပါ 👋"
        clipboard.setItems([["public.utf8-plain-text": external]], options: [.localOnly: true])
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"].firstMatch
        if !undo.waitForExistence(timeout: 1), allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        if undo.label == "Paste unavailable" {
            XCTAssertEqual(field.value as? String, draft)
            XCTAssertTrue(chevron.isHittable)
            chevron.tap()
            XCTAssertTrue(saved.waitForExistence(timeout: 5))
        } else {
            XCTAssertEqual(undo.label, "Undo")
            XCTAssertEqual(field.value as? String, draft + external)
            undo.tap()
            XCTAssertEqual(field.value as? String, draft)
            XCTAssertTrue(saved.waitForExistence(timeout: 3))
            XCTAssertFalse(completion.waitForExistence(timeout: 0.6))
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.l")).firstMatch.tap()
            XCTAssertTrue(completion.waitForExistence(timeout: 4))
        }
        #else
        throw XCTSkip("Use synthetic clipboard data on the simulator.")
        #endif
    }

    private func heightSlider(in app: XCUIApplication) -> XCUIElement {
        // Offscreen cells are discoverable before the table creates their sliders.
        preferenceChoice("keyboardHeight", in: app).sliders["keyboardScale"]
    }

    private func readHeight(in app: XCUIApplication) throws -> Int {
        let value = try XCTUnwrap(heightSlider(in: app).value as? String)
        return try XCTUnwrap(Int(value.dropLast()))
    }

    private func setHeight(_ percent: Int, in app: XCUIApplication) {
        setSize(percent, row: "keyboardHeight", in: app)
    }

    private func setSize(_ percent: Int, row: String, in app: XCUIApplication) {
        let cell = preferenceChoice(row, in: app)
        let slider = cell.sliders.firstMatch
        if percent == 100 {
            cell.buttons["Reset"].tap()
        } else if percent == 75 || percent == 150 {
            slider.adjust(toNormalizedSliderPosition: CGFloat(percent - 75) / 75)
        } else if slider.value as? String != "\(percent)%" {
            // Tap the track at the requested step. The endpoints above and
            // the live keyboard preview exercise dragging independently.
            let width = slider.frame.width
            let thumb: CGFloat
            if #available(iOS 26, *) { thumb = 40 } else { thumb = 31 }
            let x = thumb / 2 + (width - thumb) * CGFloat(percent - 75) / 75
            slider.coordinate(withNormalizedOffset: CGVector(dx: x / width, dy: 0.5)).tap()
        }
        XCTAssertEqual(slider.value as? String, "\(percent)%")
    }

    func testSaveInAppAndInsertTwiceFromKeyboard() throws {
        try checkSavedText(pin: false)
    }

    func testSearchSavedTextInApp() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        visibleChoice("savedText", in: app.tables.firstMatch).tap()
        app.buttons["Add text"].tap()
        let body = app.textViews["savedTextBody"]
        XCTAssertTrue(body.waitForExistence(timeout: 3))
        body.tap()
        body.typeText("Welcome home")
        app.navigationBars["Add text"].buttons["Save"].tap()
        let search = app.textFields["Search saved text"]
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("HOME")
        let entry = app.buttons["Welcome home"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        search.typeText("x")
        XCTAssertTrue(app.staticTexts["No matching saved text"].waitForExistence(timeout: 3))
        app.buttons["Clear search"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.tap()
        app.buttons["Delete"].firstMatch.tap()
        app.buttons.matching(identifier: "Delete").allElementsBoundByIndex.last?.tap()
    }

    func testPinSavedTextWithFullAccess() throws {
        try checkSavedText(pin: true)
    }

    private func checkSavedText(pin: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        if pin { try enableDictationAccess(in: app) }
        app.launch()
        visibleChoice("savedText", in: app.tables.firstMatch).tap()
        app.buttons["Add text"].tap()
        let body = app.textViews["savedTextBody"]
        XCTAssertTrue(body.waitForExistence(timeout: 3))
        body.tap()
        selectKeyboard("Burmese", in: app)
        app.buttons["key.က"].tap()
        app.buttons["key.ခ"].tap()
        app.navigationBars["Add text"].buttons["Save"].tap()
        let list = app.navigationBars["Saved Text"]
        XCTAssertTrue(list.waitForExistence(timeout: 3))
        list.buttons.firstMatch.tap()
        resumeTyping(in: app, language: "Burmese")
        if pin { menuChoice("Saved Text", in: app).tap() }
        else { app.buttons["toolbarSavedText"].tap() }
        let card = app.buttons["ကခ"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        let before = app.textViews["practice"].value as? String
        if pin {
            let add = app.buttons["Add text"]
            XCTAssertGreaterThanOrEqual(add.frame.height, 44)
            add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: -4)).tap()
            XCTAssertTrue(app.textViews["savedDraft"].waitForExistence(timeout: 2))
            app.buttons["key.က"].tap()
            XCTAssertEqual(app.textViews["savedDraft"].value as? String, "က")
            app.buttons["Cancel"].tap()
            XCTAssertTrue(card.waitForExistence(timeout: 2))
        }
        card.press(forDuration: 0.8)
        visibleMenuItem("Preview", in: app).tap()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.textViews["practice"].value as? String, before)
        if pin {
            app.buttons.matching(NSPredicate(format: "identifier == 'Edit'")).element.tap()
            let draft = app.textViews["savedDraft"]
            XCTAssertTrue(draft.waitForExistence(timeout: 2))
            app.buttons["key.က"].tap()
            let shortcuts = app.buttons["expandToolbar"]
            if shortcuts.exists { shortcuts.tap() }
            app.buttons["hideKeyboard"].tap()
            XCTAssertFalse(app.buttons["key.က"].isHittable)
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch.exists)
            app.textViews["savedDraftTitle"].tap()
            XCTAssertTrue(app.buttons["key.က"].waitForExistence(timeout: 2))
            app.buttons["key.ခ"].tap()
            XCTAssertEqual(app.textViews["savedDraftTitle"].value as? String, "ခ")
            XCTAssertEqual(draft.value as? String, "ကခက")
            XCTAssertEqual(app.textViews["practice"].value as? String, before)
            app.buttons["Cancel"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
            XCTAssertTrue(card.waitForExistence(timeout: 2))
            card.press(forDuration: 0.8)
            visibleMenuItem("Preview", in: app).tap()
            // The dismissing context menu briefly exposes a second button labeled Pin.
            app.buttons.matching(NSPredicate(format: "identifier == 'Pin'")).element.tap()
            let pinned = app.buttons.matching(NSPredicate(format: "label CONTAINS 'ကခ'")).firstMatch
            XCTAssertTrue(pinned.waitForExistence(timeout: 2))
            pinned.press(forDuration: 0.8)
            visibleMenuItem("Unpin", in: app).tap()
        } else { app.buttons["Back"].firstMatch.tap() }
        card.tap()
        card.tap()
        let undo = app.buttons["savedTextUndo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 2))
        XCTAssertEqual(undo.label, "Undo saved text")
        XCTAssertTrue(undo.isEnabled)
        XCTAssertTrue(app.staticTexts["Saved Text"].exists)
        if pin {
            XCTAssertTrue(app.buttons["pasteToSave"].isHittable)
            XCTAssertTrue(app.buttons["Add text"].isHittable)
        }
        XCTAssertEqual(app.textViews["practice"].value as? String, "ကခကခ")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch.exists)
        undo.tap()
        XCTAssertEqual(app.textViews["practice"].value as? String, "ကခ")
        XCTAssertFalse(undo.isEnabled)
        XCTAssertTrue(app.staticTexts["Saved Text"].exists)
        card.tap()
        app.buttons["Close panel"].tap()
        XCTAssertEqual(app.textViews["practice"].value as? String, "ကခကခ")
        visibleChoice("savedText", in: app.tables.firstMatch).tap()
        app.buttons["ကခ"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        app.buttons.matching(identifier: "Delete").allElementsBoundByIndex.last?.tap()
    }

    func testTabletToolbarAndSpace() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        enableSimulatorKeyboardIfRequested(in: app)
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let language = app.buttons["Switch to English"]
        language.press(forDuration: 0.8)
        visibleMenuItem("English", in: app).tap()
        let switchBack = app.buttons["Switch to Burmese"]
        XCTAssertTrue(switchBack.waitForExistence(timeout: 3))
        switchBack.tap()
        XCTAssertTrue(language.waitForExistence(timeout: 3))
        let space = app.buttons["Space"].frame
        XCTAssertTrue(app.buttons["toolbarHandwriting"].exists)
        for layer in ["Show symbols", "Show numpad"] {
            for id in ["toolbarEmoji", "toolbarNumpad", "Move cursor left", "Move cursor right"] {
                XCTAssertFalse(app.buttons[id].exists, id)
            }
            XCTAssertEqual(app.buttons["Space"].frame, space)
            app.buttons[layer].tap()
        }
        XCTAssertTrue(app.buttons["Show letters"].exists)
        XCTAssertFalse(app.buttons["toolbarNumpad"].exists)
    }

    func testHandwritingMenuAndEditing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let pen = app.buttons["toolbarHandwriting"]
        let wide = UIDevice.current.userInterfaceIdiom == .pad && app.frame.width >= 680
        XCTAssertEqual(pen.exists, wide)
        menuChoice("လက်ရေး", in: app).tap()
        let back = app.buttons["inkBack"]
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        #if targetEnvironment(simulator)
        let hint = app.staticTexts["ဒီမှာ ရေးပါ"]
        XCTAssertTrue(hint.waitForExistence(timeout: 3))
        let enter = app.buttons["inkReturn"]
        let actions = ["Undo stroke", "Clear handwriting", "Space", "inkReturn", "Backspace"].map { app.buttons[$0].frame }
        if wide && actions[0].minX > hint.frame.maxX {
            for (a, b) in zip(actions, actions.dropFirst()) {
                XCTAssertEqual(a.midX, b.midX, accuracy: 1)
                XCTAssertGreaterThanOrEqual(b.height, 44)
                XCTAssertGreaterThanOrEqual(b.minY, a.maxY)
            }
        } else {
            XCTAssertGreaterThan(actions[0].minY, hint.frame.maxY)
            for (a, b) in zip(actions, actions.dropFirst()) {
                XCTAssertGreaterThanOrEqual(b.minX, a.maxX)
                XCTAssertGreaterThanOrEqual(b.width, 44)
            }
        }
        hint.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.3)).press(forDuration: 0.1,
            thenDragTo: hint.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.65)))
        XCTAssertTrue(hint.waitForNonExistence(timeout: 3))
        XCTAssertFalse(enter.isEnabled)
        app.buttons["Backspace"].tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 3))
        XCTAssertTrue(enter.isEnabled)
        enter.tap()
        enter.tap()
        XCTAssertEqual(field.value as? String, "\n\n")
        app.buttons["Backspace"].tap()
        app.buttons["Backspace"].tap()
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, " ")
        app.buttons["Backspace"].tap()
        for _ in 0..<3 { app.buttons["Space"].tap() }
        app.buttons["Backspace"].press(forDuration: 0.9)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, " ")
        app.buttons["Backspace"].tap()
        #endif
        back.tap()
        XCTAssertTrue(app.buttons["key.က"].waitForExistence(timeout: 3))
        if wide {
            pen.tap()
            XCTAssertTrue(back.waitForExistence(timeout: 3))
            back.tap()
        }
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, "က")
    }

    #if targetEnvironment(simulator)
    func testHandwritingAutomaticSend() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launchEnvironment["MBOARD_TEST_AUTOMATIC_RETURN"] = "1"
        app.launch()
        app.textViews["practice"].tap()
        selectKeyboard("Burmese", in: app)
        menuChoice("လက်ရေး", in: app).tap()
        let send = app.buttons["inkReturn"]
        XCTAssertTrue(send.waitForExistence(timeout: 4))
        XCTAssertEqual(send.label, "Send")
        XCTAssertFalse(send.isEnabled)
        app.buttons["Space"].tap()
        XCTAssertTrue(send.isEnabled)
        app.buttons["Backspace"].tap()
        XCTAssertFalse(send.isEnabled)
    }
    #endif

    private func openOfflineTool(_ id: String, in app: XCUIApplication) {
        visibleChoice("openOfflineTools", in: app.tables.firstMatch).tap()
        XCTAssertTrue(app.navigationBars["Offline Tools"].waitForExistence(timeout: 4))
        let item = app.buttons[id]
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        if !item.isHittable { app.swipeUp() }
        item.tap()
    }

    func testOfflineToolsAndGuides() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        openOfflineTool("openTranslation", in: app)
        let guide = app.buttons["openTranslationGuide"]
        XCTAssertTrue(guide.waitForExistence(timeout: 4))
        guide.tap()
        XCTAssertTrue(app.navigationBars["Language Tools"].waitForExistence(timeout: 4))
        app.buttons["closeTranslationGuide"].tap()
        app.navigationBars["Translation"].buttons.firstMatch.tap()
        let voices = app.buttons["openReadingVoices"]
        XCTAssertTrue(voices.waitForExistence(timeout: 4))
        voices.tap()
        XCTAssertTrue(app.navigationBars["အသံထွက်ဖတ်ပြခြင်း"].waitForExistence(timeout: 4))
        app.navigationBars["အသံထွက်ဖတ်ပြခြင်း"].buttons.firstMatch.tap()
        app.navigationBars["Offline Tools"].buttons.firstMatch.tap()
        visibleChoice("appInformation", in: app.tables.firstMatch).tap()
        let modes = app.buttons["openModesGuide"]
        if !modes.waitForExistence(timeout: 1) { app.swipeUp() }
        XCTAssertTrue(modes.waitForExistence(timeout: 4))
        if !modes.isHittable { app.swipeUp() }
        modes.tap()
        XCTAssertTrue(app.navigationBars["Offline & Pro"].waitForExistence(timeout: 4))
    }

    func testHandwritingSetup() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        openOfflineTool("openHandwriting", in: app)
        XCTAssertTrue(app.navigationBars["လက်ရေး"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["မြန်မာလက်ရေး"].exists)
        #if targetEnvironment(simulator)
        XCTAssertFalse(app.buttons["inkDownload"].exists)
        #endif
    }

    func selectKeyboard(_ language: String, in app: XCUIApplication) {
        // Remote keyboard buttons can appear after the practice field receives focus.
        let switches = app.buttons.matching(NSPredicate(format: "label IN %@", ["Switch to English", "Switch to Burmese"]))
        let globe = app.buttons["Next keyboard"].firstMatch
        // iPadOS can expose the system globe several seconds after the keys.
        if !switches.firstMatch.waitForExistence(timeout: 3),
           globe.waitForExistence(timeout: 6), !switches.firstMatch.exists {
            if (globe.value as? String)?.hasPrefix("MBoard") == true {
                globe.tap()
            } else {
                globe.press(forDuration: 0.8)
                // The app's MBoard tab can also match by label behind the keyboard picker.
                let choices = app.descendants(matching: .any).matching(
                    NSPredicate(format: "label BEGINSWITH 'MBoard,' OR (label == 'MBoard' AND elementType == %d)",
                                XCUIElement.ElementType.button.rawValue))
                // The input switcher can preselect its last cell under the globe.
                // Only exclude the selected app tab behind the switcher.
                let picker = choices.allElementsBoundByIndex.first {
                    ($0.elementType == .cell || !$0.isSelected) && $0.isHittable
                }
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
        returnFromSetupSettings(in: app)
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
        XCTAssertTrue(app.buttons["expandToolbar"].isHittable)
        XCTAssertFalse(app.buttons["toolbarTranslate"].exists)
        XCTAssertTrue(space.isHittable)
        XCTAssertEqual(space.frame, originalFrame)
        XCTAssertFalse(app.otherElements["speechSetupPanel"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["key.a", "key.A"])).firstMatch.tap()
        XCTAssertFalse(notice.exists)
        setAccess(true)
        app.activate()
        field.tap()
        selectKeyboard("English", in: app)
        mic.tap()
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        XCTAssertEqual(notice.label, "MBoard App တွင် အသံဖြင့် စာရေးရန် ဖွင့်ပါ")
        XCTAssertTrue(space.isHittable)
        XCTAssertFalse(app.otherElements["speechSetupPanel"].exists)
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

    private func enableSimulatorKeyboardIfRequested(in app: XCUIApplication) {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["MBOARD_ENABLE_SIM_KEYBOARD"] == "1" else { return }
        openSetupSettings(in: app)
        openSystemSwitch()
        returnFromSetupSettings(in: app)
        #endif
    }

    private func openKeyboardGuide(in app: XCUIApplication) {
        visibleChoice("keyboardSetupGuide", in: app.tables.firstMatch).tap()
        XCTAssertTrue(app.navigationBars["ကီးဘုတ် ထည့်သွင်းနည်း"].waitForExistence(timeout: 4))
    }

    private func openSetupSettings(in app: XCUIApplication) {
        let link = app.buttons["openSettings"]
        let help = app.cells["keyboardSetupHelp"]
        if !link.exists {
            if help.exists { help.tap() }
            else { openKeyboardGuide(in: app) }
        }
        for _ in 0..<4 where !link.isHittable { app.swipeUp() }
        link.tap()
    }

    private func returnFromSetupSettings(in app: XCUIApplication) {
        app.activate()
        let guide = app.navigationBars["ကီးဘုတ် ထည့်သွင်းနည်း"]
        if guide.exists {
            // Settings can still intercept the first Back tap during the app switch.
            let home = app.tables.firstMatch
            for _ in 0..<2 where guide.exists {
                guide.buttons.firstMatch.tap()
                if home.waitForExistence(timeout: 4) {
                    home.swipeDown()
                    return
                }
            }
            XCTFail("Keyboard setup did not return to the MBoard tab")
        }
    }

    #if targetEnvironment(simulator)
    func testKeyboardSetupAndPractice() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let fresh = ProcessInfo.processInfo.environment["MBOARD_ENABLE_SIM_KEYBOARD"] == "1"
        if fresh {
            // Simulate a completed setup from a build predating the offer. Launch
            // arguments leave the real setup state untouched for the steps below.
            app.launchArguments = ["-lastMBoardTab", "keyboard", "-keyboardSetupPracticed", "YES",
                                   "-keyboardSetupAnsweredAccess", "YES", "-pro.enrolled", "NO"]
            app.launch()
            XCTAssertTrue(app.buttons["trySetupPro"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["enablePro"].exists)
            app.terminate()
        }
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let help = app.cells["keyboardSetupHelp"]
        let instructions = app.staticTexts["keyboardSetupInstructions"]
        let settingsLink = app.buttons["openSettings"]
        func checkFirstStep() {
            XCTAssertTrue(settingsLink.waitForExistence(timeout: 4))
            XCTAssertFalse(instructions.exists)
            XCTAssertFalse(help.exists)
            XCTAssertFalse(app.buttons["tryMBoard"].exists)
        }
        if fresh { checkFirstStep() }
        openSetupSettings(in: app)
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 5))
        if fresh {
            openSystemSwitch()
            XCTAssertEqual(settings.switches["Allow Full Access"].firstMatch.value as? String, "0")
        }
        returnFromSetupSettings(in: app)
        let start = app.buttons["tryMBoard"]
        let field = app.textViews["practice"]
        if fresh {
            XCTAssertTrue(start.waitForExistence(timeout: 4))
            XCTAssertFalse(settingsLink.exists)
            XCTAssertFalse(instructions.exists)
            XCTAssertTrue(help.isHittable)
            help.tap()
            let guide = app.navigationBars["ကီးဘုတ် ထည့်သွင်းနည်း"]
            XCTAssertTrue(guide.waitForExistence(timeout: 4))
            XCTAssertTrue(instructions.exists)
            XCTAssertTrue(settingsLink.isHittable)
            guide.buttons.firstMatch.tap()
            XCTAssertTrue(start.waitForExistence(timeout: 4))
            XCTAssertTrue(help.isHittable)
            XCTAssertFalse(instructions.exists)
            XCTAssertFalse(settingsLink.exists)
        }
        if start.exists { start.tap() } else { field.tap() }
        // A fresh simulator may cover the system globe with the QuickPath introduction.
        let introduction = app.buttons["Continue"].firstMatch
        if introduction.waitForExistence(timeout: 2) { introduction.tap() }
        selectKeyboard("Burmese", in: app)
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, "က")
        XCTAssertTrue(start.waitForNonExistence(timeout: 5))
        let offer = app.buttons["trySetupPro"]
        XCTAssertFalse(offer.exists)
        if fresh {
            XCTAssertGreaterThanOrEqual(field.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        }
        app.tables.firstMatch.swipeDown()
        let request = app.buttons["setupFullAccess"]
        if fresh {
            XCTAssertTrue(request.waitForExistence(timeout: 4))
            XCTAssertFalse(offer.exists)
            app.buttons["skipFullAccess"].tap()
            XCTAssertTrue(request.waitForNonExistence(timeout: 3))
            XCTAssertTrue(offer.waitForExistence(timeout: 4))
            offer.tap()
            XCTAssertTrue(app.buttons["enablePro"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.textFields["proCode"].exists)
            app.buttons["cancelPro"].tap()
            XCTAssertTrue(app.buttons["cancelPro"].waitForNonExistence(timeout: 4))
            XCTAssertEqual(app.switches["togglePro"].value as? String, "0")
            app.navigationBars["MBoard Pro"].buttons.firstMatch.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertFalse(offer.exists)
        }
        XCTAssertEqual(field.value as? String, "က")
        app.terminate()
        app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertFalse(start.exists)
        XCTAssertFalse(settingsLink.exists)
        if fresh {
            XCTAssertFalse(request.exists)
            XCTAssertFalse(offer.exists)
        }
        if fresh && ProcessInfo.processInfo.environment["MBOARD_TEST_ACCESS_CHANGES"] == "1" {
            // Dismissal lasts only while access stays off. The extension has
            // to appear in each state before the app can know about the change.
            addTeardownBlock { self.setAccess(false) }
            func practiceAndHideKeyboard() {
                field.tap()
                selectKeyboard("Burmese", in: app)
                app.buttons["key.က"].tap()
                app.tables.firstMatch.swipeDown()
            }
            practiceAndHideKeyboard()
            XCTAssertFalse(request.exists)
            // iOS can terminate the app asynchronously when Full Access changes.
            // End the old process first so activation cannot race that exit.
            app.terminate()
            setAccess(true)
            app.launch()
            practiceAndHideKeyboard()
            XCTAssertFalse(request.exists)
            app.terminate()
            setAccess(false)
            app.launch()
            practiceAndHideKeyboard()
            XCTAssertTrue(request.waitForExistence(timeout: 4))
        }
        openKeyboardGuide(in: app)
        XCTAssertTrue(instructions.exists)
        XCTAssertFalse(start.exists)
        XCTAssertTrue(settingsLink.isHittable)
        #if DEBUG
        if fresh {
            let reset = app.buttons["resetKeyboardSetup"]
            for _ in 0..<4 where !reset.isHittable { app.swipeUp() }
            reset.tap()
            let confirm = app.buttons["confirmKeyboardReset"]
            for _ in 0..<3 where !confirm.isHittable { app.swipeUp() }
            confirm.tap()
            checkFirstStep()
            app.terminate()
            // On a physical iPhone an enabled keyboard can type normally
            // without publishing an appearance. Exercise that path on CI.
            app.launchEnvironment["MBOARD_TEST_NO_KEYBOARD_REPORT"] = "1"
            app.launch()
            checkFirstStep()
            field.tap()
            selectKeyboard("Burmese", in: app)
            checkFirstStep()
            app.tables.firstMatch.swipeDown()
            checkFirstStep()
            XCTAssertFalse(request.exists)
            field.tap()
            app.buttons["key.က"].tap()
            XCTAssertTrue(settingsLink.waitForNonExistence(timeout: 5))
            XCTAssertFalse(request.exists)
            app.tables.firstMatch.swipeDown()
            XCTAssertTrue(request.waitForExistence(timeout: 4))
            XCTAssertEqual(field.value as? String, "က")
            app.terminate()
            app.launch()
            XCTAssertTrue(request.waitForExistence(timeout: 4))
            XCTAssertFalse(settingsLink.exists)
            app.buttons["skipFullAccess"].tap()
            XCTAssertTrue(request.waitForNonExistence(timeout: 3))
            XCTAssertTrue(offer.waitForExistence(timeout: 4))
            app.buttons["skipSetupPro"].tap()
            XCTAssertTrue(offer.waitForNonExistence(timeout: 3))
            app.terminate()
            app.launch()
            XCTAssertTrue(field.waitForExistence(timeout: 4))
            XCTAssertFalse(offer.exists)
            XCTAssertFalse(settingsLink.exists)
            XCTAssertFalse(start.exists)
            XCTAssertFalse(request.exists)
        }
        #endif
    }
    #endif

    private func openSystemSwitch() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let accessSwitch = settings.switches["Allow Full Access"].firstMatch
        if !settings.wait(for: .runningForeground, timeout: 1) { settings.activate() }
        // The Settings landing page varies by iOS version. Some routes
        // lead through the system keyboard list before the MBoard switch.
        for _ in 0..<10 where !accessSwitch.exists {
            // Settings can resume where the text replacement fixture left it.
            let replacements = settings.navigationBars["Text Replacement"]
            if replacements.buttons["BackButton"].exists {
                replacements.buttons["BackButton"].tap()
                continue
            }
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
        let desired = enabled ? "1" : "0"
        // Settings can expose the row before it accepts a tap, and can
        // update the accessibility value after it reports being idle.
        for _ in 0..<2 {
            if accessSwitch.value as? String == desired { return }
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
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", desired), object: accessSwitch)
            if XCTWaiter.wait(for: [changed], timeout: 3) == .completed { return }
        }
        XCTAssertEqual(accessSwitch.value as? String, desired, settings.debugDescription)
    }

    func enableDictationAccess(in app: XCUIApplication) throws {
        #if targetEnvironment(simulator)
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        app.launch()
        openSetupSettings(in: app)
        openSystemSwitch()
        let original = settings.switches["Allow Full Access"].firstMatch.value as? String == "1"
        addTeardownBlock { self.setAccess(original) }
        setAccess(true)
        #else
        throw XCTSkip("Full Access automation is restricted to the simulator.")
        #endif
    }

    #if targetEnvironment(simulator)
    @MainActor func testMBoardShortcutTranslatesInsideKeyboard() async throws {
        let group = try translationTestGroup()
        let bridge = TranslationBridge(directory: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        let draft = "ဒီနေ့ ရုံးမသွားဘူး။"
        app.launchEnvironment["MBOARD_TRANSLATION_FIXTURE"] = draft
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let request = try bridge.begin(includesWholeField: true, supportsLongDrafts: true, translateInKeyboard: true)
        defer { bridge.finish(request) }
        for _ in 0..<80 where !bridge.wasReceived(request) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(bridge.wasReceived(request))
        XCTAssertNil(bridge.takeReply(request))
        bridge.finish(request)
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 30))
        XCTAssertEqual(preview.label, "I won't go to work today.")
        XCTAssertEqual(field.value as? String, draft)
        app.buttons["appendTranslation"].tap()
        checkAddedNotice(app)
        XCTAssertEqual(field.value as? String, draft + "\n\n" + "I won't go to work today.")
    }

    private func prepareDirectDictation(in app: XCUIApplication) throws -> DictationBridge? {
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
        try enableDictationAccess(in: app)
        return companion
    }

    func testProToolbarHoldAndModeSwitch() throws {
        let app = XCUIApplication()
        _ = try prepareDirectDictation(in: app)
        let folder = try XCTUnwrap(ProcessInfo.processInfo.environment["MBOARD_PREFERENCES_TEST_GROUP"])
        let fixture = URL(fileURLWithPath: folder).appendingPathComponent("pro-toolbar-test")
        try Data().write(to: fixture, options: .withoutOverwriting)
        addTeardownBlock { try FileManager.default.removeItem(at: fixture) }
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let mic = app.buttons["speechMic"]
        let translate = app.buttons["toolbarTranslate"]
        let close = app.buttons["cancelTranslation"]
        let continuous = app.buttons["proContinuous"]
        let mode = app.buttons["workspaceMode"]
        func checkPro() {
            if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
            XCTAssertTrue(translate.waitForExistence(timeout: 4))
            XCTAssertEqual(translate.value as? String, "Pro online")
            XCTAssertEqual(mic.label, "Dictate with Pro online")
        }
        checkPro()
        app.buttons["toolbarRefine"].tap()
        XCTAssertTrue(app.buttons["speechPreview"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.buttons["key.က"].isHittable)
        XCTAssertTrue(translate.waitForExistence(timeout: 4))
        // A drag away cancels before recording starts.
        mic.press(forDuration: 0.8, thenDragTo: field)
        checkPro()
        // Pro is unreachable in the sample build. Its recovered phrase must
        // wait for a tap, insert exactly once and leave a verified Undo.
        let before = field.value as? String
        mic.tap()
        expectation(for: NSPredicate(format: "label == %@", "Finish dictation"), evaluatedWith: mic)
        waitForExpectations(timeout: 8)
        mic.tap()
        let recovered = app.buttons["Insert offline dictation"]
        XCTAssertTrue(recovered.waitForExistence(timeout: 15))
        XCTAssertEqual(field.value as? String, before)
        let localText = try XCTUnwrap(recovered.value as? String)
        XCTAssertFalse(localText.isEmpty)
        recovered.tap()
        XCTAssertEqual(field.value as? String, localText)
        app.buttons["Undo"].tap()
        XCTAssertEqual(field.value as? String, before)
        checkPro()
        // Pro must not take the hold that every shortcut uses for customizing.
        translate.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["toolbarSlot.0"].waitForExistence(timeout: 4))
        XCTAssertFalse(mode.exists)
        app.buttons["Close toolbar editor"].tap()
        checkPro()
        mic.press(forDuration: 0.8)
        expectation(for: NSPredicate(format: "label == %@", "Finish dictation"), evaluatedWith: mic)
        waitForExpectations(timeout: 8)
        mic.tap()
        // Only offline recognition can insert the simulator speech sample.
        let undo = app.buttons["speechPreview"]
        expectation(for: NSPredicate(format: "label == %@", "Undo"), evaluatedWith: undo)
        waitForExpectations(timeout: 15)
        let draft = try XCTUnwrap(field.value as? String)
        XCTAssertFalse(draft.isEmpty)
        checkPro()
        translate.tap()
        waitForDraft(in: app)
        XCTAssertTrue(continuous.exists)
        XCTAssertEqual(mode.label, "Pro Mode")
        mode.tap()
        XCTAssertEqual(app.staticTexts["proPreview"].label, draft)
        XCTAssertEqual(mode.label, "Offline Mode")
        XCTAssertFalse(continuous.exists)
        XCTAssertFalse(app.buttons["workspaceTranslate"].label.contains("online"))
        XCTAssertTrue(app.buttons["proDictate"].isHittable)
        close.tap()
        checkPro()
        app.buttons["toolbarRefine"].tap()
        XCTAssertTrue(app.buttons["refine.Proofread"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["refine.Proofread"].isHittable)
        XCTAssertTrue(app.buttons["refine.Funny"].isHittable)
        let casual = app.buttons["refine.Casual"]
        XCTAssertTrue(casual.isHittable)
        app.buttons["refine.Confident"].swipeLeft()
        let longer = app.buttons["refine.Longer"]
        XCTAssertTrue(longer.waitForExistence(timeout: 3))
        XCTAssertTrue(longer.isHittable)
        XCTAssertTrue(app.buttons["refine.Sarcastic"].isHittable)
        app.buttons["refine.Playful"].swipeRight()
        XCTAssertTrue(casual.waitForExistence(timeout: 3))
        XCTAssertTrue(casual.isHittable)
        app.buttons["refineBack"].tap()
        XCTAssertTrue(translate.waitForExistence(timeout: 3))
        translate.tap()
        waitForDraft(in: app)
        XCTAssertEqual(app.staticTexts["proPreview"].label, draft)
        XCTAssertTrue(continuous.exists)
        XCTAssertEqual(mode.label, "Pro Mode")
        XCTAssertTrue(app.buttons["workspaceTranslate"].label.contains("online"))
        close.tap()
        XCTAssertEqual(field.value as? String, draft)
    }

    func testWorkspaceDictationWaitsForInsert() throws {
        let app = XCUIApplication()
        _ = try prepareDirectDictation(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        app.buttons["toolbarTranslate"].tap()
        let mic = app.buttons["proDictate"]
        XCTAssertTrue(mic.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["workspaceTranslate"].exists)
        XCTAssertFalse(app.buttons["proInsert"].exists)
        let start = mic.frame
        mic.tap()
        expectation(for: NSPredicate(format: "label == %@", "Stop recording"), evaluatedWith: mic)
        waitForExpectations(timeout: 8)
        XCTAssertTrue(mic.frame.contains(CGPoint(x: start.midX, y: start.midY)))
        mic.tap()
        let insert = app.buttons["proInsert"]
        XCTAssertTrue(insert.waitForExistence(timeout: 12))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: insert)
        waitForExpectations(timeout: 12)
        let text = app.staticTexts["proPreview"].label
        XCTAssertFalse(text.isEmpty)
        XCTAssertEqual(field.value as? String ?? "", "")
        insert.tap()
        expectation(for: NSPredicate(format: "value == %@", text), evaluatedWith: field)
        waitForExpectations(timeout: 5)
        let undo = app.buttons["speechPreview"]
        XCTAssertEqual(undo.label, "Undo")
        undo.tap()
        waitForEmptyPracticeField(field)
    }

    private func waitForEmptyPracticeField(_ field: XCUIElement) {
        // Undo can span multiple keyboard proxy edits before the host updates accessibility.
        let empty = NSPredicate { _, _ in field.exists && (field.value as? String ?? "").isEmpty }
        wait(for: [XCTNSPredicateExpectation(predicate: empty, object: field)], timeout: 5)
    }

    func testDirectDictationInAddressBar() throws {
        let app = XCUIApplication()
        _ = try prepareDirectDictation(in: app)
        app.launchEnvironment["MBOARD_TEST_KEYBOARD_TYPE"] = String(UIKeyboardType.URL.rawValue)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let mic = app.buttons["speechMic"]
        expectation(for: NSPredicate(format: "label == %@", "Dictate with MBoard"), evaluatedWith: mic)
        waitForExpectations(timeout: 8)
        mic.tap()
        expectation(for: NSPredicate(format: "label == %@", "Finish dictation"), evaluatedWith: mic)
        waitForExpectations(timeout: 8)
        mic.tap()
        let undo = app.buttons["speechPreview"]
        expectation(for: NSPredicate(format: "label == %@", "Undo"), evaluatedWith: undo)
        waitForExpectations(timeout: 10)
        XCTAssertFalse((field.value as? String ?? "").isEmpty)
        undo.tap()
        waitForEmptyPracticeField(field)
    }

    func testDirectDictationRecoversAfterTypingAndKeyboardDismissal() throws {
        let app = XCUIApplication()
        let companion = try prepareDirectDictation(in: app)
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
        XCTAssertGreaterThanOrEqual(mic.frame.width, 44)
        let chevron = app.buttons["expandToolbar"]
        let preview = app.buttons["speechPreview"]
        XCTAssertEqual(chevron.label, "Show toolbar")
        XCTAssertFalse(app.buttons["toolbarTranslate"].exists)
        XCTAssertLessThanOrEqual(preview.frame.maxX, chevron.frame.minX)
        XCTAssertLessThanOrEqual(chevron.frame.maxX, mic.frame.minX)
        chevron.tap()
        XCTAssertTrue(app.buttons["hideKeyboard"].isHittable)
        XCTAssertFalse(app.buttons["toolbarSavedText"].isEnabled)
        XCTAssertTrue(app.buttons["toolbarTranslate"].exists)
        XCTAssertFalse(chevron.exists)
        XCTAssertFalse(preview.exists)
        XCTAssertEqual(mic.label, "Finish dictation")
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["key.a", "key.A"])).firstMatch.tap()
        let typed = field.value as? String ?? ""
        XCTAssertFalse(typed.isEmpty)
        XCTAssertEqual(mic.label, "Finish dictation", "Typing must preserve the active recording.")
        mic.tap()
        let insert = app.buttons["speechPreview"]
        expectation(for: NSPredicate(format: "label == %@", "Insert dictation"), evaluatedWith: insert)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(chevron.isHittable)
        XCTAssertFalse(app.buttons["toolbarTranslate"].exists)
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
        XCTAssertEqual(insert.label, "Undo", "The consumed phrase offers Undo instead of another insertion.")
        XCTAssertFalse(app.buttons["hideKeyboard"].exists)
        chevron.tap()
        XCTAssertTrue(app.buttons["hideKeyboard"].isHittable)
        XCTAssertFalse(chevron.exists)
        waitForMic("Dictate with MBoard")
        mic.tap()
        waitForMic("Finish dictation")
        mic.tap()
        expectation(for: NSPredicate(format: "value != %@", recovered), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(insert.label, "Undo", "An unchanged caret receives automatic insertion with Undo.")
        if let companion {
            // A live companion takes precedence while the interrupted direct phrase remains recoverable.
            let beforeHandoff = field.value as? String ?? ""
            waitForMic("Dictate with MBoard")
            mic.tap()
            waitForMic("Finish dictation")
            try companion.prepare()
            defer { companion.clear() }
            try companion.publish(.init(session: UUID(), phase: .ready, preview: "", expires: Date().addingTimeInterval(14)))
            waitForMic("Dictate with MBoard")
            companion.clear()
            expectation(for: NSPredicate(format: "label == %@", "Insert dictation"), evaluatedWith: insert)
            waitForExpectations(timeout: 10)
            XCTAssertEqual(field.value as? String, beforeHandoff)
            insert.tap()
            expectation(for: NSPredicate(format: "value != %@", beforeHandoff), evaluatedWith: field)
            waitForExpectations(timeout: 5)
        }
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
        waitForMic("Dictate with MBoard")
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
        let oldSuggestions = setMenuChoice("Word Suggestions", enabled: true, in: app)
        defer {
            peer.clear()
            setMenuChoice("Word Suggestions", enabled: oldSuggestions, in: app)
        }
        try peer.prepare()
        let session = UUID()
        try peer.publish(.init(session: session, phase: .ready, preview: "", expires: Date().addingTimeInterval(14)))
        let letter = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["key.a", "key.A"])).firstMatch
        let mic = app.buttons["speechMic"]
        func finishPhrase(_ text: String) throws {
            try peer.publish(.init(session: session, phase: .ready, preview: "", expires: Date().addingTimeInterval(14)))
            expectation(for: NSPredicate(format: "label == %@", "Dictate with MBoard"), evaluatedWith: mic)
            waitForExpectations(timeout: 5)
            mic.tap()
            let command = try XCTUnwrap(peer.command())
            XCTAssertEqual(command.action, .start)
            try peer.save(text, for: command.id)
            try peer.publish(.init(session: session, phrase: command.id, phase: .finished,
                                   preview: "", expires: Date().addingTimeInterval(14)))
        }
        let undo = app.buttons["Undo"]
        // A deterministic companion result exercises both sides of Undo even
        // when the simulator denies cross-app Paste.
        for key in ["h", "e", "l"] {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + key)).firstMatch.tap()
        }
        let completion = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'completion.'")).firstMatch
        XCTAssertTrue(completion.waitForExistence(timeout: 4))
        let original = try XCTUnwrap(field.value as? String)
        try finishPhrase("l")
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, original + "l")
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertEqual(field.value as? String, original)
        XCTAssertFalse(undo.exists)
        XCTAssertTrue(app.buttons["toolbarTranslate"].waitForExistence(timeout: 3))
        XCTAssertFalse(completion.waitForExistence(timeout: 0.6))
        app.buttons["key.l"].tap()
        XCTAssertTrue(completion.waitForExistence(timeout: 4))
        app.buttons["Space"].tap()
        let prefix = try XCTUnwrap(field.value as? String)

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

    @MainActor func testBackTapUndoBetweenPhrasesAndAfterStopping() async throws {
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
        let undo = app.buttons["Undo"]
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

        let first = try listen()
        try finish(first, text: "ပထမ", expected: "ပထမ")
        let continuation = try await peer.continuation(at: Date(), after: XCTUnwrap(first.phrase))
        XCTAssertEqual(continuation, .buffered)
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
        let afterUndo = try await peer.continuation(at: Date(), after: XCTUnwrap(second.phrase))
        XCTAssertEqual(afterUndo, .fresh)

        try finish(listen(), text: "စာ", expected: "ပထမစာ")
        _ = try listen()
        peer.clear() // Back Tap again while the microphone is waiting in silence.
        let stopped = expectation(for: NSPredicate(format: "label != 'Finish dictation'"), evaluatedWith: mic)
        await fulfillment(of: [stopped], timeout: 5)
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
        // Re-reading the same companion error must leave the disclosure alone.
        let chevron = app.buttons["expandToolbar"]
        try publish(.failed, text: "Try again")
        XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 4))
        chevron.tap()
        try publish(.failed, text: "Try again")
        XCTAssertFalse(chevron.exists)
        XCTAssertTrue(app.buttons["hideKeyboard"].isHittable)
        try publish(.ready)
        XCTAssertTrue(chevron.waitForNonExistence(timeout: 4))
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

    func testDockedKeyboardPosition() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let space = app.buttons["Space"]
        let original = space.frame
        func resize() { menuChoice("Resize Keyboard", in: app).tap() }
        resize()
        let modes = app.segmentedControls.containing(.button, identifier: "Lift").firstMatch
        modes.buttons["Lift"].tap()
        let lift = app.sliders["keyboardLift"]
        XCTAssertTrue(lift.isEnabled)
        guard lift.value as? String == "0 pt" else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("Use a portrait simulator with default position and space to raise the keyboard.")
        }
        app.buttons["Reset"].tap()
        modes.buttons["Width"].tap()
        let width = app.sliders["keyboardWidth"]
        width.adjust(toNormalizedSliderPosition: 0)
        modes.buttons["Align"].tap()
        let alignment = app.sliders["keyboardAlignment"]
        XCTAssertTrue(alignment.isEnabled)
        XCTAssertEqual(alignment.value as? String, "50%")
        alignment.adjust(toNormalizedSliderPosition: 1)
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: original.midX, dy: original.midY))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -45)))
        XCTAssertTrue(lift.waitForExistence(timeout: 2))
        XCTAssertNotEqual(lift.value as? String, "0 pt")
        app.buttons["Cancel"].tap()
        XCTAssertEqual(space.frame.midY, original.midY, accuracy: 1)
        XCTAssertEqual(space.frame.width, original.width, accuracy: 1)
        resize()
        modes.buttons["Lift"].tap()
        lift.adjust(toNormalizedSliderPosition: 0.5)
        app.buttons["resizeDone"].tap()
        defer {
            resize()
            modes.buttons["Lift"].tap()
            lift.adjust(toNormalizedSliderPosition: 0)
            app.buttons["resizeDone"].tap()
        }
        XCTAssertLessThan(space.frame.midY, original.midY - 5)
        XCTAssertEqual(space.frame.height, original.height, accuracy: 1)
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, "က")
        app.buttons["Show symbols"].tap()
        XCTAssertLessThan(space.frame.midY, original.midY - 5)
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
            XCTAssertTrue(heightSlider(in: app).isHittable)
        }
        func choose(_ percent: Int) {
            openKeyboardPreferences(in: app)
            setHeight(percent, in: app)
            returnToPractice(in: app)
        }
        app.launch()
        field.tap()
        selectKeyboard("Burmese", in: app)
        openKeyboardPreferences(in: app)
        assertPreferencesFit()
        let original = try readHeight(in: app)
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
            choose(100)
            let standard = app.buttons["Space"].frame.height
            if language == "English" {
                XCTAssertFalse(app.buttons["key.1"].exists)
            } else {
                XCTAssertGreaterThan(standard, app.buttons["key.က"].frame.height)
            }
            choose(120)
            let tall = app.buttons["Space"].frame.height
            XCTAssertEqual(tall, standard * 1.20, accuracy: 1)
            if language == "English" { expectedEnglishHeight = tall }
            self.toggleNumberRow(in: app)
            let withNumbers = app.buttons["Space"].frame
            XCTAssertTrue(app.buttons[language == "English" ? "key.1" : "numberRow.၁"].isHittable)
            XCTAssertEqual(withNumbers.height, tall, accuracy: 1)
            app.buttons["Show symbols"].tap()
            XCTAssertEqual(app.buttons["Space"].frame.minY, withNumbers.minY, accuracy: 1)
            // Reopen the symbol page when the host starts a new typing session.
            choose(100)
            XCTAssertTrue((field.value as? String)?.contains("က") == true)
            if app.buttons["Show symbols"].exists { app.buttons["Show symbols"].tap() }
            choose(120)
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
            app.buttons["emoji.search.done"].tap()
            XCTAssertEqual(field.value as? String, "က")
            self.toggleNumberRow(in: app)
        }

        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("English", in: app)
        openKeyboardPreferences(in: app)
        XCTAssertEqual(try readHeight(in: app), 120)
        returnToPractice(in: app)
        let portraitHeight = app.buttons["Space"].frame.height
        XCTAssertEqual(portraitHeight, expectedEnglishHeight, accuracy: 1)
        menuChoice("Hide Keyboard", in: app).tap()
        field.tap()
        XCTAssertEqual(app.buttons["Space"].frame.height, portraitHeight, accuracy: 1)

        openKeyboardPreferences(in: app)
        rotate(.landscapeLeft)
        assertPreferencesFit()
        XCTAssertEqual(try readHeight(in: app), 120)
        rotate(.portrait)
        assertPreferencesFit()
        returnToPractice(in: app)
        XCTAssertEqual(app.buttons["Space"].frame.height, portraitHeight, accuracy: 1)

        rotate(.landscapeLeft)
        let landscapeHeight = app.buttons["Space"].frame.height
        XCTAssertTrue(app.buttons["Delete"].firstMatch.isHittable)
        rotate(.portrait)
        choose(100)
        rotate(.landscapeLeft)
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertEqual(app.buttons["Space"].frame.height, landscapeHeight, accuracy: 1)
        }
        rotate(.portrait)
        choose(120)
        XCTAssertEqual(app.buttons["Space"].frame.height, portraitHeight, accuracy: 1)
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
            toggleNumbers()
            let withNumbers = app.buttons["Space"].frame
            XCTAssertEqual(withNumbers.height, plainHeight, accuracy: 2)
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
        XCUIDevice.shared.orientation = .portrait
        XCTAssertGreaterThan(app.buttons["Space"].frame.height, 70)
        XCTAssertLessThanOrEqual(field.frame.maxY, app.tables.firstMatch.frame.maxY)
        // The wide screen's empty side margin should dismiss typing too.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 20, dy: field.frame.midY)).tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForNonExistence(timeout: 3))
        field.tap()
        XCTAssertTrue(app.buttons["Space"].waitForExistence(timeout: 3))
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
            self.keyboardOption("Word Suggestions", in: app).tap()
            addTeardownBlock {
                app.activate()
                field.tap()
                self.keyboardOption("Word Suggestions", in: app).tap()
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

    @discardableResult
    private func setTypingOption(_ name: String, enabled: Bool, in app: XCUIApplication) -> Bool {
        visibleChoice("openLanguages", in: app.tables.firstMatch).tap()
        let table = app.tables["regionalLanguages"]
        _ = visibleChoice(name + "Row", in: table)
        let toggle = app.switches[name]
        let previous = toggle.value as? String == "1"
        if previous != enabled { toggle.tap() }
        XCTAssertEqual(toggle.value as? String, enabled ? "1" : "0")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        resumeTyping(in: app)
        return previous
    }

    func testRegionalKeyboards() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        func languages(_ enabledCodes: Set<String>) -> Set<String> {
            visibleChoice("openLanguages", in: app.tables.firstMatch).tap()
            var old = Set<String>()
            for language in RegionalLanguage.allCases {
                let code = language.rawValue
                let enabled = enabledCodes.contains(code)
                _ = visibleChoice(code + "Row", in: app.tables["regionalLanguages"])
                let toggle = app.switches[code]
                let previous = toggle.value as? String == "1"
                if previous { old.insert(code) }
                guard previous != enabled else { continue }
                toggle.tap()
                // UIKit can publish the switch value after the tap returns.
                let state = NSPredicate(format: "value == %@", enabled ? "1" : "0")
                wait(for: [XCTNSPredicateExpectation(predicate: state, object: toggle)], timeout: 4)
            }
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
            resumeTyping(in: app)
            return old
        }
        selectKeyboard("Burmese", in: app)
        let suggestions = setMenuChoice("Word Suggestions", enabled: true, in: app)
        let old = languages(Set(RegionalLanguage.allCases.map(\.rawValue)))
        defer {
            _ = languages(old)
            if !suggestions { setMenuChoice("Word Suggestions", enabled: false, in: app) }
        }
        // Wrap in both directions, then jump over English and Shan without typing.
        app.buttons["Space"].swipeRight()
        XCTAssertTrue(app.buttons["Switch to Burmese"].waitForExistence(timeout: 2))
        app.buttons["Space"].swipeLeft()
        let globe = app.buttons["Switch to English"]
        let keyTop = globe.frame.minY
        globe.press(forDuration: 0.8)
        let burmese = visibleMenuItem("မြန်မာ", in: app).frame
        XCTAssertLessThan(burmese.maxY, keyTop)
        visibleMenuItem("မန်", in: app).tap()
        let monGlobe = app.buttons["Switch to S’gaw Karen"]
        XCTAssertTrue(monGlobe.waitForExistence(timeout: 2))
        // Mon and Burmese have the same row geometry. Slide to the measured row.
        let destination = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: burmese.midX, dy: burmese.midY))
        monGlobe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: destination)
        app.buttons["Switch to English"].tap()
        var text = ""
        for (name, key, word) in [("Shan", "မ", "မႂ်ႇသုင်"), ("Mon", "တ", "တ္ၚဲ"),
                                  ("S’gaw Karen", "တ", "တၢ်ဘျုး")] {
            app.buttons["Switch to " + name].tap()
            app.buttons["key." + key].tap()
            let result = app.buttons["completion." + word]
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            result.tap()
            text += word
            if name == "Shan" {
                // Slide to the far left for repetition, then one cell right on each letter.
                let center = CGVector(dx: 0.5, dy: 0.5)
                let stop = app.buttons["key.။"].coordinate(withNormalizedOffset: center)
                let left = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: 12, dy: stop.screenPoint.y))
                stop.press(forDuration: 1.2, thenDragTo: left)
                app.buttons["key.ႄ"].tap()
                for letter in ["ၸ", "ၺ"] {
                    let key = app.buttons["key." + letter].coordinate(withNormalizedOffset: center)
                    key.press(forDuration: 1.2, thenDragTo: key.withOffset(CGVector(dx: 54, dy: 0)))
                }
                for key in ["ႄ", "တ", "ႉ", "ႄ", "တ", "ႉ"] { app.buttons["key." + key].tap() }
                text += "ꧦၹႄ႟တႄႉတႄႉ"
            } else if name == "S’gaw Karen" {
                for key in ["ပ", "ဲ"] { app.buttons["key." + key].tap() }
                app.buttons["Shift"].tap()
                for key in ["ြ", "တ", "ီ"] { app.buttons["key." + key].tap() }
                text += "ပဲတြီ"
            } else if name == "Mon" {
                let emojiKey = app.buttons["key.၊"]
                XCTAssertLessThan(emojiKey.frame.maxX, monGlobe.frame.midX)
                emojiKey.press(forDuration: 1.1)
                XCTAssertTrue(app.buttons["Back to Keyboard"].waitForExistence(timeout: 4))
                app.buttons["Back to Keyboard"].tap()
                app.buttons["Space"].tap()
                for key in ["မ", "န", "်"] { app.buttons["key." + key].tap() }
                app.buttons["Space"].tap()
                app.buttons["key.တ"].tap()
                app.buttons["key.်"].press(forDuration: 1.1)
                app.buttons["key.ၚ"].tap()
                app.buttons["Shift"].tap()
                XCTAssertTrue(emojiKey.exists)
                app.buttons["key.ဲ"].tap()
                app.buttons["Space"].tap()
                for key in ["ပ", "ါ", "ေ", "ရ", "ာ"] { app.buttons["key." + key].tap() }
                XCTAssertEqual(field.value as? String, text + " မန် တ္ၚဲ ပါရော")
                for key in ["ေ", "ဆ", "ေ"] { app.buttons["key." + key].tap() }
                XCTAssertEqual(field.value as? String, text + " မန် တ္ၚဲ ပါရောဆေ\u{200C}ေ")
                app.buttons["key.က"].tap()
                app.buttons["Delete"].firstMatch.tap()
                XCTAssertEqual(field.value as? String, text + " မန် တ္ၚဲ ပါရောဆေ\u{200C}ေ")
                app.buttons["key.ရ"].tap()
                let ra = app.buttons["key.ရ"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                let comma = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: 12, dy: ra.screenPoint.y))
                ra.press(forDuration: 1.2, thenDragTo: comma)
                app.buttons["key.ရ"].press(forDuration: 1.1)
                text += " မန် တ္ၚဲ ပါရောဆေရေ၊။"
            }
            XCTAssertEqual(field.value as? String, text)
            app.buttons["Space"].tap()
            text += " "
        }
        app.buttons["Switch to Eastern Pwo Karen"].tap()
        for key in ["ၯ", "ာ", "င", "်", "ႋ"] { app.buttons["key." + key].tap() }
        // Start the next syllable with the compound sign, without Space.
        let vowel = app.buttons["key.ေ"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        vowel.press(forDuration: 1.2, thenDragTo: vowel.withOffset(CGVector(dx: 54, dy: 0)))
        app.buttons["key.က"].tap()
        app.buttons["key.ြ"].tap()
        text += "ၯာင်ႋကြော "
        app.buttons["Space"].tap()
        app.buttons["Switch to Western Pwo Karen"].tap()
        app.buttons["Shift"].tap()
        for key in ["ၦ", "ၧ", "ၪ", "့"] { app.buttons["key." + key].tap() }
        XCTAssertEqual(field.value as? String, text + "ၦၧၪ့")
        app.buttons["Delete"].tap()
        app.buttons["Shift"].tap()
        app.buttons["key.ြ"].tap()
        app.buttons["key.က"].tap()
        text += "ၦၧၪကြ"
        app.buttons["Switch to Ta’ang"].tap()
        app.buttons["key.ႎ"].tap()
        text += "ႎ"
        app.buttons["Switch to Pa’O"].tap()
        app.buttons["key.ႏ"].tap()
        text += "ႏ"
        XCTAssertEqual(field.value as? String, text)
        app.buttons["Switch to Burmese"].tap()
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, text + "က")
    }

    func testSingleKeyboardAndFallback() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let original = ["paliSanskrit", "taAng"].map { ($0, setTypingOption($0, enabled: true, in: app)) }
        defer {
            setTypingOption("my", enabled: true, in: app)
            setTypingOption("en", enabled: true, in: app)
            for (name, enabled) in original.reversed() where !enabled {
                setTypingOption(name, enabled: false, in: app)
            }
        }
        setTypingOption("my", enabled: false, in: app)
        visibleChoice("openLanguages", in: app.tables.firstMatch).tap()
        let table = app.tables["regionalLanguages"]
        _ = visibleChoice("taAngRow", in: table)
        app.switches["taAng"].tap()
        _ = visibleChoice("paliSanskritRow", in: table)
        let pali = app.switches["paliSanskrit"]
        XCTAssertFalse(pali.isEnabled)
        XCTAssertEqual(pali.value as? String, "1")
        _ = visibleChoice("taAngRow", in: table)
        app.switches["taAng"].tap()
        _ = visibleChoice("paliSanskritRow", in: table)
        XCTAssertTrue(pali.isEnabled)
        XCTAssertEqual(pali.value as? String, "1")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        resumeTyping(in: app)
        app.buttons["Switch to Ta’ang"].tap()
        let bilingualWidth = app.buttons["Space"].frame.width
        setTypingOption("en", enabled: false, in: app)
        XCTAssertTrue(app.buttons["key.ႎ"].waitForExistence(timeout: 3))
        XCTAssertGreaterThan(app.buttons["Space"].frame.width, bilingualWidth)
        app.buttons["Space"].swipeLeft()
        app.buttons["key.က"].tap()
        app.buttons["key.ဴ"].tap()
        XCTAssertEqual(field.value as? String, "ကဴ")
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        let english = app.buttons["Switch to English"]
        if english.exists { english.tap() }
        app.buttons["Switch to Burmese"].tap()
        app.buttons["Back to emoji list"].tap()
        app.buttons["Back to Keyboard"].tap()
        XCTAssertTrue(app.buttons["key.ႎ"].waitForExistence(timeout: 3))
        setTypingOption("taAng", enabled: false, in: app)
        XCTAssertTrue(app.buttons["key.သ"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["key.ဋ"].exists)
        XCTAssertFalse(english.exists)
    }

    func testTaAngKeyboard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let previous = ["paliSanskrit", "paO", "taAng"].map { ($0, setTypingOption($0, enabled: true, in: app)) }
        defer {
            for (name, enabled) in previous.reversed() where !enabled {
                setTypingOption(name, enabled: false, in: app)
            }
        }
        let delay = selectLongPressDelay("short", in: app)
        defer { selectLongPressDelay(delay, in: app) }
        XCTAssertTrue(app.buttons["key.သ"].exists)
        XCTAssertTrue(app.buttons["key.ုံ"].exists)
        XCTAssertTrue(app.buttons["key.ဋ"].exists)
        app.buttons["Switch to English"].press(forDuration: 0.8)
        visibleMenuItem("ဟံမ်းတအာင်း", in: app).tap()
        XCTAssertTrue(app.buttons["key.ဴ"].waitForExistence(timeout: 3))
        for text in ["ေ", "ႎ"] { app.buttons["key." + text].tap() }
        app.buttons["Shift"].tap()
        app.buttons["key.ႏ"].tap()
        XCTAssertEqual(field.value as? String, "ႎေႏ")
        app.buttons["Delete"].firstMatch.tap()
        for (key, tone) in [("ည", "ႇ"), ("ယ", "ႈ"), ("း", "ႏ")] {
            XCTAssertEqual(field.value as? String, "ႎေ")
            app.buttons["key." + key].press(forDuration: 0.3)
            XCTAssertEqual(field.value as? String, "ႎေ" + tone)
            app.buttons["Delete"].firstMatch.tap()
        }
        XCTAssertEqual(field.value as? String, "ႎေ")
        app.buttons["Space"].tap()
        for text in ["သ", "ူ", "သ", "ည", "်"] {
            if text == "သ" { app.buttons["Shift"].tap() }
            app.buttons["key." + text].tap()
        }
        XCTAssertEqual(field.value as? String, "ႎေ သူသည်")
        app.buttons["key.ႎ"].press(forDuration: 0.3)
        XCTAssertEqual(field.value as? String, "ႎေ သူသည်သ")
        app.buttons["key.ဋ"].tap()
        app.buttons["key.က"].tap()
        app.buttons["key.ဴ"].tap()
        XCTAssertEqual(field.value as? String, "ႎေ သူသည်သဋကဴ")
        app.buttons["Delete"].firstMatch.tap()
        app.buttons["key.ဴ"].press(forDuration: 0.3)
        XCTAssertEqual(field.value as? String, "ႎေ သူသည်သဋကုံ")
        app.buttons["Space"].swipeLeft()
        XCTAssertTrue(app.buttons["key.သ"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["key.ုံ"].exists)
        XCTAssertTrue(app.buttons["key.ꩻ"].exists)
        app.buttons["Space"].swipeLeft()
        XCTAssertTrue(app.buttons["key.၏"].waitForExistence(timeout: 3))
    }

    func testPaOTonesPunctuationAndEmoji() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let previous = setTypingOption("paO", enabled: true, in: app)
        defer {
            if app.buttons["Back to Keyboard"].exists { app.buttons["Back to Keyboard"].tap() }
            setTypingOption("paO", enabled: previous, in: app)
        }
        XCTAssertTrue(app.buttons["key.ဋ"].exists)
        app.buttons["Switch to English"].press(forDuration: 0.8)
        visibleMenuItem("ပအိုဝ်ႏ", in: app).tap()
        for text in ["ပ", "အ", "ိ", "ု", "ဝ", "်", "ႏ"] { app.buttons["key." + text].tap() }
        XCTAssertEqual(field.value as? String, "ပအိုဝ်ႏ")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, "ပအိုဝ်")
        app.buttons["key.ႏ"].tap()
        app.buttons["key.၊"].tap()
        app.buttons["key.က"].tap()
        app.buttons["key.ꩻ"].tap()
        app.buttons["key.။"].tap()
        XCTAssertEqual(field.value as? String, "ပအိုဝ်ႏ၊ကꩻ။")
        app.buttons["key.ႏ"].press(forDuration: 1.1)
        app.buttons["key.ꩻ"].press(forDuration: 1.1)
        XCTAssertEqual(field.value as? String, "ပအိုဝ်ႏ၊ကꩻ။ဋ၏")
        app.buttons["key.၊"].press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Back to Keyboard"].waitForExistence(timeout: 4))
        XCTAssertEqual(field.value as? String, "ပအိုဝ်ႏ၊ကꩻ။ဋ၏")
        app.buttons["emoji.search.query"].tap()
        if app.buttons["Switch to Burmese"].exists { app.buttons["Switch to Burmese"].tap() }
        XCTAssertTrue(app.buttons["key.ဋ"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["key.ꩻ"].exists)
        app.buttons["Back to emoji list"].tap()
        app.buttons["Back to Keyboard"].tap()
        XCTAssertTrue(app.buttons["key.ꩻ"].waitForExistence(timeout: 3))
        app.buttons["Switch to Burmese"].tap()
        XCTAssertTrue(app.buttons["key.၏"].waitForExistence(timeout: 3))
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

        let originalPali = setTypingOption("paliSanskrit", enabled: true, in: app)
        defer { setTypingOption("paliSanskrit", enabled: originalPali, in: app) }

        let ka = app.buttons["key.က"]
        ka.press(forDuration: 0.6)
        XCTAssertEqual(field.value as? String, "ဥ")
        app.buttons["Space"].tap()
        app.buttons["key.တ"].tap()
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = ka.coordinate(withNormalizedOffset: center)
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: 54, dy: 0)))
        XCTAssertEqual(field.value as? String, "ဥ တက္က")

        // The expanded layout restores the longer န menu.
        let na = app.buttons["key.န"].coordinate(withNormalizedOffset: center)
        na.press(forDuration: 0.6, thenDragTo: na.withOffset(CGVector(dx: 110, dy: 0)))
        XCTAssertEqual(field.value as? String, "ဥ တက္ကန္န")

        // Top-row holds choose characters and still allow sliding to a stacked consonant.
        let gaKey = app.buttons["key.ဂ"]
        gaKey.press(forDuration: 0.55)
        XCTAssertEqual(field.value as? String, "ဥ တက္ကန္နၔ")
        let hasNumberRow = app.buttons["numberRow.၁"].exists
        XCTAssertFalse(app.buttons["key.ꩻ"].exists)
        func slideTopRow(_ key: XCUIElement, index: Int, choices: Int) {
            let columns = CGFloat(choices + (hasNumberRow ? 0 : 1))
            let width = min(60, max(51, key.frame.width + 14), (app.frame.width - 4) / columns)
            let left = min(key.frame.midX - width / 2, app.frame.maxX - 2 - columns * width)
            let dx = left + (CGFloat(index) + 0.5) * width - key.frame.midX
            let origin = key.coordinate(withNormalizedOffset: center)
            // A cell can be centered on the pressed key. Move beyond the tap dead zone.
            origin.press(forDuration: 0.6, thenDragTo: origin.withOffset(CGVector(dx: dx, dy: -20)))
        }
        slideTopRow(gaKey, index: 2, choices: 3)
        XCTAssertEqual(field.value as? String, "ဥ တက္ကန္နၔဂ္ဃ")

        for word in [["ဉ", "ပ", "မ", "ာ"], ["၄", "င", "်", "း"], ["၀", "င", "်"], ["၂", "ဝ", "၂", "၆"]] {
            app.buttons["Space"].tap()
            for key in word {
                let button = app.buttons["key." + key]
                if !button.exists { app.buttons["Shift"].tap() }
                button.tap()
            }
        }
        let sentence = "ဥ တက္ကန္နၔဂ္ဃ ဥပမာ ၎င်း ဝင် ၂၀၂၆"
        XCTAssertEqual(field.value as? String, sentence)

        // Pick repha from the same strip with or without the trailing number shortcut.
        app.buttons["Space"].tap()
        slideTopRow(app.buttons["key.ရ"], index: 4, choices: 6)
        ka.tap()
        XCTAssertEqual(field.value as? String, sentence + " ရ်္က")
        app.buttons["Space"].tap()
        app.buttons["key.န"].tap()
        let aa = app.buttons["key.ါ"].coordinate(withNormalizedOffset: center)
        aa.press(forDuration: 0.6, thenDragTo: aa.withOffset(CGVector(dx: 110, dy: 0)))
        XCTAssertEqual(field.value as? String, sentence + " ရ်္က နဲ့")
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
        let expand = app.buttons["expandToolbar"]
        if expand.exists {
            let middle = (app.buttons["MBoard Menu"].frame.maxX + expand.frame.minX) / 2
            XCTAssertEqual(quote.frame.midX, middle, accuracy: 3)
        }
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
        typeEquation("1+2+3=")
        XCTAssertTrue(app.buttons["completion.6"].exists)
        XCTAssertTrue(app.buttons["completion.1+2+3=6"].exists)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, "12+7=19 1+2+3= ")

        selectKeyboard("Burmese", in: app)
        typeEquation("၁၂+၇=")
        XCTAssertTrue(app.buttons["completion.၁၂+၇=၁၉"].exists)
        app.buttons["completion.၁၉"].tap()
        XCTAssertEqual(field.value as? String, "12+7=19 1+2+3= ၁၉")
        app.buttons["Space"].tap()
        typeEquation("၆/၂=")
        XCTAssertTrue(app.buttons["completion.၃"].exists)
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, "12+7=19 1+2+3= ၁၉ ၆/၂= ")
        XCTAssertFalse(app.buttons["completion.၃"].exists)
        typeEquation("၁/၃=")
        let fullAnswer = "၀.၃၃၃၃၃၃၃၃၃၃၃၃"
        let answer = app.buttons["completion." + fullAnswer]
        let equation = app.buttons["completion.၁/၃=" + fullAnswer]
        XCTAssertEqual(answer.label, fullAnswer)
        XCTAssertEqual(answer.frame.width, equation.frame.width, accuracy: 1)
        if UIDevice.current.userInterfaceIdiom == .pad && app.frame.width >= 680 {
            XCTAssertGreaterThan(answer.frame.width, app.buttons["toolbarSavedText"].frame.width)
            XCTAssertFalse(app.buttons["toolbarHandwriting"].exists)
            XCTAssertTrue(app.buttons["speechMic"].isHittable)
        } else {
            XCTAssertGreaterThan(answer.frame.width, field.frame.width / 3)
        }
        answer.tap()
        XCTAssertEqual(field.value as? String, "12+7=19 1+2+3= ၁၉ ၆/၂= " + fullAnswer)
        app.buttons["Space"].tap()
        setMenuChoice("Word Suggestions", enabled: false, in: app)
        typeEquation("၁+၁=")
        XCTAssertFalse(app.buttons["completion.၂"].exists)
        XCTAssertFalse(app.buttons["completion.၁+၁=၂"].exists)
        XCTAssertEqual(field.value as? String, "12+7=19 1+2+3= ၁၉ ၆/၂= " + fullAnswer + " ၁+၁=")
    }

    func testEnglishFuzzyCompletionInThePracticeField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let previous = setMenuChoice("Word Suggestions", enabled: true, in: app)
        // Repeated runs must not teach the literal typos we keep with Space.
        let learning = setMenuChoice("Word Learning", enabled: false, in: app)
        defer {
            setMenuChoice("Word Learning", enabled: learning, in: app)
            setMenuChoice("Word Suggestions", enabled: previous, in: app)
        }
        func type(_ text: String) {
            for letter in text {
                if letter == " " { app.buttons["Space"].tap(); continue }
                app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(letter))).firstMatch.tap()
            }
        }
        type("good mir")
        let morning = app.buttons["completion.morning"]
        XCTAssertTrue(morning.waitForExistence(timeout: 4))
        XCTAssertEqual((field.value as? String)?.lowercased(), "good mir")
        morning.tap()
        type("jeyb")
        XCTAssertTrue(app.buttons["completion.keyboard"].waitForExistence(timeout: 4))
        type(" ")
        XCTAssertEqual((field.value as? String)?.lowercased(), "good morning jeyb ")
        type("hellowrold")
        let split = app.buttons["completion.hello world"]
        XCTAssertTrue(split.waitForExistence(timeout: 4))
        XCTAssertEqual((field.value as? String)?.lowercased(), "good morning jeyb hellowrold")
        split.tap()
        type("howareyou")
        XCTAssertTrue(app.buttons["completion.how are you"].waitForExistence(timeout: 4))
        type(" ")
        XCTAssertEqual((field.value as? String)?.lowercased(), "good morning jeyb hello world howareyou ")
    }

    func testPersonalPhraseInThePracticeField() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("English", in: app)
        let previous = setMenuChoice("Word Suggestions", enabled: true, in: app)
        defer { setMenuChoice("Word Suggestions", enabled: previous, in: app) }
        func type(_ text: String) {
            for letter in text {
                if letter == " " { app.buttons["Space"].tap(); continue }
                let button = app.buttons["key." + String(letter)]
                if !button.exists { app.buttons["Shift"].tap() }
                button.tap()
            }
        }
        for _ in 0..<3 { type("Fairway Technology Page ") }
        type("Fairway ")
        for word in ["Technology", "Page"] {
            let choice = app.buttons["completion." + word]
            XCTAssertTrue(choice.waitForExistence(timeout: 4), word)
            choice.tap()
        }
        XCTAssertTrue((field.value as? String)?.hasSuffix("Fairway Technology Page") == true)
        selectKeyboard("Burmese", in: app)
        app.buttons["key.က"].tap()
        let particle = app.buttons["completion.ကို"]
        XCTAssertTrue(particle.waitForExistence(timeout: 4))
        particle.tap()
        app.buttons["Space"].tap()
        selectKeyboard("English", in: app)
        type("Page")
        XCTAssertTrue(particle.waitForExistence(timeout: 4))
        particle.tap()
        XCTAssertTrue((field.value as? String)?.hasSuffix("Page ကို Page ကို") == true)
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
        let expand = app.buttons["expandToolbar"]
        if UIDevice.current.userInterfaceIdiom == .phone {
            let menu = app.buttons["MBoard Menu"], mic = app.buttons["speechMic"]
            let left = menu.frame.midX, right = mic.frame.midX
            expand.tap()
            XCTAssertEqual(menu.frame.midX, left, accuracy: 1)
            XCTAssertEqual(mic.frame.midX, right, accuracy: 1)
            // Even a temporary trip to the start would discard manual Shift.
            let shift = app.buttons["Shift"]
            shift.tap()
            let manual = shift.value as? String
            app.buttons["toolbarTranslate"].tap()
            waitForDraft(in: app)
            XCTAssertFalse(prediction.exists)
            app.buttons["cancelTranslation"].tap()
            XCTAssertTrue(app.buttons["toolbarSavedText"].waitForExistence(timeout: 4))
            XCTAssertEqual(shift.value as? String, manual)
            app.buttons["toolbarSavedText"].tap()
            app.buttons["Close panel"].tap()
            XCTAssertTrue(app.buttons["toolbarTranslate"].waitForExistence(timeout: 4))
            XCTAssertFalse(expand.exists)
            XCTAssertEqual((field.value as? String)?.lowercased(), "thank ")
            app.buttons["Delete"].tap()
            app.buttons["Space"].tap()
            XCTAssertTrue(prediction.waitForExistence(timeout: 4))
        }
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

    func testEmojiRowWithNumbersAndBurmeseComposition() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        openKeyboardPreferences(in: app)
        let numbers = preferenceChoice("numberRow.on", in: app).isSelected
        let emoji = preferenceChoice("emojiRow.on", in: app).isSelected
        let height = try readHeight(in: app)
        addTeardownBlock {
            app.launch()
            self.openKeyboardPreferences(in: app)
            self.preferenceChoice(numbers ? "numberRow.on" : "numberRow.off", in: app).tap()
            self.preferenceChoice(emoji ? "emojiRow.on" : "emojiRow.off", in: app).tap()
            self.setHeight(height, in: app)
            app.navigationBars["Keyboard Preferences"].buttons["closeKeyboardPreferences"].tap()
        }
        preferenceChoice("numberRow.on", in: app).tap()
        preferenceChoice("emojiRow.on", in: app).tap()
        setHeight(120, in: app)
        app.launch()
        field.tap()
        selectKeyboard("Burmese", in: app)
        XCTAssertTrue(app.buttons["numberRow.၁"].isHittable)
        // Third-party keyboards expose their controls to XCTest without a
        // keyboard container. Compare the first visible targets in both modes.
        let strip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'emojiRow.'")).firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 3))
        let typingTop = strip.frame.minY
        openEmoji(in: app)
        let laugh = app.collectionViews["emoji.grid"].cells["emoji.item.😂"]
        XCTAssertTrue(laugh.waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["Back to Keyboard"].frame.minY, typingTop, accuracy: 10)
        laugh.tap()
        app.buttons["Back to Keyboard"].tap()
        let key = app.buttons["emojiRow.😂"]
        XCTAssertTrue(key.waitForExistence(timeout: 3))
        app.buttons["key.က"].tap()
        key.tap()
        key.tap()
        XCTAssertEqual(field.value as? String, "😂က😂😂")
        selectKeyboard("English", in: app)
        XCTAssertTrue(key.isHittable)
        XCTAssertTrue(app.buttons["key.1"].isHittable)
        let keyHeight = app.buttons["Space"].frame.height
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        XCTAssertFalse(key.exists)
        XCTAssertEqual(app.buttons["Space"].frame.height, keyHeight, accuracy: 1)
        app.buttons["emoji.search.done"].tap()
        XCTAssertTrue(key.isHittable)
    }

    func testEmojiSuggestionAppendsAfterCompositionAndRespectsToggle() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let words = setMenuChoice("Word Suggestions", enabled: true, in: app)
        let emoji = setMenuChoice("Emoji Suggestions", enabled: true, in: app)
        defer {
            setMenuChoice("Emoji Suggestions", enabled: emoji, in: app)
            if !words { setMenuChoice("Word Suggestions", enabled: false, in: app) }
        }
        for key in ["ခ", "ျ", "စ", "်", "တ", "ယ", "်"] { app.buttons["key." + key].tap() }
        let heart = app.buttons["completion.❤️"]
        XCTAssertTrue(heart.waitForExistence(timeout: 4))
        heart.tap()
        XCTAssertEqual(field.value as? String, "ချစ်တယ်❤️")
        selectKeyboard("English", in: app)
        app.buttons["Space"].tap()
        for letter in "thanks" {
            app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key." + String(letter))).firstMatch.tap()
        }
        let thanks = app.buttons["completion.🙏"]
        XCTAssertTrue(thanks.waitForExistence(timeout: 4))
        setMenuChoice("Emoji Suggestions", enabled: false, in: app)
        XCTAssertFalse(thanks.exists)
        let draft = field.value as? String
        app.buttons["Space"].tap()
        XCTAssertEqual(field.value as? String, (draft ?? "") + " ")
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
        var draft = ""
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
            let selected: String
            if query == "thanks" {
                emoji.press(forDuration: 0.8)
                app.buttons["Back to emoji search results"].tap()
                XCTAssertEqual(search.value as? String, query)
                XCTAssertTrue(emoji.waitForExistence(timeout: 3))
                XCTAssertTrue(app.buttons["Back to emoji list"].isHittable)
                emoji.press(forDuration: 0.8)
                selected = "🙏🏽"
            } else if query == "love" || query == "pink heart" {
                selected = expected
            } else {
                app.buttons["Clear emoji search"].tap()
                continue
            }
            app.collectionViews["emoji.grid"].cells["emoji.item." + selected].tap()
            draft += selected
            XCTAssertEqual(field.value as? String, draft)
            XCTAssertFalse(search.exists)
            openEmoji(in: app)
            XCTAssertTrue(app.collectionViews["emoji.grid"].cells["emoji.recent." + selected].waitForExistence(timeout: 3))
            if query != "pink heart" { search.tap() }
        }
        // A center tap can hit the painted arrow even if its clear padding is unresponsive.
        let back = app.buttons["Back to Keyboard"]
        XCTAssertGreaterThanOrEqual(back.frame.width, 44)
        XCTAssertGreaterThanOrEqual(back.frame.height, 44)
        back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertTrue(app.buttons["MBoard Menu"].waitForExistence(timeout: 3))
        app.terminate()
        app.launch()
        field.tap()
        selectKeyboard("English", in: app)
        openEmoji(in: app)
        let grid = app.collectionViews["emoji.grid"]
        XCTAssertTrue(grid.cells["emoji.recent.🩷"].waitForExistence(timeout: 3))
        XCTAssertTrue(grid.cells["emoji.recent.❤️"].isHittable)
        XCTAssertTrue(grid.cells["emoji.item.😂"].isHittable, "Common emoji remain near the front of the full list.")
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
            translateDraft(in: app)
            XCTAssertTrue(app.staticTexts["translationPreview"].waitForExistence(timeout: 15))
            let copy = app.buttons["proCopy"]
            XCTAssertTrue(copy.isHittable)
            let before = UIPasteboard.general.changeCount
            copy.tap()
            XCTAssertEqual(copy.label, "Copied")
            XCTAssertNotEqual(UIPasteboard.general.changeCount, before)
            XCTAssertEqual(field.value as? String, original)
            XCTAssertEqual(app.staticTexts["translationPreview"].label, expected)
            app.buttons["cancelTranslation"].tap()
            XCTAssertEqual(field.value as? String, original)
        }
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
        if app.buttons["workspaceTranslate"].waitForExistence(timeout: 6), app.buttons["workspaceTranslate"].isEnabled { app.buttons["workspaceTranslate"].tap() }
        // UIKit can report an empty proxy after deleting the next sentence.
        // A refusal must preserve the draft and allow a fresh caret to recover.
        if app.staticTexts["proStatus"].waitForExistence(timeout: 2) {
            app.buttons["cancelTranslation"].tap()
            print("Empty proxy after Delete. Repositioning the caret.")
            XCTAssertEqual(field.value as? String, source)
            XCTAssertFalse(app.buttons["replaceTranslation"].exists)
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            translateDraft(in: app)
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
            translateDraft(in: host)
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
            translateDraft(in: app)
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
            translateDraft(in: app)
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
                app.buttons["proInsert"].tap()
                let undo = app.buttons["Undo"]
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
        translateDraft(in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        XCTAssertEqual(preview.label, english)
        app.buttons["proInsert"].tap()
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        XCTAssertEqual(field.value as? String, english + "က")
    }

    func restoreOriginalDraft(in app: XCUIApplication) {
        app.buttons["workspaceMore"].tap()
        visibleMenuItem("Restore Original Draft", in: app).tap()
    }

    func testTranslateShortcutClosesToTypingAndPickerReturnsToPreview() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let source = "က"
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let tools = app.buttons["toolbarTranslate"]
        let direct = app.buttons["toolbarTranslateNow"]
        if !direct.exists {
            tools.press(forDuration: 0.8)
            app.buttons["toolbarChoice.translateNow"].tap()
            app.buttons["Close toolbar editor"].tap()
        }
        direct.tap()
        XCTAssertTrue(app.buttons["speechPreview"].waitForExistence(timeout: 1))
        app.buttons["key.က"].tap()
        XCTAssertEqual(field.value as? String, source)
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        direct.tap()
        let english = app.buttons["language.en"]
        if ProcessInfo.processInfo.environment["MBOARD_TEST_TRANSLATION_DIRECTORY"] != nil {
            XCTAssertTrue(app.staticTexts["translationPreview"].waitForExistence(timeout: 15))
        }
        XCTAssertTrue(app.buttons["cancelTranslation"].waitForExistence(timeout: 5))
        XCTAssertFalse(english.exists)
        XCTAssertEqual(field.value as? String, source)
        app.buttons["cancelTranslation"].tap()
        XCTAssertTrue(app.buttons["key.က"].waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertEqual(field.value as? String, source)
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        if !tools.exists {
            direct.press(forDuration: 0.8)
            app.buttons["toolbarChoice.translate"].tap()
            app.buttons["Close toolbar editor"].tap()
        }
        tools.tap()
        waitForDraft(in: app)
        app.buttons["translationLanguage"].tap()
        XCTAssertTrue(english.waitForExistence(timeout: 4))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.70)).tap()
        XCTAssertEqual(app.staticTexts["proPreview"].label, source)
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, source)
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
        func showTranslationButton() {
            // Suggestions can collapse the toolbar just after the review closes.
            let expand = app.buttons["expandToolbar"]
            if expand.waitForExistence(timeout: 1.5) { expand.tap() }
            XCTAssertTrue(button.isHittable)
        }
        showTranslationButton()
        button.tap()
        let picker = app.buttons["translationLanguage"]
        XCTAssertTrue(picker.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["proInsert"].exists)
        picker.tap()
        visibleMenuItem("From ", in: app).tap()
        visibleMenuItem("မြန်မာ", in: app).tap()
        picker.tap()
        XCTAssertFalse(app.staticTexts["translationPreview"].exists)
        app.buttons["language.en"].tap()
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 12), app.debugDescription)
        let output = preview.label
        XCTAssertFalse(output.isEmpty)
        XCTAssertNotEqual(output, original)
        XCTAssertEqual(field.value as? String, original)
        XCTAssertTrue(app.buttons["workspaceListen"].isHittable)
        XCTAssertTrue(app.buttons["proCopy"].isHittable)
        XCTAssertTrue(app.buttons["workspaceUndo"].isEnabled)
        XCTAssertTrue((picker.value as? String)?.hasSuffix(" to English") == true)
        XCTAssertFalse(app.buttons["replaceTranslation"].exists)
        let apply = app.buttons["proInsert"]
        restoreOriginalDraft(in: app)
        XCTAssertEqual(app.staticTexts["proPreview"].label, original)
        XCTAssertFalse(app.buttons["proRefine"].isEnabled)
        XCTAssertEqual(field.value as? String, original)
        app.buttons["workspaceUndo"].tap()
        XCTAssertEqual(preview.label, output)
        XCTAssertTrue((picker.value as? String)?.hasSuffix(" to English") == true)
        apply.tap()
        let undo = app.buttons["speechPreview"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(field.value as? String, output)
        XCTAssertEqual(undo.label, "Undo")
        XCTAssertFalse(app.buttons["အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"].exists)
        undo.tap()
        XCTAssertEqual(field.value as? String, original)

        // Undo restores the tools even when the original draft can produce suggestions.
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["expandToolbar"].waitForExistence(timeout: 0.6))

        // The shortcut translates immediately but waits for the same explicit checkmark.
        let direct = app.buttons["toolbarTranslateNow"]
        let customize = !direct.exists
        if customize {
            button.press(forDuration: 0.8)
            app.buttons["toolbarChoice.translateNow"].tap()
            app.buttons["Close toolbar editor"].tap()
        }
        direct.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        XCTAssertEqual(preview.label, output)
        XCTAssertEqual(field.value as? String, original)
        apply.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 12))
        XCTAssertEqual(field.value as? String, output)
        undo.tap()
        XCTAssertEqual(field.value as? String, original)
        if customize {
            if app.buttons["expandToolbar"].waitForExistence(timeout: 1.5) { app.buttons["expandToolbar"].tap() }
            direct.press(forDuration: 0.8)
            app.buttons["toolbarChoice.translate"].tap()
            app.buttons["Close toolbar editor"].tap()
        }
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
        translateDraft(in: app)
        let setup = app.buttons["requestTranslationSetup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["workspaceMode"].label, "Offline Mode")
        XCTAssertEqual(app.staticTexts["proPreview"].label, "က")
        app.buttons["workspaceBack"].tap()
        XCTAssertTrue(app.buttons["workspaceTranslate"].isEnabled)
        app.buttons["workspaceTranslate"].tap()
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["replaceTranslation"].exists)
        setup.tap()
        XCTAssertTrue(app.buttons["downloadTranslationModel"].waitForExistence(timeout: 5))
    }

    #if targetEnvironment(simulator)
    func testKeyboardTranslationAfterUpgrade() throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_PREFERENCES_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator preferences App Group path.")
        }
        continueAfterFailure = false
        let file = URL(fileURLWithPath: group).appendingPathComponent("keyboard-preferences.json")
        let saved = try? Data(contentsOf: file)
        addTeardownBlock {
            if let saved { try saved.write(to: file, options: .atomic) }
            else { try? FileManager.default.removeItem(at: file) }
        }
        // Simulate an upgrade from a version that allowed hiding translation.
        try Data(#"{"showTranslationInKeyboard":false}"#.utf8).write(to: file, options: .atomic)

        let app = XCUIApplication()
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        app.launch()
        app.textViews["practice"].tap()
        selectKeyboard("Burmese", in: app)
        let translate = app.buttons["toolbarTranslate"]
        XCTAssertTrue(translate.isHittable)
        menuChoice("Language Tools", in: app).tap()
        XCTAssertTrue(app.buttons["workspaceListen"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["workspaceTranslate"].exists)
        XCTAssertFalse(app.buttons["proInsert"].exists)
        app.buttons["cancelTranslation"].tap()
        app.buttons["key.က"].tap()
        XCTAssertEqual(app.textViews["practice"].value as? String, "က")
    }
    #endif

    func testTranslationModelInstall() throws {
        guard ProcessInfo.processInfo.environment["MBOARD_TEST_TRANSLATION_INSTALL"] == "1" else {
            throw XCTSkip("Requires a disposable simulator without an installed translation model")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-lastMBoardTab", "keyboard"]
        func openSetup() {
            app.launch()
            openOfflineTool("openTranslation", in: app)
            XCTAssertTrue(app.staticTexts["Burmese ↔ English"].waitForExistence(timeout: 5))
        }
        openSetup()
        let download = app.buttons["downloadTranslationModel"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertTrue(["Download Model (266 MB)", "Resume Download"].contains(download.label))
        download.tap()
        XCTAssertTrue(app.buttons["Remove Model"].waitForExistence(timeout: 600))
        XCTAssertFalse(download.exists)
        app.terminate()
        openSetup()
        XCTAssertTrue(app.buttons["Remove Model"].waitForExistence(timeout: 5))
        XCTAssertFalse(download.exists)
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
        field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 18, dy: 24)).doubleTap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                   object: app.buttons["replaceTranslation"])
        await fulfillment(of: [dismissed], timeout: 3)
        XCTAssertEqual(field.value as? String, original)
        try await preview()
        app.buttons["replaceTranslation"].tap()
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "blue")
        undo.tap()
        XCTAssertEqual(field.value as? String, original)
        XCTAssertFalse(undo.exists)
        let longResult = String(repeating: "A longer translation wraps onto several lines. ", count: 18) + "Last sentence."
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

    func testRawangToneEntryAndDeletion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        selectKeyboard("English", in: app)
        let a = app.buttons.matching(NSPredicate(format: "identifier =[c] %@", "key.a")).firstMatch
        a.tap()
        let prefix = field.value as? String ?? ""
        let o = app.buttons["key.o"]
        let v = app.buttons["key.v"]
        v.press(forDuration: 1.2)
        o.press(forDuration: 1.2)
        XCTAssertEqual(field.value as? String, prefix + "v̀ö")
        app.buttons["Delete"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, prefix)
        // Both additions sit at the left edge of the expanded strip on a phone.
        let start = o.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let left = app.coordinate(withNormalizedOffset: .zero)
        for x: CGFloat in [24, 74] {
            let target = left.withOffset(CGVector(dx: x, dy: start.screenPoint.y))
            start.press(forDuration: 1.2, thenDragTo: target)
        }
        XCTAssertEqual(field.value as? String, prefix + "ø̀ǿ")
        // The middle of the O strip is the new macron, with the Rawang targets unchanged.
        let middle = left.withOffset(CGVector(dx: app.frame.width / 2, dy: start.screenPoint.y))
        start.press(forDuration: 1.2, thenDragTo: middle)
        XCTAssertEqual(field.value as? String, prefix + "ø̀ǿō")
    }

    func testBurmeseAndEnglishInTextView() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let field = app.textViews["practice"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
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
        openEmoji(in: app)
        app.buttons["emoji.search.query"].tap()
        XCTAssertTrue(cKey.waitForExistence(timeout: 3))
        for letter in ["c", "a", "t"] {
            tapKey(letter)
        }
        XCTAssertEqual(field.value as? String, mixedText)
        let cat = app.descendants(matching: .any)["emoji.item.🐱"].firstMatch
        XCTAssertTrue(cat.waitForExistence(timeout: 3))
        XCTAssertTrue(cat.isHittable, "Emoji results should be visible above the search keys.")
        cat.tap()
        XCTAssertEqual(field.value as? String, mixedText + "🐱")
        XCTAssertTrue(app.buttons["Switch to Burmese"].isHittable)
        cKey.tap()
        XCTAssertEqual((field.value as? String)?.lowercased(), mixedText.lowercased() + "🐱c")
        app.buttons["Delete"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(field.value as? String, mixedText)

        // The practice table owns the dismissal gesture. Its navigation bar is a sibling.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: -10)).tap()
        XCTAssertTrue(cKey.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, mixedText)
    }
}

extension TypingTests {
    func testSavedBYOKReasoningKeepsZDR() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard", "-TestBYOKSetup", "-TestBYOKSaved", "-TestBYOKZDR"]
        app.launch()
        XCTAssertTrue(app.buttons["openPro"].waitForExistence(timeout: 10))
        app.buttons["openPro"].tap()
        app.buttons["openBYOK"].tap()
        let reasoning = app.switches["byokReasoning"].firstMatch
        XCTAssertTrue(reasoning.waitForExistence(timeout: 4))
        reasoning.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        app.buttons["closeBYOK"].tap()
        XCTAssertTrue(reasoning.waitForNonExistence(timeout: 4))
        app.buttons["openBYOK"].tap()
        XCTAssertTrue(reasoning.waitForExistence(timeout: 4))
        XCTAssertEqual(reasoning.value as? String, "1")

        let current = app.buttons["chooseText Model"]
        let warning = app.staticTexts["byokPolicyMessage"]
        let voice = app.buttons["chooseVoice Model"]
        voice.tap()
        app.buttons["model.openai/whisper-1"].tap()
        XCTAssertTrue(voice.waitForExistence(timeout: 4))
        XCTAssertTrue(voice.label.contains("Whisper"))
        for decision in ["Cancel", "Save Changes"] {
            XCTAssertTrue(current.label.contains("DeepSeek"))
            current.tap()
            let choice = app.buttons["model.openai/gpt-6.3-astra"]
            XCTAssertTrue(choice.waitForExistence(timeout: 4))
            choice.tap()
            XCTAssertTrue(warning.waitForExistence(timeout: 4))
            app.buttons[decision].tap()
            XCTAssertTrue(warning.waitForNonExistence(timeout: 4))
            XCTAssertTrue(current.waitForExistence(timeout: 4))
        }
        XCTAssertTrue(current.label.contains("GPT 6.3"))
        XCTAssertEqual(reasoning.value as? String, "1")
    }

    func testSavedBYOKModels() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard", "-TestBYOKSetup", "-TestBYOKSaved"]
        app.launch()
        XCTAssertTrue(app.buttons["openPro"].waitForExistence(timeout: 10))
        app.buttons["openPro"].tap()
        app.buttons["openBYOK"].tap()
        let current = app.buttons["chooseText Model"]
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        let reasoning = app.switches["byokReasoning"].firstMatch
        XCTAssertTrue(reasoning.waitForExistence(timeout: 4))
        XCTAssertEqual(reasoning.value as? String, "0")
        reasoning.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(reasoning.value as? String, "1")
        XCTAssertFalse(app.buttons["testConnection"].exists)
        XCTAssertTrue(app.switches["useBYOK"].exists)
        current.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("GPT 6.3")
        let choice = app.buttons["model.openai/gpt-6.3-astra"]
        XCTAssertTrue(choice.waitForExistence(timeout: 3))
        choice.tap()
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        app.buttons["closeBYOK"].tap()
        XCTAssertTrue(current.waitForNonExistence(timeout: 4))
        app.buttons["openBYOK"].tap()
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        XCTAssertTrue(current.label.contains("GPT 6.3"))
        XCTAssertTrue(reasoning.waitForExistence(timeout: 4))
        XCTAssertEqual(reasoning.value as? String, "1")
        XCTAssertEqual(app.switches["useBYOK"].value as? String, "0")

        #if DEBUG && targetEnvironment(simulator)
        // -TestBYOKSetup uses an in-memory profile on the debug simulator.
        if !app.buttons["deleteBYOK"].exists || !app.buttons["deleteBYOK"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["deleteBYOK"].waitForExistence(timeout: 3))
        app.buttons["deleteBYOK"].tap()
        let action = NSPredicate(format: "label == 'Delete Key' AND identifier != 'deleteBYOK'")
        let confirm = app.buttons.matching(action).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        XCTAssertTrue(current.waitForNonExistence(timeout: 4))
        app.buttons["openBYOK"].tap()
        XCTAssertTrue(app.secureTextFields["personalKey"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["deleteBYOK"].exists)
        XCTAssertFalse(app.switches["useBYOK"].exists)
        XCTAssertTrue(app.buttons["testConnection"].exists)
        XCTAssertFalse(app.buttons["testConnection"].isEnabled)
        #endif
    }

    func testProWritingPreferences() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        let pro = app.buttons["openPro"].firstMatch
        XCTAssertTrue(pro.waitForExistence(timeout: 10))
        pro.tap()
        let open = app.buttons["openWritingPreferences"]
        let reply = app.descendants(matching: .any)["writing.reply"].firstMatch
        let refine = app.descendants(matching: .any)["writing.refine"].firstMatch
        let translate = app.descendants(matching: .any)["writing.translate"].firstMatch
        let save = app.buttons["saveWritingPreference"]
        let reset = app.buttons["Reset All Preferences"]
        func show() {
            if !open.isHittable { app.swipeUp() }
            open.tap()
            XCTAssertTrue(reply.waitForExistence(timeout: 5))
        }
        show()
        try XCTSkipIf(reset.exists, "Use a simulator without existing writing preferences.")
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(refine.exists && translate.exists)
        reply.tap()
        let instructions = "သင်္ကြန်ပွဲတော်\nသင်္ကြန်ပွဲတော်"
        reply.typeText(instructions)
        XCTAssertTrue(app.staticTexts["9 / 300"].waitForExistence(timeout: 3))
        if !translate.isHittable { app.swipeUp() }
        translate.tap()
        translate.typeText("Conversational")
        XCTAssertFalse(app.staticTexts["9 / 300"].exists)
        save.tap()
        XCTAssertTrue(reply.waitForNonExistence(timeout: 4))
        show()
        XCTAssertFalse(save.isEnabled)
        XCTAssertEqual(reply.value as? String, instructions)
        XCTAssertEqual(translate.value as? String, "Conversational")
        if !reset.isHittable { app.swipeUp() }
        reset.tap()
        app.buttons["Reset All"].tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 4))
        XCTAssertFalse(save.isEnabled)
    }

    func testProSetup() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard", "-pro.enrolled", "NO", "-TestBYOKSetup"]
        app.launch()
        let pro = app.buttons["openPro"].firstMatch
        XCTAssertTrue(pro.waitForExistence(timeout: 10))
        pro.tap()
        let toggle = app.switches["togglePro"].firstMatch
        let code = app.textFields["proCode"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(code.exists)
        app.buttons["openBYOK"].tap()
        let personalKey = app.secureTextFields["personalKey"]
        XCTAssertTrue(personalKey.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["testConnection"].isEnabled)
        XCTAssertFalse(app.switches["useBYOK"].exists)
        XCTAssertFalse(app.buttons["deleteBYOK"].exists)
        personalKey.tap()
        personalKey.typeText("sample")
        app.buttons["testConnection"].tap()
        XCTAssertTrue(app.switches["useBYOK"].waitForExistence(timeout: 4))
        let textModel = app.buttons["chooseText Model"]
        textModel.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("29")
        app.buttons["model.Text-29"].firstMatch.tap()
        XCTAssertTrue(textModel.waitForExistence(timeout: 4))
        XCTAssertFalse(app.switches["byokReasoning"].exists)
        XCTAssertFalse(app.buttons["deleteBYOK"].exists)
        personalKey.tap()
        personalKey.typeText("x")
        XCTAssertTrue(app.switches["useBYOK"].waitForNonExistence(timeout: 3))
        app.buttons["testConnection"].tap()
        XCTAssertTrue(app.staticTexts["byokMessage"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.switches["useBYOK"].exists)
        app.buttons["byokProvider"].tap()
        app.buttons["Google Gemini"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["byokMessage"].waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.buttons["testConnection"].isEnabled)
        XCTAssertFalse(app.buttons["testCompatibleText"].exists)
        app.buttons["byokProvider"].tap()
        app.buttons["OpenAI Compatible"].firstMatch.tap()
        let base = app.descendants(matching: .any)["compatibleURL"].firstMatch
        XCTAssertTrue(base.waitForExistence(timeout: 4))
        base.tap()
        base.typeText("https://example.invalid/v1")
        personalKey.tap()
        personalKey.typeText("sample")
        app.buttons["testConnection"].tap()
        XCTAssertTrue(app.buttons["chooseVoice Model"].waitForExistence(timeout: 5))
        // A wrapped notice can leave only the first test row visible in the lazy form.
        let testText = app.buttons["testCompatibleText"]
        if !testText.exists || !testText.isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["testCompatibleVoice"].waitForExistence(timeout: 5))
        XCTAssertTrue(testText.waitForExistence(timeout: 5))
        if !app.switches["useBYOK"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.switches["useBYOK"].isEnabled)
        app.swipeDown()
        let manual = app.switches["manualModels"].firstMatch
        if !manual.isHittable { app.swipeDown() }
        manual.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let writingID = app.descendants(matching: .any)["Text Model ID"].firstMatch
        XCTAssertTrue(writingID.waitForExistence(timeout: 4))
        writingID.tap()
        writingID.typeText("chat-" + UUID().uuidString.prefix(8))
        let use = app.switches["useBYOK"].firstMatch
        for _ in 0..<3 where !use.exists || !use.isHittable { app.swipeUp() }
        XCTAssertTrue(use.waitForExistence(timeout: 3))
        XCTAssertFalse(use.isEnabled)
        testText.tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: use)], timeout: 5) == .completed)
        for _ in 0..<3 where !base.exists || !base.isHittable { app.swipeDown() }
        base.tap()
        base.typeText("x")
        XCTAssertTrue(writingID.waitForNonExistence(timeout: 3))
        XCTAssertTrue(testText.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["testConnection"].isEnabled)
        app.buttons["closeBYOK"].tap()
        XCTAssertTrue(personalKey.waitForNonExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "0")
        if !app.buttons["openProGuide"].isHittable { app.swipeUp() }
        app.buttons["openProGuide"].tap()
        let modes = app.buttons["openModesGuide"]
        if !modes.isHittable { app.swipeUp() }
        modes.tap()
        XCTAssertTrue(app.navigationBars["Offline & Pro"].waitForExistence(timeout: 4))
        app.buttons["closeModesGuide"].tap()
        app.buttons["closeProGuide"].tap()
    }

    func testProVerificationRecovery() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for failure in ["-TestProofFailure", "-TestAppleUnavailable"] {
            app.launchArguments = ["-lastMBoardTab", "keyboard", "-pro.enrolled", "NO", "-TestNoMail", failure,
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
            app.launch()
            let pro = app.buttons["openPro"].firstMatch
            XCTAssertTrue(pro.waitForExistence(timeout: 10))
            pro.tap()
            let toggle = app.switches["togglePro"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            let control = toggle.switches.firstMatch
            if control.exists { control.tap() }
            else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap() }
            let enable = app.buttons["enablePro"].firstMatch
            let code = app.textFields["proCode"].firstMatch
            XCTAssertTrue(enable.waitForExistence(timeout: 5))
            enable.tap()
            if failure == "-TestAppleUnavailable" {
                let useCode = app.buttons["useInviteCode"]
                XCTAssertTrue(useCode.waitForExistence(timeout: 5))
                XCTAssertTrue(enable.isEnabled)
                XCTAssertFalse(code.exists)
                enable.tap()
                XCTAssertTrue(useCode.waitForExistence(timeout: 5))
                useCode.tap()
            }
            XCTAssertTrue(code.waitForExistence(timeout: 5))
            XCTAssertFalse(enable.isEnabled)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5) || app.buttons["MBoard Menu"].exists)
            let request = app.buttons["requestInviteCode"]
            XCTAssertTrue(request.waitForExistence(timeout: 4))
            XCTAssertTrue(app.buttons["proFallbackBYOK"].exists)
            request.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.buttons["Copy Email"].waitForExistence(timeout: 4))
            alert.buttons["Cancel"].tap()
            app.buttons["cancelPro"].tap()
            XCTAssertTrue(code.waitForNonExistence(timeout: 4))
            XCTAssertEqual(toggle.value as? String, "0")
        }
    }

    func testProInviteFallback() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard", "-pro.enrolled", "NO", "-TestBYOKSetup", "-TestInviteOnly"]
        app.launch()
        let pro = app.buttons["openPro"].firstMatch
        XCTAssertTrue(pro.waitForExistence(timeout: 10))
        pro.tap()
        let toggle = app.switches["togglePro"].firstMatch
        let code = app.textFields["proCode"].firstMatch
        let enable = app.buttons["enablePro"].firstMatch
        let cancel = app.buttons["cancelPro"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(code.exists)
        let personalKey = app.secureTextFields["personalKey"]
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        XCTAssertFalse(code.exists)
        XCTAssertTrue(enable.isEnabled)
        enable.tap()
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["requestInviteCode"].exists)
        XCTAssertFalse(enable.isEnabled)
        // The extension can expose its controls without a system keyboard container.
        func waitForKeyboard(visible: Bool) {
            let state = NSPredicate { _, _ in
                (app.keyboards.firstMatch.exists || app.buttons["MBoard Menu"].exists) == visible
            }
            wait(for: [XCTNSPredicateExpectation(predicate: state, object: app)], timeout: 8)
        }
        waitForKeyboard(visible: true)
        code.typeText("SAMPLE")
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: enable)
        waitForExpectations(timeout: 5)
        app.staticTexts["proInvitationTitle"].firstMatch.tap()
        waitForKeyboard(visible: false)
        code.tap()
        waitForKeyboard(visible: true)
        code.swipeUp()
        waitForKeyboard(visible: false)
        cancel.tap()
        XCTAssertTrue(code.waitForNonExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(enable.waitForExistence(timeout: 4))
        XCTAssertFalse(code.exists)
        enable.tap()
        XCTAssertTrue(code.waitForExistence(timeout: 4))
        XCTAssertFalse(enable.isEnabled, "Discard the invitation when the sheet closes.")
        code.swipeUp()
        waitForKeyboard(visible: false)
        app.buttons["proFallbackBYOK"].tap()
        XCTAssertTrue(personalKey.waitForExistence(timeout: 4))
        app.buttons["closeBYOK"].tap()
        XCTAssertTrue(personalKey.waitForNonExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "0")

        // A registered, disabled installation starts on the same switch.
        app.launchArguments = ["-lastMBoardTab", "keyboard", "-pro.enrolled", "YES"]
        app.launch()
        XCTAssertTrue(pro.waitForExistence(timeout: 10))
        pro.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(code.exists)
    }
}
