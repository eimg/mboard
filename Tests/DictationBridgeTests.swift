import XCTest
@testable import MBoardCore

final class DictationBridgeTests: XCTestCase {
    @available(macOS 13, *)
    func testShortcutStartRequiresItsOwnLiveReservation() async throws {
        for reserve in [false, true] {
            let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
            defer { bridge.clear() }
            let request = Task { try await bridge.reserveMicrophone(at: Date()) }
            let check = bridge.directory.appendingPathComponent("shortcut-check")
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: check.path) {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            bridge.confirmShortcut(readySince: .distantPast, reservingMicrophone: reserve)
            XCTAssertTrue(FileManager.default.fileExists(atPath: bridge.directory.appendingPathComponent("shortcut-ready").path))
            let result = try await request.value
            if reserve {
                XCTAssertNotNil(result)
                XCTAssertEqual(result, bridge.shortcutReservation())
            } else {
                XCTAssertNil(result, "A readiness reply alone must never open the microphone.")
            }
        }
    }

    @available(macOS 13, *)
    func testOnlyVerifiedAutomaticInsertionAllowsBufferedSpeech() async throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { bridge.clear() }
        let phrase = UUID()
        let check = bridge.directory.appendingPathComponent("shortcut-check")
        for verified in [phrase, UUID(), nil] {
            let old = try? Data(contentsOf: check)
            let request = Task { try await bridge.continuation(at: Date(), after: phrase) }
            for _ in 0..<100 where (try? Data(contentsOf: check)) == old {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            bridge.confirmShortcut(readySince: .distantPast, reservingMicrophone: true, verifiedInsertion: verified)
            let result = try await request.value
            XCTAssertEqual(result, verified == phrase ? .buffered : .fresh)
            XCTAssertNil(bridge.shortcutReservation())
        }
    }

    func testShortcutReservationsKeepLegacyRepliesAndRejectStaleRequests() throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let now = Date()
        func request(_ id: UUID, expires: Date? = nil) throws {
            var value: [String: Any] = ["id": id.uuidString, "invoked": now.timeIntervalSinceReferenceDate]
            if let expires { value["reservationExpires"] = expires.timeIntervalSinceReferenceDate }
            try JSONSerialization.data(withJSONObject: value).write(to: bridge.directory.appendingPathComponent("shortcut-check"))
        }
        let legacy = UUID()
        try request(legacy)
        bridge.confirmShortcut(readySince: now.addingTimeInterval(-1), reservingMicrophone: true)
        XCTAssertEqual(try String(contentsOf: bridge.directory.appendingPathComponent("shortcut-ready")), legacy.uuidString)
        XCTAssertEqual(bridge.shortcutReservation()?.id, legacy)
        let reserved = UUID()
        let expires = Date().addingTimeInterval(5)
        try request(reserved, expires: expires)
        bridge.confirmShortcut(readySince: now.addingTimeInterval(1), reservingMicrophone: true)
        XCTAssertNil(bridge.shortcutReservation(), "A later caret cannot approve the request.")
        bridge.confirmShortcut(readySince: now.addingTimeInterval(-1), reservingMicrophone: true)
        let reservation = try XCTUnwrap(bridge.shortcutReservation())
        XCTAssertEqual(reservation.id, reserved)
        XCTAssertTrue(bridge.microphoneInUse())
        XCTAssertFalse(bridge.microphoneInUse(now: expires))
        XCTAssertEqual(try String(contentsOf: bridge.directory.appendingPathComponent("shortcut-ready")), reserved.uuidString)
        XCTAssertNil(bridge.shortcutReservation(now: expires))
        bridge.releaseShortcutReservation(.init(id: UUID(), expires: expires))
        XCTAssertEqual(bridge.shortcutReservation(), reservation)
        bridge.releaseShortcutReservation(reservation)
        XCTAssertNil(bridge.shortcutReservation())
        let stale = UUID()
        try request(stale, expires: now.addingTimeInterval(-1))
        bridge.confirmShortcut(readySince: .distantPast, reservingMicrophone: true)
        XCTAssertNil(bridge.shortcutReservation())
        XCTAssertNotEqual(try String(contentsOf: bridge.directory.appendingPathComponent("shortcut-ready")), stale.uuidString)
    }

    func testExpiredSessionAndStaleKeyboardCommandAreIgnored() throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let now = Date()
        let session = UUID()
        try bridge.publish(.init(session: session, phrase: nil, phase: .ready, preview: "", expires: now.addingTimeInterval(8)))
        XCTAssertEqual(bridge.state(now: now)?.session, session)
        XCTAssertTrue(bridge.microphoneInUse(now: now))
        XCTAssertFalse(bridge.microphoneInUse(now: now.addingTimeInterval(9)))
        XCTAssertNil(bridge.state(now: now.addingTimeInterval(9)))
        try bridge.send(.init(session: session, id: UUID(), previousPhrase: nil, action: .start, issued: now))
        XCTAssertNotNil(bridge.command(now: now))
        XCTAssertNil(bridge.command(now: now.addingTimeInterval(6)))
    }

    func testSessionCleanupRemovesExpiredTextAndPreservesOtherOwners() throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let session = UUID(), phrase = UUID()
        try bridge.save("စာ", for: phrase)
        try bridge.publish(.init(session: session, phrase: phrase, phase: .finished,
                                 preview: "", expires: .distantPast))
        XCTAssertNil(bridge.state())
        bridge.clearSession(UUID())
        XCTAssertTrue(bridge.hasResult(phrase))
        let check = bridge.directory.appendingPathComponent("shortcut-check")
        try Data("next request".utf8).write(to: check)
        bridge.clearSession(session)
        XCTAssertFalse(bridge.hasResult(phrase))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bridge.directory.appendingPathComponent("state").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: check.path))
    }

    func testNewInvocationCleansUpAfterProducerOrKeyboardTermination() throws {
        let files = FileManager.default
        let bridge = DictationBridge(directory: files.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let expired = UUID(), fresh = UUID(), live = UUID(), orphan = UUID()
        try bridge.save("expired", for: expired)
        try bridge.publish(.init(session: UUID(), phrase: expired, phase: .finished, preview: "",
                                 expires: .distantPast, microphoneReleased: true))
        try bridge.prepare()
        XCTAssertFalse(bridge.hasResult(expired))

        for id in [live, orphan, fresh] { try bridge.save("sample", for: id) }
        let owner = DictationBridge.State(session: UUID(), phrase: live, phase: .finished, preview: "",
                                          expires: Date().addingTimeInterval(60), microphoneReleased: true)
        try bridge.publish(owner)
        let claimed = UUID().uuidString + ".claimed"
        for name in [claimed, "unrelated.text"] {
            try Data("sample".utf8).write(to: bridge.directory.appendingPathComponent(name))
        }
        for name in [claimed, "unrelated.text", live.uuidString + ".text", orphan.uuidString + ".text"] {
            let path = bridge.directory.appendingPathComponent(name).path
            try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -600)], ofItemAtPath: path)
        }
        try bridge.prepare()
        XCTAssertEqual(bridge.state(), owner)
        XCTAssertTrue(bridge.hasResult(fresh))
        XCTAssertFalse(bridge.hasResult(orphan))
        XCTAssertFalse(files.fileExists(atPath: bridge.directory.appendingPathComponent(claimed).path))
        XCTAssertTrue(files.fileExists(atPath: bridge.directory.appendingPathComponent("unrelated.text").path))
    }

    func testReleasedMicrophoneOffersOnlyAnUnclaimedFinalUntilExpiry() throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let now = Date()
        let id = UUID()
        var state = DictationBridge.State(session: UUID(), phrase: id, phase: .finished, preview: "",
                                          expires: now.addingTimeInterval(120), microphoneReleased: true)
        try bridge.save("စာ", for: id)
        try bridge.publish(state)
        XCTAssertEqual(bridge.state(now: now.addingTimeInterval(119)), state)
        XCTAssertFalse(bridge.microphoneInUse(now: now))
        XCTAssertNil(bridge.state(now: now.addingTimeInterval(121)))
        state.phase = .listening
        try bridge.publish(state)
        XCTAssertNil(bridge.state(now: now))
        state.phase = .finished
        try bridge.publish(state)
        XCTAssertEqual(bridge.take(id), "စာ")
        XCTAssertNil(bridge.state(now: now))
    }

    func testReleasedShortcutErrorExpiresWithoutAnInsertablePhrase() throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let now = Date()
        var state = DictationBridge.State(session: UUID(), phase: .failed, preview: "အသံ မကြားရပါ။",
                                          expires: now.addingTimeInterval(3), microphoneReleased: true)
        try bridge.publish(state)
        XCTAssertEqual(bridge.state(now: now), state)
        XCTAssertNil(bridge.state(now: now.addingTimeInterval(4)))
        state.phrase = UUID()
        try bridge.publish(state)
        XCTAssertNil(bridge.state(now: now))
    }

    func testUnreadableResultRemainsAvailableForRetryUntilExpiry() throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let id = UUID()
        let url = bridge.directory.appendingPathComponent(id.uuidString + ".text")
        let state = DictationBridge.State(session: UUID(), phrase: id, phase: .finished, preview: "",
                                          expires: Date().addingTimeInterval(120), microphoneReleased: true)
        try Data([0xE1, 0x80]).write(to: url) // An incomplete UTF-8 scalar.
        try bridge.publish(state)
        XCTAssertNil(bridge.take(id))
        XCTAssertTrue(bridge.hasResult(id))
        XCTAssertEqual(bridge.state()?.phrase, id)
        XCTAssertNil(bridge.state(now: state.expires))

        try bridge.save("စာ", for: id)
        XCTAssertEqual(bridge.take(id), "စာ")
        XCTAssertNil(bridge.take(id))
        XCTAssertNil(bridge.state())
    }

    func testOnlyOneOfTwoKeyboardsCanClaimFinalPhrase() async throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let id = UUID()
        let text = "မြန်မာစာ"
        try bridge.save(text, for: id)
        async let first = bridge.take(id)
        async let second = bridge.take(id)
        let claims = await [first, second].compactMap { $0 }
        XCTAssertEqual(claims, [text])
        XCTAssertFalse(bridge.hasResult(id))
    }
}

final class TranslationBridgeTests: XCTestCase {
    func testMBoardShortcutClaimsOnceWithoutExportingDraft() throws {
        let bridge = TranslationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: bridge.directory) }
        let request = try bridge.begin(includesWholeField: true, supportsLongDrafts: true, translateInKeyboard: true)
        XCTAssertEqual(bridge.pending(), request)
        XCTAssertTrue(bridge.startReading(request))
        XCTAssertFalse(bridge.startReading(request))
        XCTAssertFalse(bridge.respond(to: request, selection: "private draft"))
        XCTAssertNil(bridge.takeReply(request))
        try bridge.acknowledge(request)
        XCTAssertTrue(bridge.wasReceived(request))
        bridge.finish(request)
        XCTAssertNil(bridge.pending())
        XCTAssertFalse(bridge.startReading(request))
    }

    func testTranslationLimitsUseGraphemesAndAnIndependentByteCeiling() {
        let atLimit = String(repeating: "👩🏽‍💻", count: 240)
        XCTAssertEqual(TranslationBridge.reply(for: atLimit), .selected(atLimit))
        XCTAssertEqual(TranslationBridge.reply(for: atLimit + "က"), .tooLong)
        let largeCluster = "a" + String(repeating: "\u{0301}", count: 2048)
        XCTAssertEqual(largeCluster.count, 1)
        XCTAssertEqual(TranslationBridge.reply(for: largeCluster), .tooLong)
        XCTAssertEqual(TranslationBridge.reply(for: " \n\t"), .noSelection)
    }

    func testLongDraftsRequireAnUpdatedWholeFieldRequest() throws {
        let bridge = TranslationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: bridge.directory) }
        let text = String(repeating: "က", count: 2_000)
        let old = try bridge.begin(includesWholeField: true)
        XCTAssertFalse(bridge.startReading(old))
        XCTAssertTrue(bridge.respond(to: old, selection: text))
        XCTAssertEqual(bridge.takeReply(old), .tooLong)
        let active = try bridge.begin(includesWholeField: true, supportsLongDrafts: true)
        XCTAssertTrue(bridge.startReading(active))
        XCTAssertFalse(bridge.startReading(active))
        XCTAssertNil(bridge.pending(now: active.invoked.addingTimeInterval(5)))
        XCTAssertTrue(bridge.respond(to: active, selection: text))
        XCTAssertEqual(bridge.takeReply(active), .selected(text))
        let next = try bridge.begin(includesWholeField: true, supportsLongDrafts: true)
        XCTAssertFalse(bridge.respond(to: active, selection: text))
        XCTAssertTrue(bridge.respond(to: next, selection: text + "က"))
        XCTAssertEqual(bridge.takeReply(next), .tooLong)
    }

    func testNextInvocationRetiresInterruptedTextEvenWhenSetupFails() throws {
        let bridge = TranslationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: bridge.directory) }
        let abandoned = try bridge.begin(includesWholeField: true)
        XCTAssertTrue(bridge.respond(to: abandoned, selection: "စာ"))
        try bridge.report(.missingModel, invoked: Date())
        XCTAssertNil(bridge.pending())
        XCTAssertNil(bridge.takeReply(abandoned))
        XCTAssertFalse(bridge.exists(abandoned))
        let published = try bridge.begin()
        try bridge.publish("unfinished", for: published)
        let next = try bridge.begin()
        XCTAssertNil(bridge.translation(published))
        bridge.finish(published)
        XCTAssertEqual(bridge.pending(), next)
    }

    func testTranslationSetupErrorsNeverRequestTextAndExpire() throws {
        let bridge = TranslationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: bridge.directory) }
        let now = Date()
        for issue in [TranslationBridge.SetupIssue.missingModel, .missingLanguage("Thai"), .unsupported("X"), .requiresNewerOS("Japanese")] {
            try bridge.report(issue, invoked: now)
            XCTAssertEqual(bridge.notice(now: now)?.issue, issue)
            XCTAssertNil(bridge.pending())
            XCTAssertNil(bridge.notice(now: now.addingTimeInterval(5)))
        }
        let request = try bridge.begin(includesWholeField: true)
        XCTAssertNil(bridge.notice())
        XCTAssertEqual(bridge.pending(), request)
    }

    func testSelectionIsBoundedClaimedOnceAndRemovedWhenConsumed() throws {
        let bridge = TranslationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: bridge.directory) }
        let old = try bridge.begin()
        XCTAssertTrue(bridge.respond(to: old, selection: String(repeating: "က", count: 241)))
        XCTAssertEqual(bridge.takeReply(old), .tooLong)
        XCTAssertNil(bridge.takeReply(old))
        XCTAssertFalse(bridge.respond(to: old, selection: "new"))
        let current = try bridge.begin()
        XCTAssertFalse(bridge.respond(to: old, selection: "wrong field"))
        bridge.finish(old)
        XCTAssertTrue(bridge.respond(to: current, selection: "မနက်"))
        XCTAssertEqual(bridge.takeReply(current), .selected("မနက်"))
        try bridge.publish("morning", for: current)
        XCTAssertEqual(bridge.translation(current), "morning")
        try bridge.acknowledge(current)
        XCTAssertTrue(bridge.wasReceived(current))
        bridge.finish(current)
        XCTAssertNil(bridge.translation(current))
        XCTAssertThrowsError(try bridge.publish("late", for: current))
        let stale = try bridge.begin(at: Date().addingTimeInterval(-6))
        XCTAssertFalse(bridge.respond(to: stale, selection: "private"))
    }
}
