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
    static func translate(_ source: String, directory: URL, using translator: OfflineTranslator = .shared,
                          progress: Progress? = nil, current: () -> Bool, releaseMemory: () async -> Void) async throws -> String {
        do {
            return try await translator.translate(source, directory: directory, progress: progress)
        } catch OfflineTranslator.Failure.memory {
            // The actor has unwound the first pass. Give UIKit and WebKit a
            // chance to drop detached resources before checking the same limits.
            guard !Task.isCancelled, current() else { throw CancellationError() }
            await releaseMemory()
            try await Task.sleep(for: .milliseconds(150))
            guard current() else { throw CancellationError() }
            return try await translator.translate(source, directory: directory, progress: progress)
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
    enum Style: Equatable { case primary, review(TranslationAction) }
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

    private static func installHeaderButton(_ button: UIButton, image: String, in panel: UIView, leading: Bool) {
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
        if #available(iOS 26, *), case .review = style {
            config = .glass()
        } else {
            config = .gray()
        }
        config.baseForegroundColor = style == .review(.replace) ? .systemRed : .systemBlue
        config.cornerStyle = .capsule
        let titleFont: UIFont
        switch style {
        case .review:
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

/// Both the toolbar and the MSpeech shortcut present this native review panel.
final class TranslationReviewPanel: UIStackView {
    let preview = TranslationResultScroll()
    let header = UIView()
    var confirm: ((TranslationAction) -> Void)?
    private let copyButton = UIButton(type: .system)
    private var copyFeedback: Task<Void, Never>?
    private let copyNotice = UILabel()

    init(canReplace: Bool) {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 6
        let replace = TranslationButton.make("အစားထိုးပါ", identifier: "replaceTranslation", style: .review(.replace))
        replace.isEnabled = canReplace
        replace.accessibilityHint = canReplace
            ? "Replaces the original. Undo may be unavailable."
            : "The editor did not show the entire original at once."
        replace.addAction(UIAction { [weak self] _ in self?.confirm?(.replace) }, for: .touchUpInside)
        let append = TranslationButton.make("အောက်မှာထည့်ပါ", identifier: "appendTranslation", style: .review(.append))
        append.accessibilityHint = "Keeps the original and adds the translation below it."
        append.addAction(UIAction { [weak self] _ in self?.confirm?(.append) }, for: .touchUpInside)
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
        let footer = UIStackView(arrangedSubviews: [copyNotice, actions])
        footer.axis = .vertical
        footer.spacing = spacing
        // Keep the keyboard backdrop continuous through the system globe row.
        addArrangedSubview(preview)
        addArrangedSubview(footer)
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
    private var originalLabel: UILabel?
    private var divider: UIView?

    convenience init(frame: CGRect, original: String?) {
        self.init(frame: frame)
        guard let original else { return }
        let line = UIView()
        line.backgroundColor = .separator
        addSubview(line)
        divider = line
        let source = UILabel()
        source.text = original
        source.textColor = .secondaryLabel
        source.numberOfLines = 0
        source.accessibilityIdentifier = "readerOriginal"
        addSubview(source)
        originalLabel = source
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
        let horizontalPadding: CGFloat = 8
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
            if spinner == nil, label.text?.contains(where: { $0.isNewline }) == true || height > ceil(label.font.lineHeight * 2.5) {
                return measure(style, alignment: .natural, in: label)
            }
            return height
        }
        let originalHeight = originalLabel.map { measurePassage($0, style: .subheadline) } ?? 0
        let gap: CGFloat = originalLabel == nil ? 0 : 25
        var height = measurePassage(label, style: spinner == nil ? .body : .callout)
        if spinner == nil, height + gap + originalHeight + 2 * padding > readingHeight {
            height = measurePassage(label, style: .subheadline)
        }
        let indicatorHeight = spinner.map { $0.bounds.height + 8 } ?? 0
        let block = height + indicatorHeight + gap + originalHeight
        contentSize = CGSize(width: bounds.width, height: max(readingHeight, block + 2 * padding))
        let top = (contentSize.height - block) / 2
        if let spinner { spinner.center = CGPoint(x: bounds.width / 2, y: top + spinner.bounds.height / 2) }
        label.frame = CGRect(x: horizontalPadding, y: top + indicatorHeight, width: available.width, height: height)
        divider?.frame = CGRect(x: horizontalPadding, y: label.frame.maxY + 12, width: available.width,
                                height: 1 / traitCollection.displayScale)
        originalLabel?.frame = CGRect(x: horizontalPadding, y: label.frame.maxY + gap, width: available.width, height: originalHeight)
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
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        let font = UIFont.preferredFont(forTextStyle: .callout, compatibleWith: label.traitCollection)
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: UIColor.label,
            .paragraphStyle: TranslationTypography.paragraph(font, alignment: .center)
        ])
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}

private struct TranslationReview: UIViewRepresentable {
    let result: String
    let canReplace: Bool
    let requestExpansion: () -> Bool
    let apply: (String, TranslationAction) -> Void

    func makeUIView(context: Context) -> TranslationReviewPanel { TranslationReviewPanel(canReplace: canReplace) }

    func updateUIView(_ panel: TranslationReviewPanel, context: Context) {
        panel.preview.requestExpansion = requestExpansion
        panel.preview.result = result
        panel.confirm = { apply(result, $0) }
    }
}

struct DirectTranslationView: View {
    let source: String
    let canReplace: Bool
    let installing: (Bool) -> Void
    @ScaledMetric(relativeTo: .callout) private var lineSpacing: CGFloat = 6
    let canRequestSetup: Bool
    let current: () -> Bool
    let releaseMemory: () async -> Void
    let requestExpansion: () -> Bool
    let apply: (String, TranslationAction) -> Void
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
    @State private var requested = false
    @State private var setupFailed = false

    var body: some View {
        ZStack(alignment: .top) {
            if let result {
                GeometryReader { _ in
                    TranslationReview(result: result, canReplace: canReplace, requestExpansion: requestExpansion, apply: apply)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 6) {
                    GeometryReader { proxy in
                        ScrollView {
                            VStack(spacing: 8) {
                                if requested || setupFailed {
                                    Text(requested ? "Open MBoard now to continue setup." : "Open MBoard and choose Translation to continue.")
                                } else if needsModel {
                                    Text("Download the English model (424 MB)").font(.headline)
                                    Text("Open MBoard → Translation to download. If you already have the model, open the updated MSpeech app once.")
                                        .font(.subheadline)
                                } else if let error = pass.failure ?? error {
                                    if TranslationTypography.containsMyanmar(error) {
                                        TranslationMessage(text: error)
                                    } else { Text(verbatim: error) }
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
                            if error != nil && target != .english && canRequestSetup { setupButton }
                            primaryAction.id(primaryAction.identifier)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, TranslationButton.contentTop)
                .padding(.bottom, 8)
            }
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
            .padding(.horizontal, TranslationButton.titleInset)
            .frame(minHeight: TranslationButton.headerButtonSize)
            .padding(.top, TranslationButton.headerTopInset)
        }
        .task(id: pass.attempt) {
            guard !needsModel, pass.text == nil, pass.failure == nil, let model = TranslationModel.shared else { return }
            do {
                let text = try await EnglishPass.translate(source, directory: model.directory, progress: progress,
                                                           current: current, releaseMemory: releaseMemory)
                guard !Task.isCancelled, current() else { return }
                pass.text = text
                if target == .english { accept(text, for: target) }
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
        .background {
            if #available(iOS 18, *), let english = pass.text, target != .english, result == nil, error == nil, !needsLanguage {
                appleStage(english, language: target, download: preparing, request: appleRequest)
                    .id(appleRequest)
            }
        }
    }

    private var setupButton: TranslationButton {
        TranslationButton(title: "Set Up in MBoard", identifier: "requestTranslationSetup", style: .primary) {
            requested = TranslationSetupRequest.request()
            setupFailed = !requested
        }
    }

    private var primaryAction: TranslationButton? {
        if pass.failure != nil || error != nil {
            return TranslationButton(title: "Try Again", identifier: "retryTranslation", style: .primary) {
                error = nil
                appleRequest = UUID()
                pass.retryIfFailed()
            }
        }
        if needsModel { return canRequestSetup ? setupButton : nil }
        if needsLanguage {
            return TranslationButton(title: "Download", identifier: "downloadTranslationLanguage", style: .primary) {
                appleRequest = UUID()
                needsLanguage = false
                preparing = true
                installing(true)
            }
        }
        return nil
    }

    @ViewBuilder
    private func options(_ choices: [TranslationTarget]) -> some View {
        ForEach(choices, id: \.self) { language in
            Button {
                guard target != language || pass.failure != nil || error != nil else { return }
                appleRequest = UUID()
                finishPreparation()
                target = language
                result = nil
                error = nil
                pass.retryIfFailed()
                needsLanguage = false
                requested = false
                setupFailed = false
                if let english = pass.text, language == .english { accept(english, for: language) }
            } label: {
                if language == target { Label(language.menuTitle, systemImage: "checkmark") }
                else if language != .english && !languages.installed.contains(language) {
                    Label(language.menuTitle, systemImage: "arrow.down.circle")
                } else { Text(verbatim: language.menuTitle) }
            }
        }
    }

    private func accept(_ text: String, for language: TranslationTarget) {
        guard target == language, current(), !Task.isCancelled else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error = "Translation unavailable."
            return
        }
        result = text
        if language != .english { languages.installed.insert(language) }
        UserDefaults.standard.set(language.rawValue, forKey: TranslationTarget.lastUsedKey)
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func finishPreparation() {
        if preparing { installing(false) }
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
                    finishPreparation()
                    error = "This language is unavailable. Choose another language above."
                    return
                }
                if status == .supported {
                    guard download else { needsLanguage = true; return }
                    downloading = true
                    try await session.prepareTranslation()
                }
                guard !Task.isCancelled, request == appleRequest, current() else { return }
                finishPreparation()
                let output = try await TranslationDraft.translateLines(text) { line in
                    guard request == appleRequest, target == language, current() else { throw CancellationError() }
                    return try await session.translate(line).targetText
                }
                guard request == appleRequest else { return }
                accept(output, for: language)
            } catch {
                guard !Task.isCancelled, request == appleRequest, target == language, current() else { return }
                finishPreparation()
                if download && TranslationLanguages.wasCancelled(error) {
                    needsLanguage = true
                    return
                }
                self.error = "Translation unavailable. Install \(language.name) in MBoard → Translation or choose another language."
            }
        }
    }
}
