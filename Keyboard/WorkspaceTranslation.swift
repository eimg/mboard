import NaturalLanguage
import SwiftUI
import Translation

enum CopiedTextLanguage {
    static let burmese = TranslationTarget(rawValue: "my")

    static let main: [TranslationTarget] = [burmese, .english, .thai, .japanese, .korean]

    static func additionalLanguages(in catalog: TranslationLanguages) -> [TranslationTarget] {
        catalog.more.filter { !main.contains($0) }
    }

    static func detect(_ source: String, hint: TranslationTarget) -> TranslationTarget? {
        guard source.contains(where: \.isLetter) else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(source)
        let candidates = recognizer.languageHypotheses(withMaximum: 5)
        guard let best = candidates.max(by: { $0.value < $1.value }) else { return .english }
        let language = TranslationTarget(Locale.Language(identifier: best.key.rawValue))
        if best.value >= 0.65 { return language }

        // Use the outgoing language only to break close ties. Short Latin
        // replies like "OK" can otherwise be attributed to unrelated languages.
        if let match = candidates.first(where: { TranslationTarget(Locale.Language(identifier: $0.key.rawValue)) == hint }),
           match.value >= best.value * 0.6 { return hint }
        if best.value < 0.4, source.utf8.allSatisfy({ $0 < 128 }) { return .english }
        return language
    }
}

/// Translate the reviewed text, independently of whether it was typed, spoken or pasted.
/// Both keyboard directions use English as the intermediate language.
struct WorkspaceTranslation: View {
    let text: String
    let from: TranslationTarget
    let to: TranslationTarget
    @ObservedObject var voice: ReadAloud
    let fullAccess: Bool
    let current: () -> Bool
    let prepare: () async -> Void
    let installing: (Bool) -> Void
    let complete: (String, TranslationTarget) -> Void

    @State private var english: String?
    @State private var error: String?
    @State private var needsPack = false
    @State private var download = false
    @State private var attempt = UUID()
    @State private var wait: AppleTranslationWait?

    var body: some View {
        let my = CopiedTextLanguage.burmese
        if from == my || (to == my && TranslationModel.shared?.installed != true) {
            outgoing(text, englishInput: false)
        } else if let input = from == .english ? text : english {
            if to == my {
                progress.task(id: attempt) { [attempt] in
                    guard let model = TranslationModel.shared, active(attempt) else { return }
                    do {
                        let result = try await EnglishPass.translate(input, directory: model.directory,
                            direction: .burmese, current: current, releaseMemory: prepare)
                        if active(attempt) { complete(result, my) }
                    } catch {
                        if active(attempt) { self.error = "Couldn’t translate into Burmese. Check the model in MBoard." }
                    }
                }
            } else {
                outgoing(input, englishInput: true)
            }
        } else if #available(iOS 18, *) {
            progress
                .task(id: wait?.id) {
                    await AppleTranslationWait.observe($wait, source: text, current: current) {
                        attempt = UUID()
                        installing(false)
                        error = "Translation took too long. Check the source language."
                    }
                }
                .background {
                    if !needsPack && error == nil { toEnglish(attempt).id(attempt) }
                }
        } else {
            Text("This language requires iOS 18 or later.")
        }
    }

    private func outgoing(_ value: String, englishInput: Bool) -> some View {
        DirectTranslationView(voice: voice, source: value, canReplace: false, installing: installing,
            canRequestSetup: fullAccess, current: current, releaseMemory: prepare,
            requestExpansion: { false }, apply: { _, _ in }, workspaceTarget: to,
            englishInput: englishInput, completed: complete)
    }

    private var progress: some View {
        VStack(spacing: 12) {
            if needsPack || error != nil {
                Text(error ?? "Download \(from.name) and English for offline translation?")
                TranslationButton(title: needsPack ? "Download" : "Try Again",
                                  identifier: needsPack ? "downloadTranslationLanguage" : "retryTranslation",
                                  style: .primary) {
                    guard current() else { return }
                    attempt = UUID()
                    download = needsPack
                    installing(download)
                    error = nil
                    needsPack = false
                }
            } else {
                ProgressView()
                TranslationMessage(text: wait?.isSlow == true ? "Still waiting for translation…" :
                                    download ? "Downloading…" : "ဘာသာပြန်နေသည်…")
                    .accessibilityIdentifier("translationProgress")
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 18).padding(.top, TranslationButton.workspaceContentTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func active(_ id: UUID) -> Bool { !Task.isCancelled && id == attempt && current() }

    @available(iOS 18, *)
    private func toEnglish(_ id: UUID) -> some View {
        let input = Locale.Language(identifier: from.rawValue)
        let en = Locale.Language(identifier: "en")
        return Color.clear
            .onAppear { if !download { wait = AppleTranslationWait() } }
            .translationTask(source: input, target: en) { session in
                do {
                    let status = try await DirectTranslationView.packStatus(downloadRequested: download) {
                        await LanguageAvailability().status(from: input, to: en)
                    }
                    guard active(id) else { return }
                    if status == .supported {
                        wait = nil
                        guard download else { needsPack = true; return }
                        try await session.prepareTranslation()
                    }
                    guard active(id) else { return }
                    installing(false)
                    download = false
                    guard status != .unsupported else {
                        wait = nil
                        error = "Check the source language. \(from.name) is unavailable."
                        return
                    }
                    wait = AppleTranslationWait()
                    let result = try await TranslationDraft.translateLines(text) { line in
                        guard active(id) else { throw CancellationError() }
                        let value = try await session.translate(line).targetText
                        guard active(id) else { throw CancellationError() }
                        wait = AppleTranslationWait()
                        return value
                    }
                    guard active(id) else { return }
                    wait = nil
                    if to == .english { complete(result, to) }
                    else { english = result }
                } catch {
                    guard active(id) else { return }
                    wait = nil
                    installing(false)
                    if download && TranslationLanguages.wasCancelled(error) { needsPack = true }
                    else { self.error = "Translation unavailable. Check \(from.name) in MBoard → Translation." }
                    download = false
                }
            }
    }
}
