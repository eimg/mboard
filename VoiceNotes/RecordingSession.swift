import AVFoundation
import SwiftUI

extension Bundle {
    // The keyboard is embedded in every MBoard installation. Keep one model and one set of notices.
    static let keyboardResources = Bundle.main.builtInPlugInsURL
        .flatMap { Bundle(url: $0.appendingPathComponent("Keyboard.appex")) } ?? .main
}

@MainActor
final class RecordingSession: ObservableObject {
    static let shared: RecordingSession = {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_TRANSCRIPTS"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MSpeechCalendarUITest")
            let store = TranscriptStore(directory: directory)
            if fixture == "reload" { return RecordingSession(store: store) }
            do {
                let entries = try JSONDecoder().decode([SavedTranscript].self, from: Data(fixture.utf8))
                try store.save(entries)
            } catch { preconditionFailure("Invalid UI test fixture: \(error)") }
            return RecordingSession(store: store)
        }
        #endif
        return RecordingSession()
    }()

    enum Phase { case ready, requesting, recording, transcribing }
    @Published private(set) var phase = Phase.ready
    @Published private(set) var entries: [SavedTranscript] = []
    @Published private(set) var unsaved: SavedTranscript?
    struct Notice: Identifiable {
        enum Kind { case microphone, permission, history }
        let id = UUID()
        let text: String
        let kind: Kind
    }
    @Published private(set) var notice: Notice?
    @Published private(set) var draft = ""
    private var visibleSyllableCount = 0
    private var revealTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    // Read the signed extension's resources without loading its executable.
    private let transcriber = Transcriber(bundle: Bundle.keyboardResources)
    private let store: TranscriptStore
    private var ownsAudioSession = false
    private var engine: AVAudioEngine?
    private var capture: SpeechCapture?
    private var deadline: Task<Void, Never>?
    private var interruption: NSObjectProtocol?
    private var configurationChange: NSObjectProtocol?
    private var requestID: UUID?

    init(store: TranscriptStore = TranscriptStore()) {
        self.store = store
        do { entries = try store.load() }
        catch { notice = Notice(text: "သိမ်းထားသော စာများကို ဖွင့်၍ မရပါ။", kind: .history) }
        // Remove a temporary recording left by an interrupted pre-release build.
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("microphone.caf"))
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            guard (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in self?.stop() }
        }
    }

    deinit {
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        if let configurationChange { NotificationCenter.default.removeObserver(configurationChange) }
        deadline?.cancel()
        previewTask?.cancel()
        revealTask?.cancel()
    }

    func dismissNotice(_ id: UUID) {
        guard notice?.id == id else { return }
        notice = nil
    }

    func refreshPermission() {
        guard notice?.kind == .permission else { return }
        if AVAudioSession.sharedInstance().recordPermission == .granted { notice = nil }
    }

    private func requestSettings() {
        notice = Notice(text: "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။", kind: .permission)
    }

    func record() async {
        guard phase == .ready, unsaved == nil else { return }
        notice = nil
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_TRANSCRIPTS"] != nil {
            switch ProcessInfo.processInfo.environment["MBOARD_TEST_RECORDER_ERROR"] {
            case "permission":
                requestSettings()
                return
            case "unsaved":
                unsaved = SavedTranscript(id: UUID(), created: Date(), text: "မင်္ဂလာပါ။")
                return
            default: break
            }
        }
        if let text = ProcessInfo.processInfo.environment["MBOARD_TEST_LIVE_DRAFT"] {
            // Exercise the recording UI and stop action without opening a real microphone.
            listen(to: SpeechCapture(rate: 16_000))
            showPreview([text], progressively: false)
            return
        }
        if ProcessInfo.processInfo.environment["MBOARD_TEST_NOTE"] == "1" {
            do {
                let file = try AVAudioFile(forReading: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("tmp/voice-note-test.mp3"))
                let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
                try file.read(into: buffer)
                let sample = SpeechCapture(rate: file.processingFormat.sampleRate)
                listen(to: sample)
                _ = sample.append(buffer)
                stop()
            } catch { notice = Notice(text: error.localizedDescription, kind: .microphone) }
            return
        }
        #endif
        guard microphoneAvailable() else { return }
        let id = UUID()
        requestID = id
        phase = .requesting
        let audio = AVAudioSession.sharedInstance()
        let allowed = await withCheckedContinuation { continuation in
            audio.requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard requestID == id else { return }
        requestID = nil
        guard allowed else {
            phase = .ready
            requestSettings()
            return
        }
        // A shortcut or companion session can start while the permission prompt is open.
        guard microphoneAvailable() else { phase = .ready; return }
        do {
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true)
            ownsAudioSession = true
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let hardware = input.outputFormat(forBus: 0)
            guard hardware.sampleRate > 0, hardware.channelCount > 0,
                  let format = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channels: hardware.channelCount)
            else { throw SpeechProblem("မိုက်ခရိုဖုန်းကို ဖွင့်၍ မရပါ။") }
            let capture = SpeechCapture(rate: format.sampleRate)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                if capture.append(buffer) {
                    Task { @MainActor in
                        if self?.capture === capture { self?.stop() }
                    }
                }
            }
            self.engine = engine
            engine.prepare()
            try engine.start()
            listen(to: capture)
            configurationChange = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                object: engine, queue: .main) { [weak self] _ in
                Task { @MainActor in if self?.capture === capture { self?.stop() } }
            }
        } catch {
            releaseMicrophone()
            phase = .ready
            notice = Notice(text: "မိုက်ခရိုဖုန်းကို ဖွင့်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ။", kind: .microphone)
        }
    }

    private func microphoneAvailable() -> Bool {
        guard DictationBridge.shared?.microphoneInUse() == true else { return true }
        notice = Notice(text: "ပင်မ MSpeech App တွင် အသံဖြင့် စာရေးခြင်းကို အရင်ရပ်ပါ။", kind: .microphone)
        return false
    }

    func listen(to capture: SpeechCapture) {
        self.capture = capture
        visibleSyllableCount = 0
        draft = ""
        phase = .recording
        deadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !Task.isCancelled, self?.capture === capture { self?.stop() }
        }
        previewTask = Task { [weak self, transcriber] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 700_000_000) }
                catch { return }
                guard let snapshot = capture.nextPreview() else { continue }
                guard let syllables = try? await transcriber.syllables(in: snapshot, keepLoaded: true) else { continue }
                guard !Task.isCancelled, self?.capture === capture else { return }
                self?.showPreview(syllables, progressively: !UIAccessibility.isReduceMotionEnabled && !UIAccessibility.isVoiceOverRunning)
            }
        }
    }

    func showPreview(_ syllables: [String], progressively: Bool) {
        revealTask?.cancel()
        // Apply corrections to the visible text in place, then reveal the new tail.
        visibleSyllableCount = progressively ? min(visibleSyllableCount + 1, syllables.count) : syllables.count
        let prefix = syllables.prefix(visibleSyllableCount).joined()
        if draft != prefix { draft = prefix }
        let remaining = syllables.count - visibleSyllableCount
        guard remaining > 0 else { return }

        // A long preview catches up within half a second.
        let interval = min(150_000_000, 500_000_000 / UInt64(remaining))
        let tail = syllables.dropFirst(visibleSyllableCount)
        revealTask = Task { [weak self] in
            for syllable in tail {
                do { try await Task.sleep(nanoseconds: interval) }
                catch { return }
                guard !Task.isCancelled, let self else { return }
                self.visibleSyllableCount += 1
                self.draft += syllable
            }
        }
    }

    func takeMeterLevel() -> CGFloat { capture?.takeMeterLevel() ?? 0 }

    func stop() {
        guard phase == .recording, let capture else { return }
        releaseMicrophone()
        guard let utterance = capture.finish() else {
            Task { await transcriber.unload() }
            draft = ""
            phase = .ready
            notice = Notice(text: "စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။", kind: .microphone)
            return
        }
        phase = .transcribing
        Task { await recognize(utterance) }
    }

    private func recognize(_ utterance: Utterance) async {
        defer { draft = ""; phase = .ready }
        do {
            let text = try await transcriber.syllables(in: utterance).joined()
            let entry = SavedTranscript(id: UUID(), created: Date(), text: text)
            unsaved = entry
            saveResult()
        } catch {
            notice = Notice(text: (error as? SpeechProblem)?.message ?? "အသံကို စာအဖြစ် ပြောင်း၍ မရပါ။ ပြန်ပြောကြည့်ပါ။", kind: .microphone)
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private var failNextTranslationSave = ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_TRANSCRIPTS"] != nil
        && ProcessInfo.processInfo.environment["MBOARD_TEST_TRANSLATION_WRITE_FAILURE"] == "1"
    #endif

    func saveTranslation(_ result: String, for request: NoteTranslationRequest, intermediateEnglish: String? = nil) throws {
        try Task.checkCancellation()
        // The note may have been deleted or switched to another transcript during inference.
        var saved = try store.load()
        guard let index = saved.firstIndex(where: request.matches) else { return }
        #if DEBUG && targetEnvironment(simulator)
        if failNextTranslationSave {
            failNextTranslationSave = false
            throw CocoaError(.fileWriteOutOfSpace)
        }
        #endif
        if let intermediateEnglish { saved[index].translations[request.englishKey] = intermediateEnglish }
        saved[index].translations[request.cacheKey] = result
        try store.save(saved)
        entries = saved
    }

    // Only notes from earlier builds can have multiple saved versions.
    func selectModel(_ model: SpeechModel?, for id: UUID) {
        do {
            var saved = try store.load()
            guard let index = saved.firstIndex(where: { $0.id == id }) else { return }
            saved[index].selectedModel = model
            try store.save(saved)
            entries = saved
        } catch { notice = Notice(text: "ရွေးထားသော စာသားကို မသိမ်းနိုင်ပါ။ ပြန်စမ်းကြည့်ပါ။", kind: .history) }
    }

    private func releaseMicrophone() {
        previewTask?.cancel()
        previewTask = nil
        revealTask?.cancel()
        revealTask = nil
        deadline?.cancel()
        deadline = nil
        if let configurationChange { NotificationCenter.default.removeObserver(configurationChange) }
        configurationChange = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        capture = nil
        if ownsAudioSession {
            ownsAudioSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func backgrounded() {
        if phase == .requesting { requestID = nil; phase = .ready }
        stop()
    }

    func saveResult() {
        guard let unsaved else { return }
        do {
            var updated = try store.load()
            updated.insert(unsaved, at: 0)
            try store.save(updated)
            entries = updated
            self.unsaved = nil
            notice = nil
        } catch { notice = Notice(text: "စာကို မသိမ်းနိုင်သေးပါ။", kind: .history) }
    }

    func clearHistory() throws {
        try store.save([])
        entries = []
    }

    func delete(_ entry: SavedTranscript) {
        do {
            let updated = try store.load().filter { $0.id != entry.id }
            try store.save(updated)
            entries = updated
        } catch { notice = Notice(text: "စာကို ဖျက်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ။", kind: .history) }
    }
}
