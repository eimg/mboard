import Foundation
#if os(iOS)
import notify
#endif

/// Version 1 of the on-device MSpeech/MBoard protocol. Keep this file in both projects.
struct DictationBridge {
    static let group = "group.com.eimg.mboard.dictation"
    static let updates = "com.eimg.mboard.dictation.state.v1"
    static let requests = "com.eimg.mboard.dictation.command.v1"

    static let shortcutChecks = "com.eimg.mboard.dictation.check.v1"

    private struct ShortcutCheck: Codable {
        let id: UUID
        let invoked: Date
    }

    enum Phase: String, Codable { case ready, listening, finishing, finished, failed }
    struct State: Codable, Equatable {
        let session: UUID
        var phrase: UUID?
        var phase: Phase
        var preview: String
        var expires: Date
        var externalStart: Date? = nil
        // Optional v1 additions. Older companions still supply a static listening indicator.
        var level: Int? = nil
        var microphoneReleased: Bool? = nil
        // Only normal completion of a shortcut phrase may auto-insert after release.
        var shortcutCompleted: Bool? = nil
    }
    struct Command: Codable {
        enum Action: String, Codable { case start, stop }
        let session: UUID
        let id: UUID
        let previousPhrase: UUID?
        let action: Action
        let issued: Date
    }

    let directory: URL

    #if os(iOS)
    static var shared: Self? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group).map {
            Self(directory: $0.appendingPathComponent("Library/Caches/MSpeech-v1", isDirectory: true))
        }
    }
    #endif

    func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    /// Only a live keyboard can acknowledge this particular invocation.
    @available(macOS 13, *)
    func keyboardWasReady(at invoked: Date) async throws -> Bool {
        let check = ShortcutCheck(id: UUID(), invoked: invoked)
        try prepare()
        try write(JSONEncoder().encode(check), to: file("shortcut-check"))
        signal(Self.shortcutChecks)
        let expected = Data(check.id.uuidString.utf8)
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
        repeat {
            try await Task.sleep(nanoseconds: 25_000_000)
            if (try? Data(contentsOf: file("shortcut-ready"))) == expected { return true }
        } while ContinuousClock.now < deadline
        return false
    }

    func confirmShortcut(readySince: Date) {
        guard let data = try? Data(contentsOf: file("shortcut-check")),
              let check = try? JSONDecoder().decode(ShortcutCheck.self, from: data),
              readySince <= check.invoked else { return }
        try? write(Data(check.id.uuidString.utf8), to: file("shortcut-ready"))
    }

    func state(now: Date = Date()) -> State? {
        guard let data = try? Data(contentsOf: file("state")),
              let state = try? JSONDecoder().decode(State.self, from: data),
              state.expires > now else { return nil }
        if state.microphoneReleased == true {
            if state.phase == .failed && state.phrase == nil {
                return state.expires.timeIntervalSince(now) <= 3 ? state : nil
            }
            guard state.phase == .finished, let id = state.phrase, hasResult(id),
                  state.expires.timeIntervalSince(now) <= 120 else { return nil }
        } else if state.expires.timeIntervalSince(now) > 15 {
            return nil
        }
        return state
    }

    func publish(_ state: State) throws {
        try write(JSONEncoder().encode(state), to: file("state"))
        signal(Self.updates)
    }

    func send(_ command: Command) throws {
        try write(JSONEncoder().encode(command), to: file("command"))
        signal(Self.requests)
    }

    func command(now: Date = Date()) -> Command? {
        guard let data = try? Data(contentsOf: file("command")),
              let command = try? JSONDecoder().decode(Command.self, from: data),
              (0...5).contains(now.timeIntervalSince(command.issued)) else { return nil }
        return command
    }

    private func result(_ id: UUID) -> URL { file(id.uuidString + ".text") }

    func save(_ text: String, for id: UUID) throws {
        try write(Data(text.utf8), to: result(id))
    }

    func hasResult(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: result(id).path)
    }

    /// Preview without claiming. Only take(_:) authorizes insertion.
    func resultPreview(_ id: UUID) -> String? {
        try? String(contentsOf: result(id), encoding: .utf8)
    }

    /// Rename first so two visible keyboards cannot both accept the same phrase.
    func take(_ id: UUID) -> String? {
        let claimed = file(UUID().uuidString + ".claimed")
        do { try FileManager.default.moveItem(at: result(id), to: claimed) } catch { return nil }
        defer { try? FileManager.default.removeItem(at: claimed); signal(Self.updates) }
        return try? String(contentsOf: claimed, encoding: .utf8)
    }

    func discard(_ id: UUID) { try? FileManager.default.removeItem(at: result(id)) }

    /// Only the producer clears this protocol-specific directory at session boundaries.
    func clear() {
        try? FileManager.default.removeItem(at: directory)
        signal(Self.updates)
    }

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    private func signal(_ name: String) {
        #if os(iOS)
        notify_post(name)
        #endif
    }
}
