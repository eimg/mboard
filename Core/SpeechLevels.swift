import Foundation

/// Per microphone session. Compare the input with its recent background
/// instead of requiring the same recording level on every microphone.
struct SpeechLevels {
    private var floor: Float?
    private var speaking = false
    private(set) var threshold: Float = 0.006

    mutating func detectsSpeech(_ rms: Float, seconds: Double) -> Bool {
        guard rms.isFinite, rms >= 0 else { return false }
        let background = floor ?? min(0.006, rms)
        // Use elapsed audio, since WebKit and native inputs deliver different
        // buffer sizes. Follow quieter rooms quickly and rising noise slowly.
        let timeConstant = rms < background ? 0.05 : 1.7
        let speed = Float(1 - exp(-seconds / timeConstant))
        floor = background + (min(rms, 0.006) - background) * speed
        let onset = max(0.0012, background * 2.5)
        threshold = speaking ? max(0.001, onset * 0.75) : onset
        speaking = rms > threshold
        return speaking
    }

    // One gain per recognition window. Leave normal peaks alone. Never apply
    // gain to stored originals, the input meter or the detector itself.
    private static let targetPeak: Float = 0.08

    static func gain(peak: Float) -> Float {
        guard peak > 0, peak < targetPeak else { return 1 }
        return min(8, targetPeak / peak)
    }

    static func recognitionPCM(_ pcm: Data) -> Data {
        pcm.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            let limit = Int(ceil(targetPeak * 32768))
            var peak = 0
            for value in samples {
                peak = max(peak, abs(Int(value)))
                if peak >= limit { return pcm }
            }
            let factor = gain(peak: Float(peak) / 32768)
            guard factor > 1 else { return pcm }
            var result = Data(count: pcm.count)
            result.withUnsafeMutableBytes { output in
                let amplified = output.bindMemory(to: Int16.self)
                for i in samples.indices { amplified[i] = Int16(Float(samples[i]) * factor) }
            }
            return result
        }
    }
}
