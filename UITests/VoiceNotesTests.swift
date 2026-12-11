import CryptoKit
import XCTest

final class VoiceNotesTests: XCTestCase {
    func testSharedInformationAndContextualNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        let keyboard = app.mboardTab("MBoard")
        XCTAssertLessThan(keyboard.frame.midX, app.mboardTab("MSpeech").frame.midX)
        XCTAssertTrue(keyboard.isSelected)
        for (title, settings) in [("MBoard", "openKeyboardPreferences"), ("MSpeech", "voiceNotesSettings")] {
            app.mboardTab(title).tap()
            let bar = app.navigationBars.firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            XCTAssertFalse(bar.buttons["appInformation"].exists)
            let header = bar.descendants(matching: .any)["mboardHeader"].firstMatch
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            XCTAssertEqual(header.label, title == "MSpeech" ? "MSpeech Lite" : title)
            XCTAssertGreaterThan(header.frame.width, 100, "The section name must remain visible beside the logo.")
            XCTAssertLessThan(header.frame.midX, bar.frame.midX)
            XCTAssertLessThan(header.frame.maxX, bar.buttons[settings].frame.minX)
            let toolbar = XCTAttachment(screenshot: bar.screenshot())
            toolbar.name = title + " toolbar"
            toolbar.lifetime = .keepAlways
            add(toolbar)
            XCTAssertGreaterThan(bar.buttons[settings].frame.midX, bar.frame.midX)
            if title == "MBoard" {
                let table = app.tables.firstMatch
                let info = table.cells["appInformation"]
                for _ in 0..<5 where !info.isHittable { table.swipeUp() }
                XCTAssertGreaterThan(info.frame.midY, table.cells["openThemes"].frame.midY)
                let links = XCTAttachment(screenshot: app.screenshot())
                links.name = "Themes and Help"
                links.lifetime = .keepAlways
                add(links)
                info.tap()
            } else {
                bar.buttons[settings].tap()
                app.buttons["appInformation"].tap()
            }
            XCTAssertTrue(app.navigationBars["Help & Info"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["appVersion"].exists)
            XCTAssertTrue(app.buttons["toolbarTranslationGuide"].exists)
            let dictation = app.buttons["backTapGuide"]
            let translation = app.buttons["backTapTranslationGuide"]
            if #available(iOS 18, *), UIDevice.current.userInterfaceIdiom == .phone {
                XCTAssertEqual(dictation.label, "Back Tap အသုံးပြု၍ အသံဖြင့်စာရေးနည်း")
                XCTAssertEqual(translation.label, "Back Tap နှင့် ဘာသာပြန်စနစ်အသုံးပြုနည်း")
                if title == "MBoard" {
                    for (guide, shortcut, gesture, setup, usage) in [
                        (dictation, "Dictate with MBoard", "Double Tap", "MSpeech နှင့် ပူးတွဲအသုံးပြုရန်", "နှစ်ချက်တို့ပါ"),
                        (translation, "Translate with MBoard", "Triple Tap", "ဘာသာပြန်ရန် ပြင်ဆင်ပါ", "သုံးချက်တို့ပါ")
                    ] {
                        guide.tap()
                        let guideBar = app.navigationBars[shortcut]
                        XCTAssertTrue(guideBar.waitForExistence(timeout: 5))
                        XCTAssertTrue(app.descendants(matching: .any)["getMSpeech"].firstMatch.exists)
                        XCTAssertTrue(app.staticTexts[setup].isHittable)
                        let shot = XCTAttachment(screenshot: app.screenshot())
                        shot.name = shortcut + " setup"
                        shot.lifetime = .keepAlways
                        add(shot)
                        let path = NSPredicate(format: "label BEGINSWITH %@", "Shortcuts App → + → MSpeech → \(shortcut)")
                        let setting = NSPredicate(format: "label CONTAINS %@", "Back Tap → \(gesture) တွင် \(shortcut)")
                        let assignment = app.staticTexts.matching(setting).firstMatch
                        for _ in 0..<3 where !assignment.isHittable { app.swipeUp() }
                        XCTAssertTrue(app.staticTexts.matching(path).firstMatch.exists)
                        XCTAssertTrue(assignment.isHittable)
                        let instruction = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", usage)).firstMatch
                        for _ in 0..<3 where !instruction.isHittable { app.swipeUp() }
                        XCTAssertTrue(instruction.isHittable)
                        if gesture == "Triple Tap" {
                            XCTAssertTrue(instruction.label.contains("အစားထိုးပါ"))
                            XCTAssertTrue(instruction.label.contains("Undo"))
                        } else {
                            XCTAssertTrue(instruction.label.contains("နားထောင်နေသည်"))
                            XCTAssertFalse(app.staticTexts["ဘာသာပြန်ချက်ကို စစ်ဆေးပါ"].exists)
                        }
                        let result = XCTAttachment(screenshot: app.screenshot())
                        result.name = shortcut + " instructions"
                        result.lifetime = .keepAlways
                        add(result)
                        guideBar.buttons.firstMatch.tap()
                    }
                }
            } else {
                XCTAssertFalse(dictation.exists)
                XCTAssertFalse(translation.exists)
            }
            XCTAssertTrue(app.buttons["openTypingTips"].exists)
            if title == "MSpeech" {
                let guides = XCTAttachment(screenshot: app.screenshot())
                guides.name = "Shared Info guides"
                guides.lifetime = .keepAlways
                add(guides)
                app.buttons["openTypingTips"].tap()
                XCTAssertTrue(app.tables["typingTips"].waitForExistence(timeout: 5))
                app.navigationBars["Typing Tips"].buttons.firstMatch.tap()
            }
            let credits = app.buttons["credits"]
            for _ in 0..<4 where !credits.isHittable { app.swipeUp() }
            XCTAssertTrue(credits.isHittable)
            app.buttons["closeInformation"].tap()
            XCTAssertTrue(header.waitForExistence(timeout: 5))
        }
        app.mboardTab("MBoard").tap()
        app.buttons["openKeyboardPreferences"].tap()
        let preferences = app.navigationBars["Keyboard Preferences"]
        XCTAssertTrue(preferences.waitForExistence(timeout: 5))
        XCTAssertFalse(preferences.buttons["BackButton"].exists)
        let sheet = XCTAttachment(screenshot: app.screenshot())
        sheet.name = "Keyboard Preferences sheet"
        sheet.lifetime = .keepAlways
        add(sheet)
        preferences.buttons["closeKeyboardPreferences"].tap()
        XCTAssertTrue(app.textViews["practice"].waitForExistence(timeout: 5))
    }

    func testMenuExplainsMSpeechLite() {
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        app.launch()
        let menu = app.buttons["voiceNotesSettings"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertEqual(menu.label, "MSpeech Lite Settings")
        menu.tap()
        XCTAssertFalse(app.buttons["speechModels"].exists)
        XCTAssertTrue(app.buttons["clearHistory"].exists)
        XCTAssertTrue(app.buttons["appInformation"].exists)
        app.buttons["aboutMSpeech"].tap()
        XCTAssertTrue(app.navigationBars["About MSpeech"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["aboutMSpeechText"].label.contains("ပိုမိုပြည့်စုံသည့်"))
        XCTAssertTrue(app.descendants(matching: .any)["getMSpeech"].firstMatch.isHittable)
        app.buttons["closeAboutMSpeech"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
    }

    func testBundledLicenseOpens() {
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        app.launch()
        app.buttons["voiceNotesSettings"].tap()
        app.buttons["appInformation"].tap()
        let credits = app.buttons["credits"]
        for _ in 0..<4 where !credits.isHittable { app.swipeUp() }
        XCTAssertTrue(credits.isHittable)
        credits.tap()
        XCTAssertTrue(app.staticTexts["modelConversion"].waitForExistence(timeout: 5))
        app.buttons["MSpeech · MIT License"].tap()
        let document = app.textViews["document-MSpeech-LICENSE"]
        XCTAssertTrue(document.waitForExistence(timeout: 5))
        XCTAssertTrue((document.value as? String)?.contains("Permission is hereby granted") == true)
    }

    #if DEBUG && targetEnvironment(simulator)
    private func noteApp(_ entry: [String: Any], modelAvailable: Bool = false, failFirstSave: Bool = false) throws -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = String(decoding:
            try JSONSerialization.data(withJSONObject: [entry]), as: UTF8.self)
        if !modelAvailable { app.launchEnvironment["MBOARD_TEST_NOTE_NO_MODEL"] = "1" }
        if failFirstSave { app.launchEnvironment["MBOARD_TEST_TRANSLATION_WRITE_FAILURE"] = "1" }
        app.launch()
        return app
    }

    private func requireNoteModel() throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"],
              TranslationModel(root: URL(fileURLWithPath: group)
                .appendingPathComponent("Library/Application Support/Translation/English")).installed else {
            throw XCTSkip("Requires a simulator with the shared English model installed.")
        }
    }

    func testTranslateFromExpandedNote() throws {
        try requireNoteModel()
        let source = Array(repeating: "ဒီနေ့ ရုံးမသွားဘူး။", count: 6).joined(separator: "\n")
        let expected = Array(repeating: "I won't go to work today.", count: 6).joined(separator: "\n")
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": source], modelAvailable: true)
        let expand = app.buttons["expandTranscript"]
        XCTAssertTrue(expand.waitForExistence(timeout: 6))
        expand.tap()
        app.buttons["toggleFullTranslation"].tap()
        let translated = app.staticTexts["fullTranslation"]
        XCTAssertTrue(translated.waitForExistence(timeout: 20))
        XCTAssertEqual(translated.label, expected)
        app.buttons["closeTranscript"].tap()
        XCTAssertTrue(app.staticTexts["translationResult"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons["toggleTranslation"].label, "Hide English translation")
    }

    func testUnsavedTranslationCanBeCopiedAndRetriedInReader() throws {
        try requireNoteModel()
        let source = Array(repeating: "ဒီနေ့ ရုံးမသွားဘူး။", count: 6).joined(separator: "\n")
        let expected = Array(repeating: "I won't go to work today.", count: 6).joined(separator: "\n")
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": source],
                              modelAvailable: true, failFirstSave: true)
        app.buttons["toggleTranslation"].tap()
        let retry = app.buttons["retrySaveTranslation"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        app.buttons["expandTranscript"].tap()
        XCTAssertTrue(app.staticTexts["fullTranslation"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["fullTranslation"].label, expected)
        app.buttons["copyFullTranslation"].tap()
        XCTAssertEqual(app.buttons["copyFullTranslation"].label, "Copied")
        let readerRetry = app.buttons["retrySaveFullTranslation"]
        readerRetry.tap()
        XCTAssertTrue(readerRetry.waitForNonExistence(timeout: 3))
        app.buttons["closeTranscript"].tap()
        XCTAssertEqual(app.staticTexts["translationResult"].label, expected)
        XCTAssertFalse(retry.exists)
    }

    func testSavedNoteTranslationAndModelRemoval() throws {
        try requireNoteModel()
        let source = "ဒီနေ့ ရုံးမသွားဘူး။\n\nကိုအောင်ကို ဖုန်းဆက်ပေးပါလား။"
        let expected = "I won't go to work today.\n\nPlease call Ko Aung."
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": "Original",
                               "alternatives": [["model": ["repositoryID": "example/old"], "text": source]]],
                              modelAvailable: true)
        let toggle = app.buttons["toggleTranslation"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        toggle.tap()
        let result = app.staticTexts["translationResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 20))
        XCTAssertEqual(result.label, expected)
        XCTAssertEqual(app.staticTexts["transcript"].label, source)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Translated MSpeech Lite note"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["copyTranslation"].tap()
        XCTAssertEqual(app.buttons["copyTranslation"].label, "Copied")
        toggle.tap()
        XCTAssertTrue(result.waitForNonExistence(timeout: 3))

        app.terminate()
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = "reload"
        app.launchEnvironment["MBOARD_TEST_NOTE_NO_MODEL"] = "1"
        app.launch()
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        toggle.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 3))
        XCTAssertEqual(result.label, expected)
        app.buttons["transcriptActions"].tap()
        app.buttons["Freococo"].tap()
        XCTAssertTrue(app.buttons["downloadTranslationModel"].waitForExistence(timeout: 3))
        XCTAssertFalse(result.exists)
        XCTAssertEqual(app.staticTexts["transcript"].label, "Original")
        app.buttons["transcriptActions"].tap()
        app.buttons["old"].tap()
        XCTAssertEqual(result.label, expected)
    }

    func testCancelledNotePackWaitsForRetry() throws {
        guard #available(iOS 18, *) else { throw XCTSkip("Apple Translation requires iOS 18") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes", "-notes.translation.lastSuccessfulTarget", "ja"]
        app.launchEnvironment["MSPEECH_UI_TEST_CANCEL_PACK"] = "1"
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = """
        [{"id":"\(UUID())","created":90000,"text":"မင်္ဂလာပါ","translations":{"en/aQH2BtbShUjHvywLvCsLC9Z/i+QmU9PP8y2irIy6PAs=":"Hello"}}]
        """
        app.launch()
        let toggle = app.buttons["toggleTranslation"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        toggle.tap()
        let retry = app.buttons["retryTranslation"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ဘာသာပြန်ခြင်း ဆက်မလုပ်ခဲ့ပါ"].exists)
        toggle.tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout: 3))
        toggle.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["translationResult"].exists)
        retry.tap()
        let result = app.staticTexts["translationResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 4))
        XCTAssertEqual(result.label, "こんにちは")
        XCTAssertEqual(app.staticTexts["transcript"].label, "မင်္ဂလာပါ")
    }

    func testTranslationOnlyOverflowAndCachedLanguagesInReader() throws {
        let source = "မင်္ဂလာပါ။"
        let digest = Data(SHA256.hash(data: Data(source.utf8))).base64EncodedString()
        let english = (1...9).map { "Line \($0)" }.joined(separator: "\n")
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": source,
                               "translations": ["en/\(digest)": english, "ja/\(digest)": "こんにちは。"]])
        let toggle = app.buttons["toggleTranslation"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["expandTranscript"].exists)
        toggle.tap()
        let expand = app.buttons["expandTranscript"]
        XCTAssertTrue(expand.waitForExistence(timeout: 4))
        expand.tap()
        let full = app.staticTexts["fullTranslation"]
        XCTAssertTrue(full.waitForExistence(timeout: 4))
        XCTAssertEqual(full.label, english)
        XCTAssertEqual(app.staticTexts["fullTranscript"].label, source)
        app.buttons["copyFullTranslation"].tap()
        XCTAssertEqual(app.buttons["copyFullTranslation"].label, "Copied")
        app.buttons["toggleFullTranslation"].tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: 3))
        app.buttons["toggleFullTranslation"].tap()
        XCTAssertTrue(full.waitForExistence(timeout: 3))
        if #available(iOS 18, *) {
            app.buttons["fullTranslationLanguage"].tap()
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Japanese'")).firstMatch.tap()
            XCTAssertEqual(full.label, "こんにちは。")
        }
        app.buttons["closeTranscript"].tap()
        if #available(iOS 18, *) {
            XCTAssertTrue(expand.waitForNonExistence(timeout: 3))
            XCTAssertEqual(app.staticTexts["translationResult"].label, "こんにちは。")
            toggle.tap()
            toggle.tap()
            XCTAssertEqual(app.staticTexts["translationResult"].label, "こんにちは。")
        }
    }

    func testPreviousTranscriptChoiceRemainsReadable() {
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = """
        [{"id":"\(UUID())","created":1,"text":"Original","alternatives":[{"model":{"repositoryID":"example/old"},"text":"Saved choice"}],"selectedModel":{"repositoryID":"example/old"}}]
        """
        app.launch()
        let transcript = app.staticTexts["transcript"].firstMatch
        XCTAssertTrue(transcript.waitForExistence(timeout: 5))
        XCTAssertEqual(transcript.label, "Saved choice")
        app.buttons["transcriptActions"].tap()
        app.buttons["Freococo"].tap()
        XCTAssertEqual(transcript.label, "Original")
    }

    func testLongSelectedVersionExpandsAndShortOriginalFits() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        let text = Array(repeating: "မင်္ဂလာပါ။ ဒီနေ့ ရာသီဥတု သာယာပါတယ်။", count: 12).joined(separator: " ")
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = """
        [{"id":"\(UUID())","created":1,"text":"Original","alternatives":[{"model":{"repositoryID":"example/old"},"text":"\(text)"}],"selectedModel":{"repositoryID":"example/old"}}]
        """
        app.launch()
        let expand = app.buttons["expandTranscript"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        let preview = app.staticTexts["transcript"]
        let height = preview.frame.height
        expand.tap()
        let full = app.staticTexts["fullTranscript"]
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertEqual(full.label, text)
        XCTAssertGreaterThan(full.frame.height, height)
        let reader = XCTAttachment(screenshot: app.screenshot())
        reader.name = "Full transcript"
        reader.lifetime = .keepAlways
        add(reader)
        let copy = app.buttons["copyFullTranscript"]
        XCTAssertLessThan(app.buttons["closeTranscript"].frame.maxX, copy.frame.minX)
        copy.tap()
        XCTAssertEqual(copy.label, "Copied")
        app.buttons["closeTranscript"].tap()
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        app.buttons["transcriptActions"].tap()
        app.buttons["Freococo"].tap()
        XCTAssertTrue(expand.waitForNonExistence(timeout: 5))
        XCTAssertEqual(preview.label, "Original")
    }

    // The debug simulator app stores this fixture in its own temporary directory.
    private func launchCalendarHistory(days: Int, largeText: Bool = false, liveDraft: String? = nil, recorderError: String? = nil) throws -> XCUIApplication {
        let calendar = Calendar(identifier: .gregorian)
        let newest = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 12)))
        var entries = [[String: Any]]()
        for offset in 0..<days {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -offset, to: newest))
            for row in 0..<(offset == 0 ? 1 : 8) {
                entries.append(["id": UUID().uuidString, "text": "မှတ်တမ်း \(offset) · \(row)",
                                "created": day.addingTimeInterval(Double(-row * 60)).timeIntervalSinceReferenceDate])
            }
        }
        let app = XCUIApplication()
        app.launchEnvironment["MBOARD_TEST_LIVE_DRAFT"] = liveDraft
        app.launchEnvironment["MBOARD_TEST_RECORDER_ERROR"] = recorderError
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = String(decoding: try JSONSerialization.data(withJSONObject: entries), as: UTF8.self)
        app.launchArguments = ["-lastMBoardTab", "notes"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        }
        app.launch()
        return app
    }

    func testBrandHeadersAfterScrolling() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 7)
        var keyboardHeader: CGRect?
        for tab in ["MBoard", "MSpeech"] {
            app.mboardTab(tab).tap()
            let bar = app.navigationBars.firstMatch
            let header = bar.descendants(matching: .any)["mboardHeader"].firstMatch
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            let initial = header.frame
            app.swipeUp()
            XCTAssertEqual(header.frame, initial)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "\(tab) scrolled header"
            shot.lifetime = .keepAlways
            add(shot)
            if let keyboardHeader {
                XCTAssertEqual(header.frame.minX, keyboardHeader.minX, accuracy: 1)
                XCTAssertEqual(header.frame.midY, keyboardHeader.midY, accuracy: 1)
                XCTAssertEqual(header.frame.height, keyboardHeader.height, accuracy: 1)
                XCTAssertLessThan(header.frame.maxX, bar.buttons["historyCalendar"].frame.minX)
            } else {
                keyboardHeader = initial
            }
        }
    }

    func testRecorderToastOverHistory() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 2, liveDraft: "စမ်းသပ်ချက်")
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        let original = record.frame
        record.tap()
        XCTAssertTrue(app.staticTexts["liveTranscript"].waitForExistence(timeout: 5))
        record.tap()
        let toast = app.staticTexts["recorderNotice"]
        XCTAssertTrue(toast.waitForExistence(timeout: 2))
        XCTAssertTrue(toast.label.contains("စကားသံ မကြားရပါ"))
        XCTAssertGreaterThan(toast.frame.minY, app.navigationBars.firstMatch.frame.maxY)
        XCTAssertLessThan(toast.frame.maxY, app.frame.midY)
        XCTAssertEqual(record.frame, original)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "No speech over history"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 6))
        XCTAssertEqual(record.frame, original)
    }

    func testRecorderPermissionToast() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 0, recorderError: "permission")
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        let original = record.frame
        record.tap()
        let settings = app.buttons["recorderSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        XCTAssertLessThan(settings.frame.maxY, original.minY)
        XCTAssertEqual(record.frame, original)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Microphone permission"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(settings.waitForNonExistence(timeout: 5))
        app.buttons["dismissRecorderNotice"].tap()
        XCTAssertTrue(settings.waitForNonExistence(timeout: 2))
        XCTAssertEqual(record.frame, original)
    }

    func testRecorderPermissionAtAccessibilitySizeOpensSettings() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 1, largeText: true, recorderError: "permission")
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        record.tap()
        let settings = app.buttons["recorderSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        XCTAssertTrue(settings.isHittable)
        XCTAssertTrue(app.buttons["dismissRecorderNotice"].isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Permission with large text"
        shot.lifetime = .keepAlways
        add(shot)
        settings.tap()
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 8))
        app.activate()
    }

    func testRecorderUnsavedNoteRecovery() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 1, recorderError: "unsaved")
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        record.tap()
        let retry = app.buttons["retrySaveTranscript"]
        XCTAssertTrue(retry.waitForExistence(timeout: 4))
        XCTAssertFalse(record.isEnabled)
        XCTAssertLessThan(retry.frame.maxY, record.frame.minY)
        retry.tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout: 3))
        XCTAssertTrue(record.isEnabled)
        XCTAssertEqual(app.staticTexts["transcript"].firstMatch.label, "မင်္ဂလာပါ။")
    }

    func testHistoryScrollsPastMicrophone() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 3)
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        let position = record.frame
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "01-floating-microphone"
        shot.lifetime = .keepAlways
        add(shot)

        let last = app.staticTexts["မှတ်တမ်း 2 · 7"]
        for _ in 0..<8 {
            if last.isHittable && last.frame.maxY < position.minY { break }
            app.swipeUp()
        }
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThan(last.frame.maxY, position.minY)
        XCTAssertEqual(record.frame, position)
        XCTAssertTrue(record.isHittable)
    }

    func testCircularRecordingControlAndLiveDraft() throws {
        continueAfterFailure = false
        let text = "မင်္ဂလာပါ။ ဒီနေ့ ရာသီဥတု သာယာပါတယ်။"
        let app = try launchCalendarHistory(days: 1, liveDraft: text)
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        let idle = record.frame
        XCTAssertEqual(idle.width, idle.height, accuracy: 1)
        XCTAssertEqual(record.label, "တို့ပြီး ပြောပါ")
        record.tap()
        let draft = app.staticTexts["liveTranscript"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.label, text)
        XCTAssertEqual(record.label, "အသံသွင်းခြင်း ရပ်ရန်")
        XCTAssertEqual(record.frame, idle)
        XCTAssertGreaterThanOrEqual(draft.frame.minY - app.navigationBars.firstMatch.frame.maxY, 20)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Live draft and waveform"
        shot.lifetime = .keepAlways
        add(shot)
        record.tap()
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
        XCTAssertEqual(record.label, "တို့ပြီး ပြောပါ")
    }

    func testSwitchingTabsStopsStandaloneRecording() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 1, liveDraft: "မင်္ဂလာပါ")
        let record = app.buttons["record"]
        record.tap()
        XCTAssertTrue(app.staticTexts["liveTranscript"].waitForExistence(timeout: 5))
        app.mboardTab("MBoard").tap()
        XCTAssertTrue(app.textViews["practice"].waitForExistence(timeout: 5))
        app.mboardTab("MSpeech").tap()
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertEqual(record.label, "တို့ပြီး ပြောပါ")
        XCTAssertFalse(app.staticTexts["liveTranscript"].exists)
        XCTAssertEqual(app.staticTexts.matching(identifier: "transcript").count, 1)
        app.mboardTab("MBoard").tap()
    }

    func testHistoryRecordingControlAndSupportEmail() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 7)
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        XCTAssertTrue(record.isHittable)
        XCTAssertGreaterThanOrEqual(record.frame.height, 44)
        XCTAssertEqual(record.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 2)
        let tab = app.mboardTab("MSpeech")
        if tab.exists && tab.frame.midY > record.frame.midY {
            XCTAssertGreaterThanOrEqual(tab.frame.minY - record.frame.maxY, 18)
        }
        let bar = app.navigationBars.firstMatch
        let header = bar.descendants(matching: .any)["mboardHeader"].firstMatch
        XCTAssertLessThan(header.frame.maxX, bar.buttons["historyCalendar"].frame.minX)
        let history = XCTAttachment(screenshot: app.screenshot())
        history.name = "Recording above tabs"
        history.lifetime = .keepAlways
        add(history)

        app.buttons["voiceNotesSettings"].tap()
        app.buttons["appInformation"].tap()
        let email = app.descendants(matching: .any)["supportEmail"].firstMatch
        let copy = app.buttons["copySupportEmail"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        XCTAssertEqual(email.label, "eimg@fairwayweb.com")
        XCTAssertEqual(copy.label, "Copy Email Address")
        XCTAssertLessThan(email.frame.height, 80)
        XCTAssertEqual(email.frame.midY, copy.frame.midY, accuracy: 3)
        XCTAssertLessThanOrEqual(email.frame.maxX, copy.frame.minX)
        let support = XCTAttachment(screenshot: app.screenshot())
        support.name = "Inline copy"
        support.lifetime = .keepAlways
        add(support)
        copy.tap()
        XCTAssertEqual(copy.label, "Email Address Copied")
        XCTAssertTrue(app.navigationBars["Help & Info"].exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'Copy Email Address'"))
            .firstMatch.waitForExistence(timeout: 8))
    }

    func testHistoryRecordingControlAtAccessibilitySize() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 1, largeText: true)
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        XCTAssertTrue(record.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(record.frame))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Accessibility layout"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["voiceNotesSettings"].tap()
        app.buttons["appInformation"].tap()
        let copy = app.buttons["copySupportEmail"]
        for _ in 0..<5 where !copy.isHittable { app.swipeUp() }
        XCTAssertTrue(copy.isHittable)
        let email = app.descendants(matching: .any)["supportEmail"].firstMatch
        XCTAssertTrue(email.isHittable)
        XCTAssertLessThan(email.frame.height, 200)
        XCTAssertLessThanOrEqual(email.frame.maxX, copy.frame.minX)
        let support = XCTAttachment(screenshot: app.screenshot())
        support.name = "Accessibility layout email"
        support.lifetime = .keepAlways
        add(support)
    }

    func testMenuClearHistoryRequiresConfirmation() throws {
        let app = try launchCalendarHistory(days: 1)
        let menu = app.buttons["voiceNotesSettings"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        XCTAssertTrue(app.buttons["clearHistory"].isEnabled)
        app.buttons["clearHistory"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        menu.tap()
        XCTAssertTrue(app.buttons["clearHistory"].isEnabled)
        app.buttons["clearHistory"].tap()
        let confirm = app.buttons["Clear History"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        menu.tap()
        XCTAssertFalse(app.buttons["clearHistory"].isEnabled)
    }

    func testCalendarHiddenBeforeSevenDistinctDays() throws {
        let app = try launchCalendarHistory(days: 6)
        XCTAssertTrue(app.buttons["record"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["historyCalendar"].exists)
    }

    func testCalendarAtAccessibilitySizeRestoresRecorderOnClose() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 7, largeText: true)
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        let original = record.frame
        app.buttons["historyCalendar"].tap()
        let close = app.buttons["closeHistoryCalendar"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertEqual(close.label, "ပိတ်ရန်")
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertLessThan(close.frame.midY, app.frame.height * 0.25)
        }
        app.buttons["previousHistoryMonth"].tap()
        let days = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'calendarDay-'"))
        XCTAssertEqual(days.count, 6)
        XCTAssertGreaterThan(days.firstMatch.frame.width, 200)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Calendar at accessibility size"
        shot.lifetime = .keepAlways
        add(shot)
        close.tap()
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertTrue(record.isHittable)
        XCTAssertEqual(record.frame, original)

        app.buttons["historyCalendar"].tap()
        app.buttons["previousHistoryMonth"].tap()
        let target = days.firstMatch
        let dayID = target.identifier.replacingOccurrences(of: "calendarDay-", with: "historyDay-")
        target.tap()
        XCTAssertTrue(app.descendants(matching: .any)[dayID].waitForExistence(timeout: 5))
        XCTAssertTrue(record.isHittable)
    }

    func testJumpToSavedDay() throws {
        let app = try launchCalendarHistory(days: 7)
        let button = app.buttons["historyCalendar"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        let sheet = app.navigationBars["ရက်စွဲ ရွေးရန်"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 4))
        for weekday in ["နွေ", "လာ", "ဂါ", "ဟူး", "ကြာ", "သော", "နေ"] {
            XCTAssertTrue(app.staticTexts[weekday].isHittable)
        }
        let previous = app.buttons["previousHistoryMonth"]
        XCTAssertTrue(previous.isEnabled)
        previous.tap()
        let available = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'calendarDay-' AND enabled == true"))
        XCTAssertEqual(available.count, 6)
        let selected = available.element(boundBy: available.count / 2)
        let id = selected.identifier
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Burmese calendar"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        selected.tap()
        let header = app.descendants(matching: .any)[id.replacingOccurrences(of: "calendarDay-", with: "historyDay-")]
        let reached = NSPredicate(format: "hittable == true")
        expectation(for: reached, evaluatedWith: header)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.buttons["record"].isHittable)
        let pinnedDate = XCTAttachment(screenshot: app.screenshot())
        pinnedDate.name = "Pinned transcript date"
        pinnedDate.lifetime = .keepAlways
        add(pinnedDate)
        button.tap()
        XCTAssertTrue(app.buttons[id].isHittable, "Calendar should reopen on the visible month.")
    }
    #endif

    #if DEBUG && targetEnvironment(simulator)
    func testBundledRecognizerSavesSpeech() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MBOARD_TEST_NOTE"] == "1")
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        app.launchEnvironment["MBOARD_TEST_NOTE"] = "1"
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = "[]"
        app.launch()
        app.buttons["record"].tap()
        let transcript = app.staticTexts["transcript"].firstMatch
        XCTAssertTrue(transcript.waitForExistence(timeout: 15))
        XCTAssertTrue(transcript.label.hasPrefix("စစ်ကောင်စီ"))
        app.mboardTab("MBoard").tap()
        XCTAssertTrue(app.textViews["practice"].exists)
        app.mboardTab("MSpeech").tap()
        XCTAssertTrue(transcript.waitForExistence(timeout: 5))
        app.mboardTab("MBoard").tap()
    }
    #endif
}
