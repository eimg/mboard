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
    private let staging = URL.cachesDirectory.appendingPathComponent(TranslationPack.version, isDirectory: true)

    init() {
        let oldCache = URL.cachesDirectory.appendingPathComponent("Translation-\(TranslationModel.revision)")
        try? FileManager.default.removeItem(at: oldCache)
        try? FileManager.default.removeItem(at: staging.appendingPathComponent("install"))
        refresh()
    }

    func refresh() {
        ready = TranslationModel.shared?.installed == true
        if ready {
            error = nil
            if task == nil { try? FileManager.default.removeItem(at: staging) }
        }
        savedBytes = TranslationPack.assets.reduce(0) {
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
        progress = Double(savedBytes) / Double(TranslationPack.size)
        task = Task {
            defer { task = nil; activeAsset = nil; progress = nil; refresh() }
            do {
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                let base = TranslationPack.base
                let space = try? staging.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                if let capacity = space?.volumeAvailableCapacityForImportantUsage,
                   capacity < TranslationPack.size - savedBytes + TranslationModel.size {
                    throw CocoaError(.fileWriteOutOfSpace)
                }
                var completed: Int64 = 0
                for asset in TranslationPack.assets {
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
                            self.progress = Double(offset + written) / Double(TranslationPack.size)
                        }
                    }
                    completed += asset.bytes
                }
                try Task.checkCancellation()
                activeAsset = nil
                progress = 1
                try await TranslationPack.install(from: staging, into: model)
            } catch {
                if let failure = error as? CocoaError, failure.code == .fileWriteOutOfSpace {
                    self.error = "Free up space for the download and the 424 MB installed model, then try again."
                } else if !Task.isCancelled {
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
            ProgressView(value: progress) { Text(progress >= 1 ? "Installing…" : "Downloading…") }
            Text("\(Int(progress * 266)) of 266 MB · \(Int(progress * 100))%")
                .monospacedDigit().foregroundStyle(.secondary)
            Button("Pause") { download.pause() }
        } else {
            let saved = download.savedBytes
            Button(saved > 0 ? "Resume Download" : download.error == nil ? "Download Model (266 MB)" : "Try Again") {
                download.download()
            }
            .accessibilityIdentifier("downloadTranslationModel")
            if saved > 0 {
                Text("\(saved / 1_000_000) of 266 MB saved").foregroundStyle(.secondary)
                Button("Cancel Download", role: .destructive) { download.discard() }
            }
        }
    }
}

struct TranslationSetup: View {
    @ObservedObject private var download = TranslationDownload.shared
    @Environment(\.scenePhase) private var scene
    @State private var confirmRemoval = false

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
                    Text("MBoard and MSpeech share this offline model. Open Translate & Listen for drafts or copied text. With Pro on, Translate uses the online service. Copied text and Shortcuts require Allow Full Access.")
                } else {
                    Text("Download from GitHub. The installed model uses 424 MB. Your drafts and notes stay on this device.")
                }
            }
            Section {
                GuideButton(title: ToolbarTranslationGuide.title, identifier: "TranslationGuide") {
                    ToolbarTranslationGuide()
                }
            }
            if #available(iOS 18, *) { AppleLanguageSetup() }
        }
        .setupColumn()
        .navigationTitle("Translation")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { download.refresh() }
        .onChange(of: scene) { if $0 == .active { download.refresh() } }
        .alert("Remove the shared model?", isPresented: $confirmRemoval) {
            Button("Remove", role: .destructive) { download.remove() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Both MBoard and MSpeech will need to download it again. Saved notes are unaffected.") }
    }
}

struct ToolbarTranslationGuide: View {
    static let title = "ဘာသာပြန်နည်း"

    var body: some View {
        let symbol = UIImage(systemName: "translate") == nil ? "character.bubble" : "translate"
        let icon = Text(Image(systemName: symbol)).accessibilityLabel("")
        List {
            BurmeseGuideStep(heading: "အင်တာနက်မလိုဘဲ အသုံးပြုရန်",
                             detail: Text("MBoard → Translation တွင် Download Model (266 MB) ကို နှိပ်ပါ။ ပြီးလျှင် မြန်မာနှင့် အင်္ဂလိပ် နှစ်ဘာသာကို အင်တာနက်မလိုဘဲ ဘာသာပြန်နိုင်ပါသည်။"))
            BurmeseGuideStep(heading: "ရေးထားသောစာကို ဘာသာပြန်ရန်",
                             detail: Text("စာမရွေးဘဲ စာအဆုံးတွင် တစ်ချက်တို့ပါ။ ကီးဘုတ်ပေါ်ရှိ \(icon) Translate & Listen ကို ဖွင့်ပါ။ ဘာသာစကားကို စစ်ပြီး ညာဘက်ရှိ အပြာရောင် \(icon) ပုံကို နှိပ်ပါ။ Pro ဖွင့်ထားလျှင် အင်တာနက်သုံးပါမည်။"))
            BurmeseGuideStep(heading: "မူရင်းစာ မပျောက်စေရန်",
                             detail: Text("ဘာသာပြန်ချက်ကို စစ်ဆေးပြီး အမှန်ခြစ်ပုံကို နှိပ်ပါ။ မူရင်းစာပါ ထားလိုလျှင် “အောက်မှာထည့်ပါ” ကို နှိပ်ပါ။ “အစားထိုးပါ” ကို နှိပ်ပြီးလျှင် Undo ပေါ်လာမှသာ မူရင်းစာကို ပြန်ယူနိုင်ပါသည်။"))
            BurmeseGuideStep(heading: "ကူးထားသောစာကို မြန်မာလို ဖတ်ရန်",
                             detail: Text("MBoard အတွက် Allow Full Access ကို ဖွင့်ပါ။ စာကို Copy လုပ်ပြီး Translate & Listen တွင် Paste ကို နှိပ်ပါ။ မြန်မာကို ရွေးပြီး အပြာရောင် \(icon) ပုံကို နှိပ်ပါ။ နားထောင်ရန် စပီကာပုံကို နှိပ်ပါ။"))
            if #available(iOS 18, *) {
                BurmeseGuideStep(heading: "ဘာသာစကား ပြောင်းရန်",
                                 detail: Text("ဘယ်ဘက်ရှိ ဘာသာစကားအတိုကောက်ကို နှိပ်ပြီး ရွေးပါ။ အခြားဘာသာစကားများအတွက် More Languages ကို နှိပ်ပါ။ ဘာသာပြန်ရန် ညာဘက်ရှိ \(icon) ပုံကို နှိပ်ပါ။ လိုအပ်လျှင် Apple ၏ လမ်းညွှန်ချက်အတိုင်း ဘာသာစကားဖိုင်ကို ရယူပါ။"))
            }
            BurmeseGuideStep(heading: "MSpeech Lite မှတ်စုများ",
                             detail: Text("မှတ်စုဘေးရှိ Translate ကို နှိပ်ပါ။ ဘာသာပြန်ချက်ကို မှတ်စုနှင့်အတူ အလိုအလျောက် သိမ်းပေးပါသည်။ ပြန်ဖျောက်ရန် Translate ကို ထပ်နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "ကီးဘုတ်တွင် စာရှည်လျှင်",
                             detail: Text("စာလုံးရေ ၂၀၀၀ သို့မဟုတ် 32 KiB ကျော်လျှင် စာကို အပိုင်းခွဲပြီး ဘာသာပြန်ပါ။"))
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
