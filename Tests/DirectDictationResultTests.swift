import XCTest
@testable import MBoardCore

final class DirectDictationResultTests: XCTestCase {
    private let original = HostContext(document: UUID(), before: "hello", after: "", selection: nil)
    private let now = Date(timeIntervalSince1970: 1_000)

    func testQuietSpeechRequiresContrastAndGainIsBounded() {
        for background: Float in [0.0003, 0.003, 0.008] {
            var levels = SpeechLevels()
            for _ in 0..<150 { XCTAssertFalse(levels.detectsSpeech(background, seconds: 0.04)) }
            XCTAssertTrue(levels.detectsSpeech(background * 4 + 0.001, seconds: 0.04))
            XCTAssertFalse(levels.detectsSpeech(background, seconds: 0.04))
        }
        XCTAssertEqual(SpeechLevels.gain(peak: 0), 1)
        XCTAssertEqual(SpeechLevels.gain(peak: 0.0001), 8)
        let ordinary = [Int16.min, -5, 0, 15, Int16.max].withUnsafeBytes { Data($0) }
        XCTAssertEqual(SpeechLevels.recognitionPCM(ordinary), ordinary)
    }

    func testUnchangedCaretAutomaticallyConsumesThePhraseExactlyOnce() {
        var result = DirectDictationResult()
        let id = result.begin(at: original)
        result.complete("မြန်မာစာ", phrase: id, now: now)
        XCTAssertEqual(result.take(id, at: original, eligible: true, automatically: true, now: now), "မြန်မာစာ")
        XCTAssertNil(result.take(id, at: original, eligible: true, now: now))
    }

    func testTypingOrMovingAwayAndBackRequiresExplicitInsertion() {
        for changed in [HostContext(document: original.document, before: "hello!", after: "", selection: nil),
                        HostContext(document: original.document, before: "hell", after: "o", selection: nil)] {
            var result = DirectDictationResult()
            let id = result.begin(at: original)
            result.observe(changed, eligible: true)
            result.observe(original, eligible: true)
            result.complete("စာ", phrase: id, now: now)
            XCTAssertNil(result.take(id, at: original, eligible: true, automatically: true, now: now))
            XCTAssertEqual(result.take(id, at: changed, eligible: true, now: now), "စာ")
        }
    }

    func testEquivalentSpellingChangeRequiresExplicitInsertion() {
        let start = HostContext(document: original.document, before: "Café", after: "", selection: nil)
        let changed = HostContext(document: original.document, before: "Cafe\u{301}", after: "", selection: nil)
        var result = DirectDictationResult()
        let id = result.begin(at: start)
        result.complete("စာ", phrase: id, now: now)
        XCTAssertNil(result.take(id, at: changed, eligible: true, automatically: true, now: now))
        XCTAssertEqual(result.take(id, at: changed, eligible: true, now: now), "စာ")
    }

    func testHidingKeyboardAndSelectingTextProtectsTheResult() {
        var result = DirectDictationResult()
        let id = result.begin(at: original)
        result.observe(original, eligible: false)
        result.complete("စာ", phrase: id, now: now)
        XCTAssertNil(result.take(id, at: original, eligible: true, automatically: true, now: now))
        XCTAssertNil(result.take(id, at: original, eligible: false, now: now))
        let otherField = HostContext(document: UUID(), before: "", after: "", selection: nil)
        XCTAssertEqual(result.take(id, at: otherField, eligible: true, now: now), "စာ")
    }

    func testExpiredAndReplacedPhrasesCannotBeInserted() {
        var result = DirectDictationResult()
        let stale = result.begin(at: original)
        let current = result.begin(at: original)
        result.complete("old", phrase: stale, now: now)
        XCTAssertNil(result.pending(now: now))
        result.complete("new", phrase: current, now: now)
        XCTAssertNil(result.take(stale, at: original, eligible: true, now: now))
        XCTAssertNotNil(result.pending(now: now.addingTimeInterval(119)))
        XCTAssertNil(result.take(current, at: original, eligible: true, now: now.addingTimeInterval(120)))
        XCTAssertNil(result.pending(now: now))
    }

    func testCanceledCompletionsAndResetCannotRestoreText() {
        var result = DirectDictationResult()
        let canceled = result.begin(at: original)
        result.cancel()
        result.complete("old", phrase: canceled, now: now)
        XCTAssertNil(result.pending(now: now))
        let id = result.begin(at: original)
        result.complete("new", phrase: id, now: now)
        result.reset()
        XCTAssertNil(result.take(id, at: original, eligible: true, now: now))
    }
}
