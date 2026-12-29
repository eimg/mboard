import NaturalLanguage
import SwiftUI
import Translation

enum CopiedTextLanguage {
    static let burmese = TranslationTarget(rawValue: "my")

    static let main: [TranslationTarget] = [burmese, .english, .thai, .japanese, .korean]

    /// Shared Pro extras. These do not depend on Apple language packs.
    static let proMore: [TranslationTarget] = [
        .chinese, TranslationTarget(rawValue: "zh-Hant"),
        TranslationTarget(rawValue: "hi"), TranslationTarget(rawValue: "id"),
        TranslationTarget(rawValue: "vi"), TranslationTarget(rawValue: "ar"),
        TranslationTarget(rawValue: "fr"), TranslationTarget(rawValue: "de"),
        TranslationTarget(rawValue: "es"), TranslationTarget(rawValue: "it"),
        TranslationTarget(rawValue: "pt"), TranslationTarget(rawValue: "ru"),
        TranslationTarget(rawValue: "nl"), TranslationTarget(rawValue: "pl"),
        TranslationTarget(rawValue: "tr"), TranslationTarget(rawValue: "uk"),
        .urdu,
    ].sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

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

struct WorkspaceTranslationUI {
    let target: TranslationTarget
    let back: () -> Void
    let asking: (Bool) -> Void
    let complete: (String, TranslationTarget) -> Void
}

// Foundation supplies two extra description lines for Progress. The keyboard
// already supplies the status, so reserve the compact footer for the bar alone.
private struct TranslationBar: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        ProgressView(value: configuration.fractionCompleted).progressViewStyle(.linear)
    }
}

/// Keep translationTask mounted below the draft. Only a question takes over
/// the action row; otherwise the capsule and its Stop button stay in place.
struct WorkspaceTranslationFooter: View {
    let ui: WorkspaceTranslationUI
    var message = "ဘာသာပြန်နေသည်…"
    var progress: Progress?
    var prompt = false
    var primary: TranslationButton?
    var english: (() -> Void)?
    var setup: TranslationButton?

    var body: some View {
        VStack(spacing: 0) {
            if prompt {
                ScrollView {
                    Text(verbatim: message).fixedSize(horizontal: false, vertical: true)
                        .burmeseLineSpacing(relativeTo: .footnote)
                        .frame(maxWidth: .infinity).padding(.vertical, 2)
                }
                HStack(spacing: 6) {
                    Button(action: ui.back) {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Back to editing").accessibilityIdentifier("workspaceBack")
                    if let setup {
                        Button(action: setup.action) {
                            Image(systemName: "gearshape").frame(width: 44, height: 44)
                        }.accessibilityLabel(Text(setup.title)).accessibilityIdentifier(setup.identifier)
                    }
                    if let english {
                        TranslationButton(title: "Show English", identifier: "showEnglishTranslation",
                                          style: .primary, action: english)
                    }
                    if let primary { primary.id(primary.identifier) }
                    else { Spacer() }
                }
                .frame(height: 44)
            } else {
                HStack(spacing: 8) {
                    if let progress {
                        ProgressView(progress).progressViewStyle(TranslationBar()).frame(maxWidth: 86)
                    } else { ProgressView().controlSize(.small) }
                    Text(verbatim: message).lineLimit(1).minimumScaleFactor(0.75)
                        .accessibilityIdentifier("translationProgress")
                }
            }
        }
        .font(.footnote).multilineTextAlignment(.center)
        .frame(maxWidth: 460, maxHeight: .infinity)
        .padding(.horizontal, 8)
        .task(id: prompt) { if !Task.isCancelled { ui.asking(prompt) } }
    }
}

/// Translate the reviewed text, independently of whether it was typed, spoken or pasted.
/// Both keyboard directions use English as the intermediate language.
struct WorkspaceTranslation: View {
    let text: String
    let from: TranslationTarget
    let ui: WorkspaceTranslationUI
    private var to: TranslationTarget { ui.target }
    @ObservedObject var voice: ReadAloud
    let fullAccess: Bool
    let current: () -> Bool
    let prepare: () async -> Void

    @State private var english: String?
    @State private var error: String?
    @State private var needsPack = false
    @State private var download = false
    @State private var attempt = UUID()
    @State private var incoming = Progress(totalUnitCount: -1)
    @State private var wait: AppleTranslationWait?

    var body: some View {
        let my = CopiedTextLanguage.burmese
        if from == my || (to == my && TranslationModel.shared?.installed != true) {
            outgoing(text, englishInput: false)
        } else if let input = from == .english ? text : english {
            if to == my {
                footer(progress: TranslationDraft.needsSections(input) ? incoming : nil).task(id: attempt) { [attempt] in
                    guard let model = TranslationModel.shared, active(attempt) else { return }
                    do {
                        let result = try await EnglishPass.translate(input, directory: model.directory,
                            direction: .burmese, progress: incoming, current: current, releaseMemory: prepare)
                        if active(attempt) { ui.complete(result, my) }
                    } catch {
                        if active(attempt) { self.error = "Couldn’t translate into Burmese. Check MBoard → Offline Tools → Translation." }
                    }
                }
            } else {
                outgoing(input, englishInput: true)
            }
        } else if #available(iOS 18, *) {
            footer()
                .task(id: wait?.id) {
                    await AppleTranslationWait.observe($wait, source: text, current: current) {
                        attempt = UUID()
                        error = "Translation took too long. Check the source language."
                    }
                }
                .background {
                    if !needsPack && error == nil { toEnglish(attempt).id(attempt) }
                }
        } else {
            WorkspaceTranslationFooter(ui: ui, message: "This language requires iOS 18 or later.", prompt: true)
        }
    }

    private func outgoing(_ value: String, englishInput: Bool) -> some View {
        DirectTranslationView(voice: voice, source: value, canReplace: false, installing: { _ in },
            canRequestSetup: fullAccess, current: current, releaseMemory: prepare,
            requestExpansion: { false }, apply: { _, _ in }, workspace: ui, englishInput: englishInput)
    }

    private func footer(progress: Progress? = nil) -> some View {
        let prompt = needsPack || error != nil
        let action = TranslationButton(title: needsPack ? "Download" : "Try Again",
            identifier: needsPack ? "downloadTranslationLanguage" : "retryTranslation", style: .primary) {
            guard current() else { return }
            attempt = UUID()
            download = needsPack
            error = nil
            needsPack = false
        }
        let message = error ?? (needsPack ? "Download \(from.name) and English for offline translation?" :
            wait?.isSlow == true ? "Still waiting for translation…" : download ? "Downloading…" : "ဘာသာပြန်နေသည်…")
        return WorkspaceTranslationFooter(ui: ui, message: message, progress: progress, prompt: prompt, primary: action)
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
                    if to == .english { ui.complete(result, to) }
                    else { english = result }
                } catch {
                    guard active(id) else { return }
                    wait = nil
                    if download && TranslationLanguages.wasCancelled(error) { needsPack = true }
                    else { self.error = "Translation unavailable. Check \(from.name) in MBoard → Offline Tools → Translation." }
                    download = false
                }
            }
    }
}
