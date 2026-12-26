import AVFoundation
import ActivityKit
import SwiftUI
import notify

extension Notification.Name {
    static let willStartKeyboardDictation = Notification.Name("MBoard.willStartKeyboardDictation")
}

/// Switch at the audio boundary, even if the main thread is still busy.
/// The speculative phrase stays in RAM and cannot be decoded until verified.
final class PhraseInput: @unchecked Sendable {
    private let lock = NSLock()
    private var capture: SpeechCapture?
    private var next: SpeechCapture?

    func route(to capture: SpeechCapture?, then next: SpeechCapture? = nil) {
        lock.withLock {
            self.capture = capture
            self.next = next
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) -> SpeechCapture? {
        lock.withLock {
            guard let target = capture, target.append(buffer, spill: next) else { return nil }
            capture = next
            next = nil
            return target
        }
    }
}

@MainActor
final class KeyboardDictation: ObservableObject {
    static let shared = KeyboardDictation()
    private var activityUpdates: Task<Void, Never>?
    private var endActivity: (() -> Void)?
    private var updateActivity: ((_ listening: Bool, _ alert: Bool, _ changed: Date) async -> Void)?
    @Published private(set) var active = false
    @Published private(set) var starting = false
    @Published private(set) var message: String?

    private let bridge: DictationBridge?
    private let transcriber: Transcriber
    private let input: PhraseInput
    private var previousRecordingHaptics: Bool?
    private var engine: AVAudioEngine?
    private var rate: Double = 0
    private(set) var capture: SpeechCapture?
    private var state: DictationBridge.State?
    private var deadline = Date.distantPast
    private var clearErrorAt = Date.distantFuture
    private var timer: Timer?
    private var token: Int32?
    private var resultObserver: Int32?
    private var lookAhead: SpeechCapture?
    private var discardLookAhead: Task<Void, Never>?
    private var continuationCheck: Task<Void, Never>?
    private var closingShortcut = false
    private var observers: [NSObjectProtocol] = []
    private var recognition: Task<Void, Never>?
    private var preview: Task<Void, Never>?
    private var meter: Timer?
    private var retainedResult: (id: UUID, cleanup: Task<Void, Never>)?
    private var activation: UUID?
    private var checkingShortcut = false
    private var shortcutReservation: DictationBridge.ShortcutReservation?

    init(bridge: DictationBridge? = .shared, input: PhraseInput = PhraseInput(), transcriber: Transcriber = Transcriber(bundle: .keyboardResources)) {
        self.input = input
        self.bridge = bridge
        self.transcriber = transcriber
        if let retained = bridge?.state(), retained.microphoneReleased == true {
            scheduleCleanup(for: retained)
        }
    }

    @available(iOS 18, *)
    @discardableResult
    func startFromShortcut(invoked: Date = Date()) async throws -> Bool {
        guard RecordingSession.shared.phase == .ready else { throw SpeechProblem("MBoard တွင် အသံသွင်းနေသည်။") }
        if state?.externalStart != nil {
            closeShortcut()
            // Keep the stopping intent alive after releasing the background audio session.
            await recognition?.value
            return true
        }
        if state?.phase == .finishing { return true }
        if state?.phase == .listening { finishPhrase(); return true }
        // A legacy MSpeech shortcut can still own this shared channel.
        if let current = bridge?.state(), current.microphoneReleased != true, current.session != state?.session {
            throw SpeechProblem("End the MSpeech session first.")
        }
        guard !checkingShortcut, !starting else { throw SpeechProblem("Dictation is starting.") }
        checkingShortcut = true
        defer { checkingShortcut = false }
        guard let bridge, let reservation = try await bridge.reserveMicrophone(at: invoked) else { return false }
        shortcutReservation = reservation
        defer {
            bridge.releaseShortcutReservation(reservation)
            shortcutReservation = nil
        }
        try Task.checkCancellation()
        guard !starting, RecordingSession.shared.phase == .ready,
              state?.phase != .listening, state?.phase != .finishing else {
            throw SpeechProblem("Finish the current recording first.")
        }
        if let pending = bridge.state(), pending.phase == .finished,
           let id = pending.phrase, bridge.hasResult(id) {
            throw SpeechProblem("MBoard တွင် “စာထည့်ရန်” ကို နှိပ်ပြီးမှ ထပ်စပါ။")
        }
        guard AVAudioSession.sharedInstance().recordPermission == .granted else {
            throw SpeechProblem("Open MBoard and allow microphone access first.")
        }
        if endActivity == nil {
            let content = ActivityContent(state: VoiceAttributes.ContentState(listening: false, startingMicrophone: true),
                                          staleDate: Date().addingTimeInterval(125))
            let activity = try Activity.request(attributes: VoiceAttributes(), content: content)
            activityUpdates = Task { [weak self] in
                for await status in activity.activityStateUpdates {
                    guard !Task.isCancelled else { return }
                    if status == .dismissed || status == .ended { self?.end(); return }
                }
            }
            endActivity = { Task { await activity.end(nil, dismissalPolicy: .immediate) } }
            updateActivity = { listening, notify, changed in
                let content = ActivityContent(state: VoiceAttributes.ContentState(listening: listening),
                                              staleDate: changed.addingTimeInterval(125))
                let alert = notify ? AlertConfiguration(title: "Speak now", body: "MBoard is listening.", sound: .default) : nil
                await activity.update(content, alertConfiguration: alert, timestamp: changed)
            }
        }
        if !active { await start(reservation: reservation) }
        guard active else {
            end()
            throw SpeechProblem(message ?? "Open MBoard to start a microphone session.")
        }
        listen(SpeechCapture(rate: rate, waitsForSpeech: true), id: UUID(), externalStart: invoked)
        // The audio tap now routes into this phrase. Deliver the cue before the intent returns.
        if capture != nil { await updateActivity?(true, true, Date()) }
        return true
    }

    func closeShortcut() {
        guard !closingShortcut else { return }
        closingShortcut = true
        clearLookAhead()
        if state?.phase == .finished { state?.shortcutCompleted = true }
        stopAudio()
        finishActivity()
        if capture != nil {
            finishPhrase()
        } else if state?.phase != .finishing {
            end(keepingPhraseStatus: true)
        }
    }

    private func start(reservation: DictationBridge.ShortcutReservation) async {
        guard !active, !starting, RecordingSession.shared.phase == .ready else { return }
        guard let bridge else { message = "MBoard နှင့် ချိတ်ဆက်၍ မရပါ။ ပြန်စမ်းပါ။"; return }
        let attempt = UUID()
        activation = attempt
        starting = true
        NotificationCenter.default.post(name: .willStartKeyboardDictation, object: nil)
        message = nil
        defer { if activation == attempt { starting = false; activation = nil } }
        let audio = AVAudioSession.sharedInstance()
        let allowed = await withCheckedContinuation { continuation in
            audio.requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard activation == attempt else { return }
        guard allowed else { message = "Settings တွင် MBoard အတွက် မိုက်ခရိုဖုန်း သုံးခွင့်ပေးပါ။"; return }
        guard !Task.isCancelled else { return }
        let other = bridge.state()
        guard bridge.shortcutReservation() == reservation,
              other == nil || (other?.microphoneReleased == true && other?.phase == .failed) else {
            message = "MBoard ကီးဘုတ်တွင် ပြန်စမ်းပါ။"
            return
        }
        do {
            try bridge.prepare()
            try audio.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers])
            try audio.setActive(true)
            previousRecordingHaptics = audio.allowHapticsAndSystemSoundsDuringRecording
            // The input stays active between phrases, including while the user types.
            try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
            let engine = AVAudioEngine()
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechProblem("Microphone unavailable.") }
            rate = format.sampleRate
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, input] buffer, _ in
                guard let finished = input.append(buffer) else { return }
                Task { @MainActor in if self?.capture === finished { self?.finishPhrase() } }
            }
            self.engine = engine
            engine.prepare()
            try engine.start()
            beginSession()
            guard active else { return }
            for (name, object) in [(AVAudioSession.interruptionNotification, audio as AnyObject?),
                                   (.AVAudioEngineConfigurationChange, engine),
                                   (UIApplication.protectedDataWillBecomeUnavailableNotification, nil)] {
                let session = state?.session
                observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        if self?.state?.session == session { self?.end() }
                    }
                })
            }
        } catch { end(); message = "MBoard အတွက် မိုက်ခရိုဖုန်း ဖွင့်၍ မရပါ။ ပြန်စမ်းပါ။" }
    }

    // Also used by the sample-audio regression without acquiring the hardware microphone.
    func beginSession() {
        active = true
        deadline = Date().addingTimeInterval(120)
        let retained = bridge?.state()
        let pending = retained?.microphoneReleased == true ? retained?.phrase : nil
        if let retainedResult {
            retainedResult.cleanup.cancel()
            if retainedResult.id != pending { bridge?.discard(retainedResult.id) }
            self.retainedResult = nil
        }
        state = .init(session: UUID(), phrase: pending, phase: pending == nil ? .ready : .finished,
                      preview: "", expires: Date())
        var observer: Int32 = 0
        if notify_register_dispatch(DictationBridge.requests, &observer, .main, { [weak self] _ in
            self?.receive()
        }) == NOTIFY_STATUS_OK { token = observer }
        if notify_register_dispatch(DictationBridge.updates, &observer, .main, { [weak self] _ in
            self?.continueAfterInsertion()
        }) == NOTIFY_STATUS_OK { resultObserver = observer }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date() >= self.deadline {
                    if let remaining = self.capture?.remainingPhraseTime, self.state?.externalStart != nil {
                        if remaining <= 0 {
                            self.closeShortcut()
                            return
                        }
                        self.deadline = Date().addingTimeInterval(remaining)
                    } else {
                        self.end()
                        return
                    }
                }
                if self.state?.phase == .failed, self.state?.externalStart == nil, Date() >= self.clearErrorAt {
                    self.state?.phase = .ready
                    self.state?.preview = ""
                }
                self.receive()
                self.continueAfterInsertion()
                self.publish()
            }
        }
        publish()
    }

    func receive() {
        guard RecordingSession.shared.phase == .ready, let state, let command = bridge?.command(), command.session == state.session else { return }
        switch command.action {
        case .start:
            guard state.externalStart == nil else { return }
            guard state.phrase == command.previousPhrase, state.phrase != command.id,
                  state.phase != .listening && state.phase != .finishing, rate > 0 else { return }
            listen(SpeechCapture(rate: rate), id: command.id)
        case .stop:
            if state.phrase == command.id { finishPhrase() }
        }
    }

    private func continueAfterInsertion() {
        guard let state, state.externalStart != nil, let id = state.phrase, let bridge,
              !closingShortcut, continuationCheck == nil else { return }
        switch state.phase {
        case .finished where !bridge.hasResult(id): break
        case .failed where Date() >= clearErrorAt: break
        default: return
        }
        continuationCheck = Task { [weak self] in
            // An old keyboard or a different caret can authorize a fresh
            // phrase, but must never receive previously buffered audio.
            for _ in 0..<2 {
                guard let self, !Task.isCancelled else { return }
                let invoked = Date()
                let ready = try? await bridge.continuation(at: invoked, after: id)
                guard !Task.isCancelled, self.state?.session == state.session,
                      self.state?.phrase == id, !self.closingShortcut else { return }
                if let ready {
                    let buffered = ready == .buffered ? self.lookAhead : nil
                    let next = buffered ?? SpeechCapture(rate: self.rate, waitsForSpeech: true)
                    self.continuationCheck = nil
                    self.listen(next, id: UUID(), externalStart: invoked)
                    if next.reachedEndpoint {
                        self.finishPhrase()
                    } else if self.capture === next {
                        await self.updateActivity?(true, false, Date())
                    }
                    return
                }
            }
            self?.end()
        }
    }

    private func clearLookAhead() {
        discardLookAhead?.cancel()
        discardLookAhead = nil
        // A timeout or failed recognition also stops accepting audio. Don't
        // leave the Live Activity inviting speech until the next caret check.
        if lookAhead != nil, capture == nil, !closingShortcut, let updateActivity {
            let changed = Date()
            Task { await updateActivity(false, false, changed) }
        }
        lookAhead = nil
        if capture == nil { input.route(to: nil) }
    }

    func listen(_ phrase: SpeechCapture, id: UUID, externalStart: Date? = nil) {
        rate = phrase.rate
        state?.externalStart = externalStart
        if let previous = state?.phrase { bridge?.discard(previous) }
        state?.phrase = id
        state?.preview = ""
        state?.phase = .listening
        capture = phrase
        state?.level = 0
        meter?.invalidate()
        meter = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.capture === phrase else { return }
                let level = Int((phrase.takeMeterLevel() * 8).rounded())
                if self.state?.level != level {
                    self.state?.level = level
                    self.publish()
                }
            }
        }
        discardLookAhead?.cancel()
        discardLookAhead = nil
        lookAhead = externalStart == nil ? nil : SpeechCapture(rate: rate, waitsForSpeech: true)
        input.route(to: phrase, then: lookAhead)
        deadline = Date().addingTimeInterval(120)
        publish()
        preview = Task { [weak self, transcriber] in
            let limit = ContinuousClock.now.advanced(by: .seconds(20))
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 650_000_000) } catch { return }
                guard let self, self.capture === phrase else { return }
                if !phrase.waitsForSpeech && ContinuousClock.now >= limit { self.finishPhrase(); return }
                guard let snapshot = phrase.nextPreview(),
                      let words = try? await transcriber.syllables(in: snapshot, keepLoaded: true),
                      !Task.isCancelled, self.capture === phrase else { continue }
                self.state?.preview = words.joined()
                self.publish()
            }
        }
    }

    func finishPhrase() {
        guard let capture, let id = state?.phrase, let session = state?.session else { return }
        let carry = !closingShortcut && capture.reachedEndpoint && lookAhead != nil
        self.capture = nil
        if carry {
            input.route(to: lookAhead)
            discardLookAhead = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                self?.clearLookAhead()
            }
        } else {
            clearLookAhead()
        }
        meter?.invalidate()
        meter = nil
        state?.level = nil
        preview?.cancel()
        preview = nil
        guard let utterance = capture.finish() else {
            if closingShortcut { end() } else { failPhrase() }
            return
        }
        state?.phase = .finishing
        deadline = Date().addingTimeInterval(120)
        publish()
        recognition = Task { [weak self, transcriber] in
            do {
                let text = try await transcriber.syllables(in: utterance).joined()
                guard let self, !Task.isCancelled, self.state?.session == session, self.state?.phrase == id else { return }
                do { try self.bridge?.save(text, for: id) }
                catch { self.failPhrase("MBoard အတွက် စာကို ခေတ္တသိမ်း၍ မရပါ။"); return }
                self.state?.preview = ""
                self.state?.phase = .finished
                if self.closingShortcut {
                    self.state?.shortcutCompleted = true
                    self.end(keepingPhraseStatus: true)
                } else {
                    self.deadline = Date().addingTimeInterval(120)
                    self.publish()
                }
            } catch {
                guard !Task.isCancelled, self?.state?.session == session, self?.state?.phrase == id else { return }
                self?.failPhrase((error as? SpeechProblem)?.message ?? "အသံကို စာအဖြစ် ပြောင်း၍ မရပါ။ ပြန်ပြောကြည့်ပါ။")
            }
        }
    }

    private func failPhrase(_ message: String = SpeechProblem.insufficientSpeech.message) {
        clearLookAhead()
        clearErrorAt = Date().addingTimeInterval(3)
        deadline = Date().addingTimeInterval(120)
        state?.preview = message
        state?.phase = .failed
        if state?.externalStart != nil && closingShortcut {
            self.message = message
            end(keepingPhraseStatus: true)
        } else {
            publish()
        }
    }

    private func publish() {
        guard var snapshot = state else { return }
        snapshot.expires = min(deadline, Date().addingTimeInterval(8))
        do { try bridge?.publish(snapshot) } catch {
            end()
            message = "Could not share dictation with MBoard."
        }
    }

    private func scheduleCleanup(for retained: DictationBridge.State) {
        guard let id = retained.phrase else { return }
        retainedResult?.cleanup.cancel()
        let cleanup = Task { [weak self] in
            let remaining = max(0, retained.expires.timeIntervalSinceNow)
            do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
            catch { return }
            guard let self, self.retainedResult?.id == id else { return }
            self.bridge?.discard(id)
            self.retainedResult = nil
        }
        retainedResult = (id, cleanup)
    }

    private func statusAfterRelease() -> DictationBridge.State? {
        guard var retained = state else { return nil }
        switch retained.phase {
        case .finished:
            guard let id = retained.phrase, bridge?.hasResult(id) == true else { return nil }
            retained.expires = Date().addingTimeInterval(120)
        case .failed where retained.externalStart != nil:
            retained.phrase = nil
            retained.expires = clearErrorAt
        default:
            return nil
        }
        retained.microphoneReleased = true
        return retained
    }

    func end(keepingPhraseStatus: Bool = false) {
        continuationCheck?.cancel()
        continuationCheck = nil
        closingShortcut = false
        finishActivity()
        activation = nil
        starting = false
        active = false
        timer?.invalidate()
        timer = nil
        if let token { notify_cancel(token) }
        token = nil
        if let resultObserver { notify_cancel(resultObserver) }
        resultObserver = nil
        preview?.cancel()
        recognition?.cancel()
        Task { [transcriber] in await transcriber.unload() }
        capture = nil
        clearLookAhead()
        stopAudio()
        if let reservation = shortcutReservation { bridge?.releaseShortcutReservation(reservation) }
        shortcutReservation = nil
        meter?.invalidate()
        meter = nil
        if keepingPhraseStatus, let retained = statusAfterRelease(), let bridge {
            do {
                try bridge.publish(retained)
                scheduleCleanup(for: retained)
            } catch { message = "MBoard အတွက် စာကို ခေတ္တသိမ်း၍ မရပါ။" }
        } else if let state {
            bridge?.clearSession(state.session)
        }
        state = nil
    }

    private func stopAudio() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        if let previousRecordingHaptics {
            self.previousRecordingHaptics = nil
            let audio = AVAudioSession.sharedInstance()
            try? audio.setAllowHapticsAndSystemSoundsDuringRecording(previousRecordingHaptics)
            try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func finishActivity() {
        activityUpdates?.cancel()
        activityUpdates = nil
        endActivity?()
        endActivity = nil
        updateActivity = nil
    }
}
