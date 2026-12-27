import SwiftUI
#if canImport(MLKitDigitalInkRecognition)
import MLKitCommon
import MLKitDigitalInkRecognition
#elseif !targetEnvironment(simulator)
#error("Run Scripts/prepare-handwriting.sh for iOS device builds.")
#endif

struct HandwritingSetup: View {
    @ObservedObject private var pack = InkDownload.shared
    @State private var confirm = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            Section {
                Text(InkModel.name).font(.headline)
                switch pack.state {
                case .simulator:
                    Text("Recognition requires an iPhone or iPad.").foregroundStyle(.secondary)
                case .missing, .failed:
                    if pack.state == .failed {
                        Text("ဒေါင်းလုဒ်မအောင်မြင်ပါ။ အင်တာနက်နှင့် နေရာလွတ်ကို စစ်ပါ။")
                    }
                    Text("လက်ရေးကို စက်ထဲတွင်သာ ဖတ်သည်။ Google ML Kit သို့ အသုံးပြုမှုနှင့် ချို့ယွင်းမှု အချက်အလက်များ ပို့သည်။")
                        .font(.subheadline).foregroundStyle(.secondary).burmeseLineSpacing(relativeTo: .subheadline)
                    Button("ဒေါင်းလုဒ်လုပ်ရန် · ~12 MB") { pack.download() }
                        .accessibilityIdentifier("inkDownload")
                case .downloading:
                    ProgressView("ဒေါင်းလုဒ်လုပ်နေသည်…")
                case .removing:
                    ProgressView("မော်ဒယ် ဖျက်နေသည်…")
                case .installed, .unavailable, .removeFailed:
                    Text(pack.state == .installed ? "အင်တာနက်မရှိဘဲ သုံးနိုင်ပါပြီ" :
                         pack.state == .removeFailed ? "မော်ဒယ် ဖျက်မရပါ။ ထပ်စမ်းပါ။" :
                         "ကီးဘုတ်တွင် မော်ဒယ် သုံးမရပါ။ ဖျက်ပြီး ပြန်ဒေါင်းလုဒ်လုပ်ပါ။")
                    Button("မော်ဒယ် ဖျက်ရန်", role: .destructive) { confirm = true }
                        .accessibilityIdentifier("inkRemove")
                }
            }
            Section { ToolGuide.handwriting.button }
        }
        .burmeseLineSpacing()
        .setupColumn()
        .navigationTitle(InkModel.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("မြန်မာလက်ရေးမော်ဒယ်ကို ဖျက်မလား။", isPresented: $confirm, titleVisibility: .visible) {
            Button("ဖျက်မည်", role: .destructive) { pack.remove() }
            Button("မဖျက်ပါ", role: .cancel) {}
        }
        .onAppear { pack.refresh() }
        .onChange(of: phase) { if $0 == .active { pack.refresh() } }
    }
}

/// Only the containing app initiates downloads. Keep the operation alive across
/// navigation and confirm the SDK state before advertising a completed pack.
@MainActor final class InkDownload: ObservableObject {
    static let shared = InkDownload()
    enum State { case missing, downloading, installed, failed, unavailable, removing, removeFailed, simulator }
    @Published private(set) var state = State.missing

    #if canImport(MLKitDigitalInkRecognition)
    private var progress: Progress?
    private var timeout: Task<Void, Never>?

    func refresh() {
        guard state != .removing, let store = InkModel.store, store.hasSetup else { return }
        do {
            try store.prepareApp()
            if InkModel.installed {
                try store.publish()
                finish(.installed)
            } else if state != .downloading {
                try store.revoke()
                state = .missing
            }
        } catch {
            try? store.revoke()
            finish(.unavailable)
        }
    }

    func download() {
        guard state == .missing || state == .failed else { return }
        guard let store = InkModel.store else { state = .failed; return }
        do {
            try store.prepareApp()
            try store.revoke()
        } catch { state = .failed; return }
        state = .downloading
        let center = NotificationCenter.default
        for name in [Notification.Name.mlkitModelDownloadDidSucceed, .mlkitModelDownloadDidFail] {
            center.addObserver(self, selector: #selector(completed(_:)), name: name, object: nil)
        }
        progress = ModelManager.modelManager().download(InkModel.burmese,
            conditions: ModelDownloadConditions(allowsCellularAccess: true, allowsBackgroundDownloading: false))
        timeout = Task {
            do { try await Task.sleep(nanoseconds: 120_000_000_000) } catch { return }
            progress?.cancel()
            verify()
        }
    }

    @objc nonisolated private func completed(_ notification: Notification) {
        // Digital Ink is the sole ML Kit model used in the iOS app.
        Task { @MainActor in self.verify() }
    }

    private func verify() {
        guard state == .downloading else { return }
        if InkModel.installed { refresh() } else { finish(.failed) }
    }

    private func finish(_ result: State) {
        for name in [Notification.Name.mlkitModelDownloadDidSucceed, .mlkitModelDownloadDidFail] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        timeout?.cancel()
        timeout = nil
        progress = nil
        state = result
    }

    func remove() {
        guard [.installed, .unavailable, .removeFailed].contains(state), let store = InkModel.store else { return }
        do {
            try store.prepareApp()
            try store.revoke()
        } catch { state = .removeFailed; return }
        state = .removing
        ModelManager.modelManager().deleteDownloadedModel(InkModel.burmese) { _ in
            Task { @MainActor in
                // A failed deletion can leave the model installed. Recheck the
                // files and issue a fresh token without reviving old choices.
                guard InkModel.installed else { self.state = .missing; return }
                do {
                    try store.publish()
                    self.state = .removeFailed
                } catch { self.state = .unavailable }
            }
        }
    }
    #else
    func refresh() { state = .simulator }
    func download() {}
    func remove() {}
    #endif
}
