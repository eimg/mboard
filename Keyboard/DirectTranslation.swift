import SwiftUI
import Translation
import os
import Darwin

/// Keep one native translator alive only for the current English pass, including
/// when a cancelled request is still unwinding on a different keyboard controller.
actor KeyboardTranslator {
    static let shared = KeyboardTranslator()
    enum Failure: Error { case missingModel, memory, empty }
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

    func translate(_ source: String, directory: URL) throws -> String {
        try Task.checkCancellation()
        guard TranslationModel.complete(directory) else { throw Failure.missingModel }
        guard canFit(14 * 1024 * 1024, stage: "load") else { throw Failure.memory }
        // Drain native objects first, then return freed pages before SwiftUI
        // starts Apple Translation or the next pass checks its headroom.
        defer { malloc_zone_pressure_relief(nil, 0) }
        return try autoreleasepool {
            let translator = try EnglishTranslator(directory: directory.path)
            var lowMemory = false
            do {
                let output = try translator.translate(source) { scratch in
                    if Task.isCancelled { return true }
                    lowMemory = !self.canFit(Int(scratch), stage: "inference")
                    return lowMemory
                }
                try Task.checkCancellation()
                guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.empty }
                return output
            } catch {
                if lowMemory { throw Failure.memory }
                throw error
            }
        }
    }
}

/// A target switch can reuse the intermediate text, join an in-flight pass,
/// or restart a failed pass. Only the last case needs a new task identity.
struct EnglishPass {
    var text: String?
    var failure: String?
    private(set) var attempt = 0

    mutating func retryIfFailed() {
        guard failure != nil else { return }
        failure = nil
        attempt += 1
    }
}

struct DirectTranslationView: View {
    let source: String
    let canRequestSetup: Bool
    let current: () -> Bool
    let cancel: () -> Void
    let replace: (String) -> Void
    @State private var target = TranslationTarget.preferred()
    @State private var languages = TranslationLanguages(supported: Set(TranslationTarget.primary))
    @State private var pass = EnglishPass()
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
                            Image(systemName: "chevron.down").font(.caption2.bold())
                        }.font(.subheadline.weight(.medium)).frame(minHeight: 40)
                    }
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
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 8) {
                        if needsModel {
                            Text("Download the English model (424 MB)").font(.headline)
                            Text("Open MBoard → Translation to download. If you already have the model, open the updated MSpeech app once.")
                                .font(.subheadline)
                        } else if let error = pass.failure ?? error {
                            Text(verbatim: error)
                        } else if let result {
                            Text(verbatim: result).accessibilityIdentifier("translationPreview")
                        } else if needsLanguage {
                            Text("Download English and \(target.name) for offline translation?")
                        } else {
                            ProgressView("ဘာသာပြန်နေသည်…")
                        }
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
            }
            HStack(spacing: 10) {
                Button("မလုပ်တော့ပါ", action: cancel)
                    .buttonStyle(.bordered).accessibilityIdentifier("cancelTranslation")
                if pass.failure != nil {
                    Button("Try Again") { pass.retryIfFailed() }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("retryTranslation")
                } else if needsModel || error != nil && target != .english {
                    if canRequestSetup {
                        Button(requested ? "Open MBoard now" : setupFailed ? "Open MBoard → Translation" : "Set Up in MBoard") {
                            requested = TranslationSetupRequest.request()
                            setupFailed = !requested
                        }
                        .buttonStyle(.borderedProminent).disabled(requested || setupFailed)
                        .accessibilityIdentifier("requestTranslationSetup")
                    }
                } else if needsLanguage {
                    Button("Download") {
                        appleRequest = UUID()
                        needsLanguage = false
                        preparing = true
                    }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("downloadTranslationLanguage")
                } else if let result {
                    Button("အစားထိုးပါ") { replace(result) }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("replaceTranslation")
                }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .task(id: pass.attempt) {
            guard !needsModel, pass.text == nil, pass.failure == nil, let model = TranslationModel.shared else { return }
            do {
                let text = try await KeyboardTranslator.shared.translate(source, directory: model.directory)
                guard !Task.isCancelled, current() else { return }
                pass.text = text
                if target == .english { accept(text, for: target) }
            } catch {
                guard !Task.isCancelled, current() else { return }
                switch error {
                case KeyboardTranslator.Failure.missingModel: needsModel = true
                case KeyboardTranslator.Failure.memory:
                    pass.failure = "Low memory. Try again or select a shorter passage."
                default: pass.failure = "ဘာသာပြန်၍ မရပါ။ စာတိုတို ရွေးပြီး ပြန်စမ်းပါ။"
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
                let output = try await session.translate(text).targetText
                guard request == appleRequest else { return }
                accept(output, for: language)
            } catch {
                guard !Task.isCancelled, request == appleRequest, target == language, current() else { return }
                self.error = "Translation unavailable. Install \(language.name) in MBoard → Translation or choose another language."
            }
        }
    }
}
