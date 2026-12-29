import AVFoundation
import Darwin
import Foundation
import OSLog
import os
import UIKit

@MainActor
final class LocalDictation {
    nonisolated static let maximumDuration: TimeInterval = 15
    static let endSilence: TimeInterval = 1.7
    enum Phase: Equatable { case idle, starting, recording, transcribing }

    private static let logger = Logger(subsystem: "com.eimg.mboard.keyboard", category: "Dictation")
    private var levels = SpeechLevels()

    private(set) var phase = Phase.idle
    private(set) var phraseID: UUID?
    private(set) var meterRMS: Float = 0
    private(set) var previewText = ""
    var onChange: (() -> Void)?
    var onMeterChange: (() -> Void)?
    var onPreviewChange: (() -> Void)?
    var onFailure: ((String, String?) -> Void)?
    var onText: ((UUID, String) -> Void)?

    private let capture: any DictationAudioCapture
    private let microphoneAllowed: () -> Bool
    private let transcribe: (Utterance, Bool) async throws -> [String]
    private let unload: () async -> Void
    // Only a deliberate tap on the badged microphone supplies an online recognizer.
    // Keep the capture, silence detector and single-use insertion path shared.
    typealias OnlineRecognition = @MainActor (Data) async throws -> String
    private var online: OnlineRecognition?
    var isOnline: Bool { online != nil }
    private var durationLimit: TimeInterval { isOnline ? TimeInterval(ProConnection.phraseSeconds) : Self.maximumDuration }
    private var samples: [Float] = []
    private var voicedFrames = 0
    private var lastVoiceSampleIndex = 0
    private var lastPreviewVoiceIndex = 0
    private var hasVoice: Bool { Double(voicedFrames) >= WebAudioCapture.sampleRate * 0.12 }
    private var meterPeak: Float = 0
    private var timer: Timer?
    private var meterTimer: Timer?
    var onRecovered: ((UUID, String) -> Void)?
    private(set) var offlineOffer: String?
    private var offerDelay: Task<Void, Never>?
    private var recovery: Task<String?, Never>?
    private let preview = DictationPreview()
    private var recognition: Task<Void, Never>?

    init(capture: (any DictationAudioCapture)? = nil,
         microphoneAllowed: @escaping () -> Bool = { AVAudioSession.sharedInstance().recordPermission == .granted },
         transcribe: @escaping (Utterance, Bool) async throws -> [String] = {
             try await Transcriber.shared.syllables(in: $0, keepLoaded: $1)
         },
         unload: @escaping () async -> Void = { await Transcriber.shared.unload() }) {
        self.capture = capture ?? WebAudioCapture()
        self.microphoneAllowed = microphoneAllowed
        self.transcribe = transcribe
        self.unload = unload
        let capture = self.capture
        capture.onStarted = { [weak self] hardwareRate in
            guard let self, self.phase == .starting else { return }
            self.phase = .recording
            self.meterRMS = 0
            self.meterPeak = 0
            self.previewText = ""
            self.lastPreviewVoiceIndex = 0
            self.logMemory("capture_started hardwareRate=\(Int(hardwareRate))")
            self.timer?.invalidate()
            self.timer = Timer.scheduledTimer(withTimeInterval: self.durationLimit, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish() }
            }
            self.meterTimer?.invalidate()
            self.meterTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tickMeter() }
            }
            let activePhrase = self.phraseID
            self.preview.start(snapshot: { [weak self] in
                guard let self, self.phase == .recording, self.phraseID == activePhrase else { return nil }
                return self.nextPreviewSnapshot()
            }, transcribe: self.transcribe) { [weak self] text in
                guard let self, self.phase == .recording, self.phraseID == activePhrase,
                      text != self.previewText else { return }
                self.previewText = text
                self.onPreviewChange?()
            }
            self.onChange?()
        }

        capture.onAudio = { [weak self] pcmInt16, rms in
            self?.append(pcmInt16: pcmInt16, rms: rms)
        }

        capture.onInterrupted = { [weak self] reason in
            guard let self, self.phase == .starting || self.phase == .recording else { return }
            self.logMemory("capture_interrupted")
            self.fail("အသံသွင်းခြင်း ပြတ်တောက်သွားပါသည်။ ပြန်နှိပ်ပါ။",
                      detail: "WebAudioCapture · \(reason)")
        }

        capture.onFailed = { [weak self] reason in
            guard let self, self.phase == .starting || self.phase == .recording else { return }
            self.logMemory("capture_failed")
            self.fail("မိုက်ခရိုဖုန်း ဖွင့်၍ မရပါ။ ပြန်စမ်းပါ။",
                      detail: "WebAudioCapture · \(reason)")
        }
    }

    /// A new keyboard controller may inherit a live capture. For an idle
    /// keyboard, WebAudioCapture.start attaches WebKit on the microphone tap.
    func reattachIfCapturing(in hostView: UIView) {
        guard phase == .starting || phase == .recording else { return }
        capture.attach(to: hostView)
    }

    func tearDown() {
        cancel()
        capture.detach()
    }

    /// Wait for the recognizer to release its model before retrying translation.
    /// The next microphone tap reattaches WebKit. Pending text belongs to the session.
    func releaseIfIdle() async {
        guard phase == .idle else { return }
        cancel(unloadModel: false)
        capture.detach()
        await unload()
    }

    func start(in hostView: UIView, phrase: UUID, online: OnlineRecognition? = nil) {
        cancel(unloadModel: false)
        guard microphoneAllowed() else {
            fail("MBoard အက်ပ်တွင် မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။")
            return
        }
        self.online = online
        levels = SpeechLevels()
        let capacity = Int(WebAudioCapture.sampleRate * durationLimit)
        samples = []
        samples.reserveCapacity(capacity)
        voicedFrames = 0
        lastVoiceSampleIndex = 0
        lastPreviewVoiceIndex = 0
        previewText = ""
        meterPeak = 0
        meterRMS = 0
        phraseID = phrase
        phase = .starting
        logMemory("before_capture")
        onChange?()
        // Refreshing the keyboard can synchronously cancel or replace this action.
        guard phase == .starting, phraseID == phrase else { return }
        capture.start(in: hostView)
    }

    func finish() {
        guard phase == .recording, let phrase = phraseID else { return }
        preview.stop()
        stopCapture()
        let capturedSamples = samples
        let capturedHasVoice = hasVoice
        samples = []
        voicedFrames = 0
        let duration = Double(capturedSamples.count) / WebAudioCapture.sampleRate
        phase = .transcribing
        logMemory("before_inference duration=\(String(format: "%.2f", duration))s")
        onChange?()
        // Never bind these samples to a replacement phrase's online recognizer.
        guard phase == .transcribing, phraseID == phrase else { return }

        let transcribe = self.transcribe
        let unload = self.unload
        recognition = Task { [weak self, online] in
            let started = ContinuousClock.now
            do {
                try Task.checkCancellation()
                let text: String
                if let online {
                    #if DEBUG && targetEnvironment(simulator) && MBOARD_DICTATION_SAMPLE
                    // The sample build blocks Pro networking. Recover the same
                    // verified local fixture used by the offline override.
                    let capturedSamples = try Self.simulatorSample().modelInput().withUnsafeBytes {
                        Array($0.bindMemory(to: Float.self))
                    }
                    #else
                    guard capturedHasVoice else { throw SpeechProblem.insufficientSpeech }
                    #endif
                    Task { await unload() }
                    let pcm = capturedSamples.map { Int16(clamping: Int($0 * 32768)).littleEndian }
                    let waiting = ContinuousClock.now
                    self?.offerDelay = Task { [weak self] in
                        do { try await Task.sleep(until: waiting + .seconds(2), clock: .continuous) } catch { return }
                        guard let task = self?.offlinePass(capturedSamples, phrase: phrase),
                              let words = await task.value else { return }
                        // Keep the result ready for a failure while Pro still has time to finish.
                        do { try await Task.sleep(until: waiting + .seconds(5), clock: .continuous) } catch { return }
                        guard !Task.isCancelled, let self, self.phraseID == phrase else { return }
                        self.offlineOffer = words
                        self.onChange?()
                    }
                    do {
                        text = try await online(SpeechLevels.recognitionPCM(pcm.withUnsafeBytes { Data($0) }))
                    } catch {
                        guard !Task.isCancelled, ProConnection.permitsSpeechRecovery(error),
                              let task = self?.offlinePass(capturedSamples, phrase: phrase),
                              let words = await task.value, !Task.isCancelled,
                              let self, self.phraseID == phrase else { throw error }
                        self.clearOffer()
                        self.online = nil
                        self.phase = .idle
                        self.phraseID = nil
                        self.previewText = ""
                        self.recognition = nil
                        self.onRecovered?(phrase, words)
                        self.onChange?()
                        return
                    }
                } else {
                    #if DEBUG && targetEnvironment(simulator) && MBOARD_DICTATION_SAMPLE
                    let input = try Self.simulatorSample()
                    #else
                    guard capturedHasVoice else { throw SpeechProblem.insufficientSpeech }
                    let input = Utterance(mono: capturedSamples, sampleRate: WebAudioCapture.sampleRate)
                    #endif
                    text = try await transcribe(input, false).joined()
                }
                try Task.checkCancellation()
                guard text.contains(where: { !$0.isWhitespace }) else { throw SpeechProblem.noTranscript }
                let elapsed = ContinuousClock.now - started
                let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
                guard let self else { return }
                self.clearOffer()
                self.logMemory("after_inference elapsed=\(ms)ms chars=\(text.count)")
                self.online = nil
                self.phase = .idle
                self.phraseID = nil
                self.previewText = ""
                self.recognition = nil
                self.onText?(phrase, text)
                self.onChange?()
            } catch {
                await unload()
                guard !Task.isCancelled else { return }
                self?.logMemory("inference_failed")
                let message = (error as? SpeechProblem)?.message ?? (online != nil
                    ? ProConnection.message(error) : "အသံကို စာအဖြစ် ပြောင်း၍ မရပါ။ ပြန်နှိပ်ပါ။")
                self?.fail(message)
            }
        }
    }

    // A timeout and a transport failure can overlap. Share the same complete
    // local pass and never commit the last partial as a finished phrase.
    private func offlinePass(_ samples: [Float], phrase: UUID) -> Task<String?, Never>? {
        guard phraseID == phrase, isOnline, phase == .transcribing else { return nil }
        if let recovery { return recovery }
        let task = Task { [transcribe, unload] in
            let words = await DictationPreview.complete(samples, transcribe: transcribe)
            await unload()
            return words
        }
        recovery = task
        return task
    }

    private func clearOffer() {
        offerDelay?.cancel()
        offerDelay = nil
        recovery?.cancel()
        recovery = nil
        offlineOffer = nil
    }

    func takeOfflineOffer(_ id: UUID) -> String? {
        guard id == phraseID, let words = offlineOffer else { return nil }
        cancel()
        return words
    }

    func cancel(unloadModel: Bool = true) {
        clearOffer()
        preview.stop()
        recognition?.cancel()
        recognition = nil
        stopCapture()
        samples = []
        voicedFrames = 0
        lastVoiceSampleIndex = 0
        lastPreviewVoiceIndex = 0
        previewText = ""
        meterPeak = 0
        meterRMS = 0
        phraseID = nil
        phase = .idle
        online = nil
        if unloadModel {
            let unload = self.unload
            Task { await unload() }
        }
    }

    private func nextPreviewSnapshot() -> [Float]? {
        guard hasVoice, lastVoiceSampleIndex > lastPreviewVoiceIndex,
              Double(samples.count) >= WebAudioCapture.sampleRate * 0.45 else { return nil }
        lastPreviewVoiceIndex = lastVoiceSampleIndex
        return samples
    }

    private func append(pcmInt16: Data, rms: Float) {
        guard phase == .recording else { return }
        let limit = Int(WebAudioCapture.sampleRate * durationLimit)
        let incomingCount = pcmInt16.count / MemoryLayout<Int16>.size
        let count = min(limit - samples.count, incomingCount)
        guard count > 0 else {
            finish()
            return
        }
        pcmInt16.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: Int16.self).baseAddress else { return }
            samples.reserveCapacity(samples.count + count)
            for i in 0..<count {
                samples.append(Float(base[i]) / 32768.0)
            }
        }
        meterPeak = max(meterPeak, rms)
        if levels.detectsSpeech(rms, seconds: Double(count) / WebAudioCapture.sampleRate) {
            voicedFrames += count
            lastVoiceSampleIndex = samples.count
        }
        let trailingSilence = samples.count - lastVoiceSampleIndex
        let phraseEnded = hasVoice && Double(trailingSilence) >= WebAudioCapture.sampleRate * Self.endSilence
        let noSpeech = !hasVoice && Double(samples.count) >= WebAudioCapture.sampleRate * 6
        if phraseEnded || noSpeech || samples.count >= limit { finish() }
    }

    private func tickMeter() {
        guard phase == .recording else { return }
        meterRMS = meterPeak
        meterPeak = 0
        onMeterChange?()
    }

    private func fail(_ message: String, detail: String? = nil) {
        cancel()
        onChange?()
        onFailure?(message, detail)
    }

    private func stopCapture() {
        timer?.invalidate()
        timer = nil
        meterTimer?.invalidate()
        meterTimer = nil
        capture.stop()
    }

    // Public diagnostics contain only fixed event names and numeric measurements.
    private func logMemory(_ event: String) {
        let (currentMB, peakMB) = Self.memoryFootprintMB()
        Self.logger.notice("[\(event, privacy: .public)] phys_footprint=\(currentMB, format: .fixed(precision: 1))MB peak=\(peakMB, format: .fixed(precision: 1))MB")
    }

    /// Physical memory footprint (`phys_footprint`) and high-water mark (`ledger_phys_footprint_peak`)
    /// used by iOS Jetsam to enforce extension caps.
    private static func memoryFootprintMB() -> (Double, Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return (-1, -1) }
        return (Double(info.phys_footprint) / (1024 * 1024),
                Double(info.ledger_phys_footprint_peak) / (1024 * 1024))
    }

    #if DEBUG && targetEnvironment(simulator) && MBOARD_DICTATION_SAMPLE
    private static func simulatorSample() throws -> Utterance {
        guard let directory = KeyboardPreferences.sharedFile?.deletingLastPathComponent() else {
            throw CocoaError(.fileNoSuchFile)
        }
        let file = try AVAudioFile(forReading: directory.appendingPathComponent("dictation-test.mp3"))
        guard file.length > 0, file.length <= Int64(file.processingFormat.sampleRate * maximumDuration),
              let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw SpeechProblem("Invalid test fixture.")
        }
        try file.read(into: pcm)
        guard let channel = pcm.floatChannelData?[0] else { throw SpeechProblem("Missing audio channel.") }
        return Utterance(mono: Array(UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength))),
                         sampleRate: pcm.format.sampleRate)
    }
    #endif
}

/// One decoder at a time. A 60-second Pro clip exceeds the offline model's
/// input limit. Freeze 12 seconds at a time with one second of context on
/// either side of the cut. This text never goes into the network request.
@MainActor
final class DictationPreview {
    private var task: Task<Void, Never>?

    func stop() {
        task?.cancel()
        task = nil
    }

    deinit { task?.cancel() }

    // Split a complete Pro clip only if it exceeds the recognizer's limit.
    // Trim the two overlapping seconds at the same point on both sides.
    static func complete(_ samples: [Float],
                         transcribe: (Utterance, Bool) async throws -> [String]) async -> String? {
        let rate = Int(WebAudioCapture.sampleRate)
        guard !Task.isCancelled, samples.count >= 7200 else { return nil }
        #if !targetEnvironment(simulator)
        guard os_proc_available_memory() > 12 * 1024 * 1024 else { return nil }
        #endif
        // Balance windows to avoid a very short last pass. Each interior
        // window can use 18 seconds plus one second of context at each end.
        let width = 18 * rate
        let passes = samples.count <= 20 * rate ? 1 : (samples.count + width - 1) / width
        var words = ""
        for index in 0..<passes {
            guard !Task.isCancelled else { return nil }
            let first = samples.count * index / passes
            let last = samples.count * (index + 1) / passes
            let leading = index == 0 ? 0 : rate
            let trailing = index == passes - 1 ? 0 : rate
            let mono = passes == 1 ? samples : Array(samples[(first - leading)..<(last + trailing)])
            let part = Utterance(mono: mono, sampleRate: Double(rate), skipStart: leading, skipEnd: trailing)
            do { words += try await transcribe(part, index + 1 < passes).joined() }
            catch let problem as SpeechProblem where problem.message == SpeechProblem.noTranscript.message { continue }
            catch { return nil }
        }
        return words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : words
    }

    func start(snapshot: @escaping () -> [Float]?,
               transcribe: @escaping (Utterance, Bool) async throws -> [String],
               show: @escaping (String) -> Void) {
        stop()
        task = Task {
            var prefix = ""
            var offset = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                #if !targetEnvironment(simulator)
                guard os_proc_available_memory() > 12 * 1024 * 1024 else { continue }
                #endif
                guard let samples = snapshot() else { continue }
                do {
                    let rate = Int(WebAudioCapture.sampleRate)
                    while samples.count - offset > 15 * rate {
                        let start = max(0, offset - rate)
                        let end = offset + 12 * rate
                        let part = Utterance(mono: Array(samples[start..<(end + rate)]),
                                             sampleRate: Double(rate), skipStart: offset - start, skipEnd: rate)
                        do { prefix += try await transcribe(part, true).joined() }
                        catch let error as SpeechProblem where error.message == SpeechProblem.noTranscript.message {
                            // The first window may be silent. Still preview the tail.
                        }
                        try Task.checkCancellation()
                        offset = end
                    }
                    let start = max(0, offset - rate)
                    let part = Utterance(mono: start == 0 ? samples : Array(samples[start...]),
                                         sampleRate: Double(rate), skipStart: offset - start)
                    let text = prefix + (try await transcribe(part, true)).joined()
                    if !Task.isCancelled && !text.isEmpty { show(text) }
                } catch {
                    // A draft is optional. The complete phrase has its own final pass.
                }
            }
        }
    }
}
