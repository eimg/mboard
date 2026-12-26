import Accelerate
import AVFoundation
import Foundation

struct SpeechProblem: LocalizedError {
    static let insufficientSpeech = SpeechProblem("မိုက်နားကပ်ပြောပါ။")
    static let tooShort = SpeechProblem("နည်းနည်းကြာကြာ ပြောပါ။")
    static let noTranscript = SpeechProblem("စာမပြောင်းနိုင်ပါ။")

    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// The hardware rate is preserved during capture. Convert once, off the audio thread.
struct Utterance {
    let mono: [Float]
    let sampleRate: Double
    // At a forced cut, both windows include context around the same boundary.
    var skipStart: Int = 0
    var skipEnd: Int = 0

    func modelInput() throws -> Data {
        let duration = Double(mono.count) / sampleRate
        guard sampleRate.isFinite, sampleRate > 0, duration >= 0.45, duration <= 21 else {
            throw SpeechProblem.tooShort
        }
        if sampleRate == 16_000 { return mono.withUnsafeBytes { Data($0) } }
        guard let source = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: source, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(mono.count)),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(ceil(duration * 16_000)) + 256)
        else { throw SpeechProblem("အသံကို ဖတ်၍ မရပါ။ ပြန်ပြောကြည့်ပါ။") }
        input.frameLength = input.frameCapacity
        mono.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .endOfStream; return nil }
            supplied = true
            state.pointee = .haveData
            return input
        }
        guard status != .error, output.frameLength > 0 else {
            throw SpeechProblem("အသံကို ဖတ်၍ မရပါ။ ပြန်ပြောကြည့်ပါ။")
        }
        return Data(bytes: output.floatChannelData![0], count: Int(output.frameLength) * MemoryLayout<Float>.size)
    }
}

actor Transcriber {
    static let shared = Transcriber()
    private let bundle: Bundle
    private var model: Recognizer?
    private var vocabulary: [Int: String] = [:]

    init(bundle: Bundle = .main) { self.bundle = bundle }

    func unload() {
        model = nil
        vocabulary.removeAll()
    }

    func syllables(in utterance: Utterance, keepLoaded: Bool = false) throws -> [String] {
        defer { if !keepLoaded { unload() } }
        try Task.checkCancellation()
        var samples = try utterance.modelInput()
        samples.withUnsafeMutableBytes { raw in
            let audio = raw.bindMemory(to: Float.self)
            guard let base = audio.baseAddress else { return }
            var peak: Float = 0
            vDSP_maxmgv(base, 1, &peak, vDSP_Length(audio.count))
            var gain = SpeechLevels.gain(peak: peak)
            if gain > 1 { vDSP_vsmul(base, 1, &gain, base, 1, vDSP_Length(audio.count)) }
        }
        if model == nil {
            guard let graph = bundle.url(forResource: "freococo", withExtension: "ort"),
                  let tokens = bundle.url(forResource: "vocab", withExtension: "json") else {
                throw SpeechProblem("အသံမှတ်သားစနစ်ကို ဖွင့်၍ မရပါ။")
            }
            let mapping = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: tokens))
            vocabulary = Dictionary(uniqueKeysWithValues: mapping.map { ($1, $0) })
            model = try Recognizer(model: graph.path)
        }
        guard let model else { throw SpeechProblem("အသံမှတ်သားစနစ်ကို ဖွင့်၍ မရပါ။") }
        try Task.checkCancellation()
        let frames = try model.frameIDs(forSamples: samples)
        var previous = -1
        var syllables: [String] = []
        let first = frames.count * utterance.skipStart / utterance.mono.count
        let end = frames.count - frames.count * utterance.skipEnd / utterance.mono.count
        for (index, frame) in frames.enumerated() {
            if index >= end { break }
            let id = frame.intValue
            defer { previous = id }
            if index >= first && id != previous && id != 0 {
                guard let token = vocabulary[id] else { throw SpeechProblem("အသံကို စာအဖြစ် ပြောင်း၍ မရပါ။") }
                syllables.append(id == 1 ? "\u{FFFD}" : token)
            }
        }
        guard !syllables.isEmpty else { throw SpeechProblem.noTranscript }
        return syllables
    }
}
