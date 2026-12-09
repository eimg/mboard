import XCTest

final class VoiceNotesTests: XCTestCase {
    func testSharedInformationAndContextualNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "keyboard"]
        app.launch()
        for (title, settings) in [("Keyboard", "openKeyboardPreferences"), ("Voice Notes", "voiceNotesSettings")] {
            app.tabBars.buttons[title].tap()
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            let info = bar.buttons["appInformation"]
            XCTAssertEqual(info.label, "Help & Info")
            XCTAssertLessThan(info.frame.midX, bar.frame.midX)
            let toolbar = XCTAttachment(screenshot: bar.screenshot())
            toolbar.name = title + " toolbar"
            toolbar.lifetime = .keepAlways
            add(toolbar)
            XCTAssertGreaterThan(bar.buttons[settings].frame.midX, bar.frame.midX)
            info.tap()
            XCTAssertTrue(app.navigationBars["Help & Info"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["appVersion"].exists)
            XCTAssertTrue(app.buttons["backTapGuide"].exists)
            XCTAssertTrue(app.buttons["openTypingTips"].exists)
            if title == "Voice Notes" {
                let guides = XCTAttachment(screenshot: app.screenshot())
                guides.name = "Shared Info guides"
                guides.lifetime = .keepAlways
                add(guides)
                app.buttons["openTypingTips"].tap()
                XCTAssertTrue(app.tables["typingTips"].waitForExistence(timeout: 5))
                app.navigationBars["Typing Tips"].buttons.firstMatch.tap()
            }
            XCTAssertTrue(app.buttons["credits"].exists)
            app.buttons["closeInformation"].tap()
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
        }
        app.tabBars.buttons["Keyboard"].tap()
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

    func testMenuOpensSpeechModels() {
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        app.launch()
        let menu = app.buttons["voiceNotesSettings"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertEqual(menu.label, "Voice Notes Settings")
        menu.tap()
        XCTAssertTrue(app.buttons["speechModels"].exists)
        XCTAssertTrue(app.buttons["clearHistory"].exists)
        let menuImage = XCTAttachment(screenshot: app.screenshot())
        menuImage.name = "Home menu"
        menuImage.lifetime = .keepAlways
        add(menuImage)
        app.buttons["speechModels"].tap()
        XCTAssertTrue(app.navigationBars["Speech Models"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["aungzaythant/Raj-0.6B"].isHittable)
        XCTAssertTrue(app.staticTexts["Recommended"].isHittable)
        XCTAssertTrue(app.staticTexts["847.4 MB"].isHittable)
        XCTAssertTrue(app.buttons["download-Raj"].isHittable)
        XCTAssertTrue(app.staticTexts["YeeNyunn/nara-sar"].isHittable)
        XCTAssertTrue(app.staticTexts["freococo/myanmar_asr"].isHittable)
        let card = XCTAttachment(screenshot: app.screenshot())
        card.name = "Speech models"
        card.lifetime = .keepAlways
        add(card)
        app.buttons["closeSpeechModels"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
    }

    #if DEBUG && targetEnvironment(simulator)
    // The debug simulator app stores this fixture in its own temporary directory.
    private func launchCalendarHistory(days: Int, largeText: Bool = false, liveDraft: String? = nil) throws -> XCUIApplication {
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
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = String(decoding: try JSONSerialization.data(withJSONObject: entries), as: UTF8.self)
        app.launchArguments = ["-lastMBoardTab", "notes"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        }
        app.launch()
        return app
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
        XCTAssertGreaterThanOrEqual(draft.frame.minY - app.navigationBars["Voice Notes"].frame.maxY, 20)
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
        app.tabBars.buttons["Keyboard"].tap()
        XCTAssertTrue(app.textViews["practice"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Voice Notes"].tap()
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertEqual(record.label, "တို့ပြီး ပြောပါ")
        XCTAssertFalse(app.staticTexts["liveTranscript"].exists)
        XCTAssertEqual(app.staticTexts.matching(identifier: "transcript").count, 1)
        app.tabBars.buttons["Keyboard"].tap()
    }

    func testHistoryRecordingControlAndSupportEmail() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 7)
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        XCTAssertTrue(record.isHittable)
        XCTAssertGreaterThanOrEqual(record.frame.height, 44)
        XCTAssertEqual(record.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 2)
        let tab = app.tabBars.buttons["Voice Notes"]
        if tab.exists && tab.frame.midY > record.frame.midY {
            XCTAssertGreaterThanOrEqual(tab.frame.minY - record.frame.maxY, 18)
        }
        let history = XCTAttachment(screenshot: app.screenshot())
        history.name = "Recording above tabs"
        history.lifetime = .keepAlways
        add(history)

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
        app.tabBars.buttons["Keyboard"].tap()
        XCTAssertTrue(app.textViews["practice"].exists)
        app.tabBars.buttons["Voice Notes"].tap()
        XCTAssertTrue(transcript.waitForExistence(timeout: 5))
        app.tabBars.buttons["Keyboard"].tap()
    }
    #endif
}
