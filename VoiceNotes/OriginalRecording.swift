import AVFoundation

enum RecordingRetention: String, CaseIterable {
    case off, week, month, forever

    static let key = "originalRecordingRetention"
    static let defaultValue: Self = .forever

    static let preferences: UserDefaults = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MSPEECH_UI_TEST_TRANSCRIPTS"] != nil {
            return UserDefaults(suiteName: "MBoard.Lite.UITests")!
        }
        #endif
        return .standard
    }()

    static func selected(in defaults: UserDefaults = preferences) -> Self {
        guard let saved = defaults.object(forKey: key) else { return defaultValue }
        guard let value = saved as? String else { return .off }
        return Self(rawValue: value) ?? .off
    }

    var title: String {
        switch self {
        case .off: return "Off"
        case .week: return "7 days"
        case .month: return "30 days"
        case .forever: return "Until I delete them"
        }
    }

    func expiration(from date: Date) -> Date? {
        switch self {
        case .week: return date.addingTimeInterval(7 * 86400)
        case .month: return date.addingTimeInterval(30 * 86400)
        default: return nil
        }
    }
}

struct OriginalRecording: Codable, Equatable {
    struct Section: Codable, Equatable {
        let start, end: TimeInterval
        let paragraph: Bool

        // ASR windows may overlap or omit quiet stretches. Map their unique
        // frames onto the active microphone clock, which excludes pauses.
        init(_ part: NoteCapture.Section, paragraph: Bool) {
            let audio = part.audio
            start = max(0, part.elapsed - Double(audio.mono.count - audio.skipStart) / audio.sampleRate)
            end = part.elapsed - Double(audio.skipEnd) / audio.sampleRate
            self.paragraph = paragraph
        }
    }

    let expires: Date?
    let sections: [Section]

    var paragraphs: [TimeInterval] {
        sections.filter(\.paragraph).map(\.start)
    }
}

extension OriginalRecording {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        expires = try fields.decodeIfPresent(Date.self, forKey: .expires)
        // Timing is optional for playback. A broken index must not lock the
        // whole history, erase the audio, or shift subsequent paragraph links.
        guard let decoded = try? fields.decode([Section].self, forKey: .sections) else {
            sections = []
            return
        }
        var previousEnd = 0.0
        for section in decoded {
            // Adjacent boundaries can differ by floating-point roundoff.
            guard section.start >= 0, section.start + 0.000001 >= previousEnd,
                  section.end > section.start, section.end - section.start <= 17 else {
                sections = []
                return
            }
            previousEnd = section.end
        }
        sections = decoded
    }
}

extension TranscriptStore {
    var recordings: URL { file.deletingLastPathComponent().appendingPathComponent("Recordings", isDirectory: true) }

    func recordingURL(_ id: UUID) -> URL {
        recordings.appendingPathComponent(id.uuidString).appendingPathExtension("m4a")
    }

    func removeRecording(_ id: UUID) throws {
        do { try FileManager.default.removeItem(at: recordingURL(id)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }

    // Called before any new capture. A crash may have left a partial M4A,
    // or the user may have restored a text backup without the local audio.
    func reconcileRecordings(_ catalog: inout Catalog) throws {
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: recordings, includingPropertiesForKeys: nil) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { files = [] }
        let names = Set(files.map(\.lastPathComponent))
        var linked = Set<String>()
        var missing = Set<UUID>()
        let now = Date()
        for (id, expiry) in catalog.recordings {
            let name = recordingURL(id).lastPathComponent
            if !names.contains(name) {
                missing.insert(id)
            } else {
                linked.insert(name)
                if let expiry, expiry <= now {
                    try removeRecording(id)
                    missing.insert(id)
                }
            }
        }
        try detachAudio(missing)
        for id in missing { catalog.recordings.removeValue(forKey: id) }
        for url in files where url.pathExtension == "m4a" && !linked.contains(url.lastPathComponent) {
            guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else { continue }
            try FileManager.default.removeItem(at: url)
        }
    }
}

/// The tap supplies only the selected channel. Encoding is independent of
/// recognition, so a slow model can't delay writing or duplicate speech.
final class OriginalAudioStream {
    private let pipe = AsyncThrowingStream<[Float], Error>.makeStream(bufferingPolicy: .bufferingOldest(256))

    func append(_ input: UnsafePointer<Float>, count: Int, stride: Int) {
        let frames = stride == 1 ? Array(UnsafeBufferPointer(start: input, count: count))
                                 : (0..<count).map { input[$0 * stride] }
        if case .dropped = pipe.continuation.yield(frames) {
            pipe.continuation.finish(throwing: CocoaError(.fileWriteUnknown))
        }
    }

    func finish() { pipe.continuation.finish() }

    func write(to store: TranscriptStore, id: UUID, rate: Double) async -> Bool {
        do {
            var directory = store.recordings
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            let url = store.recordingURL(id)
            let written = try await encode(url, rate: rate)
            let result = try AVAudioFile(forReading: url)
            guard written > 0, result.length >= written else { throw CocoaError(.fileReadCorruptFile) }
            return true
        } catch {
            finish()
            try? store.removeRecording(id)
            return false
        }
    }

    private func encode(_ url: URL, rate: Double) async throws -> AVAudioFramePosition {
        var written: AVAudioFramePosition = 0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        for try await frames in pipe.stream {
            guard !frames.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                frameCapacity: AVAudioFrameCount(frames.count)) else { throw CocoaError(.fileWriteUnknown) }
            buffer.frameLength = buffer.frameCapacity
            frames.withUnsafeBufferPointer {
                buffer.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count)
            }
            try file.write(from: buffer)
            written += AVAudioFramePosition(frames.count)
        }
        return written
    }
}
