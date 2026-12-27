import UIKit
#if canImport(MLKitDigitalInkRecognition)
import MLKitDigitalInkRecognition
#endif

struct InkSample {
    let point: CGPoint
    let milliseconds: Int
}

@MainActor protocol HandwritingReader: AnyObject {
    var available: Bool { get }
    func read(_ lines: [[InkSample]], size: CGSize, completion: @escaping ([String]?) -> Void)
}

#if canImport(MLKitDigitalInkRecognition)
@MainActor private final class BurmeseInkReader: HandwritingReader {
    private let store: HandwritingStore
    private let token: UUID
    private var client: DigitalInkRecognizer?
    var available: Bool { store.token == token }

    init?() {
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        guard let appID = Bundle(url: app)?.bundleIdentifier, let store = InkModel.store,
              let token = try? store.prepareKeyboard(appID: appID), InkModel.installed else { return nil }
        self.store = store
        self.token = token
    }

    func read(_ lines: [[InkSample]], size: CGSize, completion: @escaping ([String]?) -> Void) {
        guard available else { completion(nil); return }
        let recognizer = client ?? DigitalInkRecognizer.digitalInkRecognizer(
            options: DigitalInkRecognizerOptions(model: InkModel.burmese))
        client = recognizer
        let ink = Ink(strokes: lines.map { line in
            Stroke(points: line.map { StrokePoint(x: Float($0.point.x), y: Float($0.point.y), t: $0.milliseconds) })
        })
        let area = WritingArea(width: Float(size.width), height: Float(size.height))
        let context = DigitalInkRecognitionContext(preContext: "", writingArea: area)
        recognizer.recognize(ink: ink, context: context) { result, _ in
            let words = result?.candidates.map(\.text)
            DispatchQueue.main.async { completion(words) }
        }
    }
}
#endif

/// One pad, one reader, at most one in-flight recognition. The editor is never
/// consulted for recognition. Only a tap on a current choice may insert text.
final class HandwritingPanel: KeyboardToolPanel {
    private let pad = HandwritingPad()
    private let choices = UIStackView()
    private let actions = UIStackView()
    private let enter = UIButton(type: .system)
    private var hostAllowsReturn = true
    private var canEnter: Bool { hostAllowsReturn && pad.lines.isEmpty }
    private lazy var bottomActions = [
        pad.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        pad.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -4),
        actions.leadingAnchor.constraint(equalTo: pad.leadingAnchor),
        actions.heightAnchor.constraint(equalToConstant: 44)
    ]
    private lazy var sideActions = [
        pad.trailingAnchor.constraint(equalTo: actions.leadingAnchor, constant: -8),
        pad.bottomAnchor.constraint(equalTo: actions.bottomAnchor),
        actions.topAnchor.constraint(equalTo: pad.topAnchor),
        actions.widthAnchor.constraint(equalToConstant: 100)
    ]
    private let requestSetup: (() -> Bool)?
    private let current: () -> Bool
    private let hasSelection: () -> Bool
    private let edit: (String?) -> Void
    private var reader: HandwritingReader?
    private var revision = 0
    private var busy = false
    private var queued = false
    private var live = true
    private var debounce: Task<Void, Never>?
    private var repeatingDelete: Task<Void, Never>?

    init(globe: UIButton?, theme: KeyboardTheme = .system, requestSetup: (() -> Bool)? = nil,
         current: @escaping () -> Bool, hasSelection: @escaping () -> Bool = { false },
         edit: @escaping (String?) -> Void, close: @escaping () -> Void) {
        self.requestSetup = requestSetup
        self.current = current
        self.hasSelection = hasSelection
        self.edit = edit
        super.init(title: InkModel.name, closeLabel: "Back to keyboard", close: close)
        accessibilityIdentifier = "handwriting"
        leading.configuration?.image = UIImage(systemName: "arrow.left")
        leading.accessibilityIdentifier = "inkBack"
        leading.isExclusiveTouch = true
        heading.accessibilityIdentifier = "inkStatus"
        choices.distribution = .fillEqually
        actions.distribution = .fillEqually
        for child in [choices, pad, actions] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            choices.leadingAnchor.constraint(equalTo: leading.trailingAnchor, constant: 4),
            choices.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            choices.centerYAnchor.constraint(equalTo: leading.centerYAnchor),
            choices.heightAnchor.constraint(equalTo: leading.heightAnchor),
            pad.topAnchor.constraint(equalTo: leading.bottomAnchor, constant: 5),
            pad.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ] + bottomActions)
        if let globe { actions.addArrangedSubview(globe) }
        action("arrow.uturn.backward", "Undo stroke") { $0.pad.undo() }
        action("trash", "Clear handwriting") { $0.pad.clear() }
        action(nil, "Space") { $0.edit(" ") }
        action("return", "Return", button: enter) { panel in
            if panel.canEnter { panel.edit("\n") }
        }
        enter.accessibilityIdentifier = "inkReturn"
        enter.overrideUserInterfaceStyle = theme.style
        enter.backgroundColor = theme.palette.accent
        enter.layer.cornerRadius = 12
        let delete = action("delete.left", "Backspace") { $0.backspace() }
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdBackspace(_:)))
        hold.minimumPressDuration = 0.4
        delete.addGestureRecognizer(hold)
        pad.changed = { [weak self] in self?.changed() }
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    override func layoutSubviews() {
        // Keep the same pad and controls when the keyboard window changes size.
        let count = CGFloat(actions.arrangedSubviews.count)
        let room = bounds.height - TranslationButton.headerTopInset - TranslationButton.headerButtonSize - 9
        let spare = room - 44 * count
        let side = UIDevice.current.userInterfaceIdiom == .pad && pad.isUserInteractionEnabled
            && bounds.width >= KeyboardPanelLayout.wideWidth && spare >= 0
        // With the globe visible, reduce gaps before giving up the taller pad.
        let gap = side ? min(4, floor(spare / (count - 1))) : 4
        if actions.spacing != gap { actions.spacing = gap }
        if side != (actions.axis == .vertical) {
            NSLayoutConstraint.deactivate(side ? bottomActions : sideActions)
            actions.axis = side ? .vertical : .horizontal
            NSLayoutConstraint.activate(side ? sideActions : bottomActions)
        }
        super.layoutSubviews()
    }

    func begin() {
        #if canImport(MLKitDigitalInkRecognition)
        if let reader = BurmeseInkReader() {
            start(reader)
        } else {
            setupNeeded(incompatible: InkModel.store?.token != nil)
        }
        #else
        // The SDK has no ARM64 simulator slice. Keep the pad usable for layout
        // and touch testing without ever suggesting synthetic text to a user.
        start(nil, preview: true)
        #endif
    }

    func start(_ reader: HandwritingReader?, preview: Bool = false) {
        guard live else { return }
        self.reader = reader
        if reader == nil && !preview { setupNeeded() }
        else { changed() }
    }

    func retire() {
        live = false
        repeatingDelete?.cancel()
        leading.removeAction(identifiedBy: .init("dismissPanel"), for: .touchUpInside)
        debounce?.cancel()
        pad.changed = nil
        pad.clear()
        reader = nil
        choices.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    private func setupNeeded(incompatible: Bool = false) {
        repeatingDelete?.cancel()
        reader = nil
        pad.clear()
        pad.isUserInteractionEnabled = false
        setNeedsLayout()
        let path = "MBoard → Offline Tools → လက်ရေး"
        let manual = incompatible ? "\(path) တွင် မော်ဒယ်ကို ဖျက်ပြီး ပြန်ရယူပါ။" : "\(path) မှ မော်ဒယ် (~12 MB) ရယူပါ။"
        actions.arrangedSubviews.filter { $0.accessibilityIdentifier != "inkGlobe" }.forEach { $0.isHidden = true }
        guard let requestSetup else { pad.hint.setMyanmarAwareText(manual); return }
        pad.hint.setMyanmarAwareText(incompatible ? "မော်ဒယ် ဖွင့်မရပါ။ ဖျက်ပြီး ပြန်ရယူပါ။" : "မြန်မာလက်ရေးမော်ဒယ် (~12 MB) လိုပါသည်။")
        if let button = actions.arrangedSubviews.first(where: { $0.accessibilityIdentifier == "requestInkSetup" }) {
            button.isHidden = false
            return
        }
        let button = UIButton(type: .system)
        button.accessibilityIdentifier = "requestInkSetup"
        button.setTitle("Set Up in MBoard", for: .normal)
        button.addAction(UIAction { [weak self] _ in
            guard let self, live, current() else { return }
            pad.hint.setMyanmarAwareText(requestSetup() ? "လက်ရေးမော်ဒယ် ရယူရန် MBoard ကို ဖွင့်ပါ။" : manual)
        }, for: .touchUpInside)
        actions.addArrangedSubview(button)
    }

    private var canEdit: Bool { live && current() && !pad.drawing && pad.isUserInteractionEnabled }

    func updateReturn(type: UIReturnKeyType?, enabled: Bool) {
        hostAllowsReturn = enabled
        let (label, symbol): (String, String)
        switch type {
        case .search, .google, .yahoo: (label, symbol) = ("Search", "magnifyingglass")
        case .send: (label, symbol) = ("Send", "paperplane")
        case .go: (label, symbol) = ("Go", "arrow.right")
        case .join: (label, symbol) = ("Join", "person.badge.plus")
        case .route: (label, symbol) = ("Route", "arrow.triangle.turn.up.right.diamond")
        case .continue: (label, symbol) = ("Continue", "arrow.right.circle")
        case .emergencyCall: (label, symbol) = ("Emergency Call", "phone")
        case .next: (label, symbol) = ("Next", "arrow.right.to.line")
        case .done: (label, symbol) = ("Done", "checkmark")
        default: (label, symbol) = ("Return", "return")
        }
        if enter.accessibilityLabel != label {
            enter.accessibilityLabel = label
            enter.setImage(UIImage(systemName: symbol), for: .normal)
        }
        enter.isEnabled = canEnter
    }

    private func backspace() {
        if pad.lines.isEmpty { edit(nil) } else { pad.undo() }
    }

    func repeatBackspace() -> Bool {
        // Only the initial press may delete selected editor text.
        guard canEdit, !pad.lines.isEmpty || !hasSelection() else { return false }
        backspace()
        return true
    }

    @objc private func holdBackspace(_ hold: UILongPressGestureRecognizer) {
        if hold.state == .changed, let button = hold.view, button.bounds.contains(hold.location(in: button)) { return }
        repeatingDelete?.cancel()
        guard hold.state == .began, canEdit else { return }
        // Recognition cancels the button's normal touch-up, so release won't delete again.
        backspace()
        repeatingDelete = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 85_000_000) } catch { return }
                guard let self, self.window != nil, self.repeatBackspace() else { return }
            }
        }
    }

    @discardableResult
    private func action(_ symbol: String?, _ label: String, button: UIButton = UIButton(type: .system),
                        tap: @escaping (HandwritingPanel) -> Void) -> UIButton {
        button.accessibilityLabel = label
        button.isExclusiveTouch = true
        button.tintColor = .label
        if let symbol { button.setImage(UIImage(systemName: symbol), for: .normal) }
        else {
            button.setTitle(label, for: .normal)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.backgroundColor = .tertiarySystemFill
            button.layer.cornerRadius = 12
        }
        button.addAction(UIAction { [weak self] _ in
            guard let self, self.canEdit else { return }
            tap(self)
        }, for: .touchUpInside)
        actions.addArrangedSubview(button)
        return button
    }

    private func changed() {
        enter.isEnabled = canEnter
        revision &+= 1
        debounce?.cancel()
        queued = false
        choices.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if heading.text != InkModel.name { heading.text = InkModel.name }
        heading.isHidden = false
        guard !pad.drawing, !pad.lines.isEmpty, reader != nil else { return }
        debounce = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            self?.recognize()
        }
    }

    private func recognize() {
        guard live, current(), !pad.drawing, !pad.lines.isEmpty, let reader else { return }
        guard reader.available else { setupNeeded(); return }
        if busy { queued = true; return }
        busy = true
        let version = revision
        reader.read(pad.lines, size: pad.writingArea) { [weak self] result in
            guard let self, self.live else { return }
            self.busy = false
            guard self.current() else { return }
            if self.queued {
                self.queued = false
                self.recognize()
            } else if version == self.revision {
                self.show(result ?? [], version: version)
            }
        }
    }

    private func show(_ result: [String], version: Int) {
        guard reader?.available == true else { setupNeeded(); return }
        var words = [String]()
        for word in result where !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !words.contains(word) {
            words.append(word)
            if words.count == 3 { break }
        }
        if words.isEmpty { heading.text = "ဖတ်မရပါ။ ပြန်ရေးကြည့်ပါ။"; return }
        if words.count == 3 { words.swapAt(0, 1) }
        heading.isHidden = true
        for (index, word) in words.enumerated() {
            let button = UIButton(type: .system)
            button.setTitle(word, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 19)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.65
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.tintColor = .label
            button.isExclusiveTouch = true
            button.accessibilityIdentifier = "inkChoice.\(index)"
            button.addAction(UIAction { [weak self] _ in
                guard let self, self.live, self.revision == version, self.current() else { return }
                guard self.reader?.available == true else { self.setupNeeded(); return }
                self.pad.clear()
                self.edit(word)
            }, for: .touchUpInside)
            choices.addArrangedSubview(button)
        }
    }
}

final class HandwritingPad: UIView {
    let hint = UILabel()
    var changed: (() -> Void)?
    private(set) var lines = [[InkSample]]()
    private(set) var drawing = false
    private var paths = [UIBezierPath]()
    // Keep the samples immutable during recognition. Resizing changes only the
    // mapping between pad coordinates and the word's original coordinate space.
    private var inkScale: CGFloat = 1
    var writingArea: CGSize {
        CGSize(width: bounds.width / inkScale, height: bounds.height / inkScale)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "inkPad"
        contentMode = .redraw
        backgroundColor = .secondarySystemGroupedBackground
        clipsToBounds = true
        layer.cornerRadius = 14
        isExclusiveTouch = true
        isMultipleTouchEnabled = false
        hint.font = .systemFont(ofSize: 16)
        hint.textColor = .secondaryLabel
        hint.textAlignment = .center
        hint.numberOfLines = 0
        hint.adjustsFontSizeToFitWidth = true
        hint.minimumScaleFactor = 0.75
        hint.setMyanmarAwareText("ဒီမှာ ရေးပါ")
        addSubview(hint)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override func layoutSubviews() {
        super.layoutSubviews()
        hint.frame = bounds.insetBy(dx: 12, dy: 2)
        guard bounds.width > 0, bounds.height > 0 else { return }
        var scale: CGFloat = 1
        for path in paths {
            let extent = path.bounds
            if extent.maxX > bounds.width { scale = min(scale, bounds.width / extent.maxX) }
            if extent.maxY > bounds.height { scale = min(scale, bounds.height / extent.maxY) }
        }
        inkScale = scale
    }

    private func update() {
        if lines.isEmpty { inkScale = 1 }
        hint.isHidden = !lines.isEmpty
        setNeedsDisplay()
        changed?()
    }

    func clear() {
        lines.removeAll()
        paths.removeAll()
        drawing = false
        update()
    }

    func undo() {
        guard !lines.isEmpty else { return }
        lines.removeLast()
        paths.removeLast()
        drawing = false
        update()
    }

    func begin(_ point: InkSample) {
        guard !drawing, lines.count < 64 else { return }
        drawing = true
        lines.append([])
        let path = UIBezierPath()
        path.lineWidth = 3
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        paths.append(path)
        append(point)
        update()
    }

    func append(_ sample: InkSample) {
        guard drawing, let path = paths.last, lines[lines.count - 1].count < 1536 else { return }
        let sample = InkSample(point: CGPoint(x: sample.point.x / inkScale, y: sample.point.y / inkScale),
                               milliseconds: sample.milliseconds)
        if lines[lines.count - 1].isEmpty { path.move(to: sample.point) }
        path.addLine(to: sample.point)
        lines[lines.count - 1].append(sample)
        setNeedsDisplay()
    }

    func end() {
        guard drawing else { return }
        drawing = false
        update()
    }

    private func sample(_ touch: UITouch) -> InkSample {
        let p = touch.location(in: self)
        return InkSample(point: CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height)),
                         milliseconds: Int(touch.timestamp * 1000))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first { begin(sample(touch)) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        for point in event?.coalescedTouches(for: touch) ?? [touch] { append(sample(point)) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first { append(sample(touch)) }
        end()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if drawing { undo() }
    }
    override func draw(_ rect: CGRect) {
        if isUserInteractionEnabled, let context = UIGraphicsGetCurrentContext() {
            context.saveGState()
            context.setStrokeColor(UIColor.separator.cgColor)
            context.setLineDash(phase: 0, lengths: [5, 5])
            context.move(to: CGPoint(x: 12, y: bounds.height * 0.72))
            context.addLine(to: CGPoint(x: bounds.width - 12, y: bounds.height * 0.72))
            context.strokePath()
            context.restoreGState()
        }
        UIGraphicsGetCurrentContext()?.scaleBy(x: inkScale, y: inkScale)
        UIColor.label.set()
        for path in paths {
            if path.bounds.size == .zero {
                let p = path.currentPoint
                UIBezierPath(ovalIn: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)).fill()
            } else { path.stroke() }
        }
    }
}
