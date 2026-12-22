import Foundation

/// Estimates are in bytes of additional keyboard footprint. WebContent has
/// its own process. Available memory can still change after each check.
enum SpeechMemory {
    private static let mib = 1 << 20
    static let reserve = 8 * mib
    static let renderer = 2 * mib
    // Base64 bridge, decoded PCM, and potential growth of the sentence buffer.
    static let window = 2 * mib
    static let engine = 2 * mib

    static func conversion(pcmBytes: Int) -> Int {
        // Float32 playback and allocation overhead for one completed sentence.
        2 * pcmBytes + mib
    }

    enum Decision { case proceed, drain, stop }

    static func decision(available: Int?, needed: Int, queued: Int) -> Decision {
        if let available, available < reserve + needed {
            return queued > 0 ? .drain : .stop
        }
        return .proceed
    }
}

/// Only complete sentences leave the reserve. Keep their Int16 data separate
/// so converting the next buffer never copies the rest of the look-ahead.
struct SpeechReserve {
    private var completed = [Data]()
    private var partial = Data()
    private(set) var bytes = 0
    private var renderedSeconds = 0.0
    private var audioSeconds = 0.0
    private static let bytesPerSecond = 48_000

    var hasSentence: Bool { !completed.isEmpty }
    var conversionBytes: Int { SpeechMemory.conversion(pcmBytes: completed.first?.count ?? 0) }

    // A full reserve must always contain something the player can drain.
    func full(seconds: Int) -> Bool {
        hasSentence && bytes >= seconds * Self.bytesPerSecond
    }

    mutating func append(_ pcm: Data, phraseEnd: Bool, sentenceEnd: Bool, renderSeconds: Double) {
        partial.append(pcm)
        bytes += pcm.count
        audioSeconds += Double(pcm.count) / Double(Self.bytesPerSecond)
        renderedSeconds += renderSeconds
        if sentenceEnd || (phraseEnd && partial.count >= 12 * Self.bytesPerSecond)
            || partial.count >= 20 * Self.bytesPerSecond {
            finish()
        }
    }

    mutating func finish() {
        guard !partial.isEmpty else { return }
        completed.append(partial)
        partial = Data()
    }

    func ready(rate: Float, playing: Bool) -> Bool {
        guard hasSentence else { return false }
        if playing { return true }
        let cost = renderedSeconds / audioSeconds * Double(rate)
        let target = min(8.5, max(3.2, 4.4 * cost + 0.8))
        return Double(bytes) / Double(Self.bytesPerSecond) >= target
    }

    mutating func take() -> Data {
        let audio = completed.removeFirst()
        bytes -= audio.count
        return audio
    }
}
