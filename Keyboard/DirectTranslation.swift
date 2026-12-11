import SwiftUI
import UIKit
import Translation
import os
import Darwin

/// Keep one native translator alive only for the current English pass, including
/// when a cancelled request is still unwinding on a different keyboard controller.
actor KeyboardTranslator {
    static let shared = KeyboardTranslator()
    enum Failure: Error { case missingModel, memory }
    private static let logger = Logger(subsystem: "com.eimg.mboard.keyboard", category: "Translation")
    private static let reserve = 8 * 1024 * 1024
    private let headroom: @Sendable () -> Int?

    init(headroom: @escaping @Sendable () -> Int? = {
        #if targetEnvironment(simulator)
        return nil
        #else
        return Int(os_proc_available_memory())
        #endif
    }) {
        self.headroom = headroom
    }

    // The tokenizer and projection tile need about 13 MiB to load. The rest
    // depends on the actual token count and is checked as the model advances.
    private nonisolated func canFit(_ bytes: Int, stage: StaticString) -> Bool {
        guard let available = headroom(), available < Self.reserve + bytes else { return true }
        malloc_zone_pressure_relief(nil, 0)
        guard let remaining = headroom(), remaining < Self.reserve + bytes else { return true }
        Self.logger.notice("Insufficient translation memory during \(stage, privacy: .public), available=\(remaining, privacy: .public) required=\(Self.reserve + bytes, privacy: .public)")
        return false
    }

    func translate(_ source: String, directory: URL, progress: Progress? = nil) throws -> String {
        try Task.checkCancellation()
        guard !TranslationDraft.oversized(source) else { throw TranslationDraft.Failure.tooLong }
        guard TranslationModel.complete(directory) else { throw Failure.missingModel }
        guard canFit(14 * 1024 * 1024, stage: "load") else { throw Failure.memory }
        // Drain native objects first, then return freed pages before SwiftUI
        // starts Apple Translation or the next pass checks its headroom.
        defer { malloc_zone_pressure_relief(nil, 0) }
        return try autoreleasepool {
            let translator = try EnglishTranslator(directory: directory.path)
            let parts = try TranslationDraft.parts(source, fits: translator.fitsInput)
            progress?.completedUnitCount = 0
            progress?.totalUnitCount = Int64(parts.count)
            var result = ""
            for part in parts {
                try Task.checkCancellation()
                let output = try autoreleasepool {
                    var lowMemory = false
                    do {
                        return try translator.translate(part.text) { scratch in
                            if Task.isCancelled { return true }
                            lowMemory = !self.canFit(Int(scratch), stage: "inference")
                            return lowMemory
                        }
                    } catch {
                        if lowMemory { throw Failure.memory }
                        throw error
                    }
                }
                try Task.checkCancellation()
                result += try part.rendered(output)
                progress?.completedUnitCount += 1
            }
            return result
        }
    }
}

/// A target switch can reuse the intermediate text, join an in-flight pass,
/// or restart a failed pass. Only the last case needs a new task identity.
struct EnglishPass {
    var text: String?
    var failure: String?
    private(set) var attempt = 0

    @MainActor
    static func translate(_ source: String, directory: URL, using translator: KeyboardTranslator = .shared,
                          progress: Progress? = nil, current: () -> Bool, releaseMemory: () async -> Void) async throws -> String {
        do {
            return try await translator.translate(source, directory: directory, progress: progress)
        } catch KeyboardTranslator.Failure.memory {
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

/// Use the same native controls for reading, setup, retry and review.
/// A lone Cancel is a text button. Paired actions use the system surfaces.
struct TranslationButton: UIViewRepresentable {
    enum Style { case text, secondary, primary }
    let title: String
    let identifier: String
    let style: Style
    var enabled = true
    let action: () -> Void

    static func make(_ title: String, identifier: String, style: Style) -> UIButton {
        var config: UIButton.Configuration
        if style == .text { config = .plain() }
        else if #available(iOS 26, *) { config = style == .primary ? .prominentGlass() : .glass() }
        else { config = style == .primary ? .filled() : .gray() }
        config.title = title
        config.titleAlignment = .center
        config.titleLineBreakMode = .byWordWrapping
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .subheadline)
            return attributes
        }
        let button = UIButton(configuration: config)
        button.accessibilityIdentifier = identifier
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    func makeUIView(context: Context) -> UIButton {
        Self.make(title, identifier: identifier, style: style)
    }

    func updateUIView(_ button: UIButton, context: Context) {
        if button.configuration?.title != title { button.configuration?.title = title }
        button.isEnabled = enabled
        // Reusing the identifier replaces the previous handler after a target switch.
        button.addAction(UIAction(identifier: .init(identifier)) { _ in action() }, for: .touchUpInside)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(44, size.height))
    }
}

/// Both the toolbar and the MSpeech shortcut present this native review panel.
final class TranslationReviewPanel: UIStackView {
    let preview = TranslationResultScroll()
    var cancel: (() -> Void)?
    var confirm: (() -> Void)?

    init(addBelow: Bool) {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 6
        let dismiss = TranslationButton.make("မလုပ်တော့ပါ", identifier: "cancelTranslation", style: .secondary)
        dismiss.addAction(UIAction { [weak self] _ in self?.cancel?() }, for: .touchUpInside)
        let apply = TranslationButton.make(addBelow ? "အောက်မှာ ထည့်ပါ" : "အစားထိုးပါ",
                                           identifier: addBelow ? "appendTranslation" : "replaceTranslation", style: .primary)
        apply.addAction(UIAction { [weak self] _ in self?.confirm?() }, for: .touchUpInside)
        let actions = UIStackView(arrangedSubviews: [dismiss, apply])
        actions.distribution = .fillEqually
        actions.spacing = 12
        addArrangedSubview(preview)
        addArrangedSubview(actions)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class TranslationResultScroll: UIScrollView {
    let label = UILabel()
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

    override func layoutSubviews() {
        super.layoutSubviews()
        let category = traitCollection.preferredContentSizeCategory
        guard bounds.width > 16, bounds.height > 0,
              measuredSize != bounds.size || measuredCategory != category else { return }
        // Scrolling changes the origin on every frame. Only measure when the
        // result, available space or Dynamic Type size changes.
        measuredSize = bounds.size
        measuredCategory = category
        let available = CGSize(width: bounds.width - 16, height: .greatestFiniteMagnitude)
        let padding: CGFloat = 14
        label.font = .preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        var height = ceil(label.sizeThatFits(available).height)
        if height + 2 * padding > bounds.height {
            label.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
            height = ceil(label.sizeThatFits(available).height)
        }
        contentSize = CGSize(width: bounds.width, height: max(bounds.height, height + 2 * padding))
        label.frame = CGRect(x: 8, y: (contentSize.height - height) / 2, width: available.width, height: height)
    }
}

private struct TranslationReview: UIViewRepresentable {
    let result: String
    let addBelow: Bool
    let cancel: () -> Void
    let replace: (String) -> Void

    func makeUIView(context: Context) -> TranslationReviewPanel { TranslationReviewPanel(addBelow: addBelow) }

    func updateUIView(_ panel: TranslationReviewPanel, context: Context) {
        panel.preview.result = result
        panel.cancel = cancel
        panel.confirm = { replace(result) }
    }
}

struct DirectTranslationView: View {
    let source: String
    let draft: TranslationField?
    let canRequestSetup: Bool
    let current: () -> Bool
    let releaseMemory: () async -> Void
    let cancel: () -> Void
    let replace: (String) -> Void
    @State private var target = TranslationTarget.preferred()
    @State private var languages = TranslationLanguages(supported: Set(TranslationTarget.primary))
    @State private var pass = EnglishPass()
    @State private var progress = Progress(totalUnitCount: -1)
    @State private var result: String?
    @State private var error: String?
    @State private var needsModel = TranslationModel.shared?.installed != true
    @State private var needsLanguage = false
    @State private var preparing = false
    @State private var appleRequest = UUID()
    @State private var requested = false
    @State private var setupFailed = false

    var body: some View {
        VStack(spacing: 4) {
            if !needsModel {
                if #available(iOS 18, *) {
                    Menu {
                        let choices = languages.choices(for: target)
                        options(choices.quick)
                        if !choices.more.isEmpty {
                            Divider()
                            Menu("More Languages") { options(choices.more) }.menuOrder(.fixed)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: target.name)
                            Image(systemName: "chevron.down").font(.caption2)
                        }.font(.subheadline).frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .menuOrder(.fixed)
                    .accessibilityIdentifier("translationLanguage")
                    .task(id: pass.text != nil) {
                        guard pass.text != nil else { return }
                        let catalog = await TranslationLanguages.load()
                        guard !Task.isCancelled, current() else { return }
                        languages = catalog
                        if result != nil, target != .english { languages.installed.insert(target) }
                    }
                } else { Text("English").font(.subheadline) }
            }
            if let result {
                GeometryReader { _ in
                    let addBelow = draft?.forReview(of: result).addBelow ?? true
                    TranslationReview(result: result, addBelow: addBelow, cancel: cancel, replace: replace)
                        .id(addBelow)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: 8) {
                            if needsModel {
                                Text("Download the English model (424 MB)").font(.headline)
                                Text("Open MBoard → Translation to download. If you already have the model, open the updated MSpeech app once.")
                                    .font(.subheadline)
                            } else if let error = pass.failure ?? error {
                                Text(verbatim: error)
                            } else if needsLanguage {
                                Text("Download English and \(target.name) for offline translation?")
                            } else {
                                if pass.text == nil && TranslationDraft.needsSections(source) {
                                    ProgressView(progress).progressViewStyle(.linear)
                                        .padding(.horizontal, 24)
                                } else {
                                    ProgressView()
                                }
                                Text("ဘာသာပြန်နေသည်…")
                                    .accessibilityIdentifier("translationProgress")
                            }
                        }
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    }
                }
                if let primaryAction {
                    HStack(spacing: 12) {
                        TranslationButton(title: "မလုပ်တော့ပါ", identifier: "cancelTranslation", style: .secondary, action: cancel)
                        primaryAction
                    }
                } else {
                    TranslationButton(title: "မလုပ်တော့ပါ", identifier: "cancelTranslation", style: .text, action: cancel)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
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
                case KeyboardTranslator.Failure.missingModel: needsModel = true
                case KeyboardTranslator.Failure.memory:
                    pass.failure = "Low keyboard memory. Wait a moment, then tap Try Again."
                default: pass.failure = "ဘာသာပြန်၍ မရပါ။ စာတိုတိုဖြင့် ပြန်စမ်းပါ။"
                }
            }
        }
        .background {
            if #available(iOS 18, *), let english = pass.text, target != .english, result == nil, error == nil {
                appleStage(english, language: target, download: preparing, request: appleRequest)
                    .id(appleRequest)
            }
        }
    }

    private var primaryAction: TranslationButton? {
        if pass.failure != nil {
            return TranslationButton(title: "Try Again", identifier: "retryTranslation", style: .primary) {
                pass.retryIfFailed()
            }
        }
        if needsModel || error != nil && target != .english {
            guard canRequestSetup else { return nil }
            let title = requested ? "Open MBoard now" : setupFailed ? "Open MBoard → Translation" : "Set Up in MBoard"
            return TranslationButton(title: title, identifier: "requestTranslationSetup", style: .primary,
                                     enabled: !requested && !setupFailed) {
                requested = TranslationSetupRequest.request()
                setupFailed = !requested
            }
        }
        if needsLanguage {
            return TranslationButton(title: "Download", identifier: "downloadTranslationLanguage", style: .primary) {
                appleRequest = UUID()
                needsLanguage = false
                preparing = true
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
                target = language
                result = nil
                error = nil
                pass.retryIfFailed()
                needsLanguage = false
                preparing = false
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
                guard status != .unsupported else { error = "Choose another language."; return }
                if status == .supported {
                    guard download else { needsLanguage = true; return }
                    try await session.prepareTranslation()
                }
                guard !Task.isCancelled, request == appleRequest, current() else { return }
                let output = try await TranslationDraft.translateLines(text) { line in
                    guard request == appleRequest, target == language, current() else { throw CancellationError() }
                    return try await session.translate(line).targetText
                }
                guard request == appleRequest else { return }
                accept(output, for: language)
            } catch {
                guard !Task.isCancelled, request == appleRequest, target == language, current() else { return }
                self.error = "Translation unavailable. Install \(language.name) in MBoard → Translation or choose another language."
            }
        }
    }
}
