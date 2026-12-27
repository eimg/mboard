import CryptoKit
import SwiftUI
import Translation

struct NoteTranslationRequest {
    let id: UUID
    let source: String
    let target: TranslationTarget
    private let digest: String
    var cacheKey: String { "\(target.rawValue)/\(digest)" }
    var englishKey: String { "en/\(digest)" }

    init(_ note: SavedTranscript, target: TranslationTarget = .english) {
        id = note.id
        source = note.displayedText
        self.target = target
        digest = Data(SHA256.hash(data: Data(source.utf8))).base64EncodedString()
    }

    func cachedLanguage(for key: String) -> TranslationTarget? {
        let parts = key.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1] == digest else { return nil }
        return TranslationTarget(rawValue: String(parts[0]))
    }

    func matches(_ note: SavedTranscript) -> Bool {
        id == note.id && source.utf8.elementsEqual(note.displayedText.utf8)
    }
}

struct TranslationToggle: View {
    @Binding var selection: TranslationTarget?
    let defaultTarget: TranslationTarget
    var inReader = false
    var longNote = false

    private var symbol: String {
        if #available(iOS 18, *) { return "translate" }
        return "character.bubble"
    }

    var body: some View {
        let visible = selection != nil
        let target = selection ?? defaultTarget
        let returnToOriginal = visible && longNote
        return Button {
            if !visible { TranslationDownload.shared.refresh() }
            selection = visible ? nil : target
        } label: {
            HStack(spacing: 6) {
                if returnToOriginal {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 11, weight: .semibold))
                }
                Image(systemName: symbol).font(.system(size: 17))
            }
            .frame(width: 44, height: 44)
            .foregroundStyle(visible ? Color.accentColor : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(returnToOriginal ? "Return to original transcript" :
                            (visible ? "Hide \(target.name) translation" : "Show \(target.name) translation"))
        .accessibilityIdentifier(inReader ? "toggleFullTranslation" : "toggleTranslation")
    }
}

enum TranslationFailure: String {
    case unavailable = "ဘာသာပြန်နိုင်ခြင်းမရှိပါ"
    case cancelled = "ဘာသာပြန်ခြင်း ဆက်မလုပ်ခဲ့ပါ"

    init(_ error: Error) {
        self = TranslationLanguages.wasCancelled(error) ? .cancelled : .unavailable
    }
}

private struct TranslationFailureRow: View {
    let failure: TranslationFailure
    let retry: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var leading: CGFloat = 10

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 2) { content }
        }
        .font(.subheadline)
        .lineSpacing(leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var content: some View {
        Text(verbatim: failure.rawValue)
            .foregroundStyle(.secondary)
            .padding(.vertical, leading / 2)
        Button(action: retry) {
            Text("ပြန်လုပ်ကြည့်မည်")
                .padding(.vertical, leading / 2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("retryTranslation")
    }
}

// Keep failures and unsaved output across transitions between the card and reader.
struct NoteTranslationState {
    // Swift String equality can hide a change of normalization. Observe the
    // same exact bytes that identify a saved translation, without hashing on redraw.
    struct Version: Equatable {
        let entry: SavedTranscript

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.entry.id == rhs.entry.id && lhs.entry.displayedText.utf8.elementsEqual(rhs.entry.displayedText.utf8)
        }
    }

    mutating func removeObsoleteResults(for previous: SavedTranscript, after update: Version) {
        guard !unsaved.isEmpty || !failures.isEmpty,
              !update.entry.containsVersion(previous.displayedText) else { return }
        let request = NoteTranslationRequest(previous)
        unsaved = unsaved.filter { request.cachedLanguage(for: $0.key) == nil }
        failures = failures.filter { request.cachedLanguage(for: $0.key) == nil }
    }

    var failures: [String: TranslationFailure] = [:]
    var unsaved: [String: String] = [:]
    #if DEBUG && targetEnvironment(simulator)
    var simulatePackCancellation = ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_CANCEL_PACK"] == "1"
    #endif
}

struct NoteTranslationResult: View {
    let session: RecordingSession
    let request: NoteTranslationRequest
    let translations: [String: String]
    let preview: Bool
    let active: Bool
    @Binding var transient: NoteTranslationState
    var closeInline: (() -> Void)? = nil
    let select: (TranslationTarget) -> Void
    @ObservedObject private var download = TranslationDownload.shared
    @available(iOS 18, *)
    private static let catalog = Task { await TranslationLanguages.load() }
    @State private var languages = TranslationLanguages(supported: [])

    private var languageMenu: some View {
        Menu {
            if #available(iOS 18, *) {
                let saved = Set(translations.keys.compactMap(request.cachedLanguage)
                                + transient.unsaved.keys.compactMap(request.cachedLanguage))
                let choices = TranslationLanguages(supported: Set(languages.primary + languages.more).union(saved))
                    .choices(for: request.target)
                let cached = closeInline != nil ? [] : saved.filter { !$0.staysInMoreLanguages }.sorted { $0.name < $1.name }
                let quick = choices.quick.filter { !cached.contains($0) }
                let more = choices.more.filter { !cached.contains($0) }
                if !cached.isEmpty {
                    languageButtons(cached)
                    if !quick.isEmpty { Divider() }
                }
                languageButtons(quick)
                if !more.isEmpty {
                    Divider()
                    Menu("More Languages") { languageButtons(more) }
                        .menuOrder(.fixed)
                }
            } else {
                languageButtons([.english])
            }
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: request.target.name)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .menuOrder(.fixed)
        .accessibilityIdentifier(preview ? "translationLanguage" : "fullTranslationLanguage")
    }

    private var modelDirectory: URL? {
        #if DEBUG && targetEnvironment(simulator)
        // Exercise removal without modifying either app’s shared model.
        if ProcessInfo.processInfo.environment["MBOARD_TEST_NOTE_NO_MODEL"] == "1" { return nil }
        #endif
        return download.ready ? TranslationModel.shared?.directory : nil
    }

    private var result: String? { translations[request.cacheKey] ?? transient.unsaved[request.cacheKey] }

    var body: some View {
        HStack {
            if #available(iOS 18, *) {
                languageMenu.task { languages = await Self.catalog.value }
            } else {
                Text("English").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            Spacer()
            if let result, closeInline != nil {
                if request.target == .english || SystemReading.voice(request.target.rawValue) != nil {
                    NoteSpeaker(source: .translation(request.id, request.cacheKey), text: result, target: request.target.rawValue)
                }
                CopyTranscriptButton(text: result, inReader: !preview, translationLanguage: request.target.name)
                    .accessibilityIdentifier(preview ? "copyTranslation" : "copyFullTranslation")
            }
            if let closeInline {
                Button(action: closeInline) {
                    Label("Close translation", systemImage: "xmark")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .accessibilityIdentifier(preview ? "closeTranslation" : "closeFullTranslation")
            }
        }
        if let result {
            if closeInline != nil {
                NoteText(text: result, preview: preview).font(.body)
                    .burmeseLineSpacing()
                    .accessibilityIdentifier(preview ? "translationResult" : "fullTranslation")
                NotePlayback(source: .translation(request.id, request.cacheKey))
            }
            if transient.unsaved[request.cacheKey] != nil {
                Text("This translation couldn’t be saved.").font(.footnote).foregroundStyle(.secondary)
                Button("Retry Save") { save(result) }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier(preview ? "retrySaveTranslation" : "retrySaveFullTranslation")
            }
        } else if !active {
            // Only the visible presentation should run inference or request an iOS download.
            progress
        } else if let failure = transient.failures[request.cacheKey] {
            TranslationFailureRow(failure: failure) { transient.failures[request.cacheKey] = nil }
        } else if let english = translations[request.englishKey] ?? transient.unsaved[request.englishKey] {
            if #available(iOS 18, *) {
                appleTranslation(english)
            }
        } else if let directory = modelDirectory {
            progress.task { await translateEnglish(directory) }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Download the shared English model to translate notes offline. Your text stays on this device.")
                    .font(.subheadline).foregroundStyle(.secondary)
                EnglishModelDownload(download: download)
                if let error = download.error {
                    Text(error).font(.footnote).foregroundStyle(.red).burmeseLineSpacing(relativeTo: .footnote)
                }
            }
            .buttonStyle(.borderless)
            .fixedSize(horizontal: false, vertical: true)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                download.refresh()
            }
        }
    }

    private func languageButtons(_ choices: [TranslationTarget]) -> some View {
        ForEach(choices, id: \.self) { language in
            Toggle(isOn: Binding(
                get: { language == request.target },
                set: { selected in
                    if selected { select(language) }
                }
            )) {
                Text(verbatim: language.menuTitle)
            }
        }
    }

    private var progress: some View {
        ProgressView("Translating…").controlSize(.small)
    }

    @MainActor private func translateEnglish(_ directory: URL) async {
        do {
            let english = try await OfflineTranslator.shared.translate(request.source, directory: directory, savedNote: true)
            try Task.checkCancellation()
            if request.target == .english {
                save(english)
            } else {
                // Publishing the English cache entry starts the Apple stage without displaying it.
                guard let note = session.entries.first(where: { request.matches($0) }) else { return }
                do { try session.saveTranslation(english, for: NoteTranslationRequest(note)) }
                catch { if !Task.isCancelled { transient.unsaved[request.englishKey] = english } }
            }
        } catch OfflineTranslator.Failure.missingModel {
            download.refresh()
        } catch {
            if !Task.isCancelled { transient.failures[request.cacheKey] = TranslationFailure(error) }
        }
    }

    @available(iOS 18, *)
    private func appleTranslation(_ english: String) -> some View {
        let source = Locale.Language(identifier: "en")
        let target = Locale.Language(identifier: request.target.rawValue)
        return progress.translationTask(source: source, target: target) { translator in
            do {
                try Task.checkCancellation()
                guard transient.failures[request.cacheKey] == nil else { return }
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_CANCEL_PACK"] == "1" {
                    if transient.simulatePackCancellation {
                        transient.simulatePackCancellation = false
                        throw CocoaError(.userCancelled)
                    }
                    save("こんにちは")
                    return
                }
                #endif
                let status = await LanguageAvailability().status(from: source, to: target)
                try Task.checkCancellation()
                guard status != .unsupported else {
                    transient.failures[request.cacheKey] = .unavailable
                    return
                }
                // translate asks for missing packs itself. A separate preparation
                // request can present the download sheet again after dismissal.
                guard transient.failures[request.cacheKey] == nil else { return }
                let output = try await TranslationDraft.translateLines(english) { line in
                    let parts = try TranslationDraft.sections(line, limit: 1200)
                    var output: [String] = []
                    for part in parts {
                        try Task.checkCancellation()
                        let value = try await translator.translate(part).targetText
                        guard !value.allSatisfy(\.isWhitespace) else { throw TranslationDraft.Failure.invalidInput }
                        output.append(value)
                    }
                    return output.joined(separator: " ")
                }
                save(output)
            } catch {
                guard !Task.isCancelled else { return }
                transient.failures[request.cacheKey] = TranslationFailure(error)
            }
        }
    }

    @MainActor private func save(_ text: String) {
        guard !Task.isCancelled, session.entries.contains(where: request.matches) else { return }
        do {
            // A failed intermediate write can recover with the final result.
            try session.saveTranslation(text, for: request, intermediateEnglish: transient.unsaved[request.englishKey])
            transient.unsaved[request.englishKey] = nil
            transient.unsaved[request.cacheKey] = nil
        } catch {
            if !Task.isCancelled { transient.unsaved[request.cacheKey] = text }
        }
    }
}
