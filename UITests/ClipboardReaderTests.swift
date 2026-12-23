import SwiftUI
import XCTest

final class ClipboardReaderTests: XCTestCase {
    func testBurmesePassKeepsBlankLinesAndDoesNotChangeDraftDirection() async throws {
        guard let group = ProcessInfo.processInfo.environment["MBOARD_DICTATION_TEST_GROUP"] else {
            throw XCTSkip("Requires the simulator translation pack.")
        }
        let model = TranslationModel(root: URL(fileURLWithPath: group)
            .appendingPathComponent("Library/Application Support/Translation/English"))
        try XCTSkipUnless(model.installed, "Requires the simulator translation pack.")
        let translator = OfflineTranslator.shared
        let result = try await translator.translate("I will be there in ten minutes.\n\nPlease wait for me.",
                                                    directory: model.directory, target: .burmese)
        let paragraphs = result.components(separatedBy: "\n\n")
        XCTAssertEqual(paragraphs.count, 2)
        XCTAssertTrue(paragraphs.allSatisfy(TranslationTypography.containsMyanmar))
        let english = try await translator.translate("ဒီနေ့ ရုံးမသွားဘူး။", directory: model.directory)
        XCTAssertEqual(english, "I won't go to work today.")
    }

    #if targetEnvironment(simulator)
    @MainActor func testPasteAndUndoAtCompactWidths() {
        let menu = UIButton(type: .system)
        let action = UIView()
        let icons = (0..<4).map { _ in UIButton(type: .system) }
        let saved = UIButton(type: .system)
        let chevron = UIButton(type: .system)
        let toolbar = UIStackView(arrangedSubviews: [menu, saved, action] + icons + [chevron])
        toolbar.isLayoutMarginsRelativeArrangement = true
        toolbar.directionalLayoutMargins = .zero
        saved.isHidden = true
        chevron.isHidden = true
        let paste = QuickPasteTarget(count: 1, document: UUID()) { nil }
        XCTAssertEqual(paste.accessibilityLabel, "Paste")
        XCTAssertNil(paste.currentTitle)
        XCTAssertNotNil(paste.currentImage)
        let undo = SuggestionButton(type: .system)
        undo.setTitle("Previous draft", for: .normal)
        undo.showUndo(label: "Undo dictation")
        XCTAssertEqual(undo.accessibilityLabel, "Undo dictation")
        XCTAssertNil(undo.currentTitle)
        XCTAssertNotNil(undo.currentImage)
        for button in icons + [saved, chevron] {
            let match = button.widthAnchor.constraint(equalTo: menu.widthAnchor)
            match.priority = UILayoutPriority(999)
            match.isActive = true
        }
        action.widthAnchor.constraint(equalTo: menu.widthAnchor).isActive = true
        for width: CGFloat in [320, 375, 390, 430] {
            toolbar.frame = CGRect(x: 0, y: 0, width: width - 8, height: 33)
            toolbar.layoutIfNeeded()
            XCTAssertEqual(action.bounds.width, (width - 8) / 6, accuracy: 1)
            XCTAssertGreaterThanOrEqual(menu.bounds.width, 44)
            for icon in icons { XCTAssertEqual(icon.bounds.width, menu.bounds.width, accuracy: 1) }
            for button: UIButton in [paste, undo] {
                action.addSubview(button)
                button.frame = action.bounds
                button.layoutIfNeeded()
                XCTAssertLessThanOrEqual(button.intrinsicContentSize.width, action.bounds.width)
                button.removeFromSuperview()
            }
        }
    }

    @MainActor func testSpeechControlsAtCompactWidths() {
        let host = UIView()
        let voice = ReadAloud(host: host)
        defer { voice.close() }
        let text = "မင်္ဂလာပါ။"
        // Measure the active row synchronously, before the first synthesis task runs.
        voice.start(text, current: { true }, prepare: {})
        for width: CGFloat in [300, 320, 375, 430] {
            let row = SpeechControls.Metrics(width: width)
            XCTAssertGreaterThanOrEqual(SpeechIconStyle.diameter, 44)
            XCTAssertGreaterThanOrEqual(row.gap, 4)
            XCTAssertGreaterThanOrEqual(row.speedWidth, 3 * 44)
            XCTAssertLessThanOrEqual(2 * row.inset + 4 * row.gap + 3 * SpeechIconStyle.diameter + row.speedWidth, width)
            let controls = SpeechControls(text: text, playTitle: "အသံထွက်ဖတ်ပြပါ", voice: voice,
                                          current: { true }, prepare: {})
            let controller = UIHostingController(rootView: controls.background(Color(uiColor: .systemGroupedBackground)))
            // The keyboard already positions this row inside the safe area.
            if #available(iOS 16.4, *) { controller.safeAreaRegions = [] }
            let size = controller.sizeThatFits(in: CGSize(width: width, height: 100))
            XCTAssertEqual(size.height, 48, accuracy: 1)
        }
    }

    @MainActor func testPreviewPasteRejectsChangedClipboardAndAllowsImmediateRetry() async throws {
        let board = UIPasteboard.general
        defer { board.items = [] }
        let paste = PreviewPaste()
        let stale = expectation(description: "Old copy discarded")
        stale.isInverted = true
        board.string = "First"
        paste.load([NSItemProvider(object: "First" as NSString)]) { _ in stale.fulfill() }
        board.string = "Second"
        await fulfillment(of: [stale], timeout: 0.3)
        let cancelled = expectation(description: "Draft edited while the clipboard was unchanged")
        cancelled.isInverted = true
        paste.load([NSItemProvider(object: "Second" as NSString)]) { _ in cancelled.fulfill() }
        paste.cancel()
        await fulfillment(of: [cancelled], timeout: 0.3)
        let result = expectation(description: "Latest copy delivered")
        board.string = "Third"
        paste.load([NSItemProvider(object: "Third" as NSString)]) { text in
            XCTAssertEqual(text, "Third")
            result.fulfill()
        }
        await fulfillment(of: [result], timeout: 2)
    }

    @MainActor func testReadablePasteboardDeliversTextWithoutSecondAction() async throws {
        UIPasteboard.general.string = "Copied once"
        let read = ClipboardRead { true }
        read.start()
        for _ in 0..<50 where read.pending { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(read.phase, .text("Copied once"))
    }

    @MainActor func testPasteFallbackRechecksClipboardAfterPermissionAndWhileVisible() {
        let clipboard = UIPasteboard.general
        clipboard.string = "Copied text"
        var active = true
        let read = ClipboardRead { active }
        read.start()
        active = false
        read.receive("Copied text")
        clipboard.items = []
        active = true
        read.resume()
        guard case .message = read.phase else { return XCTFail("Clipboard emptied during permission") }

        clipboard.string = "Restricted text"
        let restricted = ClipboardRead { true }
        restricted.receive(nil)
        let restrictedCount = clipboard.changeCount
        XCTAssertEqual(restricted.phase, .needsPaste(changeCount: restrictedCount))
        clipboard.image = UIImage(systemName: "star")
        restricted.refreshPasteAvailability()
        guard case .message = restricted.phase else { return XCTFail("Image must hide Paste") }
        restricted.pasted(["Late paste"], changeCount: restrictedCount)
        guard case .message = restricted.phase else { return XCTFail("Dismissed Paste must stay dismissed") }

        clipboard.string = "Restricted text"
        let empty = ClipboardRead { true }
        empty.receive(nil)
        XCTAssertEqual(empty.phase, .needsPaste(changeCount: clipboard.changeCount))
        empty.pasted([], changeCount: clipboard.changeCount)
        guard case .message = empty.phase else { return XCTFail("Empty Paste must not loop") }
    }

    @MainActor func testChangedClipboardRequiresExplicitPasteAndAcceptsOnlyOneResult() async throws {
        UIPasteboard.general.string = "First"
        let read = ClipboardRead { true }
        read.start()
        UIPasteboard.general.string = "Second"
        for _ in 0..<50 where read.pending { try await Task.sleep(for: .milliseconds(50)) }
        let count = UIPasteboard.general.changeCount
        XCTAssertEqual(read.phase, .needsPaste(changeCount: count))
        read.pasted(["Second"], changeCount: count)
        read.receive("First")
        read.pasted(["Third"], changeCount: count)
        XCTAssertEqual(read.phase, .text("Second"))
    }

    @MainActor func testLatePasteCannotDeliverOldTextBeforeOrAfterRefresh() {
        let clipboard = UIPasteboard.general
        for refreshFirst in [false, true] {
            clipboard.string = "First"
            let read = ClipboardRead { true }
            read.receive(nil)
            let first = clipboard.changeCount
            XCTAssertEqual(read.phase, .needsPaste(changeCount: first))

            clipboard.string = "Second"
            let second = clipboard.changeCount
            if refreshFirst { read.refreshPasteAvailability() }
            read.pasted(["First"], changeCount: first)
            XCTAssertEqual(read.phase, .needsPaste(changeCount: second))
            read.pasted(["Second"], changeCount: second)
            XCTAssertEqual(read.phase, .text("Second"))
        }
    }

    @MainActor func testLatePasteAfterClipboardClearsShowsCopyInstructions() {
        let clipboard = UIPasteboard.general
        clipboard.string = "First"
        let read = ClipboardRead { true }
        read.receive(nil)
        let first = clipboard.changeCount
        clipboard.items = []
        read.pasted(["First"], changeCount: first)
        guard case .message(let hint) = read.phase else { return XCTFail("Expected copy instructions") }
        XCTAssertTrue(hint.contains("Copy"))
    }
    #endif

    @MainActor func testPasteDeliveredDuringPermissionSheetResumesOnce() {
        var active = false
        let read = ClipboardRead { active }
        read.receive("A copied message")
        XCTAssertTrue(read.pending)
        active = true
        read.resume()
        XCTAssertEqual(read.phase, .text("A copied message"))
        XCTAssertFalse(read.pending)
        read.resume()
        XCTAssertEqual(read.phase, .text("A copied message"))
    }

    func testBurmeseCanAlwaysBeReselectedWithoutAnApplePack() {
        let burmese = CopiedTextLanguage.burmese
        for supported: Set<TranslationTarget> in [[], [.thai], [.thai, burmese]] {
            let catalog = TranslationLanguages(supported: supported)
            for source in [burmese, .english, .thai, .chinese] {
                let choices = CopiedTextLanguage.choices(for: source, in: catalog)
                XCTAssertEqual((choices.quick + choices.more).filter { $0 == burmese }.count, 1)
                XCTAssertTrue(choices.quick.contains(.english))
            }
        }
    }

    func testDetectsMessageLanguageIndependentlyOfReplyTarget() {
        XCTAssertEqual(CopiedTextLanguage.detect("ผมอยู่ที่ Gate 3 ครับ", hint: .english), .thai)
        XCTAssertEqual(CopiedTextLanguage.detect("I will be there in ten minutes.", hint: .thai), .english)
        XCTAssertEqual(CopiedTextLanguage.detect("မင်္ဂလာပါ", hint: .thai), CopiedTextLanguage.burmese)
        XCTAssertNil(CopiedTextLanguage.detect("123 👍", hint: .thai))
    }
}

#if targetEnvironment(simulator)
extension TypingTests {
    @MainActor func testReadCopiedTextWithEmptyFieldAndDraft() throws {
        _ = try translationTestGroup()
        continueAfterFailure = false
        let app = XCUIApplication()
        try enableDictationAccess(in: app)
        app.launch()
        let field = app.textViews["practice"]
        field.tap()
        selectKeyboard("Burmese", in: app)
        let button = app.buttons["toolbarTranslate"]
        XCTAssertEqual(button.label, "Translate Draft")
        let empty = field.value as? String
        let typingBottom = app.buttons["Space"].frame.maxY
        let source = Array(repeating: "I will be there in ten minutes.\n\nPlease wait for me.", count: 3).joined(separator: "\n")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow Paste"].firstMatch
        let paste = app.buttons["pasteForReader"]
        func finishPaste() {
            if allow.waitForExistence(timeout: 2) {
                allow.tap()
                // Permission itself must finish this request without another tap.
            } else if paste.exists {
                let scroll = app.scrollViews.containing(.button, identifier: "pasteForReader").firstMatch
                for _ in 0..<3 where !paste.isHittable { scroll.swipeUp() }
                XCTAssertTrue(paste.isHittable && paste.isEnabled)
                XCTAssertTrue(app.buttons["cancelTranslation"].isHittable)
                paste.tap()
            }
        }
        UIPasteboard.general.items = []
        menuChoice("Read in Burmese", in: app).tap()
        let copyFirst = app.staticTexts["မြန်မာလို ဘာသာပြန်လိုသောစာကို အရင် Copy ကူးပါ။"]
        XCTAssertTrue(copyFirst.waitForExistence(timeout: 4))
        let close = app.buttons["cancelTranslation"]
        let initialTop = close.frame.minY
        XCTAssertGreaterThanOrEqual(copyFirst.frame.minY, app.buttons["cancelTranslation"].frame.maxY)
        XCTAssertFalse(paste.exists)
        app.buttons["cancelTranslation"].tap()

        UIPasteboard.general.string = source
        menuChoice("Read in Burmese", in: app).tap()
        if paste.waitForExistence(timeout: 2) {
            XCTAssertTrue(paste.isEnabled)
            UIPasteboard.general.items = []
            XCTAssertTrue(copyFirst.waitForExistence(timeout: 4))
            XCTAssertFalse(paste.exists)
        } else {
            finishPaste()
        }
        app.buttons["cancelTranslation"].tap()

        UIPasteboard.general.string = source
        button.tap()
        XCTAssertTrue(app.buttons["speechPreview"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Space"].isHittable)
        XCTAssertFalse(close.exists)
        XCTAssertFalse(allow.exists)
        XCTAssertFalse(paste.exists)
        menuChoice("Read in Burmese", in: app).tap()
        finishPaste()
        let preview = app.staticTexts["translationPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 18), app.debugDescription)
        XCTAssertTrue(TranslationTypography.containsMyanmar(preview.label))
        XCTAssertTrue(preview.label.contains("\n\n"))
        XCTAssertEqual(app.staticTexts["readerOriginal"].label, source)
        let play = app.buttons["speechPlay"]
        XCTAssertEqual(play.label, "အသံထွက်ဖတ်ပြပါ")
        XCTAssertTrue(play.isHittable)
        XCTAssertGreaterThanOrEqual(play.frame.height, 44)
        XCTAssertLessThanOrEqual(play.frame.maxX, app.frame.maxX - 12)
        XCTAssertFalse(app.buttons["replaceTranslation"].exists)
        XCTAssertFalse(app.buttons["appendTranslation"].exists)
        let expandedTop = close.frame.minY
        if app.frame.height > app.frame.width, app.frame.height >= 640, typingBottom - initialTop + TranslationButton.headerTopInset <= 310 {
            XCTAssertLessThan(expandedTop, initialTop)
        }
        let scroll = app.scrollViews.containing(.staticText, identifier: "translationPreview").firstMatch
        let start = preview.frame.minY
        scrollTranslation(scroll)
        XCTAssertLessThan(preview.frame.minY, start)
        XCTAssertEqual(close.frame.minY, expandedTop, accuracy: 1)
        let copy = app.buttons["copyTranslation"]
        copy.tap()
        XCTAssertEqual(copy.label, "Translation copied")
        play.tap()
        XCTAssertTrue(app.staticTexts["အသံထွက်ဖတ်နေသည်"].waitForExistence(timeout: 40))
        app.buttons["speechStop"].tap()
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, empty)
        UIPasteboard.general.string = "ผมอยู่ที่ Gate 3 ครับ"
        let reader = menuChoice("Read in Burmese", in: app)
        XCTAssertTrue(reader.label.contains("ကူးထားသောစာ → မြန်မာဘာသာ"), reader.label)
        reader.tap()
        finishPaste()
        let language = app.buttons["readerLanguage"]
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        XCTAssertTrue(language.label.contains("Thai"), language.label)
        XCTAssertFalse(language.label.contains("→"))
        language.tap()
        app.buttons["English"].firstMatch.tap()
        XCTAssertTrue(language.label.contains("English"))
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, empty)
        app.buttons["key.က"].tap()
        if app.buttons["expandToolbar"].exists { app.buttons["expandToolbar"].tap() }
        XCTAssertEqual(button.label, "Translate Draft")
        let draft = field.value as? String
        UIPasteboard.general.string = "မင်္ဂလာပါ"
        menuChoice("Read in Burmese", in: app).tap()
        finishPaste()
        XCTAssertTrue(preview.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(preview.label, "မင်္ဂလာပါ")
        XCTAssertEqual(play.label, "အသံထွက်ဖတ်ပြပါ")
        app.buttons["cancelTranslation"].tap()
        XCTAssertEqual(field.value as? String, draft)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertEqual(button.label, "Translate Draft")
    }
}
#endif
