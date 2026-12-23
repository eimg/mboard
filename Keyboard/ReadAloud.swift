import AVFoundation
import NaturalLanguage
import Darwin
import os
import SwiftUI

import UniformTypeIdentifiers
import notify
#if !MSPEECH_LITE || targetEnvironment(simulator)
import WebKit
#endif

/// Capture the revision when the system gives us the providers, so a new
/// copy can be pasted immediately without waiting for a toolbar refresh.
@MainActor final class PreviewPaste {
    private var request: UUID?

    func cancel() { request = nil }

    func load(_ providers: [NSItemProvider], deliver: @escaping (String?) -> Void) {
        cancel()
        guard providers.count == 1, let provider = providers.first else { deliver(nil); return }
        let id = UUID()
        let revision = UIPasteboard.general.changeCount
        request = id
        provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
            let text = object as? String
            DispatchQueue.main.async {
                guard let self, self.request == id else { return }
                self.cancel()
                guard revision == UIPasteboard.general.changeCount else { return }
                deliver(text)
            }
        }
    }
}

@MainActor protocol SpeechRendering: AnyObject {
    var failed: Bool { get }
    func next(_ text: String?, wide: Bool) async throws -> SpeechRenderer.Window?
    func stopStream(discardReplay: Bool)
    func close()
}

enum SpeechRenderer {
    enum Failure: Error { case generation }
    struct Window {
        let pcm: Data
        let phraseEnd: Bool
        let sentenceEnd: Bool
        let renderSeconds: Double
    }

    // Larger windows amortize overlapping context once the player has audio.
    static var wideWindows: Bool {
        #if MSPEECH_LITE
        let info = ProcessInfo.processInfo
        let temperature = info.thermalState
        return (temperature == .nominal || temperature == .fair) && info.physicalMemory >= 4 * 1024 * 1024 * 1024
        #else
        return keyboardPerformanceAllowed
        #endif
    }

    #if !MSPEECH_LITE || targetEnvironment(simulator)
    static var keyboardPerformanceAllowed: Bool {
        let info = ProcessInfo.processInfo
        return keyboardPerformance(memory: info.physicalMemory, processors: info.activeProcessorCount,
                                   lowPower: info.isLowPowerModeEnabled, thermal: info.thermalState)
    }

    static func keyboardPerformance(memory: UInt64, processors: Int, lowPower: Bool,
                                    thermal: ProcessInfo.ThermalState) -> Bool {
        memory >= 4 * 1024 * 1024 * 1024 && processors >= 4 && !lowPower &&
            (thermal == .nominal || thermal == .fair)
    }
    #endif
}

/// A single voice owns this cache. Rate is applied downstream of these samples.
/// The native stream stays positioned just beyond the last cached window.
struct SpeechReplay {
    let limit: Int
    private var text: String?
    private var windows = [SpeechRenderer.Window]()
    private var bytes = 0
    private var cursor = 0
    private(set) var complete = false

    init(limit: Int) { self.limit = limit }

    mutating func clear() { self = Self(limit: limit) }

    var hasPartialStream: Bool { !complete && !windows.isEmpty }

    private func matches(_ input: String) -> Bool { text?.utf8.elementsEqual(input.utf8) == true }

    func canReplay(_ input: String) -> Bool { complete && matches(input) }

    func audio(for input: String) -> [Data]? {
        canReplay(input) ? windows.map { $0.pcm } : nil
    }

    mutating func begin(_ input: String) {
        if !matches(input) {
            clear()
            text = input
        }
        cursor = 0
    }

    mutating func take() -> SpeechRenderer.Window? {
        guard cursor < windows.count else { return nil }
        let window = windows[cursor]
        cursor += 1
        return .init(pcm: window.pcm, phraseEnd: window.phraseEnd,
                     sentenceEnd: window.sentenceEnd, renderSeconds: 0)
    }

    mutating func append(_ window: SpeechRenderer.Window?) {
        guard text != nil else { return }
        guard let window else {
            complete = !windows.isEmpty
            return
        }
        guard window.pcm.count <= limit - bytes else { clear(); return }
        bytes += window.pcm.count
        windows.append(window)
        cursor = windows.count
    }
}

// The simulator also exercises the extension renderer in the hosted test suite.
#if !MSPEECH_LITE || targetEnvironment(simulator)
/// Keep scripts bundled. Only allow verified voice data from the shared folder. Stream weights to WebContent
/// without building a model-sized Data object in the extension.
@MainActor private final class VoiceAssets: NSObject, WKURLSchemeHandler {
    private let folder: URL
    private let isolated: Bool
    init(folder: URL, isolated: Bool) {
        self.folder = folder
        self.isolated = isolated
    }
    private var retired = false
    func retire() {
        retired = true
        for load in loads.values { load.cancel() }
    }

    private var loads = [ObjectIdentifier: Task<Void, Never>]()

    #if MSPEECH_LITE
    private let resources = Bundle.keyboardResources
    #else
    private let resources = Bundle.main
    #endif

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        loads[key] = Task {
            defer { loads[key] = nil }
            // WebKit may cancel before the first main-actor turn. Sending even
            // the response headers to a stopped scheme task raises an exception.
            guard !Task.isCancelled else { return }
            guard !retired else {
                task.didFailWithError(URLError(.cancelled))
                return
            }
            guard let url = task.request.url, url.host == "local",
                  let root = resources.url(forResource: "nara", withExtension: nil),
                  ["/index.html", "/frontend.js", "/render.js", "/pack/ort.wasm.min.js",
                   "/pack/ort-wasm-simd-threaded.mjs", "/pack/ort-wasm-simd-threaded.wasm",
                   "/pack/english.js", "/pack/rules.json", "/pack/voice.json", "/pack/encoder.onnx", "/pack/encoder.bin",
                   "/pack/decoder.onnx", "/pack/decoder.bin"].contains(url.path) else {
                task.didFailWithError(URLError(.fileDoesNotExist))
                return
            }
            let mime = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8",
                        "wasm": "application/wasm", "json": "application/json"][url.pathExtension] ?? "application/octet-stream"
            do {
                let resource: URL
                if ["/pack/voice.json", "/pack/encoder.onnx", "/pack/encoder.bin",
                                "/pack/decoder.onnx", "/pack/decoder.bin"].contains(url.path) {
                    resource = folder.appendingPathComponent(url.lastPathComponent)
                } else {
                    resource = root.appendingPathComponent(String(url.path.dropFirst()))
                }
                let file = try FileHandle(forReadingFrom: resource)
                defer { try? file.close() }
                var headers = ["Content-Type": mime, "Access-Control-Allow-Origin": "*", "Cache-Control": "no-store"]
                if isolated {
                    headers["Cross-Origin-Opener-Policy"] = "same-origin"
                    headers["Cross-Origin-Embedder-Policy"] = "require-corp"
                }
                task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!)
                // Larger transfers reduce paced IPC round trips. Fall back to
                // smaller blocks if in-flight copies eat into our headroom.
                let fast = SpeechRenderer.keyboardPerformanceAllowed
                while !Task.isCancelled {
                    var block = fast ? 512 * 1024 : 128 * 1024
                    #if !targetEnvironment(simulator)
                    if fast && os_proc_available_memory() < SpeechMemory.reserve + 2 * SpeechMemory.renderer {
                        block = 128 * 1024
                    }
                    #endif
                    guard let chunk = try file.read(upToCount: block) else {
                        task.didFinish()
                        return
                    }
                    task.didReceive(chunk)
                    // Give WebKit time to drain the IPC queue. Yield alone can
                    // enqueue many megabytes before the renderer takes a turn.
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
            } catch {
                if !Task.isCancelled { task.didFailWithError(error) }
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        loads.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}

@MainActor final class WebSpeechRenderer: NSObject, WKNavigationDelegate, SpeechRendering {
    typealias Failure = SpeechRenderer.Failure
    typealias Window = SpeechRenderer.Window
    private weak var host: UIView?
    private let folder: URL
    private var page: WKWebView?
    private var assets: VoiceAssets?
    private var threads: Int
    private var watchdog: Task<Void, Never>?
    private var ready = false
    private(set) var failed = false

    private static var preferredThreads: Int {
        guard SpeechRenderer.keyboardPerformanceAllowed else { return 1 }
        #if DEBUG && SPEECH_SINGLE
        return 1
        #elseif DEBUG && SPEECH_THREE
        return 3
        #else
        return 2
        #endif
    }

    convenience init(in host: UIView, folder: URL) {
        self.init(in: host, folder: folder, threads: Self.preferredThreads)
    }

    init(in host: UIView, folder: URL, threads: Int) {
        self.host = host
        self.folder = folder
        self.threads = threads
        super.init()
        load()
    }

    private func load() {
        guard let host else { failed = true; return }
        #if !targetEnvironment(simulator)
        // Native setup may have consumed memory since the panel's initial check.
        guard SpeechMemory.decision(available: Int(os_proc_available_memory()), needed: SpeechMemory.renderer,
                                    queued: 0) == .proceed else { failed = true; return }
        #endif
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let assets = VoiceAssets(folder: folder, isolated: threads > 1)
        self.assets = assets
        configuration.setURLSchemeHandler(assets, forURLScheme: "mboard-voice")
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        self.page = page
        page.navigationDelegate = self
        page.isUserInteractionEnabled = false
        page.accessibilityElementsHidden = true
        page.alpha = 0.01
        host.insertSubview(page, at: 0)
        #if DEBUG && SPEECH_METRICS
        print("Speech load", Date.timeIntervalSinceReferenceDate, threads)
        #endif
        armTimeout(page, seconds: 15)
        page.load(URLRequest(url: URL(string: "mboard-voice://local/index.html")!))
    }

    // A stuck Wasm initializer can block the page's own event loop. Never
    // await it in a task group that would also have to await its cancellation.
    private func armTimeout(_ page: WKWebView, seconds: Int) {
        watchdog?.cancel()
        watchdog = Task { [weak self, weak page] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let page else { return }
            self?.reject(page)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard page === webView, !ready else { return }
        armTimeout(webView, seconds: threads > 1 ? 15 : 30)
        webView.callAsyncJavaScript("await warmSpeech(threads); return ort.env.wasm.numThreads",
                                    arguments: ["threads": threads], in: nil, in: .page) {
            [weak self, weak webView] result in
            guard let self, let webView, self.page === webView else { return }
            guard case .success(let count) = result, count as? Int == self.threads else {
                self.reject(webView)
                return
            }
            self.watchdog?.cancel()
            self.ready = true
            #if DEBUG && SPEECH_METRICS
            print("Speech ready", Date.timeIntervalSinceReferenceDate, self.threads)
            #endif
        }
    }

    // Only retry before accepting any text. Retire the entire ORT environment
    // first. Late navigation/JS callbacks cannot affect a replacement page.
    private func reject(_ webView: WKWebView) {
        guard webView === page else { return }
        let retry = threads > 1 && !ready
        unload()
        guard retry else { failed = true; return }
        threads = 1
        load()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reject(webView) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { reject(webView) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { reject(webView) }

    private var streamID = UUID()
    private var replay = SpeechReplay(limit: 2 << 20)
    func canReplay(_ text: String) -> Bool { replay.canReplay(text) }

    func next(_ text: String?, wide: Bool = false) async throws -> Window? {
        while !ready && !failed {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try Task.checkCancellation()
        guard ready, !failed, let page else { throw Failure.generation }
        if let text {
            streamID = UUID()
            replay.begin(text)
        }
        if let window = replay.take() { return window }
        if replay.complete { return nil }
        var arguments: [String: Any] = ["wide": wide]
        if let text { arguments["text"] = text }
        let request = streamID
        let result: Any?
        do {
            result = try await page.callAsyncJavaScript("return await nextSpeech(typeof text === 'string' ? text : null, wide)",
                                                         arguments: arguments, in: nil, contentWorld: .page)
        } catch {
            // WebContent can terminate during the first Wasm inference even
            // after both sessions loaded. The delegate may already have torn
            // down the page. Only the first call carries the passage text.
            try Task.checkCancellation()
            guard let text, threads > 1, streamID == request else { throw error }
            unload()
            replay.clear()
            failed = false
            threads = 1
            load()
            return try await next(text, wide: false)
        }
        try Task.checkCancellation()
        guard self.page === page, streamID == request else { throw Failure.generation }
        if result is NSNull { replay.append(nil); return nil }
        guard let packet = result as? [String: Any], let encoded = packet["pcm"] as? String,
              let phraseEnd = packet["phraseEnd"] as? Bool,
              let sentenceEnd = packet["sentenceEnd"] as? Bool,
              let milliseconds = packet["milliseconds"] as? Double,
              let data = Data(base64Encoded: encoded), !data.isEmpty,
              data.count <= (wide ? 174_000 : 110_000), data.count.isMultiple(of: 2) else { throw Failure.generation }
        let window = Window(pcm: data, phraseEnd: phraseEnd, sentenceEnd: sentenceEnd, renderSeconds: milliseconds / 1000)
        #if DEBUG && SPEECH_METRICS
        print("Speech window", Date.timeIntervalSinceReferenceDate, milliseconds, data.count,
              ProcessInfo.processInfo.thermalState.rawValue)
        #endif
        replay.append(window)
        return window
    }

    func stopStream(discardReplay: Bool) {
        streamID = UUID()
        // WebKit can discard or finish a pending request after cancellation.
        if discardReplay || !replay.complete { replay.clear() }
        guard ready else { close(); return }
        page?.evaluateJavaScript("stopSpeech()", completionHandler: nil)
    }

    func close() {
        streamID = UUID()
        failed = true
        unload()
        replay.clear()
    }

    private func unload() {
        watchdog?.cancel()
        watchdog = nil
        ready = false
        guard let page else { return }
        self.page = nil
        assets?.retire()
        assets = nil
        page.navigationDelegate = nil
        page.stopLoading()
        page.loadHTMLString("", baseURL: nil)
        page.removeFromSuperview()
    }
}

#endif

#if KEYBOARD_NATIVE || (MSPEECH_LITE && targetEnvironment(simulator))
/// Choose once per uncached passage. A failed setup can safely retry before
/// any PCM is delivered. Switching renderers mid-stream would repeat text.
@MainActor final class KeyboardSpeechRenderer: SpeechRendering {
    private weak var host: UIView?
    private let folder: URL
    private let cache: KeyboardVoiceCache
    private var engine: SpeechRendering
    private var closed = false
    var failed: Bool { closed || engine.failed }
    var native: Bool { engine is NativeSpeechRenderer }

    init(host: UIView, folder: URL, cache: KeyboardVoiceCache) {
        self.host = host
        self.folder = folder
        self.cache = cache
        if cache.hasFiles(for: folder) {
            engine = NativeSpeechRenderer(folder: folder, replayLimit: 2 << 20, cache: cache)
        } else {
            engine = WebSpeechRenderer(in: host, folder: folder)
        }
    }

    func next(_ text: String?, wide: Bool) async throws -> SpeechRenderer.Window? {
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        if let text, let web = engine as? WebSpeechRenderer, !web.canReplay(text), cache.hasFiles(for: folder) {
            web.close()
            engine = NativeSpeechRenderer(folder: folder, replayLimit: 2 << 20, cache: cache)
        }
        do {
            return try await engine.next(text, wide: wide && !native)
        } catch {
            try Task.checkCancellation()
            guard !closed, let text, let host, let active = engine as? NativeSpeechRenderer else { throw error }
            await active.releaseForFallback()
            try Task.checkCancellation()
            guard !closed else { throw error }
            engine = WebSpeechRenderer(in: host, folder: folder)
            return try await engine.next(text, wide: false)
        }
    }

    func stopStream(discardReplay: Bool) { engine.stopStream(discardReplay: discardReplay) }
    func close() {
        closed = true
        engine.close()
    }
}
#endif

/// Output only. Schedule contiguous 24 kHz mono buffers on one playback timeline.
/// Keep at most two converted buffers on the player while rendering the next.
@MainActor private final class SpeechOutput {
    private let engine = AVAudioEngine()
    private let source = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private(set) var queued = 0
    var onSpace: (() -> Void)?
    var rate: Float {
        get { pitch.rate }
        set { pitch.rate = newValue }
    }

    init(rate: Float) throws {
        engine.attach(source)
        engine.attach(pitch)
        engine.connect(source, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        pitch.rate = rate
        try engine.start()
    }

    func enqueue(_ data: Data, paused: Bool) throws {
        let frames = AVAudioFrameCount(data.count / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = buffer.floatChannelData?[0], engine.isRunning else {
            throw SpeechRenderer.Failure.generation
        }
        buffer.frameLength = frames
        data.withUnsafeBytes { bytes in
            for i in 0..<Int(frames) {
                samples[i] = Float(bytes.loadUnaligned(fromByteOffset: i*2, as: Int16.self)) / 32768
            }
        }
        #if DEBUG && SPEECH_METRICS && !MSPEECH_LITE
        if queued == 0 { print("Speech enqueue", Date.timeIntervalSinceReferenceDate) }
        #endif
        queued += 1
        source.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                self?.queued -= 1
                #if DEBUG && SPEECH_METRICS && !MSPEECH_LITE
                if self?.queued == 0 { print("Speech empty", Date.timeIntervalSinceReferenceDate) }
                #endif
                self?.onSpace?()
            }
        }
        if !paused && !source.isPlaying { source.play() }
    }

    func setPaused(_ value: Bool) {
        if value { source.pause() }
        else if queued > 0 && engine.isRunning { source.play() }
    }

    func stop() {
        source.stop()
        engine.stop()
    }
}

enum SystemReading {
    static func detected(_ text: String) -> String? {
        let scalars = text.unicodeScalars
        if scalars.contains(where: { (0x1000...0x109f).contains($0.value) }) { return nil }
        if scalars.contains(where: { (0xe01...0xe5b).contains($0.value) }) { return "th" }
        if scalars.contains(where: { (0x3041...0x30ff).contains($0.value) }) { return "ja" }
        if scalars.contains(where: { (0xac00...0xd7a3).contains($0.value) }) { return "ko" }
        let sample = String(text.prefix(512))
        if scalars.contains(where: { (0x4e00...0x9fff).contains($0.value) }) {
            return sample.count > 3 && NLLanguageRecognizer.dominantLanguage(for: sample) == .traditionalChinese ? "zh-TW" : "zh-CN"
        }
        guard sample.filter(\.isLetter).count >= 12 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let code = recognizer.dominantLanguage, code != .english, code.rawValue != "my",
              (recognizer.languageHypotheses(withMaximum: 1)[code] ?? 0) >= 0.85 else { return nil }
        return code.rawValue
    }

    static func name(_ code: String) -> String { Locale.current.localizedString(forIdentifier: code) ?? code }
    static var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.identifier.hasPrefix("com.apple.") && !$0.language.hasPrefix("my") }
    }
    static func voice(_ code: String) -> AVSpeechSynthesisVoice? {
        let tag = code == "zh-Hans" ? "zh-CN" : code == "zh-Hant" ? "zh-TW" : code
        let matches = voices.filter { $0.language == tag || $0.language.hasPrefix(tag + "-") }
        return matches.max { $0.quality.rawValue < $1.quality.rawValue }
    }
}

@MainActor final class ReadAloud: NSObject, ObservableObject, @preconcurrency AVSpeechSynthesizerDelegate {
    @Published var language: String?
    private var synth: AVSpeechSynthesizer?
    private var spoken: AVSpeechUtterance?
    private var remainingSpeech = ArraySlice<String>()
    private var wordStart = 0
    var systemActive: Bool { active && synth != nil }
    func systemCode(_ text: String) -> String? {
        if let language { return language == "my" ? nil : language }
        return SystemReading.detected(text)
    }
    private var cachedLanguages: [String] = []
    private var languages: [String] {
        let tags = Set(SystemReading.voices.map(\.language))
        if tags != Set(cachedLanguages) {
            cachedLanguages = tags.sorted { SystemReading.name($0) < SystemReading.name($1) }
        }
        return cachedLanguages
    }
    func languageOptions() -> some View {
        Group {
            Button("Automatic") { self.close(); self.language = nil }
            Menu("System Voices") {
                ForEach(languages, id: \.self) { tag in
                    Button(SystemReading.name(tag)) { self.close(); self.language = tag }
                }
            }
        }
    }
    private func speak(_ text: String, parts: [String], speaker: AVSpeechSynthesisVoice, englishTranslation: Bool,
                       current: @escaping () -> Bool, prepare: @escaping () async -> Void) {
        close()
        active = true
        status = Self.preparing
        observeAudioChanges()
        task = Task {
            await prepare()
            guard !Task.isCancelled else { return }
            do { try await beginSession() } catch {
                if !Task.isCancelled { stop("Audio unavailable.") }
                return
            }
            guard !Task.isCancelled else { return }
            guard current() else { stop(); return }
            remainingSpeech = parts.dropFirst()
            startSystem(parts[0], speaker)
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, isPreparing else { return }
            stop("System voice unavailable. Check Settings → Accessibility → Voices.")
            if englishTranslation && current() {
                start(text, savedNote: true, target: "my", current: current, prepare: prepare)
            }
        }
    }
    private func startSystem(_ text: String, _ speaker: AVSpeechSynthesisVoice) {
        synth?.delegate = nil
        synth?.stopSpeaking(at: .immediate)
        let player = AVSpeechSynthesizer()
        synth = player
        player.delegate = self
        speakPart(text, speaker, on: player)
    }

    private func speakPart(_ text: String, _ speaker: AVSpeechSynthesisVoice, on player: AVSpeechSynthesizer) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = speaker
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * rate
        spoken = utterance
        wordStart = 0
        player.speak(utterance)
    }

    // AVSpeechUtterance is immutable once queued. Restart at the current word.
    private func updateSystemRate() -> Bool {
        guard let spoken, let speaker = spoken.voice, !paused,
              spoken.rate != AVSpeechUtteranceDefaultSpeechRate * rate else { return false }
        startSystem((spoken.speechString as NSString).substring(from: wordStart), speaker)
        return true
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        if synthesizer === synth, range.location < utterance.speechString.utf16.count { wordStart = range.location }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        guard synthesizer === synth else { return }
        if paused { synthesizer.pauseSpeaking(at: .immediate) } else { status = Self.reading }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard synthesizer === synth, utterance === spoken else { return }
        guard let next = remainingSpeech.popFirst(), let speaker = utterance.voice else { stop(); return }
        speakPart(next, speaker, on: synthesizer)
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        if synthesizer === synth { stop() }
    }
    @Published private(set) var selected = ReadingVoice.selected
    var choices: [ReadingVoice] { ReadingVoice.installed }
    static let voiceSetup = "MBoard → အသံထွက်ဖတ်ပြခြင်း တွင် နှစ်သက်ရာအသံကို ရွေးချယ်ပြီး ဒေါင်းလုဒ်လုပ်ပါ။"

    func choose(_ choice: ReadingVoice, text: String, current: @escaping () -> Bool, prepare: @escaping () async -> Void) {
        language = "my"
        guard choice.select() else { stop("Couldn’t select this voice."); return }
        close()
        selected = choice
        preview(text, current: current, prepare: prepare)
    }

    @Published private(set) var status = ""
    @Published private(set) var active = false
    @Published private(set) var paused = false
    @Published private(set) var sectionProgress: String?
    @Published var rate: Float = 1 {
        didSet { output?.rate = rate; wakeProducer(); _ = updateSystemRate() }
    }
    private let makeRenderer: (URL) -> SpeechRendering?
    private var renderer: SpeechRendering?
    private var output: SpeechOutput?
    private var setup: Task<Void, Never>?
    private var idle: Task<Void, Never>?
    private let idleTimeout: Duration
    private var task: Task<Void, Never>?
    private var synthesis: Task<Void, Never>?
    private var previewText: String?
    private var playGate: CheckedContinuation<Void, Never>?
    private var spaceGate: CheckedContinuation<Void, Never>?

    private func wakeProducer() {
        spaceGate?.resume()
        spaceGate = nil
    }

    var previewReady: Bool { playGate != nil }
    private var ownsSession = false
    private var interruption: NSObjectProtocol?
    private var route: NSObjectProtocol?
    private var initialOutputs = Set<String>()

    #if MSPEECH_LITE
    init(idleTimeout: Duration = .seconds(120)) {
        makeRenderer = { NativeSpeechRenderer(folder: $0) }
        self.idleTimeout = idleTimeout
    }
    #endif

    #if !MSPEECH_LITE || targetEnvironment(simulator)
    init(host: UIView, idleTimeout: Duration = .seconds(45)) {
        makeRenderer = { [weak host] folder in
            guard let host else { return nil }
            #if KEYBOARD_NATIVE
            if let cache = KeyboardVoiceCache.current {
                return KeyboardSpeechRenderer(host: host, folder: folder, cache: cache)
            }
            #endif
            return WebSpeechRenderer(in: host, folder: folder)
        }
        self.idleTimeout = idleTimeout
    }
    #endif

    static let preparing = "ခဏစောင့်ပါ..."
    static let reading = "အသံထွက်ဖတ်နေသည်"
    var isPreparing: Bool { active && !paused && status == Self.preparing }
    private static let memoryMessage = "Low keyboard memory. Try again."
    private var available: Int? {
        #if targetEnvironment(simulator)
        return nil
        #else
        return Int(os_proc_available_memory())
        #endif
    }

    // Let scheduled buffers finish under pressure before deciding whether
    // another allocation is safe. Never abandon a partial sentence to play it.
    private func makeRoom(for bytes: Int) async throws -> Bool {
        while true {
            try Task.checkCancellation()
            switch SpeechMemory.decision(available: available, needed: bytes, queued: output?.queued ?? 0) {
            case .proceed: return true
            case .drain: try await Task.sleep(nanoseconds: 50_000_000)
            case .stop:
                malloc_zone_pressure_relief(nil, 0)
                if SpeechMemory.decision(available: available, needed: bytes, queued: 0) == .proceed { return true }
                #if MSPEECH_LITE
                close("Low memory. Try again.")
                #else
                close(Self.memoryMessage)
                #endif
                return false
            }
        }
    }

    private func releaseWhenIdle() {
        idle?.cancel()
        guard !active, renderer != nil else { return }
        idle = Task { [weak self, idleTimeout] in
            try? await Task.sleep(for: idleTimeout)
            guard !Task.isCancelled, let self, !active else { return }
            close(status)
        }
    }

    func prewarm(prepare: @escaping () async -> Void) {
        guard setup == nil, let folder = selected?.folder else { return }
        setup = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await prepare()
            guard !Task.isCancelled, let self else { return }
            guard (try? await makeRoom(for: SpeechMemory.renderer)) == true else { return }
            renderer = makeRenderer(folder)
            #if MSPEECH_LITE
            if let native = renderer as? NativeSpeechRenderer { SavedAudioLibrary.shared.reader = native }
            #endif
            releaseWhenIdle()
        }
    }

    // Keep the same speech stream and Int16 reserve through the Play tap.
    // No audio session or player is needed to render the first sentence.
    func preview(_ text: String, current: @escaping () -> Bool, prepare: @escaping () async -> Void) {
        // A memory warning during the draft scan must not immediately trigger
        // another automatic load when the panel appears. Play can still retry.
        guard current(), !active, status.isEmpty else { return }
        if systemCode(text) != nil || selected?.folder == nil { close(); return }
        if previewText?.utf8.elementsEqual(text.utf8) == true { return }
        if previewText != nil { stop(discardReplay: true) }
        prewarm(prepare: prepare)
        guard text.contains(where: { !$0.isWhitespace }), ReadingLimit.keyboard.count(text) != nil,
              let parts = try? ReadingLimit.sections(text), !parts.isEmpty else { return }
        releaseWhenIdle()
        previewText = text
        render(parts, current: current)
    }

    func start(_ text: String, limit: ReadingLimit = .draft, savedNote: Bool = false, target: String? = nil,
               current: @escaping () -> Bool, prepare: @escaping () async -> Void) {
        guard current(), !active else { return }
        let choice = ReadingVoice.selected
        // WebKit can be reclaimed while the first sentence is waiting for Play.
        // A partial reserve is only usable with its original live stream.
        if choice != selected || renderer?.failed == true { close(); selected = choice }
        if let previewText, !previewText.utf8.elementsEqual(text.utf8) { stop(discardReplay: true) }
        guard savedNote || limit.count(text) != nil,
              let parts = try? ReadingLimit.sections(text), !parts.isEmpty else {
            status = limit.message
            return
        }
        if let code = target ?? systemCode(text), code != "my" {
            let preferred = target == "en" ? SystemReading.voice("en-US") : nil
            if let speaker = preferred ?? SystemReading.voice(code) {
                speak(text, parts: parts, speaker: speaker, englishTranslation: target == "en", current: current, prepare: prepare)
                return
            }
            if target != "en" {
                stop("Install a \(SystemReading.name(code)) voice in Settings → Accessibility → Read & Speak → Voices.")
                return
            }
        }
        guard choice != nil else { close(Self.voiceSetup); return }
        #if DEBUG && SPEECH_METRICS && !MSPEECH_LITE
        print("Speech play", Date.timeIntervalSinceReferenceDate)
        #endif
        idle?.cancel()
        active = true
        status = Self.preparing
        observeAudioChanges()
        if previewText != nil {
            resumePreview()
            return
        }
        prewarm(prepare: prepare)
        render(parts, current: current)
    }

    private func resumePreview() {
        previewText = nil
        playGate?.resume()
        playGate = nil
    }

    private func render(_ parts: [String], current: @escaping () -> Bool) {
        task = Task { [weak self] in
            await self?.setup?.value
            guard let self, !Task.isCancelled else { return }
            guard current(), let renderer else { close(); return }
            // Synthesis and the player advance independently. Coalesce wakeups,
            // never audio. Only the main actor touches the reserve and player.
            let (changes, signal) = AsyncThrowingStream<Void, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
            var reserve = SpeechReserve()
            var finished = false
            synthesis = Task { @MainActor [self] in
                do {
                    var producedAudio = false
                    for (index, part) in parts.enumerated() {
                        var input: String? = part
                        while true {
                            // A short thermal budget must still allow startup and recovery.
                            while self.paused || (reserve.full(seconds: self.lookAheadSeconds) &&
                                reserve.ready(rate: self.rate, playing: (self.output?.queued ?? 0) > 0)) {
                                try Task.checkCancellation()
                                await withCheckedContinuation { self.spaceGate = $0 }
                                try Task.checkCancellation()
                            }
                            #if KEYBOARD_NATIVE
                            let supportsWide = (renderer as? KeyboardSpeechRenderer)?.native != true
                            #else
                            let supportsWide = true
                            #endif
                            let wide = supportsWide && (self.output?.queued ?? 0) > 0 && SpeechRenderer.wideWindows &&
                                SpeechMemory.decision(available: self.available, needed: 2 * SpeechMemory.window,
                                                      queued: 0) == .proceed
                            guard try await self.makeRoom(for: SpeechMemory.window * (wide ? 2 : 1)) else { return }
                            if parts.count > 1 && input != nil {
                                self.sectionProgress = "\(index + 1) / \(parts.count)"
                            }
                            let window = try await renderer.next(input, wide: wide)
                            try Task.checkCancellation()
                            guard current() else { self.close(); return }
                            if let window {
                                input = nil
                                producedAudio = true
                                reserve.append(window.pcm, phraseEnd: window.phraseEnd,
                                               sentenceEnd: window.sentenceEnd, renderSeconds: window.renderSeconds)
                            } else {
                                reserve.finish()
                                if index == parts.count - 1 && !producedAudio {
                                    self.stop(self.active ? "Enter Burmese or English text." : "")
                                    return
                                }
                            }
                            if !self.active {
                                self.releaseWhenIdle()
                                guard reserve.hasSentence else {
                                    if window == nil { break }
                                    continue
                                }
                                await withCheckedContinuation { self.playGate = $0 }
                                try Task.checkCancellation()
                                guard self.active, current() else { self.close(); return }
                            }
                            signal.yield()
                            if window == nil { break }
                        }
                    }
                    finished = true
                    signal.yield()
                } catch { signal.finish(throwing: error) }
            }
            defer { signal.finish() }
            do {
                for try await _ in changes {
                    try Task.checkCancellation()
                    guard current() else { close(); return }
                    while (output?.queued ?? 0) < 2 {
                        let playing = (output?.queued ?? 0) > 0
                        if finished && !reserve.hasSentence {
                            if !playing { stop(); return }
                            break
                        }
                        guard finished || reserve.ready(rate: rate, playing: playing) else {
                            if !playing && !paused {
                                status = Self.preparing
                                wakeProducer()
                            }
                            break
                        }
                        let conversion = reserve.conversionBytes
                        if !ownsSession {
                            guard try await makeRoom(for: conversion + SpeechMemory.engine) else { return }
                            try await beginSession()
                            try Task.checkCancellation()
                            guard current() else { close(); return }
                            output = try SpeechOutput(rate: rate)
                            output?.onSpace = { signal.yield() }
                        }
                        guard try await makeRoom(for: conversion) else { return }
                        guard current() else { close(); return }
                        try output?.enqueue(reserve.take(), paused: paused)
                        wakeProducer()
                        if !paused { status = Self.reading }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                close(active ? "Couldn’t play speech. Try again." : "")
            }
        }
    }

    private var lookAheadSeconds: Int {
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical: return 5
        default: break
        }
        #if MSPEECH_LITE
        return 30
        #else
        return 15
        #endif
    }

    private func beginSession() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers])
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            // Stop can arrive while activation is in flight. Submit deactivation
            // from Stop in tap order, never from a late activation callback.
            ownsSession = true
            guard try await session.activate(options: []) else { throw SpeechRenderer.Failure.generation }
        } else {
            try session.setActive(true)
            ownsSession = true
        }
        #else
        try session.setActive(true)
        ownsSession = true
        #endif
        // An inactive session may have missed the route change notification.
        let outputs = Set(session.currentRoute.outputs.map(\.uid))
        guard initialOutputs.isEmpty || initialOutputs.isSubset(of: outputs) else {
            throw SpeechRenderer.Failure.generation
        }
    }

    // The user can disconnect headphones during the initial render, before
    // we activate the playback session. Never let that read start on speaker.
    private func observeAudioChanges() {
        let session = AVAudioSession.sharedInstance()
        initialOutputs = Set(session.currentRoute.outputs.map(\.uid))
        let center = NotificationCenter.default
        interruption = center.addObserver(forName: AVAudioSession.interruptionNotification,
                                          object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        route = center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                   object: session, queue: .main) { [weak self] note in
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                MainActor.assumeIsolated { self?.stop() }
            }
        }
    }

    func togglePause() {
        guard active else { return }
        paused.toggle()
        if let synth {
            if paused { synth.pauseSpeaking(at: .immediate) } else if !updateSystemRate() { synth.continueSpeaking() }
            status = paused ? "Paused" : Self.reading
            return
        }
        output?.setPaused(paused)
        if !paused { wakeProducer() }
        status = paused ? "Paused" : ((output?.queued ?? 0) == 0 ? Self.preparing : Self.reading)
    }

    func close(_ message: String = "") {
        idle?.cancel()
        idle = nil
        setup?.cancel()
        setup = nil
        renderer?.close()
        renderer = nil
        stop(message)
    }

    func stop(_ message: String = "", discardReplay: Bool = false) {
        synth?.delegate = nil
        synth?.stopSpeaking(at: .immediate)
        synth = nil
        spoken = nil
        remainingSpeech = []
        sectionProgress = nil
        synthesis?.cancel()
        synthesis = nil
        wakeProducer()
        task?.cancel()
        task = nil
        resumePreview()
        renderer?.stopStream(discardReplay: discardReplay)
        #if !MSPEECH_LITE || targetEnvironment(simulator)
        // Stop during setup also cancels the watchdog and any pending retry.
        if renderer == nil || renderer?.failed == true {
            setup?.cancel()
            renderer = nil
            setup = nil
        }
        #endif
        output?.stop()
        output = nil
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        if let route { NotificationCenter.default.removeObserver(route) }
        interruption = nil
        route = nil
        initialOutputs.removeAll()
        if ownsSession { endSession() }
        active = false
        paused = false
        status = message
        releaseWhenIdle()
    }

    private func endSession() {
        ownsSession = false
        let session = AVAudioSession.sharedInstance()
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            session.deactivate(options: [.notifyOthersOnDeactivation]) { _, _ in }
            return
        }
        #endif
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Keep progress separate from the text so VoiceOver reads the message once.
struct SpeechPreparationLabel: View {
    var color: Color = .accentColor

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(color).accessibilityHidden(true)
            Text(ReadAloud.preparing).fontWeight(.semibold)
        }
        .foregroundStyle(color)
        .padding(.vertical, 6)
    }
}

struct SpeechIconStyle: ButtonStyle {
    static let diameter: CGFloat = 44
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(primary ? .white : Color.accentColor)
            .frame(width: Self.diameter, height: Self.diameter)
            .background(primary ? Color.accentColor : Color(uiColor: .tertiarySystemFill), in: Circle())
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
    }
}

struct SaveAudioButton: View {
    let text: String
    let voice: ReadingVoice
    let speed: Float
    var limit: ReadingLimit = .reader
    var writable = true
    var current: () -> Bool = { true }
    @Binding var error: String?
    @Binding var saved: SavedAudio?

    var body: some View {
        let done = saved?.voice == voice && saved?.speed == speed && saved?.text.utf8.elementsEqual(text.utf8) == true
        Button {
            guard current(), !done else { return }
            guard writable else {
                error = "Save Audio requires Allow Full Access."
                return
            }
            let item = SavedAudio(text: text, voice: voice, speed: speed)
            do {
                try SavedAudioStore().save(item)
                saved = item
                error = nil
                UIAccessibility.post(notification: .announcement, argument: "Saved to Saved Audio")
                #if MSPEECH_LITE
                SavedAudioLibrary.shared.refresh()
                #else
                notify_post(SavedAudioStore.changes)
                #endif
            } catch {
                self.error = "Couldn’t save audio. Try again."
            }
        } label: {
            Label(done ? "Saved" : "Save Audio", systemImage: done ? "checkmark" : "arrow.down.to.line")
                .font(.system(size: 20, weight: .semibold))
        }
        .buttonStyle(SpeechIconStyle())
        .accessibilityIdentifier("saveAudio")
        .accessibilityHint(done ? "" : "Save the text, voice and speed. MBoard prepares the audio later.")
        .disabled(text.allSatisfy(\.isWhitespace) || text.utf8.contains(0) || limit.count(text) == nil)
        #if MSPEECH_LITE
        .onReceive(NotificationCenter.default.publisher(for: SavedAudioLibrary.deleted)) { event in
            if let saved, let removed = event.object as? Set<UUID>, removed.contains(saved.id) { self.saved = nil }
        }
        #endif
        .onChange(of: text) { _ in saved = nil; error = nil }
        .onChange(of: voice) { _ in saved = nil; error = nil }
        .onChange(of: speed) { _ in saved = nil; error = nil }
    }
}

#if !MSPEECH_LITE
private struct VoiceSetupCard: View {
    @ScaledMetric(relativeTo: .subheadline) private var leading: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: leading * 1.5) {
            Label {
                Text("အသံ Model ဒေါင်းလုဒ်လုပ်ပါ")
            } icon: {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(.blue)
            }
            .font(.callout.weight(.semibold))
            Text(ReadAloud.voiceSetup).font(.subheadline)
        }
        .lineSpacing(leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 2 * leading)
        .background(.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("voiceSetup")
    }
}

struct SpeechPanel: View {
    @ScaledMetric(relativeTo: .subheadline) private var compactSize: CGFloat = 14
    @ScaledMetric(relativeTo: .subheadline) private var setupGap: CGFloat = 24
    @State private var pasteRequest = PreviewPaste()
    @State private var pasted = false
    @State var text: String
    @ObservedObject var voice: ReadAloud
    let fullAccess: Bool
    let current: () -> Bool
    let prepare: () async -> Void
    let requestExpansion: () -> Void

    @ViewBuilder private func heading(_ idle: String) -> some View {
        if voice.isPreparing {
            SpeechPreparationLabel()
        } else {
            Text(voice.active ? voice.status : idle)
                .padding(.vertical, voice.active ? 6 : 0)
        }
    }

    var body: some View {
        let limit: ReadingLimit = pasted ? .keyboard : .draft
        let count = limit.count(text) ?? 0
        let compact = count > 48 || text.split(whereSeparator: \.isNewline).count >= 3
        let systemCode = voice.systemCode(text)
        let needsVoice = voice.selected == nil && systemCode == nil
        VStack(spacing: 0) {
            VStack(spacing: needsVoice ? 4 : 1) {
                let title = systemCode.map(SystemReading.name) ?? voice.selected?.name ?? "အသံရွေးရန်"
                    Menu {
                        voice.languageOptions()
                        ForEach(voice.choices) { choice in
                            Button {
                                if current() { voice.choose(choice, text: text, current: current, prepare: prepare) }
                            } label: {
                                if choice.name == title { Label(choice.name, systemImage: "checkmark") }
                                else { Text(choice.name) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            heading(title)
                            Image(systemName: "chevron.down").font(.caption)
                        }.font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    }.accessibilityLabel("Voice, " + title)
                        .accessibilityValue(voice.status)
                        .accessibilityIdentifier("speechVoice")
                Text(verbatim: count.formatted() + " / " + limit.units.formatted())
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityIdentifier("speechCount")
            }
            .padding(.horizontal, 80)
            .frame(maxWidth: .infinity, minHeight: TranslationButton.headerButtonSize)
            .overlay(alignment: .trailing) {
                paste.padding(.trailing, TranslationButton.headerSideInset)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: needsVoice ? setupGap : 8) {
                    if !voice.active && !voice.status.isEmpty && voice.status != ReadAloud.voiceSetup {
                        Text(voice.status).font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("speechNotice")
                    }
                    if needsVoice {
                        VoiceSetupCard().onAppear(perform: requestExpansion)
                    }
                    if !text.isEmpty {
                        Text(verbatim: text)
                            .font(compact ? .system(size: compactSize) : .body)
                            .lineSpacing(compact ? 3 : 5)
                    } else if needsVoice && voice.status.isEmpty {
                        pasteHint
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6).padding(.bottom, 18)
            }
            .id(!voice.active && !voice.status.isEmpty ? voice.status : text)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.91),
                                         .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .overlay {
                if text.isEmpty && voice.status.isEmpty && !needsVoice {
                    pasteHint
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            SpeechControls(text: text, voice: voice, current: current, prepare: prepare,
                           limit: limit, writable: fullAccess, needsVoice: needsVoice)
        }
        .onAppear { voice.preview(text, current: current, prepare: prepare) }
        .padding(.top, TranslationButton.headerTopInset).padding(.bottom, 10)
    }

    private var pasteHint: some View {
        Text("အသံထွက်ဖတ်ရန် စာကူးထည့်ပါ။")
            .font(.subheadline).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).lineSpacing(6)
            .frame(maxWidth: .infinity)
    }

    private var paste: some View {
        Group {
            if fullAccess {
                PasteButton(supportedContentTypes: [.plainText]) { providers in
                    guard current() else { return }
                    pasteRequest.load(providers) { value in
                        guard current() else { return }
                        guard let value, !value.utf8.contains(0), value.contains(where: { !$0.isWhitespace }) else {
                            voice.stop("No readable text to paste")
                            return
                        }
                        guard ReadingLimit.keyboard.count(value) != nil else {
                            voice.stop(ReadingLimit.keyboard.message)
                            return
                        }
                        voice.stop()
                        pasted = true
                        text = value
                        voice.preview(value, current: current, prepare: prepare)
                    }
                }
                .onDisappear { pasteRequest.cancel() }
            } else {
                Button { voice.stop("Paste requires Allow Full Access.") } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }.buttonStyle(.bordered)
            }
        }
        .buttonBorderShape(.capsule).labelStyle(.iconOnly).controlSize(.large)
        .accessibilityLabel("Paste").accessibilityIdentifier("speechPaste")
    }
}

struct SpeechControls: View {
    let text: String
    var playTitle = "Read Aloud"
    @ObservedObject var voice: ReadAloud
    let current: () -> Bool
    let prepare: () async -> Void

    var limit: ReadingLimit = .draft
    var writable = true
    var needsVoice = false
    @State private var saveError: String?
    @State private var saved: SavedAudio?

    var body: some View {
        if let saveError {
            Text(saveError).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("saveAudioError")
                .task {
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { self.saveError = nil }
                }
        }
        GeometryReader { area in
            let row = Metrics(width: area.size.width)
            HStack(spacing: row.gap) {
                Picker("Playback speed", selection: $voice.rate) {
                    ForEach([Float(0.8), 1, 1.2], id: \.self) { speed in
                        Text(String(format: "%g×", speed)).tag(speed)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(row.speedWidth < 165 ? .regular : .large)
                .frame(width: row.speedWidth)
                .accessibilityIdentifier("speechSpeed")
                Spacer(minLength: 0)
                if voice.active {
                    Button { voice.togglePause() } label: {
                        Label(voice.paused ? "Resume" : "Pause", systemImage: voice.paused ? "play.fill" : "pause.fill")
                    }.buttonStyle(SpeechIconStyle(primary: true)).accessibilityIdentifier("speechPause")
                    Button { voice.stop() } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }.buttonStyle(SpeechIconStyle()).accessibilityIdentifier("speechStop")
                } else {
                    Button { voice.start(text, limit: limit, current: current, prepare: prepare) } label: {
                        Label(playTitle, systemImage: "play.fill")
                    }.buttonStyle(SpeechIconStyle(primary: true)).accessibilityIdentifier("speechPlay")
                        .disabled(needsVoice || text.allSatisfy(\.isWhitespace))
                }
                if voice.systemCode(text) == nil, let selected = voice.selected {
                    SaveAudioButton(text: text, voice: selected, speed: voice.rate, limit: limit, writable: writable,
                                    current: current, error: $saveError, saved: $saved)
                }
            }
            .padding(.horizontal, row.inset)
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 512 : .infinity)
        .frame(height: 48)
        .onDisappear { voice.close() }
    }

    // Reserve Stop's space even before Play so speed and Save stay put.
    struct Metrics {
        let gap, inset, speedWidth: CGFloat

        init(width: CGFloat) {
            gap = min(12, max(4, ((width - 280) / 8).rounded(.down)))
            inset = max(8, gap)
            speedWidth = min(178, max(0, width - 2 * inset - 4 * gap - 3 * SpeechIconStyle.diameter))
        }
    }
}
#endif
