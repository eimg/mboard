import AVFoundation
import SwiftUI

struct ReadingVoicesView: View {
    static let title = "အသံထွက်ဖတ်ပြခြင်း"
    static let source = URL(string: "https://huggingface.co/YeeNyunn/nara-mini-v1")!
    static let release = URL(string: VoicePack.release + "tag/" + VoicePack.revision)!
    @ObservedObject private var downloads = VoiceDownloads.shared
    @StateObject private var sample = VoiceSample()
    @State private var selected = ReadingVoice.selected
    @State private var removing: ReadingVoice?
    @State private var error: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Nara Mini v1").font(.headline)
                    Link("YeeNyunn/nara-mini-v1 ↗", destination: Self.source)
                        .accessibilityHint("Opens the original model on Hugging Face")
                    Text("Optimized by MBoard").foregroundStyle(.secondary)
                    if downloads.showUpgradeNotice && selected == nil {
                        Text("MBoard ရဲ့ ဖိုင်အရွယ်အစားကို လျှော့ချနိုင်ဖို့ အသံတွေကို သီးခြားဒေါင်းလုဒ်လုပ်ရတဲ့စနစ် ပြောင်းထားပါတယ်။ အဆင်မပြေမှုအတွက် တောင်းပန်ပါတယ်။")
                            .font(.footnote).foregroundStyle(.secondary).burmeseLineSpacing(relativeTo: .footnote)
                            .padding(.top, 6).accessibilityIdentifier("voiceUpgradeNotice")
                    }
                }.font(.subheadline).padding(.vertical, 4)
            }
            Section {
                ForEach(ReadingVoice.allCases) { voice in
                    row(voice)
                }
            } footer: {
                Text("အသံနမူနာကို နားထောင်ရန် ▶ ကို နှိပ်ပါ။ ပထမဆုံး ဒေါင်းလုဒ်လုပ်သည့်အသံကို အလိုအလျောက် ရွေးပေးပါမည်။ အသံပြောင်းရန် ဒေါင်းလုဒ်လုပ်ထားသော အသံအမည်ကို နှိပ်ပါ။")
                    .burmeseLineSpacing(relativeTo: .footnote)
            }
            if let message = error ?? sample.error {
                Text(message).foregroundStyle(.secondary)
            }
            Section {
                GuideButton(title: ReadAloudGuide.title, identifier: "ReadAloudGuide") {
                    ReadAloudGuide().onAppear { sample.stop() }
                }
            }
            Section {
                Link("Voice downloads · GitHub ↗", destination: Self.release)
                NavigationLink("Credits and Licenses") { CreditsView() }
            } footer: {
                if KeyboardVoiceCache.supported {
                    Text("The keyboard uses about 167 MB of extra storage for the selected voice. Changing voices replaces this cache.")
                }
                Text("Optional voices download from GitHub. For other languages, tap the voice name in Read Aloud → System Voices. Install voices in Settings → Accessibility. System voices are for playback only.")
            }
        }
        .setupColumn()
        .navigationTitle(Self.title).navigationBarTitleDisplayMode(.inline)
        .onAppear { selected = .selected }
        .onReceive(NotificationCenter.default.publisher(for: VoiceDownloads.libraryChanged)) { _ in
            selected = .selected
        }
        .onDisappear { sample.stop() }
        .onReceive(NotificationCenter.default.publisher(for: .willStartKeyboardDictation)) { _ in sample.stop() }
        .onChange(of: phase) { if $0 != .active { sample.stop() } else { selected = .selected } }
        .alert("Remove \(removing?.name ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { voice in
            Button("Remove", role: .destructive) { remove(voice) }
            Button("Cancel", role: .cancel) {}
        } message: { voice in
            Text(voice == .htetMyat ? "You can download this voice again." :
                    "This removes the voice from MBoard and MSpeech.")
        }
    }

    private func remove(_ voice: ReadingVoice) {
        guard voice.folder != nil else { return }
        do {
            guard let pack = voice.pack, let root = VoicePack.root else { throw URLError(.fileDoesNotExist) }
            try pack.remove(in: root, legacy: VoicePack.legacyRoot)
            selected = .selected
            if KeyboardPreferences.readingVoiceID == voice.rawValue {
                _ = KeyboardPreferences.saveReadingVoice(selected?.id ?? "")
            }
            downloads.refreshKeyboardVoice()
            NotificationCenter.default.post(name: VoiceDownloads.libraryChanged, object: nil)
            error = nil
            removing = nil
        } catch { self.error = "Couldn’t remove this voice. Try again." }
    }

    private func row(_ voice: ReadingVoice) -> some View {
        let pack = voice.pack
        let ready = voice.folder != nil
        let playing = sample.current == voice
        let state = downloads.states[voice]
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    details(voice, ready, playing).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    action(voice, pack, ready, state).fixedSize()
                }
                VStack(alignment: .leading) {
                    details(voice, ready, playing)
                    action(voice, pack, ready, state)
                }
            }
            if ready && downloads.preparingKeyboard == voice {
                ProgressView("Preparing keyboard voice…")
            } else if ready && downloads.keyboardFallback == voice {
                Text("The keyboard can still read aloud. Check that you have about 167 MB free and retry setup for faster playback.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Retry keyboard setup") { downloads.refreshKeyboardVoice() }
            }
            if !ready, let pack, let state {
                switch state {
                case .checking: ProgressView("Checking voice…")
                case .failed: Text("Download failed. Check your connection and free space.").font(.footnote)
                case .downloading(let bytes), .paused(let bytes):
                    let percent = min(1, Double(bytes) / Double(pack.bytes))
                    ProgressView(value: percent)
                    Text("\(mb(bytes)) of \(mb(pack.bytes)) · \(Int(percent * 100))%")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    HStack(spacing: 20) {
                        Button(state == .paused(bytes) ? "Resume" : "Pause") { downloads.toggle(voice) }
                        Button("Cancel Download", role: .destructive) { downloads.cancel(voice) }
                    }.font(.subheadline).frame(minHeight: 44)
                }
            }
        }.buttonStyle(.borderless).padding(.vertical, 5)
    }

    private func details(_ voice: ReadingVoice, _ ready: Bool, _ playing: Bool) -> some View {
        HStack(spacing: 8) {
            Button { sample.toggle(voice) } label: {
                Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title).frame(width: 44, height: 44)
            }.accessibilityLabel((playing ? "Stop " : "Preview ") + voice.name)
                .accessibilityIdentifier("preview-" + voice.id)
            let label = VStack(alignment: .leading, spacing: 3) {
                Text(voice.name).font(.headline).foregroundStyle(.primary)
                if voice == .htetMyat && selected == nil && !ready {
                    Text("Recommended").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                }
                Text(voice.gender).font(.subheadline).foregroundStyle(.secondary)
                if let pack = voice.pack {
                    Text(mb(ready ? Int64(pack.files.reduce(0) { $0 + $1.size }) : pack.bytes))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
            if ready {
                Button {
                    if voice.select() { selected = voice; downloads.refreshKeyboardVoice(); error = nil }
                    else { error = "Couldn’t select this voice. Try again." }
                } label: { label }
                .buttonStyle(.plain)
                .accessibilityIdentifier("select-" + voice.id)
                .accessibilityAddTraits(voice == selected ? .isSelected : [])
            } else {
                label
            }
        }
    }

    @ViewBuilder private func action(_ voice: ReadingVoice, _ pack: VoicePack?, _ ready: Bool,
                                     _ state: VoiceDownloads.State?) -> some View {
        if ready {
            HStack(spacing: 6) {
                if selected == voice { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                Menu {
                    Button("Remove Voice", role: .destructive) { removing = voice }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                .accessibilityLabel("Options for " + voice.name)
            }
        } else if let pack, state == nil || state == .failed {
            Button(state == .failed ? "Retry" : "Download") { downloads.start(pack) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                .disabled(downloads.restoring)
                .accessibilityIdentifier("download-" + voice.id)
        }
    }

    private func mb(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .decimal, allowedUnits: [.mb]))
    }
}

@MainActor private final class VoiceSample: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var current: ReadingVoice?
    @Published private(set) var error: String?
    private var player: AVAudioPlayer?

    func toggle(_ voice: ReadingVoice) {
        let previous = current
        stop()
        guard previous != voice else { return }
        error = nil
        do {
            guard let url = Bundle.main.url(forResource: voice.id, withExtension: "m4a", subdirectory: "voices")
                else { throw URLError(.fileDoesNotExist) }
            let clip = try AVAudioPlayer(contentsOf: url)
            clip.delegate = self
            guard !KeyboardDictation.shared.active, !KeyboardDictation.shared.starting else { return }
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            player = clip
            guard clip.play() else { throw URLError(.cannotDecodeContentData) }
            current = voice
        } catch { stop(); self.error = "Couldn’t play the sample." }
    }
    func stop() {
        guard let player else { return }
        player.stop()
        self.player = nil
        current = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in if self.player === player { stop() } }
    }
}

struct ReadAloudGuide: View {
    static let title = "စာကို နားထောင်နည်း"

    var body: some View {
        List {
            BurmeseGuideStep(heading: "ရေးထားသောစာကို ဖတ်ပြရန်",
                             detail: Text("ကီးဘုတ်ပေါ်ရှိ Language Tools ကို ဖွင့်ပါ။ ဖတ်မည့်စာကို စစ်ပြီး စပီကာပုံကို နှိပ်ပါ။ အသံမဖွင့်ဘဲ သိမ်းရန် စပီကာပုံကို ဖိထားပြီး Playback controls ကို ရွေးပါ။"))
            BurmeseGuideStep(heading: "ကူးထားသောစာကို ဖတ်ပြရန်",
                             detail: Text("စာကို Copy လုပ်ပြီး Language Tools ကို ဖွင့်ပါ။ ကလစ်ဘုတ်ပုံကို နှိပ်ပြီး Paste လုပ်ပါ။ ကီးဘုတ်မှ Paste လုပ်ရန် Allow Full Access လိုပါသည်။ ဖတ်မည့်စာသာ ပြောင်းသွားပြီး ရေးထားသောစာ မပြောင်းပါ။"))
            BurmeseGuideStep(heading: "ဖတ်နှုန်း ပြောင်းရန်",
                             detail: Text("အောက်တန်းရှိ ဖတ်နှုန်းကို နှိပ်ပြီး 0.8×၊ 1× သို့မဟုတ် 1.2× ကို ရွေးပါ။ ခဏရပ်ရန် ⏸၊ ဆက်ဖတ်ရန် ▶ ကို နှိပ်ပါ။ ဖတ်ခြင်းကို ရပ်ပြီး စာပြန်ပြင်ရန် နောက်သို့မြား သို့မဟုတ် အပြာရောင် စပီကာပုံကို နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "အသံ ရွေးရန်",
                             detail: Text("MBoard → Offline Tools → အသံထွက်ဖတ်ပြခြင်း တွင် ▶ ကို နှိပ်ပြီး အသံနမူနာ နားထောင်ပါ။ နှစ်သက်ရာအသံကို ရယူရန် Download ကို နှိပ်ပါ။ ပထမဆုံး ရယူထားသောအသံကို အလိုအလျောက် ရွေးပေးပါမည်။ အသံပြောင်းရန် ရယူထားသော အသံအမည်ကို နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "အခြားဘာသာစကားဖြင့် ဖတ်ပြရန်",
                             detail: Text("Read Aloud တွင် အသံအမည်ကို နှိပ်ပြီး System Voices မှ ဘာသာစကားကို ရွေးပါ။ လိုအပ်သည့်အသံကို Settings → Accessibility တွင် ရယူပါ။ ဘာသာပြန်ရန်နှင့် ဖတ်ပြရန် သီးခြားဒေါင်းလုဒ်များ လိုအပ်နိုင်ပါသည်။ ဖုန်းတွင် ပါဝင်သော အသံများကို နားထောင်ရန်အတွက်သာ အသုံးပြုနိုင်ပါသည်။"))
            BurmeseGuideStep(heading: "MSpeech Lite တွင် နားထောင်ရန်",
                             detail: Text("မိုက်ခရိုဖုန်းပုံ၏ အပေါ်ဘက် သို့မဟုတ် ဘယ်ဘက်ရှိ စပီကာပုံကို နှိပ်ပါ။ စာရိုက်ပါ သို့မဟုတ် ကူးထည့်ပါ။ ပြီးလျှင် “အသံထွက်ဖတ်ပါ” ကို နှိပ်ပါ။ သိမ်းထားသော မှတ်စုကို နားထောင်ရန် မှတ်စုဘေးရှိ စပီကာပုံကို နှိပ်ပါ။"))
            BurmeseGuideStep(heading: "အသံ သိမ်းရန်",
                             detail: Text("Save Audio ခလုတ်ကို နှိပ်ပါ။ အမှန်ခြစ် ပေါ်လာလျှင် စာ၊ အသံနှင့် ဖတ်နှုန်းကို သိမ်းထားပြီးပါပြီ။ ကီးဘုတ်မှ သိမ်းရန် Allow Full Access လိုပါသည်။ MBoard ကို ဖွင့်ထားစဉ် အသံဖိုင် ပြင်ဆင်ပေးပါမည်။ MBoard → သိမ်းထားသောအသံများ သို့မဟုတ် MSpeech → … → Saved Audio တွင် နားထောင်နိုင်ပြီး အသံဖိုင်ကို မျှဝေနိုင်ပါသည်။"))
            BurmeseGuideStep(heading: "အင်တာနက်မလိုဘဲ ဖတ်ရန်",
                             detail: Text("မြန်မာစာ၊ အင်္ဂလိပ်စာနှင့် နှစ်ဘာသာရောထားသောစာကို မူရင်းအတိုင်း ဖတ်ပေးပါသည်။ ဘာသာပြန်မော်ဒယ် မလိုပါ။ Offline Mode တွင် ရိုက်ထားသောစာကို စာလုံးရေ ၂၀၀၀ (32 KiB) အထိ ဖတ်နိုင်ပြီး ကူးထည့်ပါက ၅၀၀၀ (128 KiB) အထိ ဖတ်နိုင်သည်။ Pro Mode တွင် စာလုံးရေ ၁၀၀၀၀ (128 KiB) အထိ ဖတ်နိုင်သည်။ MSpeech Lite တွင် စာလုံးရေ ၁၀၀၀၀ (256 KiB) အထိ ဖတ်နိုင်ပြီး အသံသိမ်းနိုင်သည်။"))
        }
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
