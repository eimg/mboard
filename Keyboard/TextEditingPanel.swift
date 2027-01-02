import UIKit

final class TextEditingPanel: KeyboardToolPanel {
    enum Action {
        case move(TextMovement), copy, delete, paste, undo
    }

    var onAction: ((Action) -> Void)?
    var task: Task<Void, Never>?
    var cancelRequested = false
    var writing = false
    var unavailableAt: HostContext?
    private(set) var pasteAnchor: HostContext?
    private let pasteRequest = PreviewPaste()
    private var pasteTimeout: Task<Void, Never>?
    private var deferredPaste: (() -> Void)?
    var suspended = false {
        didSet {
            if !suspended, let deliver = deferredPaste {
                deferredPaste = nil
                deliver()
            }
        }
    }
    var busy: Bool { task != nil || pasteAnchor != nil }
    private var progress: Task<Void, Never>?
    private var feedback: Task<Void, Never>?
    private let undo = UIButton(type: .system)
    private let titleStack = UIStackView()
    private let notice = UILabel()
    private let accessHint = "Copy All နဲ့ Paste အတွက် Full Access ဖွင့်ပါ။"
    private static let keyHeight: CGFloat = 44
    private static let rowSpacing: CGFloat = 5
    private let pad = UIStackView()
    private let actions = UIStackView()
    private lazy var grid = scrollingColumn(below: leading)
    private var undoDeleteButton = UIButton()
    private var navigation = [UIButton]()
    private var copyButton = UIButton()
    private var deleteButton = UIButton()
    private var pasteButton = UIButton()
    private var sideWidth: NSLayoutConstraint!

    init(theme: KeyboardTheme, close: @escaping () -> Void) {
        super.init(title: "Text editing", closeLabel: "Close text editing", close: close)
        heading.minimumScaleFactor = 0.3
        leading.accessibilityHint = "Return to the typing keyboard."
        undo.accessibilityLabel = "Undo"
        undo.accessibilityIdentifier = "editing.undo"
        undo.addAction(UIAction { [weak self] _ in self?.onAction?(.undo) }, for: .touchUpInside)
        TranslationButton.installHeaderButton(undo, image: "arrow.uturn.backward", in: self, leading: false)

        // Only this panel needs a second line between its header buttons.
        titleStack.axis = .vertical
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.addArrangedSubview(heading)
        addSubview(titleStack)
        NSLayoutConstraint.activate([
            titleStack.leadingAnchor.constraint(equalTo: leading.trailingAnchor, constant: 6),
            titleStack.trailingAnchor.constraint(equalTo: undo.leadingAnchor, constant: -6),
            titleStack.centerYAnchor.constraint(equalTo: leading.centerYAnchor)
        ])

        grid.isLayoutMarginsRelativeArrangement = true
        grid.insetsLayoutMarginsFromSafeArea = false
        grid.layoutMargins = .zero
        notice.numberOfLines = 0
        notice.textAlignment = .center
        notice.font = .preferredFont(forTextStyle: .footnote)
        notice.adjustsFontForContentSizeCategory = true
        notice.isHidden = true
        grid.addArrangedSubview(notice)
        grid.addArrangedSubview(pad)
        let palette = theme.palette
        let nav = UIStackView()
        nav.axis = .vertical
        nav.distribution = .fillEqually
        nav.spacing = Self.rowSpacing
        pad.axis = .vertical
        pad.spacing = 6
        pad.semanticContentAttribute = .forceLeftToRight
        pad.addArrangedSubview(nav)
        pad.addArrangedSubview(actions)
        sideWidth = actions.widthAnchor.constraint(equalTo: pad.widthAnchor, multiplier: 0.30)

        func key(_ label: String, _ hint: String, _ id: String, _ action: Action,
                 symbol: String? = nil, destructive: Bool = false) -> UIButton {
            let button = UIButton(type: .system)
            button.overrideUserInterfaceStyle = theme.style
            var config = UIButton.Configuration.filled()
            config.background.cornerRadius = 10
            config.cornerStyle = .fixed
            config.contentInsets = .init(top: 5, leading: 3, bottom: 5, trailing: 3)
            config.titleAlignment = .center
            config.titleLineBreakMode = .byWordWrapping
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { original in
                var result = original
                result.font = UIFont.preferredFont(forTextStyle: .subheadline)
                return result
            }
            if let symbol { config.image = UIImage(systemName: symbol) }
            else { config.title = label }
            config.baseForegroundColor = destructive ? .systemRed : (palette.customInk ?? .label)
            config.baseBackgroundColor = palette.letter
            button.configuration = config
            button.titleLabel?.numberOfLines = 0
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.configurationUpdateHandler = { button in
                button.configuration?.baseBackgroundColor = button.isHighlighted ? palette.pressed : palette.letter
            }
            button.accessibilityIdentifier = "editing." + id
            button.accessibilityLabel = label
            button.accessibilityHint = hint
            let height = button.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.keyHeight)
            height.priority = .init(999)
            height.isActive = true
            button.addAction(UIAction { [weak self] _ in self?.onAction?(action) }, for: .touchUpInside)
            return button
        }
        func movement(_ move: TextMovement, _ name: String, _ hint: String, _ symbol: String? = nil) -> UIButton {
            let button = key(name, hint, move.rawValue, .move(move), symbol: symbol)
            navigation.append(button)
            return button
        }
        func fill(_ row: UIStackView, _ buttons: [UIButton]) {
            row.semanticContentAttribute = .forceLeftToRight
            row.distribution = .fillEqually
            row.spacing = Self.rowSpacing
            for button in buttons { row.addArrangedSubview(button) }
        }
        func row(_ buttons: [UIButton]) {
            let line = UIStackView()
            fill(line, buttons)
            nav.addArrangedSubview(line)
        }
        row([movement(.lineStart, "Line start", "Move to the beginning of this line between line breaks."),
             movement(.lineEnd, "Line end", "Move to the end of this line before the next line break.")])
        row([movement(.previousWord, "Previous word", "Move back a word or written Myanmar syllable.", "chevron.left.2"),
             movement(.left, "Cursor left", "Move back one character or Myanmar stack.", "chevron.left"),
             movement(.right, "Cursor right", "Move forward one character or Myanmar stack.", "chevron.right"),
             movement(.nextWord, "Next word", "Move forward a word or written Myanmar syllable.", "chevron.right.2")])
        row([movement(.textStart, "Text start", "Move to the start of the field."),
             movement(.textEnd, "Text end", "Move to the end of the field.")])
        copyButton = key("Copy All", "Copy the entire field and return to this cursor.", "copy", .copy)
        pasteButton = key("Paste", "Insert plain text from the clipboard here.", "paste", .paste)
        deleteButton = key("Delete All", "Delete the entire field immediately after checking it.", "delete", .delete, destructive: true)
        undoDeleteButton = key("Undo Delete All", "Restore the deleted text.", "undoDelete", .undo)
        undoDeleteButton.configurationUpdateHandler = nil
        undoDeleteButton.configuration?.baseBackgroundColor = .systemBlue
        undoDeleteButton.configuration?.baseForegroundColor = .white
        undoDeleteButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { original in
            var result = original
            result.font = UIFont.preferredFont(forTextStyle: .headline)
            return result
        }
        undoDeleteButton.isHidden = true
        fill(actions, [copyButton, pasteButton, deleteButton, undoDeleteButton])
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    override func layoutSubviews() {
        let wide = bounds.width >= 540 && bounds.height < 265
        let stackLabels = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        // Keep the last row in reach on landscape phones. Long or scaled
        // messages stay in the scrolling column with full Myanmar spacing.
        let inline = wide && notice.text == accessHint && traitCollection.preferredContentSizeCategory <= .large
        if inline && notice.superview !== titleStack {
            notice.removeFromSuperview()
            titleStack.addArrangedSubview(notice)
        } else if !inline, notice.superview === titleStack {
            notice.removeFromSuperview()
            grid.insertArrangedSubview(notice, at: 0)
        }
        if sideWidth.isActive != wide {
            sideWidth.isActive = wide
            pad.axis = wide ? .horizontal : .vertical
        }
        if (actions.axis == .vertical) != (wide || stackLabels) {
            actions.axis = wide || stackLabels ? .vertical : .horizontal
        }
        // Add up to ten points to the shared six-point header gap.
        // Reserve the full tap targets when the keyboard is short.
        let navHeight = 3 * Self.keyHeight + 2 * Self.rowSpacing
        let padHeight = wide ? navHeight : navHeight + pad.spacing + Self.keyHeight
        var room = bounds.height - TranslationButton.contentTop - padHeight
        if !inline && !notice.isHidden {
            let size = CGSize(width: max(1, bounds.width - 20), height: .greatestFiniteMagnitude)
            room -= ceil(notice.sizeThatFits(size).height)
            let gap = min(6, max(2, room - 1))
            if grid.spacing != gap { grid.spacing = gap }
            room -= gap
        }
        let inset = min(10, max(0, room - 2))
        if grid.layoutMargins.top != inset { grid.layoutMargins.top = inset }
        super.layoutSubviews()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            notice.font = .preferredFont(forTextStyle: .footnote)
            notice.setMyanmarAwareText(notice.text)
            setNeedsLayout()
        }
    }

    func message(_ text: String?) {
        notice.setMyanmarAwareText(text)
        notice.isHidden = text == nil
        setNeedsLayout()
        if let text {
            (grid.superview as? UIScrollView)?.setContentOffset(.zero, animated: false)
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    func update(at context: HostContext, hasText: Bool, access: Bool, undoHint: String?, undoDeletion: Bool = false) {
        guard !busy else { return }
        let selected = context.selection?.isEmpty == false
        if unavailableAt != context { unavailableAt = nil }
        let restore = undoDeletion && undoHint != nil && !selected && !hasText
        let reveal = restore && undoDeleteButton.isHidden
        for button in [copyButton, pasteButton, deleteButton] { button.isHidden = restore }
        undoDeleteButton.isHidden = !restore
        undo.isEnabled = undoHint != nil
        undo.accessibilityHint = undoHint ?? "Only the latest verified MBoard edit can be undone."
        for button in navigation { button.isEnabled = !selected && hasText }
        copyButton.isEnabled = !selected && hasText && access
        deleteButton.isEnabled = !selected && hasText && unavailableAt == nil
        pasteButton.isEnabled = !selected && access && (!hasText || context.before != nil || context.after != nil)
        let hint: String?
        if selected { hint = "စာထဲမှာ တစ်ချက်တို့ပြီး cursor ချပါ။" }
        else if restore { hint = nil }
        else if unavailableAt != nil { hint = "စာအားလုံးကို တစ်ကြိမ်တည်း စစ်ဆေးနိုင်မှ ဖျက်နိုင်ပါတယ်။ စာအရှည် ကန့်သတ်ချက်မှာ ၄၀၉၆ UTF-16 units ဖြစ်ပါတယ်။" }
        else if !access { hint = accessHint }
        else { hint = nil }
        if notice.text != hint { message(hint) }
        if reveal {
            layoutIfNeeded()
            if let scroll = grid.superview as? UIScrollView {
                scroll.scrollRectToVisible(undoDeleteButton.convert(undoDeleteButton.bounds, to: scroll), animated: false)
            }
            UIAccessibility.post(notification: .layoutChanged, argument: undoDeleteButton)
        }
    }

    // A system Paste permission sheet can temporarily deactivate the host.
    // Only resume the same request, with an unchanged clipboard revision.
    func requestPaste(at anchor: HostContext, deliver: @escaping (String?) -> Void) {
        begin("Pasting…")
        pasteAnchor = anchor
        let revision = UIPasteboard.general.changeCount
        pasteTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self else { return }
            finish()
            deliver(nil)
        }
        pasteRequest.load(UIPasteboard.general.itemProviders, reportChange: true) { [weak self] text in
            guard let self else { return }
            let complete = { [weak self] in
                guard let self, pasteAnchor == anchor else { return }
                finish()
                deliver(UIPasteboard.general.changeCount == revision ? text : nil)
            }
            if suspended { deferredPaste = complete }
            else { complete() }
        }
    }

    func begin(_ title: String) {
        if notice.text != accessHint { message(nil) }
        cancelRequested = false
        undo.isEnabled = false
        for button in navigation + [copyButton, deleteButton, pasteButton] { button.isEnabled = false }
        pad.isUserInteractionEnabled = false
        leading.accessibilityHint = "Cancel and return to typing after checking the cursor."
        progress = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, !writing, !cancelRequested else { return }
            heading.text = title
            undo.configuration?.showsActivityIndicator = true
            UIAccessibility.post(notification: .announcement, argument: title)
        }
    }

    func beginWrite() {
        writing = true
        leading.isEnabled = false
        heading.text = "Deleting…"
    }

    func finish() {
        progress?.cancel()
        task = nil
        pasteTimeout?.cancel()
        pasteRequest.cancel()
        deferredPaste = nil
        pasteAnchor = nil
        writing = false
        leading.isEnabled = true
        leading.accessibilityHint = "Return to the typing keyboard."
        heading.text = "Text editing"
        undo.configuration?.showsActivityIndicator = false
        pad.isUserInteractionEnabled = true
    }

    func copied() {
        feedback?.cancel()
        copyButton.configuration?.title = nil
        copyButton.configuration?.image = UIImage(systemName: "checkmark")
        copyButton.accessibilityLabel = "Copied"
        UIAccessibility.post(notification: .announcement, argument: "Copied")
        feedback = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled else { return }
            self?.copyButton.configuration?.image = nil
            self?.copyButton.configuration?.title = "Copy All"
            self?.copyButton.accessibilityLabel = "Copy All"
        }
    }

    func retire() {
        pasteRequest.cancel()
        pasteTimeout?.cancel()
        deferredPaste = nil
        if !writing { task?.cancel() }
        progress?.cancel()
        feedback?.cancel()
    }
}
