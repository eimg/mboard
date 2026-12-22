import XCTest
@testable import MBoardCore

final class SpeechMemoryTests: XCTestCase {
    func testQueueDrainsBeforeRefusingPlayback() {
        let needed = SpeechMemory.conversion(pcmBytes: 22 * 48_000)
        let threshold = SpeechMemory.reserve + needed
        XCTAssertGreaterThanOrEqual(needed, 22 * 96_000)
        XCTAssertEqual(SpeechMemory.decision(available: threshold, needed: needed, queued: 1), .proceed)
        XCTAssertEqual(SpeechMemory.decision(available: threshold - 1, needed: needed, queued: 1), .drain)
        XCTAssertEqual(SpeechMemory.decision(available: threshold - 1, needed: needed, queued: 0), .stop)
    }

    func testLookAheadDrainsInOrderAndNeverStrandsAPartialSentence() {
        var reserve = SpeechReserve()
        func append(_ value: UInt8, seconds: Int, end: Bool) {
            reserve.append(Data(repeating: value, count: seconds * 48_000),
                           phraseEnd: end, sentenceEnd: end, renderSeconds: 0.5)
        }
        append(1, seconds: 2, end: true)
        XCTAssertFalse(reserve.ready(rate: 1, playing: false))
        append(2, seconds: 2, end: false)
        XCTAssertTrue(reserve.ready(rate: 1, playing: false))
        append(3, seconds: 3, end: true)
        append(4, seconds: 8, end: false)
        XCTAssertTrue(reserve.full(seconds: 15))
        XCTAssertEqual(reserve.conversionBytes, SpeechMemory.conversion(pcmBytes: 96_000))
        XCTAssertEqual(reserve.take(), Data(repeating: 1, count: 96_000))
        XCTAssertFalse(reserve.full(seconds: 15))
        XCTAssertEqual(reserve.take(), Data(repeating: 2, count: 96_000) + Data(repeating: 3, count: 144_000))
        XCTAssertFalse(reserve.ready(rate: 1, playing: true))
        XCTAssertFalse(reserve.full(seconds: 5))
        append(5, seconds: 12, end: false)
        XCTAssertTrue(reserve.hasSentence)
        XCTAssertEqual(reserve.take().count, 20 * 48_000)
        append(6, seconds: 1, end: false)
        reserve.finish()
        XCTAssertEqual(reserve.take().first, 6)
        XCTAssertEqual(reserve.bytes, 0)
    }

    func testStartupBudgetAndSimulator() {
        for stage in [SpeechMemory.renderer, SpeechMemory.window, SpeechMemory.engine] {
            XCTAssertEqual(SpeechMemory.decision(available: SpeechMemory.reserve, needed: stage, queued: 0), .stop)
            XCTAssertEqual(SpeechMemory.decision(available: nil, needed: stage, queued: 0), .proceed)
        }
    }
}
