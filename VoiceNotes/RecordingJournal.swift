import Foundation

/// A private, short-lived queue for one in-progress note. Commit the text
/// before unlinking its input. Sequence numbers make crash replay idempotent.
struct RecordingJournal {
    struct InvalidCheckpoint: Error {}
    struct UnavailableAudio: Error {}

    struct Progress: Codable {
        var note: SavedTranscript
        var through = 0
        var incomplete = false
    }

    struct Item {
        let number: Int
        let file: URL?
        let memory: NoteCapture.Section?

        func read() async throws -> NoteCapture.Section {
            if let memory { return memory }
            guard let file else { throw CocoaError(.fileNoSuchFile) }
            guard let data = try? Data(contentsOf: file) else { throw UnavailableAudio() }
            let chunk = try PropertyListDecoder().decode(Chunk.self, from: data)
            let frames = chunk.samples.count / MemoryLayout<Float>.size
            guard chunk.rate.isFinite, (8000...384000).contains(chunk.rate),
                  chunk.elapsed >= 0, chunk.elapsed < Double(Int.max),
                  chunk.samples.count.isMultiple(of: MemoryLayout<Float>.size),
                  frames <= Int(chunk.rate * 16),
                  chunk.leading >= 0, chunk.leading < frames,
                  chunk.trailing >= 0, chunk.trailing < frames - chunk.leading else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var mono = [Float](repeating: 0, count: frames)
            _ = mono.withUnsafeMutableBytes { chunk.samples.copyBytes(to: $0) }
            let audio = Utterance(mono: mono, sampleRate: chunk.rate,
                                  skipStart: chunk.leading, skipEnd: chunk.trailing)
            return NoteCapture.Section(audio: audio, elapsed: chunk.elapsed,
                                         paragraph: chunk.paragraph, continuous: chunk.continuous)
        }
    }

    private struct Chunk: Codable {
        let rate: Double
        let samples: Data
        let leading, trailing: Int
        let elapsed: Double
        let paragraph, continuous: Bool
    }

    let directory: URL
    private var checkpoint: URL { directory.appendingPathComponent("progress.json") }
    private let protection: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    init(store: TranscriptStore) {
        directory = store.file.deletingLastPathComponent().appendingPathComponent("PendingSpeech", isDirectory: true)
    }

    func start(_ progress: Progress) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try JSONEncoder().encode(progress).write(to: checkpoint, options: protection)
    }

    func enqueue(_ part: NoteCapture.Section, number: Int) throws -> Item {
        let audio = part.audio
        let chunk = Chunk(rate: audio.sampleRate, samples: audio.mono.withUnsafeBytes { Data($0) },
                          leading: audio.skipStart, trailing: audio.skipEnd, elapsed: part.elapsed,
                          paragraph: part.paragraph, continuous: part.continuous)
        let url = directory.appendingPathComponent("\(number).audio")
        try PropertyListEncoder().encode(chunk).write(to: url, options: protection)
        return Item(number: number, file: url, memory: nil)
    }

    func commit(_ progress: Progress, removing item: Item) async throws {
        try JSONEncoder().encode(progress).write(to: checkpoint, options: protection)
        if let file = item.file { try FileManager.default.removeItem(at: file) }
    }

    func restore() throws -> (Progress, [Item])? {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        // A crash during directory creation can leave an empty folder. Never
        // let orphaned audio get mixed into a new recording on the next replay.
        guard files.contains(where: { $0.lastPathComponent == checkpoint.lastPathComponent }) else {
            if files.contains(where: { $0.pathExtension == "audio" }) { throw InvalidCheckpoint() }
            return nil
        }
        let data = try Data(contentsOf: checkpoint)
        guard let progress = try? JSONDecoder().decode(Progress.self, from: data),
              progress.through >= 0 else { throw InvalidCheckpoint() }
        let remaining: [Item] = files.compactMap { url in
            guard url.pathExtension == "audio", let number = Int(url.deletingPathExtension().lastPathComponent),
                  number > progress.through else { return nil }
            return Item(number: number, file: url, memory: nil)
        }
        return (progress, remaining.sorted { $0.number < $1.number })
    }

    func clear() throws {
        do { try FileManager.default.removeItem(at: directory) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }
}
