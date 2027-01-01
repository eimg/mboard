import CryptoKit
import XCTest

final class VoiceNotesTests: XCTestCase {
    #if DEBUG && targetEnvironment(simulator)
    func testFirstVoiceSetupKeepsDraftAndOffersOfflineSamples() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 0)
        app.buttons["openReadAloud"].tap()
        let pick = app.buttons["readerPlay"]
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        try XCTSkipIf(app.buttons["saveAudio"].exists, "Use a clean simulator without downloaded voices")
        XCTAssertTrue(pick.isEnabled)
        XCTAssertFalse(app.buttons["saveAudio"].exists)
        let draft = app.textViews["readerText"]
        draft.tap()
        draft.typeText("Hello")
        pick.tap()
        XCTAssertTrue(app.buttons["download-htet-myat"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["select-htet-myat"].exists)
        XCTAssertTrue(app.staticTexts["Recommended"].exists)
        XCTAssertFalse(app.staticTexts["voiceUpgradeNotice"].exists)
        let preview = app.buttons["preview-htet-myat"]
        preview.tap()
        XCTAssertTrue(app.buttons["download-htet-myat"].exists)
        app.buttons["closeReaderVoices"].tap()
        XCTAssertEqual(draft.value as? String, "Hello")
    }

    func testMenuSavedAudioVoiceNavigation() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 0)
        let menu = app.buttons["voiceNotesSettings"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        XCTAssertTrue(app.buttons["openSavedAudio"].waitForExistence(timeout: 4))
        app.buttons["speechTranslation"].tap()
        let translation = app.navigationBars["Translation"]
        XCTAssertTrue(translation.waitForExistence(timeout: 5))
        translation.buttons.firstMatch.tap()
        app.buttons["openSavedAudio"].tap()
        app.buttons["savedAudioOptions"].tap()
        app.buttons["Manage Voices"].tap()
        XCTAssertTrue(app.buttons["preview-htet-myat"].waitForExistence(timeout: 5))
        app.buttons["closeSavedVoices"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertTrue(menu.isHittable)
    }
    #endif

    func testMenuExplainsMSpeechLite() {
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        app.launch()
        let menu = app.buttons["voiceNotesSettings"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertEqual(menu.label, "Menu")
        menu.tap()
        XCTAssertFalse(app.buttons["speechModels"].exists)
        XCTAssertTrue(app.buttons["clearHistory"].exists)
        XCTAssertTrue(app.buttons["appInformation"].exists)
        XCTAssertTrue(app.buttons["closeSpeechMenu"].exists)
        app.buttons["aboutMSpeech"].tap()
        let bar = app.navigationBars["About MSpeech"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        bar.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["closeSpeechMenu"].waitForExistence(timeout: 5))
        app.buttons["aboutMSpeech"].tap()
        XCTAssertTrue(app.navigationBars["About MSpeech"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["aboutMSpeechText"].label.contains("ပိုမိုပြည့်စုံသည့်"))
        XCTAssertTrue(app.descendants(matching: .any)["getMSpeech"].firstMatch.isHittable)
        app.buttons["closeAboutMSpeech"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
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

    private func queueSavedReading(_ source: String) throws -> (XCUIApplication, XCUIElement) {
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": source])
        app.buttons["စာကို ကူးယူရန်"].tap()
        app.buttons["openReadAloud"].tap()
        XCTAssertFalse(app.buttons["saveAudio"].isEnabled)
        app.buttons["readerPaste"].tap()
        let save = app.buttons["saveAudio"]
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        save.tap()
        XCTAssertEqual(save.label, "Saved")
        XCTAssertTrue(app.descendants(matching: .any)["readerSavedStatus"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["readerStop"].exists)
        app.buttons["voiceNotesSettings"].tap()
        app.buttons["openSavedAudio"].tap()
        let title = String(source.prefix { !$0.isNewline })
        let card = app.otherElements.matching(identifier: "savedAudioCard")
            .containing(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.buttons["playSavedAudio"].tap()
        return (app, card)
    }

    func testCancellingQueuedPlaybackKeepsReading() throws {
        // Keep a real render in progress while opening the library on fast devices.
        let source = (1...20).map { "မင်္ဂလာပါ။ Save section \($0) without playing it. Hello world." }.joined(separator: "\n\n")
        let (app, card) = try queueSavedReading(source)
        XCTAssertTrue(card.staticTexts["savedAudioPreparing"].waitForExistence(timeout: 8))
        XCTAssertEqual(card.buttons["playSavedAudio"].label, "Cancel request")
        card.buttons["playSavedAudio"].tap()
        XCTAssertTrue(card.staticTexts["savedAudioReady"].waitForExistence(timeout: 45))
        XCTAssertFalse(card.buttons["pauseOriginal"].exists)
        card.buttons["playSavedAudio"].tap()
        XCTAssertTrue(card.buttons["pauseOriginal"].waitForExistence(timeout: 5))
        card.buttons["savedAudioMenu"].tap()
        app.buttons["Delete"].firstMatch.tap()
        app.alerts.buttons["Delete"].tap()
        app.buttons["closeSavedAudio"].tap()
        XCTAssertEqual(app.buttons["saveAudio"].label, "Save Audio")
    }

    func testSavedReadingInBothTabs() throws {
        let source = "မင်္ဂလာပါ။ This is a saved reading. Hello again."
        let (app, card) = try queueSavedReading(source)
        XCTAssertTrue(card.buttons["pauseOriginal"].waitForExistence(timeout: 45))
        card.buttons["pauseOriginal"].tap()
        XCTAssertEqual(card.staticTexts["savedAudioReady"].label, "Ready")
        app.buttons["closeSavedAudio"].tap()
        XCTAssertEqual(app.textViews["readerText"].value as? String, source)
        app.buttons["readerPlay"].tap()
        XCTAssertTrue(app.sliders["Saved audio position"].waitForExistence(timeout: 5))
        app.buttons["stopOriginal"].tap()
        app.buttons["readerClear"].tap()
        XCTAssertFalse(app.descendants(matching: .any)["readerSavedStatus"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        let transcript = app.staticTexts["transcript"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 5))
        for action in ["Cancel", "Clear History"] {
            app.buttons["voiceNotesSettings"].tap()
            app.buttons["clearHistory"].tap()
            let confirm = app.alerts.buttons[action]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
            if action == "Cancel" { XCTAssertEqual(transcript.label, source) }
        }
        XCTAssertTrue(transcript.waitForNonExistence(timeout: 5))
        app.mboardTab("MBoard").tap()
        let row = app.cells["openSavedAudio"]
        for _ in 0..<5 where !row.isHittable { app.tables.firstMatch.swipeUp() }
        row.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.buttons["savedAudioMenu"].tap()
        XCTAssertTrue(app.buttons["Share Audio"].exists)
        app.buttons["Delete"].firstMatch.tap()
        app.alerts.buttons["Delete"].tap()
        app.buttons["closeSavedAudio"].tap()
        XCTAssertTrue(app.mboardTab("MBoard").isSelected)
    }

    func testReaderPicksUpBackgroundVoiceDownload() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MBOARD_TEST_VOICE_DOWNLOAD"] == "1")
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": "မင်္ဂလာပါ။"])
        app.buttons["openReadAloud"].tap()
        let picker = app.buttons["readerVoice"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let before = try XCTUnwrap(picker.value as? String)
        let selection = picker.label
        func manage() {
            app.buttons["voiceNotesSettings"].tap()
            app.buttons["manageReadingVoices"].tap()
        }
        manage()
        let notice = app.staticTexts["voiceUpgradeNotice"]
        if ProcessInfo.processInfo.environment["MBOARD_TEST_VOICE_UPGRADE"] == "1" {
            XCTAssertTrue(notice.waitForExistence(timeout: 5))
        }
        let download = app.buttons["download-thazin"]
        try XCTSkipUnless(download.waitForExistence(timeout: 5), "Use a simulator without Thazin installed.")
        download.tap()
        app.buttons["closeReaderVoices"].tap()
        let refreshed = expectation(for: NSPredicate(format: "value != %@", before), evaluatedWith: picker)
        wait(for: [refreshed], timeout: 180)
        XCTAssertEqual(picker.label, before == "0 installed voices" ? "Voice, Thazin" : selection)
        picker.tap()
        XCTAssertTrue(app.buttons["Thazin"].waitForExistence(timeout: 5))
        app.buttons["Manage Voices"].tap()
        XCTAssertFalse(notice.exists)
        XCTAssertFalse(app.staticTexts["Recommended"].exists)
        app.buttons["Options for Thazin"].tap()
        app.buttons["Remove Voice"].tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        XCTAssertFalse(notice.exists)
        app.buttons["closeReaderVoices"].tap()
        XCTAssertEqual(picker.value as? String, before)
    }

    func testEditSelectedTranscriptAndReload() throws {
        let source = "မင်္ဂလာပါ။"
        let original = "နေကောင်းလား။"
        let mixed = "Hello. ကမ္ဘာကြီး\nမင်္ဂလာပါ MBoard"
        func key(_ text: String) -> String {
            "en/" + Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
        }
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": original,
                              "alternatives": [["model": ["repositoryID": "example/old"], "text": source]],
                              "translations": [key(source): mixed, key(original): "How are you?"]])
        let toggle = app.buttons["toggleTranslation"]
        toggle.tap()
        let translation = app.staticTexts["translationResult"]
        XCTAssertEqual(translation.label, mixed)
        let menu = app.buttons["transcriptActions"]
        menu.tap()
        app.buttons["Edit"].tap()
        let editor = app.textViews["editTranscript"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, source)
        let save = app.buttons["Save"]
        XCTAssertFalse(save.isEnabled)
        editor.typeText("1")
        let edited = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(edited.contains("1"))
        app.buttons["Cancel"].tap()
        app.buttons["Keep Editing"].tap()
        XCTAssertEqual(editor.value as? String, edited)
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        XCTAssertFalse(translation.exists)
        app.terminate()
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = "reload"
        app.launch()
        let transcript = app.staticTexts["transcript"]
        XCTAssertEqual(transcript.label, edited)
        toggle.tap()
        XCTAssertTrue(app.buttons["downloadTranslationModel"].waitForExistence(timeout: 4))
        app.buttons["transcriptModel"].tap()
        app.buttons["Freococo"].tap()
        XCTAssertEqual(transcript.label, original)
        XCTAssertEqual(translation.label, "How are you?")
    }

    func testRecorderDiscardRequiresConfirmationAndKeepsSavedNotes() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 1, liveDraft: "မင်္ဂလာပါ။", recorderError: "checkpoint")
        let menu = app.buttons["voiceNotesSettings"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        let damaged = app.buttons["Discard Unfinished Recording…"]
        for action in ["Cancel", "Discard"] {
            menu.tap()
            XCTAssertTrue(damaged.waitForExistence(timeout: 3))
            damaged.tap()
            let button = app.alerts.buttons[action]
            XCTAssertTrue(button.waitForExistence(timeout: 3))
            button.tap()
        }
        XCTAssertEqual(app.staticTexts["transcript"].firstMatch.label, "မှတ်တမ်း 0 · 0")
        app.buttons["record"].tap()
        XCTAssertTrue(app.staticTexts["liveTranscript"].waitForExistence(timeout: 4))
        app.buttons["record"].tap()
    }

    func testContinuousRecorderAndUnifiedHistory() throws {
        continueAfterFailure = false
        let text = "လာမယ့်လမှာ သင်တန်းဖွင့်ပါမယ်။\n\nရန်ကုန်မှာ စနေနေ့ မနက် ကိုးနာရီ စပါမယ်။"
        let app = try launchCalendarHistory(days: 1, liveDraft: text)
        let continuous = app.buttons["continuousRecord"]
        XCTAssertTrue(continuous.waitForExistence(timeout: 6))
        continuous.tap()
        let pause = app.buttons["pauseRecording"]
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["elapsedTime"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["mboardHeader"].firstMatch.exists)
        let stop = app.buttons["record"]
        XCTAssertTrue(pause.isHittable && stop.isHittable)
        let checkpoint = app.staticTexts["checkpointStatus"]
        XCTAssertTrue(checkpoint.waitForExistence(timeout: 3))
        pause.tap()
        XCTAssertEqual(pause.label, "ဆက်မှတ်ရန်")
        XCTAssertTrue(pause.isHittable && stop.isHittable)
        pause.tap()
        app.buttons["record"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["noteSaved"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["closeTranscript"].exists)
        XCTAssertFalse(app.buttons["transcriptModel"].exists)
        XCTAssertEqual(app.staticTexts["transcript"].firstMatch.label, text.replacingOccurrences(of: "\n\n", with: "\n"))
        XCTAssertTrue(continuous.isHittable)
    }

    func testReaderScrollsAndEditsLongDraft() throws {
        let source = (1...65).map { "Line \($0) မင်္ဂလာပါ။" }.joined(separator: "\n")
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": source])
        app.buttons["စာကို ကူးယူရန်"].tap()
        app.buttons["openReadAloud"].tap()
        app.buttons["readerPaste"].tap()
        let field = app.textViews["readerText"]
        wait(for: [expectation(for: NSPredicate(format: "value == %@", source), evaluatedWith: field)], timeout: 5)
        let play = app.buttons["readerPlay"]
        XCTAssertTrue(play.isHittable)
        for _ in 0..<3 { field.swipeUp() }
        XCTAssertTrue(play.isHittable)
        XCTAssertEqual(field.value as? String, source)
        // A tap after scrolling should edit a later line, with no cursor drag.
        field.tap()
        field.typeText("Z")
        let edited = try XCTUnwrap(field.value as? String)
        let marker = try XCTUnwrap(edited.firstIndex(of: "Z"))
        XCTAssertGreaterThan(edited.distance(from: edited.startIndex, to: marker), source.count / 2)
        XCTAssertEqual(edited.replacingOccurrences(of: "Z", with: ""), source)
        field.swipeDown()
        XCTAssertTrue(play.isHittable)
        XCTAssertEqual(field.value as? String, edited)
    }

    func testReaderPasteLimitKeepsPreviousDraft() throws {
        // Copy inside the app so the simulator grants the secure Paste button
        // access to the same large text a user would copy from history.
        let limit = String(repeating: "မြန်", count: 10_000)
        let entries: [[String: Any]] = [
            ["id": UUID().uuidString, "created": 2, "text": limit],
            ["id": UUID().uuidString, "created": 1, "text": limit + "က"]
        ]
        let app = XCUIApplication()
        app.launchArguments = ["-lastMBoardTab", "notes"]
        app.launchEnvironment["MSPEECH_UI_TEST_TRANSCRIPTS"] = String(decoding:
            try JSONSerialization.data(withJSONObject: entries), as: UTF8.self)
        app.launch()
        let copies = app.buttons.matching(identifier: "စာကို ကူးယူရန်")
        let reader = app.buttons["openReadAloud"]
        let paste = app.buttons["readerPaste"]
        copies.element(boundBy: 0).tap()
        reader.tap()
        paste.tap()
        let count = app.staticTexts["readerCount"]
        wait(for: [expectation(for: NSPredicate(format: "label == '10,000 / 10,000'"), evaluatedWith: count)], timeout: 8)
        XCTAssertTrue(app.buttons["readerPlay"].isEnabled)
        app.navigationBars.buttons.firstMatch.tap()
        copies.element(boundBy: 1).tap()
        reader.tap()
        paste.tap()
        XCTAssertTrue(app.staticTexts["readerNotice"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textViews["readerText"].value as? String, limit)
    }

    func testReaderPastePauseUndoAndModeSwitch() throws {
        let source = "မင်္ဂလာပါ။ Hello world. Please read this message aloud."
        let app = try noteApp(["id": UUID().uuidString, "created": 1, "text": source])
        app.buttons["စာကို ကူးယူရန်"].tap()
        let reader = app.buttons["openReadAloud"]
        XCTAssertTrue(reader.isHittable)
        XCTAssertEqual(reader.label, "အသံထွက်ဖတ်ရန်")
        reader.tap()
        let play = app.buttons["readerPlay"]
        XCTAssertTrue(play.waitForExistence(timeout: 4))
        XCTAssertEqual(play.label, "အသံထွက်ဖတ်ပါ")
        XCTAssertGreaterThanOrEqual(play.frame.height, 44)
        XCTAssertFalse(play.isEnabled)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.buttons["readerPaste"].tap()
        let field = app.textViews["readerText"]
        // The editor already exists while the system Paste button loads its text.
        let pasted = expectation(for: NSPredicate(format: "value == %@", source), evaluatedWith: field)
        wait(for: [pasted], timeout: 5)
        play.tap()
        XCTAssertTrue(app.buttons["readerStop"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'Pause'")).firstMatch.waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["အသံထွက်ဖတ်နေသည်"].exists)
        play.tap()
        XCTAssertEqual(play.label, "Resume")
        app.buttons["readerStop"].tap()
        let clear = app.buttons["readerClear"]
        clear.tap()
        XCTAssertFalse(play.isEnabled)
        clear.tap()
        XCTAssertEqual(field.value as? String, source)
        play.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(reader.waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["transcript"].label, source)
        reader.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["readerStop"].exists)
        XCTAssertEqual(field.value as? String, source)
    }

    private func requireNoteModel() throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"],
              TranslationModel(root: URL(fileURLWithPath: group)
                .appendingPathComponent("Library/Application Support/Translation/English")).installed else {
            throw XCTSkip("Requires a simulator with the shared English model installed.")
        }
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
        app.buttons["transcriptModel"].tap()
        app.buttons["Freococo"].tap()
        XCTAssertTrue(app.buttons["downloadTranslationModel"].waitForExistence(timeout: 3))
        XCTAssertFalse(result.exists)
        XCTAssertEqual(app.staticTexts["transcript"].label, "Original")
        app.buttons["transcriptModel"].tap()
        app.buttons["old"].tap()
        XCTAssertEqual(result.label, expected)
    }

    private func recordedNote(continuous: Bool) throws -> XCUIApplication {
        let sections: [[String: Any]] = [
            ["start": 0, "end": 2, "paragraph": true],
            ["start": 2, "end": 4.65, "paragraph": true]
        ]
        return try noteApp(["id": UUID().uuidString, "created": 1, "text": "First paragraph\n\nSecond paragraph",
                            "duration": 4.65, "continuous": continuous, "recording": ["sections": sections]])
    }

    func testOriginalPlaybackFromHistoryCard() throws {
        let app = try recordedNote(continuous: true)
        app.buttons["playOriginal"].tap()
        let pause = app.buttons["pauseOriginal"]
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        pause.tap()
        XCTAssertFalse(app.buttons["closeTranscript"].exists)
        app.buttons["stopOriginal"].tap()
        XCTAssertFalse(pause.exists)
    }

    func testOriginalRecordingSettingsAndDeletion() throws {
        let app = try recordedNote(continuous: false)
        app.buttons["voiceNotesSettings"].tap()
        app.buttons["originalRecordings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["7 days"].firstMatch.waitForExistence(timeout: 4))
        app.descendants(matching: .any)["7 days"].firstMatch.tap()
        app.descendants(matching: .any)["Off"].firstMatch.tap()
        app.buttons["closeRecordings"].tap()
        app.buttons["playOriginal"].tap()
        let pause = app.buttons["pauseOriginal"]
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        pause.tap()
        app.buttons["transcriptActions"].tap()
        XCTAssertTrue(app.buttons["Delete Recording…"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Share Text"].exists)
        XCTAssertTrue(app.buttons["Delete Note…"].exists)
        let order = ["Edit", "Share Text", "Delete Recording…", "Delete Note…"]
        for (first, next) in zip(order, order.dropFirst()) {
            XCTAssertLessThan(app.buttons[first].frame.midY, app.buttons[next].frame.midY)
        }
        XCTAssertFalse(app.buttons["Read Aloud"].exists)
        app.buttons["Delete Recording…"].tap()
        app.alerts.buttons["Delete Recording"].tap()
        XCTAssertTrue(app.buttons["readNote"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["playOriginal"].exists)
        XCTAssertFalse(pause.exists)
        XCTAssertTrue(app.staticTexts["transcript"].label.contains("First paragraph"))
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

    func testSearchFindsNotesBeyondFirstPage() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 7)
        let search = app.buttons["searchNotes"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        let field = app.textFields["historySearchText"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("6 · 0")
        let notes = app.staticTexts.matching(identifier: "transcript")
        XCTAssertTrue(notes.matching(NSPredicate(format: "label == %@", "မှတ်တမ်း 6 · 0")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["closeHistorySearch"].tap()
        XCTAssertTrue(notes.matching(NSPredicate(format: "label == %@", "မှတ်တမ်း 0 · 0")).firstMatch.waitForExistence(timeout: 5))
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

    func testNoteSelectionUsesAvailableWidth() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 3)
        XCTAssertTrue(app.buttons["record"].waitForExistence(timeout: 8))
        let summaries = app.buttons.matching(identifier: "noteSummary")
        guard UIDevice.current.userInterfaceIdiom == .pad && app.frame.width >= 760 else {
            XCTAssertFalse(summaries.firstMatch.exists)
            XCTAssertGreaterThan(app.staticTexts.matching(identifier: "transcript").count, 1)
            return
        }
        let next = summaries.element(boundBy: 1)
        let detail = app.staticTexts["transcript"]
        XCTAssertTrue(next.waitForExistence(timeout: 3))
        XCTAssertLessThan(next.frame.maxX, detail.frame.minX)
        XCTAssertEqual(detail.label, "မှတ်တမ်း 0 · 0")
        next.tap()
        XCTAssertEqual(detail.label, "မှတ်တမ်း 1 · 0")
        XCTAssertTrue(next.isSelected)
        app.buttons["transcriptActions"].tap()
        app.buttons["Edit"].tap()
        let field = app.textViews["editTranscript"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "မှတ်တမ်း 1 · 0")
        app.buttons["Cancel"].tap()
        XCTAssertEqual(detail.label, "မှတ်တမ်း 1 · 0")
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

    func testHistoryRecordingControlAtAccessibilitySize() throws {
        continueAfterFailure = false
        let app = try launchCalendarHistory(days: 1, largeText: true)
        let record = app.buttons["record"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        XCTAssertTrue(record.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(record.frame))
        app.buttons["voiceNotesSettings"].tap()
        let info = app.buttons["appInformation"]
        for _ in 0..<5 where !info.exists || !info.isHittable { app.swipeUp() }
        XCTAssertTrue(info.isHittable)
        info.tap()
        let copy = app.buttons["copySupportEmail"]
        for _ in 0..<5 where !copy.isHittable { app.swipeUp() }
        XCTAssertTrue(copy.isHittable)
        let email = app.descendants(matching: .any)["supportEmail"].firstMatch
        XCTAssertTrue(email.isHittable)
        XCTAssertLessThan(email.frame.height, 200)
        XCTAssertLessThanOrEqual(email.frame.maxX, copy.frame.minX)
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
