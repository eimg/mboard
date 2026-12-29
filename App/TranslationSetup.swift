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
                await model.reclaimInterruptedCopy()
                try Task.checkCancellation()
                guard !model.installed else { return }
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
                if let error = download.error { Text(error).foregroundStyle(.red).burmeseLineSpacing() }
            } footer: {
                Text("MBoard and MSpeech share this offline model. Pro Mode translates online without it. MSpeech Lite and translation shortcuts use offline models.")
                if !download.ready {
                    Text("Download from GitHub. The installed model uses 424 MB.")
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

struct OfflineTools: View {
    let open: (OfflineSetupRequest.Tool) -> Void
    @ObservedObject private var translation = TranslationDownload.shared
    @ObservedObject private var ink = InkDownload.shared
    @State private var voice = ReadingVoice.selected
    @Environment(\.scenePhase) private var phase

    private var translationStatus: String {
        if let progress = translation.progress { return "Downloading · \(Int(progress * 100))%" }
        if translation.ready { return "Ready offline" }
        if translation.error != nil { return "Check download" }
        return translation.savedBytes > 0 ? "Paused" : "266 MB"
    }

    private var inkStatus: String {
        switch ink.state {
        case .installed: return "Ready offline"
        case .downloading: return "Downloading…"
        case .removing: return "Removing…"
        case .unavailable, .failed, .removeFailed: return "Check model"
        case .simulator: return "Requires a device"
        case .missing: return "~12 MB"
        }
    }

    private func row(_ tool: OfflineSetupRequest.Tool, _ name: String, _ icon: String,
                     _ status: String, _ identifier: String) -> some View {
        Button { open(tool) } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name).burmeseLineSpacing()
                        Text(status).font(.subheadline).foregroundStyle(.secondary)
                    }.fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: icon) }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold())
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.accessibilityIdentifier(identifier)
    }

    var body: some View {
        List {
            Section {
                Label("Burmese Voice Typing · Included", systemImage: "mic")
                    .accessibilityIdentifier("includedVoiceTyping")
            } footer: {
                Text("မြန်မာစကားကို စာပြောင်းရန် မော်ဒယ်ပါပြီးသား ဖြစ်ပါသည်။").burmeseLineSpacing(relativeTo: .footnote)
            }
            Section {
                row(.translation, "Translation", "character.bubble",
                    "Burmese ↔ English · " + translationStatus, "openTranslation")
                row(.voices, ReadingVoicesView.title, "speaker.wave.2",
                    voice.map { $0.name + " · " + $0.gender } ?? "Choose a voice", "openReadingVoices")
                row(.handwriting, InkModel.title, "pencil.tip", inkStatus, "openHandwriting")
            } header: { Text("Downloads") } footer: {
                Text("Pro Mode ဖြင့် ဘာသာပြန်ရန် မော်ဒယ် ဒေါင်းလုဒ်လုပ်စရာ မလိုပါ။ အသံထွက်ဖတ်ပြခြင်းနှင့် လက်ရေးကို စက်ထဲတွင်သာ လုပ်ဆောင်ပါသည်။").burmeseLineSpacing(relativeTo: .footnote)
            }
            Section { ToolGuide.downloads.button }
        }
        .setupColumn()
        .navigationTitle("Offline Tools").navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .onChange(of: phase) { if $0 == .active { refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: VoiceDownloads.libraryChanged)) { _ in
            voice = .selected
        }
    }

    private func refresh() {
        voice = .selected
        translation.refresh()
        ink.refresh()
    }
}

struct ToolbarTranslationGuide: View {
    static let title = "Language Tools"

    var body: some View {
        List {
            BurmeseGuideStep(heading: "Draft ကို ဖွင့်ရန်",
                             detail: Text("စာမရွေးဘဲ စာအဆုံးတွင် တို့ပြီး Language Tools ကို ဖွင့်ပါ။ စာကူးထည့်ရန် Paste ကို နှိပ်ပါ။ မိုက်ကို နှိပ်ပြီး ပြောလျှင် Draft တွင် စာထပ်ဖြည့်ပေးပါမည်။ မူရင်းစာ မပြောင်းသေးပါ။ Paste အတွက် Allow Full Access လိုပါသည်။"))
            BurmeseGuideStep(heading: "စာတိုများကို အမြန်ပြင်ရန်",
                             detail: Text("ကီးဘုတ်အပေါ်တန်းမှ Translate၊ Refine သို့မဟုတ် Voice Instruction ကို တိုက်ရိုက်သုံးလျှင် မူရင်းစာနှင့် ရလဒ် နှစ်ခုလုံး စာလုံးရေ ၂၀၀ စီ မကျော်ဘဲ စာအပြည့်အစုံကို စစ်ဆေးနိုင်ပါက အလိုအလျောက် အစားထိုးပေးပါသည်။ အရင်စစ်ကြည့်လိုလျှင် Language Tools ကို ဖွင့်ပြီးမှ သုံးပါ။"))
            BurmeseGuideStep(heading: "ဘာသာပြန်ရန်",
                             detail: Text("Translate ကို တို့ပြီး ဘာသာစကား ရွေးလိုက်သည်နှင့် ဘာသာပြန်ပေးပါသည်။ Translate နှင့် Refine သုံးရန် စာရိုက်ကွက်ထဲတွင် စာအရင်ရိုက်ပါ သို့မဟုတ် ကူးထည့်ပါ။ Language Tools တွင် ဘယ်ဘက်မှ ဘာသာစကား ရွေးပါ။ ပြထားသော ဘာသာစကားအတိုင်း ပြန်လိုလျှင် အပြာရောင် ဘာသာပြန်ပုံကို နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "Offline သို့မဟုတ် Pro",
                             detail: Text("Offline Mode တွင် မြန်မာ ↔ အင်္ဂလိပ် ဘာသာပြန်ရန် MBoard → Offline Tools → Translation မှ မော်ဒယ် (266 MB) ကို ရယူပါ။ Pro Mode တွင် အင်တာနက်သုံးပြီး မော်ဒယ် ရယူစရာ မလိုပါ။ Offline ပြောင်းရန် Pro Mode ကို တို့ပါ။"))
            BurmeseGuideStep(heading: "Pro ဖြင့် စာပြင်ရန်",
                             detail: Text("မှော်တုတ်ပုံကို တို့ပြီး စာရေးဟန်ကို ရွေးပါ။ စာတိုစေရန် Shorter ကို ရွေးပါ။ အသံဖြင့် ညွှန်ကြားလျှင် အသံနှင့် Draft ကို အွန်လိုင်းပို့ပါမည်။ ဆက်တိုက်ပြောရန် ∞ ကို နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "နားထောင်ရန်",
                             detail: Text("မြင်နေရသော စာကို နားထောင်ရန် စပီကာပုံကို တို့ပါ။ အသံနှင့် ဖတ်နှုန်း ရွေးရန် ဖိထားပါ။ ဖတ်ပြရန် အင်တာနက် မသုံးပါ။"))
            BurmeseGuideStep(heading: "အပေါ်တန်းမှ ပြန်စာရွေးရန် (Pro)",
                             detail: Text("Customize Toolbar မှ Suggest Replies ကို ထည့်ပါ။ ထိုခလုတ်ကို နှိပ်လျှင် စာရိုက်ကွက်ထဲရှိ စာကို အွန်လိုင်းပို့ပါသည်။ စာမရှိလျှင် ဝင်လာသောစာကို ကူးပြီး Paste & Suggest နှိပ်ပါ။ ပြန်စာရွေးလျှင် စာတိုကို အစားထိုးပေးပြီး စာရှည်ကို အရင်ပြပါသည်။"))
            BurmeseGuideStep(heading: "Language Tools မှ ပြန်စာရွေးရန်",
                             detail: Text("ကူးထားသောစာကို Paste နှိပ်၍ ထည့်ပါ။ More (⋯) မှ Suggest Replies ကို ရွေးလျှင် မြင်ရသောစာကို အွန်လိုင်းပို့ပြီး ပြန်စာ ၃ မျိုး ပြပေးပါမည်။ Auto ကို တို့ပြီး ဘယ်သူ့ကို ပြန်ရေးမလဲ ရွေးပြောင်းလျှင် စာနှင့် ရွေးချယ်မှုကို ပို့ပြီး ပြန်စာအသစ်များ ပြပေးပါမည်။ ပြန်စာတစ်ခုကို ရွေးပြီး စစ်ကြည့်ပါ။ ထည့်ရန် အမှန်ခြစ်ကို နှိပ်ပါ။ အလိုအလျောက် မပို့ပါ။"))
            BurmeseGuideStep(heading: "မူရင်းစာ ပြန်ယူရန်",
                             detail: Text("Draft ကို တစ်ဆင့်ချင်း ပြန်ပြင်ရန် Undo ကို နှိပ်ပါ။ အစက ရေးထားသောစာကို ပြန်ယူရန် More (⋯) မှ Restore Original Draft ကို ရွေးပါ။"))
            BurmeseGuideStep(heading: "စစ်ဆေးပြီး စာထည့်ရန်",
                             detail: Text("အမှန်ခြစ်ကို တို့လျှင် စစ်ဆေးနိုင်သော စာတိုကို တိုက်ရိုက် အစားထိုးပေးပါသည်။ စာရှည်လျှင် Add Below သို့မဟုတ် Replace ကို ရွေးပါ။ ကူးထည့်ထားသောစာကို မူရင်းအစား ထည့်မပေးပါ။ စာမပြင်ဘဲ ထွက်ရန် ပိတ်ပါ။"))
            BurmeseGuideStep(heading: "MSpeech Lite မှတ်စုများ",
                             detail: Text("မှတ်စုဘေးရှိ Translate ကို နှိပ်ပါ။ ဘာသာပြန်ချက်ကို မှတ်စုနှင့်အတူ အလိုအလျောက် သိမ်းပေးပါသည်။ ပြန်ဖျောက်ရန် Translate ကို ထပ်နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "Offline ဘာသာပြန်ရန် စာရှည်လျှင်",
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
