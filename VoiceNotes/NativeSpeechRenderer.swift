import Foundation
import os
#if KEYBOARD_NATIVE
import UIKit
extension Bundle { static let keyboardResources = Bundle.main }
#endif

/// Serialize model construction, window requests and teardown off the UI thread.
/// A cancelled save yields to interactive playback after at most one window.
@MainActor final class NativeSpeechRenderer: SpeechRendering {
    private final class Worker: @unchecked Sendable {
        // Only accessed on the queue below. FIFO order also keeps a stopped
        // stream's cleanup ahead of a new request reusing its sessions.
        var model: Nara?
        var replay: SpeechReplay?

        init(replayLimit: Int) {
            if replayLimit > 0 { replay = SpeechReplay(limit: replayLimit) }
        }
    }
    private static let queue = DispatchQueue(label: "MBoard.Nara", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let worker: Worker
    private let folder: URL
    private let cache: KeyboardVoiceCache?
    private(set) var failed = false

    init(folder: URL, replayLimit: Int = 32 << 20, cache: KeyboardVoiceCache? = nil) {
        self.cache = cache
        worker = Worker(replayLimit: replayLimit)
        self.folder = folder
    }

    func next(_ text: String?, wide: Bool) async throws -> SpeechRenderer.Window? {
        try Task.checkCancellation()
        guard !failed, let resources = Bundle.keyboardResources.url(forResource: "nara", withExtension: nil)
        else { throw SpeechRenderer.Failure.generation }
        return try await withCheckedThrowingContinuation { continuation in
            Self.queue.async { [worker, folder, cache] in
                do {
                    if let text { worker.replay?.begin(text) }
                    if let window = worker.replay?.take() {
                        continuation.resume(returning: window)
                        return
                    }
                    if worker.replay?.complete == true {
                        continuation.resume(returning: nil)
                        return
                    }
                    if worker.model == nil {
                        var directory: URL?
                        var hashes: [String]?
                        if let cache {
                            // Previous teardown has completed on this queue.
                            #if !targetEnvironment(simulator)
                            if os_proc_available_memory() < 40 << 20 { malloc_zone_pressure_relief(nil, 0) }
                            guard os_proc_available_memory() >= 32 << 20 else { throw SpeechRenderer.Failure.generation }
                            #endif
                            guard let voice = ReadingVoice(rawValue: folder.lastPathComponent) else {
                                throw SpeechRenderer.Failure.generation
                            }
                            directory = try cache.directory(for: voice)
                            guard let directory, FileManager.default.fileExists(atPath: directory.path) else {
                                throw SpeechRenderer.Failure.generation
                            }
                            hashes = try cache.hashes(for: voice)
                        }
                        worker.model = try autoreleasepool {
                            try Nara(voice: folder, resources: resources, keyboardCache: directory, hashes: hashes)
                        }
                    }
                    guard let model = worker.model else { throw SpeechRenderer.Failure.generation }
                    let start = ProcessInfo.processInfo.systemUptime
                    let pcm = try model.next(text, wide: wide)
                    let duration = ProcessInfo.processInfo.systemUptime - start
                    let window = pcm.isEmpty ? nil : SpeechRenderer.Window(
                        pcm: pcm, phraseEnd: model.phraseEnd, sentenceEnd: model.sentenceEnd, renderSeconds: duration)
                    worker.replay?.append(window)
                    continuation.resume(returning: window)
                } catch {
                    worker.replay?.clear()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func cachedAudio(for text: String, voice: URL) async -> [Data]? {
        guard !failed, voice == folder else { return nil }
        return await withCheckedContinuation { continuation in
            Self.queue.async { [worker] in
                continuation.resume(returning: worker.replay?.audio(for: text))
            }
        }
    }

    func stopStream(discardReplay: Bool) {
        Self.queue.async { [worker, cache] in
            if discardReplay || (cache != nil && worker.replay?.hasPartialStream == true) { worker.replay?.clear() }
            if worker.replay?.hasPartialStream != true { worker.model?.discardText() }
        }
    }

    // An unrelated export needs its own stream. Avoid holding two sets of
    // model weights and keep any completed replay independent of the model.
    func releaseIdleModel() {
        Self.queue.async { [worker] in
            if worker.replay?.hasPartialStream == true { worker.replay?.clear() }
            worker.model = nil
        }
    }

    func releaseForFallback() async {
        close()
        await withCheckedContinuation { done in
            Self.queue.async { done.resume() }
        }
    }

    func close() {
        failed = true
        Self.queue.async { [worker] in
            worker.replay = nil
            worker.model = nil
        }
    }
}
