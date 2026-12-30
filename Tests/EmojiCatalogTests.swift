import XCTest
@testable import MBoardCore

final class EmojiCatalogTests: XCTestCase {
    private func catalog(version: Double = 18) throws -> EmojiCatalog {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let tsv = try String(contentsOf: root.appendingPathComponent("Keyboard/Resources/Emoji.tsv"), encoding: .utf8)
        return EmojiCatalog(tsv: tsv, maximumVersion: version)
    }

    func testPickerStaysInItsDocumentAndSearchRequiresTheExactHostPosition() {
        let document = UUID()
        let original = HostContext(document: document, before: "Café", after: "က", selection: nil)
        let selected = HostContext(document: document, before: "Café", after: "က", selection: "go")
        let switched = HostContext(document: UUID(), before: "Café", after: "က", selection: nil)
        let missing = HostContext(document: nil, before: "Café", after: "က", selection: nil)
        var target = EmojiInputTarget(document: document)
        XCTAssertFalse(EmojiInputTarget(document: nil).accepts(missing))
        XCTAssertTrue(target.accepts(selected))
        XCTAssertFalse(target.accepts(switched))
        target.search = original
        XCTAssertTrue(target.accepts(original))
        XCTAssertFalse(target.accepts(switched))
        XCTAssertFalse(target.accepts(missing))
        XCTAssertFalse(target.accepts(selected))
        XCTAssertFalse(target.accepts(HostContext(document: document, before: "Caf", after: "éက", selection: nil)))
        XCTAssertFalse(target.accepts(HostContext(document: document, before: "Cafe\u{301}", after: "က", selection: nil)))
        let inserted = HostContext(document: document, before: "Café🎈", after: "က", selection: nil)
        target.search = inserted
        XCTAssertTrue(target.accepts(inserted))
        XCTAssertFalse(target.accepts(original))
    }

    func testCommonQueriesFindIntendedEmojiWithoutSubstringNoise() throws {
        let catalog = try catalog()
        func matches(_ query: String) -> [String] { catalog.matches(query).map(\.glyph) }
        XCTAssertTrue(matches("happy").contains("😊"))
        XCTAssertTrue(matches("thanks").contains("🙏"))
        XCTAssertTrue(matches("THANK YOU").contains("🙏"))
        XCTAssertTrue(matches("love").contains("❤️"))
        XCTAssertFalse(matches("love").contains("🇸🇮"))
        XCTAssertTrue(matches("lol").contains("😂"))
        XCTAssertFalse(matches("lol").contains("🍭"))
        XCTAssertTrue(matches("ကြောင်").contains("🐱"))
        XCTAssertEqual(matches("မင်္ဂလာပါ").first, "👋")
        XCTAssertTrue(matches("ဟားဟား").contains("😂"))
        XCTAssertTrue(matches("ချစ်တယ်").contains("❤️"))
        XCTAssertTrue(matches("ခဲဖျက်").contains("🪌"))
        XCTAssertTrue(matches("ကျေးဇူး").contains("🙏"))
        for (query, glyph) in [("အသဲ", "❤️"), ("ဟဲဟဲ", "🤭"), ("လွမ်းတယ်", "🥺"),
                                ("သင်္ကြန်", "💦"), ("သီတင်းကျွတ်", "🪔"), ("မွေးနေ့", "🥳")] {
            XCTAssertTrue(matches(query).prefix(8).contains(glyph), query)
        }
        XCTAssertEqual(matches("🩷"), ["🩷"])
        XCTAssertEqual(matches("  "), [])
        XCTAssertTrue(catalog.matches("hand").allSatisfy { !$0.hasSkinTone })
    }

    func testTypingUsesOnlyExactPhrasesAndPreservesWordChoices() {
        XCTAssertEqual(EmojiSuggestions.match(before: "အရမ်းချစ်တယ်", language: .burmese), "❤️")
        XCTAssertEqual(EmojiSuggestions.match(before: "ကျေးဇူးပါ", language: .burmese), "🙏")
        XCTAssertEqual(EmojiSuggestions.match(before: "A HAPPY Birthday", language: .english), "🎂")
        for text in ["နှလုံး", "နှလုံးရောဂါ", "ချစ်တ", "မချစ်တယ်"] {
            XCTAssertNil(EmojiSuggestions.match(before: text, language: .burmese))
        }
        for text in ["this", "glove", "love ", "a@hello", "not.thanks"] {
            XCTAssertNil(EmojiSuggestions.match(before: text, language: .english))
        }
        let literal = Completion(title: "love", suffix: "", action: .keep)
        let words = ["loves", "loved", "lovely"].map { Completion(title: $0, suffix: "") }
        XCTAssertEqual(EmojiSuggestions.adding("❤️", to: words).map(\.title), ["loves", "loved", "❤️"])
        XCTAssertEqual(EmojiSuggestions.adding("❤️", to: [words[0], literal]).last, literal)
    }

    func testAllTonedSequencesHaveBrowsableParents() throws {
        let catalog = try catalog()
        XCTAssertEqual(catalog.items.count, 3963)
        let bases = catalog.categories.flatMap(\.items)
        XCTAssertEqual(bases.count, 1923)
        let variants = bases.flatMap { catalog.variants(for: $0) }
        XCTAssertEqual(Set(variants.filter(\.hasSkinTone).map(\.glyph)),
                       Set(catalog.items.filter(\.hasSkinTone).map(\.glyph)))
        for glyph in ["👯", "👯‍♂️", "👯‍♀️", "🤼", "🤼‍♂️", "🤼‍♀️"] {
            let item = try XCTUnwrap(bases.first { $0.glyph == glyph })
            XCTAssertEqual(catalog.variants(for: item).count, 26)
        }
        XCTAssertEqual(try self.catalog(version: 17).items.count, 3944)
    }

    func testVersionFilteringAppliesToSearchRecentsAndToneVariants() throws {
        let old = try catalog(version: 14)
        let modern = try catalog()
        XCTAssertFalse(old.items.contains { $0.glyph == "🩷" })
        XCTAssertTrue(modern.items.contains { $0.glyph == "🩷" })
        XCTAssertTrue(old.matches("pink heart").isEmpty)
        XCTAssertTrue(old.recent(glyphs: ["🩷"]).isEmpty)
        let handshake = try XCTUnwrap(old.items.first { $0.glyph == "🤝" })
        XCTAssertGreaterThan(old.variants(for: handshake).count, 5)
        XCTAssertTrue(old.variants(for: handshake).allSatisfy { $0.version <= 14 })
    }

    func testSavedRecentsKeepToneAndOrderWithoutDuplicatesOrUnknownEntries() throws {
        let catalog = try catalog()
        let saved = catalog.recent(glyphs: ["invalid", "👍🏽", "❤️", "👍🏽", "😂"])
        XCTAssertEqual(saved.map(\.glyph), ["👍🏽", "❤️", "😂"])
        let history = catalog.recentHistory(from: ["👍🏽", "❤️", "👍🏻", "😂"])
        XCTAssertEqual(history.newestFirst.count, 4)
        let row = catalog.typingRow(history)
        XCTAssertEqual(Array(row.prefix(saved.count)), saved)
        XCTAssertEqual(Set(row.map(\.base)).count, EmojiRecents.capacity)
        XCTAssertEqual(catalog.typingRow(EmojiRecents()).count, EmojiRecents.capacity)
        XCTAssertEqual(catalog.recent(glyphs: catalog.items.prefix(50).map(\.glyph)).count, EmojiRecents.capacity)
    }

    func testFixedSlotHistoryMigratesInLastUsedOrder() throws {
        let catalog = try catalog()
        let saved = ["slots": ["😂", "👍🏽", "❤️"], "newestFirst": ["❤️", "unknown", "👍🏽", "❤️"]]
        XCTAssertEqual(catalog.recentHistory(from: saved).newestFirst.map(\.glyph), ["❤️", "👍🏽", "😂"])
    }
}
