import AVFoundation
import SwiftUI

@MainActor
final class RecordingSession: ObservableObject {
    static let shared: RecordingSession = {
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_TRANSCRIPTS"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MSpeechCalendarUITest")
            let store = TranscriptStore(directory: directory)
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
    @Published private(set) var message: String?
    @Published private(set) var needsSettings = false
    @Published private(set) var draft = ""
    private var refinementTasks: [UUID: (model: SpeechModel, task: Task<Void, Never>)] = [:] {
        willSet { objectWillChange.send() }
    }
    private var visibleSyllableCount = 0
    private var revealTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var latestAudio: (id: UUID, utterance: Utterance)?
    private let modelFiles: @MainActor () -> [ModelFiles]
    private let secondPass: @MainActor (Utterance, ModelFiles) async throws -> String
    private let transcriber = Transcriber.shared
    private let store: TranscriptStore
    private var ownsAudioSession = false
    private var engine: AVAudioEngine?
    private var capture: SpeechCapture?
    private var deadline: Task<Void, Never>?
    private var interruption: NSObjectProtocol?
    private var configurationChange: NSObjectProtocol?
    private var requestID: UUID?

    init(store: TranscriptStore = TranscriptStore(),
         modelFiles: @escaping @MainActor () -> [ModelFiles] = { ModelAssets.all.compactMap(\.enabledFiles) },
         secondPass: @escaping @MainActor (Utterance, ModelFiles) async throws -> String = OptionalTranscriber.transcribe) {
        self.modelFiles = modelFiles
        self.secondPass = secondPass
        self.store = store
        do { entries = try store.load() }
        catch { message = "သိမ်းထားသော စာများကို ဖွင့်၍ မရပါ။" }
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
        for refinement in refinementTasks.values { refinement.task.cancel() }
        deadline?.cancel()
        previewTask?.cancel()
        revealTask?.cancel()
    }

    func record() async {
        guard phase == .ready, unsaved == nil else { return }
        message = nil
        needsSettings = false
        #if DEBUG && targetEnvironment(simulator)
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
            } catch { message = error.localizedDescription }
            return
        }
        #endif
        let id = UUID()
        requestID = id
        phase = .requesting
        await KeyboardDictation.shared.releaseForRecording()
        guard requestID == id else { return }
        if let other = DictationBridge.shared?.state(), other.microphoneReleased != true {
            requestID = nil
            phase = .ready
            message = "End the MSpeech session first."
            return
        }
        let audio = AVAudioSession.sharedInstance()
        let allowed = await withCheckedContinuation { continuation in
            audio.requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard requestID == id else { return }
        requestID = nil
        guard allowed else {
            phase = .ready
            needsSettings = true
            message = "အသံသွင်းရန် မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။"
            return
        }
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
            message = "မိုက်ခရိုဖုန်းကို ဖွင့်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ။"
        }
    }

    func listen(to capture: SpeechCapture) {
        latestAudio = nil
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
                guard let syllables = try? await transcriber.syllables(in: snapshot) else { continue }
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
            draft = ""
            phase = .ready
            message = "စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။"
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
            if !modelFiles().isEmpty { latestAudio = (entry.id, utterance) }
        } catch {
            message = (error as? SpeechProblem)?.message ?? "အသံကို စာအဖြစ် ပြောင်း၍ မရပါ။ ပြန်ပြောကြည့်ပါ။"
        }
    }

    func refiningModel(_ id: UUID) -> SpeechModel? { refinementTasks[id]?.model }

    func isRefining(_ id: UUID) -> Bool { refinementTasks[id] != nil }

    func availableModels(for entry: SavedTranscript) -> [SpeechModel] {
        guard latestAudio?.id == entry.id, !isRefining(entry.id) else { return [] }
        return modelFiles().map(\.model).filter { model in
            !entry.alternatives.contains { $0.model == model }
        }
    }

    func disabled(_ model: SpeechModel) {
        if modelFiles().isEmpty { latestAudio = nil }
        for refinement in refinementTasks.values where refinement.model == model { refinement.task.cancel() }
    }

    @discardableResult
    private func updateEntry(_ id: UUID, _ update: (inout SavedTranscript) -> Void) throws -> Bool {
        if var entry = unsaved, entry.id == id {
            update(&entry)
            unsaved = entry
            return true
        }
        var saved = try store.load()
        guard let index = saved.firstIndex(where: { $0.id == id }) else { return false }
        update(&saved[index])
        try store.save(saved)
        entries = saved
        return true
    }

    func selectModel(_ model: SpeechModel?, for id: UUID) {
        do {
            try updateEntry(id) { $0.selectedModel = model }
        } catch { message = "ရွေးထားသော စာသားကို မသိမ်းနိုင်ပါ။ ပြန်စမ်းကြည့်ပါ။" }
    }

    func refine(_ id: UUID, with model: SpeechModel, onSuccess: @escaping () -> Void = {}) {
        guard let entry = unsaved?.id == id ? unsaved : entries.first(where: { $0.id == id }),
              availableModels(for: entry).contains(model), let utterance = latestAudio?.utterance,
              let files = modelFiles().first(where: { $0.model == model }) else { return }
        if unsaved == nil { message = nil }
        let secondPass = self.secondPass
        refinementTasks[id] = (files.model, Task(priority: .utility) { [weak self] in
            defer { self?.refinementTasks.removeValue(forKey: id) }
            do {
                let refined = try await secondPass(utterance, files)
                try Task.checkCancellation()
                guard let self else { return }
                let updated = try self.updateEntry(id) { current in
                    current.alternatives.append(ModelTranscript(model: model, text: refined))
                    if current.selectedModel == entry.selectedModel { current.selectedModel = model }
                }
                guard updated else { return }
                onSuccess()
            } catch {
                if !Task.isCancelled { self?.message = "\(files.model.name) ဖြင့် ပြန်စစ်၍ မရပါ။ မူလစာသားကို အသုံးပြုနိုင်ပါတယ်။" }
            }
        })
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
            message = nil
        } catch { message = "စာကို မသိမ်းနိုင်သေးပါ။ ကူးယူထားပါ သို့မဟုတ် ပြန်သိမ်းပါ။" }
    }

    func clearHistory() throws {
        try store.save([])
        for entry in entries { refinementTasks[entry.id]?.task.cancel() }
        if latestAudio?.id != unsaved?.id { latestAudio = nil }
        entries = []
    }

    func delete(_ entry: SavedTranscript) {
        do {
            let updated = try store.load().filter { $0.id != entry.id }
            try store.save(updated)
            if latestAudio?.id == entry.id { latestAudio = nil }
            refinementTasks[entry.id]?.task.cancel()
            entries = updated
        } catch { message = "စာကို ဖျက်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ။" }
    }
}
