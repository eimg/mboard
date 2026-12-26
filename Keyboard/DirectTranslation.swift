import SwiftUI
import UIKit
import Translation

/// A target switch can reuse the intermediate text, join an in-flight pass,
/// or restart a failed pass. Only the last case needs a new task identity.
struct EnglishPass {
    var text: String?
    var failure: String?
    private(set) var attempt = 0

    @MainActor
    static func translate(_ source: String, directory: URL, using translator: OfflineTranslator = .shared, direction: OfflineTranslator.Target = .english,
                          progress: Progress? = nil, current: () -> Bool, releaseMemory: () async -> Void) async throws -> String {
        do {
            return try await translator.translate(source, directory: directory, target: direction, progress: progress)
        } catch OfflineTranslator.Failure.memory {
            // The actor has unwound the first pass. Give UIKit and WebKit a
            // chance to drop detached resources before checking the same limits.
            guard !Task.isCancelled, current() else { throw CancellationError() }
            await releaseMemory()
            try await Task.sleep(for: .milliseconds(150))
            guard current() else { throw CancellationError() }
            return try await translator.translate(source, directory: directory, target: direction, progress: progress)
        }
    }

    mutating func retryIfFailed() {
        guard failure != nil else { return }
        failure = nil
        attempt += 1
    }
}

enum TranslationTypography {
    static func paragraph(_ font: UIFont, alignment: NSTextAlignment) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.minimumLineHeight = ceil(font.pointSize * 1.7)
        style.lineSpacing = ceil(font.pointSize * 0.25)
        return style
    }

    static func containsMyanmar(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x1000...0x109F).contains($0.value) }
    }
}

/// The system font falls back to Myanmar glyphs whose ink extends beyond
/// its line box. Center the visible title and keep room for stacked marks.
private final class MyanmarTranslationButton: UIButton {
    var titleOffset: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let label = titleLabel else { return }
        label.textAlignment = .center
        label.frame = bounds.insetBy(dx: 9, dy: 0).offsetBy(dx: 0, dy: titleOffset)
    }
}

struct TranslationButton: UIViewRepresentable {
    enum Style: Equatable { case primary, review(TranslationAction), action(destructive: Bool) }
    let title: String
    let identifier: String
    let style: Style
    let action: () -> Void

    // Match the containing app's sheet toolbar without presenting another
    // sheet from the keyboard. Use unadorned SF Symbols inside native glass.
    static let headerSideInset: CGFloat = 16
    static let headerTopInset: CGFloat = 12
    static let headerButtonSize: CGFloat = 44
    static let contentTop = headerTopInset + headerButtonSize + 6
    static let titleInset = headerSideInset + headerButtonSize + 6

    static func installHeaderButton(_ button: UIButton, image: String, in panel: UIView, leading: Bool) {
        configureHeaderButton(button, image: image)
        positionHeaderControl(button, in: panel, leading: leading)
    }

    static func configureHeaderButton(_ button: UIButton, image: String) {
        if #available(iOS 26, *) {
            var config = UIButton.Configuration.glass()
            config.cornerStyle = .capsule
            config.baseForegroundColor = .label
            config.contentInsets = .zero
            config.preferredSymbolConfigurationForImage = .init(pointSize: 17, weight: .medium, scale: .medium)
            config.image = UIImage(systemName: image)
            button.configuration = config
        } else if button.buttonType != .close {
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = .label
            config.contentInsets = .zero
            config.preferredSymbolConfigurationForImage = .init(pointSize: 17, weight: .regular, scale: .medium)
            config.image = UIImage(systemName: image)
            button.configuration = config
        }
    }

    static func positionHeaderControl(_ button: UIView, in panel: UIView, leading: Bool) {
        button.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(button)
        NSLayoutConstraint.activate([
            leading ? button.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: headerSideInset)
                    : button.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -headerSideInset),
            button.topAnchor.constraint(equalTo: panel.topAnchor, constant: headerTopInset),
            button.widthAnchor.constraint(equalToConstant: headerButtonSize),
            button.heightAnchor.constraint(equalToConstant: headerButtonSize)
        ])
    }

    static func installCopy(_ button: UIButton, in panel: UIView) {
        installHeaderButton(button, image: "doc.on.doc", in: panel, leading: false)
    }

    static func installClose(in panel: UIView, identifier: String = "cancelTranslation",
                             action: @escaping (UIButton) -> Void) {
        let button = UIButton(type: .close)
        button.accessibilityLabel = "Close translation"
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { [weak button] _ in
            if let button { action(button) }
        }, for: .touchUpInside)
        installHeaderButton(button, image: "xmark", in: panel, leading: true)
    }

    static func make(_ title: String, identifier: String, style: Style) -> UIButton {
        var config: UIButton.Configuration
        if #available(iOS 26, *), style != .primary {
            config = .glass()
        } else {
            config = .gray()
        }
        config.baseForegroundColor = style == .review(.replace) || style == .action(destructive: true) ? .systemRed : .systemBlue
        config.cornerStyle = .capsule
        let titleFont: UIFont
        switch style {
        case .review, .action:
            // Fill the existing action row without taking height from the result.
            config.buttonSize = .medium
            config.contentInsets = .init(top: 0, leading: 9, bottom: 0, trailing: 9)
            config.background.backgroundInsets = .zero
            titleFont = .systemFont(ofSize: 15, weight: .medium)
        case .primary:
            config.buttonSize = .small
            config.background.backgroundInsets = .init(top: 4, leading: 0, bottom: 4, trailing: 0)
            titleFont = .systemFont(ofSize: 14)
        }
        config.titleAlignment = .center
        let myanmar = TranslationTypography.containsMyanmar(title)
        config.titleLineBreakMode = myanmar ? .byClipping : .byWordWrapping
        let button = myanmar ? MyanmarTranslationButton(type: .system) : UIButton(type: .system)
        button.configuration = config
        if myanmar {
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.6
            button.titleLabel?.baselineAdjustment = .alignCenters
        }
        button.configurationUpdateHandler = { button in
            // Reserve enough room for the preview even on compact keyboards.
            let font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
                for: titleFont, maximumPointSize: 19, compatibleWith: button.traitCollection)
            let text = NSAttributedString(string: title, attributes: [.font: font])
            if let button = button as? MyanmarTranslationButton {
                let line = CTLineCreateWithAttributedString(text)
                let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                button.titleOffset = ink.midY - (font.ascender + font.descender) / 2
            }
            button.configuration?.attributedTitle = AttributedString(text)
        }
        button.updateConfiguration()
        button.accessibilityIdentifier = identifier
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    func makeUIView(context: Context) -> UIButton {
        Self.make(title, identifier: identifier, style: style)
    }

    func updateUIView(_ button: UIButton, context: Context) {
        // Reusing the identifier replaces the previous handler after a target switch.
        button.addAction(UIAction(identifier: .init(identifier)) { _ in action() }, for: .touchUpInside)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(44, size.height))
    }
}

enum TranslationAction { case replace, append }

enum KeyboardPanelLayout {
    static let wideWidth: CGFloat = 680
    static let readingWidth: CGFloat = 760
    static let libraryWidth: CGFloat = 956 // 920 points of cards plus the two 18-point margins.

    static func center(_ view: UIView, in guide: UILayoutGuide, maximum: CGFloat) {
        let fill = view.widthAnchor.constraint(equalTo: guide.widthAnchor)
        if UIDevice.current.userInterfaceIdiom == .pad {
            fill.priority = UILayoutPriority(999)
            view.widthAnchor.constraint(lessThanOrEqualToConstant: maximum).isActive = true
        }
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            view.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor), fill
        ])
    }

    /// Keep the row's full height and use spare tablet width as symmetric margins.
    static func actionRow(_ actions: UIStackView, maximum: CGFloat) -> UIView {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return actions }
        let container = UIView()
        actions.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(actions)
        center(actions, in: container.safeAreaLayoutGuide, maximum: maximum)
        NSLayoutConstraint.activate([
            actions.topAnchor.constraint(equalTo: container.topAnchor),
            actions.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }
}

extension TranslationButton {
    static func editActions(canReplace: Bool, confirm: @escaping (TranslationAction) -> Void) -> (UIButton, UIButton) {
        let replace = TranslationButton.make("အစားထိုးပါ", identifier: "replaceTranslation", style: .review(.replace))
        replace.isEnabled = canReplace
        replace.accessibilityHint = canReplace
            ? "Replaces the original. Undo may be unavailable."
            : "The editor did not show the entire original at once."
        replace.addAction(UIAction { _ in confirm(.replace) }, for: .touchUpInside)
        let append = TranslationButton.make("အောက်မှာထည့်ပါ", identifier: "appendTranslation", style: .review(.append))
        append.accessibilityHint = "Keeps the original and adds the preview below it."
        append.addAction(UIAction { _ in confirm(.append) }, for: .touchUpInside)
        return (replace, append)
    }
}

/// Standalone translation shortcuts keep their own native review panel.
final class TranslationReviewPanel: UIStackView {
    let preview: TranslationResultScroll
    let header = UIView()
    var confirm: ((TranslationAction) -> Void)?
    private let copyButton = UIButton(type: .system)
    private var copyFeedback: Task<Void, Never>?
    private let copyNotice = UILabel()

    private(set) var originalPreview: TranslationResultScroll?

    private let columnTitles = UIStackView()

    init(canReplace: Bool, original: String? = nil, hasLanguagePicker: Bool = false) {
        preview = TranslationResultScroll()
        super.init(frame: .zero)
        axis = .vertical
        spacing = 6
        let (replace, append) = TranslationButton.editActions(canReplace: canReplace) { [weak self] in
            self?.confirm?($0)
        }
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: TranslationButton.contentTop)
        ])
        TranslationButton.installCopy(copyButton, in: header)
        copyButton.accessibilityIdentifier = "copyTranslation"
        copyButton.accessibilityLabel = "Copy translation"
        copyButton.addAction(UIAction { [weak self] _ in self?.copyResult() }, for: .touchUpInside)
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = .init(top: TranslationButton.contentTop, leading: 18, bottom: 8, trailing: 18)
        let actions = UIStackView(arrangedSubviews: [replace, append])
        actions.spacing = 12
        // When both labels need to shrink, share the space in proportion
        // to the Burmese titles instead of clipping the longer one.
        append.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
        let equalWidths = replace.widthAnchor.constraint(equalTo: append.widthAnchor)
        equalWidths.priority = .defaultHigh - 1
        equalWidths.isActive = true
        replace.widthAnchor.constraint(greaterThanOrEqualTo: append.widthAnchor, multiplier: 0.68).isActive = true
        copyNotice.isHidden = true
        copyNotice.font = .preferredFont(forTextStyle: .footnote)
        copyNotice.textAlignment = .center
        copyNotice.numberOfLines = 0
        let footer = UIStackView(arrangedSubviews: [copyNotice])
        footer.addArrangedSubview(KeyboardPanelLayout.actionRow(actions, maximum: 480))
        footer.axis = .vertical
        footer.spacing = spacing
        // Keep the keyboard backdrop continuous through the system globe row.
        if let original, UIDevice.current.userInterfaceIdiom == .pad {
            // The SwiftUI review supplies its own interactive target picker.
            columnTitles.distribution = .fillEqually
            columnTitles.isUserInteractionEnabled = false
            columnTitles.isHidden = true
            columnTitles.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(columnTitles)
            for text in ["Original", hasLanguagePicker ? nil : "Translation"] {
                let label = UILabel()
                label.text = text
                label.font = .preferredFont(forTextStyle: .headline)
                label.textAlignment = .center
                label.textColor = text == "Original" ? .secondaryLabel : .label
                columnTitles.addArrangedSubview(label)
            }
            NSLayoutConstraint.activate([
                columnTitles.leadingAnchor.constraint(equalTo: header.leadingAnchor),
                columnTitles.trailingAnchor.constraint(equalTo: header.trailingAnchor),
                columnTitles.topAnchor.constraint(equalTo: header.topAnchor, constant: TranslationButton.headerTopInset),
                columnTitles.heightAnchor.constraint(equalToConstant: TranslationButton.headerButtonSize)
            ])
            let source = TranslationResultScroll()
            source.label.accessibilityIdentifier = "translationOriginal"
            source.label.textColor = .secondaryLabel
            source.result = original
            source.isHidden = true
            originalPreview = source
            let columns = UIStackView(arrangedSubviews: [source, preview])
            columns.distribution = .fillEqually
            columns.spacing = 16
            let rule = UIView()
            rule.backgroundColor = .separator
            rule.translatesAutoresizingMaskIntoConstraints = false
            columns.addSubview(rule)
            NSLayoutConstraint.activate([
                rule.centerXAnchor.constraint(equalTo: columns.centerXAnchor),
                rule.topAnchor.constraint(equalTo: columns.topAnchor, constant: 4),
                rule.bottomAnchor.constraint(equalTo: columns.bottomAnchor, constant: -4),
                rule.widthAnchor.constraint(equalToConstant: 0.5)
            ])
            rule.isHidden = true
            divider = rule
            addArrangedSubview(columns)
        } else {
            addArrangedSubview(preview)
        }
        addArrangedSubview(footer)
    }

    private var divider: UIView?
    override func layoutSubviews() {
        if let originalPreview {
            let compact = bounds.width < KeyboardPanelLayout.wideWidth
                || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            if originalPreview.isHidden != compact {
                originalPreview.isHidden = compact
                divider?.isHidden = compact
                columnTitles.isHidden = compact
            }
        }
        super.layoutSubviews()
    }

    private func copyResult() {
        guard let result = preview.result, !result.isEmpty else { return }
        let clipboard = UIPasteboard.general
        let before = clipboard.changeCount
        clipboard.string = result
        let copied = clipboard.changeCount != before
        let message = copied ? "Translation copied" : "Couldn’t copy the translation. Try again."
        copyButton.configuration?.image = UIImage(systemName: copied ? "checkmark" : "doc.on.doc")
        copyButton.accessibilityLabel = copied ? message : "Copy translation"
        copyNotice.text = copied ? nil : message
        copyNotice.isHidden = copied
        UIAccessibility.post(notification: .announcement, argument: message)
        copyFeedback?.cancel()
        copyFeedback = Task { [weak self] in
            try? await Task.sleep(for: .seconds(copied ? 2 : 4))
            guard !Task.isCancelled, let self else { return }
            copyButton.configuration?.image = UIImage(systemName: "doc.on.doc")
            copyButton.accessibilityLabel = "Copy translation"
            copyNotice.isHidden = true
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class TranslationResultScroll: UIScrollView {
    let label = UILabel()
    var requestExpansion: (() -> Bool)?
    private var isCenteredMessage = false

    convenience init(centeredMessage: String) {
        self.init(frame: .zero)
        isCenteredMessage = true
        result = centeredMessage
    }

    private var spinner: UIActivityIndicatorView?
    private var measuredSize: CGSize = .zero
    private var measuredCategory: UIContentSizeCategory?
    var result: String? {
        get { label.text }
        set {
            guard newValue != label.text else { return }
            label.text = newValue
            measuredSize = .zero
            contentOffset = .zero
            setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentInsetAdjustmentBehavior = .never
        clipsToBounds = true
        if #available(iOS 26, *) {
            topEdgeEffect.isHidden = true
            bottomEdgeEffect.isHidden = true
        }
        label.numberOfLines = 0
        label.textAlignment = .center
        label.accessibilityIdentifier = "translationPreview"
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func showActivity() {
        let indicator = UIActivityIndicatorView(style: .medium)
        addSubview(indicator)
        indicator.startAnimating()
        spinner = indicator
        measuredSize = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let category = traitCollection.preferredContentSizeCategory
        // Keep instructions in a centered column even on wide keyboards.
        let readingInset = UIDevice.current.userInterfaceIdiom == .pad ? max(8, (bounds.width - 704) / 2) : 8
        let horizontalPadding: CGFloat = isCenteredMessage ? max(16, (bounds.width - 340) / 2) : readingInset
        guard bounds.width > 2 * horizontalPadding, bounds.height > 0,
              measuredSize != bounds.size || measuredCategory != category else { return }
        // Growing the viewport doesn't change line wrapping. Reuse the smaller
        // font's layout until the result fits and the body font can be retried.
        if measuredSize.width == bounds.width, measuredCategory == category,
           bounds.height > measuredSize.height, contentSize.height > bounds.height,
           spinner == nil {
            measuredSize = bounds.size
            return
        }
        // Scrolling changes the origin on every frame. Only measure when the
        // result, available space or Dynamic Type size changes.
        measuredSize = bounds.size
        measuredCategory = category
        let available = CGSize(width: bounds.width - 2 * horizontalPadding, height: .greatestFiniteMagnitude)
        let readingHeight = bounds.height
        let padding: CGFloat = spinner == nil ? 10 : 14
        func measure(_ style: UIFont.TextStyle, alignment: NSTextAlignment, in label: UILabel) -> CGFloat {
            let text = label.text ?? ""
            let myanmar = TranslationTypography.containsMyanmar(text)
            let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection)
            label.font = font
            label.textAlignment = alignment
            if myanmar {
                label.attributedText = NSAttributedString(string: text, attributes: [
                    .font: font, .foregroundColor: label.textColor ?? UIColor.label,
                    .paragraphStyle: TranslationTypography.paragraph(font, alignment: alignment)
                ])
            } else {
                label.text = text
            }
            return ceil(label.sizeThatFits(available).height)
        }
        func measurePassage(_ label: UILabel, style: UIFont.TextStyle) -> CGFloat {
            let height = measure(style, alignment: .center, in: label)
            if !isCenteredMessage, spinner == nil,
               label.text?.contains(where: { $0.isNewline }) == true || height > ceil(label.font.lineHeight * 2.5) {
                return measure(style, alignment: .natural, in: label)
            }
            return height
        }
        var height = measurePassage(label, style: spinner == nil ? .body : .callout)
        if spinner == nil, height + 2 * padding > readingHeight {
            height = measurePassage(label, style: .subheadline)
        }
        let indicatorHeight = spinner.map { $0.bounds.height + 8 } ?? 0
        let block = height + indicatorHeight
        contentSize = CGSize(width: bounds.width, height: max(readingHeight, block + 2 * padding))
        let top = (contentSize.height - block) / 2
        label.frame = CGRect(x: horizontalPadding, y: top + indicatorHeight, width: available.width, height: height)
        if let spinner {
            spinner.center = CGPoint(x: bounds.width / 2, y: top + spinner.bounds.height / 2)
        }
        guard contentSize.height > readingHeight else { return }
        // Measure a line in the final layout, including script-specific spacing
        // and fallback fonts. A single extra line can stay scrollable.
        let textBounds = CGRect(origin: .zero, size: available)
        let first = label.textRect(forBounds: textBounds, limitedToNumberOfLines: 1).height
        let pair = label.textRect(forBounds: textBounds, limitedToNumberOfLines: 2).height
        let lineHeight = ceil(max(label.font.lineHeight, pair - first))
        let expanding = contentSize.height - readingHeight > lineHeight && requestExpansion?() == true
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        if expanding {
            label.alpha = 0
            UIView.animate(withDuration: 0.16, delay: 0.10, options: [.allowUserInteraction]) {
                self.label.alpha = 1
            }
        }
        flashScrollIndicators()
    }
}

/// SwiftUI line spacing alone does not reserve space above and below a single line.
struct TranslationMessage: UIViewRepresentable {
    let text: String
    var style: UIFont.TextStyle = .callout
    var color: UIColor = .label

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: label.traitCollection)
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color,
            .paragraphStyle: TranslationTypography.paragraph(font, alignment: .center)
        ])
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}

private struct TranslationReview: UIViewRepresentable {
    let source: String
    let result: String
    let canReplace: Bool
    let requestExpansion: () -> Bool
    let apply: (String, TranslationAction) -> Void

    func makeUIView(context: Context) -> TranslationReviewPanel { TranslationReviewPanel(canReplace: canReplace, original: source, hasLanguagePicker: true) }

    func updateUIView(_ panel: TranslationReviewPanel, context: Context) {
        panel.preview.requestExpansion = requestExpansion
        panel.preview.result = result
        panel.confirm = { apply(result, $0) }
    }
}

/// A separate view task can expire even if Apple never supplies a session
/// or a suspended language service ignores cancellation. Each completed line
/// starts a fresh interval. No timer runs during an approved pack installation.
struct AppleTranslationWait {
    let id = UUID()
    var isSlow = false

    static func timeout(for source: String) -> Duration {
        TranslationDraft.needsSections(source) ? .seconds(45) : .seconds(15)
    }

    @MainActor
    static func observe(_ state: Binding<Self?>, source: String, current: () -> Bool,
                        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                        expired: () -> Void) async {
        guard let id = state.wrappedValue?.id else { return }
        let warning = Duration.seconds(6)
        do {
            try await sleep(warning)
            guard !Task.isCancelled, state.wrappedValue?.id == id, current() else { return }
            state.wrappedValue?.isSlow = true
            try await sleep(timeout(for: source) - warning)
            guard !Task.isCancelled, state.wrappedValue?.id == id, current() else { return }
            state.wrappedValue = nil
            expired()
        } catch { return }
    }
}

struct DirectTranslationView: View {
    @ObservedObject var voice: ReadAloud
    @Environment(\.dynamicTypeSize) private var typeSize
    let source: String
    let canReplace: Bool
    let installing: (Bool) -> Void
    @ScaledMetric(relativeTo: .callout) private var lineSpacing: CGFloat = 6
    let canRequestSetup: Bool
    let current: () -> Bool
    let releaseMemory: () async -> Void
    let requestExpansion: () -> Bool
    let apply: (String, TranslationAction) -> Void
    var workspace: WorkspaceTranslationUI?
    var englishInput = false
    @State private var target = TranslationTarget.preferred()
    // Keep only the last nonempty language list in this keyboard process.
    // Refresh after inference and recheck the actual pair on selection.
    @MainActor private static var lastCatalog: TranslationLanguages?
    @State private var languages = Self.lastCatalog ?? TranslationLanguages(supported: [])
    @State private var catalogLoaded = false
    @State private var pass = EnglishPass()
    @State private var progress = Progress(totalUnitCount: -1)
    @State private var result: String?
    @State private var error: String?
    @State private var needsModel = TranslationModel.shared?.installed != true
    @State private var needsLanguage = false
    @State private var preparing = false
    @State private var downloading = false
    @State private var appleRequest = UUID()
    @State private var wait: AppleTranslationWait?
    @State private var requested = false
    @State private var setupFailed = false

    private var languageTitle: some View {
        Group {
            if needsModel {
                Text("Translation").font(.headline)
            } else if #available(iOS 18, *) {
                let waitingForChoices = !catalogLoaded && target == .english
                    && languages.primary == [.english] && languages.more.isEmpty
                Menu {
                    let supported = languages.primary.contains(target) || languages.more.contains(target)
                    let choices = languages.choices(for: supported ? target : .english)
                    if !catalogLoaded { Text("Checking available languages…") }
                    options(choices.quick)
                    if !choices.more.isEmpty {
                        Divider()
                        Menu("More Languages") { options(choices.more) }.menuOrder(.fixed)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: target.name)
                        if waitingForChoices {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                    }.font(.headline).lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .tint(.primary)
                .menuOrder(.fixed)
                .disabled(waitingForChoices)
                .accessibilityValue(waitingForChoices ? "Checking available languages…" : "")
                .accessibilityIdentifier("translationLanguage")
                .task(id: pass.text != nil || pass.failure != nil) {
                    guard pass.text != nil || pass.failure != nil else { return }
                    let catalog = await TranslationLanguages.load()
                    guard !Task.isCancelled, current() else { return }
                    catalogLoaded = true
                    languages = catalog
                    if result != nil, target != .english { languages.installed.insert(target) }
                    if catalog.primary.count > 1 || !catalog.more.isEmpty {
                        Self.lastCatalog = languages
                    }
                }
            } else { Text("English").font(.headline) }
        }
    }

    private var standalone: some View {
        ZStack(alignment: .top) {
            if let result {
                GeometryReader { _ in
                    VStack(spacing: 0) {
                        TranslationReview(source: source, result: result, canReplace: canReplace, requestExpansion: requestExpansion, apply: apply)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if !voice.active && !voice.status.isEmpty {
                            Text(voice.status).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                        }
                    }
                }
            } else {
                VStack(spacing: 6) {
                    GeometryReader { proxy in
                        ScrollView {
                            VStack(spacing: 8) {
                                if requested || setupFailed {
                                    Text(requested ? "Open MBoard now to continue setup." : "Open MBoard → Offline Tools → Translation.")
                                } else if needsModel {
                                    Text("Offline translation needs the Burmese ↔ English model (266 MB).").font(.headline)
                                    if !canRequestSetup { Text("MBoard → Offline Tools → Translation") }
                                    Text("To share a model from MSpeech, open MSpeech once.")
                                        .font(.subheadline)
                                } else if let error = pass.failure ?? error {
                                    if TranslationTypography.containsMyanmar(error) {
                                        TranslationMessage(text: error)
                                    } else { Text(verbatim: error) }
                                    if pass.text != nil, target != .english, canRequestSetup { setupButton }
                                } else if wait?.isSlow == true {
                                    ProgressView()
                                    Text("Still waiting for \(target.name) translation…")
                                        .accessibilityIdentifier("translationSlow")
                                } else if preparing {
                                    ProgressView()
                                    Text(downloading ? "Installing \(target.name)…" : "Preparing \(target.name)…")
                                        .accessibilityIdentifier("translationInstalling")
                                } else if needsLanguage {
                                    Text("Download English and \(target.name) for offline translation?")
                                } else {
                                    if pass.text == nil && TranslationDraft.needsSections(source) {
                                        ProgressView(progress).progressViewStyle(.linear)
                                            .padding(.horizontal, 24)
                                    } else {
                                        ProgressView()
                                    }
                                    TranslationMessage(text: "ဘာသာပြန်နေသည်…")
                                        .accessibilityIdentifier("translationProgress")
                                }
                            }
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .lineSpacing(lineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                        }
                    }
                    if !requested && !setupFailed, let primaryAction {
                        HStack(spacing: 12) {
                            if target != .english, pass.text != nil, error != nil || needsLanguage {
                                TranslationButton(title: "အင်္ဂလိပ်လို ကြည့်မည်", identifier: "showEnglishTranslation", style: .primary) {
                                    select(.english, remember: false)
                                }
                            }
                            primaryAction.id(primaryAction.identifier)
                        }
                        .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 480 : .infinity)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, TranslationButton.contentTop)
                .padding(.bottom, 8)
            }
            GeometryReader { geometry in
                let split = result != nil && UIDevice.current.userInterfaceIdiom == .pad
                    && geometry.size.width >= KeyboardPanelLayout.wideWidth && !typeSize.isAccessibilitySize
                HStack(spacing: 4) {
                    languageTitle
                    if let result, target == .english || SystemReading.voice(target.rawValue) != nil {
                        Button {
                            if voice.active { voice.stop() }
                            else { voice.start(result, target: target.rawValue, current: current, prepare: releaseMemory) }
                        } label: {
                            Label(voice.active ? "Stop" : "Read translation aloud", systemImage: voice.active ? "stop.fill" : "speaker.wave.2.fill")
                                .labelStyle(.iconOnly).frame(width: 44, height: 44)
                        }.accessibilityIdentifier("readTranslation")
                    }
                }
                    .onDisappear { voice.close() }
                    .padding(.horizontal, TranslationButton.titleInset)
                    .frame(width: split ? geometry.size.width / 2 : geometry.size.width,
                           height: TranslationButton.headerButtonSize)
                    .offset(x: split ? geometry.size.width / 2 : 0)
            }
            .frame(height: TranslationButton.headerButtonSize)
            .padding(.top, TranslationButton.headerTopInset)
        }
    }

    private func footer(_ ui: WorkspaceTranslationUI) -> WorkspaceTranslationFooter {
        if requested || setupFailed {
            return WorkspaceTranslationFooter(ui: ui, message: requested ? "Open MBoard now to continue setup." :
                "Open MBoard → Offline Tools → Translation to continue.", prompt: true)
        }
        if needsModel && !englishInput {
            return WorkspaceTranslationFooter(ui: ui,
                message: canRequestSetup ? "Offline ဘာသာပြန်ရန် မြန်မာ ↔ အင်္ဂလိပ် မော်ဒယ် (266 MB) လိုပါသည်။" :
                    "MBoard → Offline Tools → Translation မှ မော်ဒယ် (266 MB) ရယူပါ။",
                prompt: true, primary: primaryAction)
        }
        if let failure = pass.failure ?? error ?? (needsLanguage ? "Download English and \(target.name) for offline translation?" : nil) {
            let fallback = target != .english && pass.text != nil
            return WorkspaceTranslationFooter(ui: ui, message: failure, prompt: true, primary: primaryAction,
                english: fallback ? { select(.english, remember: false) } : nil,
                setup: fallback && error != nil && canRequestSetup ? setupButton : nil)
        }
        if wait?.isSlow == true {
            return WorkspaceTranslationFooter(ui: ui, message: "Still waiting for translation…")
        }
        if preparing {
            return WorkspaceTranslationFooter(ui: ui, message: downloading ? "Installing \(target.name)…" : "Preparing \(target.name)…")
        }
        return WorkspaceTranslationFooter(ui: ui, progress: pass.text == nil && !englishInput && TranslationDraft.needsSections(source) ? progress : nil)
    }

    var body: some View {
        Group {
            if let workspace { footer(workspace) }
            else { standalone }
        }
        .task(id: pass.attempt) {
            guard pass.text == nil, pass.failure == nil else { return }
            if let workspace { target = workspace.target }
            if englishInput {
                needsModel = false
                pass.text = source
                wait = AppleTranslationWait()
                return
            }
            guard !needsModel, let model = TranslationModel.shared else { return }
            do {
                let text = try await EnglishPass.translate(source, directory: model.directory, progress: progress,
                                                           current: current, releaseMemory: releaseMemory)
                guard !Task.isCancelled, current() else { return }
                pass.text = text
                if target == .english { accept(text, for: target) }
                else { wait = AppleTranslationWait() }
            } catch {
                guard !Task.isCancelled, current() else { return }
                switch error {
                case OfflineTranslator.Failure.missingModel: needsModel = true
                case OfflineTranslator.Failure.memory:
                    pass.failure = "Low keyboard memory. Wait a moment, then tap Try Again."
                default: pass.failure = "ဘာသာပြန်၍ မရပါ။ စာတိုတိုဖြင့် ပြန်စမ်းပါ။"
                }
            }
        }
        .task(id: wait?.id) {
            await AppleTranslationWait.observe($wait, source: source, current: current) {
                // Retire the request before exposing retry. A late result must
                // never replace a fallback preview, even on the same target.
                appleRequest = UUID()
                finishPreparation()
                error = "\(target.name) translation took too long."
            }
        }
        .background {
            if #available(iOS 18, *), let english = pass.text, target != .english, result == nil, error == nil, !needsLanguage {
                appleStage(english, language: target, download: preparing, request: appleRequest)
                    .id(appleRequest)
            }
        }
    }

    private var setupButton: TranslationButton {
        TranslationButton(title: "Set Up in MBoard", identifier: "requestTranslationSetup", style: .primary) {
            guard current() else { return }
            requested = OfflineSetupRequest.request(.translation)
            setupFailed = !requested
        }
    }

    private var primaryAction: TranslationButton? {
        if pass.failure != nil || error != nil {
            return TranslationButton(title: pass.text == nil ? "Try Again" : "ပြန်စမ်းမည်",
                                     identifier: "retryTranslation", style: .primary) {
                select(target)
            }
        }
        if needsModel { return canRequestSetup ? setupButton : nil }
        if needsLanguage {
            return TranslationButton(title: "Download", identifier: "downloadTranslationLanguage", style: .primary) {
                guard current() else { return }
                appleRequest = UUID()
                wait = AppleTranslationWait()
                needsLanguage = false
                preparing = true
                installing(true)
            }
        }
        return nil
    }

    private func select(_ language: TranslationTarget, remember: Bool = true) {
        voice.close()
        guard current() else { return }
        appleRequest = UUID()
        finishPreparation()
        target = language
        result = nil
        error = nil
        pass.retryIfFailed()
        needsLanguage = false
        requested = false
        setupFailed = false
        wait = nil
        guard let english = pass.text else { return }
        if language == .english { accept(english, for: language, remember: remember) }
        else { wait = AppleTranslationWait() }
    }

    @ViewBuilder
    private func options(_ choices: [TranslationTarget]) -> some View {
        ForEach(choices, id: \.self) { language in
            Button {
                guard target != language || pass.failure != nil || error != nil else { return }
                select(language)
            } label: {
                if language == target { Label(language.menuTitle, systemImage: "checkmark") }
                else if language != .english && !languages.installed.contains(language) {
                    Label(language.menuTitle, systemImage: "arrow.down.circle")
                } else { Text(verbatim: language.menuTitle) }
            }
        }
    }

    private func accept(_ text: String, for language: TranslationTarget, remember: Bool = true) {
        guard target == language, current(), !Task.isCancelled else { return }
        wait = nil
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error = "Translation unavailable."
            return
        }
        result = text
        if language != .english { languages.installed.insert(language) }
        // Only a Burmese draft should change the next outgoing target.
        if remember && !englishInput {
            UserDefaults.standard.set(language.rawValue, forKey: TranslationTarget.lastUsedKey)
        }
        if let workspace { workspace.complete(text, language) }
        else { UIAccessibility.post(notification: .announcement, argument: text) }
    }

    private func finishPreparation() {
        installing(false)
        downloading = false
        preparing = false
    }

    // On a cold keyboard launch, iOS can briefly report an installed pair as
    // merely supported. Confirm before asking the user to download it again.
    @available(iOS 18, *)
    static func packStatus(downloadRequested: Bool, check: () async -> LanguageAvailability.Status) async throws -> LanguageAvailability.Status {
        let initial = await check()
        guard initial == .supported, !downloadRequested else { return initial }
        try await Task.sleep(for: .milliseconds(300))
        return await check()
    }

    @available(iOS 18, *)
    private func appleStage(_ text: String, language: TranslationTarget, download: Bool, request: UUID) -> some View {
        let en = Locale.Language(identifier: "en")
        let destination = Locale.Language(identifier: language.rawValue)
        return Color.clear.translationTask(source: en, target: destination) { session in
            do {
                let status = try await Self.packStatus(downloadRequested: download) {
                    await LanguageAvailability().status(from: en, to: destination)
                }
                guard !Task.isCancelled, request == appleRequest, target == language, current() else { return }
                guard status != .unsupported else {
                    wait = nil
                    finishPreparation()
                    error = workspace == nil
                        ? "This language is unavailable. Choose another language above."
                        : "This language is unavailable. Go back to choose another language."
                    return
                }
                if status == .supported {
                    wait = nil
                    guard download else { needsLanguage = true; return }
                    downloading = true
                    try await session.prepareTranslation()
                }
                guard !Task.isCancelled, request == appleRequest, current() else { return }
                finishPreparation()
                if download { wait = AppleTranslationWait() }
                let output = try await TranslationDraft.translateLines(text) { line in
                    guard request == appleRequest, target == language, current() else { throw CancellationError() }
                    let translated = try await session.translate(line).targetText
                    guard !Task.isCancelled, request == appleRequest, target == language, current() else { throw CancellationError() }
                    wait = AppleTranslationWait()
                    return translated
                }
                guard request == appleRequest else { return }
                accept(output, for: language)
            } catch {
                guard !Task.isCancelled, request == appleRequest, target == language, current() else { return }
                wait = nil
                finishPreparation()
                if download && TranslationLanguages.wasCancelled(error) {
                    needsLanguage = true
                    return
                }
                self.error = "Couldn’t translate into \(language.name). Check the language in MBoard → Offline Tools → Translation."
            }
        }
    }
}
