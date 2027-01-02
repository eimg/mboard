import XCTest
@testable import MBoardCore

final class KeyboardToolsTests: XCTestCase {
    func testOldBurmeseSizeMigratesIndependentlyOfHeightAndEnglish() throws {
        var choices = KeyboardPreferences.Choices()
        choices.keycapFontSize = .smaller
        choices.keyboardHeight = .taller
        XCTAssertEqual(KeyboardScale.current(choices, file: nil)[.burmeseLabels], 90)
        let old = try JSONDecoder().decode(KeyboardScale.self, from: Data(#"{"height":115}"#.utf8))
        var scale = old.migrating(choices)
        XCTAssertEqual(scale[.height], 115)
        XCTAssertEqual(scale[landscape: false], DockPosition())
        scale[landscape: false] = DockPosition(lift: 35, width: 85, alignment: 100)
        XCTAssertEqual(scale[.burmeseLabels], 90)
        XCTAssertEqual(scale[.englishLabels], 100)
        scale[.englishLabels] = 999
        scale[.burmeseLabels] = 100
        let decoded = try JSONDecoder().decode(KeyboardScale.self, from: JSONEncoder().encode(scale))
        XCTAssertEqual(decoded.migrating(choices)[.burmeseLabels], 100)
        XCTAssertEqual(decoded[.englishLabels], 150)
        XCTAssertEqual(decoded.height, 115)
        XCTAssertEqual(decoded[landscape: false], DockPosition(lift: 35, width: 85, alignment: 100))
        XCTAssertEqual(decoded[landscape: true], DockPosition())
        scale[.height] = 75
        scale[.burmeseLabels] = 1
        XCTAssertEqual(scale[.burmeseLabels], 75)
        XCTAssertEqual(scale[.englishLabels], 150)
    }

    func testInlineDraftUsesSpareHeightAndCompactsTheFields() {
        func height(_ available: CGFloat, keys: CGFloat, saved: Bool = true, pad: Bool = false) -> CGFloat {
            KeyboardSizing.draftHeight(available: available, keys: keys, pad: pad,
                                       saved: saved, compact: available < 480)
        }
        XCTAssertEqual(height(852, keys: 285), 208)
        XCTAssertEqual(height(780, keys: 285), 183, accuracy: 0.1)
        XCTAssertLessThan(height(390, keys: 190), height(667, keys: 285))
        XCTAssertEqual(height(852, keys: 285, saved: false), 160)
        XCTAssertEqual(height(1000, keys: 380, pad: true), 170, accuracy: 0.1)
        let large = KeyboardSizing.draftHeight(available: 667, keys: 285, pad: false, saved: true,
                                              compact: false, fieldHeight: 64)
        XCTAssertGreaterThan(large, height(667, keys: 285))
    }

    func testCustomHeightReservesEmojiAndHostSpace() {
        for language in [Language.burmese, .english] {
            for numbers in [false, true] {
                func size(_ percent: Int) -> CGFloat {
                    KeyboardSizing(isPad: false, width: 390, availableHeight: 844, compact: false,
                                   language: language, numberRow: numbers, heightPercent: percent).typingHeight
                }
                for percent in [75, 100, 150] {
                    func layout(_ emoji: Bool, _ height: CGFloat) -> KeyboardSizing {
                        KeyboardSizing(isPad: false, width: 390, availableHeight: height, compact: height < 400,
                                       language: language, numberRow: numbers, emojiRow: emoji, heightPercent: percent)
                    }
                    let enabled = layout(true, 844)
                    XCTAssertTrue(enabled.showsEmojiRow)
                    let disabled = layout(false, 844)
                    XCTAssertEqual(enabled.letterKeyHeight, disabled.letterKeyHeight)
                    XCTAssertEqual(enabled.typingHeight - disabled.typingHeight,
                                   KeyboardSizing.emojiRowHeight + KeyboardSizing.emojiRowTopInset, accuracy: 0.01)
                    XCTAssertLessThanOrEqual(enabled.typingHeight + KeyboardSizing.topInset, 844 * 0.70)
                    XCTAssertFalse(layout(true, 280).showsEmojiRow)
                }
                XCTAssertLessThan(size(75), size(100))
                XCTAssertLessThan(size(120), size(150))
                XCTAssertLessThanOrEqual(size(150) + 10 + 140 - 33, 844 * 0.70)
                XCTAssertEqual(size(500), size(150))
            }
        }
    }

    func testSavedTextSearchMatchesTitleAndFullBodyWhileComposing() {
        let item = SavedText(title: "Greeting", text: String(repeating: "Hello ", count: 30) + "မင်္ဂလာပါ")
        XCTAssertTrue(item.matches("greet"))
        XCTAssertTrue(item.matches("HELLO"))
        XCTAssertTrue(item.matches("မင်္ဂ"))
        XCTAssertTrue(item.matches(""))
        XCTAssertFalse(item.matches("Goodbye"))
    }

    func testSavedTextGridKeepsGroupsSeparateAndFindsCardsAfterReflow() {
        let items = (0..<9).map { SavedText(text: "Reply \($0)", pinned: $0 == 0) }
        for columns in 1...3 {
            let grid = SavedTextGrid(items, columns: columns)
            XCTAssertEqual(grid.row(for: items[0].id), 1)
            XCTAssertEqual(grid.row(for: items[1].id), 3)
            for (offset, item) in items.dropFirst().enumerated() {
                let row = 3 + offset / columns
                XCTAssertEqual(grid.row(for: item.id), row)
                XCTAssertEqual(grid.firstCard(from: row), items[1 + offset / columns * columns].id)
            }
            XCTAssertNil(grid.row(for: UUID()))
        }
    }

    func testSavedTextRejectsStaleEditsAfterUnicodeSpellingChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        var item = SavedText(text: "café")
        let original = try store.save([item], replacing: [])
        item.text = "cafe\u{301}"
        try store.save([item], replacing: original)
        XCTAssertThrowsError(try store.save([], replacing: original))
    }

    func testSavedTextSnapshotTracksRewritesAndRemoval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        let empty = try XCTUnwrap(store.changes(since: nil))
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertNil(try store.changes(since: empty))
        var item = SavedText(text: "က")
        try store.save([item], replacing: [])
        let first = try XCTUnwrap(store.changes(since: empty))
        XCTAssertEqual(first.items, [item])
        XCTAssertEqual(SavedTextStore.addedID(in: first.items, since: empty.items), item.id)
        XCTAssertNil(try store.changes(since: first))
        item.text = "ခ"
        try store.save([item], replacing: first.items)
        let changed = try XCTUnwrap(store.changes(since: first))
        XCTAssertEqual(changed.items, [item])
        XCTAssertNil(SavedTextStore.addedID(in: changed.items, since: first.items))
        try FileManager.default.removeItem(at: root)
        XCTAssertEqual(try store.changes(since: changed)?.items, [])
    }

    func testSavedTextBoundsDamagedFilesButAcceptsMaximumEscapedLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        let items = (0..<SavedTextStore.limit).map { _ in
            SavedText(title: String(repeating: "\u{1}", count: 80),
                      text: "a" + String(repeating: "\u{1}", count: 4095))
        }
        try store.save(items, replacing: [])
        XCTAssertTrue(try store.load() == items)
        let previous = try store.changes(since: nil)
        let file = root.appendingPathComponent("SavedText/items.json")
        let damaged = Data("[]".utf8) + Data(repeating: 32, count: 4 * 1024 * 1024)
        try damaged.write(to: file)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.changes(since: previous))
        XCTAssertThrowsError(try store.save([], replacing: []))
        XCTAssertTrue(try Data(contentsOf: file) == damaged)
    }

    func testSavedTextRoundTripsAndRejectsInvalidOrStaleChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        let first = SavedText(title: "  Reply ", text: "  \n\n\nမင်္ဂလာပါ\nhello 👋🏽  ")
        XCTAssertEqual(first.displayTitle, "Reply")
        XCTAssertEqual(first.preview, "မင်္ဂလာပါ\nhello 👋🏽")
        let pinned = SavedText(text: "Other", pinned: true)
        XCTAssertEqual(try store.load(), [])
        try store.save([first, pinned], replacing: [])
        XCTAssertEqual(try store.load(), [pinned, first])
        XCTAssertThrowsError(try store.save([first], replacing: []))
        XCTAssertThrowsError(try store.save([first, first], replacing: [pinned, first]))
        XCTAssertFalse(SavedText(text: " \n").valid)
        XCTAssertFalse(SavedText(text: String(repeating: "a", count: 4097)).valid)
        XCTAssertEqual(try store.load().last?.text.utf8.map { $0 }, first.text.utf8.map { $0 })
        try store.save([], replacing: [pinned, first])
        XCTAssertTrue(try store.load().isEmpty)
    }
}
