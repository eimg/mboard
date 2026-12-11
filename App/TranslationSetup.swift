import CryptoKit
import SwiftUI
import Translation

/// Downloads run in the containing app, never in the keyboard. Both apps stage
/// separately so that cancellation cannot remove another process's download.
@MainActor
final class TranslationDownload: ObservableObject {
    static let shared = TranslationDownload()
    @Published private(set) var ready = TranslationModel.shared?.installed == true
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?
    private var task: Task<Void, Never>?

    func refresh() {
        ready = TranslationModel.shared?.installed == true
        if ready { error = nil }
    }
    func cancel() { task?.cancel() }
    func remove() {
        guard let model = TranslationModel.shared else { error = "Shared storage is unavailable."; return }
        do {
            try model.remove()
            error = nil
        } catch { self.error = "Couldn’t remove the model. " + error.localizedDescription }
        ready = model.installed
    }

    func download() {
        refresh()
        guard !ready, task == nil else { return }
        guard let model = TranslationModel.shared else { error = "Shared storage is unavailable."; return }
        error = nil
        progress = 0
        task = Task {
            defer { task = nil; progress = nil; refresh() }
            do {
                let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: staging) }
                let base = URL(string: "https://huggingface.co/freococo/MyanmarTranslator-210M-Pro/resolve/\(TranslationModel.revision)/")!
                var completed: Int64 = 0
                for asset in TranslationModel.assets {
                    try Task.checkCancellation()
                    let offset = completed
                    let reporter = ProgressReporter { written in
                        guard let previous = self.progress else { return }
                        self.progress = max(previous, min(1, Double(offset + written) / Double(TranslationModel.size)))
                    }
                    let (file, response) = try await URLSession.shared.download(from: base.appendingPathComponent(asset.name), delegate: reporter)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
                    let target = staging.appendingPathComponent(asset.name)
                    try FileManager.default.moveItem(at: file, to: target)
                    try await Self.verify(target, expected: asset.sha256)
                    completed += asset.bytes
                }
                try Task.checkCancellation()
                try Data().write(to: staging.appendingPathComponent("ready"), options: .atomic)
                try model.publish(from: staging)
            } catch {
                if !Task.isCancelled { self.error = "Download failed. " + error.localizedDescription }
            }
        }
    }

    nonisolated static func verify(_ url: URL, expected: String) async throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var digest = SHA256()
        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == expected else {
            throw URLError(.cannotDecodeContentData)
        }
    }
}

private final class ProgressReporter: NSObject, URLSessionDownloadDelegate, Sendable {
    let update: @MainActor @Sendable (Int64) -> Void
    init(_ update: @escaping @MainActor @Sendable (Int64) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        Task { @MainActor in update(totalBytesWritten) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

struct TranslationSetup: View {
    @ObservedObject private var download = TranslationDownload.shared
    @Environment(\.scenePhase) private var scene
    @State private var confirmRemoval = false
    @State private var showGuide = false

    var body: some View {
        List {
            Section {
                Label("Burmese → English", systemImage: "character.bubble")
                if let progress = download.progress {
                    ProgressView(value: progress) { Text(progress >= 1 ? "Verifying…" : "Downloading…") }
                    Button("Cancel") { download.cancel() }
                } else if download.ready {
                    Label("Ready offline", systemImage: "checkmark.circle").foregroundStyle(.green)
                    Button("Remove Model", role: .destructive) { confirmRemoval = true }
                } else {
                    Button("Download Model (424 MB)") { download.download() }
                        .accessibilityIdentifier("downloadTranslationModel")
                }
                if let error = download.error { Text(error).foregroundStyle(.red) }
            } footer: {
                if download.ready {
                    Text("Place the cursor at the end of your Burmese draft without selecting text, then tap Translate next to the keyboard microphone. MBoard and MSpeech share this offline model.")
                } else {
                    Text("If you downloaded the model in MSpeech, open the updated MSpeech app once. Otherwise, download it from Hugging Face here. No typed text is sent.")
                }
            }
            Section {
                Button { showGuide = true } label: {
                    Label(ToolbarTranslationGuide.title, systemImage: "questionmark.circle")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("openTranslationGuide")
            }
            if #available(iOS 18, *) { AppleLanguageSetup() }
        }
        .navigationTitle("Translation")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { download.refresh() }
        .sheet(isPresented: $showGuide) {
            NavigationStack {
                ToolbarTranslationGuide()
                    .toolbar { SheetCloseItem(identifier: "closeTranslationGuide") { showGuide = false } }
            }
        }
        .onChange(of: scene) { if $0 == .active { download.refresh() } }
        .alert("Remove the shared model?", isPresented: $confirmRemoval) {
            Button("Remove", role: .destructive) { download.remove() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Both MBoard and MSpeech will need to download it again. Saved notes are unaffected.") }
    }
}

struct ToolbarTranslationGuide: View {
    static let title = "ကီးဘုတ်မှ တိုက်ရိုက် ဘာသာပြန်နည်း"
    @ScaledMetric(relativeTo: .body) private var spacing: CGFloat = 8

    var body: some View {
        List {
            step("English မော်ဒယ်ကို ပြင်ဆင်ပါ",
                 "MBoard → Translation တွင် Ready offline ဟု ပြလျှင် အသင့်ဖြစ်ပါပြီ။ MSpeech တွင် ဒေါင်းလုဒ်လုပ်ထားပြီးပါက နောက်ဆုံးဗားရှင်း MSpeech ကို တစ်ကြိမ်ဖွင့်ပါ။ မော်ဒယ် မရှိသေးလျှင် Download Model (424 MB) ကို နှိပ်ပါ။")
            step("Translate ခလုတ်ကို နှိပ်ပါ",
                 "ဘာသာပြန်လိုသော မြန်မာစာထဲတွင် စာမရွေးဘဲ Cursor ချထားပါ။ ကီးဘုတ်ပေါ်ရှိ မိုက်ခရိုဖုန်းဘေးမှ Translate ကို နှိပ်ပါ။ Allow Full Access ဖွင့်ရန်၊ MSpeech ဖွင့်ထားရန်နှင့် Back Tap သတ်မှတ်ရန် မလိုပါ။")
            if #available(iOS 18, *) {
                step("ဘာသာစကား ရွေးပါ",
                     "ဘာသာပြန်ချက်အပေါ်ရှိ ဘာသာစကားအမည်ကို နှိပ်ပါ။ More Languages တွင် အခြားဘာသာစကားများကို ရွေးနိုင်သည်။ လိုအပ်ပါက Download ကို နှိပ်ပြီး Apple ၏ ညွှန်ကြားချက်အတိုင်း ဆက်လုပ်ပါ။ နောက်တစ်ကြိမ်တွင် နောက်ဆုံး ဘာသာပြန်အောင်မြင်ခဲ့သော ဘာသာစကားကို သုံးပေးမည်။")
            }
            step("ဘာသာပြန်ချက်ကို စစ်ဆေးပါ",
                 "မူရင်းစာနှင့် ဘာသာပြန်ချက် နှစ်ခုလုံး ဝါကျတိုတစ်ကြောင်းစီ ဖြစ်လျှင် “အစားထိုးပါ” ကို နှိပ်နိုင်သည်။ စာရှည်လျှင်၊ ဝါကျ သို့မဟုတ် စာကြောင်း တစ်ကြောင်းထက်ပိုလျှင်၊ မူရင်းစာတစ်ခုလုံးကို တစ်ကြိမ်တည်း မဖတ်နိုင်လျှင် “အောက်မှာ ထည့်ပါ” ကိုသာ အသုံးပြုနိုင်သည်။ “အောက်မှာ ထည့်ပါ” ပေါ်လျှင် မူရင်းစာကို မဖျက်ဘဲ တစ်ကြောင်းခြား၍ ဘာသာပြန်ချက်ကို ထည့်ပေးမည်။ ဤနည်းဖြင့် ထည့်သည့်အခါ Undo မရပါ။ မပြောင်းလိုလျှင် “မလုပ်တော့ပါ” ကို နှိပ်ပါ။ အစားထိုးပြီးနောက် Undo ပေါ်လာလျှင် စာမရိုက်မီ သို့မဟုတ် Cursor မရွှေ့မီ နှိပ်၍ မူရင်းစာကို ပြန်ယူနိုင်သည်။")
            step("ဘာသာပြန်၍ မရလျှင်",
                 "အသံဖြင့် စာရေးနေပါက အရင်ရပ်ပါ။ စာလုံး ၂,၀၀၀ အထိ ဘာသာပြန်နိုင်ပါသည်။ စာရှည်လျှင် အပိုင်းလိုက် ဘာသာပြန်သဖြင့် ခဏစောင့်ပေးပါ။ မှတ်ဉာဏ် မလုံလောက်လျှင် MBoard က တစ်ကြိမ် အလိုအလျောက် ပြန်စမ်းပေးပါမည်။ သတိပေးချက် ပေါ်နေသေးလျှင် ခဏစောင့်ပြီး Try Again ကို နှိပ်ပါ။")
        }
        .navigationTitle("Translate")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(verbatim: detail).foregroundStyle(.secondary)
        }
        .lineSpacing(spacing)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, spacing)
    }
}

@available(iOS 18, *)
private struct AppleLanguageSetup: View {
    @State private var languages: TranslationLanguages?
    @State private var configuration: TranslationSession.Configuration?
    @State private var failure = false
    @Environment(\.scenePhase) private var scene
    var body: some View {
        Section {
            if let languages {
                if languages.primary.count == 1 && languages.more.isEmpty {
                    Text("No additional languages are available on this device.").foregroundStyle(.secondary)
                }
                ForEach(languages.primary.filter { $0 != .english } + languages.more, id: \.self) { language in
                    let installed = languages.installed.contains(language)
                    Button {
                        configuration = .init(source: .init(identifier: "en"), target: .init(identifier: language.rawValue))
                    } label: {
                        HStack {
                            Text(verbatim: language.menuTitle).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: installed ? "checkmark" : "arrow.down.circle")
                        }
                    }
                    .disabled(installed || configuration != nil)
                    .accessibilityValue(installed ? "Installed" : "Download")
                }
            } else {
                ProgressView().accessibilityIdentifier("loadingTranslationLanguages")
            }
            if failure { Text("Language download unavailable. Please try again.").foregroundStyle(.secondary) }
        } header: { Text("Apple languages") } footer: {
            Text("Other languages use the English result. Choose a language to install its offline pack with Apple.")
        }
        .task(id: scene) {
            guard languages == nil || scene == .active else { return }
            let catalog = await TranslationLanguages.load()
            if !Task.isCancelled { languages = catalog }
        }
        .translationTask(configuration) { session in
            defer { configuration = nil }
            do {
                try await session.prepareTranslation()
                failure = false
            } catch {
                failure = !Task.isCancelled
            }
            guard !Task.isCancelled else { return }
            let catalog = await TranslationLanguages.load()
            if !Task.isCancelled { languages = catalog }
        }
    }
}
