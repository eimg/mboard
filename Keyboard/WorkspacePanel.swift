import UIKit
import SwiftUI

extension HostContext {
    // A normalized equivalent can still mean that the host changed the text.
    func matchesWorkspace(_ other: HostContext) -> Bool {
        document != nil && document == other.document
            && (selection ?? "").utf8.elementsEqual((other.selection ?? "").utf8)
            && (before ?? "").utf8.elementsEqual((other.before ?? "").utf8)
            && (after ?? "").utf8.elementsEqual((other.after ?? "").utf8)
    }

    @MainActor func insertPreview(_ text: String, in host: BurmeseEditHost) -> HostContext? {
        guard !text.isEmpty, matchesWorkspace(host.context), selection?.isEmpty != false else { return nil }
        host.insert(text)
        let result = host.context
        guard !matchesWorkspace(result),
              result.matchesCaret(in: self, before: (before ?? "") + text, after: after ?? "") else { return nil }
        return result
    }
}

/// The session's mode. It switches between Pro and Offline only when Pro is on.
private final class WorkspaceModeSwitch: UIControl {
    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.5 : 1 } }
}

// A full-height label can allocate a bitmap tens of thousands of pixels tall
// in the keyboard extension. Keep the full text for layout and VoiceOver, but
// draw only a few screens at a time, including room to scroll in either direction.
private final class DraftPreviewScroll: UIScrollView {
    final class Label: UILabel {
        var drawingRect = CGRect.zero {
            didSet { if oldValue != drawingRect { setNeedsDisplay() } }
        }

        override func drawText(in rect: CGRect) {
            super.drawText(in: drawingRect)
        }
    }

    let label = Label()
    var textHeight: CGFloat = 0 {
        didSet { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let page = ceil(bounds.height)
        guard page > 0, bounds.width > 8 else { return }
        let top = floor((contentSize.height - textHeight) / 2)
        let height = min(textHeight, 3 * page)
        let start = min(max(0, floor(bounds.minY / page) - 1) * page, textHeight - height)
        label.frame = CGRect(x: 4, y: top + start, width: bounds.width - 8, height: height)
        label.drawingRect = CGRect(x: 0, y: -start, width: label.bounds.width, height: textHeight)
    }
}

final class WorkspacePanel: KeyboardToolPanel {
    private let undoButton = UIButton(type: .system)
    private let pasteRequest = PreviewPaste()
    private let pasteButton: UIPasteControl = {
        let config = UIPasteControl.Configuration()
        config.displayMode = .iconOnly
        config.cornerStyle = .capsule
        config.baseForegroundColor = .label
        config.baseBackgroundColor = .systemGray5
        return UIPasteControl(configuration: config)
    }()
    private let status = UILabel(), scroll = DraftPreviewScroll()
    private var preview: UILabel { scroll.label }
    private var previewViewport: CGSize = .zero
    private let refine = UIButton(type: .system), more = UIButton(type: .system), copyButton = UIButton(type: .system)
    private let continuous = UIButton(type: .system)
    private let translate = UIButton(type: .system), languages = UIButton(type: .system)
    private let speaker = UIButton(type: .system)
    // UIKit can keep a presented menu alive after the preview has changed.
    private var menuRevision = UUID()
    private func playbackMenu() -> UIMenu {
        UIMenu(children: [
            UIAction(title: "Playback controls", image: UIImage(systemName: "slider.horizontal.3")) { [weak self, menuRevision] _ in
                guard let self, self.menuRevision == menuRevision, idle else { return }
                read(inspecting ? transcript : draft, language: playbackLanguage, autoplay: false)
            }
        ])
    }
    private let languageTitle = UILabel()
    private let translationGroup = UIStackView()
    private let controls = UIView()
    private var voiceKeys: [UIButton] = []
    private enum Actions { case empty, draft, pending }
    private var actions = Actions.empty
    private var listening = false
    private var directPlayback = false
    private var input: TranslationTarget = .english
    private var target = CopiedTextLanguage.burmese
    private var catalog = TranslationLanguages(supported: [])
    private var lookup: Task<Void, Never>?
    private var timeout: Timer?
    private var deadline = Date.distantFuture
    private var translationFooterBottom: NSLayoutConstraint?
    private var controlsHeight: CGFloat { microphone ? 56 : 48 }
    private var translationPrompt = false
    private var translatingOnline = false
    private var translating: Bool { translatingOnline || (stage != nil && !listening && !translationPrompt) }
    private var stage: UIViewController?
    private var applyRow: UIView?
    private var voice: ReadAloud?
    private var stageID = UUID()
    private let fullAccess: Bool, microphone: Bool
    private var canInsert: Bool
    private var pro: Bool
    private let proEnabled: () -> Bool
    enum Opening { case preview, translate, readAloud, refine, instruction, suggestReplies }
    private var workspaceViews = [UIView]()
    private var choicePage: UIView?
    private var pendingStyle: String?
    private(set) var loadingDraft = false
    private(set) var draftInterrupted = false
    private static let memoryNotice = "Low keyboard memory. Try again."
    private var pendingPaste: (items: [NSItemProvider], change: Int)?
    private var loadingIndicator: Task<Void, Never>?
    private(set) var online: Bool
    var previewLimit: ReadingLimit { online ? .pro : .keyboard }
    private let dismiss: () -> Void
    private var local: LocalDictation?
    private var captured: TranslationField?
    private var pasted = false
    private let modeSwitch = WorkspaceModeSwitch(), modeRow = UIStackView()
    private let modeDot = UIView(), modeCaption = UILabel(), modeArrows = UIImageView()
    private let count = UILabel()
    weak var parentController: UIViewController?
    var prepareSpeech: () async -> Void = {}
    var readDraft: ((Opening) -> Void)?
    var insertText: ((String) -> Void)?
    var shortcutPasteItems: () -> [NSItemProvider] = { UIPasteboard.general.itemProviders }
    var stillEmpty: () -> Bool = { false }
    var applyField: ((String, TranslationField, TranslationAction) -> Void)?

    private var queue: [Data] = []
    private var sending: Data?
    private var totalBytes = 0
    private let mic = UIButton(type: .system), instruction = UIButton(type: .system), commit = UIButton(type: .system)
    private let meter = UIImageView(), spinner = UIActivityIndicatorView(style: .medium)
    private let activity = UIStackView()
    private let retry = UIButton(type: .system)
    private var retryStyle: String?
    private var footerEdge: NSLayoutConstraint!, centered: NSLayoutConstraint!, below: NSLayoutConstraint!, full: NSLayoutConstraint!
    private let capture: DictationAudioCapture
    private var pcm = Data(), waveform = SpeechWaveform(style: .panel)
    private var spoken = 0, silence = 0
    private var levels = SpeechLevels()
    private let livePreview = DictationPreview()
    private var lastPreviewSpeech = 0
    private var previewModelUsed = false
    private var partial = ""
    private var pendingPreviews = [String]()
    private var previewingInstruction = false
    var transcribePreview: (Utterance, Bool) async throws -> [String] = {
        try await Transcriber.shared.syllables(in: $0, keepLoaded: $1)
    }
    private var phrase = UUID()
    private var instructionShortcut: UUID?
    private var mode: String?
    private struct Snapshot {
        let draft: String
        let source: TranslationField?
        let pasted: Bool
        let transcript: String
        let input, target: TranslationTarget
        let translation: TranslationPreview?
    }
    private var history = [Snapshot]()
    private var replyRelationship = ReplyRelationship.auto
    var editPreview: ((String) -> Void)?
    private var editingPreview = false
    private var draft = "" {
        // A fresh paste can have exactly the same text from a different sender.
        didSet { replyRelationship = .auto }
    }
    private var source: TranslationField?
    // Translation supplies the exact language, even for short ambiguous replies.
    private struct TranslationPreview {
        let original: String
        let language: TranslationTarget
    }
    private var translation: TranslationPreview?
    private var translationText: String { translation?.original ?? draft }
    private var playbackLanguage: TranslationTarget? { inspecting ? nil : translation?.language }
    private var transcript = "", inspecting = false, retired = false
    private var job: Task<Void, Never>?, feedback: Task<Void, Never>?
    private let current: () -> Bool
    var onContext: ((HostContext) -> Bool)?
    var writingPreference: (WritingTool) -> String? = { WritingPreferences().read($0) }
    var process: (ProRequest) async throws -> ProReply = { [session = ProConnection.sessionID] request in
        try await ProConnection.call(request, sessionID: session) { pcm in
            let samples = pcm.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
            guard let words = await DictationPreview.complete(samples, transcribe: {
                try await Transcriber.shared.syllables(in: $0, keepLoaded: $1)
            }) else { throw SpeechProblem.noTranscript }
            return words
        }
    }

    init(online: Bool, fullAccess: Bool, microphone: Bool, canInsert: Bool,
         onlineDotTint: UIColor = KeyboardPalette.system.onlineDotTint,
         proEnabled: @escaping () -> Bool,
         current: @escaping () -> Bool, capture: DictationAudioCapture? = nil,
         close: @escaping () -> Void) {
        self.current = current
        self.proEnabled = proEnabled
        self.pro = online
        self.online = online
        self.fullAccess = fullAccess
        self.microphone = microphone
        self.canInsert = canInsert
        self.dismiss = close
        self.capture = capture ?? WebAudioCapture()
        super.init(title: "Language Tools", closeLabel: "Close Language Tools", standardHeader: false, close: close)
        accessibilityIdentifier = "workspacePanel"
        pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        pasteButton.accessibilityIdentifier = "proPaste"
        pasteButton.accessibilityLabel = "Paste into preview"
        // Keep the native paste affordance compact within the taller hit row.
        let pasteSlot = UIView()
        pasteButton.translatesAutoresizingMaskIntoConstraints = false
        pasteSlot.addSubview(pasteButton)
        NSLayoutConstraint.activate([
            pasteButton.centerXAnchor.constraint(equalTo: pasteSlot.centerXAnchor),
            pasteButton.centerYAnchor.constraint(equalTo: pasteSlot.centerYAnchor),
            pasteButton.widthAnchor.constraint(equalToConstant: 44),
            pasteButton.heightAnchor.constraint(equalToConstant: 44)
        ])
        let toolbar = UIStackView(arrangedSubviews: [leading, pasteSlot, undoButton, copyButton, speaker, refine, more])
        toolbar.distribution = .fillEqually
        toolbar.semanticContentAttribute = .forceLeftToRight
        for (button, id, label, symbol, action) in [
            (leading, "cancelTranslation", "Close Language Tools", "xmark", nil as Selector?),
            (undoButton, "workspaceUndo", "Undo", "arrow.uturn.backward", #selector(undo)),
            (copyButton, "proCopy", "Copy", "square.on.square", #selector(copyDraft)),
            (more, "workspaceMore", "More", "ellipsis", #selector(backToDraft)),
            (refine, "proRefine", "Refine", "wand.and.stars", nil),
            (speaker, "workspaceListen", "Read Aloud", "speaker.wave.2", #selector(listen)),
            (translate, "workspaceTranslate", "Translate", "translate", #selector(translateDraft)),
            (commit, "proInsert", "Insert", "checkmark", #selector(insert))
        ] {
            var config = button === commit ? Self.glass() : UIButton.Configuration.plain()
            config.baseForegroundColor = button === translate ? .systemBlue : button === commit ? .systemGreen : .label
            config.contentInsets = .zero
            let pointSize: CGFloat = button === commit ? 22 : 18
            config.preferredSymbolConfigurationForImage = .init(pointSize: pointSize, weight: button === commit ? .bold : .regular, scale: .medium)
            config.image = UIImage(systemName: symbol) ?? UIImage(systemName: "character.bubble")
            if button === commit {
                config.image = config.image?.withTintColor(.systemGreen, renderingMode: .alwaysOriginal)
            }
            button.configuration = config
            button.accessibilityIdentifier = id
            button.accessibilityLabel = label
            if let action { button.addTarget(self, action: action, for: .touchUpInside) }
        }
        // Keep the tag on one line and reserve space for the chevron.
        languages.configuration = .plain()
        languages.accessibilityIdentifier = "translationLanguage"
        languages.accessibilityLabel = "Choose language"
        languages.showsMenuAsPrimaryAction = true
        languages.preferredMenuElementOrder = .fixed
        languageTitle.font = .systemFont(ofSize: 16, weight: .medium)
        languageTitle.adjustsFontSizeToFitWidth = true
        languageTitle.minimumScaleFactor = 0.68
        languageTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
        chevron.tintColor = .secondaryLabel
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let caption = UIStackView(arrangedSubviews: [languageTitle, chevron])
        caption.alignment = .center
        caption.spacing = 4
        caption.isUserInteractionEnabled = false
        caption.translatesAutoresizingMaskIntoConstraints = false
        languages.addSubview(caption)
        languages.configurationUpdateHandler = { button in
            caption.alpha = !button.isEnabled ? 0.3 : button.isHighlighted ? 0.5 : 1
        }
        NSLayoutConstraint.activate([
            caption.centerXAnchor.constraint(equalTo: languages.centerXAnchor),
            caption.centerYAnchor.constraint(equalTo: languages.centerYAnchor),
            caption.widthAnchor.constraint(lessThanOrEqualTo: languages.widthAnchor, constant: -10)
        ])
        translationGroup.semanticContentAttribute = .forceLeftToRight
        if #available(iOS 26, *) {
            let glass = UIVisualEffectView(effect: UIGlassEffect())
            glass.cornerConfiguration = .capsule()
            glass.isUserInteractionEnabled = false
            glass.translatesAutoresizingMaskIntoConstraints = false
            translationGroup.insertSubview(glass, at: 0)
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: translationGroup.leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: translationGroup.trailingAnchor),
                glass.topAnchor.constraint(equalTo: translationGroup.topAnchor),
                glass.bottomAnchor.constraint(equalTo: translationGroup.bottomAnchor)
            ])
        } else {
            translationGroup.backgroundColor = .secondarySystemGroupedBackground
            translationGroup.layer.cornerRadius = 23
        }
        translationGroup.addArrangedSubview(languages)
        translationGroup.addArrangedSubview(translate)
        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        translationGroup.addSubview(separator)
        refine.addTarget(self, action: #selector(openStyles), for: .touchUpInside)
        more.preferredMenuElementOrder = .fixed
        modeCaption.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(
            for: .systemFont(ofSize: 11, weight: .medium), maximumPointSize: 15)
        modeCaption.textColor = .secondaryLabel
        modeDot.backgroundColor = onlineDotTint
        modeDot.layer.cornerRadius = 2.5
        modeArrows.image = UIImage(systemName: "chevron.up.chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
        modeArrows.tintColor = .secondaryLabel
        [modeDot, modeCaption, modeArrows].forEach { modeRow.addArrangedSubview($0) }
        modeRow.alignment = .center
        modeRow.spacing = 5
        modeRow.isUserInteractionEnabled = false
        modeRow.translatesAutoresizingMaskIntoConstraints = false
        modeSwitch.addSubview(modeRow)
        modeSwitch.isAccessibilityElement = true
        modeSwitch.accessibilityIdentifier = "workspaceMode"
        modeSwitch.addTarget(self, action: #selector(switchMode), for: .touchUpInside)
        count.font = modeCaption.font
        count.adjustsFontSizeToFitWidth = true
        count.minimumScaleFactor = 0.65
        count.textColor = .secondaryLabel
        count.textAlignment = .right
        count.accessibilityIdentifier = "workspaceCount"
        count.translatesAutoresizingMaskIntoConstraints = false
        preview.numberOfLines = 0
        preview.textAlignment = .center
        preview.adjustsFontForContentSizeCategory = true
        preview.accessibilityIdentifier = "proPreview"
        scroll.addSubview(preview)
        scroll.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(editVisibleText)))
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = true
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel
        status.numberOfLines = 2
        status.textAlignment = .center
        status.accessibilityIdentifier = "proStatus"
        status.setContentCompressionResistancePriority(.required, for: .vertical)
        meter.contentMode = .scaleAspectFit
        meter.isAccessibilityElement = false
        meter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        meter.tintColor = .systemRed
        retry.configuration = Self.glass()
        retry.configuration?.image = UIImage(systemName: "arrow.clockwise")
        retry.addTarget(self, action: #selector(retryAction), for: .touchUpInside)
        [meter, spinner, status, retry].forEach { activity.addArrangedSubview($0) }
        activity.alignment = .center
        activity.spacing = 10
        activity.axis = .horizontal
        spinner.hidesWhenStopped = true
        for (button, id, action) in [(continuous, "Continuous", #selector(keepListening)),
                                     (mic, "Dictate", #selector(dictate)), (instruction, "Instruction", #selector(instruct))] {
            button.accessibilityIdentifier = "pro" + id
            button.addTarget(self, action: action, for: .touchUpInside)
            if microphone && (pro || button === mic) { controls.addSubview(button) }
        }
        controls.addSubview(translationGroup)
        controls.addSubview(commit)
        translationGroup.isHidden = true
        commit.isHidden = true
        let topRule = UIView()
        topRule.backgroundColor = .separator
        workspaceViews = [count, toolbar, topRule, scroll, activity, controls, modeSwitch]
        for view in workspaceViews {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        footerEdge = activity.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -8)
        below = activity.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 5)
        full = scroll.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -8)
        centered = activity.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 56),
            toolbar.topAnchor.constraint(equalTo: topAnchor),
            topRule.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 8),
            topRule.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -8),
            topRule.heightAnchor.constraint(equalToConstant: 0.5),
            topRule.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            modeRow.centerXAnchor.constraint(equalTo: centerXAnchor),
            modeRow.topAnchor.constraint(equalTo: topRule.bottomAnchor, constant: 4),
            modeDot.widthAnchor.constraint(equalToConstant: 5),
            modeDot.heightAnchor.constraint(equalToConstant: 5),
            // Extend the tap area over the preview margin, clear of the toolbar buttons.
            modeSwitch.topAnchor.constraint(equalTo: topRule.bottomAnchor),
            modeSwitch.heightAnchor.constraint(equalToConstant: 40),
            modeSwitch.leadingAnchor.constraint(equalTo: modeRow.leadingAnchor, constant: -20),
            modeSwitch.trailingAnchor.constraint(equalTo: modeRow.trailingAnchor, constant: 20),
            count.centerYAnchor.constraint(equalTo: modeRow.centerYAnchor),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            count.leadingAnchor.constraint(greaterThanOrEqualTo: modeRow.trailingAnchor, constant: 6),
            scroll.topAnchor.constraint(equalTo: modeRow.bottomAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
            activity.centerXAnchor.constraint(equalTo: centerXAnchor),
            activity.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor),
            separator.widthAnchor.constraint(equalToConstant: 0.5),
            separator.centerYAnchor.constraint(equalTo: translationGroup.centerYAnchor),
            separator.heightAnchor.constraint(equalToConstant: 24),
            separator.centerXAnchor.constraint(equalTo: translate.leftAnchor),
            translate.widthAnchor.constraint(equalTo: translationGroup.heightAnchor),
            controls.heightAnchor.constraint(equalToConstant: controlsHeight),
            controls.widthAnchor.constraint(equalTo: widthAnchor, constant: -16),
            controls.centerXAnchor.constraint(equalTo: centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9)
        ])
        applyMode()
        render()
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    fileprivate static func glass(prominent: Bool = false) -> UIButton.Configuration {
        var c: UIButton.Configuration
        if #available(iOS 26, *) { c = prominent ? .prominentGlass() : .glass() }
        else { c = prominent ? .filled() : .tinted() }
        c.cornerStyle = .capsule
        c.contentInsets = .zero
        return c
    }

    // A side profile with speech waves. Keep the symbol monochrome for tinted glass.
    static let instructionIcon = UIGraphicsImageRenderer(size: CGSize(width: 22, height: 21)).image { _ in
        speakingHead.draw(in: CGRect(x: 0, y: 0, width: 22, height: 21))
    }.withRenderingMode(.alwaysTemplate)
    private static let speakingHead = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 28)).image { _ in
        let head = UIBezierPath()
        head.move(to: CGPoint(x: 4, y: 25))
        head.addCurve(to: CGPoint(x: 1, y: 11), controlPoint1: CGPoint(x: 7, y: 18), controlPoint2: CGPoint(x: 1, y: 18))
        head.addCurve(to: CGPoint(x: 10, y: 2), controlPoint1: CGPoint(x: 1, y: 5.5), controlPoint2: CGPoint(x: 5, y: 2))
        head.addCurve(to: CGPoint(x: 18.5, y: 10), controlPoint1: CGPoint(x: 15, y: 2), controlPoint2: CGPoint(x: 18.5, y: 5))
        head.addLine(to: CGPoint(x: 21, y: 14))
        head.addQuadCurve(to: CGPoint(x: 20.2, y: 15.2), controlPoint: CGPoint(x: 21.6, y: 15.2))
        for point in [(18.6,15.2),(18.4,16.6),(15.7,17.6),(18.2,18.2),(18.1,20.3)] {
            head.addLine(to: CGPoint(x: point.0, y: point.1))
        }
        head.addQuadCurve(to: CGPoint(x: 16, y: 22), controlPoint: CGPoint(x: 18, y: 22))
        head.addLine(to: CGPoint(x: 13, y: 22))
        head.addLine(to: CGPoint(x: 13, y: 25))
        head.close()
        head.fill()
        for (x, y) in [(26.0,12.4),(28.4,17.4),(26,22.4)] {
            let line = UIBezierPath()
            line.move(to: CGPoint(x: 22.3, y: 17.4 + (y - 17.4) * 0.51))
            line.addLine(to: CGPoint(x: x, y: y))
            line.lineWidth = 2.1
            line.lineCapStyle = .round
            line.stroke()
        }
    }.withRenderingMode(.alwaysTemplate)

    func prepareForDraft(opening: Opening = .preview) {
        timeout?.invalidate()
        draftInterrupted = false
        loadingDraft = true
        render()
        if opening == .refine && online { showStyles(shortcut: true) }
        loadingIndicator = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled, loadingDraft else { return }
            showStatus("Reading draft…")
            spinner.startAnimating()
        }
    }

    func handleMemoryWarning() {
        guard !retired else { return }
        if loadingDraft {
            // Let the scan finish reversing its last verified move before
            // starting the workspace timer or allowing another read.
            draftInterrupted = true
            loadingIndicator?.cancel()
            pendingStyle = nil
            pendingPaste = nil
            render(Self.memoryNotice)
        } else {
            clearStage()
            abort(Self.memoryNotice)
        }
        UIAccessibility.post(notification: .announcement, argument: Self.memoryNotice)
    }

    var unreadableDraftHint: String {
        fullAccess ? "စာအပြည့်အစုံကို မဖတ်နိုင်ပါ။\nစာကို ကူးထည့်ပါ။" :
            "စာအပြည့်အစုံကို မဖတ်နိုင်ပါ။\nစာအဆုံးမှာ တို့ပြီး ပြန်စမ်းပါ။"
    }

    func finishDraftRead(_ reply: TranslationBridge.Reply, at anchor: HostContext, fullyVisible: Bool,
                         limit: ReadingLimit, opening: Opening) {
        if draftInterrupted {
            begin(nil, notice: Self.memoryNotice, retryRead: true)
            return
        }
        switch reply {
        case .selected(let text):
            let field = TranslationField(anchor: anchor, source: text, canReplace: fullyVisible,
                                         allowsLongDrafts: true, draftLimit: limit)
            begin(field, opening: opening)
        case .tooLong:
            begin(nil, notice: limit.message, opening: opening == .suggestReplies ? opening : .preview)
        case .noSelection:
            begin(nil, notice: unreadableDraftHint,
                  opening: opening == .suggestReplies ? opening : .preview, retryRead: true)
        }
    }

    func beginDetachedPreview(notice: String) {
        canInsert = false
        insertText = nil
        applyField = nil
        readDraft = nil
        pendingPaste = nil
        begin(nil, notice: notice)
    }

    func begin(_ field: TranslationField?, notice: String? = nil, opening: Opening = .preview, retryRead: Bool = false) {
        guard !retired else { return }
        loadingIndicator?.cancel()
        loadingDraft = false
        draftInterrupted = false
        captured = field
        source = field
        draft = field?.source ?? ""
        detectDirection()
        let chosen = pendingStyle
        pendingStyle = nil
        // Keep the same buttons under the finger when capture completes mid-choice.
        if choicePage == nil || field == nil || pendingPaste != nil { render(notice, retryRead: retryRead) }
        loadLanguages()
        timeout = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, !self.retired else { timer.invalidate(); return }
                if self.editingPreview { return }
                if self.online && !self.proEnabled() { self.endPro() }
                if !self.valid { self.dismiss() }
                else if self.voice?.active == true || self.translating || self.mode != nil || self.job != nil {
                    self.deadline = Date().addingTimeInterval(Self.idleInterval)
                } else if Date() >= self.deadline { self.dismiss() }
            }
        }
        // An explicit Paste during the scan supersedes any requested shortcut.
        if let pendingPaste {
            self.pendingPaste = nil
            if pendingPaste.change == UIPasteboard.general.changeCount {
                paste(itemProviders: pendingPaste.items)
            }
            return
        }
        guard valid else { return }
        if opening == .instruction {
            // A confirmed empty field can start a new message. An unreadable field cannot.
            if field != nil || (notice == nil && canInsert) { record("instruction", shortcut: true) }
            return
        }
        guard opening != .preview else { return }
        if draft.contains(where: { !$0.isWhitespace }) {
            if opening == .refine, let chosen {
                run("style", style: chosen, shortcut: true)
            } else {
                startShortcut(opening)
            }
        } else if fullAccess && (opening == .suggestReplies || (opening == .readAloud && notice == nil)) {
            showPaste(opening)
        }
    }

    private func startShortcut(_ opening: Opening) {
        switch opening {
        case .translate: translateDraft()
        case .readAloud: read(draft, language: playbackLanguage, autoplay: true, shortcut: true)
        case .refine: if online { showStyles(shortcut: true) }
        case .suggestReplies: if online { run("style", style: Self.quickReply, shortcut: true) }
        case .preview, .instruction: break
        }
    }

    private func loadLanguages() {
        guard !online, lookup == nil, #available(iOS 18, *) else { return }
        lookup = Task { [weak self] in
            let available = await TranslationLanguages.load()
            guard let self, !Task.isCancelled, valid else { return }
            catalog = available
            updateLanguages()
            if let menu = languages.menu {
                languages.contextMenuInteraction?.updateVisibleMenu { _ in menu }
            }
        }
    }

    /// Keeps the preview and its history. The toolbar and the Pro setting are unchanged.
    @objc private func switchMode() {
        guard pro, idle, valid, !inspecting else { return }
        guard proEnabled() else { endPro(); return }
        online.toggle()
        guard valid else { online = false; render(); return }
        applyMode()
        limitTarget()
        loadLanguages()
        render()
        UIAccessibility.post(notification: .announcement, argument: modeCaption.text)
    }

    private func applyMode() {
        modeArrows.isHidden = !pro
        modeCaption.text = online ? "Pro Mode" : "Offline Mode"
        modeDot.isHidden = !online
        modeSwitch.accessibilityLabel = modeCaption.text
        modeSwitch.accessibilityHint = !pro ? nil : online ? "Switches this session to Offline." : "Switches this session to Pro."
        voiceKeys = !microphone ? [] : online ? [continuous, mic, instruction] : [mic]
        for button in [continuous, instruction] { button.isHidden = !online }
        layoutActions()
    }

    /// A rejected enrollment ends online work, but the draft is still local.
    private func endPro() {
        pro = false
        online = false
        applyMode()
        limitTarget()
        loadLanguages()
        abort(ProConnection.keyboardMessage(ProConnection.Failure.enrollment))
    }

    // Leave the switch readable but inactive while working or listening.
    private func updateModeSwitch() {
        let available = pro && idle && !inspecting
        modeSwitch.isUserInteractionEnabled = available
        modeSwitch.accessibilityTraits = !pro ? .staticText : available ? .button : [.button, .notEnabled]
        modeArrows.alpha = available ? 1 : 0.35
    }

    func observe(_ context: HostContext) {
        guard !retired, onContext?(context) == false else { return }
        retire()
        dismiss()
    }

    // Leave the current progress or preview visible until the host verifies the edit.
    func holdForFieldEdit() {
        timeout?.invalidate()
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
    }

    func retire() {
        retired = true
        readDraft = nil
        hideChoices()
        pendingStyle = nil
        loadingIndicator?.cancel()
        pendingPaste = nil
        timeout?.invalidate()
        lookup?.cancel()
        local?.tearDown()
        local = nil
        captured = nil
        translation = nil
        clearStage()
        dismissApply()
        phrase = UUID()
        pasteRequest.cancel()
        mode = nil
        capture.detach()
        job?.cancel()
        job = nil
        feedback?.cancel()
        resetProPreview()
        sending = nil
        queue.removeAll()
        pcm.removeAll()
        history.removeAll()
        draft = ""
        transcript = ""
        source = nil
        preview.text = ""
    }

    private static let idleInterval: TimeInterval = 15 * 60
    private var valid: Bool { !retired && current() && (!online || proEnabled()) }
    private var idle: Bool { !loadingDraft && mode == nil && job == nil && stage == nil }
    private var pending: Bool { !draft.isEmpty && !draft.utf8.elementsEqual((source?.source ?? "").utf8) }
    // A paste detaches the field even if the text is identical. Edits can
    // change the preview while keeping its original field permissions.
    private var canRestore: Bool { captured != nil && (source == nil || pending) }
    override func layoutSubviews() {
        super.layoutSubviews()
        layoutActions()
        // Measure the entire multiline label at the viewport width before centering
        // short replies. Long replies need enough scroll range for the last marks.
        let width = scroll.bounds.width - 8
        guard width > 0, scroll.bounds.height > 0 else { return }
        if previewViewport != scroll.bounds.size, let content = preview.text {
            formatPreview(content)
        }
        let height = ceil(preview.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let extent = max(scroll.bounds.height, height + 12)
        scroll.textHeight = height
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: extent)
        if !liveText.isEmpty && !scroll.isDragging && !scroll.isDecelerating {
            scroll.contentOffset.y = max(0, extent - scroll.bounds.height)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            (choicePage as? ReplyPicker)?.updateFonts(traitCollection)
            status.font = .preferredFont(forTextStyle: .footnote, compatibleWith: traitCollection)
            status.setMyanmarAwareText(status.text)
        }
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory ||
            previousTraitCollection?.accessibilityContrast != traitCollection.accessibilityContrast ||
            previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle,
           let content = preview.text, !retired {
            updatePreview(content)
        }
    }

    private func updatePreview(_ content: String) {
        setNeedsLayout()
        if preview.text != content {
            if liveText.isEmpty { scroll.setContentOffset(.zero, animated: false) }
            if feedback != nil { resetCopyFeedback() }
        }
        formatPreview(content)
    }

    // Fit the actual wrapped lines, including the extra space for stacked marks.
    // The smallest reading size still scrolls. Never scale the stored draft.
    private func formatPreview(_ content: String) {
        previewViewport = scroll.bounds.size
        let hint = draft.isEmpty && !inspecting && local == nil && liveText.isEmpty
        let myanmar = MyanmarTypography.containsMyanmar(content)
        let text = NSMutableAttributedString(string: content, attributes: [
            .foregroundColor: hint ? UIColor.secondaryLabel : UIColor.label
        ])
        if !liveText.isEmpty {
            let start = draft.utf16.count
            if text.length > start, content.hasPrefix(draft), !UIAccessibility.isDarkerSystemColorsEnabled {
                let opacity = KeyColors.speechDraftOpacity(online: online, traits: traitCollection)
                text.addAttribute(.foregroundColor, value: UIColor.label.withAlphaComponent(opacity),
                                  range: NSRange(location: start, length: text.length - start))
            }
        }
        let range = NSRange(location: 0, length: text.length)
        let available = CGSize(width: previewViewport.width - 8, height: .greatestFiniteMagnitude)
        let sizes: [CGFloat] = hint ? [15] : [19, 16, 14]
        for size in sizes {
            let font = UIFontMetrics(forTextStyle: .body).scaledFont(
                for: .systemFont(ofSize: size), maximumPointSize: 30, compatibleWith: traitCollection)
            text.addAttribute(.font, value: font, range: range)
            if myanmar {
                text.addAttribute(.paragraphStyle, value: MyanmarTypography.paragraph(font, alignment: .center),
                                  range: range)
            }
            preview.font = font
            preview.textColor = hint ? .secondaryLabel : .label
            preview.attributedText = text
            if available.width <= 0 || previewViewport.height <= 0 || size == sizes.last ||
                ceil(preview.sizeThatFits(available).height) + 12 <= previewViewport.height { break }
        }
    }

    @objc private func retryAction() {
        guard !retry.isHidden, idle, valid, !inspecting else { return }
        if let retryStyle, !draft.isEmpty {
            run("style", style: retryStyle)
        } else if draft.isEmpty, let readDraft {
            // A manual retry only previews the draft, even after a shortcut.
            prepareForDraft()
            readDraft(.preview)
        }
    }

    private func render(_ message: String? = nil, retryStyle: String? = nil, retryRead: Bool = false) {
        hideChoices()
        dismissApply()
        pasteRequest.cancel()
        menuRevision = UUID()
        deadline = Date().addingTimeInterval(Self.idleInterval)
        self.retryStyle = retryStyle
        retry.isHidden = retryStyle == nil && !retryRead
        retry.accessibilityLabel = retryRead ? "Retry reading draft" : "Retry edit"
        retry.accessibilityIdentifier = retryRead ? "retryDraft" : "proRetry"
        let empty = draft.isEmpty
        let canEdit = idle && !inspecting
        updateModeSwitch()
        refine.isEnabled = canEdit && online && !empty
        pasteButton.target = (canEdit || loadingDraft) && fullAccess ? self : nil
        undoButton.isEnabled = canEdit && !history.isEmpty
        speaker.isEnabled = (idle || listening) && (!empty || inspecting)
        speaker.menu = idle && speaker.isEnabled ? playbackMenu() : nil
        speaker.configuration?.baseForegroundColor = listening ? .systemBlue : .label
        speaker.configuration?.image = UIImage(systemName: listening ? "speaker.wave.2.fill" : "speaker.wave.2")
        speaker.accessibilityLabel = listening ? "Stop playback" : "Read Aloud"
        languages.isEnabled = !empty && canEdit
        translate.isEnabled = languages.isEnabled || translating
        translate.configuration?.image = translating ? UIImage(systemName: "stop.fill") :
            (UIImage(systemName: "translate") ?? UIImage(systemName: "character.bubble"))
        translate.configuration?.baseForegroundColor = translating ? .systemRed : .systemBlue
        updateLanguages()
        copyButton.isEnabled = speaker.isEnabled
        more.isEnabled = idle && (editPreview != nil || inspecting || !empty || canRestore || (online && !transcript.isEmpty))
        more.accessibilityLabel = inspecting ? "Back to draft" : "More"
        more.configuration?.image = UIImage(systemName: inspecting ? "arrow.uturn.backward" : "ellipsis")
        more.menu = more.isEnabled && !inspecting ? draftTools() : nil
        more.showsMenuAsPrimaryAction = more.menu != nil
        let hint = !fullAccess ? "စာအရင်ရေးပါ။ စာကူးထည့်ရန် Allow Full Access ဖွင့်ပါ။" :
            microphone ? "မိုက်ကိုနှိပ်ပြီး ပြောပါ သို့မဟုတ် စာကူးထည့်ပါ။" : "စာကူးထည့်ပါ။"
        let content = loadingDraft ? "" : inspecting ? transcript : empty ? (message == nil ? hint : "") : draft
        let limit: ReadingLimit = online ? .pro : (pasted || pending ? .keyboard : .draft)
        count.text = nil
        if !empty, idle || listening, let units = limit.count(content), units >= limit.units * 9 / 10 {
            count.text = units.formatted() + " / " + limit.units.formatted()
        }
        preview.accessibilityIdentifier = translation != nil && !inspecting ? "translationPreview" : "proPreview"
        updatePreview(liveText.isEmpty ? content : liveText)
        showStatus(message)
        meter.isHidden = mode == nil || UIAccessibility.isReduceMotionEnabled
        if job == nil { spinner.stopAnimating() } else { spinner.startAnimating() }
        for (button, key) in [(continuous, "continuous"), (mic, "dictate"), (instruction, "instruction")] {
            let recording = mode == key
            var config = Self.glass(prominent: recording)
            config.baseForegroundColor = recording ? .white : button === mic ? .systemBlue : .label
            if recording { config.baseBackgroundColor = .systemRed }
            config.preferredSymbolConfigurationForImage = .init(pointSize: 21, weight: .medium)
            config.image = recording ? UIImage(systemName: "stop.fill") :
                (button === continuous ? UIImage(systemName: "infinity") :
                    button === mic ? UIImage(systemName: "mic.fill")?.withTintColor(.systemBlue, renderingMode: .alwaysOriginal) : Self.speakingHead)
            button.configuration = config
            let label = button === continuous ? "Continuous dictation" : button === mic ? "Dictate" :
                "Voice Instruction"
            button.accessibilityLabel = recording ? "Stop recording" : label + (online ? " with Pro online" : "")
            button.isEnabled = canEdit || recording
        }
        commit.accessibilityLabel = source != nil ? "Apply changes" : "Insert"
        commit.isEnabled = canEdit && pending && valid && (source != nil || canInsert)
        // A partial transcript or a completed segment in continuous mode must
        // never move Stop. Commit a new arrangement only when editing resumes.
        if canEdit {
            updateActions(empty ? .empty : commit.isEnabled ? .pending : .draft)
        }
    }

    private func showStatus(_ message: String?) {
        status.setMyanmarAwareText(message)
        status.accessibilityIdentifier = (message == ReadAloud.voiceSetup || message == ReadAloud.missingVoice) ? "voiceSetup" : "proStatus"
        status.numberOfLines = listening ? 3 : 2
        status.adjustsFontSizeToFitWidth = listening
        status.minimumScaleFactor = 0.75
        activity.isHidden = message == nil
        let footer = message != nil && (!draft.isEmpty || !liveText.isEmpty || local != nil || listening)
        NSLayoutConstraint.deactivate([below, centered, full, footerEdge])
        NSLayoutConstraint.activate(footer ? [below, footerEdge] : [centered, full])
        setNeedsLayout()
    }

    private func updateActions(_ next: Actions) {
        guard actions != next else { return }
        actions = next
        let animate = window != nil && controls.bounds.width > 0 && !UIAccessibility.isReduceMotionEnabled
        let changes = {
            self.layoutActions()
            self.translationGroup.alpha = next == .empty ? 0 : 1
            self.commit.alpha = next == .pending ? 1 : 0
        }
        let finish = { [weak self] in
            guard let self, actions == next else { return }
            translationGroup.isHidden = next == .empty
            commit.isHidden = next != .pending
        }
        guard animate else { changes(); finish(); return }
        if next != .empty && translationGroup.isHidden {
            translationGroup.alpha = 0
            translationGroup.isHidden = false
        }
        if next == .pending && commit.isHidden {
            commit.alpha = 0
            commit.isHidden = false
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut],
                       animations: changes, completion: { _ in finish() })
    }

    private func layoutActions() {
        let bounds = controls.bounds
        guard bounds.width > 0 else { return }
        let keys = actions == .pending ? voiceKeys + [commit] : voiceKeys
        let count = CGFloat(keys.count)
        let gap: CGFloat = 8
        let width = min(bounds.width, 420)
        // At 320 points four circular buttons still leave a 96-point capsule.
        let size = count == 0 ? 48 : min(48, max(44, floor((width - 96) / count) - gap))
        let capsule = min(116, width - count * (size + gap))
        let inset = min(6, max(0, (width - capsule - count * (size + gap)) / 2))
        let mid = bounds.midX
        let left = count == 0 ? mid - capsule / 2 : mid - width / 2 + inset
        translationGroup.frame = CGRect(x: left, y: bounds.midY - size / 2, width: capsule, height: size)
        // Fade Insert in at the trailing edge, without flying in from a zero frame.
        if actions != .pending && commit.isHidden {
            commit.frame = CGRect(x: mid + width / 2 - inset - size, y: bounds.midY - size / 2,
                                  width: size, height: size)
        }
        let empty = actions == .empty
        let micExtra: CGFloat = empty && microphone ? 8 : 0
        let keysWidth = count * size + max(0, count - 1) * gap + micExtra
        var x = empty ? mid - keysWidth / 2 : mid + width / 2 - inset - keysWidth
        for key in keys {
            let diameter = key === mic ? size + micExtra : size
            key.frame = CGRect(x: x, y: bounds.midY - diameter / 2, width: diameter, height: diameter)
            x += diameter + gap
        }
    }

    private func restoreDraft() {
        guard let captured, canRestore else { return }
        setSource(captured.source, field: captured)
    }

    private func inspect(_ show: Bool) { inspecting = show; render() }

    // Clipboard content stays in the preview until a separate edit or insert action.
    override func paste(itemProviders: [NSItemProvider]) {
        guard fullAccess, !retired else { return }
        if loadingDraft {
            pendingPaste = (itemProviders, UIPasteboard.general.changeCount)
            return
        }
        guard choicePage == nil else { return }
        loadPaste(itemProviders)
    }

    private func loadPaste(_ itemProviders: [NSItemProvider], opening: Opening = .preview) {
        guard valid, idle, !inspecting else { return }
        pasteRequest.load(itemProviders) { [weak self] text in
            guard let self, valid, idle, !inspecting else { return }
            guard let text, !text.utf8.contains(0), text.contains(where: { !$0.isWhitespace }) else {
                if opening != .preview { hideChoices(); showPaste(opening, notice: "No readable text. Copy text and try again.") }
                else { render("No readable text to paste.") }
                return
            }
            guard previewLimit.count(text) != nil else { render(previewLimit.message); return }
            setSource(text, field: nil)
            startShortcut(opening)
        }
    }

    private func setSource(_ text: String, field: TranslationField?) {
        rememberDraft()
        source = field
        draft = text
        pasted = field == nil && !text.isEmpty
        transcript = ""
        detectDirection()
        render()
    }

    @objc private func copyDraft() {
        let text = inspecting ? transcript : draft
        guard valid, !text.isEmpty, idle || listening else { return }
        pasteRequest.cancel()
        let clipboard = UIPasteboard.general
        let before = clipboard.changeCount
        clipboard.string = text
        guard clipboard.changeCount != before else {
            render("Couldn’t copy the preview. Try again.")
            return
        }
        feedback?.cancel()
        copyButton.configuration?.image = UIImage(systemName: "checkmark")
        copyButton.accessibilityLabel = "Copied"
        UIAccessibility.post(notification: .announcement, argument: "Copied")
        feedback = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled else { return }
            self?.resetCopyFeedback()
        }
    }

    private func resetCopyFeedback() {
        feedback?.cancel()
        feedback = nil
        copyButton.configuration?.image = UIImage(systemName: "square.on.square")
        copyButton.accessibilityLabel = "Copy"
    }

    @objc private func backToDraft() {
        if inspecting && idle && valid { inspect(false) }
    }

    @objc private func undo() {
        guard idle, valid, let last = history.popLast() else { return }
        draft = last.draft
        source = last.source
        pasted = last.pasted
        transcript = last.transcript
        input = last.input
        target = last.target
        translation = last.translation
        limitTarget()
        render()
    }

    // Shared by the opening shortcut and an explicit checkmark. A preview
    // edit or retry alone never commits anything to the field.
    private func applyShortEdit() -> Bool {
        let limit = 200
        guard valid, idle, pending, !inspecting, !draft.utf8.contains(0),
              TranslationDraft.writtenCount(draft, limit: limit) != nil else { return false }
        if let source {
            guard source.canReplace, source.anchor.selection?.isEmpty != false,
                  source.anchor.after?.isEmpty != false,
                  source.anchor.before?.utf8.elementsEqual(source.source.utf8) == true,
                  TranslationDraft.writtenCount(source.source, limit: limit) != nil,
                  let applyField else { return false }
            applyField(draft, source, .replace)
        } else {
            guard captured == nil, canInsert, stillEmpty(), let insertText else { return false }
            insertText(draft)
        }
        return true
    }

    @objc private func insert() {
        guard valid, idle, !inspecting, pending, applyRow == nil else { return }
        pasteRequest.cancel()
        guard let source else {
            if canInsert { insertText?(draft) }
            return
        }

        if applyShortEdit() { return }

        // Replace only the bottom row. Any edit to the preview retires this choice.
        let back = UIButton(type: .system)
        back.configuration = Self.glass()
        back.configuration?.image = UIImage(systemName: "chevron.left")
        back.accessibilityLabel = "Back to editing"
        back.accessibilityIdentifier = "workspaceBack"
        back.addAction(UIAction { [weak self] _ in
            self?.dismissApply()
            UIAccessibility.post(notification: .layoutChanged, argument: self?.commit)
        }, for: .touchUpInside)
        let actions = UIStackView(arrangedSubviews: [back])
        let (replace, append) = TranslationButton.editActions(canReplace: source.canReplace) { [weak self, weak actions] action in
            guard let self, let actions, let applyRow, actions.isDescendant(of: applyRow),
                  valid, idle, pending, action == .append || source.canReplace else { return }
            dismissApply()
            applyField?(draft, source, action)
        }
        actions.addArrangedSubview(append)
        actions.addArrangedSubview(replace)
        actions.spacing = 8
        actions.semanticContentAttribute = .forceLeftToRight
        back.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let equal = append.widthAnchor.constraint(equalTo: replace.widthAnchor)
        equal.priority = .defaultHigh - 1
        equal.isActive = true
        append.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
        replace.widthAnchor.constraint(greaterThanOrEqualTo: append.widthAnchor, multiplier: 0.68).isActive = true
        let row = KeyboardPanelLayout.actionRow(actions, maximum: 480)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: controls.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: controls.trailingAnchor),
            row.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            row.heightAnchor.constraint(equalToConstant: 48)
        ])
        applyRow = row
        controls.isHidden = true
        UIAccessibility.post(notification: .layoutChanged, argument: append)
    }

    private func dismissApply() {
        applyRow?.removeFromSuperview()
        applyRow = nil
        controls.isHidden = listening
    }

    private func recordOffline() {
        let recognizer = LocalDictation(capture: capture)
        local = recognizer
        mode = "dictate"
        phrase = UUID()
        meter.image = waveform.image(phrase: phrase, rms: 0)
        recognizer.onMeterChange = { [weak self, weak recognizer] in
            guard let self, let recognizer, valid else { return }
            meter.image = waveform.image(phrase: phrase, rms: recognizer.meterRMS)
        }
        recognizer.onPreviewChange = { [weak self] in
            guard let self, valid else { return }
            updatePreview(liveText)
        }
        recognizer.onFailure = { [weak self] message, _ in self?.abort(message) }
        recognizer.onText = { [weak self] _, text in
            guard let self, valid else { return }
            local?.tearDown()
            local = nil
            mode = nil
            let result = joined(text)
            guard previewLimit.count(result) != nil else { render(previewLimit.message); return }
            updateDraft(result)
            render()
        }
        recognizer.onChange = { [weak self, weak recognizer] in
            if recognizer?.phase == .recording {
                self?.status.setMyanmarAwareText("နားထောင်နေသည်…")
                self?.mic.accessibilityLabel = "Stop recording"
            } else if recognizer?.phase == .transcribing {
                self?.status.setMyanmarAwareText("စာပြောင်းနေသည်…")
                self?.mic.isEnabled = false
            }
        }
        render("မိုက်ခရိုဖုန်း ဖွင့်နေသည်…")
        mic.accessibilityLabel = "Cancel recording"
        recognizer.start(in: self, phrase: phrase)
    }

    private func joined(_ text: String) -> String { draft.isEmpty ? text : draft + " " + text }

    private func rememberDraft() {
        history.append(Snapshot(draft: draft, source: source, pasted: pasted, transcript: transcript,
                                input: input, target: translation?.language ?? target, translation: translation))
        if history.count > 10 { history.removeFirst() }
    }

    private func updateDraft(_ text: String, raw: String? = nil, preserveLanguage: Bool = false) {
        if !draft.utf8.elementsEqual(text.utf8) { rememberDraft() }
        if let raw { transcript = raw }
        draft = text
        if preserveLanguage, let language = translation?.language {
            target = input
            input = language
            translation = nil
            limitTarget()
        } else { detectDirection() }
    }

    @objc private func keepListening() { record("continuous") }
    @objc private func dictate() { record("dictate") }
    @objc private func instruct() { record("instruction") }
    private func record(_ kind: String, shortcut: Bool = false) {
        guard microphone else { return }
        if let local {
            if local.phase == .starting { abort(nil) }
            else { local.finish() }
            return
        }
        if mode == kind { finish(); return }
        guard idle, !inspecting, valid else { render("Text changed. Reopen Language Tools."); return }
        guard online else { if kind == "dictate" { recordOffline() }; return }
        if kind == "instruction" && draft.unicodeScalars.count > ProConnection.maximumScalars { render("Pro accepts up to 10,000 characters."); return }
        totalBytes = 0
        levels = SpeechLevels()
        previewingInstruction = kind == "instruction"
        mode = kind
        phrase = UUID()
        instructionShortcut = shortcut ? phrase : nil
        pcm = Data()
        spoken = 0
        silence = 0
        meter.image = waveform.image(phrase: phrase, level: 0)
        render("ခဏစောင့်ပါ...")
        let recording = phrase
        capture.onStarted = { [weak self] _ in
            guard self?.phrase == recording else { return }
            self?.status.setMyanmarAwareText("နားထောင်နေပါသည်…")
        }
        capture.onInterrupted = { [weak self] _ in guard self?.phrase == recording else { return }; self?.finish("Recording interrupted.") }
        capture.onFailed = { [weak self] _ in guard self?.phrase == recording else { return }; self?.finish("Check microphone permission in Settings.") }
        let clipBytes = (kind == "continuous" ? 30 : ProConnection.phraseSeconds) * 32_000
        capture.onAudio = { [weak self] buffer, rms in
            guard let self, phrase == recording, mode == kind else { return }
            guard valid else { finish("Recording cancelled."); return }
            meter.image = waveform.image(phrase: phrase, rms: rms)
            var rest = buffer[...]
            while !rest.isEmpty && mode == kind {
                let part = rest.prefix(clipBytes - pcm.count)
                pcm.append(part)
                rest = rest.dropFirst(part.count)
                totalBytes += part.count
                if levels.detectsSpeech(rms, seconds: Double(part.count) / 32000) {
                    spoken += part.count
                    silence = 0
                } else {
                    silence += part.count
                }
                let endSilenceBytes = Int(LocalDictation.endSilence * 32_000)
                if kind == "continuous" {
                    // Prefer a 300 ms pause in the final six seconds to a forced cut.
                    let pause = pcm.count >= 24 * 32000 ? 9600 : endSilenceBytes
                    if pcm.count == clipBytes || (spoken >= 3840 && silence >= pause) {
                        enqueueSegment()
                    } else if spoken == 0 && pcm.count > 16000 {
                        pcm = Data(pcm.suffix(6400))
                    }
                } else if pcm.count == clipBytes || (spoken >= 3840 && silence >= endSilenceBytes) {
                    finish()
                } else if pcm.count >= 192000 && spoken < 3840 {
                    finish(SpeechProblem.insufficientSpeech.message)
                }
            }
            if mode != nil { updateTimer() }
        }
        startProPreview()
        capture.start(in: self)
    }

    // Keep speculative text separate from the editable source, including
    // when one or more earlier continuous clips still await their replies.
    private var liveText: String {
        // Reflow and follow the newest words in either mode, including when
        // dictating after a pasted draft that already fills the viewport.
        if let local { return local.previewText.isEmpty ? "" : joined(local.previewText) }
        let words = (pendingPreviews + [partial]).filter { !$0.isEmpty }.joined(separator: " ")
        guard !words.isEmpty else { return "" }
        if previewingInstruction { return draft.isEmpty ? words : draft + "\n\n" + words }
        return joined(words)
    }

    private func startProPreview() {
        lastPreviewSpeech = 0
        livePreview.start(snapshot: { [weak self] in
            guard let self, valid, mode != nil, spoken >= 3840, spoken > lastPreviewSpeech,
                  pcm.count >= 14400 else { return nil }
            lastPreviewSpeech = spoken
            previewModelUsed = true
            return pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
        }, transcribe: transcribePreview) { [weak self] text in
            guard let self, valid, mode != nil, partial != text else { return }
            partial = text
            updatePreview(liveText)
            showStatus(status.text)
        }
    }

    private func stopProPreview() {
        livePreview.stop()
        if previewModelUsed { Task { await Transcriber.shared.unload() } }
        previewModelUsed = false
        lastPreviewSpeech = 0
    }

    private func resetProPreview() {
        stopProPreview()
        previewingInstruction = false
        partial = ""
        pendingPreviews.removeAll()
    }

    private func updateTimer() {
        let seconds = totalBytes / 32000
        status.text = String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func abort(_ message: String?, retryStyle: String? = nil) {
        translatingOnline = false
        mode = nil
        phrase = UUID()
        local?.tearDown()
        local = nil
        capture.detach()
        job?.cancel()
        job = nil
        resetProPreview()
        sending = nil
        queue.removeAll()
        pcm.removeAll()
        render(message, retryStyle: retryStyle)
    }

    // Stop recording and recover the failed clip, queued clips and any
    // speech still in progress. Keep already confirmed text and one Undo step.
    private func recoverSpeech(_ failure: String) {
        guard valid, let sending else { abort(failure); return }
        var clips = [sending] + queue
        if spoken >= 3840 && !pcm.isEmpty { clips.append(pcm) }
        mode = nil
        phrase = UUID()
        capture.detach()
        stopProPreview()
        self.sending = nil
        queue.removeAll()
        pcm = Data()
        job?.cancel()
        job = Task { [weak self, transcribePreview] in
            var recovered = [String]()
            var missing = false
            for clip in clips {
                guard !Task.isCancelled else { return }
                let samples = clip.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
                if let words = await DictationPreview.complete(samples, transcribe: transcribePreview) {
                    recovered.append(words)
                } else { missing = true }
            }
            guard let self, !Task.isCancelled else { return }
            guard valid, !recovered.isEmpty else { abort(failure); return }
            let words = recovered.joined(separator: " ")
            let result = joined(words)
            guard previewLimit.count(result) != nil else { abort(previewLimit.message); return }
            job = nil
            resetProPreview()
            updateDraft(result, raw: words)
            render(missing ? "Offline · စာအချို့သာ ရရှိပါသည်။" : "Offline")
            if !missing {
                let revision = menuRevision
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    guard let self, !retired, menuRevision == revision else { return }
                    showStatus(nil)
                }
            }
        }
        render("Offline…")
    }

    // A single writer preserves utterance order. Bound memory during network stalls.
    private func enqueueSegment() {
        if spoken >= 3840 {
            guard queue.count < 3 else { recoverSpeech("အင်တာနက် နှေးနေပါသည်။ ခဏနေမှ ပြန်ကြိုးစားပါ။"); return }
            queue.append(pcm)
            pendingPreviews.append(partial)
            partial = ""
        }
        pcm = Data()
        spoken = 0
        silence = 0
        if mode != nil { startProPreview() }
        drain()
    }

    private func drain() {
        guard job == nil else { return }
        if !queue.isEmpty {
            guard valid else { abort("Text changed. Reopen Language Tools."); return }
            run("dictate", audio: queue.removeFirst())
        } else if mode != nil {
            render("နားထောင်နေပါသည်…")
            updateTimer()
        } else {
            render()
        }
    }

    private func finish(_ error: String? = nil) {
        guard let kind = mode else { return }
        guard valid, error == nil else { abort(error ?? "Recording cancelled."); return }
        let shortcut = instructionShortcut == phrase
        mode = nil
        phrase = UUID()
        capture.detach()
        stopProPreview()
        if kind == "continuous" {
            enqueueSegment()
            if job != nil { render("ခဏစောင့်ပါ...") }
            return
        }
        let audio = pcm
        pcm = Data()
        guard spoken >= 3840 else { abort(SpeechProblem.insufficientSpeech.message); return }
        pendingPreviews.append(partial)
        partial = ""
        run(kind, audio: audio, shortcut: shortcut)
    }

    private func run(_ op: String, audio: Data? = nil, style: String? = nil, shortcut: Bool = false) {
        guard online, stage == nil else { return }
        guard valid, job == nil, (mode == nil || mode == "continuous"), !inspecting else { render("Text changed. Reopen Language Tools."); return }
        let destination = op == "style" ? Self.proTargets.first(where: { $0.value == style })?.key : nil
        let requestText = destination == nil ? draft : translationText
        guard op == "dictate" || requestText.unicodeScalars.count <= ProConnection.maximumScalars else { render("Pro accepts up to 10,000 characters."); return }
        let tool: WritingTool = style == Self.quickReply ? .reply : destination == nil ? .refine : .translate
        // Keep the deployed service's operation name for Voice Instruction.
        let request = ProRequest(op: op == "instruction" ? "intent" : op, audio: audio.map(SpeechLevels.recognitionPCM), draft: op == "dictate" ? nil : requestText,
                                 style: style == Self.quickReply ? replyRelationship.style : style,
                                 preference: op == "style" ? writingPreference(tool) : nil,
                                 cloud: audio != nil ? true : nil)
        translatingOnline = destination != nil
        let refining = op == "instruction" || (op == "style" && !translatingOnline)
        let send = process
        sending = op == "dictate" ? audio : nil
        job = Task { [weak self] in
            do {
                guard !Task.isCancelled else { return }
                guard self?.valid == true else { self?.abort("Text changed. Reopen Language Tools."); return }
                let reply = try await send(request)
                guard let self, !Task.isCancelled else { return }
                job = nil
                translatingOnline = false
                // An editor can change without notifying the keyboard. Keep the
                // previous preview, transcript and Undo history in that case.
                guard valid else { abort("Text changed. Reopen Language Tools."); return }
                sending = nil
                if audio != nil {
                    if !pendingPreviews.isEmpty { pendingPreviews.removeFirst() }
                    previewingInstruction = false
                }
                if style == Self.quickReply {
                    guard let values = reply.replies, values.count == 3, Set(values).count == 3,
                          values.allSatisfy({ $0.unicodeScalars.count <= 500 && !$0.utf8.contains(0) &&
                              $0.contains(where: { !$0.isWhitespace }) }) else {
                        abort("ခဏနေမှ ပြန်ကြိုးစားပါ။")
                        return
                    }
                    showReplies(values, shortcut: shortcut)
                    return
                }
                guard let text = reply.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    let heardInstruction = op == "instruction" && reply.raw?.contains(where: { !$0.isWhitespace }) == true
                    if reply.raw?.isEmpty == true && (mode == "continuous" || !queue.isEmpty) { drain() }
                    else if audio == nil || heardInstruction { abort("ခဏနေမှ ပြန်ကြိုးစားပါ။") }
                    else { abort(SpeechProblem.noTranscript.message) }
                    return
                }
                let result = op == "dictate" ? joined(text) : text
                // A dictation request sends audio alone. Limit each reply, then
                // count the combined local draft in the same units as Paste.
                guard text.unicodeScalars.count <= ProConnection.maximumScalars, previewLimit.count(result) != nil else {
                    abort(previewLimit.message)
                    return
                }
                if let destination {
                    acceptTranslation(result, language: destination)
                    return
                }
                if refining && result == draft {
                    if let raw = reply.raw { transcript = raw }
                    render("စာအပြောင်းအလဲ မရှိပါ။")
                    return
                }
                updateDraft(result, raw: reply.raw, preserveLanguage: op != "dictate" && translation != nil)
                if shortcut && applyShortEdit() { return }
                drain()
            } catch {
                guard let self, !Task.isCancelled else { return }
                if error as? ProConnection.Failure == .enrollment { endPro(); return }
                if op == "dictate", valid, ProConnection.permitsSpeechRecovery(error) {
                    recoverSpeech(ProConnection.keyboardMessage(error))
                    return
                }
                // Spoken instructions must never become dictated text.
                let message = destination != nil && error is URLError
                    ? "အင်တာနက် စစ်ပါ။ Offline ပြောင်းရန် Pro Mode ကို တို့ပါ။"
                    : ProConnection.keyboardMessage(error)
                abort(message, retryStyle: ProConnection.permitsRetry(error) && valid ? style : nil)
            }
        }
        render(style == Self.quickReply ? "ပြန်စာရေးနေသည်…" : translatingOnline ? "ဘာသာပြန်နေသည်…" : refining ? "စာပြင်နေသည်…" : "ခဏစောင့်ပါ...")
    }
}

extension WorkspacePanel {
    private static let proTargets: [TranslationTarget: String] = {
        var names: [TranslationTarget: String] = [
            .english: "English", .thai: "Thai", .japanese: "Japanese", .korean: "Korean",
            CopiedTextLanguage.burmese: "မြန်မာ"
        ]
        for language in CopiedTextLanguage.proMore {
            names[language] = language.name
        }
        return names
    }()

    private func detectDirection() {
        translation = nil
        let preferred = TranslationTarget.preferred(online: online)
        input = CopiedTextLanguage.detect(draft, hint: preferred) ?? CopiedTextLanguage.burmese
        target = input == CopiedTextLanguage.burmese
            ? (online && Self.proTargets[preferred] == nil ? .english : preferred)
            : CopiedTextLanguage.burmese
    }

    /// A target chosen in one mode, or restored by Undo, may not exist in the other.
    private func limitTarget() {
        let unsupported = online ? Self.proTargets[target] == nil : target == input || target == .urdu
        if unsupported { target = input == CopiedTextLanguage.burmese ? .english : CopiedTextLanguage.burmese }
    }

    private func updateLanguages() {
        let my = CopiedTextLanguage.burmese
        let name: (TranslationTarget) -> String = { $0 == my ? "မြန်မာ" : $0.name }
        let title = name(target)
        switch target.rawValue {
        case "zh-Hans": languageTitle.text = "ZH 简"
        case "zh-Hant": languageTitle.text = "ZH 繁"
        default: languageTitle.text = target.rawValue.prefix { $0 != "-" && $0 != "_" }.uppercased()
        }
        languages.accessibilityValue = "\(name(input)) to \(title)"
        translate.accessibilityLabel = translating ? "Stop translation" : "Translate to \(title)" + (online ? " online" : "")
        guard languages.isEnabled else { languages.menu = nil; return }
        let main = CopiedTextLanguage.main
        let more = online ? CopiedTextLanguage.proMore : CopiedTextLanguage.additionalLanguages(in: catalog)
        func items(source: Bool) -> [UIMenuElement] {
            func option(_ value: TranslationTarget) -> UIAction {
                let selected = value == (source ? input : target)
                let supported = (online && Self.proTargets[value] != nil) || value == my
                    || catalog.primary.contains(value) || catalog.more.contains(value)
                let disabled = !supported || (!source && !online && value == input)
                let code = (source ? "source." : "language.") + value.rawValue
                let action = UIAction(title: name(value), identifier: .init(code),
                                      attributes: disabled ? .disabled : [], state: selected ? .on : .off) { [weak self, menuRevision] _ in
                    guard let self, self.menuRevision == menuRevision, valid, idle, !inspecting,
                          !draft.isEmpty, !disabled else { return }
                    if source {
                        input = value
                        if target == value { target = value == my ? .english : my }
                    } else {
                        target = value
                    }
                    render()
                    if !source { translateDraft() }
                }
                action.accessibilityIdentifier = code
                return action
            }
            var elements: [UIMenuElement] = main.map(option)
            if !more.isEmpty {
                elements.append(UIMenu(title: "More Languages", children: more.map(option)))
            }
            return elements
        }
        var entries = items(source: false)
        if !online {
            let from = UIMenu(title: "From " + name(input), children: items(source: true))
            entries.append(UIMenu(options: .displayInline, children: [from]))
        }
        languages.menu = UIMenu(children: entries)
    }

    // Keep the heading and exit visible above a scrollable keyboard page.
    private func pasteLayout(_ heading: String) -> (UIView, UILabel, UIScrollView) {
        let page = UIView()
        page.accessibilityViewIsModal = true
        let back = UIButton(type: .system)
        TranslationButton.installHeaderButton(back, image: "xmark", in: page, leading: true)
        back.accessibilityLabel = "Close"
        back.accessibilityIdentifier = "shortcutClose"
        back.addAction(UIAction { [weak self, weak page] _ in
            guard let self, let page, choicePage === page else { return }
            dismiss()
        }, for: .touchUpInside)
        let title = UILabel()
        title.text = heading
        title.font = .preferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        title.adjustsFontSizeToFitWidth = true
        title.textAlignment = .center
        title.accessibilityTraits = .header
        title.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(title)
        let scroll = UIScrollView()
        scroll.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26, *) {
            scroll.topEdgeEffect.isHidden = true
            scroll.bottomEdgeEffect.isHidden = true
        }
        scroll.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(scroll)
        let content = scroll.contentLayoutGuide
        let fit = content.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        fit.priority = .fittingSizeLevel
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 6),
            title.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: back.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: page.bottomAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor), fit
        ])
        return (page, title, scroll)
    }

    // The deployed service still uses this style name.
    private static let quickReply = "Quick Reply"

    @objc private func editVisibleText() {
        guard let editPreview, valid, idle, !inspecting, !editingPreview, choicePage == nil else { return }
        // A Pro draft can still be visible after switching to Offline.
        guard acceptsEdit(draft) else { render(previewLimit.message); return }
        pasteRequest.cancel()
        dismissApply()
        editingPreview = true
        editPreview(draft)
    }

    func showDraftLimit() { render("Saved Text allows up to 4,096 characters.") }

    func acceptsEdit(_ value: String) -> Bool {
        value.isEmpty || previewLimit.count(value) != nil
    }

    func resumeEditing(_ value: String?) {
        editingPreview = false
        guard valid else { dismiss(); return }
        if let value, !value.utf8.elementsEqual(draft.utf8) {
            updateDraft(value, preserveLanguage: true)
            pasted = source == nil && !value.isEmpty
        }
        render()
    }

    private func draftTools() -> UIMenu {
        func item(_ title: String, _ id: String, _ icon: String, _ attributes: UIMenuElement.Attributes = [],
                  action: @escaping (WorkspacePanel) -> Void) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: icon), identifier: .init(id),
                     attributes: attributes) { [weak self, menuRevision] _ in
                guard let self, self.menuRevision == menuRevision, valid, idle, !inspecting,
                      !attributes.contains(.disabled) else { return }
                action(self)
            }
        }
        var groups: [UIMenu] = []
        if editPreview != nil {
            groups.append(UIMenu(options: .displayInline, children: [
                item("Edit preview", "workspaceEdit", "keyboard") { $0.editVisibleText() }
            ]))
        }
        if online && draft.contains(where: { !$0.isWhitespace }) {
            groups.append(UIMenu(options: .displayInline, children: [
                item(ToolbarAction.suggestReplies.details.title, "quickReply", "arrowshape.turn.up.left") { $0.run("style", style: Self.quickReply) }
            ]))
        }
        var recovery: [UIAction] = []
        if online && !transcript.isEmpty {
            recovery.append(item("View Transcript", "workspaceTranscript", "text.quote") { $0.inspect(true) })
        }
        if captured != nil {
            recovery.append(item("Restore Original Draft", "workspaceRestore", "clock.arrow.circlepath",
                                 canRestore ? [] : .disabled) { $0.restoreDraft() })
        }
        if !recovery.isEmpty { groups.append(UIMenu(options: .displayInline, children: recovery)) }
        groups.append(UIMenu(options: .displayInline, children: [
            item("Clear Preview", "proClear", "trash", draft.isEmpty ? [.destructive, .disabled] : .destructive) {
                $0.setSource("", field: nil)
            }
        ]))
        return UIMenu(children: groups)
    }

    private func showPaste(_ opening: Opening, notice: String? = nil) {
        let heading: String, instruction: String, action: String
        switch opening {
        case .readAloud:
            (heading, instruction, action) = ("Read Aloud", "Paste the text you want to hear.", "Paste & Listen")
        case .suggestReplies:
            (heading, instruction, action) = (ToolbarAction.suggestReplies.details.title,
                "Paste a message to get three reply suggestions online.", "Paste & Suggest")
        case .preview, .instruction, .translate, .refine: return
        }
        let (page, title, scroll) = pasteLayout(heading)
        let hint = UILabel()
        hint.text = notice ?? instruction
        hint.numberOfLines = 0
        hint.textAlignment = .center
        hint.textColor = .secondaryLabel
        hint.font = .preferredFont(forTextStyle: .body)
        hint.adjustsFontForContentSizeCategory = true
        hint.lineBreakStrategy = .standard
        var style = Self.glass(prominent: true)
        style.title = action
        style.titleLineBreakMode = .byWordWrapping
        style.image = UIImage(systemName: "doc.on.clipboard")
        style.preferredSymbolConfigurationForImage = .init(pointSize: 16, weight: .medium)
        style.imagePadding = 7
        style.contentInsets = .init(top: 8, leading: 18, bottom: 8, trailing: 18)
        let paste = UIButton(configuration: style)
        paste.accessibilityIdentifier = opening == .suggestReplies ? "pasteAndSuggest" : "shortcutPaste"
        paste.addAction(UIAction { [weak self, weak page] _ in
            guard let self, let page, choicePage === page, valid, fullAccess, idle else { return }
            loadPaste(shortcutPasteItems(), opening: opening)
        }, for: .touchUpInside)

        // Keep Close and the title fixed. Center the hint in the space above the
        // action, letting the body scroll when the keyboard is short or text grows.
        let above = UIView(), below = UIView()
        let stack = UIStackView(arrangedSubviews: [above, hint, below, paste])
        stack.axis = .vertical
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            above.heightAnchor.constraint(equalTo: below.heightAnchor),
            above.heightAnchor.constraint(greaterThanOrEqualToConstant: 12),
            hint.widthAnchor.constraint(lessThanOrEqualToConstant: 310),
            paste.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        presentChoices(page)
        UIAccessibility.post(notification: .screenChanged, argument: notice == nil ? title : hint)
    }

    private func showReplies(_ values: [String], shortcut: Bool) {
        render()
        let picker = ReplyPicker(values, relationship: replyRelationship, shortcut: shortcut)
        picker.updateFonts(traitCollection)
        presentChoices(picker)
        picker.choose = { [weak self, weak picker] choice in
            guard let self, let picker, choicePage === picker, idle, valid, online else { return }
            hideChoices()
            switch choice {
            case .back: shortcut ? dismiss() : render()
            case .regenerate: run("style", style: Self.quickReply, shortcut: shortcut)
            case .relationship(let value):
                replyRelationship = value
                run("style", style: Self.quickReply, shortcut: shortcut)
            case .reply(let text):
                updateDraft(text, preserveLanguage: translation != nil)
                if shortcut {
                    if pasted && canInsert, let insertText { insertText(text); return }
                    if applyShortEdit() { return }
                }
                render()
            }
        }
        UIAccessibility.post(notification: .screenChanged, argument: picker.recipient)
    }

    @objc private func openStyles() {
        guard valid, idle, online, !draft.isEmpty, !inspecting else { return }
        showStyles()
    }

    private func hideChoices() {
        guard let picker = choicePage else { return }
        picker.removeFromSuperview()
        choicePage = nil
        workspaceViews.forEach { $0.alpha = 1 }
        UIAccessibility.post(notification: .screenChanged, argument: picker is RefinePicker ? refine : more)
    }

    private func presentChoices(_ picker: UIView) {
        pasteRequest.cancel()
        menuRevision = UUID()
        choicePage = picker
        // Keep the scroll view directly in the panel so draft measurements and
        // the live transcription viewport use the current layout pass.
        dismissApply()
        workspaceViews.forEach { $0.alpha = 0 }
        picker.frame = bounds
        picker.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(picker)
    }

    private func showStyles(shortcut: Bool = false) {
        guard choicePage == nil else { return }
        let picker = RefinePicker(shortcut: shortcut)
        presentChoices(picker)
        picker.choose = { [weak self, weak picker] style in
            guard let self, let picker, choicePage === picker, !retired else { return }
            if style == nil && shortcut { dismiss(); return }
            hideChoices()
            if loadingDraft {
                pendingStyle = style
                return
            }
            guard valid, online, idle, !inspecting else { return }
            render()
            if let style { run("style", style: style, shortcut: shortcut) }
        }
        UIAccessibility.post(notification: .screenChanged, argument: picker.heading)
    }

    @objc private func translateDraft() {
        if translating {
            if translatingOnline { abort(nil) } else { goBack() }
            return
        }
        guard idle, valid, !inspecting, !draft.isEmpty else { return }
        if online {
            guard let style = Self.proTargets[target], translationText.unicodeScalars.count <= ProConnection.maximumScalars else {
                render("Pro accepts up to 10,000 characters.")
                return
            }
            run("style", style: style)
            return
        }
        guard !TranslationDraft.oversized(translationText) else { render(ReadingLimit.draft.message); return }
        let current = stageGuard()
        let player = ReadAloud(host: self)
        voice = player
        let ui = WorkspaceTranslationUI(target: target,
            back: { [weak self] in if current() { self?.goBack() } },
            asking: { [weak self] asking in
                guard let self, current(), translationPrompt != asking else { return }
                translationPrompt = asking
                translationFooterBottom?.constant = asking ? controlsHeight : 0
                controls.isHidden = asking
                deadline = Date().addingTimeInterval(Self.idleInterval)
                UIAccessibility.post(notification: .layoutChanged, argument: asking ? stage?.view : translate)
            },
            complete: { [weak self] text, language in
                guard let self, current() else { return }
                clearStage()
                acceptTranslation(text, language: language)
            })
        presentStage(WorkspaceTranslation(text: translationText, from: input, ui: ui, voice: player,
            fullAccess: fullAccess, current: current, prepare: prepareSpeech))
    }

    private func acceptTranslation(_ text: String, language: TranslationTarget) {
        guard valid else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            render("Translation unavailable.")
            return
        }
        rememberDraft()
        let previous = input
        if online && previous == CopiedTextLanguage.burmese && language != previous {
            UserDefaults.standard.set(language.rawValue, forKey: TranslationTarget.lastUsedKey)
        }
        translation = TranslationPreview(original: translationText, language: language)
        draft = text
        target = language
        render()
        UIAccessibility.post(notification: .screenChanged, argument: preview)
    }

    @objc private func listen() {
        if listening { directPlayback ? dismiss() : goBack() }
        else { read(inspecting ? transcript : draft, language: playbackLanguage, autoplay: true) }
    }

    private func read(_ text: String, language: TranslationTarget?, autoplay: Bool, shortcut: Bool = false) {
        guard valid, stage == nil, mode == nil, job == nil, !text.isEmpty else { return }
        let player = ReadAloud(host: self)
        if let language {
            if language == .english {
                player.language = SystemReading.voice("en-US")?.language ?? SystemReading.voice("en")?.language ?? "my"
            } else { player.language = language.rawValue }
        }
        voice = player
        let limit: ReadingLimit = online ? .pro : (pasted || pending || language != nil ? .keyboard : .draft)
        let current = stageGuard()
        let row = SpeechControls(text: text, voice: player, current: current, prepare: prepareSpeech,
                                 limit: limit, writable: fullAccess, shortcut: shortcut,
                                 back: { [weak self] in if current() { self?.goBack() } },
                                 notice: { [weak self] message in if current() { self?.showStatus(message) } })
        listening = true
        directPlayback = shortcut
        presentStage(row)
        if autoplay { player.start(text, limit: limit, target: language?.rawValue, current: current, prepare: prepareSpeech) }
    }

    private func stageGuard() -> () -> Bool {
        let id = UUID()
        stageID = id
        return { [weak self] in
            guard let self else { return false }
            return stageID == id && valid
        }
    }

    private func presentStage<Content: View>(_ content: Content) {
        let controller = UIHostingController(rootView: content)
        stage = controller
        parentController?.addChild(controller)
        if #available(iOS 16.4, *) { controller.safeAreaRegions = [] }
        controller.view.backgroundColor = .clear
        render()
        let row: UIView = controller.view
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        if listening {
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: controls.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: controls.trailingAnchor),
                row.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
                row.heightAnchor.constraint(equalToConstant: 48)
            ])
        } else {
            // Reserve one status line below the scrollable draft. A setup
            // question can extend down over the controls without moving them.
            full.constant = -44
            let bottom = row.bottomAnchor.constraint(equalTo: controls.topAnchor)
            translationFooterBottom = bottom
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: controls.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: controls.trailingAnchor),
                row.topAnchor.constraint(equalTo: scroll.bottomAnchor),
                bottom
            ])
        }
        controller.didMove(toParent: parentController)
        UIAccessibility.post(notification: .layoutChanged, argument: listening ? row : translate)
    }

    private func clearStage() {
        stageID = UUID()
        listening = false
        translationPrompt = false
        translationFooterBottom = nil
        full.constant = -8
        voice?.close()
        voice = nil
        stage?.willMove(toParent: nil)
        stage?.view.removeFromSuperview()
        stage?.removeFromParent()
        stage = nil
    }

    @objc private func goBack() {
        clearStage()
        render()
        UIAccessibility.post(notification: .screenChanged, argument: preview)
    }
}

// A temporary full-keyboard picker keeps the draft and its scroll position intact.
private final class RefinePicker: UIView, UIScrollViewDelegate {
    let heading = UILabel()
    var choose: ((String?) -> Void)?
    private let back = UIButton(type: .system)
    private let pager = UIScrollView()
    // Extend the page control's tap area upward through the noninteractive title.
    private final class PageControl: UIPageControl {
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            bounds.inset(by: UIEdgeInsets(top: -20, left: 0, bottom: 0, right: 0)).contains(point)
        }
    }
    private let dots = PageControl()
    private var pages: [(view: UIScrollView, buttons: [UIButton])] = []
    private var inlineIcons: Bool?

    init(shortcut: Bool) {
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        TranslationButton.configureHeaderButton(back, image: shortcut ? "xmark" : "chevron.backward")
        back.accessibilityIdentifier = "refineBack"
        back.accessibilityLabel = shortcut ? "Close" : "Back to Language Tools"
        back.addAction(UIAction { [weak self] _ in self?.choose?(nil) }, for: .touchUpInside)
        heading.text = "Refine"
        heading.textAlignment = .center
        heading.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 17, weight: .semibold), maximumPointSize: 20)
        heading.adjustsFontSizeToFitWidth = true
        heading.accessibilityTraits = .header
        dots.accessibilityIdentifier = "refinePages"
        dots.accessibilityLabel = "Style pages"
        dots.pageIndicatorTintColor = .tertiaryLabel
        dots.currentPageIndicatorTintColor = .label
        dots.addTarget(self, action: #selector(changePage), for: .valueChanged)
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.delegate = self
        [pager, back, heading, dots].forEach(addSubview)

        addPage([
            [("Proofread", "text.badge.checkmark"), ("Natural", "leaf"), ("Polite", "hands.clap")],
            [("Professional", "briefcase"), ("Casual", "bubble.left"), ("Friendly", "face.smiling")],
            [("Shorter", "text.alignleft"), ("Confident", "checkmark.seal"), ("Funny", "theatermasks")]
        ])
        addPage([
            [("Simpler", "textformat.size.smaller"), ("Longer", "text.justify"), ("Formal", "doc.text")],
            [("Playful", "sparkles"), ("Dramatic", "bolt"), ("Romantic", "heart")],
            [("Poetic", "pencil.line"), ("Sarcastic", "quote.bubble"), ("Add Emojis", "face.smiling.inverse")]
        ])
        dots.numberOfPages = pages.count
    }

    required init?(coder: NSCoder) { fatalError() }

    private func addPage(_ rows: [[(String, String)]]) {
        let page = UIScrollView()
        page.contentInsetAdjustmentBehavior = .never
        page.accessibilityElementsHidden = !pages.isEmpty
        var buttons = [UIButton]()
        for (name, icon) in rows.joined() {
            var config = UIButton.Configuration.plain()
            config.title = name
            config.image = UIImage(systemName: icon)
            config.baseForegroundColor = .systemBlue
            config.background.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.12) :
                    UIColor.white.withAlphaComponent(0.8)
            }
            config.cornerStyle = .fixed
            config.background.cornerRadius = 12
            config.contentInsets = .init(top: 0, leading: 3, bottom: 0, trailing: 3)
            config.titleTextAttributesTransformer = .init { incoming in
                var attributes = incoming
                attributes.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
                    for: .systemFont(ofSize: 14, weight: .medium), maximumPointSize: 17)
                attributes.foregroundColor = .label
                return attributes
            }
            let button = UIButton(configuration: config)
            button.addAction(UIAction { [weak self] _ in self?.choose?(name) }, for: .touchUpInside)
            button.accessibilityIdentifier = "refine." + name
            button.accessibilityLabel = name
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.7
            button.titleLabel?.numberOfLines = 1
            buttons.append(button)
            page.addSubview(button)
        }
        pager.addSubview(page)
        pages.append((page, buttons))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width, height = bounds.height
        let compact = height < 230
        let header: CGFloat = compact ? 52 : 60
        let inset: CGFloat = compact ? 8 : 12
        let gap: CGFloat = compact ? 5 : 7
        back.frame = CGRect(x: inset, y: (header - 44) / 2, width: 44, height: 44)
        heading.frame = CGRect(x: 64, y: header / 2 - 19, width: max(0, width - 128), height: 24)
        dots.frame = CGRect(x: width / 2 - 54, y: header / 2, width: 108, height: 24)
        let resized = pager.bounds.width != width
        pager.frame = CGRect(x: 0, y: header, width: width, height: max(0, height - header - gap))
        pager.contentSize = CGSize(width: width * CGFloat(pages.count), height: pager.bounds.height)
        if resized { pager.contentOffset.x = CGFloat(dots.currentPage) * width }

        // Short landscape keyboards fit two rows. Scroll vertically if needed to preserve tap targets.
        let short = width >= 490 && pager.bounds.height < 3 * 44 + 2 * gap
        let rows = short ? 2 : 3
        let columns = short ? 4 : 3
        let rowHeight = max(44, (pager.bounds.height - CGFloat(rows - 1) * gap) / CGFloat(rows))
        let inline = width >= (short ? 690 : 490)
        for (index, page) in pages.enumerated() {
            page.view.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: pager.bounds.height)
            page.view.contentSize = CGSize(width: width, height: CGFloat(rows) * (rowHeight + gap) - gap)
            for (i, button) in page.buttons.enumerated() {
                let row = min(i / columns, rows - 1)
                let col = i - row * columns
                let count = row == rows - 1 ? page.buttons.count - row * columns : columns
                let cellWidth = max(0, (width - 2 * inset - CGFloat(count - 1) * gap) / CGFloat(count))
                button.frame = CGRect(x: inset + CGFloat(col) * (cellWidth + gap), y: CGFloat(row) * (rowHeight + gap),
                                      width: cellWidth, height: rowHeight)
                if inlineIcons != inline {
                    var config = button.configuration
                    config?.imagePlacement = inline ? .leading : .top
                    config?.imagePadding = inline ? 8 : 3
                    config?.preferredSymbolConfigurationForImage = .init(pointSize: 16, weight: .medium)
                    button.configuration = config
                }
            }
        }
        inlineIcons = inline
    }

    @objc private func changePage() {
        pager.setContentOffset(CGPoint(x: CGFloat(dots.currentPage) * pager.bounds.width, y: 0),
                               animated: !UIAccessibility.isReduceMotionEnabled)
        updateAccessibility()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard pager.bounds.width > 0, pager.isDragging || pager.isDecelerating else { return }
        dots.currentPage = Int((pager.contentOffset.x / pager.bounds.width).rounded())
        updateAccessibility()
    }

    private func updateAccessibility() {
        for (index, page) in pages.enumerated() {
            page.view.accessibilityElementsHidden = index != dots.currentPage
        }
    }
}

private enum ReplyRelationship: String, CaseIterable {
    case auto = "Auto", friend = "Friend", partner = "Partner", family = "Family"
    case colleague = "Colleague", customer = "Customer"

    var style: String { self == .auto ? "Quick Reply" : "Quick Reply: " + rawValue }
}

private final class ReplyPicker: UIView {
    enum Choice { case back, regenerate, relationship(ReplyRelationship), reply(String) }
    var choose: ((Choice) -> Void)?
    let recipient = UIButton(configuration: WorkspacePanel.glass())
    private var labels = [(label: UILabel, center: NSLayoutConstraint)]()

    init(_ values: [String], relationship: ReplyRelationship, shortcut: Bool) {
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        let back = UIButton(type: .system), refresh = UIButton(type: .system)
        TranslationButton.configureHeaderButton(back, image: shortcut ? "xmark" : "chevron.backward")
        TranslationButton.configureHeaderButton(refresh, image: "arrow.clockwise")
        for control in [back, refresh] {
            control.translatesAutoresizingMaskIntoConstraints = false
            addSubview(control)
            NSLayoutConstraint.activate([
                control.topAnchor.constraint(equalTo: topAnchor, constant: 6),
                control.widthAnchor.constraint(equalToConstant: 44),
                control.heightAnchor.constraint(equalToConstant: 44)
            ])
        }
        back.accessibilityLabel = shortcut ? "Close" : "Back to Language Tools"
        back.accessibilityIdentifier = "replyBack"
        refresh.accessibilityIdentifier = "replyRefresh"
        refresh.accessibilityLabel = "Regenerate replies"
        back.addAction(UIAction { [weak self] _ in self?.choose?(.back) }, for: .touchUpInside)
        refresh.addAction(UIAction { [weak self] _ in self?.choose?(.regenerate) }, for: .touchUpInside)
        recipient.accessibilityIdentifier = "replyRelationship"
        recipient.accessibilityLabel = "Suggest Replies, replying to"
        recipient.accessibilityValue = relationship.rawValue
        recipient.accessibilityHint = "Choose a relationship to regenerate replies"
        recipient.showsMenuAsPrimaryAction = true
        recipient.menu = UIMenu(title: "Who are you replying to?", children: ReplyRelationship.allCases.map { option in
            UIAction(title: option.rawValue, state: option == relationship ? .on : .off) { [weak self] _ in
                if option != relationship { self?.choose?(.relationship(option)) }
            }
        })
        let person = UIImageView(image: UIImage(systemName: "person"))
        let arrow = UIImageView(image: UIImage(systemName: "chevron.down"))
        person.preferredSymbolConfiguration = .init(pointSize: 16, weight: .medium)
        arrow.preferredSymbolConfiguration = .init(pointSize: 11, weight: .semibold)
        let title = UILabel()
        title.text = relationship.rawValue
        title.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 16, weight: .medium), maximumPointSize: 22)
        title.adjustsFontForContentSizeCategory = true
        title.adjustsFontSizeToFitWidth = true
        person.setContentCompressionResistancePriority(.required, for: .horizontal)
        arrow.setContentCompressionResistancePriority(.required, for: .horizontal)
        arrow.tintColor = .secondaryLabel
        let caption = UIStackView(arrangedSubviews: [person, title, arrow])
        caption.isUserInteractionEnabled = false
        caption.alignment = .center
        caption.spacing = 7
        caption.tintColor = .label
        caption.translatesAutoresizingMaskIntoConstraints = false
        recipient.addSubview(caption)
        recipient.translatesAutoresizingMaskIntoConstraints = false
        addSubview(recipient)
        let scroll = UIScrollView()
        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = 8
        for view in [scroll, rows] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scroll)
        scroll.addSubview(rows)
        let content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            refresh.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            recipient.centerXAnchor.constraint(equalTo: centerXAnchor),
            recipient.leadingAnchor.constraint(greaterThanOrEqualTo: back.trailingAnchor, constant: 12),
            recipient.trailingAnchor.constraint(lessThanOrEqualTo: refresh.leadingAnchor, constant: -12),
            recipient.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            recipient.heightAnchor.constraint(equalTo: back.heightAnchor),
            caption.leadingAnchor.constraint(equalTo: recipient.leadingAnchor, constant: 16),
            caption.trailingAnchor.constraint(equalTo: recipient.trailingAnchor, constant: -16),
            caption.centerYAnchor.constraint(equalTo: recipient.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: back.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            scroll.centerXAnchor.constraint(equalTo: centerXAnchor),
            scroll.widthAnchor.constraint(equalTo: widthAnchor, constant: -24),
            rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            rows.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rows.topAnchor.constraint(equalTo: content.topAnchor),
            rows.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        var style = UIButton.Configuration.plain()
        style.cornerStyle = .fixed
        style.contentInsets = .zero
        style.background.cornerRadius = 12
        style.background.strokeWidth = 1
        style.background.strokeOutset = -0.5
        style.background.strokeColor = UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            return (dark ? UIColor.white : .black).withAlphaComponent(
                traits.accessibilityContrast == .high ? 0.5 : dark ? 0.22 : 0.10)
        }
        style.background.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .white.withAlphaComponent(0.16) : .white
        }
        for (index, text) in values.enumerated() {
            let button = UIButton(configuration: style)
            button.configurationUpdateHandler = { button in
                var current = style
                if button.isHighlighted { current.background.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.32) }
                button.configuration = current
            }
            button.accessibilityIdentifier = "reply.\(index)"
            button.accessibilityLabel = text
            button.accessibilityHint = "Choose this reply"
            button.addAction(UIAction { [weak self] _ in self?.choose?(.reply(text)) }, for: .touchUpInside)
            rows.addArrangedSubview(button)
            let label = UILabel()
            let glyph = UIImageView(image: UIImage(systemName: "arrowshape.turn.up.left.fill"))
            glyph.preferredSymbolConfiguration = .init(pointSize: 14, weight: .medium)
            glyph.tintColor = .systemBlue
            glyph.contentMode = .center
            glyph.isAccessibilityElement = false
            glyph.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(glyph)
            label.text = text
            label.numberOfLines = 0
            label.isAccessibilityElement = false
            label.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(label)
            let center = label.centerYAnchor.constraint(equalTo: button.centerYAnchor)
            labels.append((label, center))
            NSLayoutConstraint.activate([
                glyph.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -14),
                glyph.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                glyph.widthAnchor.constraint(equalToConstant: 18),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
                label.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 14),
                label.trailingAnchor.constraint(equalTo: glyph.leadingAnchor, constant: -10),
                center,
                label.topAnchor.constraint(greaterThanOrEqualTo: button.topAnchor, constant: 8),
                label.bottomAnchor.constraint(lessThanOrEqualTo: button.bottomAnchor, constant: -12)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateFonts(_ traits: UITraitCollection) {
        let font = UIFont.preferredFont(forTextStyle: .callout, compatibleWith: traits)
        for (label, center) in labels {
            label.font = font
            label.setMyanmarAwareText(label.text)
            // Myanmar fallback glyphs sit low in the expanded line box.
            center.constant = MyanmarTypography.containsMyanmar(label.text ?? "") ? -round(font.pointSize / 8) : 0
        }
    }
}
