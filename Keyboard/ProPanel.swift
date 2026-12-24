import UIKit

/// Own only this session's verified text at the original caret. Editing elsewhere
/// invalidates the session even if the user later returns to the same spot.
@MainActor final class ProEdit {
    private(set) var anchor: HostContext
    private(set) var applied = ""
    private(set) var stale = false
    private(set) var writing = false
    init(_ anchor: HostContext) { self.anchor = anchor }

    @discardableResult func observe(_ context: HostContext) -> Bool {
        if !writing && !matches(context) { stale = true }
        return !stale
    }

    func matches(_ context: HostContext) -> Bool {
        !stale && context.document != nil && context.document == anchor.document
            && context.selection?.isEmpty != false
            && (context.before ?? "").utf8.elementsEqual((anchor.before ?? "").utf8)
            && (context.after ?? "").utf8.elementsEqual((anchor.after ?? "").utf8)
    }

    func apply(_ text: String, in host: BurmeseEditHost) -> Bool {
        let before = host.context
        guard !writing, matches(before) else { return false }
        if applied.utf8.elementsEqual(text.utf8) { return true }
        writing = true
        defer { writing = false }
        let old = applied
        let left = before.before ?? ""
        // Hosts can expose only the tail of a long continuous session. Append
        // at the verified caret, but never delete text outside the visible range.
        let expected: String
        if text.utf8.starts(with: old.utf8) {
            let addition = String(decoding: text.utf8.dropFirst(old.utf8.count), as: UTF8.self)
            expected = left + addition
            host.insert(addition)
        } else {
            guard left.hasSuffix(old), left.utf8.suffix(old.utf8.count).elementsEqual(old.utf8)
            else { return false }
            expected = String(left.dropLast(old.count)) + text
            if text.isEmpty {
                guard VerifiedSuffixDeletion.remove(old, anchoredAt: before, in: host) else { stale = true; return false }
            } else {
                guard TextReplacementMatch(input: old, replacement: text).replace(at: before, in: host)
                else { stale = true; return false }
            }
        }
        let after = host.context
        guard after != before, after.matchesCaret(in: before, before: expected, after: before.after ?? "")
        else { stale = true; return false }
        anchor = after
        applied = text
        return true
    }
}

final class ProPanel: KeyboardToolPanel {
    // Both shapes follow the toolbar's microphone tint. Knock out the lettering
    // and a narrow gap so the badge stays distinct where it overlaps the mic.
    static let toolbarIcon = UIGraphicsImageRenderer(size: CGSize(width: 31, height: 27)).image { renderer in
        let mic = UIImage(systemName: "mic.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19))
        mic?.draw(in: CGRect(x: 1, y: 5, width: 15, height: 22))
        let badge = CGRect(x: 9, y: 1, width: 22, height: 12)
        let context = renderer.cgContext
        context.setBlendMode(.clear)
        UIBezierPath(roundedRect: badge.insetBy(dx: -1, dy: -1), cornerRadius: 7).fill(with: .clear, alpha: 1)
        context.setBlendMode(.normal)
        UIColor.black.setFill()
        UIBezierPath(roundedRect: badge, cornerRadius: 6).fill()
        let title = NSAttributedString(string: "Pro", attributes: [.font: UIFont.systemFont(ofSize: 9, weight: .bold)])
        let size = title.size()
        context.setBlendMode(.destinationOut)
        title.draw(at: CGPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))
    }.withRenderingMode(.alwaysTemplate)

    private var pasteAtEnd = [NSLayoutConstraint](), pasteAtStart = [NSLayoutConstraint]()
    private let pasteRequest = PreviewPaste()
    private let pasteButton: UIPasteControl = {
        let config = UIPasteControl.Configuration()
        config.displayMode = .iconOnly
        config.cornerStyle = .capsule
        config.baseForegroundColor = .white
        config.baseBackgroundColor = .systemBlue
        return UIPasteControl(configuration: config)
    }()
    private let preview = UILabel(), status = UILabel(), scroll = UIScrollView()
    private let refine = UIButton(type: .system), clear = UIButton(type: .system), copyButton = UIButton(type: .system)
    private let continuous = UIButton(type: .system)
    private var queue: [Data] = []
    private var totalBytes = 0
    private let mic = UIButton(type: .system), intent = UIButton(type: .system), commit = UIButton(type: .system)
    private let meter = UIImageView(), spinner = UIActivityIndicatorView(style: .medium)
    private let activity = UIStackView()
    private let retry = UIButton(type: .system)
    private var retryStyle: String?
    private var footerEdge: NSLayoutConstraint!, centered: NSLayoutConstraint!, below: NSLayoutConstraint!, full: NSLayoutConstraint!
    private let capture: DictationAudioCapture
    private var pcm = Data(), waveform = SpeechWaveform(style: .panel)
    private var spoken = 0, silence = 0
    private var phrase = UUID()
    private var mode: String?
    private var draft = "", inserted = "", history = [String]()
    private var source: TranslationField?
    private var transcript = "", inspecting = false, retired = false
    private var job: Task<Void, Never>?, feedback: Task<Void, Never>?
    private let current: () -> Bool
    private let hasDraft: Bool
    private var reading = false
    var onContext: ((HostContext) -> Bool)?
    var loadDraft: (() async -> TranslationField?)?
    var accept: ((String, TranslationField?) -> Bool)?
    var process: (ProRequest) async throws -> ProReply = { try await ProConnection.call($0) }

    init(current: @escaping () -> Bool, hasDraft: Bool = false, capture: DictationAudioCapture? = nil,
         close: @escaping () -> Void) {
        self.current = current
        self.hasDraft = hasDraft
        self.capture = capture ?? WebAudioCapture()
        super.init(title: "Pro Mode", closeLabel: "Close Pro Mode", close: close)
        accessibilityIdentifier = "proPanel"
        pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        pasteButton.target = self
        pasteButton.accessibilityIdentifier = "proPaste"
        pasteButton.accessibilityLabel = "Paste into Pro draft"
        pasteButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pasteButton)
        TranslationButton.installHeaderButton(clear, image: "trash", in: self, leading: false)
        clear.accessibilityLabel = "Clear"
        clear.accessibilityIdentifier = "proClear"
        clear.addTarget(self, action: #selector(resetDraft), for: .touchUpInside)
        copyButton.configuration = Self.glass()
        copyButton.configuration?.image = UIImage(systemName: "doc.on.doc")
        copyButton.configuration?.baseForegroundColor = .label
        copyButton.configuration?.preferredSymbolConfigurationForImage = .init(pointSize: 17, weight: .regular)
        copyButton.accessibilityIdentifier = "proCopy"
        copyButton.accessibilityLabel = "Copy"
        copyButton.addTarget(self, action: #selector(copyDraft), for: .touchUpInside)
        refine.accessibilityIdentifier = "proRefine"
        refine.showsMenuAsPrimaryAction = true
        refine.configuration = Self.glass()
        refine.configuration?.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        refine.configuration?.imagePlacement = .trailing
        refine.configuration?.imagePadding = 6
        refine.configuration?.baseForegroundColor = .label
        refine.configuration?.contentInsets = .init(top: 0, leading: 12, bottom: 0, trailing: 12)
        refine.titleLabel?.adjustsFontSizeToFitWidth = true
        refine.titleLabel?.minimumScaleFactor = 0.7
        refine.titleLabel?.numberOfLines = 1
        for button in [copyButton, refine] {
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
        }
        preview.numberOfLines = 0
        preview.textAlignment = .center
        preview.adjustsFontForContentSizeCategory = true
        preview.accessibilityIdentifier = "proPreview"
        scroll.addSubview(preview)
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
        retry.accessibilityLabel = "Retry edit"
        retry.accessibilityIdentifier = "proRetry"
        retry.addTarget(self, action: #selector(retryEdit), for: .touchUpInside)
        [meter, spinner, status, retry].forEach { activity.addArrangedSubview($0) }
        activity.alignment = .center
        activity.spacing = 10
        activity.axis = .horizontal
        spinner.hidesWhenStopped = true
        let bottom = UIStackView(arrangedSubviews: [continuous, mic, intent, commit])
        bottom.spacing = 18
        bottom.alignment = .center
        for (button, id, action) in [(continuous, "Continuous", #selector(keepListening)), (mic, "Dictate", #selector(dictate)), (intent, "Intent", #selector(instruct)),
                                      (commit, "Insert", #selector(insert))] {
            button.accessibilityIdentifier = "pro" + id
            button.addTarget(self, action: action, for: .touchUpInside)
            let width = button.widthAnchor.constraint(equalToConstant: 58)
            width.priority = .defaultHigh
            NSLayoutConstraint.activate([width, button.heightAnchor.constraint(equalToConstant: 58)])
        }
        for view in [scroll, activity, bottom] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        footerEdge = activity.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -10)
        below = activity.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 5)
        full = scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -10)
        centered = activity.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        let center = refine.centerXAnchor.constraint(equalTo: centerXAnchor)
        center.priority = .defaultHigh
        pasteAtEnd = [
            pasteButton.trailingAnchor.constraint(equalTo: clear.trailingAnchor),
            refine.leadingAnchor.constraint(greaterThanOrEqualTo: leading.trailingAnchor, constant: 5),
            refine.trailingAnchor.constraint(lessThanOrEqualTo: pasteButton.leadingAnchor, constant: -5)
        ]
        pasteAtStart = [
            pasteButton.leadingAnchor.constraint(equalTo: leading.trailingAnchor, constant: 6),
            refine.leadingAnchor.constraint(greaterThanOrEqualTo: pasteButton.trailingAnchor, constant: 5),
            refine.trailingAnchor.constraint(lessThanOrEqualTo: copyButton.leadingAnchor, constant: -5)
        ]
        NSLayoutConstraint.activate([
            pasteButton.centerYAnchor.constraint(equalTo: leading.centerYAnchor),
            pasteButton.widthAnchor.constraint(equalToConstant: 44),
            pasteButton.heightAnchor.constraint(equalToConstant: 44),
            copyButton.trailingAnchor.constraint(equalTo: clear.leadingAnchor, constant: -6),
            copyButton.centerYAnchor.constraint(equalTo: clear.centerYAnchor),
            copyButton.widthAnchor.constraint(equalToConstant: 44), copyButton.heightAnchor.constraint(equalToConstant: 44),
            refine.centerYAnchor.constraint(equalTo: leading.centerYAnchor), center,
            refine.heightAnchor.constraint(equalToConstant: 44),
            scroll.topAnchor.constraint(equalTo: leading.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
            activity.centerXAnchor.constraint(equalTo: centerXAnchor),
            activity.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor),
            bottom.centerXAnchor.constraint(equalTo: centerXAnchor),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])
        render()
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    private static func glass(prominent: Bool = false) -> UIButton.Configuration {
        var c: UIButton.Configuration
        if #available(iOS 26, *) { c = prominent ? .prominentGlass() : .glass() }
        else { c = prominent ? .filled() : .tinted() }
        c.cornerStyle = .capsule
        c.contentInsets = .zero
        return c
    }

    // A side profile with speech waves. Keep the symbol monochrome for tinted glass.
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

    func observe(_ context: HostContext) {
        guard !retired, !reading, onContext?(context) == false else { return }
        abort("Text changed. Reopen Pro Mode.")
    }

    func retire() {
        retired = true
        phrase = UUID()
        pasteRequest.cancel()
        mode = nil
        capture.detach()
        job?.cancel()
        job = nil
        feedback?.cancel()
        queue.removeAll()
        pcm.removeAll()
        history.removeAll()
        draft = ""
        inserted = ""
        transcript = ""
        source = nil
        preview.text = ""
    }

    private var valid: Bool { !retired && current() }
    private var idle: Bool { mode == nil && job == nil }
    private var pending: Bool { !draft.isEmpty && !draft.utf8.elementsEqual(inserted.utf8) }
    override func layoutSubviews() {
        super.layoutSubviews()
        // Measure the entire multiline label at the viewport width before centering
        // short replies. Long replies need enough scroll range for the last marks.
        let width = scroll.bounds.width - 8
        guard width > 0 else { return }
        let height = ceil(preview.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let extent = max(scroll.bounds.height, height + 12)
        preview.frame = CGRect(x: 4, y: floor((extent - height) / 2), width: width, height: height)
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: extent)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory,
           let content = preview.text, !retired {
            updatePreview(content)
        }
    }

    private func updatePreview(_ content: String) {
        setNeedsLayout()
        let hint = draft.isEmpty && !inspecting
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .systemFont(ofSize: hint ? 15 : 19), maximumPointSize: 30, compatibleWith: traitCollection)
        if preview.text != content { scroll.setContentOffset(.zero, animated: false) }
        preview.font = font
        preview.textColor = hint ? .secondaryLabel : .label
        // Only the display needs extra space for stacked marks. Copy and insertion stay plain.
        if TranslationTypography.containsMyanmar(content) {
            preview.attributedText = NSAttributedString(string: content, attributes: [
                .font: font, .foregroundColor: hint ? UIColor.secondaryLabel : UIColor.label,
                .paragraphStyle: TranslationTypography.paragraph(font, alignment: .center)
            ])
        } else {
            preview.attributedText = nil
            preview.text = content
        }
    }

    @objc private func retryEdit() {
        guard let retryStyle, idle, valid, !inspecting, !draft.isEmpty else { return }
        run("style", style: retryStyle)
    }

    private func render(_ message: String? = nil, retryStyle: String? = nil) {
        pasteRequest.cancel()
        self.retryStyle = retryStyle
        retry.isHidden = retryStyle == nil
        let empty = draft.isEmpty
        let canEdit = idle && !inspecting
        let options = !empty || hasDraft || !transcript.isEmpty || !history.isEmpty
        refine.isHidden = !options || !idle
        heading.isHidden = !refine.isHidden
        heading.text = "Pro Mode"
        refine.configuration?.title = inspecting ? "Transcript" : (empty ? "Pro Mode" : "Refine")
        refine.menu = menu()
        let showPasteOnly = empty && !inspecting
        NSLayoutConstraint.deactivate(showPasteOnly ? pasteAtStart : pasteAtEnd)
        NSLayoutConstraint.activate(showPasteOnly ? pasteAtEnd : pasteAtStart)
        copyButton.isHidden = showPasteOnly
        clear.isHidden = showPasteOnly
        pasteButton.isHidden = !canEdit
        copyButton.isEnabled = idle && (!empty || inspecting)
        clear.isEnabled = idle && (!empty || inspecting)
        clear.accessibilityLabel = inspecting ? "Back to draft" : "Clear"
        clear.configuration?.image = UIImage(systemName: inspecting ? "arrow.uturn.backward" : "trash")
        let hint = "မိုက်ကိုနှိပ်ပြီး ပြောပါ သို့မဟုတ် စာကူးထည့်ပါ။"
        let content = inspecting ? transcript : empty ? (message == nil ? hint : "") : draft
        updatePreview(content)
        status.text = message
        activity.isHidden = message == nil
        meter.isHidden = mode == nil
        if job == nil { spinner.stopAnimating() } else { spinner.startAnimating() }
        let footer = message != nil && !empty
        NSLayoutConstraint.deactivate([below, centered, full, footerEdge])
        NSLayoutConstraint.activate(footer ? [below, footerEdge] : [centered, full])
        for (button, key) in [(continuous, "continuous"), (mic, "dictate"), (intent, "intent")] {
            let recording = mode == key
            let primary = button === mic && mode == nil
            var config = Self.glass(prominent: primary || recording)
            button.tintColor = recording ? .systemRed : primary ? .systemBlue : .label
            config.baseBackgroundColor = recording ? .systemRed : primary ? .systemBlue : nil
            config.baseForegroundColor = recording || primary ? .white : .label
            config.preferredSymbolConfigurationForImage = .init(pointSize: 24, weight: .medium)
            config.image = recording ? UIImage(systemName: "stop.fill") :
                (button === continuous ? UIImage(systemName: "infinity") : button === mic ? UIImage(systemName: "mic.fill") : Self.speakingHead)
            button.configuration = config
            button.accessibilityLabel = recording ? "Stop recording" : button === continuous ? "Continuous dictation" : key == "dictate" ? "Dictate" : (empty ? "Speak an instruction" : "Refine by voice")
            button.isEnabled = canEdit || recording
        }
        var apply = Self.glass(prominent: true)
        apply.image = UIImage(systemName: "checkmark")
        apply.preferredSymbolConfigurationForImage = .init(pointSize: 22, weight: .semibold)
        apply.baseBackgroundColor = .systemGreen
        commit.tintColor = .systemGreen
        commit.configuration = apply
        commit.accessibilityLabel = source != nil || !inserted.isEmpty ? "Apply changes" : "Insert"
        commit.isHidden = !canEdit || !pending || !valid
    }

    private func menu() -> UIMenu {
        var items = [UIMenuElement]()
        if inspecting {
            return UIMenu(children: [UIAction(title: "Back to draft", image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in
                self?.inspect(false)
            }])
        }
        if draft.isEmpty && hasDraft {
            items.append(UIAction(title: "Use current draft", image: UIImage(systemName: "doc.text")) { [weak self] _ in self?.readField() })
        }
        if !draft.isEmpty {
            func action(_ style: String) -> UIAction {
                UIAction(title: style) { [weak self] _ in self?.run("style", style: style) }
            }
            items.append(UIMenu(options: .displayInline, children:
                ["Natural", "Polite", "Professional", "Friendly", "Shorter"].map(action)))
            items.append(UIMenu(title: "Translate", image: UIImage(systemName: "globe"), children:
                ["English", "Thai", "Japanese", "Korean", "မြန်မာ"].map(action)))
        }
        var edits = [UIAction]()
        if !history.isEmpty {
            edits.append(UIAction(title: "Undo", image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in self?.undo() })
        }
        if !transcript.isEmpty {
            edits.append(UIAction(title: "Transcript", image: UIImage(systemName: "waveform")) { [weak self] _ in self?.inspect(true) })
        }
        if !edits.isEmpty { items.append(UIMenu(options: .displayInline, children: edits)) }
        return UIMenu(children: items)
    }

    private func inspect(_ show: Bool) { inspecting = show; render() }

    // Clipboard content stays in the preview until a separate edit or insert action.
    override func paste(itemProviders: [NSItemProvider]) {
        guard valid, idle, !inspecting else { return }
        pasteRequest.load(itemProviders) { [weak self] text in
            guard let self, valid, idle, !inspecting else { return }
            guard let text, text.unicodeScalars.count <= 5000,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                render("Paste one text item up to 5,000 characters.")
                return
            }
            let combined = draft.isEmpty ? text : draft + "\n" + text
            guard combined.unicodeScalars.count <= 5000 else { render("Draft too long."); return }
            if !draft.isEmpty {
                history.append(draft)
                if history.count > 10 { history.removeFirst() }
            }
            draft = combined
            render()
        }
    }

    @objc private func copyDraft() {
        let text = inspecting ? transcript : draft
        guard !text.isEmpty, idle else { return }
        UIPasteboard.general.string = text
        feedback?.cancel()
        copyButton.configuration?.image = UIImage(systemName: "checkmark")
        UIAccessibility.post(notification: .announcement, argument: "Copied")
        feedback = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.3))
            if !Task.isCancelled { self?.copyButton.configuration?.image = UIImage(systemName: "doc.on.doc") }
        }
    }

    @objc private func resetDraft() {
        guard idle else { return }
        if inspecting { inspect(false); return }
        if source == nil && !inserted.isEmpty {
            guard valid, accept?("", nil) == true else { render("Text changed. Reopen Pro Mode."); return }
            history = [inserted]
        } else { history.removeAll() }
        draft = ""
        inserted = ""
        source = nil
        transcript = ""
        render()
    }

    private func undo() {
        guard idle, let last = history.last else { return }
        if !pending && source == nil {
            guard valid, accept?(last, nil) == true else { render("Text changed. Reopen Pro Mode."); return }
            inserted = last
        }
        history.removeLast()
        draft = last
        render()
    }

    private func readField() {
        guard valid, idle, draft.isEmpty else { return }
        reading = true
        job = Task { [weak self] in
            let field = await self?.loadDraft?()
            guard let self, !retired, !Task.isCancelled else { return }
            job = nil
            reading = false
            guard let field, valid, field.source.unicodeScalars.count <= 5000 else {
                render("Couldn’t verify this draft. Try a shorter message.")
                return
            }
            history = []
            source = field
            inserted = field.source
            draft = field.source
            render()
        }
        render("Checking draft…")
    }

    @objc private func insert() {
        guard valid, idle, !inspecting, pending, accept?(draft, source) == true
        else { render("Couldn’t apply. Check the text before continuing."); return }
        if !retired { inserted = draft; render() }
    }

    @objc private func keepListening() { record("continuous") }
    @objc private func dictate() { record("dictate") }
    @objc private func instruct() { record("intent") }
    private func record(_ kind: String) {
        if mode == kind { finish(); return }
        guard idle, !inspecting, valid else { render("Text changed. Reopen Pro Mode."); return }
        totalBytes = 0
        mode = kind
        phrase = UUID()
        pcm = Data()
        spoken = 0
        silence = 0
        meter.image = waveform.image(phrase: phrase, level: 0)
        render("ခဏစောင့်ပါ...")
        let recording = phrase
        capture.onStarted = { [weak self] _ in guard self?.phrase == recording else { return }; self?.status.text = "နားထောင်နေပါသည်…" }
        capture.onInterrupted = { [weak self] _ in guard self?.phrase == recording else { return }; self?.finish("Recording interrupted.") }
        capture.onFailed = { [weak self] _ in guard self?.phrase == recording else { return }; self?.finish("Check microphone permission in Settings.") }
        capture.onAudio = { [weak self] buffer, rms in
            guard let self, phrase == recording, mode == kind else { return }
            guard valid else { finish("Recording cancelled."); return }
            meter.image = waveform.image(phrase: phrase, level: Int(min(8, rms * 160)))
            var rest = buffer[...]
            while !rest.isEmpty && mode == kind {
                let part = rest.prefix(960000 - pcm.count)
                pcm.append(part)
                rest = rest.dropFirst(part.count)
                totalBytes += part.count
                if rms > 0.006 { spoken += part.count; silence = 0 } else { silence += part.count }
                if kind == "continuous" {
                    if pcm.count == 960000 || (spoken >= 3840 && silence >= 54400) {
                        enqueueSegment()
                    } else if spoken == 0 && pcm.count > 16000 {
                        pcm = Data(pcm.suffix(6400))
                    }
                } else if pcm.count == 960000 || (spoken >= 3840 && silence >= 54400) {
                    finish()
                } else if pcm.count >= 192000 && spoken < 3840 {
                    finish("အသံမကြားရပါ။")
                }
            }
            if mode != nil { updateTimer() }
        }
        capture.start(in: self)
    }

    private func updateTimer() {
        let seconds = totalBytes / 32000
        status.text = String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func abort(_ message: String, retryStyle: String? = nil) {
        mode = nil
        phrase = UUID()
        capture.detach()
        job?.cancel()
        job = nil
        queue.removeAll()
        pcm.removeAll()
        render(message, retryStyle: retryStyle)
    }

    // A single writer preserves utterance order. Bound memory during network stalls.
    private func enqueueSegment() {
        if spoken >= 3840 {
            guard queue.count < 3 else { abort("အင်တာနက် နှေးနေပါသည်။ ခဏနေမှ ပြန်ကြိုးစားပါ။"); return }
            queue.append(pcm)
        }
        pcm = Data()
        spoken = 0
        silence = 0
        drain()
    }

    private func drain() {
        guard job == nil else { return }
        if !queue.isEmpty {
            guard valid else { abort("Text changed. Reopen Pro Mode."); return }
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
        mode = nil
        phrase = UUID()
        capture.detach()
        if kind == "continuous" {
            enqueueSegment()
            if job != nil { render("ခဏစောင့်ပါ...") }
            return
        }
        let audio = pcm
        pcm = Data()
        guard spoken >= 3840 else { render("အသံမကြားရပါ။"); return }
        run(kind, audio: audio)
    }

    private func run(_ op: String, audio: Data? = nil, style: String? = nil) {
        guard valid, job == nil, (mode == nil || mode == "continuous"), !inspecting else { render("Text changed. Reopen Pro Mode."); return }
        let request = ProRequest(op: op, audio: audio, draft: op == "dictate" ? nil : draft, style: style,
                                   cloud: audio != nil ? true : nil)
        let send = process
        job = Task { [weak self] in
            do {
                guard !Task.isCancelled else { return }
                guard self?.valid == true else { self?.abort("Text changed. Reopen Pro Mode."); return }
                let reply = try await send(request)
                guard let self, !Task.isCancelled else { return }
                job = nil
                // An editor can change without notifying the keyboard. Keep the
                // previous preview, transcript and Undo history in that case.
                guard valid else { abort("Text changed. Reopen Pro Mode."); return }
                guard let text = reply.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    if reply.raw?.isEmpty == true && (mode == "continuous" || !queue.isEmpty) { drain() }
                    else { abort(reply.raw?.isEmpty == true ? "အသံမကြားရပါ။" : "ခဏနေမှ ပြန်ကြိုးစားပါ။") }
                    return
                }
                let result = op == "dictate" && !draft.isEmpty ? draft + " " + text : text
                guard result.unicodeScalars.count <= 5000 else { abort("Draft too long."); return }
                if let raw = reply.raw { transcript = raw }
                let auto = op != "style" && source == nil && !pending
                if !draft.isEmpty && draft != result {
                    history.append(draft)
                    if history.count > 10 { history.removeFirst() }
                }
                draft = result
                if auto {
                    guard accept?(result, nil) == true else { abort("Check the field before continuing."); return }
                    inserted = result
                    UIAccessibility.post(notification: .announcement, argument: "Inserted")
                }
                drain()
            } catch {
                guard let self, !Task.isCancelled else { return }
                // Retry only the chosen edit. A new voice request needs a fresh recording.
                let busy = error as? ProConnection.Failure == .busy
                abort(ProConnection.message(error), retryStyle: busy && valid ? style : nil)
            }
        }
        render("ခဏစောင့်ပါ...")
    }
}
