import Foundation

/// Serialize model construction, window requests and teardown off the UI thread.
/// A cancelled save yields to interactive playback after at most one window.
@MainActor final class NativeSpeechRenderer: SpeechRendering {
    private final class Worker: @unchecked Sendable {
        // Only accessed on the queue below. FIFO order also keeps a stopped
        // stream's cleanup ahead of a new request reusing its sessions.
        var model: Nara?
    }
    private static let queue = DispatchQueue(label: "MBoard.Nara", qos: .userInitiated)
    private let worker = Worker()
    private let folder: URL
    private(set) var failed = false

    init(folder: URL) {
        self.folder = folder
    }

    func next(_ text: String?, wide: Bool) async throws -> SpeechRenderer.Window? {
        try Task.checkCancellation()
        guard !failed, let resources = Bundle.keyboardResources.url(forResource: "nara", withExtension: nil)
        else { throw SpeechRenderer.Failure.generation }
        return try await withCheckedThrowingContinuation { continuation in
            Self.queue.async { [worker, folder] in
                do {
                    if worker.model == nil {
                        worker.model = try Nara(voice: folder, resources: resources)
                    }
                    guard let model = worker.model else { throw SpeechRenderer.Failure.generation }
                    let start = ProcessInfo.processInfo.systemUptime
                    let pcm = try model.next(text, wide: wide)
                    let duration = ProcessInfo.processInfo.systemUptime - start
                    continuation.resume(returning: pcm.isEmpty ? nil : SpeechRenderer.Window(
                        pcm: pcm, phraseEnd: model.phraseEnd, sentenceEnd: model.sentenceEnd, renderSeconds: duration))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func discardText() {
        Self.queue.async { [worker] in worker.model?.discardText() }
    }

    func close() {
        failed = true
        Self.queue.async { [worker] in worker.model = nil }
    }
}
