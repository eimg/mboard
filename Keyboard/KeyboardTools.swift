import UIKit

/// The system supplies a change count, not the date of the copy. Remember only
/// the version and its first observation during this keyboard process.
struct QuickPasteWindow {
    private let defaults: UserDefaults
    private(set) var count: Int?
    private var deadline = Date.distantPast

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    // A keyboard controller can outlive the host in which the user changed this.
    var enabled: Bool {
        get { defaults.object(forKey: "quickPaste") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: "quickPaste") }
    }

    mutating func observe(_ version: Int, now: Date = Date()) {
        guard version != count else { return }
        count = version
        deadline = now.addingTimeInterval(60)
    }

    mutating func dismiss(_ version: Int) {
        if count == version { deadline = .distantPast }
    }

    func remaining(for version: Int, at now: Date = Date()) -> TimeInterval {
        guard count == version, enabled else { return 0 }
        let duration = deadline.timeIntervalSince(now)
        return (0...60).contains(duration) ? duration : 0
    }
}

/// Each copy has a distinct button. Retiring it invalidates
/// outstanding item providers, including when the new clip also contains text.
final class QuickPasteTarget: UIButton {
    let count: Int
    let document: UUID
    private let begin: () -> ((String?) -> Void)?
    private(set) var loading = false
    private var deferred: (() -> Void)?
    var suspended = false {
        didSet {
            guard !suspended, let deliver = deferred else { return }
            deferred = nil
            deliver()
        }
    }

    init(count: Int, document: UUID, begin: @escaping () -> ((String?) -> Void)?) {
        self.count = count
        self.document = document
        self.begin = begin
        super.init(frame: .zero)
        setImage(UIImage(systemName: "doc.on.clipboard"), for: .normal)
        setTitle("  Paste", for: .normal)
        titleLabel?.font = .preferredFont(forTextStyle: .callout)
        titleLabel?.adjustsFontSizeToFitWidth = true
        accessibilityLabel = "Paste"
        accessibilityIdentifier = "quickPaste"
        addAction(UIAction { [weak self] _ in
            self?.requestPaste(UIPasteboard.general.itemProviders)
        }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyTint(_ color: UIColor) {
        tintColor = color
        setTitleColor(color, for: .normal)
    }

    func requestPaste(_ providers: @autoclosure () -> [NSItemProvider]) {
        guard !loading, let complete = begin() else { return }
        loading = true
        let itemProviders = providers()
        guard itemProviders.count == 1, let item = itemProviders.first else { complete(nil); return }
        item.loadObject(ofClass: NSString.self) { [weak self] object, _ in
            let text = object as? String
            DispatchQueue.main.async {
                guard let self, self.loading else { return }
                if self.suspended { self.deferred = { complete(text) } }
                else { complete(text) }
            }
        }
    }

    func retire() {
        loading = false
        deferred = nil
        removeFromSuperview()
    }
}

// Count the clear strip above each header control as part of its tap target.
private final class PanelHeaderButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) ||
            (point.y < 0 && point.y >= -TranslationButton.headerTopInset && bounds.minX...bounds.maxX ~= point.x)
    }
}

/// Keep the keyboard backdrop visible, including the space around the system globe.
class KeyboardToolPanel: UIView {
    let heading = UILabel()
    let leading: UIButton = PanelHeaderButton(type: .system)
    fileprivate let headerStep = TranslationButton.headerButtonSize + 8
    fileprivate lazy var headingInset = heading.leadingAnchor.constraint(equalTo: leading.trailingAnchor, constant: 6)

    init(title: String, closeLabel: String, standardHeader: Bool = true, close: (() -> Void)? = nil) {
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        leading.accessibilityLabel = closeLabel
        if let close {
            leading.addAction(UIAction(identifier: .init("dismissPanel")) { _ in close() }, for: .touchUpInside)
        }
        guard standardHeader else { return }
        TranslationButton.installHeaderButton(leading, image: "xmark", in: self, leading: true)
        heading.text = title
        heading.textAlignment = .center
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.adjustsFontForContentSizeCategory = true
        heading.adjustsFontSizeToFitWidth = true
        heading.minimumScaleFactor = 0.65
        heading.accessibilityTraits.insert(.header)
        heading.translatesAutoresizingMaskIntoConstraints = false
        addSubview(heading)
        NSLayoutConstraint.activate([
            headingInset,
            heading.centerXAnchor.constraint(equalTo: centerXAnchor),
            heading.centerYAnchor.constraint(equalTo: leading.centerYAnchor)
        ])
    }

    @discardableResult
    fileprivate func installInnerButton(_ button: UIButton, image: String, beside outer: UIButton) -> NSLayoutConstraint {
        TranslationButton.configureHeaderButton(button, image: image)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        let position = button.leadingAnchor.constraint(equalTo: outer.leadingAnchor,
                                                        constant: outer === leading ? headerStep : -headerStep)
        NSLayoutConstraint.activate([
            position, button.topAnchor.constraint(equalTo: outer.topAnchor),
            button.widthAnchor.constraint(equalTo: outer.widthAnchor),
            button.heightAnchor.constraint(equalTo: outer.heightAnchor)
        ])
        return position
    }

    func scrollingColumn(below control: UIView) -> UIStackView {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 6
        grid.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(grid)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: control.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            grid.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            grid.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -6)
        ])
        return grid
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }
}

final class SizePanel: KeyboardToolPanel, UIGestureRecognizerDelegate {
    let control: KeyboardSizeControl
    var controlsBottom: CGFloat { sliders[axis.rawValue].frame.maxY }
    private var sliders: [PercentControl] = []

    private enum Axis: Int { case height, lift, width, align }
    private let modes = UISegmentedControl(items: ["Height", "Lift", "Width", "Align"])
    private var axis: Axis { Axis(rawValue: modes.selectedSegmentIndex) ?? .height }
    private var draft: KeyboardScale
    let landscape: Bool
    private var position: DockPosition {
        get { draft[landscape: landscape] }
        set { draft[landscape: landscape] = newValue }
    }
    private var minWidth = 50
    private var maxLift = 80
    private var travel: CGFloat = 0
    private var origin: DockPosition?
    private let preview: (KeyboardScale) -> Void

    init(_ setting: KeyboardAdjustment, scale: KeyboardScale, landscape: Bool,
         preview: @escaping (KeyboardScale) -> Void, finish: @escaping (KeyboardScale?) -> Bool) {
        draft = scale
        self.landscape = landscape
        self.preview = preview
        control = KeyboardSizeControl(setting, percent: scale[setting])
        super.init(title: setting == .height ? "Size & Position" : setting.title, closeLabel: "Cancel") { _ = finish(nil) }
        let done = PanelHeaderButton(type: .system)
        TranslationButton.installHeaderButton(done, image: "checkmark", in: self, leading: false)
        done.accessibilityLabel = "Done"
        done.accessibilityIdentifier = "resizeDone"
        done.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if !finish(draft) { heading.text = "Couldn’t save. Try again." }
        }, for: .touchUpInside)
        // A slider can still send its last tracking event as the user selects
        // another segment. Bind each slider to just its own adjustment.
        sliders = [control]
        control.changed = { [weak self] value in
            guard let self, axis == .height else { return }
            draft[setting] = value
            preview(draft)
        }
        var top = leading.bottomAnchor
        if setting == .height {
            modes.selectedSegmentIndex = 0
            modes.addAction(UIAction { [weak self] _ in self?.display() }, for: .valueChanged)
            modes.translatesAutoresizingMaskIntoConstraints = false
            addSubview(modes)
            NSLayoutConstraint.activate([
                modes.topAnchor.constraint(equalTo: top),
                modes.leadingAnchor.constraint(equalTo: leading.leadingAnchor),
                modes.trailingAnchor.constraint(equalTo: done.trailingAnchor)
            ])
            top = modes.bottomAnchor
            func addSlider(_ mode: Axis, _ id: String, _ title: String, _ key: WritableKeyPath<DockPosition, Int>) {
                let slider = PercentControl(identifier: id, title: title, percent: position[keyPath: key],
                                            range: 0...100, resetValue: 0)
                slider.changed = { [weak self] value in
                    guard let self, axis == mode else { return }
                    position[keyPath: key] = value
                    preview(draft)
                }
                sliders.append(slider)
            }
            addSlider(.lift, "keyboardLift", "Keyboard Lift", \.lift)
            addSlider(.width, "keyboardWidth", "Keyboard Width", \.width)
            addSlider(.align, "keyboardAlignment", "Left to Right", \.alignment)
            let reset = { [weak self] in
                guard let self else { return }
                draft.height = 100
                position = DockPosition()
                display()
                preview(draft)
            }
            for slider in sliders { slider.onReset = reset }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(moveKeys))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            addGestureRecognizer(pan)
        }
        for slider in sliders {
            slider.isHidden = slider !== control
            slider.translatesAutoresizingMaskIntoConstraints = false
            addSubview(slider)
            NSLayoutConstraint.activate([
                slider.topAnchor.constraint(equalTo: top),
                slider.leadingAnchor.constraint(equalTo: leading.leadingAnchor, constant: 4),
                slider.trailingAnchor.constraint(equalTo: done.trailingAnchor)
            ])
        }
    }

    func setSpace(width: CGFloat, lift: Int, horizontal: CGFloat) {
        guard control.setting == .height else { return }
        let minimum = DockPosition.minimumWidth(in: width)
        guard minWidth != minimum || maxLift != lift || travel != horizontal else { return }
        minWidth = minimum
        maxLift = lift
        travel = horizontal
        display()
    }

    private func display() {
        let active = sliders[axis.rawValue]
        for slider in sliders { slider.isHidden = slider !== active }
        switch axis {
        case .height: active.configure(value: draft.height, range: 75...150)
        case .lift: active.configure(value: position.lift, range: 0...maxLift, unit: " pt")
        case .width: active.configure(value: position.width, range: minWidth...100)
        case .align: active.configure(value: position.alignment, range: 0...100, enabled: travel > 0)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.location(in: self).y > controlsBottom
    }

    @objc private func moveKeys(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { origin = position }
        guard let origin else { return }
        if pan.state == .cancelled {
            position = origin
        } else {
            let delta = pan.translation(in: nil)
            var next = origin
            if abs(delta.y) >= 2.5 {
                let y = CGFloat(min(origin.lift, maxLift)) - delta.y
                next.lift = min(maxLift, max(0, Int((y / 5).rounded()) * 5))
            }
            if travel > 0 {
                let x = CGFloat(origin.alignment) + 100 * delta.x / travel
                next.alignment = min(100, max(0, Int((x / 5).rounded()) * 5))
            }
            modes.selectedSegmentIndex = (travel > 0 && abs(delta.x) > abs(delta.y) ? Axis.align : .lift).rawValue
            position = next
        }
        if pan.state == .cancelled || pan.state == .ended { self.origin = nil }
        display()
        preview(draft)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }
}

extension HostContext {
    // UIKit can return nil while connecting or tearing down the extension,
    // although the SDK imports the getter as a nonoptional Swift UUID.
    static func identifier(_ proxy: UITextDocumentProxy) -> UUID? {
        (proxy as? NSObject)?.value(forKey: #keyPath(UITextDocumentProxy.documentIdentifier)) as? UUID
    }

    init(_ proxy: UITextDocumentProxy) {
        document = Self.identifier(proxy)
        before = proxy.documentContextBeforeInput
        after = proxy.documentContextAfterInput
        selection = proxy.selectedText
    }
}

@MainActor
struct ProxyEditHost: BurmeseEditHost {
    let proxy: UITextDocumentProxy
    var context: HostContext { HostContext(proxy) }
    var hasText: Bool { proxy.hasText }
    func insert(_ text: String) { proxy.insertText(text) }
    func mark(_ text: String) {
        proxy.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0))
    }
    func moveCaret(byUTF16 offset: Int) { proxy.adjustTextPosition(byCharacterOffset: offset) }
    func unmark() { proxy.unmarkText() }
    func deleteBackward() { proxy.deleteBackward() }
}

/// A local document with its own identity for composition, Undo and speech anchors.
/// Never make a text view first responder inside an input extension.
@MainActor
final class InlineDocument: NSObject, UITextDocumentProxy {
    let documentIdentifier = UUID()
    var documentInputMode: UITextInputMode? { nil }
    var selectedText: String? { nil }
    var documentContextBeforeInput: String? { left + mark }
    var documentContextAfterInput: String? { right }
    var hasText: Bool { !left.isEmpty || !mark.isEmpty || !right.isEmpty }
    var text: String { left + mark + right }
    var caret: Int { left.utf16.count + mark.utf16.count }
    var changed: (() -> Void)?
    var rejected: (() -> Void)?
    var returnKeyType: UIReturnKeyType = .default
    private var left: String
    private var mark = ""
    private var right = ""
    private let limit: Int

    init(_ text: String, limit: Int) {
        left = text
        self.limit = limit
        super.init()
    }

    func replaceAll(_ text: String) {
        guard text.utf16.count <= limit, !text.utf8.contains(0) else { return }
        left = text
        mark = ""
        right = ""
        changed?()
    }

    func insertText(_ text: String) {
        guard accepts(text) else { return }
        mark = ""
        left += text
        changed?()
    }

    private func accepts(_ value: String) -> Bool {
        guard !value.utf8.contains(0), left.utf16.count + value.utf16.count + right.utf16.count <= limit else {
            rejected?()
            return false
        }
        return true
    }

    func setMarkedText(_ markedText: String, selectedRange: NSRange) {
        // BurmeseHostEditor always places the caret at the end of the mark.
        guard selectedRange == NSRange(location: markedText.utf16.count, length: 0),
              accepts(markedText) else { return }
        mark = markedText
        changed?()
    }

    func unmarkText() {
        left += mark
        mark = ""
    }

    func deleteBackward() {
        if !mark.isEmpty { mark.removeLast() }
        else if !left.isEmpty { left.removeLast() }
        changed?()
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        move(to: caret + offset)
    }

    func move(to offset: Int) {
        let value = text
        guard (0...value.utf16.count).contains(offset),
              let index = String.Index(utf16Offset: offset, in: value).samePosition(in: value) else { return }
        left = String(value[..<index])
        right = String(value[index...])
        mark = ""
        changed?()
    }
}

final class InlineDraftView: KeyboardToolPanel {
    let title: InlineDocument
    let body: InlineDocument
    var document: InlineDocument
    let saved: Bool
    private let fields = UIStackView()
    private lazy var titleHeight = titleView.heightAnchor.constraint(equalToConstant: fieldHeight)
    private(set) var fieldHeight: CGFloat = 46
    private let titleView = UITextView()
    private let bodyView = UITextView()
    private let caret = UIView()
    private let toggle = PanelHeaderButton(type: .system)
    private let caption: String
    var focus: ((InlineDocument, Int?) -> Void)?
    var toggleKeys: (() -> Void)?
    var finish: ((Bool) -> Void)?
    var typing = true { didSet { refresh() } }

    init(text: String, name: String?, caption: String) {
        self.caption = caption
        saved = name != nil
        title = InlineDocument(name ?? "", limit: 80)
        let draft = InlineDocument(text, limit: name == nil ? 262144 : 4096)
        body = draft
        document = draft
        super.init(title: caption, closeLabel: "Cancel")
        accessibilityViewIsModal = false // The typing rows are siblings of the draft.
        title.returnKeyType = .next
        leading.addAction(UIAction { [weak self] _ in self?.finish?(false) }, for: .touchUpInside)
        let confirm = PanelHeaderButton(type: .system)
        TranslationButton.installHeaderButton(confirm, image: "checkmark", in: self, leading: false)
        confirm.accessibilityLabel = saved ? "Save" : "Apply"
        confirm.addAction(UIAction { [weak self] _ in self?.finish?(true) }, for: .touchUpInside)
        installInnerButton(toggle, image: "keyboard", beside: confirm)
        toggle.addAction(UIAction { [weak self] _ in self?.toggleKeys?() }, for: .touchUpInside)
        headingInset.constant += headerStep
        heading.numberOfLines = 2
        heading.heightAnchor.constraint(lessThanOrEqualTo: leading.heightAnchor).isActive = true
        fields.axis = .vertical
        fields.spacing = 8
        fields.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fields)
        NSLayoutConstraint.activate([
            fields.leadingAnchor.constraint(equalTo: leading.leadingAnchor),
            fields.trailingAnchor.constraint(equalTo: confirm.trailingAnchor),
            fields.topAnchor.constraint(equalTo: leading.bottomAnchor, constant: 10),
            fields.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
        if saved {
            fields.addArrangedSubview(titleView)
            titleHeight.isActive = true
        }
        fields.addArrangedSubview(bodyView)
        for field in [titleView, bodyView] {
            field.isEditable = false
            field.isSelectable = false
            field.layer.cornerRadius = 14
            field.layer.cornerCurve = .continuous
            field.textContainer.lineFragmentPadding = 0
            field.textContainerInset = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
            field.contentInsetAdjustmentBehavior = .never
            field.backgroundColor = .secondarySystemGroupedBackground
            if #available(iOS 26, *) {
                field.topEdgeEffect.isHidden = true
                field.bottomEdgeEffect.isHidden = true
            }
            field.accessibilityIdentifier = field === titleView ? "savedDraftTitle" : saved ? "savedDraft" : "workspaceDraft"
            field.accessibilityLabel = field === titleView ? "Title (optional)" : "Text"
            field.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(position(_:))))
        }
        caret.isUserInteractionEnabled = false
        caret.backgroundColor = .systemBlue
        title.changed = { [weak self] in self?.refresh() }
        title.rejected = { [weak self] in self?.warn("Title limit reached") }
        body.rejected = { [weak self] in self?.warn("Text limit reached") }
        body.changed = title.changed
        refresh()
    }

    required init(coder: NSCoder) { fatalError("Programmatic view") }

    @objc private func position(_ gesture: UITapGestureRecognizer) {
        guard let view = gesture.view as? UITextView else { return }
        let target = view === titleView ? title : body
        let point = view.closestPosition(to: gesture.location(in: view))
        focus?(target, point.map { view.offset(from: view.beginningOfDocument, to: $0) })
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory { refresh() }
    }

    func compactFields(_ compact: Bool) {
        guard saved, compact != (fields.axis == .horizontal) else { return }
        titleHeight.isActive = false
        fields.axis = compact ? .horizontal : .vertical
        fields.distribution = compact ? .fillEqually : .fill
        titleHeight.isActive = !compact
    }

    func warn(_ message: String) {
        heading.text = message
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    func refresh() {
        heading.text = caption
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        let paragraph = MyanmarTypography.paragraph(font, alignment: .natural)
        fieldHeight = max(46, paragraph.minimumLineHeight + 16)
        if saved { titleHeight.constant = fieldHeight }
        for (view, value) in [(titleView, title), (bodyView, body)] {
            let active = document === value
            let hint = !value.hasText
            let string = hint ? view.accessibilityLabel ?? "" : value.text
            if view.attributedText?.string.utf8.elementsEqual(string.utf8) != true ||
                view.font != font || view.textColor != (hint ? UIColor.secondaryLabel : UIColor.label) {
                view.attributedText = NSAttributedString(string: string, attributes: [
                    .font: font, .foregroundColor: hint ? UIColor.secondaryLabel : UIColor.label,
                    .paragraphStyle: paragraph
                ])
            }
            view.accessibilityValue = value.text
            view.layer.borderWidth = active && typing ? 1.5 : 0
            view.layer.borderColor = tintColor.cgColor
            if active && caret.superview !== view { view.addSubview(caret) }
        }
        caret.isHidden = !typing
        toggle.accessibilityLabel = typing ? "Hide typing keys" : "Show typing keys"
        toggle.configuration?.image = UIImage(systemName: typing ? "keyboard.chevron.compact.down" : "keyboard")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fields.layoutIfNeeded()
        let view = document === title ? titleView : bodyView
        guard typing, !view.isDragging, !view.isDecelerating, view.bounds.width > 0,
              let point = view.position(from: view.beginningOfDocument, offset: document.caret) else { return }
        view.layoutIfNeeded()
        let rect = view.caretRect(for: point)
        caret.frame = CGRect(x: rect.minX, y: rect.minY, width: 2, height: rect.height)
        view.scrollRectToVisible(caret.frame.insetBy(dx: -2, dy: -7), animated: false)
    }
}

final class SavedTextPanel: KeyboardToolPanel, UITableViewDataSource {
    private let store: SavedTextStore
    private let writable: Bool
    private let current: () -> Bool
    private let insert: (String) -> Void
    private let close: () -> Void
    private var snapshot: SavedTextStore.Snapshot?
    private var observer: SavedTextStore.Observation?
    private var revealID: UUID?
    private var items: [SavedText] { snapshot?.items ?? [] }
    private let content = UIStackView()
    private var grid = SavedTextGrid([], columns: 1)
    private var measuredCategory: UIContentSizeCategory?
    private let table = UITableView(frame: .zero, style: .plain)
    private let notice = UILabel()
    private let pasteButton = PanelHeaderButton(type: .system)
    private var editPosition: NSLayoutConstraint?
    private let editButton = PanelHeaderButton(type: .system)
    private var managing = false
    var startEdit: ((SavedText, Bool) -> Void)?
    private let addButton = PanelHeaderButton(type: .system)
    // A menu or button can outlive the preview that created it.
    private var previewID: UUID?
    private var reviewing: Bool { previewID != nil }
    private let pasteRequest = PreviewPaste()
    private let undoButton = PanelHeaderButton(type: .system)
    var undoInsertion: ((UUID) -> Void)?
    var undoID: UUID? { didSet { updateHeader() } }

    private func updateHeader() {
        let showUndo = !reviewing && !managing && undoID != nil
        heading.isHidden = showUndo
        undoButton.isHidden = !showUndo
        editButton.isHidden = !writable || reviewing || items.isEmpty
        editButton.accessibilityLabel = managing ? "Done" : "Edit"
        editButton.configuration?.image = UIImage(systemName: managing ? "checkmark" : "pencil")
        pasteButton.isHidden = !writable || reviewing || managing
        addButton.isHidden = pasteButton.isHidden
        addButton.isEnabled = items.count < SavedTextStore.limit
        let paired = !editButton.isHidden && !addButton.isHidden
        headingInset.constant = 6 + (pasteButton.isHidden ? 0 : headerStep)
        editPosition?.constant = paired ? -headerStep : 0
        if !reviewing { heading.text = managing ? "Choose an item" : "Saved Text" }
    }

    init(store: SavedTextStore = SavedTextStore(), writable: Bool, current: @escaping () -> Bool, insert: @escaping (String) -> Void,
         close: @escaping () -> Void) {
        self.store = store
        self.writable = writable
        self.current = current
        self.insert = insert
        self.close = close
        super.init(title: "Saved Text", closeLabel: "Close panel", close: close)
        undoButton.accessibilityIdentifier = "savedTextUndo"
        undoButton.accessibilityLabel = "Undo saved text"
        undoButton.setImage(UIImage(systemName: "arrow.uturn.backward"), for: .normal)
        undoButton.setPreferredSymbolConfiguration(.init(pointSize: 15), forImageIn: .normal)
        undoButton.addAction(UIAction { [weak self] _ in
            guard let self, let undoID, current(), !reviewing else { return }
            pasteRequest.cancel()
            undoInsertion?(undoID)
        }, for: .touchUpInside)
        undoButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(undoButton)
        NSLayoutConstraint.activate([
            undoButton.centerXAnchor.constraint(equalTo: heading.centerXAnchor),
            undoButton.centerYAnchor.constraint(equalTo: leading.centerYAnchor),
            undoButton.widthAnchor.constraint(equalTo: leading.widthAnchor),
            undoButton.heightAnchor.constraint(equalTo: leading.heightAnchor)
        ])
        content.axis = .vertical
        content.spacing = 6
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            content.topAnchor.constraint(equalTo: leading.bottomAnchor, constant: 14),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
        if writable {
            editButton.accessibilityIdentifier = "savedTextEdit"
            editButton.addAction(UIAction { [weak self] _ in self?.editTapped() }, for: .touchUpInside)
            TranslationButton.installHeaderButton(addButton, image: "plus", in: self, leading: false)
            editPosition = installInnerButton(editButton, image: "pencil", beside: addButton)
            addButton.accessibilityLabel = "Add text"
            addButton.addAction(UIAction { [weak self] _ in
                guard let self, current(), !reviewing, !managing, items.count < SavedTextStore.limit else { return }
                edit(SavedText(), adding: true)
            }, for: .touchUpInside)
            installInnerButton(pasteButton, image: "doc.on.clipboard", beside: leading)
            pasteButton.accessibilityIdentifier = "pasteToSave"
            pasteButton.accessibilityLabel = "Paste to Save"
            pasteButton.addAction(UIAction { [weak self] _ in
                guard let self, current(), writable, !reviewing, !managing else { return }
                guard items.count < SavedTextStore.limit else { return message("Remove an item first (128 limit).") }
                paste(itemProviders: UIPasteboard.general.itemProviders)
            }, for: .touchUpInside)
        }
        notice.numberOfLines = 0
        notice.textAlignment = .center
        notice.textColor = .secondaryLabel
        notice.font = .preferredFont(forTextStyle: .footnote)
        notice.adjustsFontForContentSizeCategory = true
        notice.setContentCompressionResistancePriority(.required, for: .vertical)
        table.dataSource = self
        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.allowsSelection = false
        table.isPrefetchingEnabled = false
        table.estimatedRowHeight = 70
        table.rowHeight = UITableView.automaticDimension
        table.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26, *) {
            table.topEdgeEffect.isHidden = true
            table.bottomEdgeEffect.isHidden = true
        }
        observer = SavedTextStore.Observation { [weak self] in self?.refreshLibrary() }
        showLibrary()
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    private func setPage(review: Bool) {
        pasteRequest.cancel()
        previewID = review ? UUID() : nil
        if review && managing { managing = false; table.reloadData() }
        updateHeader()
        if review { heading.text = "Preview" }
        leading.configuration?.image = UIImage(systemName: review ? "chevron.backward" : "xmark")
        leading.accessibilityLabel = review ? "Back" : "Close panel"
        leading.addAction(UIAction(identifier: .init("dismissPanel")) { [weak self] _ in
            if review { self?.showLibrary() } else { self?.close() }
        }, for: .touchUpInside)
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        notice.isHidden = true
        content.addArrangedSubview(notice)
    }

    private func message(_ text: String) {
        notice.text = text
        notice.isHidden = false
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    func refreshLibrary() {
        guard current(), !reviewing else { return }
        showLibrary(onlyIfChanged: true)
    }

    private func showLibrary(onlyIfChanged: Bool = false, reveal id: UUID? = nil) {
        do {
            let change = try store.changes(since: snapshot)
            if onlyIfChanged && change == nil { return }
            setPage(review: false)
            if let change {
                if snapshot != nil {
                    revealID = id ?? SavedTextStore.addedID(in: change.items, since: items)
                }
                snapshot = change
                grid = SavedTextGrid(items, columns: grid.columns)
                table.reloadData()
            }
        } catch {
            setPage(review: false)
            revealID = nil
            snapshot = nil
            grid = SavedTextGrid([], columns: grid.columns)
            managing = false
            updateHeader()
            table.reloadData()
            return message("Couldn’t open Saved Text.")
        }
        if items.isEmpty { managing = false }
        updateHeader()
        if items.isEmpty {
            let message = writable ? """
                စာတိုများကို မှတ်သားထားရန်အတွက်
                + သို့မဟုတ် ကလစ်ဘုတ်ပုံကို နှိပ်ပါ။
                MBoard → Saved\u{00A0}Text တွင်\u{00A0}စီမံပါ။
                """ : """
                စာတိုများကို မှတ်သားထားရန်အတွက်
                MBoard → Saved\u{00A0}Text တွင်\u{00A0}စီမံပါ။
                """
            let empty = TranslationResultScroll(centeredMessage: message)
            empty.label.accessibilityIdentifier = "savedTextEmpty"
            content.addArrangedSubview(empty)
        } else {
            // Returning from Preview keeps the same cells and scroll position.
            content.addArrangedSubview(table)
            setNeedsLayout()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !reviewing, bounds.width > 0 else { return }
        let category = traitCollection.preferredContentSizeCategory
        let next = bounds.width >= 320 && !category.isAccessibilityCategory
            ? (bounds.width >= KeyboardPanelLayout.wideWidth ? 3 : 2) : 1
        let reflow = grid.columns != next || measuredCategory != category
        guard reflow || revealID != nil else { return }
        let first = table.indexPathsForVisibleRows?.min().flatMap { path in
            path.row > 0 ? grid.firstCard(from: path.row) : nil
        }
        if reflow {
            measuredCategory = category
            grid = SavedTextGrid(items, columns: next)
            table.reloadData()
        }
        let highlight = revealID
        revealID = nil
        guard let id = highlight ?? first, let row = grid.row(for: id), table.superview != nil else { return }
        content.layoutIfNeeded()
        let path = IndexPath(row: row, section: 0)
        table.scrollToRow(at: path, at: .top, animated: false)
        if highlight != nil {
            table.layoutIfNeeded()
            let cell = table.cellForRow(at: path) as? Row
            cell?.cards.first(where: { $0.item?.id == id })?.highlightSave()
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        grid.rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch grid.rows[indexPath.row] {
        case .heading(let text):
            let identifier = "heading"
            let cell = table.dequeueReusableCell(withIdentifier: identifier)
                ?? UITableViewCell(style: .default, reuseIdentifier: identifier)
            var label = UIListContentConfiguration.plainHeader()
            label.text = text
            label.textProperties.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
            label.textProperties.color = .secondaryLabel
            label.axesPreservingSuperviewLayoutMargins = []
            label.directionalLayoutMargins = .init(top: indexPath.row == 0 ? 0 : 6, leading: 4, bottom: 8, trailing: 4)
            cell.contentConfiguration = label
            cell.accessibilityTraits.insert(.header)
            cell.backgroundColor = .clear
            return cell
        case .cards(let items):
            let identifier = "saved.\(grid.columns).\(items.count)"
            let row = table.dequeueReusableCell(withIdentifier: identifier) as? Row
                ?? Row(identifier: identifier, count: items.count, columns: grid.columns)
            for (card, item) in zip(row.cards, items) { card.configure(item, panel: self) }
            return row
        }
    }

    private func canUse(_ item: SavedText) -> Bool {
        guard current(), !reviewing else { return false }
        pasteRequest.cancel()
        do {
            let latest = try store.changes(since: snapshot)?.items ?? items
            if latest.contains(item) { return true }
        } catch {}
        message("Reopen Saved Text to refresh.")
        return false
    }

    private func insertSavedItem(_ item: SavedText) {
        if canUse(item) { insert(item.text) }
    }

    private final class Row: UITableViewCell {
        let cards: [Card]

        init(identifier: String, count: Int, columns: Int) {
            cards = (0..<count).map { _ in Card(frame: .zero) }
            super.init(style: .default, reuseIdentifier: identifier)
            selectionStyle = .none
            backgroundColor = .clear
            let row = UIStackView(arrangedSubviews: cards)
            row.spacing = 8
            row.distribution = .fillEqually
            for _ in count..<columns { row.addArrangedSubview(UIView()) }
            row.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                row.topAnchor.constraint(equalTo: contentView.topAnchor),
                row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8)
            ])
        }

        required init?(coder: NSCoder) { fatalError("Programmatic view") }
    }

    private final class Card: UIButton {
        private let pin = UIImageView(image: UIImage(systemName: "pin.fill"))
        private let heading = UILabel()
        private let body = UILabel()
        private weak var panel: SavedTextPanel?
        private(set) var item: SavedText?

        override init(frame: CGRect) {
            super.init(frame: frame)
            // An interactive glass button expands past the table edges on a hold.
            // Keep the card inside its bounds while UIKit presents the native menu.
            backgroundColor = .secondarySystemGroupedBackground
            layer.cornerRadius = 14
            layer.cornerCurve = .continuous
            pin.tintColor = .secondaryLabel
            pin.preferredSymbolConfiguration = .init(textStyle: .caption1)
            pin.setContentHuggingPriority(.required, for: .horizontal)
            let labels = UIStackView(arrangedSubviews: [heading, body])
            labels.axis = .vertical
            labels.spacing = 6
            let line = UIStackView(arrangedSubviews: [pin, labels])
            line.isUserInteractionEnabled = false
            line.alignment = .center
            line.spacing = 5
            line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
                line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                line.topAnchor.constraint(equalTo: topAnchor, constant: 10),
                line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
                heightAnchor.constraint(greaterThanOrEqualToConstant: 54)
            ])
            addTarget(self, action: #selector(tap), for: .touchUpInside)
            addAction(UIAction { [weak self] _ in self?.panel?.pasteRequest.cancel() }, for: .menuActionTriggered)
            accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Preview") { [weak self] _ in
                self?.preview() ?? false
            }]
        }

        required init?(coder: NSCoder) { fatalError("Programmatic view") }

        private func setText(_ text: String, on label: UILabel, lines: Int, weight: UIFont.Weight = .regular) {
            let font = UIFontMetrics(forTextStyle: .callout).scaledFont(
                for: .systemFont(ofSize: 16, weight: weight), maximumPointSize: 23, compatibleWith: panel?.traitCollection
            )
            label.attributedText = NSAttributedString(string: text, attributes: [
                .font: font, .paragraphStyle: MyanmarTypography.paragraph(font, alignment: .natural)
            ])
            label.numberOfLines = lines
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        func configure(_ item: SavedText, panel: SavedTextPanel) {
            self.panel = panel
            self.item = item
            layer.removeAnimation(forKey: "savedText")
            menu = panel.menu(for: item)
            showsMenuAsPrimaryAction = panel.managing
            accessibilityHint = panel.managing ? "Show actions" : "Insert saved text. Hold for actions."
            let title = item.displayTitle
            let preview = String(item.preview.prefix(96))
            pin.isHidden = !item.pinned
            heading.isHidden = title.isEmpty
            setText(title, on: heading, lines: 1, weight: .semibold)
            setText(preview, on: body, lines: title.isEmpty ? 2 : 1)
            body.textColor = title.isEmpty ? .label : .secondaryLabel
            let caption = title.isEmpty ? preview : title + ", " + preview
            accessibilityLabel = item.pinned ? "Pinned, " + caption : caption
        }

        override var isHighlighted: Bool {
            didSet { backgroundColor = isHighlighted ? .tertiarySystemFill : .secondarySystemGroupedBackground }
        }

        func highlightSave() {
            let animation = CABasicAnimation(keyPath: "backgroundColor")
            animation.fromValue = UIColor.systemBlue.withAlphaComponent(0.35).cgColor
            animation.toValue = layer.backgroundColor
            animation.duration = 0.9
            layer.add(animation, forKey: "savedText")
            UIAccessibility.post(notification: .layoutChanged, argument: self)
        }

        @objc private func tap() {
            guard let item, let panel, !panel.managing else { return }
            panel.insertSavedItem(item)
        }

        private func preview() -> Bool {
            guard let item, let panel, panel.canUse(item) else { return false }
            panel.review(item, adding: false)
            return true
        }
    }

    private func menu(for item: SavedText) -> UIMenu {
        func action(_ name: String, _ symbol: String, destructive: Bool = false,
                    perform: @escaping (SavedTextPanel) -> Void) -> UIAction {
            UIAction(title: name, image: UIImage(systemName: symbol),
                     attributes: destructive ? .destructive : []) { [weak self] _ in
                guard let self, canUse(item) else { return }
                perform(self)
            }
        }
        var choices = [
            action("Insert", "text.insert") { panel in
                if panel.managing { panel.editTapped() }
                panel.insert(item.text)
            },
            action("Preview", "eye") { $0.review(item, adding: false) }
        ]
        if writable {
            choices.append(action(item.pinned ? "Unpin" : "Pin", item.pinned ? "pin.slash" : "pin") {
                $0.togglePin(item)
            })
            choices.append(action("Edit", "pencil") { $0.edit(item) })
            choices.append(action("Delete", "trash", destructive: true) { $0.review(item, adding: false, deleting: true) })
        }
        return UIMenu(children: choices)
    }

    private func togglePin(_ item: SavedText) {
        var changed = item
        changed.pinned.toggle()
        save(items.map { $0.id == item.id ? changed : $0 }, from: previewID, reveal: item.id)
    }

    private func editTapped() {
        guard current(), writable else { return }
        if !reviewing {
            pasteRequest.cancel()
            managing.toggle()
            updateHeader()
            table.reloadData()
        }
    }

    private func edit(_ item: SavedText, adding: Bool = false) {
        guard current(), writable, let startEdit else { return }
        setPage(review: true)
        startEdit(item, adding)
    }

    // Keep the original snapshot until Save, even if another client edits the library.
    func commit(_ item: SavedText, adding: Bool) -> Bool {
        let next = adding ? items + [item] : items.map { $0.id == item.id ? item : $0 }
        do { try store.save(next, replacing: items); return true }
        catch { return false }
    }

    func endEditingItem(_ id: UUID?) { showLibrary(reveal: id) }

    override func paste(itemProviders: [NSItemProvider]) {
        guard writable, current(), !reviewing, !managing else { return }
        // Even a rejected second paste supersedes an earlier provider still loading.
        pasteRequest.cancel()
        guard items.count < SavedTextStore.limit else { return message("Remove an item first (128 limit).") }
        pasteRequest.load(itemProviders) { [weak self] text in
            guard let self, self.current() else { return }
            guard let text, SavedText(text: text).valid else {
                return self.message("Paste one text item up to 4096 characters.")
            }
            self.review(SavedText(text: text), adding: true)
        }
    }

    private func review(_ item: SavedText, adding: Bool, deleting: Bool = false) {
        guard current() else { return }
        setPage(review: true)
        let preview = TranslationResultScroll()
        preview.result = item.text
        preview.label.accessibilityIdentifier = "savedTextPreview"
        content.addArrangedSubview(preview)
        guard let previewID else { return }
        let actions = UIStackView()
        actions.spacing = 12
        actions.distribution = .fillEqually
        content.addArrangedSubview(KeyboardPanelLayout.actionRow(actions, maximum: 480))
        func action(_ title: String, destructive: Bool = false, perform: @escaping () -> Void) -> UIButton {
            let button = TranslationButton.make(title, identifier: title, style: .action(destructive: destructive))
            button.addAction(UIAction { _ in perform() }, for: .touchUpInside)
            actions.addArrangedSubview(button)
            return button
        }
        if adding || deleting {
            _ = action("Cancel") { [weak self] in
                guard let self, self.previewID == previewID else { return }
                showLibrary()
            }
        }
        if deleting {
            heading.text = "Delete saved text?"
            _ = action("Delete", destructive: true) { [weak self] in
                guard let self else { return }
                save(items.filter { $0.id != item.id }, from: previewID)
            }
        } else if adding {
            if startEdit != nil {
                _ = action("Edit") { [weak self] in
                    guard let self, self.previewID == previewID else { return }
                    edit(item, adding: true)
                }
            }
            _ = action("Save") { [weak self] in
                guard let self else { return }
                save(items + [item], from: previewID, reveal: item.id)
            }
        } else {
            _ = action("Insert") { [weak self] in
                guard let self, self.previewID == previewID else { return }
                showLibrary()
                insertSavedItem(item)
            }
            if writable {
                _ = action("Edit") { [weak self] in
                    guard let self, self.previewID == previewID, current() else { return }
                    edit(item)
                }
                _ = action(item.pinned ? "Unpin" : "Pin") { [weak self] in
                    guard let self, self.previewID == previewID else { return }
                    togglePin(item)
                }
            }
        }
    }

    private func save(_ next: [SavedText], from previewID: UUID?, reveal id: UUID? = nil) {
        guard self.previewID == previewID, writable, current() else { return }
        do {
            try store.save(next, replacing: items)
            managing = false
            showLibrary(reveal: id)
        } catch { message("Couldn’t save. Reopen Saved Text and try again.") }
    }
}

enum ToolbarAction: String, CaseIterable {
    // The persisted "translate" identifier opens Language Tools, including on older layouts.
    case saved, hide, translate, refine, translateNow, readAloud, instruction, suggestReplies, handwriting, emoji, themes, resize, labels

    static let compactWidth: CGFloat = 44
    static let edgeInset: CGFloat = 8

    var details: (title: String, symbol: String, id: String) {
        switch self {
        case .saved: ("Saved Text", "bookmark", "toolbarSavedText")
        case .hide: ("Hide Keyboard", "keyboard.chevron.compact.down", "hideKeyboard")
        case .translate: ("Language Tools", "LanguageBubble", "toolbarTranslate")
        case .refine: ("Refine", "wand.and.stars", "toolbarRefine")
        case .translateNow: ("Translate", "translate", "toolbarTranslateNow")
        case .readAloud: ("Read Aloud", "speaker.wave.2", "toolbarReadAloud")
        case .instruction: ("Voice Instruction", "person.wave.2", "toolbarInstruction")
        case .suggestReplies: ("Suggest Replies", "arrowshape.turn.up.left", "toolbarSuggestReplies")
        case .handwriting: (InkModel.title, "pencil.tip", "toolbarHandwriting")
        case .emoji: ("Emoji", "face.smiling", "toolbarEmoji")
        case .themes: ("Themes", "paintpalette", "toolbarThemes")
        case .resize: ("Resize Keyboard", "arrow.up.and.down", "toolbarResize")
        case .labels: ("Key Label Size", "textformat.size", "toolbarLabels")
        }
    }

    @MainActor var image: UIImage? {
        if self == .translate { return UIImage(named: details.symbol) }
        if self == .instruction { return WorkspacePanel.instructionIcon }
        if self == .translateNow { return UIImage(systemName: "translate") ?? UIImage(systemName: "character.bubble") }
        return UIImage(systemName: details.symbol)
    }

    var requiresPro: Bool { self == .refine || self == .instruction || self == .suggestReplies }
    var choiceTitle: String { requiresPro ? details.title + " · Pro" : details.title }
    var needsProse: Bool { requiresPro || self == .translate || self == .translateNow || self == .readAloud || self == .handwriting }

    static func defaults(wide: Bool) -> [Self] {
        wide ? [.saved, .handwriting, .hide, .refine, .translate] : [.saved, .hide, .refine, .translate]
    }

    static func capacity(wide: Bool) -> Int { wide ? 5 : 4 }

    // Preserve custom positions as far as possible when the three tools merge.
    static func migrate(_ ids: [String], wide: Bool) -> [Self] {
        guard ids.count <= capacity(wide: wide), Set(ids).count == ids.count else { return defaults(wide: wide) }
        var result: [Self] = []
        for id in ids {
            if id == "aloud" || id == "reader" {
                if !ids.contains("translate") && !result.contains(.translate) { result.append(.translate) }
            } else if let action = Self(rawValue: id) {
                result.append(action)
            } else { return defaults(wide: wide) }
        }
        return result
    }

    private static func key(wide: Bool) -> String { wide ? "wideToolbarActions" : "toolbarActions" }

    static func load(wide: Bool, from store: UserDefaults = .standard) -> [Self] {
        let name = key(wide: wide)
        guard let ids = store.stringArray(forKey: name) else { return defaults(wide: wide) }
        // Reset used to persist the old defaults. A later deliberate removal must stick.
        let previous = defaults(wide: wide).filter { $0 != .refine }.map(\.rawValue)
        let released = defaults(wide: wide).map { $0 == .refine ? "aloud" : $0.rawValue }
        if (ids == released || ids == previous) && !store.bool(forKey: name + ".custom") {
            store.removeObject(forKey: name)
            return defaults(wide: wide)
        }
        return migrate(ids, wide: wide)
    }

    static func save(_ actions: [Self], wide: Bool, to store: UserDefaults = .standard) {
        let name = key(wide: wide)
        store.set(true, forKey: name + ".custom")
        store.set(actions.map(\.rawValue), forKey: name)
    }
}

final class ToolbarEditor: KeyboardToolPanel {
    private let defaults: [ToolbarAction]
    private var slots: [ToolbarAction?]
    private var selected: Int
    private let changed: ([ToolbarAction]) -> Void
    private let remove = UIButton(type: .system)
    private var positions = [UIButton]()
    private var choices = [ToolbarAction: UIButton]()

    init(wide: Bool, actions: [ToolbarAction], initial: ToolbarAction?, changed: @escaping ([ToolbarAction]) -> Void,
         close: @escaping () -> Void) {
        defaults = ToolbarAction.defaults(wide: wide)
        slots = (0..<ToolbarAction.capacity(wide: wide)).map { actions.indices.contains($0) ? actions[$0] : nil }
        selected = slots.firstIndex(of: initial) ?? 0
        self.changed = changed
        super.init(title: "Customize Toolbar", closeLabel: "Close toolbar editor", close: close)
        TranslationButton.installHeaderButton(remove, image: "trash", in: self, leading: false)
        remove.accessibilityLabel = "Remove button"
        remove.addAction(UIAction { [weak self] _ in self?.assign(nil) }, for: .touchUpInside)

        let strip = UIStackView()
        strip.spacing = 4
        strip.distribution = .fillEqually
        strip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(strip)
        let mark = UIImageView(image: UIImage(named: "MBoardMark"))
        let logo = UIView()
        logo.addSubview(mark)
        mark.translatesAutoresizingMaskIntoConstraints = false
        mark.contentMode = .scaleAspectFit
        mark.layer.cornerRadius = 6
        mark.clipsToBounds = true
        NSLayoutConstraint.activate([mark.widthAnchor.constraint(equalToConstant: 25), mark.heightAnchor.constraint(equalToConstant: 25),
                                     mark.centerXAnchor.constraint(equalTo: logo.centerXAnchor), mark.centerYAnchor.constraint(equalTo: logo.centerYAnchor)])
        strip.addArrangedSubview(logo)
        for index in slots.indices {
            let button = UIButton(type: .system)
            button.accessibilityIdentifier = "toolbarSlot.\(index)"
            button.addAction(UIAction { [weak self] _ in
                self?.selected = index
                self?.refresh()
            }, for: .touchUpInside)
            positions.append(button)
            strip.addArrangedSubview(button)
        }
        let mic = UIImageView(image: UIImage(systemName: "mic"))
        mic.tintColor = .secondaryLabel
        mic.contentMode = .center
        strip.addArrangedSubview(mic)

        let grid = scrollingColumn(below: strip)
        let hint = UILabel()
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.text = "Tap the left chevron to show your toolbar."
        hint.textAlignment = .center
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 0
        grid.addArrangedSubview(hint)
        var row = UIStackView()
        for action in ToolbarAction.allCases {
            if row.arrangedSubviews.isEmpty || row.arrangedSubviews.count == 3 {
                row = UIStackView()
                row.distribution = .fillEqually
                row.spacing = 6
                grid.addArrangedSubview(row)
            }
            let button = UIButton(type: .system)
            button.accessibilityIdentifier = "toolbarChoice.\(action.rawValue)"
            button.accessibilityLabel = action.choiceTitle
            button.addAction(UIAction { [weak self] _ in self?.assign(action) }, for: .touchUpInside)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
            choices[action] = button
            row.addArrangedSubview(button)
        }
        while row.arrangedSubviews.count < 3 { row.addArrangedSubview(UIView()) }
        let reset = UIButton(type: .system)
        reset.setTitle("Reset to Default", for: .normal)
        reset.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        reset.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            slots = slots.indices.map { self.defaults.indices.contains($0) ? self.defaults[$0] : nil }
            selected = 0
            save()
        }, for: .touchUpInside)
        grid.addArrangedSubview(reset)
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: leading.bottomAnchor, constant: 3),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            strip.heightAnchor.constraint(equalToConstant: 44)
        ])
        refresh()
    }

    private func assign(_ action: ToolbarAction?) {
        guard slots[selected] != action else { return }
        if let action, let other = slots.firstIndex(of: action) { slots[other] = slots[selected] }
        slots[selected] = action
        save()
    }

    private func save() {
        changed(slots.compactMap { $0 })
        refresh()
    }

    private func refresh() {
        remove.isEnabled = slots[selected] != nil
        for (index, button) in positions.enumerated() {
            let action = slots[index]
            var config = index == selected ? UIButton.Configuration.filled() : .gray()
            config.image = action?.image ?? UIImage(systemName: "plus")
            config.contentInsets = .zero
            config.cornerStyle = .medium
            button.configuration = config
            button.accessibilityLabel = "Slot \(index + 1), \(action?.details.title ?? "Add button")"
            button.accessibilityTraits = index == selected ? [.button, .selected] : .button
        }
        for (action, button) in choices {
            let current = slots[selected] == action
            var config = UIButton.Configuration.tinted()
            config.baseForegroundColor = current ? .systemBlue : .label
            config.background.backgroundColor = current ? UIColor.systemBlue.withAlphaComponent(0.15) : .tertiarySystemFill
            config.image = action.image
            config.imagePlacement = .top
            config.imagePadding = 5
            config.titleAlignment = .center
            config.contentInsets = .init(top: 6, leading: 3, bottom: 6, trailing: 3)
            config.titleLineBreakMode = .byWordWrapping
            config.title = action.choiceTitle
            config.titleTextAttributesTransformer = .init { attributes in
                var result = attributes
                result.font = .preferredFont(forTextStyle: .footnote)
                return result
            }
            button.configuration = config
            button.accessibilityTraits = current ? [.button, .selected] : .button
        }
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }
}
