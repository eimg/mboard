import Foundation
import notify

/// URLSession owns the transfers across app launches. Only the app may
/// authenticate and publish a voice to the keyboard's shared container.
@MainActor final class VoiceDownloads: NSObject, ObservableObject, @preconcurrency URLSessionDownloadDelegate {
    static let shared = VoiceDownloads()
    static let identifier = "com.eimg.mboard.voices-v1"
    static let libraryChanged = Notification.Name("MBoard.voiceLibraryChanged")
    enum State: Equatable {
        case downloading(Int64), paused(Int64), checking, failed
    }
    @Published private(set) var states: [ReadingVoice: State] = [:]
    @Published private(set) var restoring = true
    private static let noticeKey = "readingVoiceUpgradeNotice"
    @Published private(set) var showUpgradeNotice: Bool
    private var tasks: [ReadingVoice: URLSessionDownloadTask] = [:]
    @Published private(set) var preparingKeyboard: ReadingVoice?
    @Published private(set) var keyboardFallback: ReadingVoice?
    private var selectionObserver: Int32 = 0
    private var conversion: Task<Bool, Never>?
    private var verifiedKeyboardFiles: [KeyboardVoiceCache.FileStamp]?
    private var revision = 0
    private var finishedEvents: (() -> Void)?
    private var delivered = false
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    override private init() {
        // Older builds did not record a build number. Snapshot evidence of prior use
        // once, before a new install can create its own settings or recordings.
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.noticeKey) == nil {
            let priorUse = KeyboardPreferences.readingVoiceID != nil ||
                defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["lastMBoardTab"] != nil ||
                [TranscriptStore().file, TranscriptStore().database, SavedAudioStore().root, KeyboardPreferences.sharedFile]
                    .compactMap { $0 }.contains { FileManager.default.fileExists(atPath: $0.path) }
            defaults.set(priorUse && ReadingVoice.selected == nil, forKey: Self.noticeKey)
        }
        showUpgradeNotice = defaults.bool(forKey: Self.noticeKey)
        super.init()
        notify_register_dispatch(ReadingVoice.selectionChanged, &selectionObserver, .main) { [weak self] _ in
            self?.refreshKeyboardVoice()
        }
        Task {
            // A migration can require copying weights across containers.
            // Keep the previous location readable until publication succeeds.
            await Task.detached(priority: .utility) {
                guard let root = VoicePack.root else { return }
                for pack in VoicePack.catalog {
                    pack.cleanStaging(in: root)
                    if let old = VoicePack.legacyRoot {
                        pack.cleanStaging(in: old)
                        try? pack.migrate(from: old, to: root)
                    }
                }
            }.value
            let pending = await session.allTasks
            for case let task as URLSessionDownloadTask in pending {
                guard let voice = identify(task), tasks[voice] == nil, states[voice] == nil,
                      task.state == .running || task.state == .suspended else { continue }
                guard voice.folder == nil else { task.cancel(); continue }
                tasks[voice] = task
                states[voice] = task.state == .suspended ? .paused(task.countOfBytesReceived) : .downloading(task.countOfBytesReceived)
            }
            for pack in VoicePack.catalog where states[pack.id] == nil {
                let file = archive(pack.id)
                guard FileManager.default.fileExists(atPath: file.path) else { continue }
                if pack.id.folder != nil { try? FileManager.default.removeItem(at: file) }
                else { verify(pack, file) }
            }
            restoring = false
            refreshInstalled()
            finishIfReady()
        }
    }

    private func identify(_ task: URLSessionTask) -> ReadingVoice? {
        guard let key = task.taskDescription, let voice = ReadingVoice(rawValue: key),
              let pack = voice.pack, task.originalRequest?.url == pack.source else { return nil }
        return voice
    }
    private func archive(_ voice: ReadingVoice) -> URL {
        URL.cachesDirectory.appendingPathComponent("voices-v1-\(voice.rawValue).zip")
    }
    // MSpeech may have installed a voice while this app was suspended.
    func refreshInstalled() {
        if let selected = ReadingVoice.selected {
            // Preserve an existing fallback across later downloads, including
            // voices migrated from an older build without an explicit choice.
            if KeyboardPreferences.readingVoiceID != selected.id { selected.select() }
            if showUpgradeNotice {
                UserDefaults.standard.set(false, forKey: Self.noticeKey)
                showUpgradeNotice = false
            }
        }
        for voice in Array(tasks.keys) where voice.folder != nil { cancel(voice) }
        refreshKeyboardVoice()
    }

    // The extension can be read-only and must never unpack large weights.
    // Coalesce foreground, download and selection changes into a single writer.
    func refreshKeyboardVoice() {
        guard !restoring, let cache = KeyboardVoiceCache.current else { return }
        let voice = ReadingVoice.selected
        if conversion != nil && voice == preparingKeyboard { return }
        if let voice, let verifiedKeyboardFiles,
           (try? cache.stamp(for: voice)) == verifiedKeyboardFiles { return }
        verifiedKeyboardFiles = nil
        let source = voice?.folder
        let previous = conversion
        previous?.cancel()
        revision += 1
        let request = revision
        preparingKeyboard = voice
        keyboardFallback = nil
        let work = Task.detached(priority: .utility) {
            _ = await previous?.value
            do {
                try Task.checkCancellation()
                try cache.prepare(voice, from: source)
                return true
            } catch { return false }
        }
        conversion = work
        Task {
            let success = await work.value
            guard request == revision else { return }
            conversion = nil
            preparingKeyboard = nil
            if success, let voice { verifiedKeyboardFiles = try? cache.stamp(for: voice) }
            if !success { keyboardFallback = voice }
            if voice != ReadingVoice.selected { refreshKeyboardVoice() }
            finishIfReady()
        }
    }

    func start(_ pack: VoicePack) {
        guard !restoring, tasks[pack.id] == nil, states[pack.id] != .checking, pack.id.folder == nil else { return }
        let task = session.downloadTask(with: pack.source)
        task.taskDescription = pack.id.rawValue
        tasks[pack.id] = task
        states[pack.id] = .downloading(0)
        task.resume()
    }
    func toggle(_ voice: ReadingVoice) {
        guard let task = tasks[voice] else { return }
        if task.state == .running {
            task.suspend()
            states[voice] = .paused(task.countOfBytesReceived)
        } else if task.state == .suspended {
            task.resume()
            states[voice] = .downloading(task.countOfBytesReceived)
        }
    }
    func cancel(_ voice: ReadingVoice) {
        guard let task = tasks.removeValue(forKey: voice) else { return }
        task.cancel()
        states[voice] = nil
    }
    func reconnect(_ completion: @escaping () -> Void) {
        finishedEvents = completion
        _ = session
        finishIfReady()
    }
    private func finishIfReady() {
        // iOS may suspend us as soon as we return the background session.
        guard delivered, !restoring, conversion == nil, !states.values.contains(.checking),
              let completion = finishedEvents else { return }
        finishedEvents = nil
        delivered = false
        completion()
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        delivered = true
        finishIfReady()
    }
    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didWriteData: Int64,
                    totalBytesWritten bytes: Int64, totalBytesExpectedToWrite: Int64) {
        guard let voice = identify(task), let pack = voice.pack, tasks[voice] === task else { return }
        guard bytes <= pack.bytes else {
            cancel(voice)
            states[voice] = .failed
            return
        }
        if case .downloading(let last) = states[voice], bytes / 131072 != last / 131072 {
            if voice.folder != nil { cancel(voice); return }
            states[voice] = .downloading(bytes)
        }
    }
    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let voice = identify(task), let pack = voice.pack, restoring || tasks[voice] === task else { return }
        tasks[voice] = nil
        guard voice.folder == nil else { states[voice] = nil; return }
        let destination = archive(voice)
        do {
            guard let response = task.response as? HTTPURLResponse, [200, 206].contains(response.statusCode) else {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            verify(pack, destination)
        } catch { states[voice] = .failed }
    }
    private func verify(_ pack: VoicePack, _ file: URL) {
        states[pack.id] = .checking
        refreshInstalled()
        Task {
            let valid = await Task.detached(priority: .utility) {
                defer { try? FileManager.default.removeItem(at: file) }
                guard let root = VoicePack.root else { return false }
                do { try pack.install(archive: file, in: root); return true }
                catch { return false }
            }.value
            states[pack.id] = valid ? nil : .failed
            if valid {
                refreshInstalled()
                NotificationCenter.default.post(name: Self.libraryChanged, object: nil)
            }
            finishIfReady()
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil, let voice = identify(task), restoring || tasks[voice] === task else { return }
        tasks[voice] = nil
        states[voice] = .failed
    }
}
