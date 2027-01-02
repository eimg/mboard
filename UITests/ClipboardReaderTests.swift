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
        XCTAssertTrue(paragraphs.allSatisfy(MyanmarTypography.containsMyanmar))
        let english = try await translator.translate("ဒီနေ့ ရုံးမသွားဘူး။", directory: model.directory)
        XCTAssertEqual(english, "I won't go to work today.")
    }

    #if targetEnvironment(simulator)
    @MainActor func testPasteAndUndoAtCompactWidths() {
        let menu = UIButton(type: .system)
        let action = UIView()
        let saved = UIButton(type: .system)
        let chevron = UIButton(type: .system)
        let mic = UIButton(type: .system)
        let toolbar = UIStackView(arrangedSubviews: [menu, saved, action, chevron, mic])
        for button in [menu, saved, chevron, mic] {
            let width = button.widthAnchor.constraint(equalToConstant: ToolbarAction.compactWidth)
            width.priority = UILayoutPriority(999)
            width.isActive = true
        }
        let paste = QuickPasteTarget(count: 1, document: UUID()) { nil }
        XCTAssertEqual(paste.accessibilityLabel, "Paste")
        XCTAssertTrue(paste.currentTitle?.contains("Paste") == true)
        XCTAssertNotNil(paste.currentImage)
        let undo = SuggestionButton(type: .system)
        undo.setTitle("Previous draft", for: .normal)
        undo.showUndo(hint: "Remove the inserted text.")
        XCTAssertEqual(undo.accessibilityLabel, "Undo")
        XCTAssertTrue(undo.currentTitle?.contains("Undo") == true)
        XCTAssertNotNil(undo.currentImage)
        let notices = [SpeechProblem.insufficientSpeech, .tooShort, .noTranscript].map { problem in
            let button = SuggestionButton(type: .system)
            button.showNotice(problem.message)
            XCTAssertEqual(button.accessibilityLabel, problem.message)
            return button
        }
        let offer = SuggestionButton(type: .system)
        let phrase = String(repeating: "မြန်မာစာ မင်္ဂလာပါ ကမ္ဘာကြီး ", count: 3)
        offer.titleLabel?.lineBreakMode = .byTruncatingHead
        offer.showOfflineOffer(phrase)
        XCTAssertEqual(offer.accessibilityValue, phrase)
        XCTAssertTrue(offer.currentTitle?.hasSuffix(" · offline") == true)
        for width: CGFloat in [320, 375, 390, 430] {
            toolbar.frame = CGRect(x: 0, y: 0, width: width - 2 * ToolbarAction.edgeInset, height: 33)
            for button: UIButton in [paste, undo] + notices {
                saved.isHidden = button !== paste
                toolbar.layoutIfNeeded()
                action.addSubview(button)
                button.frame = action.bounds
                button.layoutIfNeeded()
                XCTAssertLessThanOrEqual(button.intrinsicContentSize.width, action.bounds.width)
                if let label = button.titleLabel, button !== paste && button !== undo {
                    XCTAssertLessThanOrEqual(label.intrinsicContentSize.height, label.bounds.height)
                }
                button.removeFromSuperview()
            }
            offer.frame = action.bounds
            offer.layoutIfNeeded()
            if let label = offer.titleLabel {
                XCTAssertGreaterThan(label.frame.minX, offer.bounds.minX)
                XCTAssertLessThanOrEqual(label.frame.maxX, offer.bounds.maxX)
                XCTAssertTrue(offer.point(inside: CGPoint(x: 1, y: offer.bounds.midY), with: nil))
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
            let controls = SpeechControls(text: text, voice: voice, current: { true }, prepare: {},
                                          limit: .draft, writable: true, back: {}, notice: { _ in })
            let controller = UIHostingController(rootView: controls.background(Color(uiColor: .systemGroupedBackground)))
            // The keyboard already positions this row inside the safe area.
            if #available(iOS 16.4, *) { controller.safeAreaRegions = [] }
            let size = controller.sizeThatFits(in: CGSize(width: width, height: 100))
            XCTAssertLessThanOrEqual(size.width, width)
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
        let changed = expectation(description: "Unlock the editing pad without inserting a stale paste")
        paste.load([NSItemProvider(object: "Second" as NSString)], reportChange: true) { text in
            XCTAssertNil(text)
            changed.fulfill()
        }
        board.string = "Third"
        await fulfillment(of: [changed], timeout: 2)
        let cancelled = expectation(description: "Draft edited while the clipboard was unchanged")
        cancelled.isInverted = true
        paste.load([NSItemProvider(object: "Third" as NSString)]) { _ in cancelled.fulfill() }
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

    @MainActor func testTextEditingAccessAndSelection() throws {
        let panel = TextEditingPanel(theme: .system, close: {})
        if #available(iOS 17, *) {
            panel.traitOverrides.preferredContentSizeCategory = .large
            panel.updateTraitsIfNeeded()
        }
        func buttons(in view: UIView) -> [UIButton] {
            if let button = view as? UIButton { return [button] }
            return view.subviews.flatMap { buttons(in: $0) }
        }
        let all = buttons(in: panel)
        let document = UUID()
        let caret = HostContext(document: document, before: "က", after: "a", selection: nil)
        panel.update(at: caret, hasText: true, access: false, undoHint: nil)
        // Keep the bottom row reachable even with the Full Access hint.
        for size in [CGSize(width: 680, height: 208), CGSize(width: 320, height: 280)] {
            panel.frame = CGRect(origin: .zero, size: size)
            panel.layoutIfNeeded()
            for id in ["editing.textEnd", "editing.delete"] {
                let button = try XCTUnwrap(all.first { $0.accessibilityIdentifier == id })
                let frame = button.convert(button.bounds, to: panel)
                XCTAssertFalse(frame.isEmpty)
                XCTAssertTrue(panel.bounds.contains(frame), "\(id) lies outside \(size) at \(frame)")
            }
        }
        for id in ["copy", "paste", "undo"] {
            XCTAssertEqual(all.first { $0.accessibilityIdentifier == "editing." + id }?.isEnabled, false)
        }
        for move in TextMovement.allCases {
            let button = all.first { $0.accessibilityIdentifier == "editing." + move.rawValue }
            XCTAssertEqual(button?.isEnabled, true)
            XCTAssertNotNil(button?.accessibilityHint)
        }
        // A rejected deletion must leave the message clear of the first row
        // and the action row in reach at the expanded review height.
        panel.unavailableAt = caret
        panel.update(at: caret, hasText: true, access: true, undoHint: nil)
        XCTAssertTrue(panel.showsDeleteWarning)
        panel.frame = CGRect(x: 0, y: 0, width: 430, height: 345)
        panel.layoutIfNeeded()
        let first = try XCTUnwrap(all.first { $0.accessibilityIdentifier == "editing.lineStart" })
        let last = try XCTUnwrap(all.first { $0.accessibilityIdentifier == "editing.delete" })
        let message = panel.notice.convert(panel.notice.bounds, to: panel)
        XCTAssertGreaterThan(first.convert(first.bounds, to: panel).minY - message.maxY, 6)
        XCTAssertTrue(panel.bounds.contains(last.convert(last.bounds, to: panel)))
        XCTAssertFalse(last.isEnabled)
        let empty = HostContext(document: document, before: "", after: "", selection: nil)
        let undo = try XCTUnwrap(all.first { $0.accessibilityIdentifier == "editing.undo" })
        panel.update(at: empty, hasText: false, access: false, undoHint: "Restore draft")
        XCTAssertFalse(panel.showsDeleteWarning)
        XCTAssertTrue(undo.isEnabled)
        XCTAssertFalse(panel.heading.isHidden)
        panel.update(at: empty, hasText: false, access: false, undoHint: nil)
        XCTAssertFalse(undo.isHidden)
        XCTAssertFalse(undo.isEnabled)
        let selection = HostContext(document: document, before: "က", after: "a", selection: "b")
        panel.update(at: selection, hasText: true, access: true, undoHint: nil)
        for id in ["copy", "paste", "delete"] + TextMovement.allCases.map(\.rawValue) {
            XCTAssertEqual(all.first { $0.accessibilityIdentifier == "editing." + id }?.isEnabled, false)
        }
        XCTAssertTrue(ToolbarAction.textEditing.needsProse)
        XCTAssertFalse(ToolbarAction.textEditing.requiresPro)
        XCTAssertNotNil(ToolbarAction.textEditing.image)
    }

    func testWorkspaceToolbarMigration() {
        let name = "Toolbar-" + UUID().uuidString
        let store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        store.set(["saved", "hide", "aloud", "translate"], forKey: "toolbarActions")
        store.set(["saved", "handwriting", "hide", "aloud", "translate"], forKey: "wideToolbarActions")
        for wide in [false, true] {
            XCTAssertEqual(ToolbarAction.load(wide: wide, from: store), ToolbarAction.defaults(wide: wide))
        }
        store.set(["saved", "hide", "translate"], forKey: "toolbarActions")
        XCTAssertEqual(ToolbarAction.load(wide: false, from: store), ToolbarAction.defaults(wide: false))
        ToolbarAction.save([.saved, .hide, .translate], wide: false, to: store)
        XCTAssertEqual(ToolbarAction.load(wide: false, from: store), [.saved, .hide, .translate])
        XCTAssertEqual(ToolbarAction.defaults(wide: false), [.saved, .hide, .refine, .translate])
        XCTAssertEqual(ToolbarAction.migrate(["readAloud", "translateNow", "refine", "translate"], wide: false),
                       [.readAloud, .translateNow, .refine, .translate])
        XCTAssertEqual(ToolbarAction.migrate(["saved", "hide", "aloud", "translate"], wide: false),
                       [.saved, .hide, .translate])
        XCTAssertEqual(ToolbarAction.migrate(["reader", "emoji", "aloud"], wide: false), [.translate, .emoji])
        XCTAssertTrue(ToolbarAction.migrate([], wide: true).isEmpty)
        for wide in [true, false] {
            let row: [ToolbarAction] = wide ? [.textEditing, .emoji, .saved, .translate, .hide] : [.hide, .textEditing]
            ToolbarAction.save(row, wide: wide, to: store)
            XCTAssertEqual(ToolbarAction.load(wide: wide, from: store), row)
            XCTAssertFalse(ToolbarAction.defaults(wide: wide).contains(.textEditing))
        }
        XCTAssertEqual(ToolbarAction.load(wide: true, from: store).first, .textEditing)
    }
    #endif

    func testLanguageMenuKeepsMainChoicesSeparateFromMore() {
        let my = CopiedTextLanguage.burmese
        XCTAssertEqual(CopiedTextLanguage.main, [my, .english, .thai, .japanese, .korean])
        let catalog = TranslationLanguages(supported: [my, .english, .thai, .chinese])
        XCTAssertEqual(CopiedTextLanguage.additionalLanguages(in: catalog), [.chinese])
        XCTAssertTrue(CopiedTextLanguage.additionalLanguages(in: .init(supported: [])).isEmpty)
        XCTAssertTrue(CopiedTextLanguage.proMore.contains(.chinese))
        XCTAssertTrue(CopiedTextLanguage.proMore.contains(TranslationTarget(rawValue: "hi")))
        XCTAssertEqual(CopiedTextLanguage.proMore.first { $0.rawValue == "ur" }?.name, "Urdu")
        XCTAssertFalse(CopiedTextLanguage.proMore.contains(where: CopiedTextLanguage.main.contains))
    }

    func testProUrduPreferenceKeepsOfflineTranslationAvailable() throws {
        let suite = "Translation-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("ur", forKey: TranslationTarget.lastUsedKey)
        XCTAssertEqual(TranslationTarget.preferred(in: defaults), .english)
        XCTAssertEqual(TranslationTarget.preferred(in: defaults, online: true), .urdu)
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
        let original = "က"
        let source = "I will be there in ten minutes.\n\nPlease wait for me."
        defer { UIPasteboard.general.items = [] }
        for hasDraft in [false, true] {
            if hasDraft { app.buttons["key.က"].tap() }
            let before = field.value as? String
            UIPasteboard.general.string = source
            // Quick Paste can collapse the shortcuts after the clipboard changes.
            menuChoice("Language Tools", in: app).tap()
            let preview = app.staticTexts["proPreview"]
            XCTAssertTrue(preview.waitForExistence(timeout: 6))
            XCTAssertNotEqual(preview.label, source)
            if hasDraft { XCTAssertEqual(preview.label, original) }
            let wand = app.buttons["proRefine"]
            XCTAssertTrue(wand.exists)
            XCTAssertFalse(wand.isEnabled)
            XCTAssertEqual(app.buttons["workspaceTranslate"].exists, hasDraft)
            XCTAssertFalse(app.buttons["proInsert"].exists)
            app.buttons["proPaste"].tap()
            wait(for: [expectation(for: NSPredicate(format: "label == %@", source), evaluatedWith: preview)], timeout: 6)
            XCTAssertTrue(app.buttons["workspaceListen"].isHittable)
            XCTAssertTrue(app.buttons["proInsert"].isHittable)
            XCTAssertFalse(wand.isEnabled)
            app.buttons["workspaceTranslate"].tap()
            let translated = app.staticTexts["translationPreview"]
            XCTAssertTrue(translated.waitForExistence(timeout: 25), app.debugDescription)
            XCTAssertTrue(MyanmarTypography.containsMyanmar(translated.label))
            XCTAssertTrue(translated.label.contains("\n\n"))
            XCTAssertTrue(app.buttons["workspaceListen"].isHittable)
            if hasDraft {
                app.buttons["workspaceListen"].tap()
                XCTAssertTrue(app.buttons["speechVoice"].waitForExistence(timeout: 5))
                XCTAssertTrue(translated.exists)
                XCTAssertTrue(app.buttons["proCopy"].isHittable)
                app.buttons["workspaceBack"].tap()
                XCTAssertTrue(translated.waitForExistence(timeout: 5))
            }
            XCTAssertTrue(app.buttons["proInsert"].isHittable)
            XCTAssertFalse(app.buttons["replaceTranslation"].exists)
            XCTAssertFalse(app.buttons["appendTranslation"].exists)
            app.buttons["proCopy"].tap()
            XCTAssertEqual(app.buttons["proCopy"].label, "Copied")
            app.buttons["workspaceUndo"].tap()
            XCTAssertEqual(preview.label, source)
            if hasDraft {
                app.buttons["workspaceUndo"].tap()
                XCTAssertEqual(preview.label, original)
                XCTAssertFalse(app.buttons["proInsert"].exists)
                XCTAssertFalse(wand.isEnabled)
                UIPasteboard.general.string = source
                app.buttons["proPaste"].tap()
                wait(for: [expectation(for: NSPredicate(format: "label == %@", source), evaluatedWith: preview)], timeout: 6)
                restoreOriginalDraft(in: app)
                XCTAssertEqual(preview.label, original)
                app.buttons["workspaceUndo"].tap()
                XCTAssertEqual(preview.label, source)
                XCTAssertEqual(app.buttons["proInsert"].label, "Insert")
            } else {
                app.buttons["workspaceUndo"].tap()
                XCTAssertFalse(app.buttons["workspaceUndo"].isEnabled)
                XCTAssertTrue(app.buttons["proInsert"].waitForNonExistence(timeout: 3))
                XCTAssertFalse(app.buttons["workspaceListen"].isEnabled)
            }
            app.buttons["cancelTranslation"].tap()
            XCTAssertEqual(field.value as? String, before)
        }
    }
}
#endif
