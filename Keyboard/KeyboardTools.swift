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

/// Keep the keyboard backdrop visible, including the space around the system globe.
class KeyboardToolPanel: UIView {
    let heading = UILabel()
    let leading = UIButton(type: .system)

    init(title: String, closeLabel: String, standardHeader: Bool = true, close: @escaping () -> Void) {
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        leading.accessibilityLabel = closeLabel
        leading.addAction(UIAction(identifier: .init("dismissPanel")) { _ in close() }, for: .touchUpInside)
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
            heading.leadingAnchor.constraint(equalTo: leading.trailingAnchor, constant: 6),
            heading.centerXAnchor.constraint(equalTo: centerXAnchor),
            heading.centerYAnchor.constraint(equalTo: leading.centerYAnchor)
        ])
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
        let done = UIButton(type: .system)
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
    private var columns = 1
    private var measuredCategory: UIContentSizeCategory?
    private let table = UITableView(frame: .zero, style: .plain)
    private let notice = UILabel()
    private var pasteButton: UIPasteControl?
    // A menu or button can outlive the preview that created it.
    private var previewID: UUID?
    private var reviewing: Bool { previewID != nil }
    private let pasteRequest = PreviewPaste()
    private let undoButton = UIButton(type: .system)
    var undoInsertion: ((UUID) -> Void)?
    var undoID: UUID? { didSet { updateHeader() } }

    private func updateHeader() {
        let showUndo = !reviewing && undoID != nil
        heading.isHidden = showUndo
        undoButton.isHidden = !showUndo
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
            undoButton.widthAnchor.constraint(equalToConstant: 100),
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
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
            let config = UIPasteControl.Configuration()
            config.displayMode = .iconOnly
            config.cornerStyle = .capsule
            config.baseForegroundColor = .label
            config.baseBackgroundColor = .secondarySystemFill
            let paste = UIPasteControl(configuration: config)
            paste.target = self
            paste.accessibilityLabel = "Paste to save"
            TranslationButton.positionHeaderControl(paste, in: self, leading: false)
            pasteButton = paste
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
        updateHeader()
        pasteButton?.isHidden = review
        heading.text = review ? "Preview" : "Saved Text"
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
                table.reloadData()
            }
        } catch {
            setPage(review: false)
            revealID = nil
            snapshot = nil
            table.reloadData()
            return message("Couldn’t open Saved Text.")
        }
        if items.isEmpty {
            let message = writable ? """
                စာတိုများကို မှတ်သားထားရန်အတွက်
                Paste လုပ်ပါ၊ သို့မဟုတ်
                MBoard App → Settings → Saved\u{00A0}Text တွင်\u{00A0}စီမံပါ။
                """ : """
                စာတိုများကို မှတ်သားထားရန်အတွက်
                MBoard App → Settings → Saved\u{00A0}Text တွင်\u{00A0}စီမံပါ။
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
        let next = UIDevice.current.userInterfaceIdiom == .pad && bounds.width >= KeyboardPanelLayout.wideWidth
            && !category.isAccessibilityCategory ? 2 : 1
        let reflow = columns != next || measuredCategory != category
        guard reflow || revealID != nil else { return }
        let first = table.indexPathsForVisibleRows?.min().map { $0.row * columns }
        if reflow {
            measuredCategory = category
            columns = next
            table.reloadData()
        }
        if let id = revealID {
            // The table may have just replaced a preview or the empty message.
            content.layoutIfNeeded()
            revealID = nil
            if let index = items.firstIndex(where: { $0.id == id }) {
                table.scrollToRow(at: IndexPath(row: index / columns, section: 0), at: .top, animated: false)
            }
        } else if let first, first > 0, !items.isEmpty {
            table.scrollToRow(at: IndexPath(row: min(first, items.count - 1) / columns, section: 0),
                              at: .top, animated: false)
        }
    }

    private var rowCount: Int { (items.count + columns - 1) / columns }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.isEmpty ? 0 : rowCount + 1
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row == rowCount {
            let identifier = "hint." + traitCollection.preferredContentSizeCategory.rawValue
            return tableView.dequeueReusableCell(withIdentifier: identifier) ?? hintCell(identifier)
        }
        let start = indexPath.row * columns
        let count = min(columns, items.count - start)
        let identifier = "saved.\(columns).\(count)"
        let row = tableView.dequeueReusableCell(withIdentifier: identifier) as? Row
            ?? Row(identifier: identifier, count: count, columns: columns)
        for (offset, card) in row.cards.enumerated() {
            card.configure(items[start + offset], panel: self)
        }
        return row
    }

    private func hintCell(_ identifier: String) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: identifier)
        cell.backgroundColor = .clear
        cell.selectionStyle = .none
        let hint = UILabel()
        hint.accessibilityIdentifier = "savedTextHint"
        hint.numberOfLines = 0
        hint.textColor = .secondaryLabel
        let font = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traitCollection)
        hint.attributedText = NSAttributedString(
            string: "ထည့်ရန် တို့ပါ။ ကြည့်ရန် ဖိထားပါ။\nပြင်ရန် MBoard App Settings ကို ကြည့်ပါ။",
            attributes: [.font: font, .paragraphStyle: MyanmarTypography.paragraph(font, alignment: .center)]
        )
        hint.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(hint)
        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            hint.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
            hint.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
            hint.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor)
        ])
        return cell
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
            if count < columns { row.addArrangedSubview(UIView()) }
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
        private var item: SavedText?

        override init(frame: CGRect) {
            super.init(frame: frame)
            var style: UIButton.Configuration
            if #available(iOS 26, *) {
                style = .glass()
            } else {
                style = .gray()
            }
            style.cornerStyle = .fixed
            style.background.cornerRadius = 14
            style.contentInsets = .zero
            configuration = style
            pin.preferredSymbolConfiguration = .init(textStyle: .caption1)
            pin.setContentHuggingPriority(.required, for: .horizontal)
            let labels = UIStackView(arrangedSubviews: [heading, body])
            labels.axis = .vertical
            labels.spacing = 4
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
            accessibilityHint = "Insert saved text. Hold to preview."
            addTarget(self, action: #selector(tap), for: .touchUpInside)
            addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(hold)))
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

        @objc private func tap() {
            if let item { panel?.insertSavedItem(item) }
        }

        @objc private func hold(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { _ = preview() }
        }

        private func preview() -> Bool {
            guard let item, let panel, panel.canUse(item) else { return false }
            panel.review(item, adding: false)
            return true
        }
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard writable, current(), !reviewing else { return }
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

    private func review(_ item: SavedText, adding: Bool) {
        guard current() else { return }
        setPage(review: true)
        let preview = TranslationResultScroll()
        preview.result = item.text
        preview.label.accessibilityIdentifier = "savedTextPreview"
        content.addArrangedSubview(preview)
        guard writable, let previewID else { return }
        let actions = UIStackView()
        actions.spacing = 12
        actions.distribution = .fillEqually
        content.addArrangedSubview(KeyboardPanelLayout.actionRow(actions, maximum: adding ? 240 : 480))
        func action(_ title: String, destructive: Bool = false, perform: @escaping () -> Void) -> UIButton {
            let button = TranslationButton.make(title, identifier: title, style: .action(destructive: destructive))
            button.addAction(UIAction { _ in perform() }, for: .touchUpInside)
            actions.addArrangedSubview(button)
            return button
        }
        if adding {
            _ = action("Save") { [weak self] in
                guard let self else { return }
                save(items + [item], from: previewID, reveal: item.id)
            }
        } else {
            let delete = action("Delete", destructive: true) {}
            delete.showsMenuAsPrimaryAction = true
            delete.menu = UIMenu(children: [UIAction(title: "Delete saved text", attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                save(items.filter { $0.id != item.id }, from: previewID)
            }])
            _ = action(item.pinned ? "Unpin" : "Pin") { [weak self] in
                guard let self else { return }
                var changed = item
                changed.pinned.toggle()
                save(items.map { $0.id == item.id ? changed : $0 }, from: previewID, reveal: item.id)
            }
        }
    }

    private func save(_ next: [SavedText], from previewID: UUID, reveal id: UUID? = nil) {
        guard self.previewID == previewID, writable, current() else { return }
        do {
            try store.save(next, replacing: items)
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
