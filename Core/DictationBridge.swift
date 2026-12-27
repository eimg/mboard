import Foundation
#if os(iOS)
import notify
#endif

/// MBoard app and keyboard session protocol, compatible with earlier MSpeech actions.
struct DictationBridge {
    static let group = "group.com.eimg.mboard.dictation"
    static let updates = "com.eimg.mboard.dictation.state.v1"
    static let requests = "com.eimg.mboard.dictation.command.v1"
    static let shortcutChecks = "com.eimg.mboard.dictation.check.v1"

    private struct ShortcutCheck: Codable {
        let id: UUID
        let invoked: Date
        var reservationExpires: Date? = nil
        var previousInsertion: UUID? = nil
    }

    /// An optional v1 addition. A keyboard opts in by reserving before acknowledging.
    struct ShortcutReservation: Codable, Equatable {
        let id: UUID
        let expires: Date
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

    func prepare(continuing: Bool = false) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        guard !continuing else { return }
        // Either process can die after saving or claiming a phrase. Keep other
        // owners' live results and allow time for a write before publication.
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        guard let items = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        let now = Date()
        let current = storedState()
        for item in items where item.pathExtension == "text" || item.pathExtension == "claimed" {
            guard let id = UUID(uuidString: item.deletingPathExtension().lastPathComponent),
                  let info = try? item.resourceValues(forKeys: keys), info.isRegularFile == true else { continue }
            let owner = item.pathExtension == "text" && id == current?.phrase ? current : nil
            if let owner, owner.expires > now { continue }
            // An unreferenced file can span both the idle and released-result windows.
            if owner?.microphoneReleased == true || (info.contentModificationDate ?? .distantFuture) <= now.addingTimeInterval(-240) {
                try? files.removeItem(at: item)
            }
        }
    }

    private func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    /// Only a live keyboard can acknowledge this particular invocation.
    @available(macOS 13, *)
    func keyboardWasReady(at invoked: Date) async throws -> Bool {
        try await confirm(ShortcutCheck(id: UUID(), invoked: invoked))
    }

    /// An ordinary or legacy reply authorizes only new audio. Carrying sound
    /// across recognition also requires proof of this exact automatic edit.
    enum Continuation { case fresh, buffered }

    @available(macOS 13, *)
    func continuation(at invoked: Date, after phrase: UUID) async throws -> Continuation? {
        let check = ShortcutCheck(id: UUID(), invoked: invoked, previousInsertion: phrase)
        guard try await confirm(check) else { return nil }
        let proof = try? Data(contentsOf: file("shortcut-continuity"))
        return proof == Data(check.id.uuidString.utf8) ? .buffered : .fresh
    }

    /// A readiness reply can outlive its reservation if the user moves the caret.
    /// Never adopt another shortcut's reservation after waiting for our reply.
    @available(macOS 13, *)
    func reserveMicrophone(at invoked: Date) async throws -> ShortcutReservation? {
        let reservation = ShortcutReservation(id: UUID(), expires: Date().addingTimeInterval(5))
        let check = ShortcutCheck(id: reservation.id, invoked: invoked, reservationExpires: reservation.expires)
        guard try await confirm(check), shortcutReservation() == reservation else { return nil }
        return reservation
    }

    @available(macOS 13, *)
    private func confirm(_ check: ShortcutCheck) async throws -> Bool {
        try prepare(continuing: check.previousInsertion != nil)
        try write(JSONEncoder().encode(check), to: file("shortcut-check"))
        var confirmed = false
        defer {
            if !confirmed, let reservation = shortcutReservation(), reservation.id == check.id {
                releaseShortcutReservation(reservation)
            }
        }
        signal(Self.shortcutChecks)
        let expected = Data(check.id.uuidString.utf8)
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
        repeat {
            try await Task.sleep(nanoseconds: 25_000_000)
            if (try? Data(contentsOf: file("shortcut-ready"))) == expected {
                confirmed = check.reservationExpires.map { $0 > Date() } ?? true
                return confirmed
            }
        } while ContinuousClock.now < deadline
        return false
    }

    /// Call with `reservingMicrophone: true` only when local capture is idle. The keyboard
    /// must also check `shortcutReservation()` before starting its own microphone.
    func confirmShortcut(readySince: Date, reservingMicrophone: Bool = false, verifiedInsertion: UUID? = nil) {
        guard let data = try? Data(contentsOf: file("shortcut-check")),
              let check = try? JSONDecoder().decode(ShortcutCheck.self, from: data),
              readySince <= check.invoked else { return }
        do {
            if let previous = check.previousInsertion {
                if previous == verifiedInsertion {
                    try write(Data(check.id.uuidString.utf8), to: file("shortcut-continuity"))
                }
            } else if reservingMicrophone {
                let expires = check.reservationExpires ?? Date().addingTimeInterval(5)
                guard expires > Date(), expires.timeIntervalSinceNow <= 5 else { return }
                if check.reservationExpires == nil {
                    guard (0...5).contains(Date().timeIntervalSince(check.invoked)) else { return }
                }
                let reservation = ShortcutReservation(id: check.id, expires: expires)
                try write(JSONEncoder().encode(reservation), to: file("shortcut-reservation"))
            }
            // Preserve the UUID response understood by existing MSpeech versions.
            try write(Data(check.id.uuidString.utf8), to: file("shortcut-ready"))
        } catch { return }
    }

    func shortcutReservation(now: Date = Date()) -> ShortcutReservation? {
        guard let data = try? Data(contentsOf: file("shortcut-reservation")),
              let reservation = try? JSONDecoder().decode(ShortcutReservation.self, from: data),
              reservation.expires > now, reservation.expires.timeIntervalSince(now) <= 5,
              let request = try? Data(contentsOf: file("shortcut-check")),
              let check = try? JSONDecoder().decode(ShortcutCheck.self, from: request),
              check.id == reservation.id,
              check.reservationExpires == nil || check.reservationExpires == reservation.expires else { return nil }
        return reservation
    }

    /// A released transcript can remain insertable without owning the microphone.
    func microphoneInUse(now: Date = Date()) -> Bool {
        if shortcutReservation(now: now) != nil { return true }
        guard let session = state(now: now) else { return false }
        return session.microphoneReleased != true
    }

    func releaseShortcutReservation(_ reservation: ShortcutReservation) {
        guard let data = try? Data(contentsOf: file("shortcut-reservation")),
              let current = try? JSONDecoder().decode(ShortcutReservation.self, from: data),
              current.id == reservation.id else { return }
        try? FileManager.default.removeItem(at: file("shortcut-reservation"))
        signal(Self.updates)
    }

    private func storedState() -> State? {
        guard let data = try? Data(contentsOf: file("state")) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }

    func state(now: Date = Date()) -> State? {
        guard let state = storedState(), state.expires > now else { return nil }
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

    /// Each phrase is published once. Read it before claiming so that a
    /// protected-file read failure leaves the result available for retry.
    func take(_ id: UUID) -> String? {
        let source = result(id)
        guard let text = try? String(contentsOf: source, encoding: .utf8), !text.isEmpty else { return nil }
        // Only the keyboard that wins the rename may insert the phrase.
        let claimed = file(UUID().uuidString + ".claimed")
        do { try FileManager.default.moveItem(at: source, to: claimed) } catch { return nil }
        try? FileManager.default.removeItem(at: claimed)
        signal(Self.updates)
        return text
    }

    func discard(_ id: UUID) { try? FileManager.default.removeItem(at: result(id)) }

    /// The idle timer may fire after the last heartbeat expires. Remove our text
    /// even then, without clearing a newer session or a pending shortcut check.
    func clearSession(_ session: UUID) {
        guard let stored = storedState(), stored.session == session else { return }
        if let phrase = stored.phrase { discard(phrase) }
        try? FileManager.default.removeItem(at: file("state"))
        signal(Self.updates)
    }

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
