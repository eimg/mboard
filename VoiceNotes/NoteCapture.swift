import Accelerate
import AVFoundation

/// One capture per tap. The audio callback appends while recognition reads snapshots.
final class NoteCapture: @unchecked Sendable {
    private let lock = NSLock()
    let rate: Double
    let retention: RecordingRetention
    let original: OriginalAudioStream?
    private var samples: [Float] = []
    private var voicedFrames = 0
    private var lastPreviewVoice = 0
    private var lastVoice = 0
    private var ended = false
    private var meterPeak: Float = 0
    private var inputChannel = 0
    private var levels = SpeechLevels()

    struct Section {
        let audio: Utterance
        let elapsed: TimeInterval
        let paragraph: Bool
        let continuous: Bool
        var final = false
    }

    private var activeFrames = 0
    private var quietFrames = 0
    let continuous: Bool
    private var paused = false
    private var skipStart = 0
    private var paragraph = false
    private var sectionCount = 0
    private var overloaded = false
    private let pipe = AsyncStream<Section>.makeStream(bufferingPolicy: .bufferingOldest(8))
    var sections: AsyncStream<Section> { pipe.stream }
    var elapsed: TimeInterval { lock.withLock { Double(activeFrames) / rate } }
    var completed: Int { lock.withLock { sectionCount } }
    var backedUp: Bool { lock.withLock { overloaded } }

    init(rate: Double, continuous: Bool = false, retention: RecordingRetention = .selected()) {
        self.retention = retention
        original = retention == .off ? nil : OriginalAudioStream()
        self.continuous = continuous
        self.rate = rate
        samples.reserveCapacity(Int(rate * 20))
    }

    private var hasVoice: Bool { Double(voicedFrames) >= rate * 0.12 }

    func setPaused(_ value: Bool) {
        lock.withLock {
            guard continuous, !ended else { return }
            paused = value
            levels = SpeechLevels()
            if value {
                flush()
                paragraph = true
                meterPeak = 0
            }
        }
    }

    // Only transfer ownership of a completed window here. Disk I/O and inference
    // run independently, and the callback never waits for either.
    private func flush(forced: Bool = false, final: Bool = false) {
        let context = forced ? Int(rate * 0.4) : 0
        if hasVoice || skipStart > 0 {
            let audio = Utterance(mono: samples, sampleRate: rate, skipStart: skipStart, skipEnd: context)
            let part = Section(audio: audio, elapsed: Double(activeFrames) / rate,
                               paragraph: paragraph, continuous: continuous, final: final)
            if case .dropped = pipe.continuation.yield(part) {
                overloaded = true
                ended = true
                return
            }
            sectionCount += 1
        }
        samples = forced ? Array(samples.suffix(context * 2)) : []
        samples.reserveCapacity(Int(rate * 17))
        skipStart = context
        voicedFrames = 0
        lastVoice = 0
        lastPreviewVoice = 0
        paragraph = false
    }

    /// Returns true exactly once when automatic dictation ends or the writer stalls.
    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        guard let channels = buffer.floatChannelData else { return false }
        lock.lock()
        defer { lock.unlock() }
        let length = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard !ended, !paused, length > 0, channelCount > 0 else { return false }
        let stride = buffer.stride
        func level(of channel: Int) -> Float {
            var rms: Float = 0
            vDSP_rmsqv(channels[channel], stride, &rms, vDSP_Length(length))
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
        let input = channels[inputChannel]
        meterPeak = max(meterPeak, rms)
        var offset = 0
        while offset < length && !ended {
            let count = min(length - offset, Int(rate * 16) - samples.count)
            if stride == 1 {
                samples.append(contentsOf: UnsafeBufferPointer(start: input + offset, count: count))
            } else {
                for frame in offset..<(offset + count) { samples.append(input[frame * stride]) }
            }
            activeFrames += count
            offset += count
            if levels.detectsSpeech(rms, seconds: Double(count) / rate) {
                if quietFrames >= Int(rate * 1.2) { paragraph = true }
                voicedFrames += count
                lastVoice = samples.count
                quietFrames = 0
            } else {
                quietFrames += count
            }
            if !continuous && (hasVoice || sectionCount > 0) && quietFrames >= Int(rate * 1.7) {
                ended = true
            } else if !continuous && !hasVoice && sectionCount == 0 && activeFrames >= Int(rate * 6) {
                ended = true
            } else if samples.count >= Int(rate * 16) {
                flush(forced: hasVoice && quietFrames < Int(rate * 0.2))
            } else if (hasVoice || skipStart > 0) &&
                        ((continuous && quietFrames >= Int(rate * 0.7)) ||
                         (samples.count >= Int(rate * 10) && quietFrames >= Int(rate * 0.25))) {
                flush()
            } else if continuous && !hasVoice && skipStart == 0 && samples.count >= Int(rate * 1.0) {
                // Preserve the onset after a long silence, without retaining minutes of quiet.
                samples.removeFirst(samples.count - Int(rate * 0.3))
                voicedFrames = max(0, min(voicedFrames, samples.count - quietFrames))
                lastVoice = max(0, samples.count - quietFrames)
            }
        }
        if offset > 0 { original?.append(input, count: offset, stride: stride) }
        return ended
    }

    func closeStream() {
        lock.withLock {
            ended = true
            if !overloaded { flush(final: true) }
            original?.finish()
            pipe.continuation.finish()
        }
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
        return Utterance(mono: snapshot, sampleRate: rate, skipStart: skipStart)
    }

    func finish() -> Utterance? {
        lock.lock()
        defer { lock.unlock() }
        ended = true
        guard hasVoice else { samples.removeAll(); return nil }
        return Utterance(mono: samples, sampleRate: rate)
    }
}
