import XCTest
@testable import MBoardCore

final class SavedAudioTests: XCTestCase {
    func testIndependentSavesAndDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedAudioStore(root: root)
        XCTAssertEqual(try store.load(), [])
        let first = SavedAudio(text: "  မင်္ဂလာပါ။\nHello!", voice: .shoon, speed: 1.2)
        try store.save(first)
        let second = SavedAudio(text: first.text, voice: .htetMyat, speed: 0.8)
        try store.save(second)
        XCTAssertThrowsError(try store.save(first))
        let items = try store.load()
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.contains(first))
        XCTAssertTrue(items.contains(second))
        XCTAssertEqual(items.map(\.created), [first.created, second.created].sorted(by: >))
        let audio = try store.folder(first.id).appendingPathComponent(SavedAudioStore.audioName)
        try Data([1, 2]).write(to: audio)
        try store.delete(first.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio.path))
        XCTAssertEqual(try store.load(), [second])
        let third = SavedAudio(text: String(repeating: "ကျောင်း", count: 10_000), voice: .thazin, speed: 1)
        try store.save(third)
        let cached = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        XCTAssertEqual(try store.load(reusing: cached), try store.load())
    }

    func testReadingLimitsPreserveStacksAndBoundEachSection() throws {
        for limit in [ReadingLimit.keyboard, .reader] {
            let text = String(repeating: "ကျောင်း", count: limit.units)
            XCTAssertEqual(limit.count(text), limit.units)
            XCTAssertNil(limit.count(text + "က"))
            XCTAssertTrue(TranslationDraft.oversized(text))
            let parts = try ReadingLimit.sections(text)
            XCTAssertEqual(parts.joined(), text)
            XCTAssertTrue(parts.allSatisfy { !TranslationDraft.oversized($0) && $0.hasSuffix("ကျောင်း") })
            let dense = String(repeating: "က" + String(repeating: "\u{1037}", count: 9), count: limit.bytes / 30)
            let exact = dense + String(repeating: "x", count: limit.bytes % 30)
            XCTAssertNotNil(limit.count(exact))
            XCTAssertNil(limit.count(exact + "x"))
        }
        let first = String(repeating: "မြန်မာ ", count: 300) + "ပြီးပါပြီ။"
        let mixed = first + "\n" + String(repeating: "Hello world ", count: 150)
        let sections = try ReadingLimit.sections(mixed)
        XCTAssertEqual(sections.first, first)
        XCTAssertEqual(sections.joined(), mixed)
        let prefix = String(repeating: "က", count: 1499)
        for unit in ["ႎန်", "တ္ၚဲ"] {
            let reading = prefix + unit + String(repeating: "က", count: 501)
            XCTAssertEqual(try ReadingLimit.sections(reading).first, prefix + unit)
        }
        XCTAssertNil(ReadingLimit.reader.count("က" + String(repeating: "\u{1037}", count: 11_000)))
    }

    func testDamagedMetadataDoesNotHideOtherReadingsOrTriggerSynthesis() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let store = SavedAudioStore(root: root)
        let good = SavedAudio(text: "မြန်မာ", voice: .shoon, speed: 1)
        let oversized = SavedAudio(text: "Padded", voice: .thazin, speed: 1)
        try store.save(good)
        try store.save(oversized)
        let file = try store.folder(oversized.id).appendingPathComponent("reading.json")
        // JSON permits unbounded trailing whitespace. No writer emits such a request.
        var data = try Data(contentsOf: file)
        data.append(Data(repeating: 0x20, count: 2 << 20))
        try data.write(to: file)
        XCTAssertEqual(try store.load(), [good])

        let directory = try store.folder(UUID()).appendingPathComponent("reading.json")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent(UUID().uuidString))
        XCTAssertEqual(try store.load(), [good])
        XCTAssertTrue(manager.fileExists(atPath: directory.path))
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testRejectInvalidAndIncompleteItems() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedAudioStore(root: root)
        for text in ["  \n", "broken\0text", String(repeating: "x", count: 10_001)] {
            XCTAssertThrowsError(try store.save(SavedAudio(text: text, voice: .shoon, speed: 1)))
        }
        XCTAssertThrowsError(try store.save(SavedAudio(text: "Hello", voice: .shoon, speed: 0)))
        try FileManager.default.createDirectory(at: store.folder(UUID()), withIntermediateDirectories: true)
        XCTAssertEqual(try store.load(), [])
    }
}
