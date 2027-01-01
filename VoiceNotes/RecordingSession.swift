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
            let damaged = ProcessInfo.processInfo.environment["MBOARD_TEST_RECORDER_ERROR"] == "checkpoint"
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(damaged ? "MSpeechRecoveryUITest" : "MSpeechCalendarUITest")
            let store = TranscriptStore(directory: directory)
            if fixture == "reload" { return RecordingSession(store: store) }
            try? RecordingJournal(store: store).clear()
            do {
                let entries = try JSONDecoder().decode([SavedTranscript].self, from: Data(fixture.utf8))
                try store.save(entries)
                for entry in entries where entry.recording != nil {
                    let sample = Bundle.main.url(forResource: "htet-myat", withExtension: "m4a", subdirectory: "voices")!
                    try FileManager.default.createDirectory(at: store.recordings, withIntermediateDirectories: true)
                    try store.removeRecording(entry.id)
                    try FileManager.default.copyItem(at: sample, to: store.recordingURL(entry.id))
                }
                if damaged {
                    let note = SavedTranscript(id: UUID(), created: Date(), text: "")
                    try RecordingJournal(store: store).start(.init(note: note, through: -1))
                }
            } catch { preconditionFailure("Invalid UI test fixture: \(error)") }
            let session = RecordingSession(store: store)
            if let draft = ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_TRANSCRIBING"] {
                session.draft = draft
                session.phase = .transcribing
            }
            return session
        }
        #endif
        return RecordingSession(prepareInBackground: true)
    }()

    enum Phase { case ready, requesting, recording, transcribing }
    @Published private(set) var phase = Phase.ready
    @Published private(set) var loadingHistory = false
    @Published private(set) var catalog = TranscriptStore.Catalog()
    @Published private(set) var historyRevision = 0
    private(set) var loadedFilter: TranscriptFilter?
    @Published private(set) var hasOlderNotes = false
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
    private var expirationTask: Task<Void, Never>?
    @Published private(set) var lastSavedID: UUID?
    private var ownsAudioSession = false
    private var engine: AVAudioEngine?
    private var capture: NoteCapture?
    @Published private(set) var continuous = false
    @Published private(set) var paused = false
    @Published private(set) var confirmed: [String] = []
    @Published var openNote: SavedTranscript?
    private var journal: RecordingJournal { RecordingJournal(store: store) }
    private var storageError = false
    private var needsRecovery = false
    // Keep a stopped capture's timing and any in-memory tail across a failed disk read.
    private struct LiveNote {
        let capture: NoteCapture
        let writer: Task<Bool, Never>?
        var sections: [OriginalRecording.Section] = []
        var stoppedAt: Date?
    }
    private var retryRead: (progress: RecordingJournal.Progress, pending: [RecordingJournal.Item], live: LiveNote)?
    @Published private(set) var invalidCheckpoint = false
    private var visible = true
    private var interrupted = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var processed = 0
    private var lastPreviewCount = 0
    var elapsed: TimeInterval { capture?.elapsed ?? 0 }
    private var interruption: NSObjectProtocol?
    private var configurationChange: NSObjectProtocol?
    private var requestID: UUID?

    init(store: TranscriptStore = TranscriptStore(), prepareInBackground: Bool = false) {
        self.store = store
        if prepareInBackground {
            loadingHistory = true
            // Reserve the recorder during recovery but don't block an ordinary
            // cold-start keyboard shortcut on a large history migration.
            if FileManager.default.fileExists(atPath: journal.directory.path) { phase = .transcribing }
            Task { await prepareHistory() }
        } else {
            loadHistory(Result { try store.prepareHistory() })
        }
        // Remove a temporary recording left by an interrupted pre-release build.
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("microphone.caf"))
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            guard (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in self?.endInterruption() }
        }
    }

    deinit {
        expirationTask?.cancel()
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        if let configurationChange { NotificationCenter.default.removeObserver(configurationChange) }
        previewTask?.cancel()
        revealTask?.cancel()
    }

    func dismissNotice(_ id: UUID) {
        guard notice?.id == id else { return }
        notice = nil
    }

    func refreshPermission() {
        visible = true
        expireRecordings()
        guard notice?.kind == .permission else { return }
        if AVAudioSession.sharedInstance().recordPermission == .granted { notice = nil }
    }

    private func requestSettings() {
        notice = Notice(text: "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။", kind: .permission)
    }

    func record(continuous: Bool = false) async {
        guard !loadingHistory, phase == .ready, unsaved == nil else { return }
        if let retryRead {
            self.retryRead = nil
            notice = nil
            replay(retryRead.progress, pending: retryRead.pending, live: retryRead.live)
            return
        }
        // Never overwrite a queued note if the app could not read it at launch.
        if needsRecovery { await prepareHistory() }
        guard !needsRecovery, phase == .ready else { return }
        guard microphoneAvailable() else { return }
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
        #endif
        let id = UUID()
        requestID = id
        phase = .requesting
        #if DEBUG && targetEnvironment(simulator)
        if let text = ProcessInfo.processInfo.environment["MBOARD_TEST_LIVE_DRAFT"] {
            requestID = nil
            listen(to: NoteCapture(rate: 16_000, continuous: continuous, retention: .off))
            // Simulate a saved section followed by a live draft for multi-paragraph fixtures.
            if continuous, let split = text.range(of: "\n\n", options: .backwards) {
                confirmed = [String(text[..<split.lowerBound])]
                showPreview([String(text[split.upperBound...])], progressively: false)
            } else {
                showPreview([text], progressively: false)
            }
            return
        }
        if ProcessInfo.processInfo.environment["MBOARD_TEST_NOTE"] == "1" {
            requestID = nil
            do {
                let file = try AVAudioFile(forReading: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("tmp/voice-note-test.mp3"))
                let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
                try file.read(into: buffer)
                let sample = NoteCapture(rate: file.processingFormat.sampleRate)
                listen(to: sample)
                _ = sample.append(buffer)
                stop()
            } catch { phase = .ready; notice = Notice(text: error.localizedDescription, kind: .microphone) }
            return
        }
        #endif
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
        do {
            guard microphoneAvailable() else { phase = .ready; return }
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true)
            ownsAudioSession = true
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let hardware = input.outputFormat(forBus: 0)
            guard hardware.sampleRate > 0, hardware.channelCount > 0,
                  let format = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channels: hardware.channelCount)
            else { throw SpeechProblem("မိုက်ခရိုဖုန်းကို ဖွင့်၍ မရပါ။") }
            let capture = NoteCapture(rate: format.sampleRate, continuous: continuous)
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
                Task { @MainActor in if self?.capture === capture { self?.endInterruption() } }
            }
        } catch {
            releaseMicrophone()
            phase = .ready
            notice = Notice(text: "မိုက်ခရိုဖုန်းကို ဖွင့်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ။", kind: .microphone)
        }
    }

    private func microphoneAvailable() -> Bool {
        guard KeyboardDictation.shared.active || KeyboardDictation.shared.starting || DictationBridge.shared?.microphoneInUse() == true else { return true }
        notice = Notice(text: "Dictate with MBoard ကို အရင်ရပ်ပါ။", kind: .microphone)
        return false
    }

    func listen(to capture: NoteCapture) {
        self.capture = capture
        visibleSyllableCount = 0
        draft = ""
        phase = .recording
        continuous = capture.continuous
        paused = false
        confirmed = []
        storageError = false
        interrupted = false
        processed = 0
        lastPreviewCount = 0
        let note = SavedTranscript(id: UUID(), created: Date(), text: "", continuous: continuous)
        let initial = RecordingJournal.Progress(note: note)
        let writer = capture.original.map { original in
            Task.detached(priority: .userInitiated) { [store] in
                await original.write(to: store, id: note.id, rate: capture.rate)
            }
        }
        let items = AsyncStream<RecordingJournal.Item>.makeStream()
        let journal = self.journal
        // Buffer only the references when decoding falls behind. The serial
        // writer consumes completed capture windows independently of ASR.
        Task.detached(priority: .userInitiated) { [weak self] in
            defer { items.continuation.finish() }
            var number = 0
            var failed = false
            for await part in capture.sections {
                number += 1
                if !failed && (part.continuous || number > 1 || !part.final) {
                    do {
                        if number == 1 { try journal.start(initial) }
                        items.continuation.yield(try journal.enqueue(part, number: number))
                        continue
                    } catch {
                        failed = true
                        await self?.storageFailed()
                    }
                }
                items.continuation.yield(.init(number: number, file: nil, memory: part))
            }
        }
        Task { [weak self] in
            await self?.consume(items.stream, initial: initial, live: LiveNote(capture: capture, writer: writer))
        }
        previewTask = Task { [weak self, transcriber] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 700_000_000) }
                catch { return }
                let generation = capture.completed
                guard let self, self.visible, !self.paused, self.processed == generation,
                      ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
                      let snapshot = capture.nextPreview() else { continue }
                guard let syllables = try? await transcriber.syllables(in: snapshot, keepLoaded: true) else { continue }
                guard !Task.isCancelled, self.capture === capture else { return }
                guard generation == capture.completed, !self.paused else { continue }
                self.lastPreviewCount = generation
                self.showPreview(syllables, progressively: !UIAccessibility.isReduceMotionEnabled && !UIAccessibility.isVoiceOverRunning)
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

    func togglePause() {
        guard phase == .recording, continuous, let capture else { return }
        if paused {
            do {
                try engine?.start()
                capture.setPaused(false)
                paused = false
            } catch { endInterruption() }
        } else {
            capture.setPaused(true)
            engine?.pause()
            paused = true
            if capture.backedUp { storageFailed() }
        }
    }

    private func endInterruption() {
        guard phase == .recording else { return }
        interrupted = true
        stop()
    }

    private func storageFailed() {
        storageError = true
        stop()
    }

    func stop() {
        guard phase == .recording, let capture else { return }
        releaseMicrophone()
        capture.closeStream()
        paused = false
        if capture.completed == 0 {
            #if DEBUG && targetEnvironment(simulator)
            if continuous, ProcessInfo.processInfo.environment["MBOARD_TEST_LIVE_DRAFT"] != nil {
                let text = (confirmed + [draft]).joined(separator: "\n\n")
                unsaved = SavedTranscript(id: UUID(), created: Date(), text: text, duration: 1456, continuous: true)
                saveResult()
                resetCapture()
                return
            }
            #endif
            resetCapture()
            notice = Notice(text: "စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။", kind: .microphone)
            return
        }
        phase = .transcribing
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish note") { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        backgroundTask = .invalid
    }

    private func resetCapture() {
        Task { await transcriber.unload() }
        draft = ""
        confirmed = []
        continuous = false
        phase = .ready
        endBackgroundTask()
    }

    private func prepareHistory() async {
        loadingHistory = true
        let result = await Task.detached(priority: .userInitiated) { [store] in
            Result { try store.prepareHistory() }
        }.value
        loadingHistory = false
        phase = .ready
        loadHistory(result)
    }

    private func loadHistory(_ result: Result<TranscriptStore.InitialHistory, Error>) {
        invalidCheckpoint = false
        do {
            let initial = try result.get()
            if initial.audioError {
                notice = Notice(text: "Couldn’t check saved recordings. Your text is available.", kind: .history)
            }
            catalog = initial.catalog
            entries = initial.page.notes
            loadedFilter = TranscriptFilter()
            hasOlderNotes = initial.page.hasMore
            historyRevision += 1
            expireRecordings()
            try recoverRecording()
            needsRecovery = false
        } catch {
            needsRecovery = true
            invalidCheckpoint = error is RecordingJournal.InvalidCheckpoint
            let message = invalidCheckpoint
                ? "An unfinished recording is damaged. Use Menu → Discard Unfinished Recording to record again."
                : "သိမ်းထားသော စာများကို ဖွင့်၍ မရပါ။"
            notice = Notice(text: message, kind: .history)
        }
    }

    func discardUnfinishedRecording() {
        guard invalidCheckpoint, phase == .ready, unsaved == nil else { return }
        do {
            try journal.clear()
            invalidCheckpoint = false
            needsRecovery = false
            notice = nil
        } catch {
            notice = Notice(text: "ယာယီအသံဖိုင်များ ဖျက်၍မရပါ။", kind: .history)
        }
    }

    private func recoverRecording() throws {
        guard let (progress, pending) = try journal.restore() else { return }
        if catalog.dates[progress.note.id] != nil {
            try journal.clear()
            return
        }
        replay(progress, pending: pending)
    }

    private func replay(_ progress: RecordingJournal.Progress, pending: [RecordingJournal.Item], live: LiveNote? = nil) {
        phase = .transcribing
        confirmed = progress.note.text.split(whereSeparator: \.isNewline).map(String.init)
        let stream = AsyncStream<RecordingJournal.Item> { continuation in
            for item in pending { continuation.yield(item) }
            continuation.finish()
        }
        Task { await consume(stream, initial: progress, live: live) }
    }

    private func consume(_ stream: AsyncStream<RecordingJournal.Item>, initial: RecordingJournal.Progress,
                         live: LiveNote?) async {
        var live = live
        let capture = live?.capture
        let writer = live?.writer
        var progress = initial
        var unread: [RecordingJournal.Item] = []
        for await item in stream {
            if !unread.isEmpty { unread.append(item); continue }
            var paragraph = false
            let addition: String
            do {
                let part = try await item.read()
                progress.note.continuous = part.continuous
                progress.note.duration = part.elapsed
                var audio = part.audio
                let minimum = Int(audio.sampleRate * 0.5)
                if audio.mono.count < minimum {
                    audio = Utterance(mono: audio.mono + Array(repeating: 0, count: minimum - audio.mono.count),
                                      sampleRate: audio.sampleRate)
                }
                paragraph = part.paragraph || item.number.isMultiple(of: 4)
                addition = try await transcriber.syllables(in: audio, keepLoaded: true).joined()
                // An empty recognition window contributes no line to the transcript.
                if writer != nil && !addition.isEmpty {
                    live?.sections.append(.init(part, paragraph: paragraph || progress.note.text.isEmpty))
                }
            } catch is RecordingJournal.UnavailableAudio {
                // Stop the microphone, then drain the detached writer before offering retry.
                // Never commit across a gap or unlink the unreadable audio.
                unread.append(item)
                if capture == nil { break }
                endInterruption()
                continue
            } catch {
                progress.incomplete = true
                addition = progress.note.text.isEmpty ? "" : " […] "
            }
            if paragraph && !addition.isEmpty && !progress.note.text.isEmpty { progress.note.text += "\n\n" }
            progress.note.text += addition
            progress.through = item.number
            if item.file != nil {
                do { try await journal.commit(progress, removing: item) }
                catch { storageFailed() }
            }
            processed = item.number
            if lastPreviewCount < processed {
                revealTask?.cancel()
                visibleSyllableCount = 0
                draft = ""
            }
            if !addition.isEmpty {
                if paragraph || confirmed.isEmpty { confirmed.append(addition) }
                else { confirmed[confirmed.count - 1] += addition }
            }
        }
        // An empty quick recording returns synchronously so it may already
        // have been replaced by the time its producer wakes up.
        let recorded = await writer?.value == true
        let stoppedAt = live?.stoppedAt ?? Date()
        if !unread.isEmpty {
            if var live {
                live.stoppedAt = stoppedAt
                retryRead = (progress, unread, live)
            } else {
                needsRecovery = true
            }
            notice = Notice(text: "Couldn’t read the unfinished recording. Tap the microphone to retry.", kind: .history)
            resetCapture()
            return
        }
        if recorded && progress.note.text.isEmpty { try? store.removeRecording(initial.note.id) }
        if let capture, capture.completed == 0 { return }
        defer { resetCapture() }
        if let capture {
            progress.note.duration = capture.elapsed
            progress.note.continuous = capture.continuous
            storageError = storageError || capture.backedUp
        }
        guard !progress.note.text.isEmpty else {
            notice = Notice(text: "စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။", kind: .microphone)
            clearFinishedJournal()
            return
        }
        if recorded, let live {
            progress.note.recording = OriginalRecording(expires: live.capture.retention.expiration(from: stoppedAt),
                                                        sections: live.sections)
        }
        unsaved = progress.note
        saveResult()
        if unsaved == nil && !needsRecovery {
            if storageError {
                notice = Notice(text: "သိမ်းရန် နေရာမလုံလောက်ပါ။ ရရှိထားသော စာကို သိမ်းထားပါသည်။", kind: .history)
            } else if writer != nil && !recorded {
                notice = Notice(text: "Saved the text, but couldn’t save the original recording.", kind: .history)
            } else if progress.incomplete || interrupted || capture == nil {
                notice = Notice(text: "အသံမှတ်စု အပြည့်အစုံ မရပါ။ ရရှိထားသော စာကို သိမ်းထားပါသည်။", kind: .history)
            }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private var failNextTranslationSave = ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_TRANSCRIPTS"] != nil
        && ProcessInfo.processInfo.environment["MBOARD_TEST_TRANSLATION_WRITE_FAILURE"] == "1"
    #endif

    func saveTranslation(_ result: String, for request: NoteTranslationRequest, intermediateEnglish: String? = nil) throws {
        try Task.checkCancellation()
        // The note may have been deleted or switched to another transcript during inference.
        let updated = try store.update(request.id) { note in
            guard request.matches(note) else { return }
            #if DEBUG && targetEnvironment(simulator)
            if failNextTranslationSave {
                failNextTranslationSave = false
                throw CocoaError(.fileWriteOutOfSpace)
            }
            #endif
            if let intermediateEnglish { note.translations[request.englishKey] = intermediateEnglish }
            note.translations[request.cacheKey] = result
        }
        if let updated {
            replaceVisible(updated)
            // Invalidate any outstanding read that predates this translation.
            historyRevision += 1
        }
    }

    private func replaceVisible(_ note: SavedTranscript) {
        if let index = entries.firstIndex(where: { $0.id == note.id }) { entries[index] = note }
    }

    struct TranscriptChanged: Error {}

    func saveEdit(_ text: String, for original: SavedTranscript) throws {
        let previous = NoteTranslationRequest(original)
        let updated = try store.update(original.id) { note in
            guard previous.matches(note), note.selectedModel == original.selectedModel else { throw TranscriptChanged() }
            if let model = note.selectedModel, let version = note.alternatives.firstIndex(where: { $0.model == model }) {
                note.alternatives[version] = ModelTranscript(model: model, text: text)
            } else {
                note.text = text
            }
            if !note.containsVersion(previous.source) {
                note.translations = note.translations.filter { previous.cachedLanguage(for: $0.key) == nil }
            }
        }
        guard let updated else { throw TranscriptChanged() }
        replaceVisible(updated)
        if loadedFilter?.text.isEmpty == false { loadedFilter = nil }
        historyRevision += 1
    }

    func selectModel(_ model: SpeechModel?, for id: UUID) {
        do {
            if let note = try store.update(id, change: { $0.selectedModel = model }) {
                replaceVisible(note)
                if loadedFilter?.text.isEmpty == false { loadedFilter = nil }
                historyRevision += 1
            }
        } catch { notice = Notice(text: "ရွေးထားသော စာသားကို မသိမ်းနိုင်ပါ။ ပြန်စမ်းကြည့်ပါ။", kind: .history) }
    }

    func showPage(_ filter: TranscriptFilter) async throws {
        guard loadedFilter != filter else { return }
        let revision = historyRevision
        let page = try await store.fetch(filter)
        try Task.checkCancellation()
        guard !loadingHistory, revision == historyRevision, openNote == nil else { throw CancellationError() }
        loadedFilter = filter
        hasOlderNotes = page.hasMore
        entries = page.notes
    }

    private func releaseMicrophone() {
        previewTask?.cancel()
        previewTask = nil
        revealTask?.cancel()
        revealTask = nil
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

    func leftTab() {
        if !continuous { backgrounded() }
    }

    func backgrounded() {
        if phase == .requesting { requestID = nil; phase = .ready }
        visible = false
        if !continuous { stop() }
    }

    func saveResult() {
        guard let unsaved else { return }
        do {
            try store.insert(unsaved)
            catalog.add(unsaved)
            entries.insert(unsaved, at: 0)
            if entries.count > TranscriptStore.pageSize {
                entries.removeLast()
                hasOlderNotes = true
            }
            if loadedFilter != TranscriptFilter() { loadedFilter = nil }
            historyRevision += 1
            self.unsaved = nil
            notice = nil
            if unsaved.recording != nil { expireRecordings() }
            lastSavedID = unsaved.id
            clearFinishedJournal()
        } catch { notice = Notice(text: "စာကို မသိမ်းနိုင်သေးပါ။", kind: .history) }
    }

    private func clearFinishedJournal() {
        do { try journal.clear() }
        catch {
            // Even an empty transcript can leave queued audio. Recheck it before recording again.
            needsRecovery = true
            notice = Notice(text: "ယာယီအသံဖိုင်များ ဖျက်၍မရပါ။", kind: .history)
        }
    }

    func recordingURL(_ id: UUID) -> URL { store.recordingURL(id) }

    func deleteRecordings(ids: Set<UUID>) {
        do { try removeRecordings(ids) }
        catch { notice = Notice(text: "Couldn’t remove all requested recordings. Try again.", kind: .history) }
    }

    private func removeRecordings(_ ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        let result = store.removeFiles(ids.intersection(catalog.recordings.keys), clearNotes: false)
        try applyRemoval(result)
    }

    private func applyRemoval(_ result: TranscriptStore.Removal) throws {
        let removed = result.removed
        if !removed.isEmpty {
            var remaining = catalog.recordings
            for id in removed { remaining.removeValue(forKey: id) }
            catalog.recordings = remaining
            if loadedFilter?.recorded == true { loadedFilter = nil }
            for index in entries.indices where removed.contains(entries[index].id) {
                entries[index].recording = nil
            }
            historyRevision += 1
        }
        if let failure = result.failure { throw failure }
    }

    private func expireRecordings() {
        guard !loadingHistory else { return }
        expirationTask?.cancel()
        let now = Date()
        let expired = catalog.recordings.compactMap { id, expiry in
            (expiry ?? .distantFuture) <= now ? id : nil
        }
        deleteRecordings(ids: Set(expired))
        guard let next = catalog.recordings.values.compactMap({ $0 }).min() else { return }
        let delay = next <= now ? 60 : min(86400, max(1, next.timeIntervalSinceNow))
        expirationTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.expireRecordings()
        }
    }

    private func removeSavedCheckpoint(where deleting: (UUID) -> Bool) throws {
        // A temporary read failure can leave an unrelated note awaiting recovery.
        // Only remove a checkpoint that would restore a note being deleted.
        guard needsRecovery, !invalidCheckpoint, unsaved == nil,
              let progress = try journal.restore()?.0, deleting(progress.note.id) else { return }
        try journal.clear()
        needsRecovery = false
    }

    func deleteAllRecordings() async {
        do { try await removeLibrary(clearNotes: false) }
        catch { notice = Notice(text: "Couldn’t remove all requested recordings. Try again.", kind: .history) }
    }

    func clearHistory() async throws {
        try await removeLibrary(clearNotes: true)
    }

    private func removeLibrary(clearNotes: Bool) async throws {
        guard !loadingHistory, phase == .ready else { throw TranscriptChanged() }
        if clearNotes { try removeSavedCheckpoint { catalog.dates[$0] != nil } }
        // Reserve the recorder while a confirmed bulk deletion is in flight.
        // Keep file enumeration, secure deletion and the database commit off the UI thread.
        loadingHistory = true
        defer {
            loadingHistory = false
            historyRevision += 1
            expireRecordings()
        }
        let recordings = catalog.recordings
        let result = await Task.detached(priority: .userInitiated) { [store] in
            store.removeFiles(Set(recordings.keys), clearNotes: clearNotes)
        }.value
        if clearNotes && result.failure == nil {
            entries = []
            catalog = .init()
            loadedFilter = TranscriptFilter()
            hasOlderNotes = false
        } else {
            try applyRemoval(result)
        }
    }

    func delete(_ entry: SavedTranscript) {
        guard !loadingHistory else { return }
        do {
            try removeSavedCheckpoint { $0 == entry.id }
            try removeRecordings([entry.id])
            try store.delete(entry.id)
            catalog.remove(entry.id)
            loadedFilter = nil
            entries.removeAll { $0.id == entry.id }
            historyRevision += 1
        } catch { notice = Notice(text: "စာကို ဖျက်၍ မရပါ။ ပြန်စမ်းကြည့်ပါ။", kind: .history) }
    }
}

private extension TranscriptStore {
    struct Removal {
        var removed = Set<UUID>()
        var failure: Error?
    }

    func removeFiles(_ ids: Set<UUID>, clearNotes: Bool) -> Removal {
        var result = Removal()
        for id in ids {
            do { try removeRecording(id); result.removed.insert(id) }
            catch { result.failure = error }
        }
        do {
            // Avoid rewriting every payload immediately before deleting all rows.
            if clearNotes && result.failure == nil { try clear() }
            else { try detachAudio(result.removed) }
        } catch {
            // Startup reconciliation can retry detaching missing files.
            result.failure = error
        }
        return result
    }

    struct InitialHistory {
        let catalog: Catalog
        let page: Page
        let audioError: Bool
    }

    func prepareHistory() throws -> InitialHistory {
        var index = try catalog()
        var audioError = false
        do { try reconcileRecordings(&index) } catch { audioError = true }
        return InitialHistory(catalog: index, page: try page(), audioError: audioError)
    }

    // Leave the main actor for disk reads and retain structured cancellation.
    func fetch(_ filter: TranscriptFilter) async throws -> Page {
        try Task.checkCancellation()
        return try page(filter)
    }
}
