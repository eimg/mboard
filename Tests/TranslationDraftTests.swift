import XCTest
@testable import MBoardCore

final class TranslationDraftTests: XCTestCase {
    func testExplicitLineBreaksStayOutOfModelInput() throws {
        let source = "\n  မင်္ဂလာပါ။ နေကောင်းလား။\r\n \t\r\nကျောင်း\u{2028}မြန်မာ\u{2029}\n"
        let parts = try TranslationDraft.parts(source) { text in
            XCTAssertFalse(text.contains(where: \.isNewline))
            return true
        }
        XCTAssertEqual(parts.map(\.text), ["မင်္ဂလာပါ။ နေကောင်းလား။", "ကျောင်း", "မြန်မာ"])
        let rendered = try parts.map { try $0.rendered($0.text) }.joined()
        XCTAssertEqual(Array(rendered.utf8), Array(source.utf8))
        XCTAssertTrue(TranslationDraft.needsSections(source))
        XCTAssertThrowsError(try TranslationDraft.parts(" \n\r\n ", fits: { _ in true }))
        XCTAssertThrowsError(try parts[1].rendered("  \n "))
    }

    func testLineFormattingSurvivesTokenSplitsAndSectionLimit() throws {
        let text = String(repeating: "ကျောင်း", count: 25)
        let parts = try TranslationDraft.parts(text + "\n\n" + text) { $0.utf8.count <= 5 * "ကျောင်း".utf8.count }
        XCTAssertGreaterThan(parts.count, 2)
        XCTAssertEqual(parts.filter { $0.separator == "\n\n" }.count, 1)
        XCTAssertEqual(parts.map(\.text).joined(), text + text)
        let full = String(repeating: "က\n\n", count: 128)
        XCTAssertEqual(try TranslationDraft.parts(full, fits: { _ in true }).count, 128)
        XCTAssertThrowsError(try TranslationDraft.parts(full + "က", fits: { _ in true }))
    }

    @MainActor func testSecondLanguagePassPreservesLinesOrFailsAsAWhole() async throws {
        var calls = [String]()
        let input = "\nHello. How are you?\r\n\r\n  See you tomorrow.\n"
        let result = try await TranslationDraft.translateLines(input) { line in
            calls.append(line)
            return calls.count == 1 ? " Bonjour.\nComment ça va ? " : "À demain."
        }
        XCTAssertEqual(calls, ["Hello. How are you?", "See you tomorrow."])
        XCTAssertEqual(result, "\nBonjour. Comment ça va ?\r\n\r\n  À demain.\n")
        do {
            _ = try await TranslationDraft.translateLines(input) { $0.hasPrefix("Hello") ? "Bonjour" : "" }
            XCTFail("An empty second line must fail the entire translation")
        } catch TranslationDraft.Failure.invalidInput {}
    }

    func testBurmeseSpellingUnitsAndMixedText() {
        let examples = [
            ["ကျောင်း", "မြန်", "မာ", "စာ"], ["မ", "င်္ဂ", "လာ", "ပါ", "။"],
            ["သ", "င်္ကြန်"], ["က", "မ္ဘာ"], ["စ", "က္ကူ"], ["မြို့", "ကြွေ", "ငြိမ်း"],
            ["နေ", "ကောင်း", "လား", "။"], ["ပြည်", "ထောင်", "စု"], ["အ", "င်္ဂ", "လိပ်"],
            ["ကျောင်း", " ", "၁", "၂", "၊", "A", "e\u{301}", "👩🏽‍💻", "\r\n", "မြန်"]
        ]
        for expected in examples {
            XCTAssertEqual(TranslationDraft.Units(expected.joined()[...]).map(String.init), expected)
        }
    }

    func testTokenAndLengthCutsKeepWholeStacks() throws {
        let source = String(repeating: "က", count: 179) + "က္က" + String(repeating: "မ", count: 100)
        let parts = try TranslationDraft.parts(source, fits: { _ in true })
        XCTAssertTrue(parts[0].text.hasSuffix("က္က"))
        XCTAssertEqual(parts.map(\.text).joined(), source)
        for unit in ["ကျောင်း", "က္က", "င်္ကြန်", "မြန်", "ႎန်", "တ္ၚဲ", "👩🏽‍💻"] {
            let run = String(repeating: unit, count: 251)
            let sections = try TranslationDraft.parts(run, fits: { $0.utf8.count <= 17 * unit.utf8.count })
            XCTAssertTrue(sections.allSatisfy { $0.text == String(repeating: unit, count: $0.text.utf8.count / unit.utf8.count) })
            XCTAssertEqual(Array(sections.map(\.text).joined().utf8), Array(run.utf8))
            XCTAssertThrowsError(try TranslationDraft.parts(unit, fits: { $0.utf8.count < unit.utf8.count }))
        }
    }

    func testLimitsAndShortcutIsolation() throws {
        let text = String(repeating: "မြန်", count: 2_000)
        XCTAssertEqual(TranslationDraft.writtenCount("ကျောင်း မြန်မာ။"), 5)
        XCTAssertEqual(TranslationDraft.writtenCount(text), 2_000)
        XCTAssertNil(TranslationDraft.writtenCount(text + "က"))
        XCTAssertNil(TranslationDraft.writtenCount(String(repeating: "ကျောင်း", count: 2_000)))
        XCTAssertEqual(text.count, 4_000)
        XCTAssertEqual(TranslationBridge.reply(for: text, longDraft: true), .selected(text))
        XCTAssertEqual(TranslationBridge.reply(for: text + "က", longDraft: true), .tooLong)
        XCTAssertTrue(TranslationDraft.oversized(String(repeating: "ကျောင်း", count: 2_000)))
        XCTAssertGreaterThan(text.utf8.count, 4_096)
        XCTAssertEqual(TranslationBridge.reply(for: text), .tooLong)
        let parts = try TranslationDraft.parts(text, fits: { $0.count <= 100 })
        XCTAssertEqual(parts.map(\.text).joined(), text)
        XCTAssertTrue(parts.allSatisfy { !$0.text.isEmpty && $0.text.count <= 100 })
        XCTAssertThrowsError(try TranslationDraft.parts(text + "က", fits: { _ in true }))
        XCTAssertThrowsError(try TranslationDraft.parts("က" + String(repeating: "\u{1037}", count: 12_000), fits: { _ in true }))
    }

    func testPreservesSentencesAndParagraphsWithoutPartialResults() throws {
        let short = "မင်္ဂလာပါ။ နေကောင်းလား။"
        let original = try TranslationDraft.parts(short, fits: { _ in true })
        XCTAssertEqual(original.map(\.text), [short])
        let text = "မင်္ဂလာပါ။နေကောင်းလား။\n\n" + String(repeating: "မြန်မာစာ ရေးကြမယ်။ ", count: 25)
        let parts = try TranslationDraft.parts(text, fits: { _ in true })
        XCTAssertEqual(parts.count, 27)
        XCTAssertEqual(parts[0].separator, " ")
        XCTAssertEqual(parts[1].separator, "\n\n")
        XCTAssertEqual(parts.last?.separator, "")
        XCTAssertThrowsError(try TranslationDraft.parts(text + "\0", fits: { _ in true }))
        XCTAssertThrowsError(try TranslationDraft.parts(text, fits: { !$0.contains("နေ") }))
    }
}
