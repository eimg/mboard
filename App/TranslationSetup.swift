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
    @Published private(set) var savedBytes: Int64 = 0
    private var task: Task<Void, Never>?
    private var activeAsset: UUID?
    private let staging = URL.cachesDirectory.appendingPathComponent("Translation-\(TranslationModel.revision)", isDirectory: true)

    init() { refresh() }

    func refresh() {
        ready = TranslationModel.shared?.installed == true
        if ready {
            error = nil
            if task == nil { try? FileManager.default.removeItem(at: staging) }
        }
        savedBytes = TranslationModel.assets.reduce(0) {
            $0 + min($1.bytes, TranslationTransfer.size(staging.appendingPathComponent($1.name)))
        }
    }
    func pause() { task?.cancel() }
    func discard() {
        guard task == nil else { return }
        do {
            try FileManager.default.removeItem(at: staging)
            error = nil
        } catch { self.error = error.localizedDescription }
        refresh()
    }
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
        progress = Double(savedBytes) / Double(TranslationModel.size)
        task = Task {
            defer { task = nil; activeAsset = nil; progress = nil; refresh() }
            do {
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                let base = URL(string: "https://huggingface.co/freococo/MyanmarTranslator-210M-Pro/resolve/\(TranslationModel.revision)/")!
                var completed: Int64 = 0
                for asset in TranslationModel.assets {
                    let id = UUID()
                    activeAsset = id
                    let offset = completed
                    let file = staging.appendingPathComponent(asset.name)
                    let initial = TranslationTransfer.size(file)
                    try await TranslationTransfer.fetch(from: base.appendingPathComponent(asset.name), to: file,
                                                        bytes: asset.bytes, sha256: asset.sha256) { written in
                        // A cached tokenizer is verified first. Keep the existing model progress visible.
                        guard initial != asset.bytes else { return }
                        Task { @MainActor in
                            guard self.activeAsset == id else { return }
                            self.progress = Double(offset + written) / Double(TranslationModel.size)
                        }
                    }
                    completed += asset.bytes
                }
                try Task.checkCancellation()
                try Data().write(to: staging.appendingPathComponent("ready"), options: .atomic)
                try model.publish(from: staging)
            } catch {
                if !Task.isCancelled {
                    self.error = (error as? URLError)?.code == .cannotDecodeContentData
                        ? "The downloaded file failed verification. Try again to download a fresh copy."
                        : "Download failed. " + error.localizedDescription
                }
            }
        }
    }
}

/// The same transfer can be started or resumed from a note or the setup screen.
struct EnglishModelDownload: View {
    @ObservedObject var download: TranslationDownload

    var body: some View {
        if let progress = download.progress {
            ProgressView(value: progress) { Text(progress >= 1 ? "Verifying…" : "Downloading…") }
            Text("\(Int(progress * 424)) of 424 MB · \(Int(progress * 100))%")
                .monospacedDigit().foregroundStyle(.secondary)
            Button("Pause") { download.pause() }
        } else {
            let saved = download.savedBytes
            Button(saved > 0 ? "Resume Download" : download.error == nil ? "Download Model (424 MB)" : "Try Again") {
                download.download()
            }
            .accessibilityIdentifier("downloadTranslationModel")
            if saved > 0 {
                Text("\(saved / 1_000_000) of 424 MB saved").foregroundStyle(.secondary)
                Button("Cancel Download", role: .destructive) { download.discard() }
            }
        }
    }
}

struct TranslationSetup: View {
    @ObservedObject private var download = TranslationDownload.shared
    @Environment(\.scenePhase) private var scene
    @State private var confirmRemoval = false
    @State private var showGuide = false
    @ScaledMetric(relativeTo: .body) private var guideLabelSpacing: CGFloat = 5

    var body: some View {
        List {
            Section {
                Label("Burmese ↔ English", systemImage: "character.bubble")
                if download.ready && download.progress == nil {
                    Label("Ready offline", systemImage: "checkmark.circle").foregroundStyle(.green)
                    Button("Remove Model", role: .destructive) { confirmRemoval = true }
                } else {
                    EnglishModelDownload(download: download)
                }
                if let error = download.error { Text(error).foregroundStyle(.red) }
            } footer: {
                if download.ready {
                    Text("Tap Translate at the end of a Burmese draft with no selection. Copy a message, then tap the MBoard logo and choose Read in Burmese. You can also hold Translate. Reading copied text requires Allow Full Access. Saved MSpeech Lite notes also offer Translate beside Copy. MBoard and MSpeech share this offline model.")
                } else {
                    Text("If you downloaded the model in MSpeech, open the updated MSpeech app once. Otherwise, download it from Hugging Face here. Your drafts and notes stay on this device.")
                }
            }
            Section {
                Button { showGuide = true } label: {
                    Label(ToolbarTranslationGuide.title, systemImage: "questionmark.circle")
                        .lineSpacing(guideLabelSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, guideLabelSpacing)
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
    static let title = "ကီးဘုတ်တွင် ဘာသာပြန်ခြင်း"

    var body: some View {
        let symbol = UIImage(systemName: "translate") == nil ? "character.bubble" : "translate"
        let icon = Text(Image(systemName: symbol)).accessibilityLabel("Translate")
        let clipboard = Text(Image(systemName: "doc.on.clipboard")).accessibilityLabel("Clipboard")
        List {
            BurmeseGuideStep(heading: "English ဘာသာပြန်စနစ်",
                             detail: Text("Translation တွင် Burmese ↔ English Model ကို Download ရယူပါ။"))
            BurmeseGuideStep(heading: "ဘာသာပြန်ခြင်း",
                             detail: Text("အသံဖြင့်ဖြစ်စေ၊ ကီးဘုတ်ဖြင့်ဖြစ်စေ စာရေးပါ။ ပြီးလျှင် ကီးဘုတ်ပေါ်ရှိ \(icon) ကို နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "မြန်မာလို ဖတ်ရန်",
                             detail: Text("Allow Full Access ဖွင့်ထားပါ။ ဖတ်လိုသည့်စာကို Copy လုပ်ပြီး MBoard လိုဂိုကို နှိပ်ပါ။ \(clipboard) Read in Burmese ကို ရွေးပါ။ \(icon) ကို ဖိထား၍လည်း ဖတ်နိုင်သည်။ မူရင်းဘာသာစကား မှားနေလျှင် အပေါ်ရှိ ဘာသာစကားအမည်ကို နှိပ်ပြီး ပြောင်းနိုင်သည်။"))
            if #available(iOS 18, *) {
                BurmeseGuideStep(heading: "အခြားဘာသာစကား",
                                 detail: Text("ဘာသာပြန်ပြီးနောက် အခြားဘာသာစကားကို ရွေးနိုင်သည်။ Apple ၏ လမ်းညွှန်ချက်အတိုင်း လိုအပ်သည်များကို ဆက်လက်၍ Download ရယူရပါသည်။ တစ်ကြိမ် ရယူပြီးလျှင် ထပ်မံရယူရန် မလိုတော့ပါ။"))
            }
            BurmeseGuideStep(heading: "ကန့်သတ်ချက်",
                             detail: Text("စာလုံးရေ ၂၀၀၀ အထိသာ အများဆုံး လက်ခံသည်။"))
            BurmeseGuideStep(heading: "သတိပြုရန်",
                             detail: Text("ဘာသာပြန်ရာတွင် လွဲချော်မှုများ ရှိနိုင်ပါသည်။ ဖတ်ရှုစစ်ဆေးပြီးမှသာ အသုံးပြုသင့်ပါသည်။"))
            BurmeseGuideStep(heading: "စာဆုံးရှုံးမှု",
                             detail: Text("စာတိုတစ်ကြောင်းချင်းကို ဘာသာပြန်ပြီး အစားထိုးလိုက်သည့်အခါ Undo ပေါ်လာလျှင် မူလစာသားကို ပြန်ယူနိုင်သည်။ စာရှည်လျှင် Undo လုပ်၍ မရနိုင်ပါ။ အစားထိုးလိုက်လျှင် မိမိ၏ မူလစာသား ဆုံးရှုံးနိုင်သည်ကို သတိပြုပါ။"))
        }
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

@available(iOS 18, *)
private struct AppleLanguageSetup: View {
    @State private var languages: TranslationLanguages?
    @State private var configuration: TranslationSession.Configuration?
    @State private var installing: TranslationTarget?
    @State private var failed: TranslationTarget?
    @Environment(\.scenePhase) private var scene
    var body: some View {
        Section {
            if let languages {
                if languages.primary.count == 1 && languages.more.isEmpty {
                    Text("No additional languages are available on this device.").foregroundStyle(.secondary)
                }
                ForEach(languages.primary.filter { $0 != .english } + languages.more, id: \.self) { language in
                    let installed = languages.installed.contains(language)
                    let busy = installing == language
                    Button {
                        failed = nil
                        installing = language
                        configuration = .init(source: .init(identifier: "en"), target: .init(identifier: language.rawValue))
                    } label: {
                        HStack {
                            Text(verbatim: language.menuTitle).foregroundStyle(.primary)
                            Spacer()
                            if busy {
                                ProgressView().controlSize(.small)
                                Text("Installing…").font(.footnote)
                            } else if failed == language && !installed {
                                Text("Try Again")
                            } else {
                                Image(systemName: installed ? "checkmark" : "arrow.down.circle")
                            }
                        }
                    }
                    .disabled(installed || installing != nil)
                    .accessibilityValue(busy ? "Installing" : installed ? "Installed" : failed == language ? "Try Again" : "Download")
                    if failed == language && !installed {
                        Text("Couldn’t install \(language.name). Check your connection and available storage or choose another language.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else {
                ProgressView().accessibilityIdentifier("loadingTranslationLanguages")
            }
        } header: { Text("Apple languages") } footer: {
            Text("Other languages use the English result. Choose a language to install its offline pack with Apple.")
        }
        .task(id: scene) {
            guard installing == nil, languages == nil || scene == .active else { return }
            let catalog = await TranslationLanguages.load()
            if !Task.isCancelled, installing == nil { languages = catalog }
        }
        .translationTask(configuration) { session in
            guard let language = installing else { return }
            defer { configuration = nil; installing = nil }
            var prepared = false
            do {
                try await session.prepareTranslation()
                prepared = true
            } catch {
                if !Task.isCancelled && !TranslationLanguages.wasCancelled(error) { failed = language }
            }
            guard !Task.isCancelled else { return }
            var catalog = await TranslationLanguages.load()
            if !Task.isCancelled {
                // The system catalog may briefly lag a successful installation.
                if prepared { catalog.installed.insert(language) }
                languages = catalog
                if catalog.installed.contains(language) { failed = nil }
            }
        }
    }
}
