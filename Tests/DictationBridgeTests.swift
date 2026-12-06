import XCTest
@testable import MBoardCore

final class DictationBridgeTests: XCTestCase {
    func testExpiredSessionAndStaleKeyboardCommandAreIgnored() throws {
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try bridge.prepare()
        defer { bridge.clear() }
        let now = Date()
        let session = UUID()
        try bridge.publish(.init(session: session, phrase: nil, phase: .ready, preview: "", expires: now.addingTimeInterval(8)))
        XCTAssertEqual(bridge.state(now: now)?.session, session)
        XCTAssertNil(bridge.state(now: now.addingTimeInterval(9)))
        try bridge.send(.init(session: session, id: UUID(), previousPhrase: nil, action: .start, issued: now))
        XCTAssertNotNil(bridge.command(now: now))
        XCTAssertNil(bridge.command(now: now.addingTimeInterval(6)))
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
