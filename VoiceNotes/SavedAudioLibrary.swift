import AVFoundation
import Combine
import UIKit

/// Reuse a verified duration only while the M4A is unchanged. This also lets
/// the list show duration without opening a new AV asset on every scroll.
struct SavedAudioFile: Equatable {
    let url: URL
    let duration: TimeInterval
    private let size: Int
    private let modified: Date

    init?(url: URL, previous: Self? = nil) {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              info.isRegularFile == true, let size = info.fileSize, size > 0,
              let modified = info.contentModificationDate else { return nil }
        if let previous, previous.url == url, previous.size == size, previous.modified == modified {
            self = previous
            return
        }
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              file.processingFormat.sampleRate > 0 else { return nil }
        self.url = url
        self.size = size
        self.modified = modified
        duration = Double(file.length) / file.processingFormat.sampleRate
    }
}

/// Keep metadata and audio header reads off the main actor. Cancelling a
/// refresh stops the scan before the next item, including during rapid saves.
private actor SavedAudioIndex {
    private var known: [UUID: SavedAudio] = [:]

    func read(_ store: SavedAudioStore, previous: [UUID: SavedAudioFile]) throws
        -> ([SavedAudio], [UUID: SavedAudioFile]) {
        let items = try store.load(reusing: known)
        known = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var files = [UUID: SavedAudioFile]()
        for item in items {
            try Task.checkCancellation()
            let url = try store.folder(item.id).appendingPathComponent(SavedAudioStore.audioName)
            files[item.id] = SavedAudioFile(url: url, previous: previous[item.id])
        }
        return (items, files)
    }
}

/// Foreground only. Closing the app, starting dictation or opening the keyboard
/// can interrupt a render. Only the final, playable M4A marks a request complete.
@MainActor
final class SavedAudioLibrary: ObservableObject {
    static let shared = SavedAudioLibrary()
    weak var reader: NativeSpeechRenderer?
    private let store: SavedAudioStore
    private let index = SavedAudioIndex()
    @Published private(set) var items: [SavedAudio] = []
    @Published private(set) var files: [UUID: SavedAudioFile] = [:]
    enum Failure: Equatable {
        case missingVoice(ReadingVoice)
        case generation
    }
    @Published private(set) var failures: [UUID: Failure] = [:]
    @Published private(set) var rendering: UUID?
    @Published var notice: String?
    private var active = false
    private var work: Task<Void, Never>?
    private var scan: Task<Void, Never>?
    private var observers = Set<AnyCancellable>()
    private var priority: UUID?
    private var typing = false
    private var listening = false

    init(store: SavedAudioStore = SavedAudioStore()) {
        self.store = store
        let center = NotificationCenter.default
        center.publisher(for: UIResponder.keyboardWillShowNotification).sink { [weak self] _ in
            self?.typing = true
            self?.work?.cancel()
        }.store(in: &observers)
        center.publisher(for: UIResponder.keyboardDidHideNotification).sink { [weak self] _ in
            self?.typing = false
            self?.schedule()
        }.store(in: &observers)
        let keyboard = KeyboardDictation.shared
        Publishers.CombineLatest3(RecordingSession.shared.$phase, keyboard.$active, keyboard.$starting)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in self?.schedule() }.store(in: &observers)
        center.publisher(for: VoiceDownloads.libraryChanged).sink { [weak self] _ in
            self?.refresh()
        }.store(in: &observers)
    }

    func activate() {
        active = true
        refresh()
    }

    func deactivate() {
        active = false
        priority = nil
        typing = false
        work?.cancel()
        scan?.cancel()
    }

    func setListening(_ value: Bool) {
        listening = value
        schedule()
    }

    func refresh() {
        scan?.cancel()
        scan = Task(priority: .utility) {
            do {
                let (items, scanned) = try await index.read(store, previous: files)
                try Task.checkCancellation()
                self.items = items
                files = scanned
                // A pack can be restored in standalone MSpeech while MBoard is away.
                failures = failures.filter { id, problem in
                    guard scanned[id] == nil else { return false }
                    if case .missingVoice(let voice) = problem { return voice.folder == nil }
                    return true
                }
                scan = nil
                schedule()
            } catch {
                if !Task.isCancelled {
                    scan = nil
                    notice = "Couldn’t load saved audio."
                }
            }
        }
    }

    func prepare(_ id: UUID) {
        failures[id] = nil
        priority = id
        if rendering != id { work?.cancel() }
        schedule()
    }

    func cancelPriority(_ id: UUID) {
        if priority == id { priority = nil }
    }

    func delete(_ entries: [SavedAudio]) {
        scan?.cancel()
        var removed = Set<UUID>()
        for item in entries {
            cancelPriority(item.id)
            if rendering == item.id { work?.cancel() }
            do {
                try store.delete(item.id)
                removed.insert(item.id)
            } catch { notice = "Couldn’t delete saved audio." }
        }
        items.removeAll { removed.contains($0.id) }
        failures = failures.filter { !removed.contains($0.key) }
        files = files.filter { !removed.contains($0.key) }
        NotificationCenter.default.post(name: Self.deleted, object: removed)
        refresh()
    }

    static let deleted = Notification.Name("MBoard.savedAudioDeleted")

    private func schedule() {
        guard active, !typing, !listening, NoteSpeech.canPlay else {
            work?.cancel()
            return
        }
        guard work == nil, scan == nil else { return }
        func pending(_ item: SavedAudio) -> Bool { files[item.id] == nil && failures[item.id] == nil }
        let preferred = priority.flatMap { id in items.first { $0.id == id && pending($0) } }
        guard let item = preferred ?? items.first(where: pending) else { return }
        let immediate = item.id == priority
        work = Task {
            defer {
                rendering = nil
                work = nil
                schedule()
            }
            do {
                if !immediate { try await Task.sleep(for: .seconds(1)) }
                try Task.checkCancellation()
                guard active, scan == nil, pending(item), items.contains(where: { $0.id == item.id }) else { return }
                rendering = item.id
                guard let voice = item.voice.folder else {
                    failures[item.id] = .missingVoice(item.voice)
                    return
                }
                let folder = try store.folder(item.id)
                let cached = await reader?.cachedAudio(for: item.text, voice: voice)
                try Task.checkCancellation()
                if cached == nil { reader?.releaseIdleModel() }
                let file = try await SavedAudioRender.generate(item, folder: folder, voice: voice, cached: cached)
                files[item.id] = file
                cancelPriority(item.id)
                // A scan started before publication may have missed this file.
                if scan != nil { refresh() }
            } catch {
                if !Task.isCancelled {
                    failures[item.id] = item.voice.folder == nil
                        ? .missingVoice(item.voice) : .generation
                }
            }
        }
    }
}

enum SavedAudioRender {
    /// Reuse complete, unscaled samples or synthesize silently without retaining a second replay.
    @MainActor static func generate(_ item: SavedAudio, folder: URL, voice: URL, cached: [Data]? = nil) async throws -> SavedAudioFile {
        let source = folder.appendingPathComponent("source.wav")
        let output = folder.appendingPathComponent("preparing.m4a")
        let final = folder.appendingPathComponent(SavedAudioStore.audioName)
        func clean() {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: output)
        }
        clean()
        defer { clean() }
        try await synthesize(item.text, voice: voice, cached: cached, to: source)
        try Task.checkCancellation()
        try await encode(source, speed: item.speed, to: output)
        try Task.checkCancellation()
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: output.path)
        if FileManager.default.fileExists(atPath: final.path) {
            // A damaged output must not permanently block regeneration.
            _ = try FileManager.default.replaceItemAt(final, withItemAt: output, options: .usingNewMetadataOnly)
        } else {
            try FileManager.default.moveItem(at: output, to: final)
        }
        guard let file = SavedAudioFile(url: final) else { throw SpeechRenderer.Failure.generation }
        return file
    }

    @MainActor private static func synthesize(_ text: String, voice: URL, cached: [Data]?, to url: URL) async throws {
        let renderer = NativeSpeechRenderer(folder: voice, replayLimit: 0)
        defer { renderer.close() }
        do {
            try await writeSpeech(text, using: renderer, cached: cached, to: url)
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    @MainActor private static func writeSpeech(_ text: String, using renderer: NativeSpeechRenderer, cached: [Data]?, to url: URL) async throws {
        try Task.checkCancellation()
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24000,
                                         channels: 1, interleaved: true) else { throw SpeechRenderer.Failure.generation }
        let writer = try PCMWriter(format: format, url: url)
        if let cached {
            for samples in cached {
                try Task.checkCancellation()
                try await writer.append(samples)
            }
            await writer.finish()
            return
        }
        var wroteAudio = false
        for part in try ReadingLimit.sections(text) {
            var input: String? = part
            while let window = try await renderer.next(input, wide: SpeechRenderer.wideWindows) {
                try Task.checkCancellation()
                input = nil
                try await writer.append(window.pcm)
                wroteAudio = true
            }
        }
        guard wroteAudio else { throw SpeechRenderer.Failure.generation }
        await writer.finish()
    }

    private actor PCMWriter {
        private var file: AVAudioFile?

        init(format: AVAudioFormat, url: URL) throws {
            file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        }

        func append(_ pcm: Data) throws {
            let frames = AVAudioFrameCount(pcm.count / 2)
            guard let file, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
                  let samples = buffer.int16ChannelData else { throw SpeechRenderer.Failure.generation }
            buffer.frameLength = frames
            pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: samples[0], count: pcm.count))
            try file.write(from: buffer)
        }

        func finish() { file = nil } // Finalize the WAV header before export reads it.
    }

    /// Bake the chosen speed into the shared file, preserving pitch.
    private static func encode(_ source: URL, speed: Float, to url: URL) async throws {
        let asset = AVURLAsset(url: source)
        let composition = AVMutableComposition()
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw SpeechRenderer.Failure.generation }
        let range = try await track.load(.timeRange)
        try audio.insertTimeRange(range, of: track, at: .zero)
        audio.scaleTimeRange(CMTimeRange(start: .zero, duration: range.duration),
                             toDuration: CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / Double(speed)))
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A)
        else { throw SpeechRenderer.Failure.generation }
        export.audioTimePitchAlgorithm = .timeDomain
        if #available(iOS 18.0, *) {
            try await export.export(to: url, as: .m4a)
        } else {
            export.outputURL = url
            export.outputFileType = .m4a
            await export.export()
            guard export.status == .completed else { throw SpeechRenderer.Failure.generation }
        }
        guard try AVAudioPlayer(contentsOf: url).duration > 0 else { throw SpeechRenderer.Failure.generation }
    }
}
