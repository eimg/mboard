import NaturalLanguage
import SwiftUI
import Translation

enum CopiedTextLanguage {
    static let burmese = TranslationTarget(rawValue: "my")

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

struct EmptyTranslationPrompt: View {
    let read: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            TranslationMessage(text: "ဘာသာပြန်ရန် စာရေးပါ။")
            Button(action: read) {
                HStack(spacing: 10) {
                    Image(systemName: "doc.on.clipboard")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Read in Burmese").font(.headline)
                        Text("Translate copied text").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("readCopiedText")
        }
        .padding(.horizontal, 18)
        .padding(.top, TranslationButton.contentTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One user-initiated paste. The provider can finish before or after the
/// permission sheet returns control to the same keyboard and field.
@MainActor final class ClipboardRead: ObservableObject {
    enum Phase: Equatable {
        case loading, message(String), text(String)
    }

    let current: () -> Bool
    @Published private(set) var phase = Phase.loading
    private var deferred: Phase?
    var pending: Bool { phase == .loading }
    private static let empty = "မြန်မာလို ဖတ်လိုသည့်စာကို အရင် Copy လုပ်ပါ။"

    init(current: @escaping () -> Bool) { self.current = current }

    func start() {
        guard current() else { return }
        let clipboard = UIPasteboard.general
        guard clipboard.hasStrings else { receive(""); return }
        guard let provider = clipboard.itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) })
        else { receive(nil); return }
        provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
            let text = object as? String
            Task { @MainActor in self?.receive(text) }
        }
    }

    func receive(_ text: String?) {
        if let text {
            if TranslationDraft.oversized(text) {
                deferred = .message("စာလုံးရေ ၂၀၀၀ အထိသာရပါသည်")
            } else if text.utf8.contains(0) || !text.contains(where: { !$0.isWhitespace }) {
                deferred = .message(Self.empty)
            } else {
                deferred = .text(text)
            }
        } else {
            deferred = .message("ဖတ်လိုသည့်စာကို Copy လုပ်ပြီး Paste ကို နှိပ်ပါ။")
        }
        resume()
    }

    func resume() {
        guard current(), let deferred else { return }
        self.deferred = nil
        phase = deferred
    }
}

struct ClipboardReader: View {
    @ObservedObject var read: ClipboardRead
    let requestExpansion: () -> Bool
    let installing: (Bool) -> Void
    let releaseMemory: () async -> Void

    var body: some View {
        switch read.phase {
        case .loading:
            ProgressView()
        case .text(let source):
            CopiedPassage(source: source, current: read.current, requestExpansion: requestExpansion,
                          installing: installing, releaseMemory: releaseMemory)
        case .message(let message):
            VStack(spacing: 16) {
                TranslationMessage(text: message)
                PasteButton(payloadType: String.self) { strings in
                    read.receive(strings.first)
                }
                .accessibilityIdentifier("pasteForReader")
            }
            .padding(.horizontal, 18)
            .padding(.top, TranslationButton.contentTop)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ReaderResult: UIViewRepresentable {
    let text: String
    let original: String?
    let requestExpansion: () -> Bool

    func makeUIView(context: Context) -> TranslationResultScroll {
        TranslationResultScroll(frame: .zero, original: original)
    }

    func updateUIView(_ view: TranslationResultScroll, context: Context) {
        view.requestExpansion = requestExpansion
        view.result = text
    }
}

private struct CopiedPassage: View {
    let source: String
    let current: () -> Bool
    let requestExpansion: () -> Bool
    let installing: (Bool) -> Void
    let releaseMemory: () async -> Void

    @State private var language: TranslationTarget?
    @State private var catalog = TranslationLanguages(supported: [])
    @State private var attempt = UUID()
    @State private var download = false
    @State private var phase = Phase.detecting

    private enum Phase {
        case detecting, checkingPack, translating, needsPack, original
        case failure(String)
        case result(String)
    }

    var body: some View {
        VStack(spacing: 6) {
            header
            Group {
                switch phase {
                case .result(let text):
                    ReaderResult(text: text, original: source, requestExpansion: requestExpansion)
                case .original:
                    ReaderResult(text: source, original: nil, requestExpansion: requestExpansion)
                default:
                    ScrollView {
                        VStack(spacing: 12) {
                            content
                            Divider()
                            Text(verbatim: source).font(.subheadline).foregroundStyle(.secondary)
                                .accessibilityIdentifier("readerOriginal")
                        }
                        .lineSpacing(6)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                }
            }
            .padding(.horizontal, 10)
            .id(attempt)
        }
        .task {
            guard case .detecting = phase else { return }
            let detected = CopiedTextLanguage.detect(source, hint: .preferred())
            if let detected { start(detected) }
            else { phase = .original }
        }
        .task {
            if #available(iOS 18, *), source.contains(where: \.isLetter) {
                let available = await TranslationLanguages.load(toEnglish: true)
                if !Task.isCancelled && current() { catalog = available }
            }
        }
        .background {
            if case .translating = phase, let language, language != .english, #available(iOS 18, *) {
                appleStage(language, request: attempt).id(attempt)
            }
        }
        .task(id: attempt) { [attempt] in
            guard let language, active(attempt) else { return }
            if language == .english {
                await readEnglish(source, request: attempt)
            } else if #available(iOS 18, *), case .checkingPack = phase {
                let input = Locale.Language(identifier: language.rawValue)
                let status = try? await DirectTranslationView.packStatus(downloadRequested: download) {
                    await LanguageAvailability().status(from: input, to: Locale.Language(identifier: "en"))
                }
                guard active(attempt) else { return }
                switch status {
                case .installed: phase = .translating
                case .supported: phase = download ? .translating : .needsPack
                default:
                    installing(false)
                    phase = .failure("\(language.name) is unavailable. Choose another language above.")
                }
            }
        }
    }

    private var header: some View {
        ZStack {
            if let language {
                Menu {
                    let choices = catalog.choices(for: language)
                    options(choices.quick)
                    if !choices.more.isEmpty {
                        Menu("More Languages") { options(choices.more) }.menuOrder(.fixed)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: language.name)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(minHeight: TranslationButton.headerButtonSize)
                }
                .menuOrder(.fixed)
                .buttonStyle(.borderless)
                .tint(.primary)
                .accessibilityIdentifier("readerLanguage")
            } else {
                Text("Read in Burmese")
            }
        }
        .font(.headline)
        .padding(.horizontal, TranslationButton.titleInset)
        .frame(maxWidth: .infinity, minHeight: TranslationButton.headerButtonSize)
        .padding(.top, TranslationButton.headerTopInset)
        .overlay(alignment: .topTrailing) {
            if case .result(let text) = phase {
                ReaderCopyButton(text: text, current: current)
                    .frame(width: TranslationButton.headerSideInset + TranslationButton.headerButtonSize)
                    .id(attempt)
            }
        }
    }

    private func options(_ languages: [TranslationTarget]) -> some View {
        ForEach(languages, id: \.self) { choice in
            Button { start(choice) } label: {
                if language == choice { Label(choice.menuTitle, systemImage: "checkmark") }
                else { Text(verbatim: choice.menuTitle) }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .detecting, .checkingPack, .translating:
            ProgressView(download ? "Downloading…" : "ဘာသာပြန်နေသည်…")
        case .original, .result:
            EmptyView()
        case .needsPack:
            if let language {
                Text("Download \(language.name) and English for offline translation?")
                TranslationButton(title: "Download", identifier: "downloadTranslationLanguage", style: .primary) {
                    start(language, downloadPack: true)
                }
            }
        case .failure(let message):
            Text(verbatim: message)
            if let language {
                TranslationButton(title: "Try Again", identifier: "retryTranslation", style: .primary) { start(language) }
            }
        }
    }

    private func start(_ choice: TranslationTarget, downloadPack: Bool = false) {
        guard current() else { return }
        attempt = UUID()
        language = choice
        download = downloadPack
        installing(downloadPack)
        if choice == CopiedTextLanguage.burmese {
            phase = .original
        } else if choice == .english {
            phase = .translating
        } else if #available(iOS 18, *) {
            phase = .checkingPack
        } else {
            phase = .failure("This language requires iOS 18 or later.")
        }
    }

    private func active(_ request: UUID) -> Bool {
        !Task.isCancelled && request == attempt && current()
    }

    @available(iOS 18, *)
    private func appleStage(_ language: TranslationTarget, request: UUID) -> some View {
        let input = Locale.Language(identifier: language.rawValue)
        let english = Locale.Language(identifier: "en")
        return Color.clear.translationTask(source: input, target: english) { session in
            do {
                guard active(request) else { return }
                if download { try await session.prepareTranslation() }
                guard active(request) else { return }
                installing(false)
                download = false
                let text = try await TranslationDraft.translateLines(source) { line in
                    guard active(request) else { throw CancellationError() }
                    return try await session.translate(line).targetText
                }
                await readEnglish(text, request: request)
            } catch {
                guard active(request) else { return }
                installing(false)
                phase = download && TranslationLanguages.wasCancelled(error) ? .needsPack
                    : .failure("Translation unavailable. Check \(language.name) in MBoard → Translation.")
            }
        }
    }

    @MainActor private func readEnglish(_ text: String, request: UUID) async {
        guard active(request), let model = TranslationModel.shared else { return }
        do {
            let output: String
            do {
                output = try await OfflineTranslator.shared.translate(text, directory: model.directory, target: .burmese)
            } catch OfflineTranslator.Failure.memory {
                guard active(request) else { return }
                await releaseMemory()
                try await Task.sleep(for: .milliseconds(150))
                guard active(request) else { return }
                output = try await OfflineTranslator.shared.translate(text, directory: model.directory, target: .burmese)
            }
            guard active(request) else { return }
            phase = .result(output)
            UIAccessibility.post(notification: .announcement, argument: output)
        } catch {
            guard active(request) else { return }
            switch error {
            case OfflineTranslator.Failure.memory: phase = .failure("Low keyboard memory. Wait a moment, then tap Try Again.")
            case OfflineTranslator.Failure.missingModel: phase = .failure("Download the model in MBoard → Translation.")
            default: phase = .failure("ဘာသာပြန်၍ မရပါ။ စာတိုတိုဖြင့် ပြန်စမ်းပါ။")
            }
        }
    }
}

private struct ReaderCopyButton: UIViewRepresentable {
    let text: String
    let current: () -> Bool

    func makeUIView(context: Context) -> UIView {
        let header = UIView()
        let button = UIButton(type: .system)
        TranslationButton.installCopy(button, in: header)
        button.accessibilityIdentifier = "copyTranslation"
        button.accessibilityLabel = "Copy translation"
        button.addAction(UIAction { [weak button] _ in
            guard current(), let button else { return }
            let clipboard = UIPasteboard.general
            let previous = clipboard.changeCount
            clipboard.string = text
            let copied = clipboard.changeCount != previous
            let message = copied ? "Translation copied" : "Couldn’t copy translation"
            button.configuration?.image = UIImage(systemName: copied ? "checkmark" : "doc.on.doc")
            button.accessibilityLabel = message
            UIAccessibility.post(notification: .announcement, argument: message)
        }, for: .touchUpInside)
        return header
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
