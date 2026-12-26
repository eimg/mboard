import Accelerate
import AVFoundation

/// One capture per tap. The audio callback appends while recognition reads snapshots.
final class SpeechCapture: @unchecked Sendable {
    private let lock = NSLock()
    let rate: Double
    let waitsForSpeech: Bool
    private var samples: [Float] = []
    private var voicedFrames = 0
    private var speechBegan: Date?
    private var lastPreviewVoice = 0
    private var lastVoice = 0
    private var ended = false
    private var meterPeak: Float = 0
    private var inputChannel = 0
    private var levels = SpeechLevels()

    init(rate: Double, waitsForSpeech: Bool = false) {
        self.rate = rate
        self.waitsForSpeech = waitsForSpeech
        samples.reserveCapacity(Int(rate * 20))
    }

    private var hasVoice: Bool { Double(voicedFrames) >= rate * 0.12 }

    /// Returns true exactly once when silence or the length limit ends the phrase.
    func append(_ buffer: AVAudioPCMBuffer, from offset: Int = 0, spill: SpeechCapture? = nil) -> Bool {
        guard let channels = buffer.floatChannelData else { return false }
        lock.lock()
        defer { lock.unlock() }
        let length = min(Int(buffer.frameLength) - offset, Int(rate * 20) - samples.count)
        let channelCount = Int(buffer.format.channelCount)
        guard !ended, length > 0, channelCount > 0 else { return false }
        let stride = buffer.stride
        func level(of channel: Int) -> Float {
            var rms: Float = 0
            vDSP_rmsqv(channels[channel] + offset * stride, stride, &rms, vDSP_Length(length))
            return rms
        }
        if inputChannel >= channelCount { inputChannel = 0 }
        var rms = level(of: inputChannel)
        // Keep using the same mic while it has voice. A USB interface may carry speech on another input.
        if channelCount > 1 && rms <= levels.threshold {
            let previous = inputChannel
            for channel in 0..<channelCount where channel != previous {
                let candidate = level(of: channel)
                if candidate > rms {
                    inputChannel = channel
                    rms = candidate
                }
            }
        }
        let input = channels[inputChannel] + offset * stride
        if stride == 1 {
            samples.append(contentsOf: UnsafeBufferPointer(start: input, count: length))
        } else {
            for frame in 0..<length { samples.append(input[frame * stride]) }
        }
        meterPeak = max(meterPeak, rms)
        if levels.detectsSpeech(rms, seconds: Double(length) / rate) {
            voicedFrames += length
            lastVoice = samples.count
            if waitsForSpeech && speechBegan == nil && hasVoice { speechBegan = Date() }
        }
        let quiet = samples.count - lastVoice
        if waitsForSpeech && !hasVoice && Double(quiet) >= rate * 0.5 {
            // Keep a short lead-in without filling a phrase with minutes of silence.
            samples.removeFirst(samples.count - Int(rate * 0.2))
            voicedFrames = 0
            lastVoice = 0
            return false
        }
        // Prefer a short pause near the continuous limit to cutting a word.
        let nearLimit = waitsForSpeech && Double(samples.count) >= rate * 16
        let finishedPhrase = hasVoice && Double(quiet) >= rate * (nearLimit ? 0.3 : 1.7)
        let stillWaiting = !waitsForSpeech && !hasVoice && Double(samples.count) >= rate * 6
        ended = finishedPhrase || stillWaiting || samples.count >= Int(rate * 20)
        if ended, offset + length < Int(buffer.frameLength) {
            _ = spill?.append(buffer, from: offset + length)
        }
        return ended
    }

    /// Bound the idle-time extension even if an audio route stops delivering buffers.
    var remainingPhraseTime: TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return speechBegan.map { $0.addingTimeInterval(20).timeIntervalSinceNow }
    }

    var reachedEndpoint: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ended
    }

    /// Read at display cadence. Preserve short peaks between reads, then let silence settle.
    func takeMeterLevel() -> CGFloat {
        lock.lock()
        let peak = meterPeak
        meterPeak = 0
        lock.unlock()
        guard peak > 0 else { return 0 }
        let decibels = 20 * log10(peak)
        return CGFloat(min(1, max(0, (decibels + 56) / 44)))
    }

    func nextPreview() -> Utterance? {
        lock.lock()
        defer { lock.unlock() }
        guard !ended, lastVoice > lastPreviewVoice, hasVoice,
              Double(samples.count) >= rate * 0.65 else { return nil }
        lastPreviewVoice = lastVoice
        // Own this copy so the next real-time append can reuse the capture's reserved storage.
        let snapshot = samples.withUnsafeBufferPointer { Array($0) }
        return Utterance(mono: snapshot, sampleRate: rate)
    }

    func finish() -> Utterance? {
        lock.lock()
        defer { lock.unlock() }
        ended = true
        guard hasVoice else { samples.removeAll(); return nil }
        return Utterance(mono: samples, sampleRate: rate)
    }
}
