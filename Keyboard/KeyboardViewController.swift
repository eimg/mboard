import UIKit
import SwiftUI
import notify

private extension EnglishFieldLayout {
    init(_ keyboardType: UIKeyboardType?) {
        switch keyboardType {
        case .emailAddress: self = .email
        case .URL: self = .url
        case .twitter: self = .social
        case .decimalPad: self = .decimal
        case .numbersAndPunctuation, .numberPad, .asciiCapableNumberPad: self = .numbers
        default: self = .text
        }
    }
}

extension UITextInputTraits {
    var addressField: AddressField? {
        guard permitsDictationInput else { return nil }
        if keyboardType == .emailAddress || textContentType == .emailAddress { return .email }
        if keyboardType == .URL || textContentType == .URL { return .url }
        return .prose
    }

    var personalContact: Bool {
        switch textContentType {
        case .name, .givenName, .middleName, .familyName, .namePrefix, .nameSuffix, .nickname,
             .fullStreetAddress, .streetAddressLine1, .streetAddressLine2, .addressCity, .addressState,
             .addressCityAndState, .sublocality, .postalCode, .countryName: return true
        default: return false
        }
    }

    var permitsPersonalSuggestions: Bool { addressField == .prose }

    var permitsDictationInput: Bool {
        guard isSecureTextEntry != true else { return false }
        switch keyboardType {
        case .phonePad, .namePhonePad, .numbersAndPunctuation, .numberPad, .decimalPad, .asciiCapableNumberPad: return false
        default: break
        }
        if #available(iOS 17.0, *) {
            switch textContentType {
            case .creditCardSecurityCode, .creditCardExpiration, .creditCardExpirationMonth, .creditCardExpirationYear,
                 .creditCardName, .creditCardGivenName, .creditCardMiddleName, .creditCardFamilyName: return false
            default: break
            }
        }
        switch textContentType {
        case .username, .password, .newPassword, .oneTimeCode, .creditCardNumber, .telephoneNumber:
            return false
        default: return true
        }
    }
}

@MainActor
private final class EnglishWordCompletions {
    private let checker = UITextChecker()
    private let language: String?
    private let cache = NSCache<NSString, NSArray>()

    init() {
        let available = UITextChecker.availableLanguages
        language = available.first { $0 == "en_US" } ?? available.first { $0 == "en" || $0.hasPrefix("en_") }
        cache.countLimit = 96
    }

    func guesses(for word: String) -> [String] {
        guard word.count >= 3, let language else { return [] }
        let range = NSRange(location: 0, length: word.utf16.count)
        let misspelled = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0,
                                                       wrap: false, language: language)
        guard misspelled == range else { return [] }
        return Array((checker.guesses(forWordRange: range, in: word, language: language) ?? []).prefix(12))
    }

    func words(for prefix: String) -> [String] {
        guard !prefix.isEmpty, let language else { return [] }
        if let saved = cache.object(forKey: prefix as NSString) as? [String] { return saved }
        let range = NSRange(location: 0, length: prefix.utf16.count)
        let words = Array((checker.completions(forPartialWordRange: range, in: prefix, language: language) ?? []).prefix(16))
        if !words.isEmpty { cache.setObject(words as NSArray, forKey: prefix as NSString) }
        return words
    }
}

private final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

private final class ToolbarChevron: UIButton {
    override func layoutSubviews() {
        super.layoutSubviews()
        // Move only the glyph. The button still owns its whole compact slot.
        imageView?.center.x = bounds.midX + 10
    }
}

final class KeyboardViewController: UIInputViewController {
    private let board = UIView()
    private let touchSurface = UIView()
    private let contentTopInset = KeyboardSizing.topInset
    private let keyArea = TypingKeyArea()
    private let toolbar = UIStackView()
    private lazy var toolbarHeight = toolbar.heightAnchor.constraint(equalToConstant: KeyboardSizing.toolbarHeight)
    private let typingRows = UIStackView()
    private let emojiRow = EmojiRow()
    private var emojiRowEnabled = false
    private let rows = UIStackView()
    private let bottom = UIStackView()
    private var bottomHeight: NSLayoutConstraint?
    private var toolbarActions = ToolbarAction.load(wide: false)
    private var actionButtons = [ToolbarAction: UIButton]()
    private enum ShortcutLayout { case idle, paste, wideSuggestions }
    private var shortcutLayout = ShortcutLayout.idle
    private var actionWidths = [NSLayoutConstraint]()
    private var visibleActions = [ToolbarAction]()
    private static var copyWindow = QuickPasteWindow()
    private var quickPaste: QuickPasteTarget?
    private var pasteExpiry: Timer?
    private var pasteMonitor: Timer?
    private var pasteCount: Int?
    private var savedTextUndo = KeyboardEditUndo()
    private let expandToolbarButton = ToolbarChevron(type: .system)
    // A meter refresh must not reopen a dismissed recording strip.
    private var stripDismissed = false
    private var onlineAnchor: HostContext?
    private var onlineSession = 0
    private var displayedProMic = false
    private var readAloud: ReadAloud?
    private let suggestionSlot = UIView()
    private var wideToolbar = false
    private let speechButton = UIButton(type: .system)
    private lazy var micHold: UILongPressGestureRecognizer = {
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdMic(_:)))
        // Finger drift inside the button must not fail the hold and send an online tap.
        // Check the actual button bounds when the gesture fires and on release.
        hold.allowableMovement = .greatestFiniteMagnitude
        return hold
    }()
    private var offlineHold: (anchor: HostContext, hint: UILabel)?
    private let micOnlineDot = UIView()

    private func addMicOnlineDot() {
        let dot = micOnlineDot
        let diameter: CGFloat = 4
        dot.layer.cornerRadius = diameter / 2
        dot.isHidden = true
        dot.isUserInteractionEnabled = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        speechButton.addSubview(dot)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: diameter),
            dot.heightAnchor.constraint(equalToConstant: diameter),
            dot.centerXAnchor.constraint(equalTo: speechButton.centerXAnchor, constant: 8),
            dot.centerYAnchor.constraint(equalTo: speechButton.centerYAnchor, constant: -9)
        ])
    }
    private let speechPreview = SuggestionButton(type: .system)
    private enum InlineNotice: Equatable {
        case dictation(String)
        case paste(String, UUID)

        var message: String {
            switch self {
            case let .dictation(text), let .paste(text, _): return text
            }
        }
    }
    private var inlineNotice: InlineNotice? {
        didSet {
            if inlineNotice != nil && inlineNotice != oldValue { stripDismissed = false }
        }
    }
    private var editUndo = KeyboardEditUndo()
    private var displayedUndoID: UUID?
    private let speechProgress = UIActivityIndicatorView(style: .medium)
    private var speechWaveform = SpeechWaveform()
    private let directSession = DirectDictationSession.shared
    private var localVoice: LocalDictation { directSession.voice }
    private var directVoiceEnabled = false
    private var directResult: DirectDictationResult {
        get { directSession.result }
        set { directSession.result = newValue }
    }
    private enum SpeechAction: Equatable {
        case setup, localStart, localCancel, localStop
        case start(session: UUID, previous: UUID?)
        case stop(session: UUID, phrase: UUID)

        init?(_ state: DictationBridge.State?) {
            guard let state, state.microphoneReleased != true else { self = .setup; return }
            switch state.phase {
            case .listening:
                guard let id = state.phrase else { return nil }
                self = .stop(session: state.session, phrase: id)
            case .finishing:
                return nil
            case .ready, .finished, .failed:
                self = .start(session: state.session, previous: state.phrase)
            }
        }
    }
    private var displayedSpeechAction: SpeechAction? {
        didSet {
            if oldValue != displayedSpeechAction, speechButton.isTracking {
                speechButton.cancelTracking(with: nil)
            }
        }
    }
    private var pendingSpeechStart: DictationBridge.Command?
    private var pendingShortcutReservation: DictationBridge.ShortcutReservation?
    private lazy var speechBridge = DictationBridge.shared
    private var hostIsActive = true
    private var translationObserver: Int32?
    private var lastSetupNotice: Date?
    private var translationNotice: String?
    private var translationNoticeAnchor: HostContext?
    private var translationNoticeTimer: Timer?
    private var translationStatus: String? {
        if translationRequest != nil && translationPanel == nil { return "ဘာသာပြန်နေသည်…" }
        return translationNotice
    }
    private var translationRequest: TranslationBridge.Request?
    private var translationAnchor: HostContext?
    private var reviewedDraft: TranslationField?
    private var stopReading = false
    private var installingLanguage = false
    private var reviewDeadline = Date.distantFuture
    private var applyingFieldEdit = false
    private var fieldIndicator: Task<Void, Never>?
    private var translationCaretTask: Task<Void, Never>? {
        didSet {
            fieldIndicator?.cancel()
            fieldIndicator = nil
            if translationCaretTask != nil && translationPanel == nil && toolPanel == nil {
                clearSuggestions()
                updateToolbarLayout()
                let applying = applyingFieldEdit
                fieldIndicator = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(applying ? 300 : 400))
                    guard let self, !Task.isCancelled, self.translationPanel == nil else { return }
                    self.showTranslationActivity(applying: applying)
                }
            } else if translationCaretTask == nil {
                applyingFieldEdit = false
                if translationRequest == nil { removeTranslationPanel() }
            }
        }
    }
    private var translationPanel: UIView?
    private var reviewGrowth: CGFloat = 0
    private var reviewTop: NSLayoutConstraint?
    private var reviewStartHeight: CGFloat?
    private var translationExpanded = false
    private var directTranslation: UIViewController?
    private var translationTimeout: Timer?
    private var shortcutObserver: Int32?
    private var speechObserver: Int32?
    private var speechTimeout: Timer?
    private var speechAnchor: HostContext?
    private var lastShortcutInsertion: (phrase: UUID, undo: UUID)?
    private var visibleSpeechContext: HostContext?
    private var speechContextSince = Date.distantFuture
    private var observedExternalPhrase: UUID?
    private var observingSpeech = false
    private var speechAccess = false
    private var speechFieldAllowed = false
    private var menuAllowsProse = false
    private var displayedPendingPhrase: UUID?
    private var speechRequest: (session: UUID, phrase: UUID)?
    private let candidates = SuggestionRow()
    private weak var highlightedSuggestion: UIButton?
    private var theme = KeyboardTheme.current
    private let typingBackdrop = ThemePhotoBackdrop()
    private let menuMark = UIImageView(image: UIImage(named: "MBoardMark"))
    private lazy var markWidth = menuMark.widthAnchor.constraint(equalToConstant: 25)
    private lazy var chevronEdge = menuChevron.trailingAnchor.constraint(equalTo: menuButton.centerXAnchor, constant: 18)
    private let menuChevron = UIImageView(image: UIImage(systemName: "chevron.down",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 6, weight: .medium)))
    private var themeBehindToolbar = false
    private lazy var backdropAtKeys = typingBackdrop.topAnchor.constraint(equalTo: typingRows.topAnchor, constant: -KeyboardSizing.toolbarSpacing / 2)
    private lazy var backdropAtTop = typingBackdrop.topAnchor.constraint(equalTo: toolbar.topAnchor, constant: -contentTopInset)
    private let menuButton = UIButton(type: .system)
    private var height: NSLayoutConstraint?
    private var keyAreaTop: NSLayoutConstraint?
    private lazy var keysLeft = keyArea.leftAnchor.constraint(equalTo: board.safeAreaLayoutGuide.leftAnchor)
    private lazy var keysRight = keyArea.rightAnchor.constraint(equalTo: board.safeAreaLayoutGuide.rightAnchor)
    private lazy var keysBottom = keyArea.bottomAnchor.constraint(equalTo: board.safeAreaLayoutGuide.bottomAnchor, constant: -4)
    private var landscape: Bool {
        guard let bounds = view.window?.windowScene?.coordinateSpace.bounds else { return false }
        return bounds.width > bounds.height
    }
    private var pickerBottom: NSLayoutConstraint?
    private var isSearchingEmoji = false {
        didSet {
            toolbar.isHidden = isSearchingEmoji
        }
    }
    private var emojiTarget: EmojiInputTarget?
    private var isInsertingEmoji = false
    private var enabledLayouts = TypingLayout.primary
    private var activeLayout = TypingLayout.burmese
    private var regional: RegionalLanguage? { isSearchingEmoji ? nil : activeLayout.extra }
    // Ta’ang and Pa’O share Burmese editing rules while keeping their own
    // layout identity for switching and suggestions.
    private var usesBurmeseComposition: Bool { regional?.composer == nil }
    private var typingCode: String {
        switch regional {
        case .taAng: return "und-Mymr-x-taang"
        case .paO: return "blk"
        default: return regional?.rawValue ?? language.rawValue
        }
    }
    private var rowGeometry: Language {
        regional?.fourRows == false ? .english : language
    }
    private var typingLayouts: [TypingLayout] { isSearchingEmoji ? TypingLayout.primary : enabledLayouts }
    private var showsSwitch: Bool { typingLayouts.count > 1 }

    private func adjacentLayout(previous: Bool = false) -> TypingLayout {
        let layouts = typingLayouts
        let index = layouts.firstIndex { $0.language == language && $0.extra == regional } ?? 0
        return layouts[(index + (previous ? layouts.count - 1 : 1)) % layouts.count]
    }

    private var emojiSearchLanguage = Language.burmese
    private var language: Language {
        isSearchingEmoji ? emojiSearchLanguage : activeLayout.language
    }
    private var capitalizationStyle = KeyboardPreferences.defaultCapitalization
    private var addressRun = AddressRun()
    private var addressRequest: (AddressQuery, HostContext)?
    private var addressSuggestions: Bool { UserDefaults.standard.object(forKey: "addressSuggestions") as? Bool ?? true }
    private var rememberAddresses: Bool { UserDefaults.standard.object(forKey: "rememberAddresses") as? Bool ?? true }
    private var emojiSuggestions: Bool { UserDefaults.standard.object(forKey: "emojiSuggestions") as? Bool ?? true }
    private var wordLearning: Bool { UserDefaults.standard.object(forKey: "wordLearning") as? Bool ?? true }
    private var personalize: Bool { draftSession == nil && wordLearning && !activeProxy.personalContact && activeProxy.permitsPersonalSuggestions }
    private var wordSuggestions = UserDefaults.standard.object(forKey: "wordSuggestions") as? Bool ?? true
    private var autoTextReplacement = UserDefaults.standard.bool(forKey: TextReplacements.automaticPreferenceKey)
    private var automaticReplacement = AutomaticTextReplacement()
    private var automaticUndoProbe: HostContext?
    private var automaticUndoTask: Task<Void, Never>?
    private var automaticUndoReturn: (() -> Void)?
    private var afterCaretAdjustment: [(document: UUID?, action: () -> Void)] = []
    private var manualShiftContext: HostContext?
    private var caseChoice: EnglishCaseChoice?
    private var shift = false
    private var capsLockDocument: UUID?
    private var cursorDrag: SpacebarCursorDrag?
    private var cursorMoveTask: Task<Void, Never>?
    private var queuedCursorSteps: [Int] = []
    private var isMovingCursor: Bool { cursorDrag != nil || cursorMoveTask != nil }
    private var doubleSpace = DoubleSpaceShortcut()
    private var deferredSpace = DeferredEnglishSpace()
    private var typingHistory = TypingHistory()
    private var pendingPick: (() -> Void)?
    private var settlePick: Task<Void, Never>?
    private var settleWord: Task<Void, Never>?
    private var typedOnSymbols = false
    private enum SymbolPage { case first, more, numpad }
    private var symbolPage: SymbolPage?
    private static let numpadDigitsKey = "numpadMyanmarDigits"
    private var myanmarDigits = false
    private var editor = BurmeseHostEditor()
    private var editHost: ProxyEditHost { ProxyEditHost(proxy: activeProxy) }
    private var hapticMode = HapticMode.everyKeypress
    private var tapSound = TapSound.off
    private var tapSoundVolume = TapSoundVolume.normal
    private var companionUsingMicrophone = false
    private var correctsAA = false
    private var alternateGesture = AlternateGesture.longPress
    private enum TapTarget {
        case composition(BurmeseComposition)
        case literal
        case search(EmojiPicker.QuerySnapshot, result: String)
    }
    private struct RecentLetterTap {
        let key: KeyButton
        let letter: LetterKey
        let context: HostContext
        let target: TapTarget
        let deadline: TimeInterval
    }
    private var recentTap: RecentLetterTap?
    private var recentTapTimer: Timer?
    private var longPressDelay = LongPressDelay.short
    private lazy var keyFeedback = KeyboardHaptics(view: board)
    private var hapticStrength = HapticStrength.gentle
    private var numberRow = false
    private var paliSanskrit = false
    private var keyboardScale = KeyboardScale()
    private var sizeDraft: KeyboardScale?
    // Keep the original panel alive but remove it from routing while the keys
    // belong to a local document. The host proxy is only used to verify ownership.
    @MainActor private struct DraftSession {
        let view: InlineDraftView
        let parent: KeyboardToolPanel
        let host: UUID
        let item: SavedText?
        let adding: Bool
        let top: NSLayoutConstraint
        let height: NSLayoutConstraint
        let paste = PreviewPaste()
    }
    private var draftSession: DraftSession?
    private var activeProxy: UITextDocumentProxy {
        if let draftSession { return draftSession.view.document }
        return textDocumentProxy
    }

    private func editDraft(_ text: String, item: SavedText? = nil, adding: Bool = false) {
        guard draftSession == nil, let parent = toolPanel, let host = toolDocument,
              host == HostContext.identifier(textDocumentProxy) else { return }
        let draft = InlineDraftView(text: text, name: item?.title,
                                    caption: item == nil ? "Edit preview" : adding ? "Add text" : "Edit text",
                                    previewLimit: (parent as? WorkspacePanel)?.previewLimit ?? .keyboard)
        resetDraftInput()
        parent.isHidden = true
        toolPanel = nil
        toolDocument = nil
        // As in EmojiPicker, iOS needs painted pixels to forward taps through clear padding.
        draft.backgroundColor = touchSurface.backgroundColor
        draft.translatesAutoresizingMaskIntoConstraints = false
        board.addSubview(draft)
        KeyboardPanelLayout.center(draft, in: board.safeAreaLayoutGuide, maximum: KeyboardPanelLayout.readingWidth)
        let top = draft.topAnchor.constraint(equalTo: board.topAnchor)
        let height = draft.heightAnchor.constraint(equalToConstant: 180)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([top, height])
        draftSession = DraftSession(view: draft, parent: parent, host: host, item: item,
                                    adding: adding, top: top, height: height)
        draft.focus = { [weak self] document, offset in self?.focusDraft(document, at: offset) }
        draft.finish = { [weak self, weak draft] save in
            guard let self, let draft, draftSession?.view === draft else { return }
            leaveDraft(save: save)
        }
        showDraftKeys()
    }

    private func resetDraftInput() {
        cancelGestures()
        interruptAutomaticUndo()
        cancelOfflineHold()
        cancelDirectVoice()
        directResult.reset()
        speechRequest = nil
        speechAnchor = nil
        visibleSpeechContext = nil
        pendingPick = nil
        finishComposition()
        editor = BurmeseHostEditor()
        finishTypingHistory()
        clearRecentTap()
        clearSuggestions()
        clearQuickPaste()
        clearSavedTextUndo()
        editUndo.clear()
        deferredSpace = DeferredEnglishSpace()
        doubleSpace = DoubleSpaceShortcut()
        caseChoice = nil
        manualShiftContext = nil
    }

    private func focusDraft(_ document: InlineDocument, at offset: Int? = nil) {
        guard let draft = draftSession?.view, toolPanel == nil,
              draft.title === document || draft.body === document else { return }
        resetDraftInput()
        draftSession?.paste.cancel()
        draft.document = document
        if let offset { document.move(to: offset) }
        showDraftKeys()
    }

    private func showDraftKeys() {
        guard let session = draftSession else { return }
        if keyArea.isHidden {
            reviewStartHeight = board.bounds.height
            reviewTop = session.top
        }
        session.view.typing = true
        setTypingHidden(false)
        refreshInputTarget()
    }

    private func refreshInputTarget() {
        updateHostLayout(document: HostContext.identifier(activeProxy), rebuildKeys: true)
        configureSettingsMenu()
        updateKeyboardHeight()
        trackSpeechContext(editHost.context)
        refreshDictation()
        updateSuggestions(force: true)
    }

    private func hideDraftKeys() {
        guard let draft = draftSession?.view, draft.typing, toolPanel == nil, !isMovingCursor else { return }
        cancelGestures()
        finishComposition()
        if localVoice.phase != .idle { cancelDirectVoice() }
        // Suggestions sit above the key area and can otherwise cover the draft header.
        clearSuggestions()
        draft.typing = false
        reviewStartHeight = nil
        setTypingHidden(true)
        updateKeyboardHeight()
    }

    private func leaveDraft(save: Bool, discard: Bool = false) {
        guard let session = draftSession else { return }
        let view = session.view
        if !discard {
            guard hostIsActive, session.host == HostContext.identifier(textDocumentProxy),
                  textDocumentProxy.permitsDictationInput else { leaveDraft(save: false, discard: true); return }
            guard toolPanel == nil, !isMovingCursor, automaticUndoTask == nil else { return }
        }
        finishComposition()
        if save {
            if var item = session.item, let library = session.parent as? SavedTextPanel {
                item.title = view.title.text
                item.text = view.body.text
                guard item.valid else { view.warn("Enter text to save"); return }
                guard hasFullAccess else { view.warn("Save needs Full Access"); return }
                do {
                    try library.commit(item, adding: session.adding)
                } catch SavedTextStore.Failure.stale {
                    view.warn("Library changed\nCopy before closing")
                    return
                } catch {
                    view.warn("Save failed\nRetry or copy text")
                    return
                }
            } else if let workspace = session.parent as? WorkspacePanel,
                      !workspace.acceptsEdit(view.body.text) {
                view.warn("Shorten the preview\nand try again"); return
            }
        }
        session.paste.cancel()
        closeEmoji()
        closeTool()
        resetDraftInput()
        view.removeFromSuperview()
        draftSession = nil
        reviewTop = nil
        reviewStartHeight = nil
        toolPanel = session.parent
        toolDocument = session.host
        session.parent.isHidden = false
        setTypingHidden(true)
        refreshInputTarget()
        if discard { closeTool(); return }
        (session.parent as? SavedTextPanel)?.endEditingItem(save ? session.item?.id : nil)
        (session.parent as? WorkspacePanel)?.resumeEditing(save ? view.body.text : nil)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func draftMenu(_ session: DraftSession) -> UIMenu {
        let draft = session.view
        let current = { [weak self, weak draft] in
            guard let self, let draft else { return false }
            return draftSession?.view === draft && toolPanel == nil && hostIsActive
        }
        var actions = [UIAction]()
        if session.item != nil && draft.document === draft.body && textDocumentProxy.permitsPersonalSuggestions {
            actions.append(UIAction(title: "Language Tools", image: UIImage(systemName: "text.bubble")) { [weak self] _ in
                if current() { self?.openWorkspace() }
            })
        }
        if hasFullAccess {
            let label = draft.document === draft.title ? "Copy title" : "Copy text"
            actions.append(UIAction(title: label, image: UIImage(systemName: "doc.on.doc")) { [weak self, weak draft] _ in
                guard let self, let draft, current(), hasFullAccess else { return }
                session.paste.cancel()
                guard draft.document.hasText else { draft.warn("Nothing to copy"); return }
                let clipboard = UIPasteboard.general
                let before = clipboard.changeCount
                clipboard.string = draft.document.text
                draft.warn(clipboard.changeCount == before ? "Copy failed. Try again." : "Copied")
            })
            actions.append(UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in
                guard let self, current(), hasFullAccess else { return }
                let anchor = editHost.context
                session.paste.load(UIPasteboard.general.itemProviders) { [weak self] value in
                    guard let self, current(), editHost.context == anchor, hasFullAccess, !isSearchingEmoji,
                          emojiPicker == nil else { return }
                    guard let value, !value.isEmpty else { draftSession?.view.warn("Copy one text item"); return }
                    guard draftSession?.view.document.canPaste(value) == true else { return }
                    insertLiteral(value)
                }
            })
        }
        actions.append(UIAction(title: InkModel.title, image: UIImage(systemName: "pencil.tip")) { [weak self] _ in
            if current() { self?.openHandwriting() }
        })
        actions.append(UIAction(title: "Emoji", image: UIImage(systemName: "face.smiling")) { [weak self] _ in
            if current() { self?.openEmoji() }
        })
        actions.append(UIAction(title: "Hide typing keys", image: UIImage(systemName: "keyboard.chevron.compact.down")) { [weak self] _ in
            if current() { self?.hideDraftKeys() }
        })
        return UIMenu(children: actions)
    }

    private var toolPanel: KeyboardToolPanel?
    private var toolDocument: UUID?
    private var showKeyAlternatives = false
    private var publishedLegacyPreferences = false
    private var englishNumberKeys = [KeyButton]()
    private var englishLetters = [KeyButton]()
    private weak var englishShiftButton: KeyButton?
    private var emojiPicker: EmojiPicker?
    private let keyPopup = KeyPopup()
    private weak var languageMenu: LanguageMenu?
    private var repeatingDelete: Timer?
    private struct SuggestionRequest: Equatable {
        let context: HostContext
        let language: Language
        let regional: RegionalLanguage?
        let allCaps: Bool
        let prediction: NextWordContext?
        let capitalizePrediction: Bool
    }
    private var suggestionRequest: SuggestionRequest?
    private var lastSuggestionContext: HostContext?
    private var dismissedSuggestionsAt: HostContext?
    // UIKit can expose only the first letter after a sentence boundary, then
    // report an empty field when that letter is deleted. Never infer draft text.
    private var clippedDraftCaret: HostContext?
    private var lookup: Task<Void, Never>?
    private var cachedEnglishCompletions: EnglishWordCompletions?
    private var englishCompletions: EnglishWordCompletions {
        if let cachedEnglishCompletions { return cachedEnglishCompletions }
        let completions = EnglishWordCompletions()
        cachedEnglishCompletions = completions
        return completions
    }
    private var textReplacements = TextReplacements()
    private var lexiconRequest: UUID?
    private var previousSwitchRequirement: Bool?
    private weak var returnButton: KeyButton?
    private var currentReturnKey: UIReturnKeyType?
    private var fieldDocument: UUID?
    private var fieldLayout = EnglishFieldLayout.text

    private var initialSymbolPage: SymbolPage? {
        language == .english && !isSearchingEmoji && fieldLayout.startsOnSymbols ? .first : nil
    }

    private func updateHostLayout(document: UUID?, rebuildKeys: Bool = false) {
        updateReturnAvailability()
        let layout = EnglishFieldLayout(activeProxy.keyboardType)
        let fieldChanged = document != nil && document != fieldDocument
        let layoutChanged = layout != fieldLayout
        if fieldChanged {
            languageMenu?.removeFromSuperview()
            if repeatingDelete != nil { cancelGestures() }
        }
        if let document { fieldDocument = document }
        fieldLayout = layout
        if language == .english || symbolPage == .numpad, !isSearchingEmoji, fieldChanged || layoutChanged {
            symbolPage = initialSymbolPage
            typedOnSymbols = false
            doubleSpace = DoubleSpaceShortcut()
            manualShiftContext = nil
            shift = language == .english && symbolPage == nil && englishShift(for: HostContext(activeProxy))
            rebuild()
        } else if rebuildKeys || currentReturnKey != activeProxy.returnKeyType {
            rebuild()
        } else if emojiRowEnabled && (fieldChanged || layoutChanged) {
            updateKeyboardHeight()
        }
    }

    // UIKit can configure the system strip before it loads the extension view.
    override init(nibName: String?, bundle: Bundle?) {
        super.init(nibName: nibName, bundle: bundle)
        hasDictationKey = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        hasDictationKey = true
    }

    override func loadView() {
        inputView = KeyboardInputView(frame: .zero, inputViewStyle: .default)
    }

    deinit {
        // UIKit can retain the input view after releasing its controller.
        // Detach only our layout, after teardown, without capturing the controller.
        DispatchQueue.main.async { [board] in board.removeFromSuperview() }
    }

    private func bindDirectVoice() {
        directSession.onChange = { [weak self] in
            if self?.localVoice.isOnline != true { self?.onlineAnchor = nil }
            self?.refreshDictation()
        }
        directSession.onMeterChange = { [weak self] in self?.updateDirectVoiceWaveform() }
        directSession.onPreviewChange = { [weak self] in self?.updateDirectVoicePreview() }
        directSession.onFailure = { [weak self] message, _ in
            guard let self else { return }
            guard self.hostIsActive, self.permitsDictation else { return }
            self.showDictationNotice(message)
        }
        directSession.onResult = { [weak self] phrase in
            guard let self else { return }
            if !self.editor.isMarked,
               let accepted = self.directResult.take(phrase, at: HostContext(self.activeProxy),
                    eligible: self.canInsertDictation && self.observesCurrentCaret, automatically: true) {
                self.insertRecognizedText(accepted)
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NotificationCenter.default
        for name in [Notification.Name.NSExtensionHostWillResignActive, .NSExtensionHostDidEnterBackground] {
            center.addObserver(self, selector: #selector(hostBecameInactive), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(hostBecameActive), name: .NSExtensionHostDidBecomeActive, object: nil)
        for name in [UIPasteboard.changedNotification, UIPasteboard.removedNotification] {
            center.addObserver(self, selector: #selector(clipboardChanged(_:)), name: name, object: nil)
        }
        board.translatesAutoresizingMaskIntoConstraints = false
        board.clipsToBounds = true
        view.addSubview(board)
        emojiRow.isHidden = true
        emojiRow.distribution = .fillEqually
        let stripHeight = emojiRow.heightAnchor.constraint(equalToConstant: KeyboardSizing.emojiRowHeight)
        stripHeight.priority = UILayoutPriority(999)
        stripHeight.isActive = true
        emojiRow.onSelect = { [weak self] value in self?.typeEmoji(value) }
        keyArea.addArrangedSubview(emojiRow)
        keyArea.addArrangedSubview(toolbar)
        // Keep the toolbar's normal top padding and suggestion targets below the native emoji strip.
        keyArea.setCustomSpacing(contentTopInset, after: emojiRow)
        typingRows.axis = .vertical
        typingRows.isLayoutMarginsRelativeArrangement = true
        typingRows.insetsLayoutMarginsFromSafeArea = false
        typingRows.directionalLayoutMargins = .zero
        typingRows.addArrangedSubview(rows)
        typingRows.addArrangedSubview(bottom)
        keyArea.addArrangedSubview(typingRows)
        bottom.spacing = KeyboardSizing.columnSpacing
        // iOS needs painted pixels to forward taps in key gaps and at the edges
        // of suggestions. Paint once beneath the whole keyboard and its theme.
        touchSurface.isUserInteractionEnabled = false
        touchSurface.backgroundColor = UIColor.systemGray5.withAlphaComponent(0.015)
        touchSurface.translatesAutoresizingMaskIntoConstraints = false
        board.addSubview(touchSurface)
        keyArea.axis = .vertical
        keyArea.alignment = .center
        keyArea.spacing = KeyboardSizing.toolbarSpacing
        keyArea.translatesAutoresizingMaskIntoConstraints = false
        typingBackdrop.isUserInteractionEnabled = false
        typingBackdrop.translatesAutoresizingMaskIntoConstraints = false
        board.addSubview(typingBackdrop)
        board.addSubview(keyArea)
        typingBackdrop.constrainToolbarShade(bottom: typingRows.topAnchor, offset: -KeyboardSizing.toolbarSpacing / 2)
        let top = keyArea.topAnchor.constraint(equalTo: board.topAnchor, constant: contentTopInset)
        keyAreaTop = top
        // Allow the vertical stack to collapse the toolbar during emoji search.
        toolbarHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            board.leadingAnchor.constraint(equalTo: view.leadingAnchor), board.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            board.topAnchor.constraint(equalTo: view.topAnchor), board.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            touchSurface.leadingAnchor.constraint(equalTo: board.leadingAnchor),
            touchSurface.trailingAnchor.constraint(equalTo: board.trailingAnchor),
            touchSurface.topAnchor.constraint(equalTo: keyArea.topAnchor, constant: -contentTopInset),
            touchSurface.bottomAnchor.constraint(equalTo: board.safeAreaLayoutGuide.bottomAnchor),
            typingBackdrop.leadingAnchor.constraint(equalTo: board.leadingAnchor),
            typingBackdrop.trailingAnchor.constraint(equalTo: board.trailingAnchor),
            backdropAtKeys,
            typingBackdrop.bottomAnchor.constraint(equalTo: board.safeAreaLayoutGuide.bottomAnchor),
            keysLeft, keysRight, top, keysBottom,
            toolbar.widthAnchor.constraint(equalTo: keyArea.widthAnchor, constant: -2 * ToolbarAction.edgeInset),
            typingRows.widthAnchor.constraint(equalTo: keyArea.widthAnchor, constant: -8),
            emojiRow.widthAnchor.constraint(equalTo: typingRows.widthAnchor),
            toolbarHeight
        ])
        rows.axis = .vertical
        rows.distribution = .fillEqually
        let mark = menuMark
        mark.translatesAutoresizingMaskIntoConstraints = false
        mark.layer.cornerRadius = 6
        mark.layer.cornerCurve = .continuous
        mark.clipsToBounds = true
        mark.isUserInteractionEnabled = false
        menuButton.addSubview(mark)
        menuButton.accessibilityLabel = "MBoard Menu"
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.preferredMenuElementOrder = .fixed
        menuChevron.translatesAutoresizingMaskIntoConstraints = false
        menuButton.addSubview(menuChevron)
        toolbar.addArrangedSubview(menuButton)
        suggestionSlot.isHidden = true
        speechPreview.translatesAutoresizingMaskIntoConstraints = false
        speechPreview.setPreferredSymbolConfiguration(.init(pointSize: 15, weight: .regular), forImageIn: .normal)
        suggestionSlot.addSubview(speechPreview)
        speechPreview.isHidden = true
        speechPreview.titleLabel?.lineBreakMode = .byTruncatingHead
        speechPreview.titleLabel?.font = .preferredFont(forTextStyle: .callout)
        speechPreview.addAction(UIAction { [weak self] _ in
            guard let self, self.inlineNotice == nil, self.translationStatus == nil else { return }
            if let id = self.displayedUndoID { self.undoKeyboardEdit(id) }
            else { self.acceptPendingDictation() }
        }, for: .touchUpInside)
        speechProgress.isUserInteractionEnabled = false
        speechProgress.translatesAutoresizingMaskIntoConstraints = false
        speechButton.addSubview(speechProgress)
        NSLayoutConstraint.activate([
            speechProgress.centerXAnchor.constraint(equalTo: speechButton.centerXAnchor),
            speechProgress.centerYAnchor.constraint(equalTo: speechButton.centerYAnchor),
            speechPreview.leadingAnchor.constraint(equalTo: suggestionSlot.leadingAnchor),
            speechPreview.trailingAnchor.constraint(equalTo: suggestionSlot.trailingAnchor),
            speechPreview.topAnchor.constraint(equalTo: suggestionSlot.topAnchor),
            speechPreview.bottomAnchor.constraint(equalTo: suggestionSlot.bottomAnchor)
        ])
        speechButton.setImage(UIImage(systemName: "mic"), for: .normal)
        speechButton.setPreferredSymbolConfiguration(.init(pointSize: 18, weight: .regular), forImageIn: .normal)
        speechButton.accessibilityLabel = "Dictation setup"
        speechButton.accessibilityIdentifier = "speechMic"
        micHold.isEnabled = false
        speechButton.addGestureRecognizer(micHold)
        addMicOnlineDot()
        speechPreview.accessibilityIdentifier = "speechPreview"
        speechButton.addAction(UIAction { [weak self] _ in self?.tapDictation() }, for: .touchUpInside)
        toolbar.addArrangedSubview(suggestionSlot)
        for action in ToolbarAction.allCases {
            let button = UIButton(type: .system)
            button.setImage(action.image, for: .normal)
            button.accessibilityLabel = action.details.title
            button.accessibilityIdentifier = action.details.id
            setCustomizeAction(action, on: button)
            button.addAction(UIAction { [weak self] _ in self?.performToolbarAction(action) }, for: .touchUpInside)
            button.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(holdTool(_:))))
            button.isHidden = true
            actionButtons[action] = button
            toolbar.addArrangedSubview(button)
        }
        sizeToolbarIcons()
        expandToolbarButton.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        expandToolbarButton.setPreferredSymbolConfiguration(.init(pointSize: 16, weight: .regular), forImageIn: .normal)
        expandToolbarButton.accessibilityLabel = "Show toolbar"
        expandToolbarButton.accessibilityIdentifier = "expandToolbar"
        expandToolbarButton.isHidden = true
        expandToolbarButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            playKeyFeedback()
            if quickPaste != nil {
                dismissQuickPaste()
                updateToolbarLayout()
                return
            }
            if case .paste = inlineNotice {
                inlineNotice = nil
                refreshDictation()
            } else if translationNotice != nil {
                dismissTranslationNotice()
            } else if displayedUndoID != nil {
                editUndo.clear()
                refreshDictation()
            } else if showsSpeechStrip || translationStatus != nil {
                stripDismissed = true
                updateToolbarLayout()
                return
            }
            // Panel dismissal and late lexicon results can force a fresh lookup
            // without the user ever moving the caret.
            if !candidates.isHidden { dismissedSuggestionsAt = suggestionContext }
            clearSuggestions()
            updateToolbarLayout()
        }, for: .touchUpInside)
        toolbar.addArrangedSubview(expandToolbarButton)
        let disclosureWidth = expandToolbarButton.widthAnchor.constraint(equalTo: menuButton.widthAnchor)
        disclosureWidth.priority = UILayoutPriority(999)
        disclosureWidth.isActive = true
        toolbar.addArrangedSubview(speechButton)
        // Suggestion targets also cover the gaps above and below the toolbar.
        candidates.translatesAutoresizingMaskIntoConstraints = false
        candidates.isHidden = true
        board.addSubview(candidates)
        NSLayoutConstraint.activate([
            candidates.leadingAnchor.constraint(equalTo: suggestionSlot.leadingAnchor),
            candidates.trailingAnchor.constraint(equalTo: suggestionSlot.trailingAnchor),
            candidates.topAnchor.constraint(equalTo: toolbar.topAnchor, constant: -contentTopInset),
            candidates.bottomAnchor.constraint(equalTo: typingRows.topAnchor),
            mark.centerXAnchor.constraint(equalTo: menuButton.centerXAnchor, constant: -4.5),
            mark.centerYAnchor.constraint(equalTo: menuButton.centerYAnchor),
            markWidth,
            mark.heightAnchor.constraint(equalTo: mark.widthAnchor),
            chevronEdge,
            menuChevron.centerYAnchor.constraint(equalTo: mark.centerYAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: ToolbarAction.compactWidth),
            speechButton.widthAnchor.constraint(equalTo: menuButton.widthAnchor)
        ])
        let preferences = KeyboardPreferences.load(from: KeyboardPreferences.sharedFile)
        let choices = preferences.activeChoices(legacy: KeyboardPreferences.legacyChoices(defaults: .standard))
        capitalizationStyle = choices.capitalization
        showKeyAlternatives = choices.keyAlternatives
        longPressDelay = choices.longPressDelay
        correctsAA = choices.correctsAA
        alternateGesture = choices.alternateGesture
        hapticMode = choices.haptics
        hapticStrength = choices.hapticStrength
        tapSound = choices.tapSound
        tapSoundVolume = choices.tapSoundVolume
        numberRow = choices.numberRow
        emojiRowEnabled = choices.emojiRow
        paliSanskrit = choices.activePali
        enabledLayouts = choices.layouts
        activeLayout = .saved(in: enabledLayouts)
        keyboardScale = .current(choices)
        themeBehindToolbar = choices.themeBehindToolbar
        primaryLanguage = typingCode
        updateHostLayout(document: HostContext.identifier(activeProxy), rebuildKeys: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadToolbarActions()
        hasDictationKey = true
        let file = KeyboardPreferences.sharedFile
        let savedTheme = KeyboardTheme.current
        let preferences = KeyboardPreferences.load(from: file)
        let savedToolbar = preferences.themeBehindToolbar ?? false
        if theme != savedTheme || themeBehindToolbar != savedToolbar {
            theme = savedTheme
            themeBehindToolbar = savedToolbar
            applyTheme()
        }
        let legacy = KeyboardPreferences.legacyChoices(defaults: .standard)
        if !publishedLegacyPreferences, let legacy {
            publishedLegacyPreferences = legacy.publishLegacyChoices(for: file)
        }
        let choices = preferences.activeChoices(legacy: legacy)
        capitalizationStyle = choices.capitalization
        correctsAA = choices.correctsAA
        alternateGesture = choices.alternateGesture
        hapticMode = choices.haptics
        hapticStrength = choices.hapticStrength
        tapSound = choices.tapSound
        tapSoundVolume = choices.tapSoundVolume
        let savedScale = KeyboardScale.current(choices)
        if keyboardScale != savedScale {
            cancelGestures()
            keyboardScale = savedScale
        }
        let savedDelay = choices.longPressDelay
        let savedNumberRow = choices.numberRow
        let savedDigits = UserDefaults.standard.bool(forKey: Self.numpadDigitsKey)
        let oldLayouts = enabledLayouts
        enabledLayouts = choices.layouts
        let savedLayout = TypingLayout.saved(in: enabledLayouts)
        let rebuildKeys = oldLayouts != enabledLayouts || activeLayout != savedLayout ||
            longPressDelay != savedDelay || numberRow != savedNumberRow
            || paliSanskrit != choices.activePali
            || (symbolPage == .numpad && myanmarDigits != savedDigits)
            || previousSwitchRequirement != needsInputModeSwitchKey
        myanmarDigits = savedDigits
        if longPressDelay != savedDelay {
            longPressDelay = savedDelay
            emojiPicker?.longPressDelay = savedDelay
        }
        numberRow = savedNumberRow
        emojiRowEnabled = choices.emojiRow
        emojiRow.refresh()
        paliSanskrit = choices.activePali
        let savedSuggestions = UserDefaults.standard.object(forKey: "wordSuggestions") as? Bool ?? true
        if savedSuggestions != wordSuggestions {
            wordSuggestions = savedSuggestions
            typingHistory = TypingHistory()
            deferredSpace = DeferredEnglishSpace()
        }
        autoTextReplacement = UserDefaults.standard.bool(forKey: TextReplacements.automaticPreferenceKey)
        automaticReplacement = AutomaticTextReplacement()
        automaticUndoProbe = nil
        let savedAlternatives = choices.keyAlternatives
        let alternativesChanged = showKeyAlternatives != savedAlternatives
        showKeyAlternatives = savedAlternatives
        applyLanguageChoice(savedLayout)
        configureSettingsMenu()
        manualShiftContext = nil
        updateHostLayout(document: HostContext.identifier(activeProxy), rebuildKeys: rebuildKeys)
        if alternativesChanged { updateAlternativeHints() }
        updateEnglishShift()
        // Apply reloaded height/Number Row preferences even if UIKit reuses the
        // same view bounds without scheduling another layout pass.
        updateKeyboardHeight()
        refreshTextReplacements()
    }

    private func refreshTextReplacements() {
        let request = UUID()
        lexiconRequest = request
        if !wordSuggestions && !autoTextReplacement { textReplacements = TextReplacements() }
        updateSuggestions(force: true)
        guard wordSuggestions || autoTextReplacement else { return }
        requestSupplementaryLexicon { [weak self] lexicon in
            Task { @MainActor [weak self] in
                // Don't keep a dismissed controller alive while indexing. Its
                // document proxy can disconnect before the task resumes.
                guard self?.lexiconRequest == request else { return }
                let entries = lexicon.entries.map {
                    TextReplacements.Entry(input: $0.userInput, replacement: $0.documentText)
                }
                let replacements = await Task.detached(priority: .utility) { TextReplacements(entries) }.value
                guard let self, self.lexiconRequest == request, self.wordSuggestions || self.autoTextReplacement else { return }
                // UIKit can disconnect the proxy before viewWillDisappear, even
                // with an active host and window. Never read it from this callback.
                // Let the next typing or caret event refresh an affected shortcut.
                if let context = self.suggestionRequest?.context,
                   self.textReplacements.matches(at: context) != replacements.matches(at: context) {
                    self.suggestionRequest = nil
                }
                self.textReplacements = replacements
            }
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        cancelGestures()
        super.viewWillTransition(to: size, with: coordinator)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if previousSwitchRequirement != needsInputModeSwitchKey {
            rebuild()
        } else {
            updateKeyboardHeight()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let wide = traitCollection.userInterfaceIdiom == .pad
            && keyArea.bounds.width >= KeyboardPanelLayout.wideWidth
        if wide != wideToolbar {
            wideToolbar = wide
            markWidth.constant = wide ? 30 : 25
            menuMark.layer.cornerRadius = wide ? 7 : 6
            chevronEdge.constant = wide ? 21 : 18
            if toolPanel is ToolbarEditor { closeTool() }
            toolbarActions = ToolbarAction.load(wide: wide)
            sizeToolbarIcons()
            updateToolbarLayout(widthChanged: true)
        }
        if let panel = toolPanel as? SizePanel { layoutSizePreview(panel) }
        guard let start = reviewStartHeight, let top = reviewTop,
              reviewGrowth > 0, board.bounds.height > start else { return }
        reviewStartHeight = nil
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        // iOS positions the keyboard in one step. Animate the review into the
        // space actually granted, keeping the bottom actions in place.
        top.constant = min(reviewGrowth, board.bounds.height - start)
        UIView.performWithoutAnimation { board.layoutIfNeeded() }
        top.constant = 0
        UIView.animate(withDuration: 0.22, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
            self.board.layoutIfNeeded()
        }
    }

    private func updateKeyboardHeight() {
        // Before attachment the zero-sized view has no scene. Sizing it here
        // requests Default even when Taller or a spacious iPad layout is saved.
        guard let window = view.window, view.bounds.width > 0 else { return }
        let compact = traitCollection.verticalSizeClass == .compact
        // The scene describes the available display/window, unlike view.bounds
        // whose height is the keyboard height we are currently requesting.
        let availableHeight = window.windowScene?.coordinateSpace.bounds.height ?? 0
        // A rotation ends an unsaved preview instead of applying it to the other orientation.
        if let panel = toolPanel as? SizePanel, panel.landscape != landscape {
            closeTool()
            return
        }
        let scale = sizeDraft ?? keyboardScale
        let sizing = KeyboardSizing(isPad: traitCollection.userInterfaceIdiom == .pad,
                                    width: view.bounds.width, availableHeight: availableHeight,
                                    compact: compact, language: rowGeometry,
                                    numberRow: numberRow,
                                    emojiRow: draftSession == nil && emojiRowEnabled && activeProxy.permitsPersonalSuggestions,
                                    heightPercent: scale.height, theme: theme)
        // The picker replaces the typing surface at its full height, including
        // optional rows. Hide their controls without dropping their space.
        let hideEmojiRow = !sizing.showsEmojiRow || emojiPicker != nil
        if emojiRow.isHidden != hideEmojiRow {
            emojiRow.isHidden = hideEmojiRow
            emojiRow.refresh()
        }
        keyArea.updateSizing(scale: sizing.keyScale, labelPercent: scale[.labels(for: language)])
        let inset = sizing.verticalThemeInset
        if typingRows.directionalLayoutMargins.top != inset {
            typingRows.directionalLayoutMargins = .init(top: inset, leading: 0, bottom: inset, trailing: 0)
        }
        var contentHeight = sizing.typingHeight + 2 * inset
        var panelHeight: CGFloat = 0
        if let emojiPicker, emojiPicker.isSearching {
            // Reuse the toolbar and strip for search before asking for more space.
            // Keep the typing keys at their normal size even with an empty query.
            let replaced = toolbarHeight.constant + sizing.emojiRowSpace
            contentHeight -= replaced + keyArea.spacing
            let reserveResults = alternateGesture.enablesDoubleTap(for: language) || emojiPicker.showsResults
            let results = compact ? KeyboardSizing.compactEmojiSearchResultsHeight : KeyboardSizing.emojiSearchResultsHeight
            panelHeight = max(replaced, reserveResults ? results : 42) + keyArea.spacing
        }
        reviewGrowth = sizing.translationGrowth
        // Saved Text uses the same space budget immediately. Translation waits
        // for overflow. Neither changes the typing preference or resize draft.
        let inline = draftSession?.view
        let editing = inline != nil && toolPanel == nil && emojiPicker == nil && translationPanel == nil
        inline?.isHidden = !editing
        let expanded = translationExpanded || toolPanel is SavedTextPanel || toolPanel is WorkspacePanel
        var extra = expanded ? reviewGrowth : 0
        if editing, let inline {
            inline.compactFields(compact)
            let keys = contentTopInset + contentHeight
            let editorHeight = KeyboardSizing.draftHeight(available: availableHeight, keys: keys,
                pad: traitCollection.userInterfaceIdiom == .pad, saved: inline.saved,
                compact: compact, fieldHeight: inline.fieldHeight)
            reviewGrowth = max(reviewGrowth, editorHeight)
            extra = inline.typing ? editorHeight : max(sizing.translationGrowth, editorHeight - keys)
            let desired = inline.typing ? editorHeight : keys + extra
            if draftSession?.height.constant != desired { draftSession?.height.constant = desired }
        }
        let content = contentTopInset + contentHeight + panelHeight + extra
        let position = scale[landscape: landscape]
        let width = view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right
        let margins = position.margins(in: width)
        let limit = DockPosition.liftLimit(availableHeight: availableHeight, content: content,
                                          pad: traitCollection.userInterfaceIdiom == .pad)
        let lift = CGFloat(min(position.lift, limit))
        if keysLeft.constant != margins.left { keysLeft.constant = margins.left }
        if keysRight.constant != -margins.right { keysRight.constant = -margins.right }
        if keysBottom.constant != -4 - lift { keysBottom.constant = -4 - lift }
        (toolPanel as? SizePanel)?.setSpace(width: width, lift: limit, horizontal: margins.left + margins.right)
        let requestedHeight = content + lift
        if let height {
            if height.constant != requestedHeight { height.constant = requestedHeight }
        } else {
            let constraint = view.heightAnchor.constraint(equalToConstant: requestedHeight)
            constraint.priority = UILayoutPriority(999)
            height = constraint
            constraint.isActive = true
        }
        let typingTop = hideEmojiRow ? contentTopInset + panelHeight : KeyboardSizing.emojiRowTopInset
        let top = editing && inline?.typing == true ? contentTopInset + extra : typingTop
        if let keyAreaTop, keyAreaTop.constant != top { keyAreaTop.constant = top }
    }

    // Two host apps can have controllers in this process during a switch.
    // The outgoing host may enter the background after the new one is active.
    private func isCurrentHost(_ notification: Notification) -> Bool {
        guard let context = extensionContext else { return false }
        return notification.object as? NSExtensionContext === context
    }

    @objc private func hostBecameInactive(_ notification: Notification) {
        guard isCurrentHost(notification) else { return }
        hostIsActive = false
        if notification.name == .NSExtensionHostDidEnterBackground { leaveDraft(save: false, discard: true) }
        cancelGestures()
        interruptAutomaticUndo()
        cancelOfflineHold()
        stopPasteMonitor()
        clearSavedTextUndo()
        if notification.name == .NSExtensionHostDidEnterBackground || quickPaste?.loading != true {
            clearQuickPaste()
        } else {
            quickPaste?.suspended = true
        }
        if notification.name == .NSExtensionHostDidEnterBackground || toolPanel is HandwritingPanel || toolPanel is WorkspacePanel {
            closeTool()
        } else if let panel = toolPanel as? TextEditingPanel {
            if panel.pasteAnchor != nil { panel.suspended = true }
            else { closeTool() }
        }
        clearTranslation()
        editUndo.clear()
        guard observingSpeech else { return }
        finishDirectVoice()
        refreshDictation()
        visibleSpeechContext = nil
        speechAnchor = nil
    }

    private func reloadToolbarActions() {
        let saved = ToolbarAction.load(wide: wideToolbar)
        guard saved != toolbarActions else { return }
        if toolPanel is ToolbarEditor { closeTool() }
        toolbarActions = saved
        updateToolbarLayout(widthChanged: true)
    }

    @objc private func hostBecameActive(_ notification: Notification) {
        guard isCurrentHost(notification) else { return }
        hostIsActive = true
        (toolPanel as? SavedTextPanel)?.refreshLibrary()
        reloadToolbarActions()
        configureSettingsMenu()
        refreshQuickPaste()
        quickPaste?.suspended = false
        if let panel = toolPanel as? TextEditingPanel {
            if textEditingActive(panel) {
                panel.suspended = false
                refreshTextEditing(panel)
            } else { closeTool() }
        }
        guard observingSpeech else { return }
        reloadKeyboardAccessPreferences()
        refreshDictation()
        trackSpeechContext(HostContext(activeProxy))
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        releaseTypingCaches()
        if localVoice.phase == .idle {
            localVoice.tearDown()
        }
        if toolPanel is HandwritingPanel { closeTool() }
        (toolPanel as? WorkspacePanel)?.handleMemoryWarning()
        readAloud?.close("Low keyboard memory. Try again.")
    }

    private func releaseTypingCaches() {
        PrefixPredictions.shared.release()
        cachedEnglishCompletions = nil
        KeyboardTheme.releaseSwatches()
    }

    private static let activationQueue = DispatchQueue(label: "com.eimg.mboard.setup", qos: .utility)
    private static var reportedActivation: KeyboardActivation?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        observeDictation()
        observeTranslation()
        refreshQuickPaste()

        // Only the keyboard can check this permission. Publish changes in
        // presentation order without blocking typing or reading the host text.
        let activation: KeyboardActivation = hasFullAccess ? .fullAccess : .standard
        guard Bundle.main.bundleURL.pathExtension == "appex" else { return }
        #if !DEBUG
        // A debug setup reset can clear the record while this process is still alive.
        guard Self.reportedActivation != activation else { return }
        #endif
        Self.reportedActivation = activation
        Self.activationQueue.async {
            if !activation.record() {
                DispatchQueue.main.async { Self.reportedActivation = nil }
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        finishAddress()
        leaveDraft(save: false, discard: true)
        super.viewWillDisappear(animated)
        clippedDraftCaret = nil
        cancelOfflineHold()
        stopPasteMonitor()
        clearQuickPaste()
        closeTool()
        if let translationObserver { notify_cancel(translationObserver) }
        translationObserver = nil
        clearTranslation()
        stopObservingDictation()
        clearRecentTap()
        interruptAutomaticUndo()
        lexiconRequest = nil
        textReplacements = TextReplacements()
        automaticReplacement = AutomaticTextReplacement()
        caseChoice = nil
        finishTypingHistory()
        capsLockDocument = nil
        deferredSpace = DeferredEnglishSpace()
        doubleSpace = DoubleSpaceShortcut()
        typedOnSymbols = false
        closeEmoji()
        finishComposition()
        cancelGestures()
        lastSuggestionContext = nil
        dismissedSuggestionsAt = nil
        clearSuggestions()
        updateToolbarLayout()
    }

    private func learnedWordsRemoved(_ saved: Bool) {
        guard !saved, viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Couldn’t remove learned words", message: "Try again.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    private func configureSettingsMenu() {
        menuAllowsProse = activeProxy.permitsPersonalSuggestions
        if let draftSession {
            menuButton.menu = draftMenu(draftSession)
            return
        }
        let paste = UIAction(title: "Quick Paste", state: Self.copyWindow.enabled ? .on : .off) { [weak self] _ in
            guard let self else { return }
            Self.copyWindow.enabled.toggle()
            refreshQuickPaste()
            configureSettingsMenu()
        }
        let suggestions = UIAction(title: "Word Suggestions", state: wordSuggestions ? .on : .off) { [weak self] _ in
            guard let self else { return }
            pendingPick = nil
            wordSuggestions.toggle()
            typingHistory = TypingHistory()
            deferredSpace = DeferredEnglishSpace()
            UserDefaults.standard.set(wordSuggestions, forKey: "wordSuggestions")
            refreshTextReplacements()
            configureSettingsMenu()
        }
        let replacements = UIAction(title: "Auto Text Replacement", state: autoTextReplacement ? .on : .off) { [weak self] _ in
            guard let self else { return }
            autoTextReplacement.toggle()
            automaticReplacement = AutomaticTextReplacement()
            automaticUndoProbe = nil
            UserDefaults.standard.set(autoTextReplacement, forKey: TextReplacements.automaticPreferenceKey)
            refreshTextReplacements()
            configureSettingsMenu()
        }
        func toggle(_ title: String, _ key: String, _ enabled: Bool) -> UIAction {
            UIAction(title: title, state: enabled ? .on : .off) { [weak self] _ in
                guard let self else { return }
                UserDefaults.standard.set(!enabled, forKey: key)
                addressRun = AddressRun()
                pendingPick = nil
                typingHistory = TypingHistory()
                clearSuggestions()
                updateSuggestions(force: true)
                configureSettingsMenu()
            }
        }
        let suggestEmoji = UIAction(title: "Emoji Suggestions", attributes: wordSuggestions ? [] : .disabled,
                                    state: emojiSuggestions ? .on : .off) { [weak self] _ in
            guard let self, wordSuggestions else { return }
            UserDefaults.standard.set(!emojiSuggestions, forKey: "emojiSuggestions")
            updateSuggestions(force: true)
            configureSettingsMenu()
        }
        let learning = toggle("Word Learning", "wordLearning", wordLearning)
        let addresses = UIMenu(title: "Email & Websites", children: [
            toggle("Email & URL Suggestions", "addressSuggestions", addressSuggestions),
            toggle("Remember Emails & Websites", "rememberAddresses", rememberAddresses),
            UIMenu(title: "Clear Saved Addresses & Websites", children: [
                UIAction(title: "Clear Emails & Websites", attributes: .destructive) { [weak self] _ in
                    self?.removeAddress(nil)
                }
            ])
        ])
        let clear = UIAction(title: "Clear for All Languages", subtitle: "Includes remembered emails and websites", attributes: .destructive) { [weak self] _ in
            self?.pendingPick = nil
            self?.typingHistory = TypingHistory()
            self?.addressRun = AddressRun()
            LearnedWordStore.shared.clear { [weak self] saved in self?.learnedWordsRemoved(saved) }
            self?.updateSuggestions(force: true)
        }
        let learned = UIMenu(title: "Clear Learned Words", children: [clear])
        let themeChoices = UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.makeThemeActions() ?? [])
        }
        let themes = UIMenu(title: "Themes", image: UIImage(systemName: "paintpalette"), children: [themeChoices])
        let hide = UIAction(title: "Hide Keyboard", image: UIImage(systemName: "keyboard.chevron.compact.down")) { [weak self] _ in
            self?.hideKeyboard()
        }
        menuButton.accessibilityHint = "Keyboard tools and settings."
        let savedText = UIAction(title: "Saved Text", image: ToolbarAction.saved.image) { [weak self] _ in
            self?.openSavedText()
        }
        let allowsSavedText = activeProxy.permitsDictationInput
        var sections: [UIMenuElement] = []
        if menuAllowsProse {
            let translate = UIAction(title: ToolbarAction.translate.details.title, image: ToolbarAction.translate.image) { [weak self] _ in
                self?.openWorkspace()
            }
            translate.subtitle = "ပြော၊ ဘာသာပြန်၊ နားထောင်"
            sections.append(UIMenu(options: .displayInline, children: [translate]))
        }
        if allowsSavedText {
            let emoji = UIAction(title: "Emoji", image: ToolbarAction.emoji.image) { [weak self] _ in
                self?.openEmoji()
            }
            let handwriting = UIAction(title: InkModel.title, image: ToolbarAction.handwriting.image) { [weak self] _ in
                self?.openHandwriting()
            }
            var tools: [UIMenuElement] = [savedText, emoji, handwriting]
            if menuAllowsProse {
                tools.append(UIAction(title: ToolbarAction.textEditing.details.title, image: ToolbarAction.textEditing.image) { [weak self] _ in
                    self?.openTextEditing()
                })
            }
            sections.append(UIMenu(options: .displayInline, children: tools))
        }
        let resize = UIAction(title: "Resize Keyboard", image: UIImage(systemName: "arrow.up.and.down")) { [weak self] _ in
            self?.resizeKeyboard(.height)
        }
        let labels = UIAction(title: "Key Label Size", image: UIImage(systemName: "textformat.size")) { [weak self] _ in
            guard let self else { return }
            resizeKeyboard(.labels(for: language))
        }
        let options = UIMenu(title: "Keyboard Options", image: UIImage(systemName: "slider.horizontal.3"), children: [
            UIMenu(options: .displayInline, children: [paste, suggestions, suggestEmoji, learning, replacements, addresses]),
            learned
        ])
        let customize = UIAction(title: "Customize Toolbar", image: UIImage(systemName: "rectangle.and.pencil.and.ellipsis")) { [weak self] _ in
            self?.customizeToolbar(nil)
        }
        menuButton.menu = UIMenu(children: sections + [
            UIMenu(options: .displayInline, children: [customize, options]),
            UIMenu(options: .displayInline, children: [resize, labels, themes]),
            UIMenu(options: .displayInline, children: [hide])
        ])
    }

    private func attachPanel(_ panel: UIView) {
        panel.translatesAutoresizingMaskIntoConstraints = false
        board.addSubview(panel)
        let guide = board.safeAreaLayoutGuide
        let top = panel.topAnchor.constraint(equalTo: board.topAnchor)
        reviewTop = top
        let wide = panel is SavedTextPanel || panel is HandwritingPanel || (reviewedDraft != nil && panel is UIStackView)
        let limit = wide ? KeyboardPanelLayout.libraryWidth : KeyboardPanelLayout.readingWidth
        KeyboardPanelLayout.center(panel, in: guide, maximum: limit)
        NSLayoutConstraint.activate([top, panel.bottomAnchor.constraint(equalTo: guide.bottomAnchor)])
    }

    private func presentTool(_ panel: KeyboardToolPanel, document: UUID) {
        cancelGestures()
        finishComposition()
        finishTypingHistory()
        clearRecentTap()
        if !(panel is ToolbarEditor || panel is TextEditingPanel) { editUndo.clear() }
        toolDocument = document
        toolPanel = panel
        clearSuggestions()
        attachPanel(panel)
        if let controls = panel as? SizePanel {
            layoutSizePreview(controls)
            keyArea.isUserInteractionEnabled = false
        } else {
            setTypingHidden(true)
            if reviewGrowth > 0 { reviewStartHeight = board.bounds.height }
            updateKeyboardHeight()
        }
        refreshDictation()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// Leave the real key rows in their normal positions. Hide whole rows under
    /// the controls so dragging never crops a key or a stacked Myanmar mark.
    private func layoutSizePreview(_ panel: SizePanel) {
        // Settle the rows and their sibling backdrop in the same layout pass.
        board.layoutIfNeeded()
        toolbar.alpha = 0
        emojiRow.alpha = 0
        if let key = keyArea.keys.first(where: { $0.letter != nil }) {
            panel.control.fit(key: key.bounds.size, scale: key.keyScale, hints: showKeyAlternatives)
        }
        var first = bottom.convert(bottom.bounds, to: board).minY
        for row in rows.arrangedSubviews {
            let top = row.convert(row.bounds, to: board).minY
            row.alpha = top >= panel.controlsBottom + 3 ? 1 : 0
            if row.alpha == 1 { first = min(first, top) }
        }
        // Clip only the theme photo or color, never the keys themselves.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = typingBackdrop.layer.mask ?? CALayer()
        mask.backgroundColor = UIColor.black.cgColor
        mask.cornerRadius = 12
        mask.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let y = max(panel.controlsBottom, first - 8) - typingBackdrop.frame.minY
        mask.frame = CGRect(x: 0, y: y, width: typingBackdrop.bounds.width, height: max(0, typingBackdrop.bounds.height - y))
        typingBackdrop.layer.mask = mask
        CATransaction.commit()
    }

    private func closeTool() {
        guard let panel = toolPanel else { return }
        if let workspace = panel as? WorkspacePanel {
            // A cooperative stop lets the scanner reverse its last caret move.
            if workspace.loadingDraft { stopReading = true }
            workspace.retire()
        }
        (panel as? HandwritingPanel)?.retire()
        (panel as? TextEditingPanel)?.retire()
        clearSavedTextUndo()
        toolPanel = nil
        toolDocument = nil
        reviewTop = nil
        reviewStartHeight = nil
        panel.removeFromSuperview()
        if sizeDraft != nil {
            sizeDraft = nil
            toolbar.alpha = 1
            emojiRow.alpha = 1
            rows.arrangedSubviews.forEach { $0.alpha = 1 }
            typingBackdrop.layer.mask = nil
            keyArea.isUserInteractionEnabled = true
        } else { setTypingHidden(false) }
        updateKeyboardHeight()
        refreshDictation()
        updateSuggestions(force: true)
    }

    private var availableToolDocument: UUID? {
        guard toolPanel == nil, hasActiveTextDocument, hostIsActive, localVoice.phase == .idle,
              !isMovingCursor, automaticUndoTask == nil, translationCaretTask == nil,
              translationRequest == nil, translationPanel == nil else { return nil }
        return HostContext.identifier(activeProxy)
    }

    private func resizeKeyboard(_ setting: KeyboardAdjustment) {
        guard let document = availableToolDocument else { return }
        sizeDraft = keyboardScale
        let controls = SizePanel(setting, scale: keyboardScale, landscape: landscape, preview: { [weak self] value in
            guard let self, toolDocument == document else { return }
            sizeDraft = value
            updateKeyboardHeight()
        }) { [weak self] value in
            guard let self, toolDocument == document else { return false }
            if let draft = value {
                guard draft.save() else { return false }
                keyboardScale = draft
            }
            closeTool()
            return true
        }
        presentTool(controls, document: document)
        updateKeyboardHeight()
    }

    private func clearSavedTextUndo() {
        savedTextUndo.clear()
        (toolPanel as? SavedTextPanel)?.undoID = nil
    }

    private func openWorkspace(_ opening: WorkspacePanel.Opening = .preview) {
        if let draft = draftSession?.view {
            guard draft.saved, draft.document === draft.body, textDocumentProxy.permitsPersonalSuggestions else { return }
        }
        guard availableToolDocument != nil, translationEligible else { return }
        playKeyFeedback()
        // Keep one mode through the asynchronous whole-field scan.
        let online = workspaceOnline
        let session = ProConnection.sessionID
        dismissQuickPaste()
        clearTranslation()
        guard finishComposition() else { return }
        var anchor = editHost.context
        let empty = fieldIsEmpty
        let unreadable = empty && clippedDraftCaret?.matchesWorkspace(anchor) == true
        let caretHint = "စာထဲမှာ တစ်ချက်တို့ပြီး ပြန်စမ်းပါ။"
        if unreadable && opening != .preview {
            showTranslationNotice(caretHint, duration: 2)
            return
        }
        if empty && (opening == .refine || opening == .translate) {
            showTranslationNotice("စာရိုက်ပါ သို့မဟုတ် ကူးထည့်ပါ။", duration: 2)
            return
        }
        let scan = !empty && anchor.selection?.isEmpty != false
        guard let document = availableToolDocument, translationEligible, anchor.document == document,
              anchor.matchesWorkspace(editHost.context) else { return }
        releaseTypingCaches()
        localVoice.tearDown()
        reloadKeyboardAccessPreferences()
        let access = hasFullAccess
        let microphone = permitsDictation && directVoiceEnabled
        guard !online || workspaceOnline else { return }
        let current = { [weak self] in
            guard let self, self.toolDocument == document, self.translationContextEligible,
                  anchor.matchesWorkspace(self.editHost.context), !access || self.hasFullAccess else { return false }
            return (!online || !self.activeProxy.personalContact) && (!microphone || (self.permitsDictation && self.directVoiceEnabled))
        }
        let panel = WorkspacePanel(online: online, fullAccess: access, microphone: microphone,
                                   canInsert: !unreadable && anchor.selection?.isEmpty != false && observesCurrentCaret,
                                   onlineDotTint: theme.palette.onlineDotTint,
                                   proEnabled: { ProConnection.enabled && ProConnection.sessionID == session },
                                   current: current, close: { [weak self] in self?.closeTool() })
        // As in EmojiPicker, keep the clear space around toolbar icons tappable
        // when the typing surface underneath is hidden.
        panel.backgroundColor = touchSurface.backgroundColor
        panel.parentController = self
        panel.prepareSpeech = { [weak self] in
            self?.releaseTypingCaches()
            await self?.localVoice.releaseIfIdle()
        }
        if draftSession == nil {
            panel.editPreview = { [weak self, weak panel] text in
                guard let self, let panel, self.toolPanel === panel, current() else { return }
                self.editDraft(text)
            }
        }
        panel.onContext = { anchor.matchesWorkspace($0) }
        panel.stillEmpty = { [weak self] in empty && self?.fieldIsEmpty == true }
        panel.applyField = { [weak self, weak panel] text, source, action in
            guard let self, let panel, current(), source.anchor == anchor,
                  action == .append || source.canReplace else { return }
            applyFieldEdit(text, action: action, field: source, requiresAccess: access, workspace: panel)
        }
        panel.insertText = { [weak self] text in
            guard let self, current(), anchor.selection?.isEmpty != false, self.observesCurrentCaret else { return }
            if let draft = draftSession?.view, draft.body.text.utf16.count + text.utf16.count > 4096 {
                (toolPanel as? WorkspacePanel)?.showDraftLimit()
                return
            }
            let wasEmpty = !editHost.hasText
            closeTool()
            guard let result = anchor.insertPreview(text, in: editHost) else {
                showTranslationNotice("Check the field before inserting again.")
                return
            }
            editUndo.recordSavedText(text, from: anchor, to: result, wasEmpty: wasEmpty)
            playKeyFeedback()
            didType(explicitEdit: true)
            refreshDictation()
        }
        if let draft = draftSession?.view {
            // We own the entire body, even when the caret is in the middle.
            // Apply locally and leave persistence to the explicit Save button.
            let original = draft.body.text
            panel.applyField = { [weak self, weak panel, weak draft] value, _, action in
                guard let self, let panel, let draft, current(), self.toolPanel === panel else { return }
                let result = action == .append ? original + "\n\n" + value : value
                guard result.utf16.count <= 4096 else { panel.showDraftLimit(); return }
                closeTool()
                draft.body.replaceAll(result)
                didType(explicitEdit: true)
            }
            presentTool(panel, document: document)
            if original.isEmpty { panel.begin(nil, opening: opening) }
            else { panel.finishDraftRead(.selected(original), at: anchor, fullyVisible: true,
                                         limit: online ? .pro : .draft, opening: opening) }
            return
        }
        guard scan else {
            presentTool(panel, document: document)
            panel.begin(nil, notice: unreadable ? caretHint : nil, opening: empty || opening == .suggestReplies ? opening : .preview)
            return
        }
        panel.readDraft = { [weak self, weak panel] action in
            guard let self, let panel, self.toolPanel === panel, self.translationCaretTask == nil else { return }
            guard current() else { self.closeTool(); return }
            let request = TranslationBridge.Request(id: UUID(), invoked: Date(), includesWholeField: true, supportsLongDrafts: true)
            let limit: ReadingLimit = online ? .pro : .draft
            self.captureTranslation(request, via: nil, context: anchor, draftLimit: limit) { [weak self, weak panel] reply, restored, fullyVisible in
                guard let self, let panel, self.toolPanel === panel else { return }
                if case .selected = reply { anchor = restored }
                let end = self.editHost.context
                if !anchor.matchesWorkspace(end) {
                    // The scan can stop in a different proxy window. Bind only
                    // an independent preview to it, never a shortcut or edit.
                    guard end.document == document, end.selection?.isEmpty != false else {
                        self.closeTool()
                        return
                    }
                    anchor = end
                    guard current() else { self.closeTool(); return }
                    panel.beginDetachedPreview(notice: reply == .tooLong ? limit.message : panel.unreadableDraftHint)
                    return
                }
                guard current() else { self.closeTool(); return }
                panel.finishDraftRead(reply, at: anchor, fullyVisible: fullyVisible, limit: limit, opening: action)
            }
        }
        panel.prepareForDraft(opening: opening)
        // Commit the panel before the first proxy move, even for short drafts.
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak panel] in
            Task { @MainActor in panel?.readDraft?(opening) }
        }
        presentTool(panel, document: document)
        CATransaction.commit()
    }

    private func openHandwriting() {
        guard let document = availableToolDocument, toolContextAvailable,
              activeProxy.permitsDictationInput else { return }
        playKeyFeedback()
        dismissQuickPaste()
        releaseTypingCaches()
        localVoice.tearDown()
        let current = { [weak self] in
            guard let self else { return false }
            return self.hostIsActive && self.hasActiveTextDocument && self.activeProxy.permitsDictationInput && self.toolDocument == document
                && HostContext.identifier(self.activeProxy) == document
        }
        let globe: UIButton? = needsInputModeSwitchKey ? UIButton(type: .system) : nil
        globe?.accessibilityIdentifier = "inkGlobe"
        globe?.accessibilityLabel = "Next keyboard"
        globe?.setImage(UIImage(systemName: "globe"), for: .normal)
        globe?.tintColor = .label
        globe?.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        let panel = HandwritingPanel(globe: globe, theme: theme,
            requestSetup: hasFullAccess ? { OfflineSetupRequest.request(.handwriting) } : nil,
            current: current, hasSelection: { [weak self] in self?.activeProxy.selectedText?.isEmpty == false },
            edit: { [weak self] text in
            guard let self, current() else { return }
            if text == "\n", !canReturn { return }
            if text == "\n", let draft = draftSession?.view, draft.document === draft.title {
                closeTool()
                focusDraft(draft.body)
                return
            }
            let dismissAfterSearch = text == "\n" &&
                [.search, .google, .yahoo].contains(activeProxy.returnKeyType ?? .default)
            playKeyFeedback()
            caseChoice = nil
            deferredSpace = DeferredEnglishSpace()
            doubleSpace = DoubleSpaceShortcut()
            if let text { activeProxy.insertText(text) }
            else { activeProxy.deleteBackward() }
            didType(explicitEdit: true)
            if dismissAfterSearch { dismissKeyboard() }
        }, close: { [weak self] in self?.closeTool() })
        presentTool(panel, document: document)
        guard current() else { closeTool(); return }
        panel.updateReturn(type: activeProxy.returnKeyType, enabled: canReturn)
        panel.begin()
    }

    private func openSavedText() {
        guard draftSession == nil else { return }
        guard let document = availableToolDocument, activeProxy.permitsDictationInput else { return }
        weak var owner: SavedTextPanel?
        let current = { [weak self] in
            guard let self, let owner, self.toolPanel === owner else { return false }
            return self.toolDocument == document && self.hostIsActive && self.hasActiveTextDocument
                && self.activeProxy.permitsDictationInput && HostContext.identifier(self.activeProxy) == document
        }
        let panel = SavedTextPanel(writable: hasFullAccess, current: current, insert: { [weak self] text in
            guard let self, current() else { return }
            clearSavedTextUndo()
            cancelAutomaticUndo()
            caseChoice = nil
            deferredSpace = DeferredEnglishSpace()
            doubleSpace = DoubleSpaceShortcut()
            let before = editHost.context
            let wasEmpty = !editHost.hasText
            activeProxy.insertText(text)
            let after = editHost.context
            guard current(), let panel = toolPanel as? SavedTextPanel else { return }
            savedTextUndo.recordSavedText(text, from: before, to: after, wasEmpty: wasEmpty)
            panel.undoID = savedTextUndo.available(at: after, eligible: true)
            didType(explicitEdit: true)
        }, close: { [weak self] in self?.closeTool() })
        panel.backgroundColor = touchSurface.backgroundColor
        owner = panel
        panel.startEdit = { [weak self] item, adding in
            guard current() else { return }
            self?.editDraft(item.text, item: item, adding: adding)
        }
        panel.undoInsertion = { [weak self] id in
            guard let self, current() else { return }
            let removed = savedTextUndo.undo(id, in: editHost, eligible: true)
            if removed { playKeyFeedback() }
            clearSavedTextUndo()
            didType(explicitEdit: removed)
        }
        presentTool(panel, document: document)
    }

    private func hideKeyboard() {
        if draftSession != nil { hideDraftKeys(); return }
        if !deferDuringCaretAdjustment({ [weak self] in self?.dismissKeyboard() }) { dismissKeyboard() }
    }

    // A primary UIMenu consumes the hold before the toolbar editor can open.
    // Reuse the same swatches and actions in a scrollable panel on a short tap.
    private func openToolbarThemes() {
        guard let document = availableToolDocument else { return }
        let panel = KeyboardToolPanel(title: "Themes", closeLabel: "Close themes") { [weak self] in self?.closeTool() }
        let column = panel.scrollingColumn(below: panel.leading)
        for action in makeThemeActions(closeAfterSelection: true) {
            let selected = action.state == .on
            var config = selected ? UIButton.Configuration.tinted() : .gray()
            config.imagePadding = 12
            config.baseForegroundColor = selected ? .systemBlue : .label
            let button = UIButton(configuration: config, primaryAction: action)
            if MyanmarTypography.containsMyanmar(action.title) {
                button.configuration?.titleLineBreakMode = .byWordWrapping
                button.titleLabel?.numberOfLines = 0
                button.configurationUpdateHandler = { [title = action.title] button in
                    let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: button.traitCollection)
                    if let text = MyanmarTypography.labelText(title, font: font) {
                        button.configuration?.attributedTitle = AttributedString(text)
                    }
                }
                button.updateConfiguration()
                button.titleLabel?.adjustsFontForContentSizeCategory = true
                button.accessibilityLabel = action.title
            }
            button.contentHorizontalAlignment = .leading
            button.accessibilityTraits = selected ? [.button, .selected] : .button
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            column.addArrangedSubview(button)
        }
        presentTool(panel, document: document)
    }

    private func makeThemeActions(closeAfterSelection: Bool = false) -> [UIAction] {
        let customThemes = (try? CustomColorTheme.load()) ?? []
        return (customThemes.map(KeyboardTheme.custom) + KeyboardTheme.builtIns).map { choice in
            UIAction(title: choice.title, image: choice.swatch(in: traitCollection),
                     state: theme == choice ? .on : .off) { [weak self] _ in
                guard let self else { return }
                if closeAfterSelection { closeTool() }
                guard choice != theme else { return }
                guard choice.save() else {
                    let alert = UIAlertController(title: "Couldn’t save theme", message: nil, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "OK", style: .default))
                    present(alert, animated: true)
                    return
                }
                theme = choice
                applyTheme()
                updateKeyboardHeight()
            }
        }
    }

    private func englishShift(for context: HostContext) -> Bool {
        if let capsLockDocument {
            if capsLockDocument == context.document { return true }
            self.capsLockDocument = nil
        }
        if manualShiftContext == context { return shift }
        manualShiftContext = nil
        if caseChoice?.action(at: context) == .retryLowercase { return false }
        guard !isSearchingEmoji else { return false }
        let proxy = activeProxy
        guard fieldLayout.usesSentenceShortcuts, proxy.keyboardType != .phonePad else { return false }
        let mode: EnglishCapitalization
        switch proxy.autocapitalizationType {
        case .some(.none): mode = .none
        case .words: mode = .words
        case .allCharacters: mode = .allCharacters
        default: mode = .sentences
        }
        let boundary = deferredSpace.applies(at: context) ? " " : ""
        return mode.shouldShift(before: (context.before ?? "") + boundary, after: context.after ?? "", style: capitalizationStyle)
    }

    private func updateEnglishShift(at context: HostContext? = nil) {
        guard isViewLoaded, language == .english, symbolPage == nil, repeatingDelete == nil, !isMovingCursor else { return }
        let wanted = englishShift(for: context ?? HostContext(activeProxy))
        if shift != wanted {
            shift = wanted
            refreshEnglishCase()
        } else if let first = englishNumberKeys.first, (first.letter?.text == "!") != numberRowShowsPunctuation {
            refreshEnglishCase()
        } else if englishShiftButton?.accessibilityValue != shiftValue {
            updateShiftButton()
        }
    }

    private func switchTypingLanguage(to layout: TypingLayout) {
        guard canRouteEmojiInput(), typingLayouts.contains(layout),
              layout.language != language || layout.extra != regional else { return }
        if deferDuringCaretAdjustment({ [weak self] in self?.switchTypingLanguage(to: layout) }) { return }
        if isSearchingEmoji {
            emojiPicker?.commitQueryComposition()
            emojiSearchLanguage = layout.language
            UserDefaults.standard.set(emojiSearchLanguage.rawValue, forKey: "emojiSearchLanguage")
            resetLanguageKeys()
        } else {
            layout.save()
            applyLanguageChoice(layout)
            configureSettingsMenu()
        }
    }

    private func applyLanguageChoice(_ layout: TypingLayout) {
        guard layout != activeLayout else { return }
        cancelAutomaticUndo()
        if regional != nil || layout.extra != nil { finishTypingHistory() }
        deferredSpace = DeferredEnglishSpace()
        if isSearchingEmoji { emojiPicker?.commitQueryComposition() }
        else { finishComposition() }
        activeLayout = layout
        clearSuggestions()
        // Updating the system's input language emits an asynchronous host callback.
        // Search changes only our query keyboard; publish its language on exit.
        if !isSearchingEmoji { primaryLanguage = typingCode }
        resetLanguageKeys()
        updateSuggestions()
    }

    private func resetLanguageKeys() {
        capsLockDocument = nil
        doubleSpace = DoubleSpaceShortcut()
        typedOnSymbols = false
        manualShiftContext = nil
        symbolPage = initialSymbolPage
        shift = language == .english && symbolPage == nil && englishShift(for: HostContext(activeProxy))
        rebuild()
    }

    private func cancelGestures(finishingDrag: Bool = false) {
        clearRecentTap()
        if !finishingDrag {
            if cursorMoveTask != nil { afterCaretAdjustment.removeAll() }
            cursorMoveTask?.cancel()
            cursorMoveTask = nil
            queuedCursorSteps.removeAll()
        }
        highlightedSuggestion?.removeFromSuperview()
        cursorDrag = nil
        rows.alpha = 1
        bottom.alpha = 1
        keyPopup.dismiss()
        languageMenu?.removeFromSuperview()
        repeatingDelete?.invalidate()
        repeatingDelete = nil
    }

    private func playKeyFeedback(for mode: HapticMode = .everyKeypress, startingCapture: Bool = false) {
        let click = tapSound != .off && mode == .everyKeypress
        let vibrate = hapticMode == mode && KeyboardHaptics.isSupported
        guard click || vibrate, hasFullAccess else { return }
        if click {
            switch tapSound {
            case .off: break
            case .system: UIDevice.current.playInputClick()
            case .mboard:
                if !startingCapture, localVoice.phase == .idle, !companionUsingMicrophone,
                   pendingSpeechStart == nil {
                    tapSoundVolume.play()
                }
            }
        }
        if vibrate { keyFeedback.play(hapticStrength) }
    }

    private func command(_ title: String, symbol: String? = nil, symbolSize: CGFloat = 17,
                         action: @escaping () -> Void) -> KeyButton {
        let button = KeyButton(title: title, symbol: symbol, modifier: true, symbolSize: symbolSize)
        button.addAction(UIAction { [weak self] _ in
            self?.clearRecentTap()
            self?.playKeyFeedback()
            if self?.deferDuringCaretAdjustment(action) != true { action() }
        }, for: .touchUpInside)
        return button
    }

    private func letterButton(_ letter: LetterKey) -> KeyButton {
        let button = KeyButton(title: LetterKey.label(for: letter.text),
                               labelPercent: (sizeDraft ?? keyboardScale)[.labels(for: language)])
        configureLetter(button, letter)
        button.addTarget(self, action: #selector(showPreview(_:)), for: [.touchDown, .touchDragEnter])
        button.addTarget(self, action: #selector(releasePreview(_:)), for: [.touchDragExit, .touchUpInside, .touchUpOutside, .touchCancel])
        button.addTarget(self, action: #selector(tapLetter(_:)), for: .touchUpInside)
        if !letter.alternatives.isEmpty {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdLetter(_:)))
            hold.minimumPressDuration = longPressDelay.duration
            button.addGestureRecognizer(hold)
        }
        return button
    }

    private func configureLetter(_ button: KeyButton, _ letter: LetterKey) {
        button.letter = letter
        let label = LetterKey.label(for: letter.text)
        if button.keyTitle != label { button.setKeyTitle(label) }
        button.accessibilityLabel = label
        button.accessibilityIdentifier = "key." + letter.text
        button.accessibilityCustomActions = letter.alternatives.map { value in
            UIAccessibilityCustomAction(name: value == "ရ်္" ? "ရေဖ" : LetterKey.label(for: value)) { [weak self] _ in
                self?.clearRecentTap()
                self?.insert(value)
                return true
            }
        }
        button.showAlternativeHint(showKeyAlternatives)
    }

    private func updateAlternativeHints() {
        for button in keyArea.keys where button.letter != nil { button.showAlternativeHint(showKeyAlternatives) }
    }

    @objc private func tapLetter(_ button: KeyButton) {
        let first = recentTap
        clearRecentTap()
        guard let letter = button.letter else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let first, first.key === button, now <= first.deadline,
           first.context == suggestionContext, revise(first) {
            playKeyFeedback(for: .alternatesOnly)
            return
        }
        guard usesBurmeseComposition, symbolPage != .numpad, !letter.holdOnly,
              alternateGesture.enablesDoubleTap(for: language), !UIAccessibility.isVoiceOverRunning,
              letter.alternatives.indices.contains(letter.defaultIndex),
              automaticUndoTask == nil, cursorMoveTask == nil, translationCaretTask == nil else {
            insert(letter.text)
            return
        }

        let raw = editHost.context
        let before = editor.contextForSuggestions(raw)
        let search = isSearchingEmoji ? emojiPicker?.querySnapshot : nil
        let composes = !isSearchingEmoji && language == .burmese && symbolPage == nil && BurmeseComposition.canCompose(letter.text)
        let segment = composes ? editor.segmentBeforeTap(letter.text, at: raw) : nil
        insert(letter.text, mayReviseWa: letter.text == "ဝ")
        let after = suggestionContext
        guard before.document != nil, before.document == after.document, after.selection?.isEmpty != false else { return }
        let target: TapTarget
        if let search, isSearchingEmoji, let picker = emojiPicker {
            target = .search(search, result: picker.query)
        } else if let segment {
            target = .composition(segment)
        } else {
            // Arm only for a verified, standalone inserted key, including the
            // optional space inserted at an English–Myanmar word boundary.
            let prefix = before.before ?? ""
            let right = before.after ?? ""
            guard before != after, let visible = after.before, visible.last.map(String.init) == letter.text,
                  prefix.isEmpty || visible.count > 1,
                  after.matchesCaret(in: before, before: prefix + letter.text, after: right) ||
                  after.matchesCaret(in: before, before: prefix + " " + letter.text, after: right) else { return }
            target = .literal
        }
        let interval = 0.26
        recentTap = RecentLetterTap(key: button, letter: letter, context: after, target: target, deadline: now + interval)
        // Expiry only forgets the candidate. The first tap is already visible.
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearRecentTap() }
        }
        recentTapTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func clearRecentTap() {
        recentTapTimer?.invalidate()
        recentTapTimer = nil
        recentTap = nil
    }

    private func revise(_ first: RecentLetterTap) -> Bool {
        let alternate = first.letter.alternatives[first.letter.defaultIndex]
        switch first.target {
        case .search(let snapshot, let result):
            guard isSearchingEmoji, let picker = emojiPicker, picker.query == result else { return false }
            picker.restoreQuery(snapshot)
            insert(alternate)
        case .composition(let segment):
            guard !isSearchingEmoji, editor.reviseTap(alternate, following: segment, correctingAA: correctsAA, in: editHost) else { return false }
            playKeyFeedback()
            didType()
        case .literal:
            let caret = editHost.context
            guard !isSearchingEmoji, caret == first.context, let left = caret.before,
                  left.last.map(String.init) == first.letter.text else { return false }
            editHost.deleteBackward()
            let after = editHost.context
            guard after != caret,
                  after.matchesCaret(in: caret, before: String(left.dropLast()), after: caret.after ?? "") else { return true }
            if learnsEnglish { typingHistory.deleted(from: caret, to: after) }
            insert(alternate)
            if editor.restoreIfInsertRejected(first.letter.text, replacement: alternate, at: after, in: editHost) {
                typingHistory = TypingHistory()
                didType()
            }
        }
        return true
    }

    private var numberRowShowsPunctuation: Bool {
        if language == .burmese { return shift }
        return shift && manualShiftContext != nil && capsLockDocument == nil
    }

    private func refreshEnglishCase() {
        guard englishShiftButton != nil else { rebuild(); return }
        keyPopup.dismiss()
        if let first = englishNumberKeys.first, (first.letter?.text == "!") != numberRowShowsPunctuation {
            let numbers = KeyboardLayout.numberKeys(.english, punctuation: numberRowShowsPunctuation)
            for (button, number) in zip(englishNumberKeys, numbers) { configureLetter(button, number) }
        }
        let letters = KeyboardLayout.letters(.english, shift: shift).joined()
        for (button, letter) in zip(englishLetters, letters) { configureLetter(button, letter) }
        updateShiftButton()
    }

    private var shiftSymbol: String {
        if capsLockDocument != nil { return "capslock.fill" }
        return shift ? "shift.fill" : "shift"
    }

    private var shiftValue: String {
        if capsLockDocument != nil { return "Caps Lock" }
        return shift ? "On" : "Off"
    }

    private func updateShiftButton() {
        englishShiftButton?.setImage(UIImage(systemName: shiftSymbol), for: .normal)
        englishShiftButton?.accessibilityValue = shiftValue
    }

    @objc private func tapEnglishShift(_ button: KeyButton, event: UIEvent?) {
        if deferDuringCaretAdjustment({ [weak self] in self?.tapEnglishShift(button, event: event) }) { return }
        // UIKit counts consecutive taps on this key. A single tap takes effect immediately.
        let taps = event?.touches(for: button)?.first?.tapCount ?? 1
        setEnglishShift(lock: taps == 2 && capsLockDocument == nil)
    }

    private func setEnglishShift(lock: Bool) {
        clearRecentTap()
        playKeyFeedback()
        let context = HostContext(activeProxy)
        doubleSpace = DoubleSpaceShortcut()
        capsLockDocument = lock ? context.document : nil
        shift = capsLockDocument != nil || !shift
        manualShiftContext = context
        refreshEnglishCase()
        updateSuggestions()
    }

    @objc private func showPreview(_ key: KeyButton) {
        guard !keyPopup.isChoosingAlternate, let title = key.keyTitle else { return }
        keyPopup.show([title], for: key, in: board)
    }

    @objc private func releasePreview(_ key: KeyButton) {
        keyPopup.release(key)
    }

    @objc private func holdLetter(_ gesture: UILongPressGestureRecognizer) {
        guard let key = gesture.view as? KeyButton, let letter = key.letter else { return }
        let point = gesture.location(in: board)
        switch gesture.state {
        case .began:
            cancelGestures()
            keyPopup.showAlternates(letter, for: key, in: board, start: point, expansionDelay: longPressDelay.duration)
            if keyPopup.isChoosingAlternate(for: key) { playKeyFeedback(for: .alternatesOnly) }
        case .changed, .ended:
            guard keyPopup.isChoosingAlternate(for: key) else { return }
            keyPopup.track(point)
            if gesture.state == .ended {
                let value = keyPopup.selectedAlternate
                keyPopup.dismiss()
                if let value { insert(value) }
            }
        case .cancelled, .failed:
            if keyPopup.isChoosingAlternate(for: key) { keyPopup.dismiss() }
        default: break
        }
    }

    private func deleteKey() -> KeyButton {
        let button = command("Delete", symbol: "delete.left") { [weak self] in self?.backspace() }
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdDelete(_:)))
        hold.minimumPressDuration = longPressDelay.duration(relativeTo: 0.4)
        button.addGestureRecognizer(hold)
        return button
    }

    @objc private func holdDelete(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            cancelGestures()
            guard hostIsActive, viewIfLoaded?.window != nil,
                  let document = HostContext.identifier(activeProxy) else { return }
            playKeyFeedback()
            let searching = isSearchingEmoji
            repeatingDelete = Timer.scheduledTimer(withTimeInterval: 0.085, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, self.repeatingDelete === timer else { timer.invalidate(); return }
                    // The host can transfer focus without dismissing a Burmese layout.
                    // Only the initial press may delete an existing host selection.
                    guard self.hostIsActive, self.viewIfLoaded?.window != nil,
                          HostContext.identifier(self.activeProxy) == document,
                          self.isSearchingEmoji == searching,
                          searching || self.activeProxy.selectedText?.isEmpty != false else {
                        self.cancelGestures()
                        return
                    }
                    self.backspace()
                }
            }
            backspace()
        case .ended, .cancelled, .failed:
            cancelGestures()
            updateEnglishShift()
        default: break
        }
    }

    private func showPage(_ page: SymbolPage?) {
        if isSearchingEmoji { emojiPicker?.commitQueryComposition() }
        else { finishComposition() }
        doubleSpace = DoubleSpaceShortcut()
        typedOnSymbols = false
        symbolPage = page
        deferredSpace = DeferredEnglishSpace()
        manualShiftContext = nil
        shift = language == .english && page == nil && englishShift(for: HostContext(activeProxy))
        rebuild()
        updateSuggestions()
    }

    private func openNumpad() {
        clearRecentTap()
        playKeyFeedback()
        if !deferDuringCaretAdjustment({ [weak self] in self?.showPage(.numpad) }) {
            showPage(.numpad)
        }
    }

    @objc private func holdSymbols(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        openNumpad()
    }

    private func rebuild() {
        cancelGestures()
        bottomHeight?.isActive = false
        bottom.arrangedSubviews.forEach { $0.removeFromSuperview() }
        keyArea.keys.removeAll(keepingCapacity: true)
        englishNumberKeys.removeAll(keepingCapacity: true)
        englishLetters.removeAll(keepingCapacity: true)
        englishShiftButton = nil
        let showsSystemGlobe = needsInputModeSwitchKey
        previousSwitchRequirement = showsSystemGlobe
        currentReturnKey = activeProxy.returnKeyType
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let digitsLabel = language == .burmese ? "?၁၂၃" : "?123"
        let letterRows: [[LetterKey]]
        switch symbolPage {
        case .numpad: letterRows = KeyboardLayout.numpad(myanmar: myanmarDigits)
        case .first, .more: letterRows = KeyboardLayout.symbols(language, second: symbolPage == .more, regional: regional)
        case nil:
            letterRows = regional?.rows(shift: shift, numberRow: numberRow, paliSanskrit: paliSanskrit) ??
                KeyboardLayout.letters(language, shift: shift, numberRow: numberRow,
                                       paliSanskrit: paliSanskrit)
        }
        if numberRow && symbolPage == nil {
            let buttons = KeyboardLayout.numberKeys(language, punctuation: numberRowShowsPunctuation, regional: regional).map { digit in
                let button = letterButton(digit)
                if language == .burmese { button.accessibilityIdentifier = "numberRow." + digit.text }
                return button
            }
            if language == .english { englishNumberKeys = buttons }
            keyArea.keys.append(contentsOf: buttons)
            let row = UIStackView(arrangedSubviews: buttons)
            row.distribution = .fillEqually
            row.spacing = KeyboardSizing.columnSpacing
            rows.addArrangedSubview(row)
        }
        for (i, letters) in letterRows.enumerated() {
            var buttons = letters.map(letterButton)
            if symbolPage == .numpad && i == letterRows.count - 1 { buttons.append(deleteKey()) }
            if language == .english && symbolPage == nil { englishLetters.append(contentsOf: buttons) }
            let row = UIStackView(arrangedSubviews: buttons)
            // Leave room for the full Myanmar glyph on eleven-key Anonta rows.
            row.spacing = letters.count == 11 ? 3 : KeyboardSizing.columnSpacing
            if symbolPage == .numpad {
                let digit = buttons[1].widthAnchor
                for column in [0, 2, 3, 4] {
                    let weight: CGFloat = column == 0 || column == 4 ? 0.65 : 1
                    buttons[column].widthAnchor.constraint(equalTo: digit, multiplier: weight).isActive = true
                }
            } else if symbolPage == .first && i == 2, let unit = buttons.first?.widthAnchor {
                let pad = command("Show numpad", symbol: "square.grid.3x3.fill") { [weak self] in
                    self?.showPage(.numpad)
                }
                row.insertArrangedSubview(pad, at: 0)
                NSLayoutConstraint.activate(buttons.dropFirst().map { $0.widthAnchor.constraint(equalTo: unit) } +
                    [pad.widthAnchor.constraint(equalTo: unit, multiplier: 2, constant: row.spacing)])
            } else if i == letterRows.count - 1, let unit = buttons.first?.widthAnchor {
                let toggle: KeyButton
                if let page = symbolPage {
                    toggle = command(page == .first ? "÷×" : digitsLabel) { [weak self] in
                        self?.doubleSpace = DoubleSpaceShortcut()
                        self?.symbolPage = page == .first ? .more : .first
                        self?.rebuild()
                    }
                    toggle.accessibilityLabel = page == .first ? "More symbols" : "First symbols"
                } else if language == .english {
                    toggle = KeyButton(title: "Shift", symbol: shiftSymbol, modifier: true)
                    toggle.addTarget(self, action: #selector(tapEnglishShift(_:event:)), for: .touchUpInside)
                    toggle.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Toggle Caps Lock") { [weak self] _ in
                        guard let self else { return false }
                        self.setEnglishShift(lock: self.capsLockDocument == nil)
                        return true
                    }]
                    toggle.accessibilityValue = shiftValue
                    englishShiftButton = toggle
                } else {
                    toggle = command("Shift", symbol: shift ? "shift.fill" : "shift") { [weak self] in
                        guard let self else { return }
                        doubleSpace = DoubleSpaceShortcut()
                        shift.toggle()
                        rebuild()
                    }
                    toggle.accessibilityValue = shift ? "On" : "Off"
                }
                let delete = deleteKey()
                row.insertArrangedSubview(toggle, at: 0)
                row.addArrangedSubview(delete)
                // Match Android's proportions within this row, excluding the fixed gaps.
                NSLayoutConstraint.activate(buttons.dropFirst().map { $0.widthAnchor.constraint(equalTo: unit) } + [
                    toggle.widthAnchor.constraint(equalTo: unit, multiplier: symbolPage == nil ? 1.35 : 1.4),
                    delete.widthAnchor.constraint(equalTo: unit, multiplier: 1.38)
                ])
            } else {
                row.distribution = .fillEqually
            }
            keyArea.keys.append(contentsOf: row.arrangedSubviews.compactMap { $0 as? KeyButton })
            if language == .english && symbolPage == nil && i == 1 {
                let inset = UILayoutGuide()
                let wrapper = UIView()
                wrapper.addLayoutGuide(inset)
                row.translatesAutoresizingMaskIntoConstraints = false
                wrapper.addSubview(row)
                NSLayoutConstraint.activate([inset.widthAnchor.constraint(equalTo: wrapper.widthAnchor, multiplier: 0.05),
                    inset.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor), row.leadingAnchor.constraint(equalTo: inset.trailingAnchor),
                    row.centerXAnchor.constraint(equalTo: wrapper.centerXAnchor), row.topAnchor.constraint(equalTo: wrapper.topAnchor),
                    row.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor)])
                rows.addArrangedSubview(wrapper)
            } else { rows.addArrangedSubview(row) }
        }
        let symbols = command(symbolPage == nil ? digitsLabel :
                                (language == .burmese ? "ကခ" : "abc")) { [weak self] in
            guard let self else { return }
            self.showPage(self.symbolPage == nil ? .first : nil)
        }
        symbols.accessibilityLabel = symbolPage == nil ? "Show symbols" : "Show letters"
        if symbolPage == nil {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdSymbols(_:)))
            hold.minimumPressDuration = longPressDelay.duration
            symbols.addGestureRecognizer(hold)
            symbols.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Show numpad") { [weak self] _ in
                self?.openNumpad()
                return true
            }]
        }
        bottom.addArrangedSubview(symbols)
        if showsSystemGlobe {
            let globe = KeyButton(title: "Next keyboard", symbol: "globe", modifier: true)
            globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
            bottom.addArrangedSubview(globe)
        }
        var trailing: LetterKey?
        if symbolPage == .numpad {
            let punctuation = command("!?#") { [weak self] in self?.showPage(.first) }
            punctuation.accessibilityLabel = "Show symbols"
            bottom.addArrangedSubview(punctuation)
            let digits = command(myanmarDigits ? "123" : "၁၂၃") { [weak self] in
                guard let self else { return }
                myanmarDigits.toggle()
                UserDefaults.standard.set(myanmarDigits, forKey: Self.numpadDigitsKey)
                doubleSpace = DoubleSpaceShortcut()
                rebuild()
            }
            digits.surface = .accent
            digits.accessibilityLabel = myanmarDigits ? "Use English digits" : "Use Myanmar digits"
            bottom.addArrangedSubview(digits)
        } else {
            let punctuation: (leading: String, trailing: LetterKey)
            switch symbolPage {
            case .more: punctuation = ("≤", LetterKey("≥"))
            case nil where regional == .mon && !shift: punctuation = ("၊", RegionalLanguage.monRa())
            case nil where language == .burmese: punctuation = ("၊", KeyboardLayout.burmesePeriod(regional: regional))
            case nil: punctuation = (isSearchingEmoji ? EnglishFieldLayout.text : fieldLayout).letterPunctuation
            case .first where language == .english && !isSearchingEmoji:
                punctuation = fieldLayout.firstSymbolPunctuation(locale: .current)
            default: punctuation = (",", LetterKey("."))
            }
            let offersEmoji = symbolPage == nil && !isSearchingEmoji
            let leadingKey = letterButton(LetterKey(punctuation.leading))
            if offersEmoji {
                leadingKey.showEmojiShortcut()
                let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdEmojiShortcut(_:)))
                hold.minimumPressDuration = longPressDelay.duration
                leadingKey.addGestureRecognizer(hold)
                leadingKey.accessibilityHint = "Hold, then lift to open emoji."
                leadingKey.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Open Emoji") { [weak self] _ in
                    self?.openEmoji()
                    return true
                }]
            }
            bottom.addArrangedSubview(leadingKey)
            if showsSwitch {
                let next = adjacentLayout()
                let languages = command("Switch to " + next.name, symbol: "globe", symbolSize: 20) { [weak self] in
                    self?.switchTypingLanguage(to: next)
                }
                languages.showsLanguageBadge = showsSystemGlobe
                languages.accessibilityHint = "Hold to choose a keyboard."
                languages.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(holdGlobe(_:))))
                languages.accessibilityCustomActions = typingLayouts.compactMap { layout in
                    guard layout.language != language || layout.extra != regional else { return nil }
                    return UIAccessibilityCustomAction(name: "Switch to " + layout.name) { [weak self] _ in
                        self?.switchTypingLanguage(to: layout)
                        return true
                    }
                }
                languages.surface = .accent
                bottom.addArrangedSubview(languages)
            }
            trailing = punctuation.trailing
        }
        let space = command(isSearchingEmoji ? "Emoji search" : (regional?.title ?? language.title)) { [weak self] in self?.tapSpace() }
        space.accessibilityLabel = "Space"
        space.surface = .space
        var spaceSwipes: [UISwipeGestureRecognizer] = []
        // Consume a flick even with one layout so it cannot insert a space.
        if symbolPage != .numpad {
            for direction: UISwipeGestureRecognizer.Direction in [.left, .right] {
                let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipeSpace(_:)))
                swipe.direction = direction
                space.addGestureRecognizer(swipe)
                spaceSwipes.append(swipe)
            }
        }
        let switchHint = !showsSwitch || spaceSwipes.isEmpty ? "" : "Swipe left for the next keyboard or right for the previous one. "
        if isSearchingEmoji { space.accessibilityHint = switchHint + "Adds a space to the emoji search." }
        if !isSearchingEmoji {
            space.accessibilityHint = switchHint + "Hold and drag left or right to move the cursor by character."
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdSpace(_:)))
            hold.minimumPressDuration = longPressDelay.duration
            space.addGestureRecognizer(hold)
            // Movement before the hold starts allows a swipe. Once the hold
            // recognizes, its cursor drag owns the rest of this touch.
            for swipe in spaceSwipes { swipe.require(toFail: hold) }
        }
        bottom.addArrangedSubview(space)
        if let trailing { bottom.addArrangedSubview(letterButton(trailing)) }
        let enter = returnKey()
        returnButton = enter
        updateReturnAvailability()
        bottom.addArrangedSubview(enter)
        keyArea.keys.append(contentsOf: bottom.arrangedSubviews.compactMap { $0 as? KeyButton })
        let layout = KeyboardSizing.LetterRows(rowGeometry, numberRow: numberRow)
        let gap = symbolPage == nil ? layout.gap : KeyboardSizing.rowSpacing
        rows.spacing = gap
        typingRows.spacing = gap
        for key in keyArea.keys { key.rowSpacing = gap }

        // Use letter geometry on every page so switching to symbols never moves Space.
        let fraction = 1 / (layout.count + 1)
        bottomHeight = bottom.heightAnchor.constraint(equalTo: typingRows.layoutMarginsGuide.heightAnchor,
            multiplier: fraction, constant: layout.bottomBonus - layout.count * layout.gap * fraction)
        bottomHeight?.isActive = true
        for button in bottom.arrangedSubviews where button !== space {
            let fraction: CGFloat
            switch button {
            case enter: fraction = symbolPage == .numpad ? 0.17 : 0.14
            case _ where symbolPage == .numpad: fraction = 0.14
            case symbols: fraction = 0.11
            default: fraction = 0.09
            }
            button.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: fraction).isActive = true
        }
        applyTheme()
        // Request the height of these rows as part of rebuilding them.
        updateKeyboardHeight()
    }

    private func applyTheme() {
        let palette = theme.palette
        let extendsToToolbar = themeBehindToolbar && theme != .system && !isSearchingEmoji
        let toolbarTheme = extendsToToolbar ? theme : .system
        toolbar.overrideUserInterfaceStyle = toolbarTheme.toolbarStyle
        let ink = toolbarTheme.toolbarInk
        speechButton.tintColor = toolbarTheme.microphoneTint
        micOnlineDot.backgroundColor = palette.onlineDotTint
        quickPaste?.applyTint(speechButton.tintColor)
        for button in actionButtons.values { button.tintColor = ink }
        expandToolbarButton.tintColor = ink
        speechProgress.color = ink
        speechPreview.tintColor = speechButton.tintColor
        speechPreview.setTitleColor(displayedUndoID == nil ? ink : speechButton.tintColor, for: .normal)
        speechPreview.setTitleColor(ink, for: .disabled)
        candidates.tintColor = ink
        menuChevron.tintColor = extendsToToolbar ? ink : .secondaryLabel
        updateTypingBackdrop(coversTop: extendsToToolbar)
        rows.overrideUserInterfaceStyle = theme.style
        bottom.overrideUserInterfaceStyle = theme.style
        for key in keyArea.keys { key.palette = palette }
    }

    private func updateTypingBackdrop(coversTop: Bool) {
        if coversTop != backdropAtTop.isActive {
            if coversTop {
                backdropAtKeys.isActive = false
                backdropAtTop.isActive = true
            } else {
                backdropAtTop.isActive = false
                backdropAtKeys.isActive = true
            }
        }
        typingBackdrop.display(theme, coverage: coversTop ? .includingToolbar : .belowToolbar)
    }

    private var canReturn: Bool {
        isSearchingEmoji || activeProxy.enablesReturnKeyAutomatically != true || activeProxy.hasText
    }

    private func updateReturnAvailability() {
        (toolPanel as? HandwritingPanel)?.updateReturn(type: activeProxy.returnKeyType, enabled: canReturn)
        guard let returnButton else { return }
        let enabled = canReturn
        guard returnButton.isEnabled != enabled else { return }
        returnButton.isEnabled = enabled
        returnButton.alpha = enabled ? 1 : 0.45
    }

    private func returnKey() -> KeyButton {
        let action = isSearchingEmoji ? .search : currentReturnKey
        let title: String
        var symbol: String?
        switch (action, language) {
        case (.search, _): (title, symbol) = ("Search", "magnifyingglass")
        case (.go, .english): title = "Go"
        case (.next, .english): title = "Next"
        case (.done, .english): title = "Done"
        case (.send, .english): title = "Send"
        case (.join, .english): title = "Join"
        case (.route, .english): title = "Route"
        case (.continue, .english): title = "Continue"
        default: (title, symbol) = ("Return", "return")
        }
        let button = KeyButton(title: title, symbol: symbol, modifier: true)
        button.addTarget(self, action: #selector(tapReturn), for: .touchUpInside)
        return button
    }

    @objc private func holdEmojiShortcut(_ gesture: UILongPressGestureRecognizer) {
        guard let key = gesture.view as? KeyButton else { return }
        switch gesture.state {
        case .began:
            cancelGestures()
            let face = UIImage(systemName: "face.smiling", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 28, weight: .medium))
            keyPopup.show(["Emoji"], for: key, in: board, start: gesture.location(in: board), symbol: face)
        case .ended:
            if keyPopup.isChoosingAlternate(for: key) { openEmoji() }
        case .cancelled, .failed:
            if keyPopup.isChoosingAlternate(for: key) { keyPopup.dismiss() }
        default: break
        }
    }

    private func openEmoji() {
        if deferDuringCaretAdjustment({ [weak self] in self?.openEmoji() }) { return }
        cancelAutomaticUndo()
        caseChoice = nil
        finishTypingHistory()
        deferredSpace = DeferredEnglishSpace()
        doubleSpace = DoubleSpaceShortcut()
        guard finishComposition() else { return }
        cancelGestures()
        guard emojiPicker == nil else { return }
        clearTranslation()
        playKeyFeedback()
        let picker = EmojiPicker(topInset: contentTopInset, longPressDelay: longPressDelay, deleteButton: deleteKey())
        // The typing surface is hidden in browse and stops below the search header.
        // Keep iOS forwarding touches even on the clear area around the arrow.
        picker.backgroundColor = touchSurface.backgroundColor
        emojiTarget = EmojiInputTarget(document: HostContext.identifier(activeProxy))
        picker.onInsert = { [weak self, weak picker] value in
            guard let self, let picker, self.emojiPicker === picker else { return false }
            return self.insertEmoji(value)
        }
        picker.onClose = { [weak self, weak picker] in
            guard let self, let picker, self.emojiPicker === picker else { return }
            self.closeEmoji()
        }
        picker.onSearchLayoutChange = { [weak self] in self?.updateEmojiLayout() }
        picker.translatesAutoresizingMaskIntoConstraints = false
        board.addSubview(picker)
        NSLayoutConstraint.activate([picker.topAnchor.constraint(equalTo: board.topAnchor),
            picker.leadingAnchor.constraint(equalTo: board.safeAreaLayoutGuide.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: board.safeAreaLayoutGuide.trailingAnchor)])
        let bottom = picker.bottomAnchor.constraint(equalTo: board.safeAreaLayoutGuide.bottomAnchor)
        bottom.isActive = true
        pickerBottom = bottom
        emojiPicker = picker
        visibleSpeechContext = nil
        refreshDictation()
        updateSuggestions()
        setTypingHidden(true)
    }

    private func setTypingHidden(_ hidden: Bool) {
        keyArea.isHidden = hidden
        typingBackdrop.isHidden = hidden
        touchSurface.isHidden = hidden
    }

    private func updateEmojiLayout() {
        guard let picker = emojiPicker else { return }
        if isSearchingEmoji != picker.isSearching {
            clearRecentTap()
            capsLockDocument = nil
            isSearchingEmoji = picker.isSearching
            if isSearchingEmoji {
                let previous = UserDefaults.standard.string(forKey: "emojiSearchLanguage")
                emojiSearchLanguage = activeLayout.extra == nil && TypingLayout.primary.allSatisfy(enabledLayouts.contains)
                    ? activeLayout.language : Language(rawValue: previous ?? "") ?? activeLayout.language
            }
            emojiTarget?.search = isSearchingEmoji ? HostContext(activeProxy) : nil
            if !isSearchingEmoji, primaryLanguage != typingCode { primaryLanguage = typingCode }
            pickerBottom?.isActive = false
            let bottom = isSearchingEmoji ? keyArea.topAnchor : board.safeAreaLayoutGuide.bottomAnchor
            // The taller header now includes the gap above the typing rows.
            let constraint = picker.bottomAnchor.constraint(equalTo: bottom)
            constraint.isActive = true
            pickerBottom = constraint
            setTypingHidden(!isSearchingEmoji)
            manualShiftContext = nil
            symbolPage = nil
            shift = language == .english && englishShift(for: HostContext(activeProxy))
            rebuild()
        } else {
            updateKeyboardHeight()
        }
    }

    private func closeEmoji() {
        guard let picker = emojiPicker else { return }
        cancelGestures()
        let wasSearching = isSearchingEmoji
        picker.removeFromSuperview()
        emojiPicker = nil
        pickerBottom = nil
        isSearchingEmoji = false
        emojiTarget = nil
        if primaryLanguage != typingCode { primaryLanguage = typingCode }
        setTypingHidden(false)
        if observingSpeech {
            trackSpeechContext(HostContext(activeProxy))
            refreshDictation()
            refreshQuickPaste()
        }
        if wasSearching {
            capsLockDocument = nil
            manualShiftContext = nil
            // Emoji is opened from letters, including after an explicit abc in a numeric field.
            symbolPage = nil
            shift = language == .english && englishShift(for: HostContext(activeProxy))
            rebuild()
        } else {
            updateKeyboardHeight()
        }
        updateSuggestions()
    }

    private func typeEmoji(_ value: EmojiItem) {
        guard hostIsActive, permitsLocalTextActions, !emojiRow.isHidden,
              !keyArea.isHidden, keyArea.isUserInteractionEnabled else { return }
        if deferDuringCaretAdjustment({ [weak self] in self?.typeEmoji(value) }) { return }
        caseChoice = nil
        finishTypingHistory()
        if insertEmoji(value.glyph) { emojiRow.record(value.glyph) }
    }

    private func insertEmoji(_ value: String) -> Bool {
        guard canRouteEmojiInput() else { return false }
        clearRecentTap()
        playKeyFeedback()
        // Let the picker save the selection before closing search on a host edit.
        isInsertingEmoji = true
        defer { isInsertingEmoji = false }
        insertHostText(value)
        return true
    }

    // The triggering action belongs to the picker. Closing search must not
    // reinterpret a query key (especially Delete or Return) as a host edit.
    private func canRouteEmojiInput() -> Bool {
        guard let emojiTarget else { return true }
        guard !isInsertingEmoji else { return false }
        guard hostIsActive, viewIfLoaded?.window != nil, emojiTarget.accepts(HostContext(activeProxy)) else {
            closeEmoji()
            return false
        }
        return true
    }

    @discardableResult
    private func finishComposition() -> Bool {
        editor.finish(in: editHost)
    }

    private func cancelAutomaticUndo() {
        automaticUndoProbe = nil
        automaticReplacement.cancelUndo()
    }

    private func interruptAutomaticUndo() {
        // Resuming the same host before the task wakes must not replay a key.
        automaticUndoTask?.cancel()
        automaticUndoReturn?()
        automaticUndoReturn = nil
        automaticUndoTask = nil
        afterCaretAdjustment.removeAll()
        cancelAutomaticUndo()
    }

    private func deferDuringCaretAdjustment(_ action: @escaping () -> Void) -> Bool {
        guard automaticUndoTask != nil || cursorMoveTask != nil || translationCaretTask != nil else { return false }
        afterCaretAdjustment.append((automaticUndoProbe?.document ?? editHost.context.document, action))
        return true
    }

    private func requestAutomaticUndoConfirmation() {
        // WebKit may keep echoing an unclipped insertion through the proxy.
        // Refresh it with a short caret round trip before trusting bulk undo.
        let caret = editHost.context
        guard hostIsActive, viewIfLoaded?.window != nil, automaticReplacement.canUndo(at: caret) else {
            cancelAutomaticUndo()
            return
        }
        let forward: Bool
        if let next = caret.after?.first {
            guard next.utf16.count == 1 else {
                cancelAutomaticUndo()
                deleteFromHost(afterProbe: true)
                return
            }
            forward = true
        } else { forward = false }
        let replacement = automaticReplacement
        editHost.moveCaret(byUTF16: forward ? 1 : -1)
        automaticUndoProbe = editHost.context
        automaticUndoReturn = { [weak self] in
            guard let self, replacement.returnCaret(from: editHost.context, to: caret) != nil else { return }
            editHost.moveCaret(byUTF16: forward ? -1 : 1)
        }
        automaticUndoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000)
            guard !Task.isCancelled, let self else { return }
            let probe = editHost.context
            guard let destination = replacement.returnCaret(from: probe, to: caret) else {
                // Never invert a refused move. Only an unchanged caret is
                // eligible for the user's original, ordinary Backspace.
                automaticUndoReturn = nil
                cancelAutomaticUndo()
                let unchanged = probe == caret
                if unchanged { deleteFromHost(afterProbe: true) }
                finishAutomaticUndoProbe(applyQueuedInput: unchanged)
                return
            }
            let refreshed = destination == caret && (forward || probe.after?.isEmpty == false)
            automaticUndoReturn?()
            automaticUndoReturn = nil
            try? await Task.sleep(nanoseconds: 20_000_000)
            guard !Task.isCancelled else { return }
            let restored = editHost.context
            guard restored.matchesCaret(in: destination, before: destination.before ?? "", after: destination.after ?? "") else {
                finishAutomaticUndoProbe()
                return
            }
            automaticReplacement.observe(restored)
            if refreshed { automaticReplacement.confirmUndo(at: restored) }
            else { automaticReplacement.cancelUndo() }
            automaticUndoProbe = nil
            deleteFromHost(afterProbe: true)
            finishAutomaticUndoProbe(applyQueuedInput: true)
        }
    }

    private func finishAutomaticUndoProbe(applyQueuedInput: Bool = false) {
        automaticUndoTask = nil
        automaticUndoProbe = nil
        automaticUndoReturn = nil
        automaticReplacement.cancelUndo()
        textDidChange(nil)
        finishQueuedInput(apply: applyQueuedInput)
    }

    private func finishQueuedInput(apply: Bool) {
        let actions = afterCaretAdjustment
        afterCaretAdjustment.removeAll()
        guard apply else { return }
        for pending in actions {
            let context = editHost.context
            guard hostIsActive, viewIfLoaded?.window != nil, let document = pending.document,
                  context.document == document, context.selection?.isEmpty != false else { break }
            pending.action()
        }
    }

    private func isAutomaticUndoProbe(_ context: HostContext) -> Bool {
        guard let probe = automaticUndoProbe else { return false }
        return context.matchesCaret(in: probe, before: probe.before ?? "", after: probe.after ?? "")
    }

    private func insert(_ value: String, mayReviseWa: Bool = false) {
        dismissQuickPaste()
        if deferDuringCaretAdjustment({ [weak self] in self?.insert(value) }) { return }
        cancelAutomaticUndo()
        guard canRouteEmojiInput() else { return }
        playKeyFeedback()
        doubleSpace = DoubleSpaceShortcut()
        if symbolPage != nil { typedOnSymbols = true }
        let composes = language == .burmese && symbolPage == nil && (!usesBurmeseComposition
            ? value.unicodeScalars.first.map(RegionalLanguage.isLetterOrMark) == true
            : (BurmeseComposition.canCompose(value) || (isSearchingEmoji
                ? BurmeseComposition.isDigit(value)
                : editor.mayComposeDigit(value) && allowsAutomaticWordSpacing)))
        if isSearchingEmoji {
            emojiPicker?.appendToQuery(value, composingBurmese: composes, correctingAA: correctsAA)
            didType()
            return
        }
        guard composes else {
            insertLiteral(value)
            return
        }
        guard let prior = editInlineIfNeeded({ compose(value, mayReviseWa: mayReviseWa) }) else { return }
        if learnsWords {
            persist(typingHistory.settled(at: prior))
            typingHistory.composed(value, from: prior, to: suggestionContext)
        }
        didType(key: (value, prior))
    }

    private func compose(_ value: String, mayReviseWa: Bool) -> HostContext? {
        if allowsAutomaticWordSpacing, language.needsWordSpace(before: value, at: suggestionContext) {
            // Commit the separator outside the Burmese marked syllable.
            guard finishComposition() else { return nil }
            guard let edit = capitalizePronoun(before: " ", at: editHost.context) else { return nil }
            insertAndObserve(" ", at: edit.context)
            let spaced = editHost.context
            guard spaced == edit.context || spaced.matchesCaret(in: edit.context,
                before: (edit.context.before ?? "") + " ", after: edit.context.after ?? "") else { return nil }
        }
        confirmPick()
        let prior = suggestionContext
        editor.type(value, correctingAA: usesBurmeseComposition && correctsAA, mayReviseWa: mayReviseWa,
                    regional: regional, in: editHost)
        return prior
    }

    @objc private func holdGlobe(_ gesture: UILongPressGestureRecognizer) {
        guard let key = gesture.view else { return }
        switch gesture.state {
        case .began:
            cancelGestures()
            let layouts = typingLayouts
            let current = layouts.firstIndex { $0.language == language && $0.extra == regional }
            let menu = LanguageMenu(in: board, above: key, titles: layouts.map(\.title), selected: current) { [weak self] index in
                self?.switchTypingLanguage(to: layouts[index])
            }
            menu.present(in: board)
            languageMenu = menu
            playKeyFeedback(for: .alternatesOnly)
        case .changed, .ended:
            languageMenu?.track(gesture)
        case .cancelled, .failed:
            languageMenu?.removeFromSuperview()
        default: break
        }
    }

    @objc private func swipeSpace(_ gesture: UISwipeGestureRecognizer) {
        guard gesture.state == .ended, showsSwitch else { return }
        clearRecentTap()
        playKeyFeedback()
        switchTypingLanguage(to: adjacentLayout(previous: gesture.direction == .right))
    }

    private func prepareCursorMovement() {
        automaticReplacement = AutomaticTextReplacement()
        automaticUndoProbe = nil
        finishTypingHistory()
        deferredSpace = DeferredEnglishSpace()
        doubleSpace = DoubleSpaceShortcut()
        manualShiftContext = nil
        finishComposition()
    }

    @objc private func holdSpace(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: board)
        switch gesture.state {
        case .began:
            guard !isSearchingEmoji, automaticUndoTask == nil, translationCaretTask == nil, let document = HostContext.identifier(activeProxy) else { return }
            cancelGestures()
            prepareCursorMovement()
            cursorDrag = SpacebarCursorDrag(document: document, point: point)
            rows.alpha = 0.65
            bottom.alpha = 0.65
            updateSuggestions()
        case .changed, .ended:
            guard cursorDrag != nil else { return }
            let context = HostContext(activeProxy)
            if let document = context.document, cursorDrag?.document == document {
                if let steps = cursorDrag?.steps(to: point), steps != 0 {
                    queuedCursorSteps.append(steps)
                    moveCursor(in: document)
                }
                if gesture.state == .changed { return }
            }
            finishCursorDrag()
        case .cancelled, .failed:
            if cursorDrag != nil { finishCursorDrag() }
        default: break
        }
    }

    private func moveCursor(in document: UUID) {
        guard cursorMoveTask == nil else { return }
        while !queuedCursorSteps.isEmpty {
            let steps = queuedCursorSteps.removeFirst()
            let context = editHost.context
            guard context.document == document, context.selection?.isEmpty != false else {
                queuedCursorSteps.removeAll()
                finishQueuedInput(apply: false)
                return
            }
            if let correction = SpacebarCursorDrag.move(steps, document: document, in: editHost) {
                waitForCursorCorrection(correction, document: document)
                return
            }
        }
        cursorMovementSettled()
    }

    private func cursorMovementSettled(applyQueuedInput: Bool = true) {
        if cursorDrag == nil {
            updateEnglishShift()
            updateSuggestions()
        }
        finishQueuedInput(apply: applyQueuedInput)
    }

    private func waitForCursorCorrection(_ correction: SpacebarCursorDrag.Correction, document: UUID) {
        // Do not compound provisional positions during a fast drag. Only
        // advance the extra units if the host reports the exact interior caret.
        cursorMoveTask = Task { [weak self] in
            var adjusted = false
            for delay: UInt64 in [16_000_000, 32_000_000, 48_000_000] {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, let self else { return }
                if !adjusted { adjusted = correction.finish(in: editHost) }
                if adjusted, correction.atDestination(editHost.context) { break }
            }
            guard !Task.isCancelled, let self else { return }
            cursorMoveTask = nil
            if correction.atDestination(editHost.context) { moveCursor(in: document) }
            else {
                queuedCursorSteps.removeAll()
                cursorMovementSettled(applyQueuedInput: false)
            }
        }
    }

    private func finishCursorDrag() {
        cancelGestures(finishingDrag: true)
        updateEnglishShift()
        updateSuggestions()
    }

    private func tapSpace() {
        if deferDuringCaretAdjustment({ [weak self] in self?.tapSpace() }) { return }
        guard canRouteEmojiInput() else { return }
        deferredSpace = DeferredEnglishSpace()
        if isSearchingEmoji {
            emojiPicker?.appendToQuery(" ")
        } else {
            guard editInlineIfNeeded({ insertSpace() }) != nil else { return }
        }
        returnToLettersAfterSeparator()
        didType()
    }

    private func insertSpace() -> HostContext? {
        guard finishComposition() else { return nil }
        let proxy = activeProxy
        let context = HostContext(proxy)
        if autoTextReplacement, allowsAutomaticWordSpacing,
           !(wordSuggestions && ArithmeticSuggestion(at: context) != nil),
           automaticReplacement.permitsExpansion(at: context),
           caseChoice?.action(at: context) != .keepSpelling,
           let expansion = automaticReplacement.expand(textReplacements.matches(at: context), at: context, in: editHost) {
            settleWord?.cancel()
            typingHistory = TypingHistory()
            caseChoice = nil
            doubleSpace = DoubleSpaceShortcut()
            _ = doubleSpace.separator(for: language, at: expansion.beforeSpace)
            return context
        }
        cancelAutomaticUndo()
        // A failed shortcut expansion can still have edited the host.
        guard HostContext(proxy) == context, let edit = capitalizePronoun(before: " ", at: context) else { return nil }
        if (language == .burmese || fieldLayout.usesSentenceShortcuts),
           let separator = doubleSpace.separator(for: language, at: edit.context) {
            caseChoice = nil
            typingHistory.observe(edit.context)
            finishTypingHistory()
            let match = TextReplacementMatch(input: " ", replacement: separator)
            _ = match.replace(at: edit.context, in: editHost)
        } else {
            insertAndObserve(" ", at: edit.context, originalSpelling: edit.original)
        }
        return context
    }

    private func returnToLettersAfterSeparator() {
        guard symbolPage != nil, symbolPage != .numpad, typedOnSymbols, initialSymbolPage == nil else { return }
        symbolPage = nil
        typedOnSymbols = false
        manualShiftContext = nil
        shift = language == .english && englishShift(for: HostContext(activeProxy))
        rebuild()
    }

    @objc private func tapReturn() {
        clearRecentTap()
        if deferDuringCaretAdjustment({ [weak self] in self?.tapReturn() }) { return }
        guard canRouteEmojiInput() else { return }
        guard canReturn else { return }
        if let draft = draftSession?.view, draft.document === draft.title, !isSearchingEmoji {
            focusDraft(draft.body)
            return
        }
        if !isSearchingEmoji { finishAddress() }
        let dismissAfterSearch = !isSearchingEmoji && activeProxy.returnKeyType == .search
        let sendReturn = { [weak self] in
            guard let self else { return }
            self.insertLiteral("\n")
            self.playKeyFeedback()
            if dismissAfterSearch { self.dismissKeyboard() }
        }
        if !isSearchingEmoji, editor.isMarked, let document = HostContext.identifier(activeProxy) {
            // WebKit treats Return in an active IME transaction as confirmation
            // of the syllable. Send the host action after that edit is committed.
            guard finishComposition() else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.viewIfLoaded?.window != nil,
                      HostContext.identifier(self.activeProxy) == document else { return }
                sendReturn()
            }
        } else {
            sendReturn()
        }
    }

    private func insertLiteral(_ value: String) {
        guard canRouteEmojiInput() else { return }
        if isSearchingEmoji {
            if value == "\n" { emojiPicker?.confirmSearch() }
            else { emojiPicker?.appendToQuery(value) }
            didType()
            return
        }
        insertHostText(value, applyingWordSpacing: symbolPage == nil)
        if value == "\n" { returnToLettersAfterSeparator() }
    }

    private var allowsAutomaticWordSpacing: Bool {
        allowsEnglishWordEdits && activeProxy.permitsPersonalSuggestions
    }

    private func capitalizePronoun(before input: String, at context: HostContext) -> (context: HostContext, original: String?)? {
        guard capitalizationStyle != .off, context.before?.last == "i", allowsAutomaticWordSpacing,
              caseChoice?.action(at: context) != .keepSpelling,
              activeProxy.autocapitalizationType != .some(.none),
              let pronoun = EnglishToken.standalonePronoun(at: context, before: input) else { return (context, nil) }
        let changed = pronoun.replace(with: "I", at: context, in: editHost)
        let current = editHost.context
        guard changed || current == context else { return nil }
        return (current, changed ? pronoun.word : nil)
    }

    // Restore composition ownership too if the local document rejects a compound edit.
    private func editInlineIfNeeded(_ operation: () -> HostContext?) -> HostContext? {
        guard let draft = draftSession?.view else { return operation() }
        let original = (editor, automaticReplacement, doubleSpace, caseChoice)
        var before: HostContext?
        guard draft.document.edit({ before = operation() }) else {
            (editor, automaticReplacement, doubleSpace, caseChoice) = original
            return nil
        }
        return before
    }

    private func insertHostText(_ value: String, applyingWordSpacing: Bool = false) {
        cancelAutomaticUndo()
        doubleSpace = DoubleSpaceShortcut()
        guard finishComposition() else { return }
        let context = HostContext(activeProxy)
        let addSpace = applyingWordSpacing && allowsAutomaticWordSpacing &&
            (language.needsWordSpace(before: value, at: context) ||
             (language == .english && deferredSpace.consume(before: value, at: context)))
        deferredSpace = DeferredEnglishSpace()
        let insertion = addSpace ? " " + value : value
        guard let before = editInlineIfNeeded({
            guard let edit = capitalizePronoun(before: insertion, at: context) else { return nil }
            insertAndObserve(insertion, at: edit.context, originalSpelling: edit.original)
            return edit.context
        }) else { return }
        didType(explicitEdit: isInsertingEmoji, key: (insertion, before))
    }

    private var learnsEnglish: Bool { learnsWords && language == .english }

    private var learnsWords: Bool {
        wordSuggestions && personalize && regional == nil && emojiPicker == nil && allowsEnglishWordEdits
    }

    private func persist(_ entry: TypingHistory.Entry?) {
        guard draftSession == nil, let entry else { return }
        LearnedWordStore.shared.record(entry.word, language: entry.language, previous: entry.previous,
                                       earlier: entry.earlier, joined: entry.joined, typed: true, intentionalCase: entry.intentionalCase)
    }

    private func finishTypingHistory() {
        settleWord?.cancel()
        confirmPick()
        persist(typingHistory.finish())
    }

    private func insertAndObserve(_ value: String, at before: HostContext, originalSpelling: String? = nil) {
        confirmPick()
        let choice = caseChoice?.action(at: before)
        let automatic = language == .english && capitalizationStyle != .off && shift && manualShiftContext == nil && capsLockDocument == nil
        let manualLower = language == .english && !shift && (manualShiftContext == before || choice == .retryLowercase)
        var next: EnglishCaseChoice.Action?
        if let originalSpelling, value.count == 1 { next = .undoCapitalization(original: originalSpelling) }
        else if choice == .keepSpelling, value.count == 1,
                let key = value.first, key.isWhitespace || key.isPunctuation { next = .afterKeptSpelling }
        else if let letter = value.last, value == String(letter) || value == " " + String(letter) {
            if automatic && letter.isUppercase && EnglishToken.isLetter(letter) { next = .automaticInitial }
            if manualLower && letter.isLowercase && EnglishToken.isLetter(letter) { next = .keepSpelling }
        }
        caseChoice = nil
        let address = activeProxy.addressField
        let track = address != nil && address != .prose && !activeProxy.personalContact && addressSuggestions && rememberAddresses
            && (before.before?.isEmpty == false || !editHost.hasText)
        activeProxy.insertText(value)
        if track, let address, address == activeProxy.addressField, !activeProxy.personalContact {
            if let value = addressRun.append(value, field: address, from: before, to: editHost.context) {
                LearnedWordStore.shared.recordAddress(value)
            }
        } else { addressRun = AddressRun() }
        let learn = learnsWords
        guard learn || next != nil else { typingHistory = TypingHistory(); return }
        let after = HostContext(activeProxy)
        if let next, after != before, before.selection?.isEmpty != false,
           after.matchesCaret(in: before, before: (before.before ?? "") + value, after: before.after ?? "") {
            caseChoice = EnglishCaseChoice(action: next, caret: after)
        }
        guard learn else { typingHistory = TypingHistory(); return }
        persist(typingHistory.inserted(value, from: before, to: after, automaticInitial: automatic))
        settleWord?.cancel()
        if typingHistory.awaitsSettlement {
            settleWord = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled, let self, self.learnsWords else { return }
                self.persist(self.typingHistory.settled(at: HostContext(self.activeProxy)))
            }
        }
    }

    private func confirmPick() {
        settlePick?.cancel()
        if wordSuggestions && wordLearning { pendingPick?() }
        pendingPick = nil
    }

    private func stagePick(_ record: @escaping () -> Void) {
        pendingPick = record
        settlePick = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            if !Task.isCancelled { self?.confirmPick() }
        }
    }

    private func didType(explicitEdit: Bool = false, key: (String, HostContext)? = nil) {
        dismissQuickPaste()
        let raw = HostContext(activeProxy)
        let context = editor.contextForSuggestions(raw)
        // Keep the toolbar through Undo, panel dismissal and late host callbacks.
        if explicitEdit {
            clearSuggestions()
            dismissedSuggestionsAt = context
        } else if !isSearchingEmoji {
            dismissedSuggestionsAt = nil
        }
        clippedDraftCaret = nil
        if let (value, prior) = key, prior.document == raw.document, prior.selection?.isEmpty != false,
           prior.before?.last?.isPunctuation == true, prior.after?.isEmpty != false, permitsLocalTextActions {
            // The synchronous proxy can still show the entire sentence.
            // Check for the shortened window only when the next Delete arrives.
            clippedDraftCaret = HostContext(document: prior.document, before: value, after: nil, selection: nil)
        }
        trackSpeechContext(raw, typed: true)
        automaticReplacement.observe(context)
        updateReturnAvailability()
        manualShiftContext = nil
        if language == .english { updateEnglishShift(at: raw) }
        else if shift {
            shift = false
            rebuild()
        }
        updateSuggestions(at: context)
    }

    private func backspace() {
        dismissQuickPaste()
        if deferDuringCaretAdjustment({ [weak self] in self?.backspace() }) { return }
        guard canRouteEmojiInput() else { return }
        doubleSpace = DoubleSpaceShortcut()
        if isSearchingEmoji {
            emojiPicker?.deleteQueryCharacter()
            return
        }
        pendingPick = nil
        addressRun = AddressRun()
        deleteFromHost()
    }

    private func deleteFromHost(afterProbe: Bool = false) {
        if !autoTextReplacement || !allowsAutomaticWordSpacing { cancelAutomaticUndo() }
        if !afterProbe, automaticReplacement.canUndo(at: editHost.context) {
            requestAutomaticUndoConfirmation()
            return
        }
        deferredSpace = DeferredEnglishSpace()
        manualShiftContext = nil
        if case .handled(let restored) = automaticReplacement.undoExpansion(in: editHost) {
            settleWord?.cancel()
            typingHistory = TypingHistory()
            caseChoice = restored ? EnglishCaseChoice(action: .keepSpelling, caret: editHost.context) : nil
            updateReturnAvailability()
            updateEnglishShift()
            updateSuggestions(force: true)
            return
        }
        let before = editHost.context
        let lastChoice = caseChoice
        caseChoice = nil
        let lostPrefix = clippedDraftCaret?.matchesWorkspace(before) == true
        editor.backspace(in: editHost)
        if emojiPicker != nil, before != editHost.context { dismissedSuggestionsAt = suggestionContext }
        clippedDraftCaret = lostPrefix ? HostContext(document: before.document, before: nil, after: nil, selection: nil) : nil
        updateReturnAvailability()
        caseChoice = lastChoice?.afterBackspace(from: before, in: editHost)
        if learnsEnglish { typingHistory.deleted(from: before, to: editHost.context) }
        else { typingHistory = TypingHistory() }
        updateEnglishShift()
        updateSuggestions()
    }

    private var suggestionContext: HostContext {
        editor.contextForSuggestions(HostContext(activeProxy))
    }

    private var allowsEnglishWordEdits: Bool {
        switch activeProxy.keyboardType {
        case nil, .default, .asciiCapable, .webSearch: return true
        default: return false
        }
    }

    private func accept(_ candidate: Completion, context: HostContext, from button: SuggestionButton) {
        if deferDuringCaretAdjustment({ [weak self, weak button] in
            guard let self, let button else { return }
            accept(candidate, context: context, from: button)
        }) { return }
        guard translationPanel == nil, speechPreview.isHidden, wordSuggestions, emojiPicker == nil, activeProxy.permitsPersonalSuggestions,
              suggestionContext == context else { return }
        cancelAutomaticUndo()
        // Updating the editor can immediately remove the tapped button.
        confirmPick()
        let slot = button.convert(button.bounds, to: board)
        deferredSpace = DeferredEnglishSpace()
        doubleSpace = DoubleSpaceShortcut()
        guard finishComposition() else { return }
        if candidate.isArithmetic {
            guard allowsEnglishWordEdits, editHost.context == context else { return }
        }
        guard let result = editInlineIfNeeded({ applySuggestion(candidate, at: context) }) else { return }
        let accepted = candidate.confirmed(from: context, to: result)
        if accepted {
            playKeyFeedback()
            automaticReplacement.keep(at: result)
            caseChoice = nil
            settleWord?.cancel()
            if candidate.keepsSpelling || candidate.isTextReplacement {
                caseChoice = EnglishCaseChoice(action: .keepSpelling, caret: result)
            }
            let english = candidate.title.first.map(EnglishToken.isLetter) == true
            if candidate.action == .emoji { emojiRow.record(candidate.title) }
            let learn = personalize && candidate.action != .emoji && !candidate.isArithmetic && !candidate.isTextReplacement &&
                (!candidate.keepsSpelling || candidate.teachesSpelling) && !candidate.title.contains(" ") &&
                (learnsWords || regional != nil)
            if learn {
                let next = candidate.action == .nextWord
                if next { persist(typingHistory.completed(at: context)) }
                let previous = typingHistory.accepted(candidate.title, from: context, to: result, asNextWord: next)
                let entry = typingHistory.current
                let extra = regional
                let mode: Language = english ? .english : .burmese
                let deliberate = candidate.teachesSpelling || (english && !candidate.title.allSatisfy(\.isUppercase)
                    && candidate.title != candidate.title.lowercased() && !shift)
                // A quick Delete withdraws this pick. Other input confirms it before the next lookup.
                stagePick {
                    LearnedWordStore.shared.record(candidate.title, language: mode, regional: extra,
                        previous: previous, earlier: entry?.earlier, joined: entry?.joined == true,
                        intentionalCase: deliberate)
                }
            } else {
                typingHistory = TypingHistory()
            }
            if !candidate.isArithmetic, english, allowsEnglishWordEdits, symbolPage == nil {
                deferredSpace.remember(result, accepted: candidate.title)
            }
        }
        didType(explicitEdit: candidate.action == .emoji)
        if accepted { highlightAcceptedSuggestion(button, in: slot) }
    }

    private func applySuggestion(_ candidate: Completion, at context: HostContext) -> HostContext? {
        switch candidate.action {
        case .keep, .keepShortcut:
            guard HostContext(activeProxy) == context else { return nil }
        case .textReplacement(let match), .arithmeticResult(let match):
            // Committing a marked syllable may change the proxy's visible window.
            // Revalidate the fully exposed shortcut before making any deletion.
            let committed = HostContext(activeProxy)
            guard committed.matchesCaret(in: context, before: context.before ?? "", after: context.after ?? "") else { return nil }
            let replaced = match.replace(at: committed, in: editHost)
            guard replaced else {
                updateSuggestions(force: true)
                return nil
            }
        case .nextWord:
            guard allowsEnglishWordEdits, symbolPage == nil, editHost.context == context else { return nil }
            activeProxy.insertText(candidate.suffix)
        case .emoji:
            guard emojiSuggestions, regional == nil, symbolPage == nil, !activeProxy.personalContact,
                  allowsEnglishWordEdits, candidate.appendSuffix(at: context, in: editHost) else { return nil }
        case .append, .equation:
            guard candidate.appendSuffix(at: context, in: editHost) else {
                updateSuggestions(force: true)
                return nil
            }
        case .selection:
            guard HostContext(activeProxy) == context else { return nil }
            activeProxy.insertText(candidate.title)
        case .replace(let token):
            guard token.replace(with: candidate.title, at: context, in: editHost) else {
                updateSuggestions()
                return nil
            }
        }
        return HostContext(activeProxy)
    }

    private func highlightAcceptedSuggestion(_ button: SuggestionButton, in slot: CGRect) {
        guard !slot.isEmpty, let label = button.displayedLabel else { return }
        highlightedSuggestion?.removeFromSuperview()
        // Reuse the tapped button so even a fitted, long title keeps its exact geometry.
        button.translatesAutoresizingMaskIntoConstraints = true
        button.autoresizingMask = []
        button.frame = slot
        button.tintColor = candidates.tintColor
        button.isUserInteractionEnabled = false
        button.isAccessibilityElement = false
        button.accessibilityElementsHidden = true
        board.addSubview(button)
        button.layoutIfNeeded()
        let fill = UIView(frame: label.frame.insetBy(dx: -7, dy: -2).intersection(button.bounds))
        fill.backgroundColor = .secondarySystemFill
        fill.layer.cornerRadius = 5
        fill.layer.cornerCurve = .continuous
        button.insertSubview(fill, at: 0)
        highlightedSuggestion = button
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak button] in
            button?.removeFromSuperview()
        }
    }

    private func clearQuickPaste() {
        pasteExpiry?.invalidate()
        pasteExpiry = nil
        pasteCount = nil
        quickPaste?.retire()
        quickPaste = nil
    }

    private func dismissQuickPaste() {
        guard let pasteCount else { return }
        Self.copyWindow.dismiss(pasteCount)
        clearQuickPaste()
    }

    @objc private func clipboardChanged(_ notification: Notification) {
        if hostIsActive { refreshQuickPaste() }
    }

    private func stopPasteMonitor() {
        pasteMonitor?.invalidate()
        pasteMonitor = nil
    }

    // Copy in a host's edit menu can leave the extension active without a
    // pasteboard notification or a caret change. Only check the version here.
    private func monitorPasteChanges() {
        guard pasteMonitor == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                guard self.hostIsActive, self.permitsDictation, Self.copyWindow.enabled else {
                    self.stopPasteMonitor()
                    self.clearQuickPaste()
                    self.updateToolbarLayout()
                    return
                }
                if UIPasteboard.general.changeCount != Self.copyWindow.count { self.refreshQuickPaste() }
            }
        }
        timer.tolerance = 0.12
        pasteMonitor = timer
    }

    private func refreshQuickPaste() {
        defer { updateToolbarLayout() }
        guard draftSession == nil, Self.copyWindow.enabled, hostIsActive, permitsDictation else {
            stopPasteMonitor()
            clearQuickPaste()
            return
        }
        monitorPasteChanges()
        let clipboard = UIPasteboard.general
        let count = clipboard.changeCount
        Self.copyWindow.observe(count)
        let remaining = Self.copyWindow.remaining(for: count)
        guard remaining > 0, clipboard.hasStrings else {
            clearQuickPaste()
            return
        }
        guard pasteCount != count else { return }
        clearQuickPaste()
        pasteCount = count
        pasteExpiry = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dismissQuickPaste()
                self?.updateToolbarLayout()
            }
        }
    }

    private func updateQuickPaste(available: Bool) -> Bool {
        if !hostIsActive && quickPaste?.suspended == true { return true }
        guard available, let count = pasteCount, let document = availableToolDocument,
              Self.copyWindow.remaining(for: count) > 0, speechFieldAllowed, speechAccess else {
            quickPaste?.retire()
            quickPaste = nil
            return false
        }
        if quickPaste?.document == document && quickPaste?.count == count { return true }
        quickPaste?.retire()
        let button = QuickPasteTarget(count: count, document: document) { [weak self] in
            self?.beginQuickPaste(count: count, document: document)
        }
        button.applyTint(speechButton.tintColor)
        button.setPreferredSymbolConfiguration(actionButtons[.saved]?.preferredSymbolConfigurationForImage(in: .normal), forImageIn: .normal)
        button.frame = suggestionSlot.bounds
        button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        suggestionSlot.addSubview(button)
        quickPaste = button
        return true
    }

    private func beginQuickPaste(count: Int, document: UUID) -> ((String?) -> Void)? {
        guard let button = quickPaste, button.count == count, button.document == document,
              availableToolDocument == document, permitsDictation, pasteCount == count,
              Self.copyWindow.remaining(for: count) > 0, UIPasteboard.general.changeCount == count else {
            refreshQuickPaste()
            return nil
        }
        let anchor = editHost.context
        return { [weak self, weak button] text in
            guard let self, let button, quickPaste === button else { return }
            guard availableToolDocument == document, permitsDictation, pasteCount == count,
                  Self.copyWindow.remaining(for: count) > 0, UIPasteboard.general.changeCount == count,
                  editHost.context == anchor else {
                clearQuickPaste()
                refreshQuickPaste()
                return
            }
            dismissQuickPaste()
            guard let text, SavedText(text: text).valid else {
                let notice = text == nil ? "Paste unavailable" : "Paste up to 4096 characters"
                // An earlier timeout must not clear a second identical error.
                let failure = InlineNotice.paste(notice, UUID())
                inlineNotice = failure
                refreshDictation()
                UIAccessibility.post(notification: .announcement, argument: notice)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self, inlineNotice == failure else { return }
                    inlineNotice = nil
                    refreshDictation()
                }
                return
            }
            insertClipboardText(text, at: anchor) { self.availableToolDocument == document && self.permitsDictation }
        }
    }

    @discardableResult
    private func insertClipboardText(_ text: String, at anchor: HostContext, eligible: () -> Bool) -> Bool {
        guard finishComposition() else { return false }
        finishTypingHistory()
        clearRecentTap()
        cancelAutomaticUndo()
        caseChoice = nil
        deferredSpace = DeferredEnglishSpace()
        doubleSpace = DoubleSpaceShortcut()
        let before = editHost.context
        if eligible(), before == anchor {
            let wasEmpty = !editHost.hasText
            activeProxy.insertText(text)
            editUndo.recordPaste(text, from: before, to: editHost.context, wasEmpty: wasEmpty)
            playKeyFeedback()
            didType(explicitEdit: true)
            refreshDictation()
            return true
        }
        updateToolbarLayout()
        return false
    }

    private func sizeToolbarIcons() {
        for (action, button) in actionButtons {
            let size: CGFloat = action == .hide ? 15 : action == .translate ? 18 : 17
            button.setPreferredSymbolConfiguration(.init(pointSize: size + (wideToolbar ? 2 : 0), weight: .regular), forImageIn: .normal)
        }
        speechPreview.setPreferredSymbolConfiguration(.init(pointSize: wideToolbar ? 17 : 15, weight: .regular), forImageIn: .normal)
        speechButton.setPreferredSymbolConfiguration(.init(pointSize: wideToolbar ? 20 : 18, weight: .regular), forImageIn: .normal)
        quickPaste?.setPreferredSymbolConfiguration(actionButtons[.saved]?.preferredSymbolConfigurationForImage(in: .normal), forImageIn: .normal)
    }

    private func performToolbarAction(_ action: ToolbarAction) {
        guard actionButtons[action]?.isHidden == false, actionButtons[action]?.isEnabled == true else { return }
        switch action {
        case .saved: openSavedText()
        case .hide: hideKeyboard()
        case .translate: openWorkspace()
        case .translateNow: openWorkspace(.translate)
        case .readAloud: openWorkspace(.readAloud)
        case .refine: if workspaceOnline { openWorkspace(.refine) }
        case .suggestReplies: if workspaceOnline { openWorkspace(.suggestReplies) }
        case .instruction: if workspaceOnline { openWorkspace(.instruction) }
        case .handwriting: openHandwriting()
        case .emoji: openEmoji()
        case .textEditing: openTextEditing()
        case .themes: openToolbarThemes()
        case .resize: resizeKeyboard(.height)
        case .labels: resizeKeyboard(.labels(for: language))
        }
    }

    @objc private func holdTool(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let button = gesture.view as? UIButton, button.isEnabled, !button.isHidden,
              let action = actionButtons.first(where: { $0.value === button })?.key else { return }
        customizeToolbar(action)
    }

    @objc private func holdMic(_ gesture: UILongPressGestureRecognizer) {
        let button = speechButton
        switch gesture.state {
        case .began:
            guard button.isEnabled, !button.isHidden, offlineHold == nil,
                  button.bounds.contains(gesture.location(in: button)),
                  availableToolDocument != nil, workspaceOnline else { return }
            // The recognizer cancels touchUpInside. Only release inside the
            // button may start capture.
            let hint = UILabel()
            hint.text = "Offline"
            hint.font = .preferredFont(forTextStyle: .footnote)
            hint.textAlignment = .center
            hint.backgroundColor = .secondarySystemBackground
            hint.layer.cornerRadius = 12
            hint.clipsToBounds = true
            hint.translatesAutoresizingMaskIntoConstraints = false
            board.addSubview(hint)
            NSLayoutConstraint.activate([
                hint.centerXAnchor.constraint(equalTo: toolbar.centerXAnchor),
                hint.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
                hint.widthAnchor.constraint(greaterThanOrEqualToConstant: 76),
                hint.heightAnchor.constraint(greaterThanOrEqualToConstant: 26)
            ])
            offlineHold = (editHost.context, hint)
            if hapticMode != .off, KeyboardHaptics.isSupported { keyFeedback.play(hapticStrength) }
        case .changed, .ended, .cancelled, .failed:
            guard let hold = offlineHold else { return }
            let inside = button.bounds.contains(gesture.location(in: button))
            if gesture.state == .changed && inside { return }
            cancelOfflineHold()
            guard gesture.state == .ended, inside, hold.anchor.matchesWorkspace(editHost.context) else { return }
            dictateOffline()
        default: break
        }
    }

    private func cancelOfflineHold() {
        offlineHold?.hint.removeFromSuperview()
        offlineHold = nil
    }

    private func dictateOffline() {
        guard speechButton.isEnabled, !speechButton.isHidden, availableToolDocument != nil,
              displayedSpeechAction == .localStart else { return }
        tapDictation(offline: true)
    }

    private func setCustomizeAction(_ action: ToolbarAction, on button: UIButton) {
        button.accessibilityHint = "Hold to customize the toolbar."
        button.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Customize Toolbar") { [weak self] _ in
            self?.customizeToolbar(action)
            return true
        }]
    }

    private func customizeToolbar(_ initial: ToolbarAction?) {
        guard draftSession == nil else { return }
        guard let document = availableToolDocument, !showsSpeechStrip, !companionUsingMicrophone,
              initial.map(toolbarActions.contains) ?? true else { return }
        playKeyFeedback()
        let wide = wideToolbar
        let panel = ToolbarEditor(wide: wide, actions: toolbarActions, initial: initial, changed: { [weak self] actions in
            guard let self, toolDocument == document, toolPanel is ToolbarEditor, wideToolbar == wide else { return }
            toolbarActions = actions
            ToolbarAction.save(actions, wide: wide)
            updateToolbarLayout(widthChanged: true)
        }, close: { [weak self] in self?.closeTool() })
        presentTool(panel, document: document)
    }

    // Keep the same controls mounted during lookups and speech updates.
    private func showActions(_ actions: [ToolbarAction], layout: ShortcutLayout) {
        guard actions != visibleActions || layout != shortcutLayout else { return }
        NSLayoutConstraint.deactivate(actionWidths)
        for action in visibleActions where !actions.contains(action) {
            guard let button = actionButtons[action] else { continue }
            if button.isTracking { button.cancelTracking(with: nil) }
            button.isHidden = true
        }
        let buttons = actions.compactMap { actionButtons[$0] }
        for (index, button) in buttons.enumerated() {
            toolbar.insertArrangedSubview(button, at: index + 1)
            button.isHidden = false
        }
        visibleActions = actions
        shortcutLayout = layout
        let index = layout != .idle && !buttons.isEmpty ? 2 : 1
        if toolbar.arrangedSubviews[index] !== suggestionSlot {
            toolbar.insertArrangedSubview(suggestionSlot, at: index)
        }
        // Only the middle changes width. The menu and mic stay anchored.
        guard let first = buttons.first else { actionWidths = []; return }
        actionWidths = buttons.dropFirst().map { $0.widthAnchor.constraint(equalTo: first.widthAnchor) }
        switch layout {
        case .idle: break
        case .paste: actionWidths.append(first.widthAnchor.constraint(equalTo: menuButton.widthAnchor))
        case .wideSuggestions: actionWidths.append(first.widthAnchor.constraint(equalTo: toolbar.widthAnchor, multiplier: 1.0 / 9))
        }
        NSLayoutConstraint.activate(actionWidths)
    }

    private var showsSpeechStrip: Bool {
        if case .paste = inlineNotice { return false }
        return displayedUndoID == nil && translationStatus == nil && (!speechPreview.isHidden || pendingSpeechStart != nil)
    }

    private func updateToolbarLayout(widthChanged: Bool = false) {
        let preview = !speechPreview.isHidden || pendingSpeechStart != nil
        let showingPaste = updateQuickPaste(available: !preview)
        // A fresh copy supersedes completions, including an in-flight lookup.
        // The next edit dismisses Paste and starts a new lookup normally.
        if showingPaste && (!candidates.isHidden || lookup != nil) { clearSuggestions() }
        let idle = candidates.isHidden && !preview && !showingPaste
        if idle && lookup != nil && !widthChanged { return }
        let suggesting = !candidates.isHidden
        let wideSuggestions = suggesting && wideToolbar
        if !preview { stripDismissed = false }
        let compact = showingPaste || (suggesting && !wideSuggestions) || (preview && !stripDismissed)
        expandToolbarButton.isHidden = !compact
        actionButtons[.saved]?.isEnabled = activeProxy.permitsDictationInput && (!stripDismissed || localVoice.phase == .idle)
        let prose = activeProxy.permitsPersonalSuggestions
        var actions = toolbarActions.filter {
            $0 == .handwriting ? activeProxy.permitsDictationInput : prose || !$0.needsProse
        }
        if let draft = draftSession?.view {
            let tools = draft.saved && draft.document === draft.body && textDocumentProxy.permitsPersonalSuggestions
            actions = actions.filter {
                $0 == .hide || $0 == .emoji || $0 == .handwriting ||
                (tools && [.translate, .translateNow, .refine, .readAloud, .instruction].contains($0))
            }
        }
        if compact {
            actions = showingPaste ? [.saved] : []
        } else if wideSuggestions {
            actions = Array(actions.filter { $0 != .handwriting }.prefix(4))
        }
        let minimal = !compact && !wideSuggestions && actions.isEmpty
        showActions(actions, layout: showingPaste ? .paste : wideSuggestions ? .wideSuggestions : .idle)
        suggestionSlot.isHidden = (idle || stripDismissed) && !minimal
        updateSpeechPreviewContrast()
    }

    private func updateSpeechPreviewContrast() {
        let provisional = !localVoice.previewText.isEmpty || localVoice.offlineOffer != nil
        let soften = provisional && inlineNotice == nil && translationStatus == nil
            && !UIAccessibility.isDarkerSystemColorsEnabled
        let opacity = KeyColors.speechDraftOpacity(online: localVoice.isOnline, traits: toolbar.traitCollection)
        speechPreview.alpha = stripDismissed ? 0 : (soften ? opacity : 1)
    }

    private func clearSuggestions() {
        lookup?.cancel()
        lookup = nil
        suggestionRequest = nil
        addressRequest = nil
        candidates.clear()
    }

    private func updateSuggestions(at observedContext: HostContext? = nil, force: Bool = false) {
        defer { updateToolbarLayout() }
        guard translationCaretTask == nil, draftSession?.view.typing != false else { return }
        let field = activeProxy.addressField
        lastSuggestionContext = field == nil ? nil : (observedContext ?? suggestionContext)
        if let dismissedSuggestionsAt {
            if let context = lastSuggestionContext, dismissedSuggestionsAt.matchesWorkspace(context) { return }
            self.dismissedSuggestionsAt = nil
        }
        if let field, let context = lastSuggestionContext, !activeProxy.personalContact, toolPanel == nil,
           translationPanel == nil, speechPreview.isHidden, quickPaste == nil, emojiPicker == nil, !isMovingCursor {
            if let query = AddressQuery(before: context.before ?? "", field: field) {
                typingHistory = TypingHistory()
                deferredSpace = DeferredEnglishSpace()
                guard addressSuggestions, context.document != nil, context.selection?.isEmpty != false,
                      context.after?.first?.isWhitespace != false else {
                    clearSuggestions()
                    return
                }
                showAddresses(query, context: context, force: force)
                return
            }
        }
        guard field == .prose, let context = lastSuggestionContext else {
            typingHistory = TypingHistory()
            deferredSpace = DeferredEnglishSpace()
            clearSuggestions()
            return
        }
        guard toolPanel == nil, translationPanel == nil,
              speechPreview.isHidden, quickPaste == nil, wordSuggestions, emojiPicker == nil, !isMovingCursor else {
            clearSuggestions()
            return
        }
        let mode = language
        let allCaps = (capsLockDocument != nil && capsLockDocument == context.document)
            || (capitalizationStyle != .off && activeProxy.autocapitalizationType == .allCharacters)
        guard context.document != nil, mode != .english || allowsEnglishWordEdits else { clearSuggestions(); return }
        let pendingSpace = deferredSpace.applies(at: context)
        let prediction = regional == nil && allowsEnglishWordEdits && symbolPage == nil
            ? NextWordContext(at: context, language: pendingSpace ? .english : mode, pendingEnglishSpace: pendingSpace) : nil
        guard !pendingSpace || prediction != nil else { clearSuggestions(); return }
        let request = SuggestionRequest(context: context, language: mode, regional: regional, allCaps: allCaps, prediction: prediction,
                                        capitalizePrediction: prediction != nil && mode == .english && shift)
        // UIKit often reports the same edit through multiple delegate callbacks.
        // Keep the visible controls and any touch or menu they're already tracking.
        guard force || request != suggestionRequest else { return }
        clearSuggestions()
        suggestionRequest = request
        if allowsEnglishWordEdits, let calculation = ArithmeticSuggestion(at: context) {
            for choice in calculation.completions {
                addSuggestion(choice, context: context, language: mode)
            }
            return
        }
        let before = context.before ?? "", after = context.after ?? ""
        let selected = context.selection ?? ""
        let token = mode == .english && prediction == nil ? EnglishToken(before: before, after: after) : nil
        let replacements = pendingSpace || caseChoice?.action(at: context) == .keepSpelling ? [] : textReplacements.matches(at: context)
        for replacement in replacements {
            addSuggestion(Completion(title: replacement.replacement, suffix: "", action: .textReplacement(replacement)),
                          context: context, language: mode)
        }
        if let replacement = replacements.first {
            addSuggestion(Completion(title: replacement.input, suffix: "", action: .keepShortcut(replacement.input)),
                          context: context, language: mode)
        }
        guard regional?.hasDictionary != false else { return }
        let owned = typingHistory.entry(at: context)
        let whole = regional == nil && symbolPage == nil && after.isEmpty && selected.isEmpty && prediction == nil
            && allowsEnglishWordEdits && owned != nil && before.hasSuffix(owned?.word ?? "")
        if mode == .english {
            guard token != nil || prediction != nil || whole, selected.isEmpty else { return }
        } else if before.isEmpty && selected.isEmpty { return }
        let immediate = token.flatMap { Completions.joinedPhrase(for: $0, allCaps: allCaps) }
        if replacements.isEmpty, let immediate, let token {
            addSuggestion(immediate, context: context, language: mode)
            addSuggestion(Completion(title: token.word, suffix: "", action: .keep), context: context, language: mode)
        }
        let rankPrefix = regional == nil && symbolPage == nil && allowsEnglishWordEdits && after.isEmpty
            && selected.isEmpty && replacements.isEmpty && immediate == nil
        let offerEmoji = emojiSuggestions && regional == nil && symbolPage == nil && allowsEnglishWordEdits
            && !activeProxy.personalContact && selected.isEmpty && after.isEmpty && replacements.isEmpty && immediate == nil
        lookup = Task { [weak self] in
            defer {
                if !Task.isCancelled, let self {
                    self.lookup = nil
                    self.updateToolbarLayout()
                }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return }
            let history = self?.personalize == true ? await LearnedWordStore.shared.snapshot() : LearnedWords()
            guard !Task.isCancelled, let owner = self else { return }
            let apple = token.flatMap { $0.right.isEmpty ? owner.englishCompletions.words(for: $0.left) : nil } ?? []
            let guesses = token.map { owner.englishCompletions.guesses(for: $0.word) } ?? []
            let results: [Completion] = await Task.detached(priority: .utility) {
                func rankedWords() -> [Completion] {
                    if let prediction {
                        let matched = owned.flatMap { prediction.lastWord.hasSuffix(Completions.key($0.word)) ? $0 : nil }
                        let personal = NextWordContext.personal(in: history, after: matched?.word ?? prediction.lastWord,
                            earlier: matched?.previous ?? prediction.previousWord, spaced: !prediction.needsSpace,
                            shift: request.capitalizePrediction, allCaps: allCaps)
                        return prediction.suggestions(shift: request.capitalizePrediction, allCaps: allCaps, personal: personal)
                    }
                    let ranking = history.ranking(for: mode, regional: request.regional,
                        previous: owned?.previous ?? token?.previousWord(in: before), earlier: owned?.earlier,
                        joined: owned?.joined == true, prefix: token?.word,
                        fuzzy: token.flatMap { $0.right.isEmpty ? EnglishPrefix($0.word) : nil })
                    let learned = ranking.words
                    if let extra = request.regional {
                        guard selected.isEmpty else { return [] }
                        return RegionalWordList.load(extra).matches(before: before, after: after, learned: learned)
                    }
                    if !selected.isEmpty { return Completions.selectedBurmese(selected, learned: learned) }
                    let ordinary: [Completion]
                    if let token {
                        ordinary = Completions.englishSuggestions(token, apple: apple, guesses: guesses,
                            learned: learned, allCaps: allCaps, personalCase: ranking.personalCase,
                            context: NextWordContext.continuations(before: before, token: token),
                            associations: ranking.associations)
                    } else {
                        ordinary = Completions.matches(before: String(before.unicodeScalars.suffix(96)),
                            after: after, language: mode, learned: learned)
                    }
                    var completions = rankPrefix ? PrefixPredictions.shared.ranked(ordinary, before: before,
                        language: mode, associations: ranking.associations, allCaps: allCaps) : ordinary
                    guard whole, let owned else { return completions }
                    if rankPrefix, mode == .burmese,
                       owned.word.unicodeScalars.count > 1 || completions.filter({ $0.learned }).count < 2,
                       let pair = history.joinedBurmese(prefix: owned.word),
                       !completions.contains(where: { $0.suffix == pair.suffix }) {
                        // Preserve the strongest ordinary match and its position.
                        completions.insert(pair, at: min(1, completions.count))
                    }
                    let next = NextWordContext.personal(in: history, after: owned.word, earlier: owned.previous,
                        spaced: false, shift: false, allCaps: allCaps)
                    return next + completions.filter { item in
                        !next.contains { $0.suffix == item.suffix || $0.title == item.title }
                    }
                }
                let words = rankedWords()
                guard offerEmoji, let glyph = EmojiSuggestions.match(before: before, language: mode) else { return words }
                return EmojiSuggestions.adding(glyph, to: words)
            }.value
            guard !Task.isCancelled, let self, self.suggestionRequest == request, self.suggestionContext == context,
                  self.activeProxy.permitsPersonalSuggestions else { return }
            let additional = results.filter {
                $0 != immediate && ((immediate == nil && replacements.isEmpty) || !$0.keepsSpelling)
            }
            guard !additional.isEmpty, !self.candidates.isTracking else { return }
            for candidate in additional {
                self.addSuggestion(candidate, context: context, language: mode)
            }
        }
    }

    private func finishAddress() {
        if let address = addressRun.finish(), rememberAddresses && addressSuggestions {
            LearnedWordStore.shared.recordAddress(address)
        }
    }

    private func removeAddress(_ value: String?) {
        addressRun = AddressRun()
        clearSuggestions()
        LearnedWordStore.shared.removeAddress(value) { [weak self] saved in
            self?.learnedWordsRemoved(saved)
            self?.updateSuggestions(force: true)
        }
    }

    private func showAddresses(_ query: AddressQuery, context: HostContext, force: Bool) {
        if !force, addressRequest?.0 == query, addressRequest?.1 == context { return }
        clearSuggestions()
        addressRequest = (query, context)
        let remember = rememberAddresses && query.field != .prose
        func current(_ owner: KeyboardViewController) -> Bool {
            owner.hostIsActive && !owner.activeProxy.personalContact &&
                owner.addressRequest?.0 == query && owner.addressRequest?.1 == context &&
                owner.activeProxy.addressField == query.field && owner.addressSuggestions &&
                (!remember || owner.rememberAddresses) && owner.suggestionContext == context
        }
        lookup = Task { [weak self] in
            let saved = remember ? await LearnedWordStore.shared.snapshot().addresses : nil
            guard !Task.isCancelled, let self, current(self) else { return }
            self.lookup = nil
            for pick in query.matches(saved ?? AddressHistory()) {
                let button = SuggestionButton(type: .system)
                button.visualInsets = UIEdgeInsets(top: self.contentTopInset, left: 0, bottom: self.keyArea.spacing, right: 0)
                button.accessibilityIdentifier = "completion." + pick.title
                self.candidates.add(button, choice: Completion(title: pick.title, suffix: pick.suffix), size: 17)
                button.addAction(UIAction { [weak self] _ in
                    guard let self, current(self), self.availableToolDocument == context.document,
                          self.finishComposition(), current(self) else { return }
                    self.clearRecentTap()
                    self.cancelAutomaticUndo()
                    self.activeProxy.insertText(pick.suffix)
                    let result = self.editHost.context
                    if remember && !self.activeProxy.personalContact && self.activeProxy.addressField == query.field &&
                        result.matchesCaret(in: context, before: (context.before ?? "") + pick.suffix, after: context.after ?? "") {
                        if query.field == .url || pick.title.contains("@") {
                            self.addressRun = AddressRun()
                            LearnedWordStore.shared.recordAddress(pick.title)
                        } else {
                            _ = self.addressRun.append(pick.suffix, field: query.field, from: context, to: result)
                            self.finishAddress()
                        }
                    }
                    self.didType()
                }, for: .touchUpInside)
                if let value = pick.remembered {
                    button.menu = UIMenu(children: [UIAction(title: "Forget This Suggestion", attributes: .destructive) { [weak self] _ in
                        guard let self, current(self) else { return }
                        self.removeAddress(value)
                    }])
                }
            }
            self.updateToolbarLayout()
        }
    }

    private func addSuggestion(_ candidate: Completion, context: HostContext, language mode: Language) {
        guard candidates.canAdd(candidate) else { return }
        let extra = regional
        let button = SuggestionButton(type: .system)
        button.visualInsets = UIEdgeInsets(top: contentTopInset, left: 0, bottom: keyArea.spacing, right: 0)
        button.accessibilityIdentifier = "completion." + candidate.title
        candidates.add(button, choice: candidate, size: mode == .burmese ? 16 : 17)
        if candidate.keepsSpelling { button.accessibilityLabel = "Keep " + candidate.title }
        if candidate.teachesSpelling { button.accessibilityHint = "Remember this spelling for future suggestions." }
        if candidate.isTextReplacement { button.accessibilityHint = "Insert text replacement." }
        button.addAction(UIAction { [weak self, weak button] _ in
            self?.clearRecentTap()
            guard let self, let button, self.wordSuggestions, self.emojiPicker == nil, self.language == mode, self.regional == extra,
                  self.activeProxy.permitsPersonalSuggestions,
                  self.suggestionContext == context else { return }
            self.accept(candidate, context: context, from: button)
        }, for: .touchUpInside)
        if candidate.learned {
            let forget = UIAction(title: "Forget This Suggestion", attributes: .destructive) { [weak self] _ in
                self?.pendingPick = nil
                self?.typingHistory = TypingHistory()
                let learnedLanguage: Language = candidate.title.first.map(EnglishToken.isLetter) == true ? .english : .burmese
                LearnedWordStore.shared.forget(candidate.title, language: learnedLanguage, regional: extra) { [weak self] saved in
                    self?.learnedWordsRemoved(saved)
                }
                self?.updateSuggestions(force: true)
            }
            button.menu = UIMenu(children: [forget])
        }
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        guard isViewLoaded else { return }
        // Identical words at different ranges can expose identical, clipped proxy context.
        if translationRequest != nil,
           translationAnchor?.selection?.isEmpty == false || translationAnchor != editHost.context {
            clearTranslation()
        }
        hostDidChange(selectionChanged: true)
    }

    override func textDidChange(_ textInput: UITextInput?) {
        guard isViewLoaded else { return }
        hostDidChange(selectionChanged: false)
    }

    private func hostDidChange(selectionChanged: Bool) {
        if let draftSession {
            if HostContext.identifier(textDocumentProxy) == draftSession.host,
               textDocumentProxy.permitsDictationInput { return }
            leaveDraft(save: false, discard: true)
        }
        // UIKit also sends text-change callbacks when a tap reaffirms the host's
        // existing caret (including an empty field), without changing its context.
        if let panel = toolPanel as? TextEditingPanel {
            let context = editHost.context
            if panel.suspended && context == panel.pasteAnchor { return }
            if context.document != toolDocument || !translationContextEligible {
                closeTool()
            } else if panel.task != nil {
                // The scanner observes intermediate positions itself. Do not
                // feed them to suggestions, automatic spacing or dictation.
                if context.selection?.isEmpty == false {
                    editUndo.clear()
                    panel.cancelRequested = true
                }
                return
            } else {
                if let anchor = panel.pasteAnchor, anchor != context {
                    panel.finish()
                }
                refreshTextEditing(panel)
            }
        }
        if isSearchingEmoji, !isInsertingEmoji { closeEmoji() }
        let context = HostContext(activeProxy)
        if let clippedDraftCaret, !clippedDraftCaret.matchesWorkspace(context),
           clippedDraftCaret.document != context.document || context.selection?.isEmpty == false ||
           context.after?.isEmpty == false || clippedDraftCaret.before == nil {
            self.clippedDraftCaret = nil
        }
        // Host Paste, Cut, Undo and Redo bypass didType. Compare the visible
        // text across the caret so selecting or moving alone still predicts.
        if translationCaretTask == nil, automaticUndoTask == nil, !isMovingCursor,
           let prior = lastSuggestionContext, activeProxy.addressField != nil {
            let current = editor.contextForSuggestions(context)
            if current.isHostEdit(after: prior) {
                clearSuggestions()
                dismissedSuggestionsAt = current
                // A Cut creates a new clip that should still be offered.
                if !(prior.before ?? "").utf8.starts(with: (current.before ?? "").utf8) { dismissQuickPaste() }
            }
        }
        if context.document != fieldDocument { finishAddress() }
        if translationCaretTask != nil, context.document != fieldDocument { clearTranslation() }
        observeSpeechField(context)
        // A draft scan walks to the beginning and back. Keep observing field
        // eligibility, but never feed those temporary positions to typing.
        guard translationCaretTask == nil else { return }
        if let recentTap, recentTap.context != editor.contextForSuggestions(context) { clearRecentTap() }
        if automaticUndoTask != nil || isAutomaticUndoProbe(context) { return }
        automaticReplacement.observe(context)
        if caseChoice?.caret != context { caseChoice = nil }
        typingHistory.observe(editor.contextForSuggestions(context))
        deferredSpace.observe(context)
        if selectionChanged { doubleSpace.selectionChanged(to: context) }
        editor.check(context, in: editHost)
        updateHostLayout(document: context.document)
        updateEnglishShift()
        updateSuggestions()
    }

}

private extension KeyboardViewController {
    func openTextEditing() {
        guard let document = availableToolDocument, translationEligible, finishComposition(),
              availableToolDocument == document, translationEligible else { return }
        playKeyFeedback()
        let panel = TextEditingPanel(theme: theme) { [weak self] in
            guard let self, let panel = toolPanel as? TextEditingPanel, !panel.writing else { return }
            playKeyFeedback()
            if panel.task != nil {
                panel.cancelRequested = true
                panel.leading.isEnabled = false
                panel.heading.text = "Cancelling…"
            } else { closeTool() }
        }
        panel.onAction = { [weak self, weak panel] action in
            guard let self, let panel, toolPanel === panel, !panel.busy else { return }
            guard textEditingActive(panel) else { closeTool(); return }
            performTextEditing(action, on: panel)
        }
        presentTool(panel, document: document)
        refreshTextEditing(panel)
    }

    func textEditingActive(_ panel: TextEditingPanel) -> Bool {
        toolPanel === panel && translationContextEligible && toolDocument == HostContext.identifier(textDocumentProxy)
    }

    func refreshTextEditing(_ panel: TextEditingPanel) {
        guard !panel.busy, toolPanel === panel else { return }
        let context = editHost.context
        editUndo.observe(context, eligible: canUndoEdit)
        let undo = editUndo.available(at: context, eligible: canUndoEdit)
        panel.update(at: context, hasText: editHost.hasText, access: hasFullAccess,
                     undoHint: undo == nil ? nil : editUndo.accessibilityHint)
    }

    func performTextEditing(_ action: TextEditingPanel.Action, on panel: TextEditingPanel) {
        let anchor = editHost.context
        guard anchor.selection?.isEmpty != false, anchor.document == toolDocument else {
            refreshTextEditing(panel)
            return
        }
        switch action {
        case .cancel:
            playKeyFeedback()
            panel.deletion = nil
            refreshTextEditing(panel)
            return
        case .undo:
            guard let id = editUndo.available(at: anchor, eligible: canUndoEdit) else {
                refreshTextEditing(panel)
                return
            }
            let restored = undoKeyboardEdit(id)
            refreshTextEditing(panel)
            if !restored { panel.message("Undo လုပ်ပြီး စာကို စစ်ဆေး၍ မရပါ။ စာပြန်စစ်ပါ။") }
            return
        case .paste:
            pasteInTextEditing(panel, at: anchor)
            return
        case .confirm:
            guard panel.deletion?.anchor == anchor else { refreshTextEditing(panel); return }
        case .copy:
            guard hasFullAccess else { refreshTextEditing(panel); return }
        case .move, .delete: break
        }

        playKeyFeedback()
        panel.begin("Reading…")
        panel.task = Task { [weak self, weak panel] in
            guard let self, let panel, !Task.isCancelled else { return }
            let eligible = { self.textEditingActive(panel) }
            let stop = { panel.cancelRequested || !eligible() }
            var failure: String?
            var edited = false
            switch action {
            case .move(let movement):
                let moved = await movement.move(from: anchor, in: editHost, stop: stop)
                if !moved { failure = "Cursor နေရာကို စစ်ဆေး၍ မရပါ။" }
            case .copy:
                let copied = await TextEditing.copyAll(from: anchor, in: editHost, fullAccess: { self.hasFullAccess }, stop: stop) { text in
                    let board = UIPasteboard.general
                    let revision = board.changeCount
                    board.string = text
                    return board.changeCount != revision
                }
                if copied { panel.copied() }
                else { failure = "စာအားလုံးကို ကူး၍ မရပါ။ Full Access နှင့် cursor နေရာကို စစ်ဆေးပါ။" }
            case .delete:
                panel.deletion = await TextEditing.Deletion.prepare(from: anchor, in: editHost, stop: stop)
                if panel.deletion == nil { panel.unavailableAt = editHost.context }
            case .confirm:
                if let deletion = panel.deletion {
                    panel.deletion = nil
                    let empty = await deletion.confirm(in: editHost, eligible: eligible, stop: stop, beginWrite: {
                        panel.beginWrite()
                        self.editUndo.clear()
                    })
                    if let empty, eligible() {
                        editUndo.recordDeletion(deletion, at: empty, in: editHost)
                        edited = true
                    } else {
                        if !panel.writing { panel.unavailableAt = editHost.context }
                        failure = "Delete All ကို အတည်ပြု၍ မရပါ။ စာပြန်စစ်ပါ။"
                    }
                }
            default: break
            }
            guard !Task.isCancelled, toolPanel === panel else { return }
            panel.finish()
            guard eligible() else { closeTool(); return }
            if edited {
                prepareCursorMovement()
                caseChoice = nil
                didType(explicitEdit: true)
                refreshDictation()
            } else if editHost.context != anchor {
                prepareCursorMovement()
                hostDidChange(selectionChanged: true)
            }
            if panel.cancelRequested { closeTool(); return }
            refreshTextEditing(panel)
            if let failure { panel.message(failure) }
        }
    }

    func pasteInTextEditing(_ panel: TextEditingPanel, at anchor: HostContext) {
        guard hasFullAccess, !editHost.hasText || anchor.before != nil || anchor.after != nil else {
            refreshTextEditing(panel)
            return
        }
        panel.requestPaste(at: anchor) { [weak self, weak panel] text in
            guard let self, let panel, toolPanel === panel else { return }
            guard textEditingActive(panel), hasFullAccess, editHost.context == anchor,
                  let text, SavedText(text: text).valid,
                  insertClipboardText(text, at: anchor, eligible: { self.textEditingActive(panel) && self.hasFullAccess }) else {
                refreshTextEditing(panel)
                panel.message("Paste one text item up to 4096 characters.")
                return
            }
            refreshTextEditing(panel)
            if !editUndo.isPaste { panel.message("Paste လုပ်ထားသောစာကို ပြန်စစ်ပါ။ Undo လုပ်၍ မရပါ။") }
        }
    }
}

private extension KeyboardViewController {
    var translationEligible: Bool {
        toolPanel == nil && translationContextEligible
    }

    var translationContextEligible: Bool { permitsLocalTextActions && toolContextAvailable }

    var toolContextAvailable: Bool {
        guard hasActiveTextDocument,
              hostIsActive, localVoice.phase == .idle, !isMovingCursor,
              automaticUndoTask == nil, pendingSpeechStart == nil
        else { return false }
        guard hasFullAccess else { return true }
        if speechBridge?.shortcutReservation() != nil { return false }
        if let session = speechBridge?.state() { return session.microphoneReleased == true }
        return true
    }

    func observeTranslation() {
        if let translationObserver { notify_cancel(translationObserver) }
        var token: Int32 = 0
        if notify_register_dispatch(TranslationBridge.changes, &token, .main, { [weak self] _ in
            self?.translationChanged()
        }) == NOTIFY_STATUS_OK { translationObserver = token }
    }

    func showTranslationNotice(_ text: String, duration: TimeInterval = 4) {
        guard translationEligible else { return }
        translationNoticeTimer?.invalidate()
        inlineNotice = nil
        stripDismissed = false
        translationNotice = text
        translationNoticeAnchor = editHost.context
        refreshDictation()
        UIAccessibility.post(notification: .announcement, argument: text)
        translationNoticeTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissTranslationNotice() }
        }
    }

    func dismissTranslationNotice() {
        guard translationNotice != nil else { return }
        translationNoticeTimer?.invalidate()
        translationNoticeTimer = nil
        translationNotice = nil
        translationNoticeAnchor = nil
        refreshDictation()
    }

    func showSetupIssue(_ issue: TranslationBridge.SetupIssue) {
        switch issue {
        case .missingModel: showTranslationNotice("MSpeech တွင် English ရယူပါ")
        case .missingLanguage(let language): showTranslationNotice("MSpeech တွင် \(language) ရယူပါ")
        case .unsupported: showTranslationNotice("MSpeech တွင် အခြားဘာသာစကား ရွေးပါ")
        case .requiresNewerOS: showTranslationNotice("ဤဘာသာစကားအတွက် iOS 26 လိုအပ်သည်")
        }
    }

    var fieldIsEmpty: Bool {
        !editor.isMarked && !activeProxy.hasText && activeProxy.selectedText?.isEmpty != false
    }

    func translationChanged() {
        guard draftSession == nil else { return }
        guard translationCaretTask == nil, directTranslation == nil else { return }
        guard permitsDictation, translationEligible, let bridge = TranslationBridge.shared else {
            if translationRequest != nil { clearTranslation() }
            return
        }
        let context = HostContext(activeProxy)
        if let notice = bridge.notice(), lastSetupNotice != notice.invoked,
           visibleSpeechContext == context, speechContextSince <= notice.invoked {
            lastSetupNotice = notice.invoked
            clearTranslation()
            showSetupIssue(notice.issue)
            return
        }
        if let active = translationRequest {
            guard translationAnchor == context else { clearTranslation(); return }
            if translationPanel != nil { return }
            guard bridge.exists(active) else {
                clearTranslation()
                showTranslationNotice("ဘာသာပြန်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ")
                return
            }
            if let translated = bridge.translation(active) {
                showTranslation(translated, request: active)
                do { try bridge.acknowledge(active) } catch {
                    clearTranslation()
                    showTranslationNotice("ဘာသာပြန်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ")
                }
                return
            }
        }
        guard let request = bridge.pending(), request != translationRequest,
              visibleSpeechContext == context, speechContextSince <= request.invoked else { return }
        if request.translateInKeyboard == true {
            guard translationRequest == nil, hasFullAccess, bridge.startReading(request) else { return }
            do { try bridge.acknowledge(request) } catch { bridge.finish(request); return }
            // Keep the draft in the keyboard. The action can finish before a long cursor scan.
            if TranslationModel.shared?.installed != true {
                startReview(request, at: context)
                presentDirectTranslation("", request: request)
            } else {
                captureTranslation(request, via: nil, context: context)
            }
            return
        }
        if request.allowsLongDrafts, !bridge.startReading(request) { return }
        clearTranslation()
        captureTranslation(request, via: bridge, context: context)
    }

    func captureTranslation(_ request: TranslationBridge.Request, via bridge: TranslationBridge?, context: HostContext,
                            draftLimit: ReadingLimit = .draft,
                            workspace: ((TranslationBridge.Reply, HostContext, Bool) -> Void)? = nil) {
        var anchor = context
        if editor.isMarked {
            guard request.includesWholeField == true, context.selection?.isEmpty != false else {
                answerTranslation(request, via: bridge, at: anchor, reply: .noSelection)
                return
            }
            let committed = finishComposition()
            anchor = editHost.context
            guard committed, anchor.document == context.document, anchor.selection?.isEmpty != false else {
                bridge?.finish(request)
                return
            }
        }
        if anchor.selection?.isEmpty != false, request.includesWholeField == true {
            stopReading = false
            let field = TranslationField(anchor: anchor, allowsLongDrafts: request.allowsLongDrafts, draftLimit: draftLimit)
            translationCaretTask = Task { [weak self] in
                guard let self else { bridge?.finish(request); return }
                var fullyVisible = false
                var restoredAnchor = field.anchor
                let shouldStop = {
                    self.stopReading || (self.toolPanel as? WorkspacePanel)?.draftInterrupted == true
                }
                let reply = await field.capture(in: editHost, stopReading: shouldStop,
                                                restoredEnd: workspace == nil ? nil : { restoredAnchor = $0 },
                                                inspectedEnd: { fullyVisible = $0 })
                guard !Task.isCancelled else { bridge?.finish(request); return }
                translationCaretTask = nil
                if stopReading {
                    bridge?.finish(request)
                    if editHost.context != field.anchor, editHost.context.document == field.anchor.document {
                        showTranslationNotice("စာရိုက်မည့်နေရာ စစ်ဆေးပါ")
                    }
                } else if let workspace {
                    workspace(reply, restoredAnchor, fullyVisible)
                } else if translationEligible {
                    answerTranslation(request, via: bridge, at: editHost.context, reply: reply, canReplace: fullyVisible)
                } else { bridge?.finish(request) }
                let restored = editHost.context == field.anchor
                if !restored || stopReading { hostDidChange(selectionChanged: !restored) }
                finishQueuedInput(apply: restored)
            }
        } else {
            // selectedText can silently splice the first and last sentences.
            // Neither a second read nor empty surrounding context proves completeness.
            answerTranslation(request, via: bridge, at: anchor, reply: .noSelection)
        }
    }

    private func answerTranslation(_ request: TranslationBridge.Request, via bridge: TranslationBridge?,
                                   at anchor: HostContext, reply: TranslationBridge.Reply, canReplace: Bool = false) {
        if let bridge, !hasFullAccess || !bridge.respond(to: request, reply: reply) {
            if request.allowsLongDrafts { bridge.finish(request) }
            return
        }
        switch reply {
        case .tooLong:
            showTranslationNotice(request.allowsLongDrafts ? "စာလုံးရေ ၂၀၀၀ အထိသာရပါသည်" : "စာလုံး ၂၄၀ အထိသာ ရေးပါ")
            return
        case .noSelection:
            showTranslationNotice(anchor.selection?.isEmpty == false
                ? "Select မလုပ်ဘဲ တစ်ချက်တို့ပြီး ပြန်စမ်းပါ"
                : "စာကိုဖတ်လို့မရပါ၊ ပြန်စမ်းကြည့်ပါ")
            return
        case .selected(let source):
            let longDraft = TranslationDraft.needsSections(source)
            startReview(request, at: anchor, timeout: longDraft ? 180 : 60, requiresAccess: bridge != nil)
            reviewedDraft = TranslationField(anchor: anchor, source: source, canReplace: canReplace, allowsLongDrafts: request.allowsLongDrafts)
            if bridge == nil { presentDirectTranslation(source, request: request) }
        }
    }

    func presentDirectTranslation(_ source: String, request: TranslationBridge.Request) {
        let voice = ReadAloud(host: view)
        readAloud = voice
        let card = DirectTranslationView(voice: voice, source: source, canReplace: reviewedDraft?.canReplace == true, installing: { [weak self] busy in
            guard let self, translationRequest == request else { return }
            installingLanguage = busy
            if !busy {
                reviewDeadline = Date().addingTimeInterval(TranslationDraft.needsSections(source) ? 180 : 60)
            }
        }, canRequestSetup: hasFullAccess, current: { [weak self] in
            guard let self else { return false }
            return translationRequest == request && translationEligible && translationAnchor == editHost.context
        }, releaseMemory: { [weak self] in
            guard let self else { return }
            self.releaseTypingCaches()
            await self.localVoice.releaseIfIdle()
        }, requestExpansion: { [weak self] in
            self?.expandTranslation(request) ?? false
        }, apply: { [weak self] output, action in
            self?.applyTranslation(output, action: action, request: request)
        })
        presentLocalPanel(card, request: request)
    }

    func presentLocalPanel<Content: View>(_ card: Content, request: TranslationBridge.Request) {
        let host = UIHostingController(rootView: card)
        directTranslation = host
        addChild(host)
        host.view.backgroundColor = .clear
        let panel = UIStackView(arrangedSubviews: [host.view])
        panel.accessibilityViewIsModal = true
        installTranslationClose(in: panel, request: request)
        presentTranslationPanel(panel)
        host.didMove(toParent: self)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    func startReview(_ request: TranslationBridge.Request, at anchor: HostContext, timeout: TimeInterval = 60,
                     requiresAccess: Bool = false) {
        translationRequest = request
        translationAnchor = anchor
        refreshDictation()
        // Hosts can update selection or permissions without a timely delegate callback.
        reviewDeadline = Date().addingTimeInterval(timeout)
        translationTimeout = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.translationEligible || (requiresAccess && !self.hasFullAccess) || self.translationAnchor != HostContext(self.activeProxy) {
                    self.clearTranslation()
                } else if self.readAloud?.active == true {
                    self.reviewDeadline = Date().addingTimeInterval(180)
                } else if !self.installingLanguage && Date() >= self.reviewDeadline {
                    self.clearTranslation()
                    self.showTranslationNotice("အချိန်ပြည့်ပါပြီ။ ပြန်စမ်းပါ")
                }
            }
        }
    }

    func clearTranslation() {
        dismissTranslationNotice()
        if translationCaretTask != nil {
            translationCaretTask?.cancel()
            translationCaretTask = nil
            afterCaretAdjustment.removeAll()
        }
        let wasTranslating = translationRequest != nil
        let abandoned = translationPanel == nil ? translationRequest : nil
        if let host = directTranslation {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            directTranslation = nil
        }
        readAloud?.close()
        readAloud = nil
        translationRequest = nil
        translationAnchor = nil
        reviewedDraft = nil
        installingLanguage = false
        translationTimeout?.invalidate()
        translationTimeout = nil
        removeTranslationPanel()
        if let abandoned { TranslationBridge.shared?.finish(abandoned) }
        if wasTranslating && observingSpeech { refreshDictation() }
    }

    private func installTranslationClose(in panel: UIView, request: TranslationBridge.Request) {
        TranslationButton.installClose(in: panel) { [weak self] _ in
            guard let self, translationRequest == request else { return }
            clearTranslation()
        }
    }

    func showTranslation(_ translated: String, request: TranslationBridge.Request) {
        guard let field = reviewedDraft else { return }
        let panel = TranslationReviewPanel(canReplace: field.canReplace, original: field.source)
        panel.accessibilityViewIsModal = true
        panel.preview.requestExpansion = { [weak self] in self?.expandTranslation(request) ?? false }
        panel.preview.result = translated
        installTranslationClose(in: panel.header, request: request)
        panel.confirm = { [weak self] action in
            self?.applyTranslation(translated, action: action, request: request)
        }
        presentTranslationPanel(panel)
        UIAccessibility.post(notification: .screenChanged, argument: panel.preview.label)
    }

    func applyTranslation(_ translated: String, action: TranslationAction, request: TranslationBridge.Request) {
        let current = HostContext(activeProxy)
        guard translationRequest == request else { return }
        let local = directTranslation != nil
        guard translationEligible, local || hasFullAccess, translationAnchor == current,
              request.includesWholeField == true, current.selection?.isEmpty != false,
              let field = reviewedDraft, field.anchor == current, action == .append || field.canReplace else { clearTranslation(); return }
        clearTranslation()
        applyFieldEdit(translated, action: action, field: field, requiresAccess: !local)
    }

    private func applyFieldEdit(_ translated: String, action: TranslationAction, field: TranslationField,
                                requiresAccess: Bool, workspace: WorkspacePanel? = nil) {
        let current = field.anchor
        guard toolPanel === workspace, translationContextEligible, editHost.context == current else { return }
        if let workspace {
            // Hand off the same visible panel only after the preflight checks pass.
            workspace.holdForFieldEdit()
            toolPanel = nil
            toolDocument = nil
            translationPanel = workspace
            translationExpanded = true
        }
        clearRecentTap()
        editUndo.clear()
        automaticReplacement = AutomaticTextReplacement()
        deferredSpace = DeferredEnglishSpace()
        doubleSpace = DoubleSpaceShortcut()
        caseChoice = nil
        typingHistory = TypingHistory()
        applyingFieldEdit = true
        translationCaretTask = Task { [weak self] in
            guard let self else { return }
            let eligible = { self.translationEligible && (!requiresAccess || self.hasFullAccess) }
            let applied: Bool
            if action == .append {
                applied = await field.appendTranslation(translated, in: editHost, eligible: eligible)
            } else {
                applied = await field.replace(with: translated, in: editHost, eligible: eligible)
            }
            guard !Task.isCancelled else { return }
            let end = editHost.context
            translationCaretTask = nil
            if applied {
                // Undo becomes eligible only after the caret task and panel have finished.
                if action == .replace {
                    editUndo.recordFieldTranslation(translated, source: field.source, document: current.document, to: end)
                }
                playKeyFeedback()
                didType(explicitEdit: true)
                if action == .append {
                    showTranslationNotice("အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ")
                } else {
                    refreshDictation()
                }
            } else if editHost.context.document == current.document {
                hostDidChange(selectionChanged: editHost.context != current)
                showTranslationNotice(action == .append
                    ? "စာအပြည့်အစုံ ဝင်မဝင် စစ်ပါ"
                    : "အစားထိုး၍ မရပါ။ မူရင်းစာကို စစ်ဆေးပါ")
            }
            finishQueuedInput(apply: applied || editHost.context == current)
        }
    }

    func showTranslationActivity(applying: Bool) {
        let status = TranslationResultScroll()
        status.showActivity()
        status.label.accessibilityIdentifier = applying ? "translationApplying" : "translationReading"
        status.result = applying ? "စာထည့်နေသည်…" : "စာကို စစ်ဆေးနေသည်…"
        let panel = UIStackView(arrangedSubviews: [status])
        panel.axis = .vertical
        panel.spacing = 4
        panel.isLayoutMarginsRelativeArrangement = true
        panel.directionalLayoutMargins = .init(top: applying ? 8 : TranslationButton.contentTop, leading: 18, bottom: 8, trailing: 18)
        panel.accessibilityViewIsModal = true
        if !applying {
            TranslationButton.installClose(in: panel, identifier: "cancelTranslationCapture") { [weak self, weak status] close in
                self?.stopReading = true
                close.isEnabled = false
                status?.result = "မူရင်းနေရာသို့ ပြန်ရွှေ့နေသည်…"
            }
        }
        presentTranslationPanel(panel)
        UIAccessibility.post(notification: .screenChanged, argument: status.label)
    }

    func expandTranslation(_ request: TranslationBridge.Request) -> Bool {
        guard translationRequest == request, translationPanel != nil, !translationExpanded,
              reviewGrowth > 0, board.bounds.height > 0 else { return false }
        // Keep this decision across scrolling, remeasurement and target changes.
        translationExpanded = true
        reviewStartHeight = board.bounds.height
        view.setNeedsLayout()
        return true
    }

    func removeTranslationPanel() {
        guard let panel = translationPanel else { return }
        (panel as? WorkspacePanel)?.retire()
        panel.removeFromSuperview()
        translationPanel = nil
        reviewTop = nil
        if translationExpanded {
            translationExpanded = false
            reviewStartHeight = nil
            updateKeyboardHeight()
        }
        setTypingHidden(false)
        updateSuggestions()
    }

    func presentTranslationPanel(_ panel: UIStackView) {
        attachPanel(panel)
        setTypingHidden(true)
        translationPanel = panel
        refreshDictation()
    }
}

private extension KeyboardViewController {
    func observeSpeechField(_ context: HostContext) {
        guard observingSpeech else { return }
        let proseChanged = menuAllowsProse != activeProxy.permitsPersonalSuggestions
        if fieldDocument != context.document || speechFieldAllowed != activeProxy.permitsDictationInput {
            closeTool()
            refreshQuickPaste()
            configureSettingsMenu()
            speechRequest = nil
            speechAnchor = nil
            visibleSpeechContext = nil
            refreshDictation()
        } else if proseChanged {
            if toolPanel is HandwritingPanel || toolPanel is WorkspacePanel || toolPanel is TextEditingPanel { closeTool() }
            configureSettingsMenu()
        }
        if proseChanged {
            // A host can change the content type without changing the keyboard
            // layout or document identifier. Retire personal shortcuts immediately.
            if emojiRowEnabled { updateKeyboardHeight() }
            updateToolbarLayout(widthChanged: true)
        }
        trackSpeechContext(context)
    }

    func trackSpeechContext(_ context: HostContext, typed: Bool = false) {
        let workspace = toolPanel as? WorkspacePanel
        let scanning = workspace?.loadingDraft == true && translationCaretTask != nil
        if !scanning { workspace?.observe(context) }
        if let panel = toolPanel as? SavedTextPanel, savedTextUndo.observe(context, eligible: hostIsActive) {
            panel.undoID = nil
        }
        if translationNotice != nil, translationNoticeAnchor != context || !translationEligible { dismissTranslationNotice() }
        if scanning && !translationContextEligible { closeTool() }
        if translationCaretTask != nil && !scanning && !translationEligible
            || translationRequest != nil && (translationAnchor != context || !translationEligible) {
            clearTranslation()
        }
        let undoCleared = editUndo.observe(context, eligible: canUndoEdit)
        defer { if undoCleared { refreshDictation() } }
        if visibleSpeechContext != context || !canInsertDictation { releaseShortcutReservation() }
        if visibleSpeechContext != context, inlineNotice != nil {
            inlineNotice = nil
            refreshDictation()
        }
        if displayedSpeechAction == .localStart {
            speechButton.isEnabled = canInsertDictation
            if inlineNotice == nil, translationStatus == nil, directResult.pending() != nil { speechPreview.isEnabled = canInsertDictation }
        }
        // Repeated letters in a bounded window and hidden marks can leave
        // both sides of the reported caret unchanged after a keystroke.
        if localVoice.isOnline && (typed || !onlinePhraseCurrent) {
            cancelDirectVoice()
            refreshDictation()
        }
        if typed { speechAnchor = nil }
        directResult.observe(context, eligible: !typed && canInsertDictation)
        guard observingSpeech, hostIsActive, speechAccess, speechFieldAllowed,
              emojiPicker == nil, context.document != nil else {
            visibleSpeechContext = nil
            speechAnchor = nil
            return
        }
        if visibleSpeechContext != context {
            visibleSpeechContext = context
            speechContextSince = Date()
            speechAnchor = nil
        }
    }

    func reloadKeyboardAccessPreferences() {
        let preferences = KeyboardPreferences.load(from: KeyboardPreferences.sharedFile)
        directVoiceEnabled = preferences.onDemandDictation == true
        speechAccess = hasFullAccess
        if directVoiceEnabled && speechAccess {
            localVoice.reattachIfCapturing(in: view)
        } else if localVoice.phase == .idle {
            directResult.reset()
            localVoice.tearDown()
        } else {
            cancelDirectVoice()
            directResult.reset()
            localVoice.tearDown()
        }
    }

    func observeDictation() {
        observingSpeech = true
        bindDirectVoice()
        reloadKeyboardAccessPreferences()
        speechFieldAllowed = activeProxy.permitsDictationInput
        visibleSpeechContext = nil
        trackSpeechContext(HostContext(activeProxy))
        if let token = speechObserver { notify_cancel(token) }
        var token: Int32 = 0
        if notify_register_dispatch(DictationBridge.updates, &token, .main, { [weak self] _ in
            self?.refreshDictation()
        }) == NOTIFY_STATUS_OK { speechObserver = token }
        if let shortcutObserver { notify_cancel(shortcutObserver) }
        if notify_register_dispatch(DictationBridge.shortcutChecks, &token, .main, { [weak self] _ in
            guard let self, draftSession == nil, hostIsActive, translationRequest == nil, canInsertDictation, observesCurrentCaret,
                  localVoice.phase == .idle else { return }
            let undo = editUndo.available(at: HostContext(activeProxy), eligible: canUndoEdit)
            let verified = lastShortcutInsertion.flatMap { $0.undo == undo ? $0.phrase : nil }
            speechBridge?.confirmShortcut(readySince: speechContextSince, reservingMicrophone: true,
                                          verifiedInsertion: verified)
            pendingShortcutReservation = speechBridge?.shortcutReservation()
            refreshDictation()
        }) == NOTIFY_STATUS_OK { shortcutObserver = token }
        refreshDictation()
    }

    func releaseShortcutReservation() {
        guard let reservation = pendingShortcutReservation else { return }
        pendingShortcutReservation = nil
        speechBridge?.releaseShortcutReservation(reservation)
    }

    func stopObservingDictation() {
        stripDismissed = false
        editUndo.clear()
        displayedUndoID = nil
        releaseShortcutReservation()
        observingSpeech = false
        inlineNotice = nil
        finishDirectVoice()
        displayedPendingPhrase = nil
        displayedSpeechAction = nil
        pendingSpeechStart = nil
        speechProgress.stopAnimating()
        if let token = speechObserver { notify_cancel(token) }
        speechObserver = nil
        if let shortcutObserver { notify_cancel(shortcutObserver) }
        shortcutObserver = nil
        visibleSpeechContext = nil
        observedExternalPhrase = nil
        speechTimeout?.invalidate()
        speechTimeout = nil
        speechAnchor = nil
        speechRequest = nil
        speechPreview.isHidden = true
    }

    var hasActiveTextDocument: Bool {
        observingSpeech && viewIfLoaded?.window != nil && emojiPicker == nil
            && HostContext.identifier(activeProxy) != nil
    }

    var workspaceOnline: Bool { hasFullAccess && directVoiceEnabled && ProConnection.enabled && !activeProxy.personalContact && !textDocumentProxy.personalContact }
    var permitsLocalTextActions: Bool { hasActiveTextDocument && activeProxy.permitsPersonalSuggestions }
    var permitsDictation: Bool { hasFullAccess && hasActiveTextDocument && activeProxy.permitsDictationInput }

    func refreshDictation() {
        speechTimeout?.invalidate()
        speechTimeout = nil
        guard observingSpeech else { return }
        speechAccess = hasFullAccess
        speechFieldAllowed = activeProxy.permitsDictationInput
        editUndo.observe(HostContext(activeProxy), eligible: canUndoEdit)
        var pendingPhrase: UUID?
        let wasPreviewing = !speechPreview.isHidden
        speechPreview.accessibilityHint = nil
        speechPreview.accessibilityValue = nil
        speechPreview.visualInsets = .zero
        speechPreview.usesFullTitleHeight = false
        speechPreview.titleLabel?.font = .preferredFont(forTextStyle: .callout)
        speechPreview.titleLabel?.numberOfLines = 1
        speechPreview.titleLabel?.adjustsFontSizeToFitWidth = false
        speechPreview.titleLabel?.lineBreakMode = .byTruncatingHead
        defer {
            if let notice = translationStatus ?? inlineNotice?.message {
                pendingPhrase = nil
                clearSuggestions()
                speechPreview.showNotice(notice)
            }
            var undoID: UUID?
            if toolPanel == nil, speechPreview.isHidden, inlineNotice == nil,
               let id = editUndo.available(at: HostContext(activeProxy), eligible: canUndoEdit) {
                undoID = id
                clearSuggestions()
                speechPreview.showUndo(hint: editUndo.accessibilityHint)
                speechPreview.isEnabled = true
                speechPreview.isHidden = false
            } else if speechPreview.currentImage != nil {
                speechPreview.setImage(nil, for: .normal)
            }
            if displayedUndoID != undoID {
                stripDismissed = false
                if speechPreview.isTracking { speechPreview.cancelTracking(with: nil) }
                displayedUndoID = undoID
            }
            let ink = themeBehindToolbar && theme != .system ? theme.toolbarInk : KeyColors.ink
            speechPreview.setTitleColor(displayedUndoID == nil ? ink : speechButton.tintColor, for: .normal)
            if displayedPendingPhrase != pendingPhrase {
                stripDismissed = false
                if speechPreview.isTracking { speechPreview.cancelTracking(with: nil) }
                displayedPendingPhrase = pendingPhrase
            }
            if wasPreviewing && speechPreview.isHidden { updateSuggestions(force: true) }
            updateToolbarLayout()
        }
        let bridge = permitsDictation ? speechBridge : nil
        let state = bridge?.state()
        companionUsingMicrophone = state != nil && state?.microphoneReleased != true
        let waitingForDraft = editUndo.isWaitingForNextDraft(state)
        if localVoice.phase != .idle || (state?.phase == .listening && !waitingForDraft) || state?.phase == .finishing {
            editUndo.clear()
        }
        if localVoice.phase != .idle { inlineNotice = nil }
        if !canInsertDictation { releaseShortcutReservation() }
        let reservation = bridge?.shortcutReservation()
        // A cursor drag or undo probe can finish without another speech update.
        // Recheck those transient conditions on tap instead of latching them here.
        defer {
            let enabled = hasActiveTextDocument && hostIsActive && localVoice.phase == .idle
                && pendingSpeechStart == nil && translationRequest == nil && reservation == nil
                && (state == nil || state?.microphoneReleased == true)
            for action in ToolbarAction.allCases where action.needsProse {
                actionButtons[action]?.isEnabled = enabled && (action == .handwriting
                    ? activeProxy.permitsDictationInput : permitsLocalTextActions)
            }
            actionButtons[.emoji]?.isEnabled = activeProxy.permitsDictationInput
            let proMic = displayedSpeechAction == .localStart && displayedProMic
            if micHold.isEnabled != proMic {
                micHold.isEnabled = proMic
                micOnlineDot.isHidden = !proMic
                speechButton.accessibilityHint = proMic ? "Hold and release for offline dictation." : nil
                speechButton.accessibilityCustomActions = proMic ? [UIAccessibilityCustomAction(name: "Offline Dictation") { [weak self] _ in
                    self?.dictateOffline()
                    return true
                }] : nil
            }
            let mode = permitsLocalTextActions && workspaceOnline ? "Pro online" : nil
            for action in [ToolbarAction.translate, .translateNow, .refine, .instruction, .suggestReplies] {
                guard let button = actionButtons[action] else { continue }
                if button.accessibilityValue != mode { button.accessibilityValue = mode }
                // Leave the hold gesture and VoiceOver customization available offline.
                if action.requiresPro {
                    button.alpha = mode == nil ? 0.35 : 1
                    if enabled && mode == nil { button.accessibilityTraits.insert(.notEnabled) }
                    else if enabled { button.accessibilityTraits.remove(.notEnabled) }
                }
            }
        }
        if reservation != pendingShortcutReservation { pendingShortcutReservation = nil }
        if let state, state.microphoneReleased != true {
            // An idle companion must not erase a paste error. A repeated
            // failure will refresh its message below without closing the tools.
            switch (state.phase, inlineNotice) {
            case (.ready, .paste), (.failed, _): break
            default: inlineNotice = nil
            }
            if let reservation { speechBridge?.releaseShortcutReservation(reservation) }
            pendingShortcutReservation = nil
        } else if localVoice.phase == .idle, let reservation {
            inlineNotice = nil
            displayedSpeechAction = nil
            speechButton.isEnabled = false
            speechButton.setImage(nil, for: .normal)
            speechButton.accessibilityLabel = "Starting dictation"
            speechProgress.startAnimating()
            clearSuggestions()
            speechPreview.setTitle("မိုက်ခရိုဖုန်း ဖွင့်နေသည်…", for: .normal)
            speechPreview.accessibilityLabel = "Starting dictation"
            speechPreview.isEnabled = false
            speechPreview.isHidden = false
            speechTimeout = Timer.scheduledTimer(withTimeInterval: max(0.05, reservation.expires.timeIntervalSinceNow + 0.05),
                                                 repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDictation() }
            }
            return
        }
        if draftSession != nil && !usesDirectVoice(state) {
            speechButton.isEnabled = false
            displayedSpeechAction = nil
            speechPreview.isHidden = true
            return
        }
        directResult.discardExpired()
        if usesDirectVoice(state) {
            if localVoice.phase == .idle { pendingPhrase = directResult.pending()?.id }
            else if localVoice.offlineOffer != nil { pendingPhrase = localVoice.phraseID }
            renderDirectVoice()
            return
        }
        finishDirectVoice()
        guard let bridge, let state else {
            pendingSpeechStart = nil
            displayedSpeechAction = speechFieldAllowed ? .setup : nil
            speechProgress.stopAnimating()
            speechButton.setImage(UIImage(systemName: "mic.badge.plus") ?? UIImage(systemName: "mic.circle"), for: .normal)
            speechButton.isEnabled = speechFieldAllowed
            speechButton.accessibilityLabel = speechFieldAllowed ? "Dictation setup" : "Dictation unavailable in this field"
            speechAnchor = nil
            speechRequest = nil
            speechPreview.isHidden = true
            return
        }
        // Keep the mic busy until the recording app acknowledges the start, replaces the phrase or the command expires.
        if let pending = pendingSpeechStart,
           state.session != pending.session || state.phrase != pending.previousPhrase
            || state.phase == .listening || state.microphoneReleased == true || Date().timeIntervalSince(pending.issued) >= 5 {
            pendingSpeechStart = nil
        }
        // Notifications deliver drafts immediately. Re-read active sessions if a wake-up is coalesced.
        let interval: TimeInterval = pendingSpeechStart != nil || state.phase == .listening || state.phase == .finishing ? 0.75 : 3
        speechTimeout = Timer.scheduledTimer(withTimeInterval: min(interval, max(0.05, state.expires.timeIntervalSinceNow + 0.05)),
                                             repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDictation() }
        }
        if let start = state.externalStart, let id = state.phrase, observedExternalPhrase != id {
            observedExternalPhrase = id
            speechRequest = nil
            speechAnchor = nil
            let current = HostContext(activeProxy)
            if speechContextSince <= start, canInsertDictation, observesCurrentCaret {
                speechRequest = (state.session, id)
                speechAnchor = current
            }
        }
        var symbol = state.microphoneReleased == true ? "mic.circle" : "mic"
        var label = state.microphoneReleased == true ? "Dictation setup" : "Dictate with MBoard"
        var preview: String?
        switch state.phase {
        case .listening, .finishing:
            if !waitingForDraft {
                preview = state.preview.isEmpty ? (state.phase == .listening ? "နားထောင်နေသည်…" : "စာပြောင်းနေသည်…") : state.preview
            }
            symbol = state.phase == .listening ? "waveform" : "ellipsis"
            label = state.phase == .listening ? "Finish dictation" : "Transcribing"
        case .finished:
            if let id = state.phrase, bridge.hasResult(id) {
                if !insertDictation(id, from: bridge, automatically: true) {
                    pendingPhrase = id
                    preview = "စာထည့်ရန်"
                }
            }
        case .failed:
            inlineNotice = .dictation(state.preview)
            preview = state.preview
        case .ready: break
        }
        displayedSpeechAction = pendingSpeechStart == nil ? SpeechAction(state) : nil
        speechButton.isEnabled = displayedSpeechAction != nil
        let busy = pendingSpeechStart != nil || state.phase == .finishing
        if pendingSpeechStart != nil { label = "Starting dictation" }
        if state.phase == .listening, let level = state.level, !UIAccessibility.isReduceMotionEnabled {
            speechButton.setImage(speechWaveform.image(phrase: state.phrase, level: level), for: .normal)
        } else {
            speechButton.setImage(busy ? nil : UIImage(systemName: symbol), for: .normal)
        }
        if busy { speechProgress.startAnimating() } else { speechProgress.stopAnimating() }
        speechButton.accessibilityLabel = label
        if let preview {
            if !wasPreviewing { clearSuggestions() }
            speechPreview.setTitle(preview, for: .normal)
            speechPreview.isEnabled = state.phase == .finished && canInsertDictation
            speechPreview.accessibilityLabel = speechPreview.isEnabled ? "Insert dictation" : preview
            speechPreview.isHidden = false
        } else {
            speechPreview.isHidden = true
        }
    }

    private var onlinePhraseCurrent: Bool {
        canInsertDictation && workspaceOnline && permitsLocalTextActions
            && onlineSession == ProConnection.sessionID
            && onlineAnchor?.matchesWorkspace(editHost.context) == true && speechBridge?.shortcutReservation() == nil
            && usesDirectVoice(speechBridge?.state())
    }

    func cancelDirectVoice() {
        directResult.cancel()
        if localVoice.phase != .idle { localVoice.cancel() }
    }

    /// Release the microphone when leaving typing, but finish recognition for explicit recovery.
    func finishDirectVoice() {
        directResult.observe(HostContext(activeProxy), eligible: false)
        if localVoice.isOnline { cancelDirectVoice(); return }
        switch localVoice.phase {
        case .starting: cancelDirectVoice()
        case .recording: localVoice.finish()
        case .idle, .transcribing: break
        }
    }

    func usesDirectVoice(_ state: DictationBridge.State?) -> Bool {
        guard directVoiceEnabled, permitsDictation else { return false }
        guard let state else { return true }
        // The companion keeps ownership of a live session or an unclaimed transcript.
        return state.microphoneReleased == true && state.phrase.flatMap { speechBridge?.hasResult($0) } != true
    }

    func updateDirectVoiceWaveform() {
        guard localVoice.phase == .recording, displayedSpeechAction == .localStop,
              !UIAccessibility.isReduceMotionEnabled else { return }
        speechButton.setImage(speechWaveform.image(phrase: localVoice.phraseID, rms: localVoice.meterRMS), for: .normal)
    }

    func updateDirectVoicePreview() {
        guard localVoice.phase == .recording || localVoice.phase == .transcribing else { return }
        updateSpeechPreviewContrast()
        let message = localVoice.previewText.isEmpty
            ? (localVoice.phase == .recording ? "နားထောင်နေသည်…" : "စာပြောင်းနေသည်…")
            : localVoice.previewText
        speechPreview.setTitle(message, for: .normal)
        speechPreview.accessibilityLabel = message
        speechPreview.isHidden = false
    }

    func renderDirectVoice() {
        speechAnchor = nil
        speechRequest = nil
        pendingSpeechStart = nil
        let pending = localVoice.phase == .idle ? directResult.pending() : nil
        let offline = pending?.recoveredOffline == true ? pending?.text : localVoice.offlineOffer
        let message: String?
        let label: String
        let action: SpeechAction?
        let busy: Bool
        switch localVoice.phase {
        case .idle:
            message = pending == nil ? nil : "စာထည့်ရန်"
            let pro = workspaceOnline && permitsLocalTextActions
            displayedProMic = pro
            label = pro ? "Dictate with Pro online" : "Dictate with MBoard"
            action = .localStart
            busy = false
            speechButton.setImage(UIImage(systemName: "mic"), for: .normal)
        case .starting:
            message = "မိုက်ခရိုဖုန်း ဖွင့်နေသည်…"
            label = "Starting dictation"
            action = .localCancel
            busy = true
            speechButton.setImage(nil, for: .normal)
        case .recording:
            message = localVoice.previewText.isEmpty ? "နားထောင်နေသည်…" : localVoice.previewText
            label = "Finish dictation"
            action = .localStop
            busy = false
            if UIAccessibility.isReduceMotionEnabled {
                speechButton.setImage(UIImage(systemName: "stop.fill"), for: .normal)
            } else {
                speechButton.setImage(speechWaveform.image(phrase: localVoice.phraseID, rms: localVoice.meterRMS), for: .normal)
            }
        case .transcribing:
            message = localVoice.previewText.isEmpty ? "စာပြောင်းနေသည်…" : localVoice.previewText
            label = "Transcribing"
            action = nil
            busy = true
            speechButton.setImage(nil, for: .normal)
        }
        displayedSpeechAction = action
        speechButton.isEnabled = action != nil && (action == .localCancel || action == .localStop || canInsertDictation)
        speechButton.accessibilityLabel = label
        if busy { speechProgress.startAnimating() } else { speechProgress.stopAnimating() }
        if let message {
            clearSuggestions()
            if let offline {
                speechPreview.showOfflineOffer(offline)
            } else {
                speechPreview.setTitle(message, for: .normal)
                speechPreview.accessibilityLabel = pending != nil ? "Insert dictation" : message
            }
            speechPreview.isEnabled = (pending != nil || offline != nil) && canInsertDictation
            speechPreview.isHidden = false
            if let pending {
                speechTimeout = Timer.scheduledTimer(withTimeInterval: max(0.05, pending.expires.timeIntervalSinceNow),
                                                     repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshDictation() }
                }
            }
        } else {
            speechPreview.isHidden = true
        }
    }

    private var observesCurrentCaret: Bool {
        let current = HostContext(activeProxy)
        return visibleSpeechContext == current
            && (current.before != nil || current.after != nil || !activeProxy.hasText)
    }

    var canUndoEdit: Bool {
        // Customization leaves the draft alone. Continue checking the original caret.
        guard toolPanel == nil || toolPanel is ToolbarEditor || toolPanel is WorkspacePanel || toolPanel is TextEditingPanel else { return false }
        if editUndo.isDeletion {
            return translationContextEligible && translationCaretTask == nil && !editHost.hasText
                && textDocumentProxy.selectedText?.isEmpty != false
        }
        if editUndo.isTranslation {
            return translationContextEligible && translationCaretTask == nil && activeProxy.selectedText?.isEmpty != false
        }
        return dictationContextEligible
    }

    var canInsertDictation: Bool {
        toolPanel == nil && dictationContextEligible
    }

    var dictationContextEligible: Bool {
        permitsDictation && hostIsActive && automaticUndoTask == nil && translationCaretTask == nil && !isMovingCursor
            && activeProxy.selectedText?.isEmpty != false
    }

    // Committing a marked range can change the host or reveal a selection.
    // Recheck before starting capture or consuming a single-use phrase.
    private func prepareDictationTarget() -> Bool {
        guard canInsertDictation, finishComposition() else { return false }
        return canInsertDictation
    }

    @discardableResult
    func insertDictation(_ id: UUID, from bridge: DictationBridge, automatically: Bool = false) -> Bool {
        guard draftSession == nil, canInsertDictation, let state = bridge.state(), state.phase == .finished, state.phrase == id else { return false }
        if automatically {
            guard !editor.isMarked,
                  state.microphoneReleased != true || (state.shortcutCompleted == true && state.externalStart != nil),
                  speechRequest?.session == state.session, speechRequest?.phrase == id,
                  let anchor = speechAnchor, anchor == HostContext(activeProxy) else { return false }
        } else if !prepareDictationTarget() { return false }
        guard let text = bridge.take(id), !text.isEmpty else { return false }
        speechAnchor = nil
        speechRequest = nil
        insertRecognizedText(text, shortcutSession: state.externalStart == nil ? nil : state.session)
        if automatically, state.externalStart != nil,
           let undo = editUndo.available(at: HostContext(activeProxy), eligible: canUndoEdit) {
            lastShortcutInsertion = (id, undo)
        }
        return true
    }

    func insertRecognizedText(_ text: String, shortcutSession: UUID? = nil) {
        editUndo.clear()
        finishTypingHistory()
        clearRecentTap()
        cancelAutomaticUndo()
        caseChoice = nil
        deferredSpace = DeferredEnglishSpace()
        doubleSpace = DoubleSpaceShortcut()
        let before = HostContext(activeProxy)
        let wasEmpty = !activeProxy.hasText
        activeProxy.insertText(text)
        editUndo.record(text, from: before, to: HostContext(activeProxy), wasEmpty: wasEmpty,
                             shortcutSession: shortcutSession)
        didType(explicitEdit: true)
    }

    @discardableResult
    func undoKeyboardEdit(_ id: UUID) -> Bool {
        guard toolPanel == nil || toolPanel is TextEditingPanel else { return false }
        let removed = editUndo.undo(id, in: editHost, eligible: canUndoEdit)
        if removed {
            cancelAutomaticUndo()
            caseChoice = nil
            deferredSpace = DeferredEnglishSpace()
            doubleSpace = DoubleSpaceShortcut()
            typingHistory = TypingHistory()
            playKeyFeedback()
        }
        didType(explicitEdit: removed)
        refreshDictation()
        return removed
    }

    func acceptPendingDictation() {
        guard let id = displayedPendingPhrase else { return }
        if usesDirectVoice(speechBridge?.state()) {
            guard prepareDictationTarget() else {
                refreshDictation()
                return
            }
            if onlinePhraseCurrent, let text = localVoice.takeOfflineOffer(id) {
                directResult.cancel()
                onlineAnchor = nil
                insertRecognizedText(text)
                playKeyFeedback()
            } else if let text = directResult.take(id, at: HostContext(activeProxy), eligible: canInsertDictation) {
                insertRecognizedText(text)
                playKeyFeedback()
            }
            refreshDictation()
            return
        }
        guard let bridge = speechBridge else { return }
        if insertDictation(id, from: bridge) { playKeyFeedback() }
        refreshDictation()
    }

    func showDictationNotice(_ message: String) {
        inlineNotice = .dictation(message)
        refreshDictation()
    }

    func tapDictation(offline: Bool = false) {
        guard translationCaretTask == nil else { return }
        clearTranslation()
        guard observingSpeech, emojiPicker == nil, activeProxy.permitsDictationInput else { return }
        let bridge = permitsDictation ? speechBridge : nil
        let state = bridge?.state()
        // Re-read before acting even if the companion's notification has not reached the UI yet.
        guard let action = displayedSpeechAction else { return }
        if usesDirectVoice(state) {
            switch action {
            case .localStart:
                editUndo.clear()
                inlineNotice = nil
                guard bridge?.shortcutReservation() == nil else { refreshDictation(); return }
                guard prepareDictationTarget() else { return }
                let context = HostContext(activeProxy)
                trackSpeechContext(context)
                guard observesCurrentCaret else { return }
                let online = !offline && displayedProMic
                guard !online || (workspaceOnline && permitsLocalTextActions) else { refreshDictation(); return }
                PrefixPredictions.shared.release()
                let phrase = directResult.begin(at: context)
                if !offline { playKeyFeedback(startingCapture: true) }
                onlineAnchor = online ? context : nil
                if online {
                    onlineSession = ProConnection.sessionID
                    localVoice.start(in: view, phrase: phrase) { [weak self, onlineSession] audio in
                        guard self?.onlinePhraseCurrent == true else { throw CancellationError() }
                        let reply = try await ProConnection.call(.init(op: "dictate", audio: audio, cloud: true),
                                                                 sessionID: onlineSession)
                        guard self?.onlinePhraseCurrent == true, !Task.isCancelled else { throw CancellationError() }
                        guard let text = reply.text else { throw SpeechProblem.noTranscript }
                        guard text.unicodeScalars.count <= ProConnection.maximumScalars else { throw SpeechProblem("စာရှည်လွန်းပါတယ်။") }
                        return text
                    }
                } else {
                    localVoice.start(in: view, phrase: phrase)
                }
            case .localCancel:
                playKeyFeedback()
                cancelDirectVoice()
                refreshDictation()
            case .localStop:
                guard hostIsActive, permitsDictation else { return }
                playKeyFeedback()
                localVoice.finish()
            default:
                refreshDictation()
            }
            return
        }
        guard action == SpeechAction(state) else { refreshDictation(); return }
        let command: DictationBridge.Command
        switch action {
        case .localStart, .localCancel, .localStop: return
        case .setup:
            showDictationNotice(hasFullAccess
                ? "MBoard App တွင် အသံဖြင့် စာရေးရန် ဖွင့်ပါ"
                : "Allow Full Access ဖွင့်ပါ။")
            return
        case let .stop(session, phrase):
            command = .init(session: session, id: phrase, previousPhrase: phrase, action: .stop, issued: Date())
        case let .start(session, previous):
            guard prepareDictationTarget() else { return }
            editUndo.clear()
            let anchor = HostContext(activeProxy)
            let id = UUID()
            speechRequest = (session, id)
            speechAnchor = anchor.before != nil || anchor.after != nil || !activeProxy.hasText ? anchor : nil
            command = .init(session: session, id: id, previousPhrase: previous, action: .start, issued: Date())
        }
        guard let bridge else { return }
        do {
            try bridge.send(command)
            playKeyFeedback(startingCapture: command.action == .start)
            if command.action == .start {
                pendingSpeechStart = command
                refreshDictation()
            }
        } catch {
            if command.action == .start {
                speechRequest = nil
                speechAnchor = nil
            }
        }
    }
}
