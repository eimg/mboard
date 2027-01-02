import Foundation
import XCTest
@testable import MBoardCore

@MainActor
private final class EditingHost: BurmeseEditHost {
    var document = UUID()
    var left: String
    var right: String
    var marked: String?
    var selected: String?
    var limit = 100
    var utf16Limit: Int?
    var delaysUnmarkContext = false
    var delaysInsertContext = false
    var afterUnmark: ((EditingHost) -> Void)?
    var afterInsert: ((EditingHost, String) -> Void)?
    var afterDelete: ((EditingHost) -> Void)?
    var onEndProbe: ((EditingHost) -> Void)?
    var cachedContext: HostContext?
    var movesByGrapheme = false
    private var splitSurrogate: String?
    var ignoresCaretMoves = false
    var stripsJoiner = false
    var deletesScalar = false
    var paragraphContext = false
    var hiddenAtEnd: Int?
    var hidesRight = false
    var hidesLeft = false
    var nilAtEmptyEdges = false
    var excludesMark = false
    var maximumLength: Int?
    var rejectedInput: String?
    var hidesLeftAfterDeletion = false
    var rejectDeletesAfter: Int?
    private(set) var deletions = 0
    private(set) var contextReads = 0
    private(set) var caretMoves = 0
    private(set) var movesLeftFromPrebase = 0

    init(_ left: String = "", right: String = "") {
        self.left = left
        self.right = right
    }

    var text: String { left + (selected ?? marked ?? "") + right }
    var hasText: Bool { !text.isEmpty }
    var context: HostContext {
        contextReads += 1
        let visibleLeft = left + (excludesMark ? "" : (marked ?? ""))
        if let hiddenAtEnd {
            // UIKit can show the complete prefix while walking, then expose
            // only the last paragraphs until the next end probe.
            let before = right.isEmpty ? String(visibleLeft.dropFirst(hiddenAtEnd)) : visibleLeft
            let after = String(right.prefix { $0 != "\n" })
            return HostContext(document: document, before: before.isEmpty ? nil : before,
                               after: after.isEmpty ? nil : after, selection: selected)
        }
        if paragraphContext {
            let before = visibleLeft.last == "\n" ? "\n" : String(visibleLeft.reversed().prefix { $0 != "\n" }.reversed())
            let after = String(right.prefix { $0 != "\n" })
            return HostContext(document: document, before: before.isEmpty ? nil : before,
                               after: after.isEmpty ? nil : after, selection: selected)
        }
        if let limit = utf16Limit {
            return HostContext(document: document, before: (visibleLeft as NSString).substring(from: max(0, visibleLeft.utf16.count - limit)),
                               after: (right as NSString).substring(to: min(right.utf16.count, limit)), selection: selected)
        }
        return cachedContext ?? HostContext(document: document, before: hidesLeft || (nilAtEmptyEdges && visibleLeft.isEmpty) ? nil : String(visibleLeft.suffix(limit)),
                    after: hidesRight || (nilAtEmptyEdges && right.isEmpty) ? nil : String(right.prefix(limit)), selection: marked == nil ? selected : nil)
    }

    func mark(_ text: String) {
        selected = nil
        marked = text
    }
    func unmark() {
        if delaysUnmarkContext { cachedContext = context }
        if selected == nil { left += output(marked ?? "") }
        marked = nil
        afterUnmark?(self)
    }
    func insert(_ text: String) {
        if delaysInsertContext { cachedContext = context }
        marked = nil
        selected = nil
        guard text != rejectedInput else { return }
        if let maximumLength {
            let available = max(0, maximumLength - left.utf16.count - right.utf16.count)
            left += (output(text) as NSString).substring(to: min(available, output(text).utf16.count))
        } else { left += output(text) }
        afterInsert?(self, text)
    }
    private func output(_ text: String) -> String {
        stripsJoiner ? text.replacingOccurrences(of: "\u{200C}", with: "") : text
    }
    func moveCaret(byUTF16 offset: Int) {
        if delaysInsertContext { cachedContext = nil }
        caretMoves += 1
        if ignoresCaretMoves { return }
        if right.isEmpty, offset > 0 { onEndProbe?(self) }
        if offset < 0, left.unicodeScalars.last == "ေ" { movesLeftFromPrebase += 1 }
        if movesByGrapheme {
            let text = left + right
            let position = min(max(0, left.count + offset), text.count)
            left = String(text.prefix(position))
            right = String(text.dropFirst(position))
            return
        }
        // A proxy can temporarily project two replacement characters inside
        // a surrogate pair. The underlying editor still owns the intact scalar.
        let text = splitSurrogate ?? (left + right)
        let position = min(max(0, left.utf16.count + offset), text.utf16.count)
        (left, right) = text.caretSplit(atUTF16Offset: position)
        splitSurrogate = (left + right).utf8.elementsEqual(text.utf8) ? nil : text
    }
    func deleteBackward() {
        deletions += 1
        if let rejectDeletesAfter, deletions > rejectDeletesAfter { return }
        if selected != nil { selected = nil }
        else if marked != nil { marked = nil }
        else if !left.isEmpty {
            if deletesScalar { left.unicodeScalars.removeLast() }
            else { left.removeLast() }
        }
        hidesLeft = hidesLeftAfterDeletion
        afterDelete?(self)
    }
}

final class HostEditingTests: XCTestCase {
    @MainActor func testRegionalMarksStacksAndBackspace() {
        let cases: [(RegionalLanguage, [String], String, String)] = [
            (.shan, ["ၵ", "ႂ", "ႃ", "ႇ"], "ၵႂႃႇ", "ၵႂႃ"),
            (.shan, ["ႄ", "မ", "ႇ"], "မႄႇ", "မႄ"),
            (.shan, ["မ", "ႂ်", "ႇ", "သ", "ုင်"], "မႂ်ႇသုင်", "မႂ်ႇသုင"),
            (.mon, ["ဂ", "်", "ှ"], "ဂှ်", "ဂှ"),
            (.mon, ["ဥ", "ီ"], "ဦ", ""),
            (.mon, ["ဥ", "ာ"], "ဉာ", "ဉ"),
            (.mon, ["ဥ", "်"], "ဉ်", "ဉ"),
            (.mon, ["က", "ု", "ိ"], "ကို", "ကိ"),
            (.mon, ["ေ", "က", "ှ", "ွ", "ျ"], "ကျွှေ", "ကျွေ"),
            (.mon, ["ေ", "စ", "်", "ှ"], "စှ်ေ", "စှ်"),
            (.mon, ["တ", "္", "ၚ"], "တ္ၚ", "တ"),
            (.mon, ["ေ", "က"], "ကေ", "ေ"),
            (.mon, ["ေ", "ေ"], "ေ\u{200C}ေ", "ေ"),
            (.mon, ["ပ", "ါ", "ေ", "ရ", "ာ"], "ပါရော", "ပါရေ"),
            (.mon, ["ပ", "ါ", "ရ", "ေ", "ာ"], "ပါရော", "ပါရေ"),
            (.mon, ["ပ", "ါ", "ော", "ရ"], "ပါရော", "ပါရေ"),
            (.mon, ["မ", "ု", "ေ", "ရ", "ာ"], "မုရော", "မုရေ"),
            (.mon, ["ဂ", "ှ", "်", "ေ", "လ", "ဝ", "်"], "ဂှ်လေဝ်", "ဂှ်လေဝ"),
            (.mon, ["ပ", "ေ", "ရ", "ၚ", "်"], "ပရေၚ်", "ပရေၚ"),
            (.mon, ["ေ", "ပ", "ရ"], "ပေရ", "ပေ"),
            (.mon, ["ပ", "ေ", "ရ"], "ပရေ", "ပ\u{200C}ေ"),
            (.mon, ["ပ", "ါ", "ေ", "ၠ", "က", "ာ", "န်"], "ပါကၠောန်", "ပါကၠောန"),
            (.mon, ["တ", "ၠ", "ေ", "က", "ာ", "န်"], "တၠကောန်", "တၠကောန"),
            (.mon, ["ဓ", "မ", "္", "မ", "ေ", "ဒ", "သ", "န", "ာ"], "ဓမ္မဒေသနာ", "ဓမ္မဒေသန"),
            (.mon, ["ဂ", "ေ", "တ", "ေ", "က", "ာ", "်"], "ဂတေကော်", "ဂတေကော"),
            (.mon, ["ပ", "ေ", "ၠ", "က", "ာ", "န်"], "ပကၠောန်", "ပကၠောန"),
            (.mon, ["ေ", "ဆ", "ေ", "ရ"], "ဆေရေ", "ဆေ\u{200C}ေ"),
            (.mon, ["ဆ", "ေ", "ရ", "ေ"], "ဆေရေ", "ဆေ\u{200C}ေ"),
            (.mon, ["ေ", "တ", "ော", "ဇ"], "တေဇော", "တေဇေ"),
            (.mon, ["ေ", "သ", "ေ", "ၠ", "ပ"], "သေပၠေ", "သေပေ"),
            (.mon, ["ပ", "ဲ", "ါ"], "ပဲါ", "ပဲ"),
            (.mon, ["ဥ", "္", "စ"], "ဥ္စ", "ဥ"),
            (.mon, ["က", "ံ", "ာ"], "ကာံ", "ကာ"),
            (.mon, ["တ", "္", "ၚ", "ဲ"], "တ္ၚဲ", "တ္ၚ"),
            (.mon, ["ေ", "က", "္", "က", "ာ"], "က္ကော", "က္ကေ"),
            (.mon, ["မ", "ၞ", "ိ"], "မၞိ", "မၞ"),
            (.mon, ["ေ", "ၚ်္", "ခ"], "ၚ်္ခေ", "ၚ်္ေ"),
            (.mon, ["ေ", "ၚ", "်", "္", "ခ"], "ၚ်္ခေ", "ၚ်္ေ"),
            (.mon, ["ော", "ၚ်္", "ခ"], "ၚ်္ခော", "ၚ်္ခေ"),
            (.mon, ["က", "ေါ", "ၠ"], "ကၠေါ", "ကၠေ"),
            (.mon, ["ေ", "က", "ၠ", "ာ", "န်"], "ကၠောန်", "ကၠောန"),
            (.mon, ["ေ", "ၠ", "က", "ာ", "န်"], "ကၠောန်", "ကၠောန"),
            (.mon, ["ော", "ၞ", "ဇ", "်"], "ဇၞော်", "ဇၞော"),
            (.karen, ["တၢ်", "ဘ", "ျ", "ု", "း"], "တၢ်ဘျုး", "တၢ်ဘျု"),
            (.karen, ["လ", "ံ", "ာ်"], "လံာ်", "လံာ"),
            (.karen, ["မ့ၢ်", "ဧါ"], "မ့ၢ်ဧါ", "မ့ၢ်ဧ"),
            (.karen, ["အ", "ိ", "ၣ်"], "အိၣ်", "အိၣ"),
            (.shan, ["ၼ", "ႆ", "ေ", "သ"], "ၼႆသေ", "ၼႆသ"),
            (.shan, ["ၼ", "ႆ", "ႄ", "လ", "ႈ"], "ၼႆလႄႈ", "ၼႆလႄ"),
            (.shan, ["ႄ", "တ", "ႉ", "ႄ", "တ", "ႉ"], "တႄႉတႄႉ", "တႄႉတႄ"),
            (.shan, ["ၼ", "ႆ", "ႄႇ", "လ"], "ၼႆလႄႇ", "ၼႆလႄ"),
            (.shan, ["တ", "ႄ", "ပ", "း"], "တပႄး", "တပႄ"),
            (.shan, ["ၸ", "ေ", "ြ", "တ", "း"], "ၸတြေး", "ၸတြေ"),
            (.shan, ["ြ", "ပ", "ေ", "ၵ", "ႃ", "ႉ"], "ပြၵေႃႉ", "ပြၵေႃ"),
            (.shan, ["ေ", "သ", "ၵ", "မ", "်", "း"], "သေၵမ်း", "သေၵမ်"),
            (.shan, ["တ", "ႄ", "ႉ", "တ", "ႄ", "ႉ"], "တႄႉတႄႉ", "တႄႉတႄ"),
            (.shan, ["ၸ", "ဝ", "်", "ႈ", "ြ", "ၽ", "ႃ", "း"], "ၸဝ်ႈၽြႃး", "ၸဝ်ႈၽြႃ"),
            (.karen, ["ပ", "ဲ", "ြ", "တ", "ီ"], "ပဲတြီ", "ပဲတြ"),
            (.karen, ["တ", "က", "ြ", "တ", "ူ", "ၢ်"], "တကတြူၢ်", "တကတြူၢ"),
            (.karen, ["ပ", "ဲ", "တ", "ြ", "ီ"], "ပဲတြီ", "ပဲတြ"),
            (.easternPwo, ["ၯ", "ာ", "င", "်", "ႋ", "ေ", "က", "ြ", "ာ"], "ၯာင်ႋကြော", "ၯာင်ႋကြေ"),
            (.easternPwo, ["ၯ", "ာ", "င", "်", "ႋ", "ော", "ၠ", "က"], "ၯာင်ႋကၠော", "ၯာင်ႋကၠေ"),
            (.easternPwo, ["ၯ", "ာ", "င", "်", "ႋ", "ြ", "က"], "ၯာင်ႋကြ", "ၯာင်ႋက"),
            (.easternPwo, ["က", "ော", "ြ"], "ကြော", "ကြေ"),
            (.westernPwo, ["ခ", "ၧ", "ၪ့", "ြ", "က"], "ခၧၪ့ကြ", "ခၧၪ့က"),
            (.shan, ["ႄ", "ွ", "ၵ"], "ၵွႄ", "ၵွ"),
            (.easternPwo, ["ော", "ၠ", "က"], "ကၠော", "ကၠေ"),
            (.easternPwo, ["ေ", "ၮ", "ၠ", "ႋ"], "ၮၠေႋ", "ၮၠေ"),
            (.easternPwo, ["ော", "က", "ြ"], "ကြော", "ကြေ"),
            (.easternPwo, ["က", "ေဲ", "္တ"], "က္တေဲ", "က္တေ"),
            (.easternPwo, ["ေါ", "က", "္", "က"], "က္ကေါ", "က္ကေ"),
            (.easternPwo, ["ၯ", "ာ", "င", "်", "ႋ"], "ၯာင်ႋ", "ၯာင်"),
            (.westernPwo, ["ခ", "ၧ", "ၪ့"], "ခၧၪ့", "ခၧၪ"),
            (.westernPwo, ["ၦ", "ၨ", "ၬ"], "ၦၨၬ", "ၦၨ"),
            (.paO, ["က", "့", "ႏ"], "က့ႏ", "က့"),
            (.taAng, ["ေ", "ႎ", "ႏ"], "ႎေႏ", "ႎေ"),
            (.taAng, ["က", "ု", "ဴ", "ျ", "ႇ"], "ကျဴုႇ", "ကျဴု")
        ]
        for (language, keys, expected, shorter) in cases {
            let host = EditingHost("abc ")
            var editor = BurmeseHostEditor()
            for key in keys { editor.type(key, regional: language, in: host) }
            XCTAssertEqual(host.text, "abc " + expected)
            editor.backspace(in: host)
            XCTAssertEqual(host.text, "abc " + shorter)
        }
        for hidesMark in [true, false] {
            let host = EditingHost("တ ", right: "မ")
            host.excludesMark = hidesMark
            host.deletesScalar = hidesMark
            var editor = BurmeseHostEditor()
            for key in ["ေ", "က"] { editor.type(key, regional: .mon, in: host) }
            editor.backspace(in: host)
            editor.type("ခ", regional: .mon, in: host)
            XCTAssertEqual(host.text, "တ ခေမ")
            editor.type("ေ", regional: .mon, in: host)
            XCTAssertEqual(host.marked, "\u{200C}ေ")
            editor.backspace(in: host)
            XCTAssertEqual(host.text, "တ ခေမ")
            editor.type("ေ", regional: .mon, in: host)
            editor.type("က", regional: .mon, in: host)
            editor.backspace(in: host)
            XCTAssertEqual(host.marked, "\u{200C}ေ")
            editor.type("ရ", regional: .mon, in: host)
            XCTAssertEqual(host.text, "တ ခေရေမ")
            editor.type("ော", regional: .mon, in: host)
            XCTAssertEqual(host.marked, "\u{200C}ော")
            editor.finish(in: host)
            XCTAssertEqual(host.text, "တ ခေရေောမ")

            let shan = EditingHost("ၼႆ", right: "မ")
            shan.excludesMark = hidesMark
            var input = BurmeseHostEditor()
            input.type("ႄ", regional: .shan, in: shan)
            XCTAssertEqual(shan.marked, "\u{200C}ႄ")
            input.backspace(in: shan)
            XCTAssertEqual(shan.text, "ၼႆမ")
            for key in ["ႄ", "လ", "ႈ"] { input.type(key, regional: .shan, in: shan) }
            input.finish(in: shan)
            XCTAssertEqual(shan.text, "ၼႆလႄႈမ")

            let joined = EditingHost("ပါ", right: "မ")
            joined.excludesMark = hidesMark
            joined.deletesScalar = hidesMark
            var mon = BurmeseHostEditor()
            mon.type("ေ", regional: .mon, in: joined)
            XCTAssertEqual(joined.text, "ပါ\u{200C}ေမ")
            mon.backspace(in: joined)
            XCTAssertEqual(joined.text, "ပါမ")
            for key in ["ေ", "က"] { mon.type(key, regional: .mon, in: joined) }
            mon.backspace(in: joined)
            for key in ["ရ", "ာ"] { mon.type(key, regional: .mon, in: joined) }
            mon.finish(in: joined)
            XCTAssertEqual(joined.text, "ပါရောမ")

            // The first တ was already committed. Deleting a stack must
            // leave it intact even when the proxy hides an empty left edge.
            for keys in [["္ၚ"], ["္", "ၚ"]] {
                let narrow = EditingHost("တ", right: "မ")
                narrow.excludesMark = hidesMark
                narrow.nilAtEmptyEdges = true
                var stack = BurmeseHostEditor()
                for key in keys + ["ဲ"] { stack.type(key, regional: .mon, in: narrow) }
                XCTAssertEqual(narrow.text, "တ္ၚဲမ")
                stack.backspace(in: narrow)
                XCTAssertEqual(narrow.text, "တ္ၚမ")
                stack.backspace(in: narrow)
                stack.finish(in: narrow)
                XCTAssertEqual(narrow.text, "တမ")
            }
        }
        // Simulate resuming after a suggestion, paste or cursor motion.
        let resumed: [(RegionalLanguage, String, [String], String)] = [
            (.shan, "မႂ်ႇသုင်ꧦ", ["ႄ", "ၹ"], "မႂ်ႇသုင်ꧦၹႄ"),
            (.shan, "မႂ်", ["ႇ", "သ"], "မႂ်ႇသ"),
            (.mon, "တ", ["္", "ၚ", "ဲ"], "တ္ၚဲ"),
            (.mon, "က", ["ၠ", "ေ", "ခ"], "ကၠေခ"),
            (.karen, "အိ", ["ၣ်", "တ"], "အိၣ်တ"),
            (.easternPwo, "ၯာင်", ["ႋ", "ၰ"], "ၯာင်ႋၰ"),
            (.westernPwo, "ခၧ", ["ၪ", "့", "ၥ"], "ခၧၪ့ၥ")
        ]
        for (language, prefix, keys, expected) in resumed {
            let host = EditingHost(prefix)
            host.ignoresCaretMoves = true
            var editor = BurmeseHostEditor()
            for key in keys { editor.type(key, regional: language, in: host) }
            XCTAssertEqual(host.text, expected)
        }
    }

    @MainActor private func insertDictation(_ text: String, in host: EditingHost) throws -> (KeyboardEditUndo, UUID) {
        let before = host.context
        let wasEmpty = !host.hasText
        host.insert(text)
        var undo = KeyboardEditUndo()
        undo.record(text, from: before, to: host.context, wasEmpty: wasEmpty)
        return (undo, try XCTUnwrap(undo.available(at: host.context, eligible: true)))
    }

    @MainActor func testTextEditingHorizontalBoundaries() async {
        for graphemes in [false, true] {
            let host = EditingHost("one, ", right: "က္ကကို👩🏽‍💻 e\u{301}nd\nlast")
            host.movesByGrapheme = graphemes
            let original = host.text
            for (movement, expected): (TextMovement, String) in [
                (.right, "one, က္က"), (.nextWord, "one, က္ကကို"), (.right, "one, က္ကကို👩🏽‍💻"),
                (.left, "one, က္ကကို"), (.previousWord, "one, က္က"), (.left, "one, "),
                (.previousWord, "one"), (.previousWord, ""), (.nextWord, "one"),
                (.lineEnd, "one, က္ကကို👩🏽‍💻 e\u{301}nd"), (.lineStart, "")
            ] {
                let moved = await movement.move(from: host.context, in: host, stop: { false })
                XCTAssertTrue(moved, movement.rawValue)
                XCTAssertEqual(host.left, expected)
                XCTAssertTrue(host.text.utf8.elementsEqual(original.utf8))
            }
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testTextEditingNavigatesBeyondWindowAndRejectsSelection() async {
        let host = EditingHost("first\nabcde", right: "fghij\nend")
        host.limit = 4
        let original = host.text
        for (movement, left): (TextMovement, String) in [
            (.lineStart, "first\n"), (.nextWord, "first\nabcdefghij"),
            (.textStart, ""), (.textEnd, original)
        ] {
            let moved = await movement.move(from: host.context, in: host, stop: { false })
            XCTAssertTrue(moved, movement.rawValue)
            XCTAssertEqual(host.left, left)
            XCTAssertEqual(host.text, original)
        }
        let paragraph = EditingHost("start\nmid", right: "dle\nend")
        paragraph.paragraphContext = true
        let lineEnd = await TextMovement.lineEnd.move(from: paragraph.context, in: paragraph, stop: { false })
        XCTAssertTrue(lineEnd)
        XCTAssertEqual(paragraph.left, "start\nmiddle")
        let cancelled = await TextMovement.textStart.move(from: host.context, in: host, stop: { host.left.isEmpty })
        XCTAssertFalse(cancelled)
        XCTAssertEqual(host.left, original)
        host.selected = "keep"
        let moves = host.caretMoves
        for action in TextMovement.allCases {
            let moved = await action.move(from: host.context, in: host, stop: { false })
            XCTAssertFalse(moved)
        }
        XCTAssertEqual(host.caretMoves, moves)
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testCopyAllExactBytesAcrossWindowsAndCaretPositions() async {
        let draft = "  က္ကကို e\u{301}nd\n\n👋🏽 last  "
        for (index, graphemes) in [(0, true), (6, true), (draft.count, true), (6, false)] {
            let host = EditingHost(String(draft.prefix(index)), right: String(draft.dropFirst(index)))
            host.limit = 7
            host.movesByGrapheme = graphemes
            let original = host.context
            var clipboard = "old"
            let copied = await TextEditing.copyAll(from: original, in: host, fullAccess: { true }, stop: { false }) {
                clipboard = $0
                return true
            }
            XCTAssertTrue(copied)
            XCTAssertTrue(clipboard.utf8.elementsEqual(draft.utf8))
            XCTAssertEqual(host.context, original)
            XCTAssertEqual(host.left.count, index)
            XCTAssertEqual(host.deletions, 0)
        }
        for text in [" \n  ", String(repeating: "a", count: 33 << 10), "one\ntwo\nthird", "\nfirst\n\nlast"] {
            let host = EditingHost(text)
            host.limit = text.count
            host.paragraphContext = text.hasPrefix("one") || text.hasPrefix("\n")
            let copied = await TextEditing.copyAll(from: host.context, in: host, fullAccess: { true }, stop: { false }) {
                $0.utf8.elementsEqual(text.utf8)
            }
            XCTAssertTrue(copied)
            XCTAssertEqual(host.left, text)
        }
    }

    @MainActor func testCopyAllNeverWritesAfterCancellationAmbiguityOrAccessLoss() async {
        let oversized = EditingHost(String(repeating: "x", count: TextEditing.byteLimit + 1))
        oversized.limit = oversized.left.count
        let accepted = await TextEditing.copyAll(from: oversized.context, in: oversized, fullAccess: { true }, stop: { false }) {
            _ in XCTFail("Over-limit clipboard write"); return true
        }
        XCTAssertFalse(accepted)
        XCTAssertEqual(oversized.caretMoves, 0)
        for scenario in ["cancel", "no access", "revoked", "ignored", "selection", "ambiguous", "field"] {
            let host = EditingHost(scenario == "ambiguous" ? "aaaaaa" : "123456", right: scenario == "ambiguous" ? "aaa" : "xyz")
            host.limit = 3
            host.ignoresCaretMoves = scenario == "ignored"
            if scenario == "selection" { host.selected = "selected" }
            if scenario == "field" { host.onEndProbe = { $0.document = UUID() } }
            let copied = await TextEditing.copyAll(from: host.context, in: host, fullAccess: {
                scenario != "no access" && (scenario != "revoked" || host.caretMoves == 0)
            }, stop: { scenario == "cancel" && host.caretMoves > 0 }) { _ in
                XCTFail("Clipboard changed for \(scenario)")
                return true
            }
            XCTAssertFalse(copied)
            if ["no access", "selection"].contains(scenario) { XCTAssertEqual(host.caretMoves, 0) }
            if scenario == "cancel" { XCTAssertEqual(host.left, "123456") }
        }
    }

    @MainActor func testDeleteAllChecksBothReadsAndAllowsOneVerifiedUndo() async throws {
        let host = EditingHost("  က္က", right: " e\u{301}nd 👩🏽‍💻\n")
        host.nilAtEmptyEdges = true
        host.deletesScalar = true
        let original = host.text
        let review = await TextEditing.Deletion.prepare(from: host.context, in: host, stop: { false })
        let deletion = try XCTUnwrap(review)
        XCTAssertEqual(host.deletions, 0)
        XCTAssertEqual(host.context, deletion.anchor)
        var writing = false
        let end = await deletion.commit(in: host, eligible: { true }, stop: { false }, beginWrite: { writing = true })
        XCTAssertTrue(writing)
        XCTAssertFalse(host.hasText)
        var undo = KeyboardEditUndo()
        undo.recordDeletion(deletion, at: try XCTUnwrap(end), in: host)
        let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        var stale = undo
        host.left = "new"
        host.hidesLeft = true
        XCTAssertFalse(stale.undo(id, in: host, eligible: true))
        XCTAssertEqual(host.text, "new")
        host.hidesLeft = false
        stale = undo
        XCTAssertTrue(stale.observe(host.context, eligible: true))
        host.left = ""
        XCTAssertNil(stale.available(at: host.context, eligible: true))
        XCTAssertTrue(undo.undo(id, in: host, eligible: true))
        XCTAssertTrue(host.text.utf8.elementsEqual(original.utf8))
        XCTAssertFalse(undo.undo(id, in: host, eligible: true))
    }

    @MainActor func testDeleteAllWithOverlappingParagraphWindows() async throws {
        let original = "one\ntwo\nlast"
        for scenario in ["verified", "stale", "rejected", "field", "changed"] {
            let host = EditingHost(original)
            host.hiddenAtEnd = 4
            host.onEndProbe = { editor in
                guard editor.deletions > 0, scenario != "stale" else { return }
                editor.hiddenAtEnd = nil
                if scenario == "field" { editor.document = UUID() }
                if scenario == "changed" { editor.left = "outside" }
            }
            if scenario == "rejected" { host.rejectDeletesAfter = 6 }
            let prepared = await TextEditing.Deletion.prepare(from: host.context, in: host, stop: { false })
            let deletion = try XCTUnwrap(prepared, scenario)
            XCTAssertEqual(host.deletions, 0)
            let end = await deletion.commit(in: host, eligible: { true }, stop: { false }, beginWrite: {})
            if scenario == "verified" {
                XCTAssertFalse(host.hasText)
                var undo = KeyboardEditUndo()
                undo.recordDeletion(deletion, at: try XCTUnwrap(end), in: host)
                let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
                XCTAssertTrue(undo.undo(id, in: host, eligible: true))
            } else {
                XCTAssertNil(end, scenario)
            }
            if scenario == "field" || scenario == "changed" {
                XCTAssertEqual(host.deletions, 4, scenario)
                XCTAssertEqual(host.text, scenario == "field" ? "one\ntwo\n" : "outside")
            } else {
                XCTAssertEqual(host.text, original, scenario)
            }
        }
    }

    @MainActor func testDeleteAllRejectsStaleOrClippedReadsAndRecoversRejectedDelete() async throws {
        let clipped = EditingHost("abcdef")
        clipped.limit = 3
        let refused = await TextEditing.Deletion.prepare(from: clipped.context, in: clipped, stop: { false })
        XCTAssertNil(refused)
        XCTAssertEqual(clipped.deletions, 0)
        for scenario in ["cancel", "changed", "selection", "field", "clipped", "restricted", "rejected", "delayed"] {
            let host = EditingHost("abcde", right: "fghi")
            let review = await TextEditing.Deletion.prepare(from: host.context, in: host, stop: { false })
            let deletion = try XCTUnwrap(review)
            switch scenario {
            case "changed": host.left = "zbcde"
            case "selection": host.selected = "keep"
            case "field": host.document = UUID()
            case "clipped": host.limit = 5
            case "rejected": host.rejectDeletesAfter = 2
            case "delayed":
                host.afterDelete = { editor in
                    if !editor.hasText {
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(30))
                            editor.left = "outside"
                        }
                    }
                }
            default: break
            }
            let original = host.text
            let moves = host.caretMoves
            let result = await deletion.commit(in: host, eligible: { scenario != "restricted" || host.caretMoves == moves },
                stop: { scenario == "cancel" && host.caretMoves > moves }, beginWrite: {})
            XCTAssertNil(result, scenario)
            XCTAssertEqual(host.text, scenario == "delayed" ? "outside" : original, scenario)
            if scenario != "rejected" && scenario != "delayed" { XCTAssertEqual(host.deletions, 0, scenario) }
            if scenario == "cancel" || scenario == "clipped" { XCTAssertEqual(host.context, deletion.anchor) }
        }
    }

    @MainActor func testCancelScanRestoresVerifiedCaretInBothDirections() async {
        let original = "ကခဂဃငစဆဇဈညဋဌဍဎဏတထဒဓနပဖဗဘမယရလဝသ"
        for point in [2, 7, 9] {
            let host = EditingHost(original)
            host.limit = 6
            let field = TranslationField(anchor: host.context, allowsLongDrafts: true)
            let result = await field.capture(in: host, stopReading: { host.caretMoves >= point })
            XCTAssertEqual(result, .noSelection)
            XCTAssertEqual(host.left, original)
            XCTAssertTrue(host.right.isEmpty)
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testDraftWithHiddenParagraphBoundaryRestoresCaret() async {
        let original = "Today\nMeeting at noon.\nHello world."
        let host = EditingHost(original)
        host.paragraphContext = true
        let field = TranslationField(anchor: host.context, allowsLongDrafts: true)
        let reply = await field.capture(in: host)
        XCTAssertEqual(reply, .selected(original))
        XCTAssertEqual(host.left, original)
        XCTAssertTrue(host.right.isEmpty)
        XCTAssertEqual(host.deletions, 0)

        // The editor exposes the newline only after the boundary probe.
        // That byte alone takes this draft over the capture limit.
        let middle = EditingHost("abc", right: "\ndef")
        middle.paragraphContext = true
        let limit = ReadingLimit(units: 10, bytes: 3, message: "")
        let clipped = TranslationField(anchor: middle.context, allowsLongDrafts: true, draftLimit: limit)
        let oversized = await clipped.capture(in: middle)
        XCTAssertEqual(oversized, .tooLong)
        XCTAssertEqual(middle.left, "abc")
        XCTAssertEqual(middle.right, "\ndef")
        XCTAssertEqual(middle.deletions, 0)
    }

    @MainActor func testDelayedFirstWindowDoesNotRepeatTheCaretMove() async {
        let original = "0123456789abcdefghij"
        let host = EditingHost(original)
        host.limit = 10
        let anchor = host.context
        host.cachedContext = anchor
        let update = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(75))
            host.cachedContext = nil
        }
        let reply = await TranslationField(anchor: anchor, allowsLongDrafts: true).capture(in: host)
        await update.value
        XCTAssertEqual(reply, .selected(original))
        XCTAssertEqual(host.left, original)
        XCTAssertEqual(host.caretMoves, 6) // two windows in each direction plus the two boundary checks
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testTemporaryEmptyLeftWindowDoesNotEndTranslationScan() async {
        let host = EditingHost("0123456789abcdefghij")
        host.limit = 10
        let anchor = host.context
        let update = Task { @MainActor in
            // The first move exposes the suffix before the preceding text.
            host.cachedContext = HostContext(document: host.document, before: nil,
                                             after: "abcdefghij", selection: nil)
            try? await Task.sleep(for: .milliseconds(75))
            host.cachedContext = nil
        }
        let reply = await TranslationField(anchor: anchor, allowsLongDrafts: true).capture(in: host)
        await update.value
        XCTAssertEqual(reply, .selected("0123456789abcdefghij"))
        XCTAssertTrue(host.right.isEmpty)
        XCTAssertEqual(host.caretMoves, 6)
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testOversizedDraftDetectedBeforeReachingStartAndReturnsToEnd() async {
        let text = (0..<300).map { String(format: "%03d", $0) + " မြန်မာစာကို ရေးကြမယ်။\n" }.joined()
        let host = EditingHost(text)
        host.utf16Limit = 300
        let field = TranslationField(anchor: host.context, allowsLongDrafts: true)
        let reply = await field.capture(in: host)
        XCTAssertEqual(reply, .tooLong)
        XCTAssertEqual(host.left, text)
        XCTAssertTrue(host.right.isEmpty)
        XCTAssertEqual(host.deletions, 0)
        XCTAssertLessThan(host.caretMoves, text.utf16.count / 300)
    }

    @MainActor func testWindowedLongToolbarDraftIsAppendOnlyAndRechecked() async {
        let original = (0..<100).map { String(format: "%03d", $0) + String(repeating: "က", count: 17) }.joined()
        XCTAssertEqual(original.count, 2_000)
        let host = EditingHost(original)
        host.limit = 400
        let anchor = host.context
        let shortcut = await TranslationField(anchor: anchor).capture(in: host)
        XCTAssertEqual(shortcut, .tooLong)
        // The final boundary check changes the host's window size. The panel
        // must adopt the verified end, then use it for the next read.
        host.onEndProbe = { $0.limit = 300 }
        var restored = anchor
        var fullyVisible = true
        let captured = await TranslationField(anchor: anchor, allowsLongDrafts: true).capture(
            in: host, restoredEnd: { restored = $0 }, inspectedEnd: { fullyVisible = $0 })
        XCTAssertNotEqual(restored, anchor)
        XCTAssertEqual(restored, host.context)
        XCTAssertFalse(fullyVisible)
        XCTAssertEqual(captured, .selected(original))
        let field = TranslationField(anchor: restored, source: original, canReplace: fullyVisible, allowsLongDrafts: true)
        XCTAssertFalse(field.canReplace)
        let replaced = await field.replace(with: "new", in: host)
        XCTAssertFalse(replaced)
        host.left = original.replacingOccurrences(of: "040", with: "XXX")
        XCTAssertEqual(host.context, restored)
        let changed = host.text
        let added = await field.append("\nnew", in: host)
        XCTAssertFalse(added)
        XCTAssertEqual(host.text, changed)
        XCTAssertEqual(host.deletions, 0)
        let tooLong = EditingHost(original + "က")
        tooLong.limit = 3_000
        let oversized = await TranslationField(anchor: tooLong.context, allowsLongDrafts: true).capture(in: tooLong)
        XCTAssertEqual(oversized, .tooLong)
        XCTAssertEqual(tooLong.caretMoves, 0)
    }

    @MainActor func testLimitCountsReassembledStacksAcrossHostWindows() async {
        let tail = (0..<100).map { String(format: "%03d", $0) + String(repeating: "က", count: 17) }.joined().dropLast()
        let original = "ကျောင်း" + tail
        let host = EditingHost(original)
        host.utf16Limit = original.utf16.count - 3
        XCTAssertTrue(host.context.before?.hasPrefix("ာ") == true)
        let captured = await TranslationField(anchor: host.context, allowsLongDrafts: true).capture(in: host)
        XCTAssertEqual(captured, .selected(original))
        XCTAssertEqual(host.left, original)
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testProCaptureKeepsOfflineDraftBoundsIndependent() async {
        let text = String(repeating: "က", count: 10_000)
        let host = EditingHost(text)
        host.limit = 12_000
        for pro in [false, true] {
            let field = TranslationField(anchor: host.context, allowsLongDrafts: true,
                                         draftLimit: pro ? .pro : .draft)
            let reply = await field.capture(in: host)
            XCTAssertEqual(reply, pro ? .selected(text) : .tooLong)
            XCTAssertEqual(host.left, text)
        }
    }

    @MainActor func testFullyVisibleLongToolbarReplacementAndUndo() async throws {
        for size in [241, 2_000] {
            let original = String(String(repeating: "မြန်မာစာ ရေးပါ ", count: 300).prefix(size))
            XCTAssertEqual(original.count, size)
            let host = EditingHost(original)
            host.limit = 5_000
            let anchor = host.context
            var visible = false
            let captured = await TranslationField(anchor: anchor, allowsLongDrafts: true).capture(in: host, inspectedEnd: { visible = $0 })
            XCTAssertEqual(captured, .selected(original))
            XCTAssertTrue(visible)
            let field = TranslationField(anchor: anchor, source: original, canReplace: visible, allowsLongDrafts: true)
            XCTAssertTrue(field.canReplace)
            let english = String(repeating: "word ", count: size / 4) + "end"
            let replaced = await field.replace(with: english, in: host)
            XCTAssertTrue(replaced)
            XCTAssertEqual(host.text, english)
            var undo = KeyboardEditUndo()
            undo.recordFieldTranslation(english, source: original, document: anchor.document, to: host.context)
            let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
            XCTAssertTrue(undo.undo(id, in: host, eligible: true))
            XCTAssertTrue(host.text.utf8.elementsEqual(original.utf8))
        }
    }

    @MainActor func testLongReplacementRecoversRejectedDeletionAndTruncatedInsertion() async {
        let original = String(repeating: "က", count: 500)
        for rejectDeletion in [true, false] {
            let host = EditingHost(original)
            host.limit = 2_000
            host.maximumLength = 505
            if rejectDeletion { host.rejectDeletesAfter = 257 }
            let field = TranslationField(anchor: host.context, allowsLongDrafts: true)
            let result = await field.replace(with: String(repeating: "word ", count: 120) + "end", in: host)
            XCTAssertFalse(result)
            XCTAssertGreaterThan(host.deletions, 257)
            XCTAssertEqual(host.text, original)
        }
    }

    @MainActor func testLongerVerifiedOutputOutsideOneWindowIsNotUndoable() async {
        let original = String(repeating: "က", count: 241)
        let translated = (1...120).map { String(format: "%03d", $0) }.joined()
        let host = EditingHost(original)
        host.limit = 300
        let field = TranslationField(anchor: host.context, allowsLongDrafts: true)
        let applied = await field.replace(with: translated, in: host)
        XCTAssertTrue(applied)
        XCTAssertEqual(host.text, translated)
        XCTAssertEqual(host.deletions, original.count)
        var undo = KeyboardEditUndo()
        undo.recordFieldTranslation(translated, source: original, document: field.anchor.document, to: host.context)
        XCTAssertNil(undo.available(at: host.context, eligible: true))
    }

    @MainActor func testBurmeseDraftAcrossUTF16Windows() async {
        let phrase = "ရန်ကုန်ကနေ မန္တလေးကို သွားချင်ပါတယ် မနက်ဖြန် မနက်ကိုးနာရီမှာ တွေ့ကြမယ် "
        for size in [500, 2_000] {
            let text = String(String(repeating: phrase, count: 50).prefix(size - 1)) + "က"
            let host = EditingHost(text)
            host.utf16Limit = 300
            let anchor = host.context
            let captured = await TranslationField(anchor: anchor, allowsLongDrafts: true).capture(in: host)
            XCTAssertTrue(captured == .selected(text), "read \(size)")
            let field = TranslationField(anchor: anchor, source: text, canReplace: false, allowsLongDrafts: true)
            let added = await field.append("\nEnglish", in: host)
            XCTAssertTrue(added, "append \(size)")
            XCTAssertTrue(host.text == text + "\nEnglish")
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testReadsEntireDraftAndRefusesChangedHiddenText() async {
        let host = EditingHost("first.mid.last")
        host.limit = 5
        let original = host.text
        let anchor = host.context
        let capture = await TranslationField(anchor: anchor).capture(in: host)
        XCTAssertEqual(capture, .selected(original))
        XCTAssertEqual(host.context, anchor)
        host.left = "first.new.last"
        XCTAssertEqual(host.context, anchor)
        let field = TranslationField(anchor: anchor, source: original)
        let replaced = await field.replace(with: "translated", in: host)
        XCTAssertFalse(replaced)
        XCTAssertEqual(host.deletions, 0)
        XCTAssertEqual(host.text, "first.new.last")
    }

    @MainActor func testTranslationNeverEditsAnUnverifiedSelection() async {
        let host = EditingHost("Before ", right: " after")
        host.selected = "First. Last."
        let field = TranslationField(anchor: host.context)
        let capture = await field.capture(in: host)
        XCTAssertEqual(capture, .noSelection)
        let replaced = await field.replace(with: "translated", in: host)
        XCTAssertFalse(replaced)
        XCTAssertEqual(host.selected, "First. Last.")
        XCTAssertEqual(host.caretMoves, 0)
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testMultiWindowTranslationCannotDeleteTheOriginal() async {
        let original = "abcdefghijkl"
        let host = EditingHost(original)
        host.limit = 4
        let field = TranslationField(anchor: host.context, source: original)
        let replaced = await field.replace(with: "new", in: host)
        XCTAssertFalse(replaced)
        XCTAssertEqual(host.deletions, 0)
        XCTAssertEqual(host.text, original)
        let append = TranslationField(anchor: host.context, source: original, canReplace: false)
        let added = await append.append("\nnew", in: host)
        XCTAssertTrue(added)
        XCTAssertEqual(host.text, original + "\nnew")
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testAddBelowLeavesOneBlankLineWithoutRemovingExistingBreaks() async {
        for ending in ["", "\n", "\n\n", "\n\n\n"] {
            let host = EditingHost("draft" + ending)
            let field = TranslationField(anchor: host.context, canReplace: false, allowsLongDrafts: true)
            let added = await field.appendTranslation("first\nsecond", in: host)
            XCTAssertTrue(added)
            XCTAssertEqual(host.text, "draft" + String(repeating: "\n", count: max(2, ending.count)) + "first\nsecond")
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testLengthLimitedAdditionNeverDeletesOriginal() async {
        let original = "abcdefghijkl"
        let host = EditingHost(original)
        host.limit = 4
        host.maximumLength = original.utf16.count + 3
        let field = TranslationField(anchor: host.context, source: original, canReplace: false)
        let accepted = await field.append("\ntranslation", in: host)
        XCTAssertFalse(accepted)
        XCTAssertEqual(host.text, original + "\ntr")
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testRejectedAddBelowCannotBeConfirmedByTheOriginalSuffix() async {
        for limit in [4, 100] {
            let host = EditingHost("draft\n\ndone")
            host.limit = limit
            host.maximumLength = host.text.utf16.count
            let original = host.text
            let field = TranslationField(anchor: host.context, source: original, allowsLongDrafts: true)
            let added = await field.appendTranslation("draft\n\ndone", in: host)
            XCTAssertFalse(added)
            XCTAssertEqual(host.left, original)
            XCTAssertTrue(host.right.isEmpty)
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testWholeFieldTranslationRestoresUnicodeCaretAndUndoes() async throws {
        let host = EditingHost("မင်္ဂလာပါ", right: " 👋🏽")
        host.nilAtEmptyEdges = true
        let draft = TranslationField(anchor: host.context)
        let verified = await draft.verified(in: host)
        XCTAssertTrue(verified)
        XCTAssertEqual(host.context, draft.anchor)
        let replace = await draft.replace(with: "こんにちは", in: host)
        XCTAssertTrue(replace)
        var undo = KeyboardEditUndo()
        undo.recordFieldTranslation("こんにちは", source: draft.source, document: draft.anchor.document, to: host.context)
        XCTAssertTrue(undo.undo(try XCTUnwrap(undo.available(at: host.context, eligible: true)), in: host, eligible: true))
        XCTAssertEqual(host.text, draft.source)
    }

    @MainActor func testWholeFieldPreviewRestoresMiddleCaretInGraphemeCountingHost() async {
        let host = EditingHost("hello🙂", right: " 👋🏽!")
        host.movesByGrapheme = true
        let draft = TranslationField(anchor: host.context)
        let verified = await draft.verified(in: host)
        XCTAssertTrue(verified)
        XCTAssertEqual(host.context, draft.anchor)
        let replace = await draft.replace(with: "こんにちは", in: host)
        XCTAssertTrue(replace)
        XCTAssertEqual(host.text, "こんにちは")
    }

    @MainActor func testWholeFieldTranslationRejectsClippedHiddenAndStaleDrafts() async {
        let clipped = EditingHost("abcdef", right: "ghij")
        clipped.limit = 3
        let hidden = EditingHost("abc", right: "def")
        hidden.hidesRight = true
        let fixed = EditingHost("abc", right: "def")
        fixed.ignoresCaretMoves = true
        for host in [clipped, hidden, fixed] {
            let field = TranslationField(anchor: host.context)
            let original = host.text
            let verified = await field.verified(in: host)
            XCTAssertFalse(verified)
            let replace = await field.replace(with: "hello", in: host)
            XCTAssertFalse(replace)
            XCTAssertEqual(host.text, original)
            XCTAssertEqual(host.deletions, 0)
            XCTAssertEqual(host.context, field.anchor)
        }
        let changed = EditingHost("abc")
        let field = TranslationField(anchor: changed.context)
        changed.insert("!")
        let replace = await field.replace(with: "hello", in: changed)
        XCTAssertFalse(replace)
        XCTAssertEqual(changed.text, "abc!")
    }

    @MainActor func testWholeFieldTranslationPreservesAnEditDuringCaretVerification() async {
        let host = EditingHost("abc", right: "def")
        let field = TranslationField(anchor: host.context)
        let pending = Task { await field.replace(with: "translated", in: host) }
        while host.caretMoves == 0 { await Task.yield() }
        host.insert("X")
        let edited = host.context
        let replaced = await pending.value
        XCTAssertFalse(replaced)
        XCTAssertEqual(host.context, edited)
        XCTAssertEqual(host.text, "Xabcdef")
        XCTAssertEqual(host.deletions, 0)

        // A longer window is only safe if every visible byte belongs to the scan.
        let end = EditingHost("0123456789")
        end.limit = 5
        end.onEndProbe = { host in
            host.left = "0123X56789"
            host.limit = 10
        }
        let read = TranslationField(anchor: end.context, allowsLongDrafts: true)
        let reply = await read.capture(in: end, restoredEnd: { _ in XCTFail("Adopted an edited draft") })
        XCTAssertEqual(reply, .noSelection)
        XCTAssertEqual(end.text, "0123X56789")
        XCTAssertEqual(end.deletions, 0)
    }

    @MainActor func testSelectionTranslationRestoresRejectedOrTruncatedText() {
        let edit = TextReplacementMatch(input: "စာ", replacement: "Hello there")
        for (left, right) in [("", ""), ("Before ", " after"), ("", " after")] {
            for reject in [true, false] {
                let host = EditingHost(left, right: right)
                host.nilAtEmptyEdges = true
                host.selected = edit.input
                if reject { host.rejectedInput = edit.replacement }
                else { host.maximumLength = left.utf16.count + right.utf16.count + 4 }
                XCTAssertFalse(edit.replaceSelection(at: host.context, in: host))
                XCTAssertEqual(host.text, left + edit.input + right)
            }
        }
    }

    @MainActor func testSelectionTranslationDoesNotTouchChangedSelection() {
        let host = EditingHost("a", right: "b")
        for (source, changed) in [("စာ", "changed"), ("Café", "Cafe\u{301}")] {
            host.selected = source
            let original = host.context
            host.selected = changed
            let edit = TextReplacementMatch(input: source, replacement: "Hello")
            XCTAssertFalse(edit.replaceSelection(at: original, in: host))
            XCTAssertTrue(host.text.utf8.elementsEqual(("a" + changed + "b").utf8))
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testTranslationUndoAcceptsEquivalentEndButRejectsChangedBytes() throws {
        let host = EditingHost("Café")
        var undo = KeyboardEditUndo()
        undo.recordFieldTranslation(host.text, source: "ကော်ဖီ", document: host.document, to: host.context)
        let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        host.nilAtEmptyEdges = true
        XCTAssertFalse(undo.observe(host.context, eligible: true))
        XCTAssertTrue(undo.undo(id, in: host, eligible: true))
        XCTAssertEqual(host.text, "ကော်ဖီ")
        host.left = "Café"
        undo.recordFieldTranslation(host.text, source: "ကော်ဖီ", document: host.document, to: host.context)
        let next = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        host.left = "Cafe\u{301}"
        XCTAssertFalse(undo.undo(next, in: host, eligible: true))
        XCTAssertTrue(host.left.utf8.elementsEqual("Cafe\u{301}".utf8))
    }

    @MainActor func testDictationAndSavedTextUndoRejectAmbiguousTruncationAndJoinedMarks() throws {
        for selection in [nil, "x"] {
            let host = EditingHost("a")
            host.selected = selection
            host.maximumLength = 2
            let before = host.context
            host.insert("aa")
            var undo = KeyboardEditUndo()
            if selection == nil {
                undo.record("aa", from: before, to: host.context, wasEmpty: false)
                XCTAssertNil(undo.available(at: host.context, eligible: true), "Undo would remove the original a")
            }
            undo.recordSavedText("aa", from: before, to: host.context, wasEmpty: false)
            XCTAssertEqual(host.text, "aa")
            XCTAssertNil(undo.available(at: host.context, eligible: true))
        }
        let host = EditingHost("က")
        let before = host.context
        host.insert("ိ")
        var undo = KeyboardEditUndo()
        undo.recordSavedText("ိ", from: before, to: host.context, wasEmpty: false)
        XCTAssertNil(undo.available(at: host.context, eligible: true))
    }

    @MainActor func testSavedTextUndoAllowsUnambiguousSlidingWindow() throws {
        let host = EditingHost("abcd")
        host.limit = 4
        let before = host.context
        host.insert("xy")
        var undo = KeyboardEditUndo()
        undo.recordSavedText("xy", from: before, to: host.context, wasEmpty: false)
        let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        XCTAssertTrue(undo.undo(id, in: host, eligible: true))
        XCTAssertEqual(host.text, "abcd")
    }

    @MainActor func testExplicitTextUndoRejectsJoinedCharactersAtClippedEdges() {
        for (left, text, right) in [("က", "ိ", ""), ("", "က", "ိ"), ("👩", "🏽", "")] {
            let host = EditingHost(left, right: right)
            host.utf16Limit = text.utf16.count
            let before = host.context
            host.insert(text)
            var undo = KeyboardEditUndo()
            undo.record(text, from: before, to: host.context, wasEmpty: false)
            XCTAssertNil(undo.available(at: host.context, eligible: true), host.text)
            undo.recordPaste(text, from: before, to: host.context, wasEmpty: false)
            XCTAssertNil(undo.available(at: host.context, eligible: true), host.text)
            undo.recordSavedText(text, from: before, to: host.context, wasEmpty: false)
            XCTAssertNil(undo.available(at: host.context, eligible: true), host.text)
        }
    }

    @MainActor func testQuickPasteUndoIsBoundToItsFieldAndRestoresSelection() throws {
        let host = EditingHost("Hi ", right: "!")
        host.selected = "old"
        let original = host.text
        let before = host.context
        let text = "မင်္ဂလာပါ 👋"
        var undo = KeyboardEditUndo()
        host.insert(text)
        undo.recordPaste(text, from: before, to: host.context, wasEmpty: false)
        let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        XCTAssertEqual(undo.accessibilityHint, "Restore the previous text.")
        XCTAssertFalse(undo.isTranslation)
        XCTAssertTrue(undo.undo(id, in: host, eligible: true))
        XCTAssertEqual(host.text, original)
        XCTAssertFalse(undo.undo(id, in: host, eligible: true))
    }

    @MainActor func testSavedTextUndoRestoresSelectionAndExpiresOnCaretChange() throws {
        let host = EditingHost("Hi ", right: "!")
        host.selected = "မြန်မာစာ 👋🏽"
        let original = host.text
        let before = host.context
        let snippet = "ကခ"
        var undo = KeyboardEditUndo()
        host.insert(snippet)
        undo.recordSavedText(snippet, from: before, to: host.context, wasEmpty: false)
        let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        XCTAssertTrue(undo.undo(id, in: host, eligible: true))
        XCTAssertEqual(host.text, original)
        let start = host.context
        host.insert(snippet)
        undo.recordSavedText(snippet, from: start, to: host.context, wasEmpty: false)
        let next = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        host.moveCaret(byUTF16: -1)
        XCTAssertTrue(undo.observe(host.context, eligible: true))
        host.moveCaret(byUTF16: 1)
        XCTAssertFalse(undo.undo(next, in: host, eligible: true))
        XCTAssertEqual(host.text, "Hi မြန်မာစာ 👋🏽ကခ!")
    }

    @MainActor func testTranslationUndoRestoresVerbatimSelectionOnceIncludingSelectAll() throws {
        let source = "မြန်မာစာ 👩🏽‍💻\nနောက်တစ်ကြောင်း"
        for (left, right) in [("", ""), ("Before ", " after")] {
            let host = EditingHost(left, right: right)
            host.nilAtEmptyEdges = true
            host.selected = source
            let before = host.context
            XCTAssertTrue(TextReplacementMatch(input: source, replacement: "Two lines.").replaceSelection(at: before, in: host))
            var undo = KeyboardEditUndo()
            undo.recordTranslation("Two lines.", from: before, to: host.context)
            let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
            XCTAssertEqual(undo.accessibilityHint, "Restore the previous text.")
            XCTAssertTrue(undo.undo(id, in: host, eligible: true))
            XCTAssertEqual(host.text, left + source + right)
            XCTAssertFalse(undo.undo(id, in: host, eligible: true))
        }
    }

    @MainActor func testTranslationUndoPreservesEnglishForRejectedRestoreAndSkipsClippedResults() throws {
        let host = EditingHost("Hi ", right: " there")
        host.selected = "စာ"
        let before = host.context
        host.insert("hello")
        var undo = KeyboardEditUndo()
        host.limit = 3
        undo.recordTranslation("hello", from: before, to: host.context)
        XCTAssertNil(undo.available(at: host.context, eligible: true))
        host.limit = 100
        undo.recordTranslation("hello", from: before, to: host.context)
        let id = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        host.rejectedInput = "စာ"
        XCTAssertFalse(undo.undo(id, in: host, eligible: true))
        XCTAssertEqual(host.text, "Hi hello there")
    }

    @MainActor func testDictationUndoRemovesOnlyTheInsertedPhraseWithScalarOrGraphemeDeletes() throws {
        for scalar in [false, true] {
            for prefix in ["", "Earlier phrase. "] {
                let host = EditingHost(prefix, right: " next")
                host.nilAtEmptyEdges = true
                host.deletesScalar = scalar
                let (record, id) = try insertDictation("မြန်မာစာ 👨‍👩‍👧\nနောက်တစ်ကြောင်း", in: host)
                var undo = record
                XCTAssertTrue(undo.undo(id, in: host, eligible: true))
                XCTAssertEqual(host.text, prefix + " next")
                let deletions = host.deletions
                XCTAssertFalse(undo.undo(id, in: host, eligible: true))
                XCTAssertEqual(host.deletions, deletions)
            }
        }
    }

    @MainActor func testDictationUndoDismissesPermanentlyAfterEditsSelectionFieldOrEligibilityChanges() throws {
        for kind in 0..<5 {
            let host = EditingHost("Existing ")
            var (undo, id) = try insertDictation("စာ", in: host)
            let original = host.context
            let changed: HostContext
            switch kind {
            case 0: changed = HostContext(document: original.document, before: (original.before ?? "") + "x", after: "", selection: nil)
            case 1: changed = HostContext(document: original.document, before: "Existing ", after: "စာ", selection: nil)
            case 2: changed = HostContext(document: original.document, before: "Existing ", after: "", selection: "စာ")
            case 3: changed = HostContext(document: UUID(), before: original.before, after: original.after, selection: nil)
            default: changed = original
            }
            XCTAssertTrue(undo.observe(changed, eligible: kind != 4))
            undo.observe(original, eligible: true)
            XCTAssertNil(undo.available(at: original, eligible: true))
            XCTAssertFalse(undo.undo(id, in: host, eligible: true))
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testDictationUndoSurvivesOnlyTheSameShortcutsEmptyListeningState() {
        let host = EditingHost("Earlier ")
        let before = host.context
        let session = UUID()
        host.insert("စာ")
        var undo = KeyboardEditUndo()
        var waiting = DictationBridge.State(session: session, phrase: UUID(), phase: .listening,
                                            preview: "", expires: .distantFuture, externalStart: Date())
        undo.record("စာ", from: before, to: host.context, wasEmpty: false)
        XCTAssertFalse(undo.isWaitingForNextDraft(waiting))
        undo.record("စာ", from: before, to: host.context, wasEmpty: false, shortcutSession: UUID())
        XCTAssertFalse(undo.isWaitingForNextDraft(waiting))
        undo.record("စာ", from: before, to: host.context, wasEmpty: false, shortcutSession: session)
        XCTAssertTrue(undo.isWaitingForNextDraft(waiting))
        waiting.level = 5
        XCTAssertTrue(undo.isWaitingForNextDraft(waiting))
        waiting.preview = "နောက်"
        XCTAssertFalse(undo.isWaitingForNextDraft(waiting))
        waiting.preview = ""
        waiting.phase = .finishing
        XCTAssertFalse(undo.isWaitingForNextDraft(waiting))
        waiting.phase = .listening
        waiting.externalStart = nil
        XCTAssertFalse(undo.isWaitingForNextDraft(waiting))
    }

    @MainActor func testDictationUndoStaleTapCannotRemoveTheNewerPhrase() throws {
        let host = EditingHost("Before ")
        var (undo, first) = try insertDictation("ပထမ", in: host)
        let before = host.context
        host.insert("ဒုတိယ")
        undo.record("ဒုတိယ", from: before, to: host.context, wasEmpty: false)
        let second = try XCTUnwrap(undo.available(at: host.context, eligible: true))
        XCTAssertFalse(undo.undo(first, in: host, eligible: true))
        XCTAssertEqual(host.deletions, 0)
        XCTAssertTrue(undo.undo(second, in: host, eligible: true))
        XCTAssertEqual(host.text, "Before ပထမ")
    }

    @MainActor func testDictationUndoRequiresTheCompleteVerifiedInsertion() {
        for kind in 0..<4 {
            let host = EditingHost("Before ")
            if kind == 0 { host.maximumLength = host.left.utf16.count + 1 }
            if kind == 1 { host.rejectedInput = "မြန်မာစာ" }
            if kind == 2 { host.limit = 2 }
            if kind == 3 { host.hidesLeft = true }
            let before = host.context
            host.insert("မြန်မာစာ")
            var undo = KeyboardEditUndo()
            undo.record("မြန်မာစာ", from: before, to: host.context, wasEmpty: false)
            XCTAssertNil(undo.available(at: host.context, eligible: true))
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testDictationUndoRejectsAChangedCaretEvenWithoutAHostCallback() throws {
        let host = EditingHost("Before ")
        var (undo, id) = try insertDictation("စာ", in: host)
        host.moveCaret(byUTF16: -1)
        let expected = host.text
        XCTAssertFalse(undo.undo(id, in: host, eligible: true))
        XCTAssertEqual(host.text, expected)
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testDictationUndoRestoresVerifiedPartialDeletionIfTheHostRejectsFurtherDeletes() throws {
        let host = EditingHost("Before ")
        var (undo, id) = try insertDictation("hello", in: host)
        host.rejectDeletesAfter = 2
        XCTAssertFalse(undo.undo(id, in: host, eligible: true))
        XCTAssertEqual(host.text, "Before hello")
        XCTAssertNil(undo.available(at: host.context, eligible: true))
    }

    @MainActor func testDictationUndoHandlesABoundedContextWindowAndEmptyDocument() throws {
        for prefix in ["", String(repeating: "earlier ", count: 20)] {
            let host = EditingHost(prefix)
            host.limit = 16
            host.nilAtEmptyEdges = true
            var (undo, id) = try insertDictation("မြန်မာစာ", in: host)
            XCTAssertTrue(undo.undo(id, in: host, eligible: true))
            XCTAssertEqual(host.text, prefix)
        }
    }

    @MainActor func testArithmeticAnswerReplacesOnlyTheExpressionAtTheOriginalCaret() throws {
        for (equation, answer) in [("၁၂+၇=", "၁၉"), ("၁+၂×၃=", "၇")] {
            let host = EditingHost("စုစုပေါင်း " + equation, right: " ကျပ်")
            let caret = host.context
            let choices = try XCTUnwrap(ArithmeticSuggestion(at: caret)).completions
            guard case .arithmeticResult(let match) = choices[1].action else { return XCTFail(equation) }
            host.moveCaret(byUTF16: -1)
            XCTAssertFalse(match.replace(at: caret, in: host), equation)
            XCTAssertEqual(host.deletions, 0, equation)
            host.moveCaret(byUTF16: 1)
            XCTAssertTrue(match.replace(at: caret, in: host), equation)
            XCTAssertTrue(choices[1].confirmed(from: caret, to: host.context), equation)
            XCTAssertEqual(host.text, "စုစုပေါင်း " + answer + " ကျပ်", equation)
        }
    }

    @MainActor func testBackspaceWithoutReplacementSkipsUndoContextReads() {
        let host = EditingHost("hello")
        var automatic = AutomaticTextReplacement()
        XCTAssertFalse(automatic.canUndo(at: host.context))
        guard case .unavailable = automatic.undoExpansion(in: host) else { return XCTFail() }
        XCTAssertEqual(host.contextReads, 0)
    }

    @MainActor func testLiteralAlternateRestoresFirstTapOnlyOnConfirmedRejection() {
        for (prefix, suffix) in [("", ""), ("pr", ""), ("pr", "!")] {
            for rejects in [false, true] {
                let host = EditingHost(prefix + "e", right: suffix)
                host.deleteBackward()
                let caret = host.context
                if rejects { host.rejectedInput = "é" }
                else { host.delaysInsertContext = true }
                host.insert("é")
                let restored = BurmeseHostEditor().restoreIfInsertRejected("e", replacement: "é", at: caret, in: host)
                XCTAssertEqual(restored, rejects)
                XCTAssertEqual(host.left, prefix + (rejects ? "e" : "é"))
                XCTAssertEqual(host.right, suffix)
            }
        }
    }

    @MainActor func testSingleWaKeepsLaterVowelsSeparateAndCannotReviseAfterCaretChange() {
        let host = EditingHost("x ", right: " end")
        var editor = BurmeseHostEditor()
        for key in ["ပ", "ါ", "ဝ", "ု", "ိ"] {
            editor.type(key, mayReviseWa: key == "ဝ", in: host)
        }
        XCTAssertEqual(host.text, "x ပါဝို end")
        editor.type("က", in: host)
        let previous = editor.segmentBeforeTap("ဝ", at: host.context)
        editor.type("ဝ", mayReviseWa: true, in: host)
        editor.finish(in: host)
        host.moveCaret(byUTF16: -1)
        XCTAssertFalse(editor.reviseTap("ွ", following: previous, in: host))
        XCTAssertEqual(host.text, "x ပါဝိုကဝ end")
    }

    @MainActor func testFirstTapIsVisibleBeforeAlternateReplacesItsComposition() {
        for excludesMark in [true, false] {
            for deletesScalar in [true, false] {
                for (prefix, primary, alternate) in [
                    ([], "က", "ဥ"), (["က"], "ိ", "ီ"), (["က", "ေ"], "ျ", "ှ"),
                    ([], "ေ", "ဗ"), (["ေ"], "က", "ဥ"), (["က"], "ုံ", "ုံး"), (["က"], "င", "င်္"),
                    (["က"], "်", "္"), (["က"], "့", "ံ"), (["က"], "ြ", "ဲ"),
                    (["က"], "ာ", "ဦ"), (["ပ"], "ော", "ေါ"), (["က"], "ော", "ေါ"), ([], "ဝ", "ွ"),
                    (["က"], "ဝ", "ွ"), (["ေ","က"], "ဝ", "ွ"), (["ပ","ါ"], "ဝ", "ွ"),
                    (["က"], "ါ", "ွ"), (["က", "ဴ"], "ည", "ႇ"),
                    (["ေ", "ႎ"], "ယ", "ႈ"), (["ေ", "ႎ"], "း", "ႏ")
                ] {
                    let actual = EditingHost("x ", right: " end"), expected = EditingHost("x ", right: " end")
                    actual.excludesMark = excludesMark
                    expected.excludesMark = excludesMark
                    actual.deletesScalar = deletesScalar
                    expected.deletesScalar = deletesScalar
                    var editor = BurmeseHostEditor(), reference = BurmeseHostEditor()
                    for key in prefix {
                        editor.type(key, correctingAA: true, in: actual)
                        reference.type(key, correctingAA: true, in: expected)
                    }
                    let segment = editor.segmentBeforeTap(primary, at: actual.context)
                    editor.type(primary, correctingAA: true, mayReviseWa: primary == "ဝ", in: actual)
                    XCTAssertNotEqual(actual.text, expected.text, primary)
                    reference.type(alternate, correctingAA: true, in: expected)
                    XCTAssertTrue(editor.reviseTap(alternate, following: segment, correctingAA: true, in: actual), primary)
                    XCTAssertEqual(actual.text, expected.text, primary)
                    editor.type("ိ", correctingAA: true, in: actual)
                    reference.type("ိ", correctingAA: true, in: expected)
                    XCTAssertEqual(actual.text, expected.text, primary)
                }
            }
        }
    }

    @MainActor func testAutomaticUndoRequiresFreshHostConfirmation() {
        let host = EditingHost("PRE omw")
        var automatic = AutomaticTextReplacement()
        let match = TextReplacementMatch(input: "omw", replacement: "On my way")
        XCTAssertNotNil(automatic.expand([match], at: host.context, in: host))
        let deletions = host.deletions
        guard case .unavailable = automatic.undoExpansion(in: host) else { return XCTFail() }
        XCTAssertEqual(host.deletions, deletions)
        XCTAssertEqual(host.text, "PRE On my way ")
    }

    @MainActor func testAutomaticUndoProbeRequiresBothNeighborsAndPreservesLengthLimits() {
        let match = TextReplacementMatch(input: "omw", replacement: "On my way")
        for right in ["", "! then"] {
            let host = EditingHost("PRE omw", right: right)
            var automatic = AutomaticTextReplacement()
            XCTAssertNotNil(automatic.expand([match], at: host.context, in: host))
            let caret = host.context
            func target(_ left: String, _ after: String?) -> HostContext? {
                let probe = HostContext(document: caret.document, before: left, after: after, selection: nil)
                return automatic.returnCaret(from: probe, to: caret)
            }

            XCTAssertNil(automatic.returnCaret(from: caret, to: caret))
            host.moveCaret(byUTF16: right.isEmpty ? -1 : 1)
            XCTAssertEqual(automatic.returnCaret(from: host.context, to: caret), caret)
            host.selected = "new"
            XCTAssertNil(automatic.returnCaret(from: host.context, to: caret))
            host.selected = nil
            host.document = UUID()
            XCTAssertNil(automatic.returnCaret(from: host.context, to: caret))
            if right.isEmpty {
                XCTAssertEqual(target("PRE On my way", nil), caret)
                XCTAssertEqual(target("my way", " "), caret)
                XCTAssertNil(target("different", " "))
                XCTAssertNil(target("PRE On my way", "!"))
                XCTAssertNil(target("PRE", " "))
                XCTAssertNil(target("PRE On", " m"))
                let clipped = target("PRE On m", "y")
                XCTAssertEqual(clipped?.before, "PRE On my")
                XCTAssertFalse(automatic.canUndo(at: clipped ?? caret))
            } else {
                XCTAssertEqual(target("way !", " then"), caret)
                XCTAssertNil(target("different!", " then"))
                XCTAssertNil(target("PRE On my way !", " changed"))
            }
        }
    }

    @MainActor func testAutomaticUndoRejectsAClippedConfirmationEvenIfTheProxyLaterReplaysItsProjection() {
        let host = EditingHost("PRE omw")
        var automatic = AutomaticTextReplacement()
        let match = TextReplacementMatch(input: "omw", replacement: "On my way")
        XCTAssertNotNil(automatic.expand([match], at: host.context, in: host))
        let projected = host.context
        host.left = "PRE On my"
        automatic.confirmUndo(at: host.context)
        host.cachedContext = projected
        let deletions = host.deletions
        guard case .unavailable = automatic.undoExpansion(in: host) else { return XCTFail() }
        XCTAssertEqual(host.deletions, deletions)
        XCTAssertEqual(host.text, "PRE On my")
    }

    @MainActor func testFailedAutomaticUndoReconfirmationRevokesEarlierConfirmation() {
        let host = EditingHost("PRE omw")
        var automatic = AutomaticTextReplacement()
        let match = TextReplacementMatch(input: "omw", replacement: "On my way")
        XCTAssertNotNil(automatic.expand([match], at: host.context, in: host))
        automatic.confirmUndo(at: host.context)
        let projected = host.context
        host.left = "PRE On my"
        automatic.confirmUndo(at: host.context)
        host.cachedContext = projected
        let deletions = host.deletions
        guard case .unavailable = automatic.undoExpansion(in: host) else { return XCTFail() }
        XCTAssertEqual(host.deletions, deletions)
        XCTAssertEqual(host.text, "PRE On my")
    }

    @MainActor func testAutomaticTextReplacementAndUndoPreserveScriptsCaseAndNeighbors() {
        for scalarDeletion in [false, true] {
            for (source, target) in [("Omw", "On my way"), ("addr1", "123 Example Street"),
                                      ("ကို", "မင်္ဂလာပါ 🥰"), ("family", "👨‍👩‍👧‍👦"),
                                      ("မဂ", "Hello မြန်မာ"), ("sig", "Regards\nName")] {
                let host = EditingHost("ရှေ့ " + source, right: ", နောက်")
                host.deletesScalar = scalarDeletion
                var automatic = AutomaticTextReplacement()
                let match = TextReplacementMatch(input: source, replacement: target)
                XCTAssertNotNil(automatic.expand([match], at: host.context, in: host))
                XCTAssertEqual(host.text, "ရှေ့ " + target + " , နောက်")
                automatic.confirmUndo(at: host.context)
                guard case .handled(let restored) = automatic.undoExpansion(in: host) else { return XCTFail("Undo was unavailable") }
                XCTAssertTrue(restored)
                XCTAssertEqual(host.left, "ရှေ့ " + source)
                XCTAssertEqual(host.right, ", နောက်")
                XCTAssertNil(automatic.expand([match], at: host.context, in: host), "Undo must keep this occurrence literal")
                XCTAssertEqual(host.text, "ရှေ့ " + source + ", နောက်")
            }
        }
    }

    @MainActor func testAutomaticReplacementCooperatesWithDoubleSpace() throws {
        for language in [Language.english, .burmese] {
            let host = EditingHost("omw")
            host.nilAtEmptyEdges = true
            var automatic = AutomaticTextReplacement()
            let match = TextReplacementMatch(input: "omw", replacement: "See you")
            guard let expansion = automatic.expand([match], at: host.context, in: host) else { return XCTFail() }
            var doubleSpace = DoubleSpaceShortcut()
            let now = Date()
            XCTAssertNil(doubleSpace.separator(for: language, at: expansion.beforeSpace, now: now))
            let separator = try XCTUnwrap(doubleSpace.separator(for: language, at: host.context, now: now.addingTimeInterval(0.2)))
            XCTAssertEqual(separator, language == .english ? ". " : "။ ")
            let replacement = TextReplacementMatch(input: " ", replacement: separator)
            XCTAssertTrue(replacement.replace(at: host.context, in: host))
            automatic.observe(host.context)
            guard case .unavailable = automatic.undoExpansion(in: host) else { return XCTFail("Double-Space ends the undo transaction") }
            XCTAssertEqual(host.text, "See you" + separator)
            for mode in 0...2 {
                let filtered = EditingHost("See you ")
                if mode == 0 { filtered.rejectedInput = separator }
                if mode == 1 { filtered.maximumLength = filtered.left.utf16.count }
                if mode == 2 { filtered.rejectDeletesAfter = 0 }
                XCTAssertFalse(replacement.replace(at: filtered.context, in: filtered))
                XCTAssertEqual(filtered.text, "See you ")
            }
        }
    }

    @MainActor func testAutomaticReplacementRequiresOneChoiceAndHonorsExplicitKeeping() {
        let host = EditingHost("sig")
        let first = TextReplacementMatch(input: "sig", replacement: "first")
        let second = TextReplacementMatch(input: "sig", replacement: "second")
        var automatic = AutomaticTextReplacement()
        XCTAssertNil(automatic.expand([first, second], at: host.context, in: host))
        XCTAssertEqual(host.deletions, 0)
        automatic.keep(at: host.context)
        XCTAssertNil(automatic.expand([first], at: host.context, in: host))
        host.insert(" sig")
        automatic.observe(host.context)
        XCTAssertNotNil(automatic.expand([first], at: host.context, in: host))
        XCTAssertEqual(host.text, "sig first ")
    }

    @MainActor func testAutomaticUndoInvalidatesForTypingSelectionsDocumentsAndCursorChanges() {
        for change in ["type", "selection", "field", "cursor", "command"] {
            let host = EditingHost("omw", right: "!")
            var automatic = AutomaticTextReplacement()
            let match = TextReplacementMatch(input: "omw", replacement: "On my way")
            XCTAssertNotNil(automatic.expand([match], at: host.context, in: host))
            automatic.confirmUndo(at: host.context)
            switch change {
            case "type": host.insert("x")
            case "selection": host.selected = "selected"
            case "field": host.document = UUID()
            case "cursor": host.moveCaret(byUTF16: -2)
            default: automatic.cancelUndo()
            }
            let unchanged = host.text, deletions = host.deletions
            automatic.observe(host.context)
            guard case .unavailable = automatic.undoExpansion(in: host) else { return XCTFail(change) }
            XCTAssertEqual(host.text, unchanged)
            XCTAssertEqual(host.deletions, deletions)
        }
    }

    @MainActor func testAutomaticReplacementHandlesObservableHostLimitsAndUnavailableUndo() {
        let match = TextReplacementMatch(input: "omw", replacement: "On my way")
        let rejected = EditingHost("omw")
        rejected.rejectedInput = match.replacement
        var automatic = AutomaticTextReplacement()
        XCTAssertNil(automatic.expand([match], at: rejected.context, in: rejected))
        XCTAssertEqual(rejected.text, "omw")
        let clipped = EditingHost("omw")
        clipped.maximumLength = 4
        XCTAssertNil(automatic.expand([match], at: clipped.context, in: clipped))
        XCTAssertEqual(clipped.text, "omw")

        let smallWindow = EditingHost("omw")
        XCTAssertNotNil(automatic.expand([match], at: smallWindow.context, in: smallWindow))
        automatic.confirmUndo(at: smallWindow.context)
        smallWindow.limit = 3
        guard case .unavailable = automatic.undoExpansion(in: smallWindow) else { return XCTFail() }
        XCTAssertEqual(smallWindow.text, "On my way ")
    }

    @MainActor func testTextReplacementAtUIKitDocumentEdges() {
        for right in ["", "!", " next"] {
            for input in ["Omw", "ကို"] {
                let host = EditingHost(input, right: right)
                host.nilAtEmptyEdges = true
                let original = host.context
                let match = TextReplacementMatch(input: input, replacement: "On my way! 🥰")
                XCTAssertTrue(match.replace(at: original, in: host))
                XCTAssertEqual(host.text, "On my way! 🥰" + right)
                XCTAssertTrue(match.confirmed(from: original, to: host.context))
            }
        }
    }
    @MainActor func testTextReplacementPreservesNeighborsAcrossScriptsAndDeletionUnits() {
        for scalarDeletion in [false, true] {
            for movesByGrapheme in [false, true] {
                for (input, output) in [("Omw", "On my way!"), ("addr1", "123 Example Street"),
                                         (";mail", "a@example.test"), ("မဂ", "မင်္ဂလာပါ 🙏🏽"),
                                         ("ကို", "Hello 👨‍👩‍👧‍👦"), ("family", "👨‍👩‍👧‍👦"),
                                         ("😊", "a smile"), ("brb", "ခဏစောင့်ပါ")] {
                    let host = EditingHost("ရှေ့ 🥰 " + input, right: ", နောက်")
                    host.deletesScalar = scalarDeletion
                    host.movesByGrapheme = movesByGrapheme
                    let original = host.context
                    let match = TextReplacementMatch(input: input, replacement: output)
                    let candidate = Completion(title: output, suffix: "", action: .textReplacement(match))
                    XCTAssertTrue(match.replace(at: original, in: host), input)
                    XCTAssertEqual(host.left, "ရှေ့ 🥰 " + output)
                    XCTAssertEqual(host.right, ", နောက်")
                    XCTAssertEqual(host.caretMoves, 0)
                    XCTAssertTrue(candidate.confirmed(from: original, to: host.context))
                    XCTAssertFalse(candidate.learned)
                    XCTAssertTrue(candidate.isTextReplacement)
                    XCTAssertFalse(match.replace(at: original, in: host))
                }
            }
        }
    }

    @MainActor func testTextReplacementRestoresObservableRejectedOrTruncatedInsertion() {
        for scalarDeletion in [false, true] {
            for output in ["On my way!", "မင်္ဂလာပါ", "👨‍👩‍👧‍👦 hello"] {
                for maximum in [nil, 10, 11, 14] as [Int?] {
                    let host = EditingHost("say omw", right: "!")
                    host.deletesScalar = scalarDeletion
                    host.maximumLength = maximum
                    if maximum == nil { host.rejectedInput = output }
                    let original = host.context
                    let match = TextReplacementMatch(input: "omw", replacement: output)
                    if !match.replace(at: original, in: host) {
                        XCTAssertEqual(host.text, "say omw!", "\(output), max \(String(describing: maximum))")
                    } else {
                        XCTAssertEqual(host.text, "say " + output + "!")
                    }
                }
            }
        }
    }

    @MainActor func testTextReplacementSkipsStaleSelectionsAndUnreadableShortcuts() {
        let match = TextReplacementMatch(input: "omw", replacement: "On my way!")
        let host = EditingHost("say omw")
        let original = host.context
        host.document = UUID()
        XCTAssertFalse(match.replace(at: original, in: host))
        host.selected = "selection"
        XCTAssertFalse(match.replace(at: host.context, in: host))
        host.selected = nil
        host.limit = 2
        XCTAssertFalse(match.replace(at: host.context, in: host))
        host.hidesLeft = true
        XCTAssertFalse(match.replace(at: host.context, in: host))
        XCTAssertEqual(host.deletions, 0)
        XCTAssertEqual(host.text, "say omw")
    }

    @MainActor func testTextReplacementWithASlidingHostWindow() {
        for limit in [4, 8, 16] {
            let host = EditingHost("a paragraph ending with omw", right: "!")
            host.limit = limit
            let original = host.context
            let match = TextReplacementMatch(input: "omw", replacement: "On my way to the meeting!")
            XCTAssertTrue(match.replace(at: original, in: host))
            XCTAssertEqual(host.text, "a paragraph ending with On my way to the meeting!!")
            XCTAssertTrue(match.confirmed(from: original, to: host.context))
        }
    }

    @MainActor func testTextReplacementAfterCommittingActiveBurmeseComposition() {
        for excludesMark in [false, true] {
            let host = EditingHost("say ", right: "!")
            host.excludesMark = excludesMark
            var editor = BurmeseHostEditor()
            for key in ["က", "ု", "ိ"] { editor.type(key, in: host) }
            let suggested = editor.contextForSuggestions(host.context)
            let replacements = TextReplacements([.init(input: "ကို", replacement: "မင်္ဂလာပါ")])
            let match = replacements.matches(at: suggested).first
            XCTAssertNotNil(match)
            editor.finish(in: host)
            XCTAssertTrue(match?.replace(at: host.context, in: host) == true)
            XCTAssertEqual(host.text, "say မင်္ဂလာပါ!")
        }
    }

    @MainActor func testCapitalizationUndoRequiresTheOriginalCaretAndAnActualDeletion() {
        let host = EditingHost("say I,", right: " here")
        let caret = host.context
        let undo = EnglishCaseChoice(action: .undoCapitalization(original: "i"), caret: caret)
        XCTAssertNil(undo.afterBackspace(from: caret, in: host))
        host.selected = "selection"
        XCTAssertNil(undo.action(at: host.context))
        host.selected = nil
        host.moveCaret(byUTF16: -2)
        XCTAssertNil(undo.action(at: host.context))
        host.moveCaret(byUTF16: 2)
        host.deleteBackward()
        let kept = undo.afterBackspace(from: caret, in: host)
        XCTAssertEqual(host.text, "say i here")
        XCTAssertEqual(kept?.action(at: host.context), .keepSpelling)
        host.document = UUID()
        XCTAssertNil(kept?.action(at: host.context))
    }

    @MainActor func testCompletionAppendsOnlyAtTheOriginalCaret() {
        let host = EditingHost("Draft. I")
        let context = host.context
        let pick = Completion(title: "I'll", suffix: "'ll")
        host.left = "Draft. "
        host.selected = "I"
        XCTAssertFalse(pick.appendSuffix(at: context, in: host))
        XCTAssertEqual(host.text, "Draft. I")
        host.selected = nil
        host.right = "I"
        XCTAssertFalse(pick.appendSuffix(at: context, in: host))
        host.left += "I"
        host.right = ""
        XCTAssertTrue(pick.appendSuffix(at: context, in: host))
        XCTAssertTrue(pick.confirmed(from: context, to: host.context))
        host.insert(" ")
        XCTAssertEqual(host.text, "Draft. I'll ")
        XCTAssertEqual(host.caretMoves, 0)
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testEnglishReplacementPreservesNeighborsAndEndsAtWordBoundary() async throws {
        for (left, right, result) in [("he", "lo", "hello"), ("", "helo", "hello"),
                                     ("thankyo", "", "thank you"), ("thanky", "", "thank you"),
                                     ("thankyou", "", "thank you"), ("se", "eyou", "see you"),
                                     ("hellowrold", "", "hello world"), ("howareyou", "", "how are you"),
                                     ("hello", "world", "hello world"), ("iloveyou", "", "I love you"),
                                     ("ta", "ht", "that"), ("spel", "lingg", "spelling")] {
            let host = EditingHost("မင်္ဂလာ🥰 " + left, right: right + ", too.")
            let context = host.context
            let token = try XCTUnwrap(EnglishToken(before: host.left, after: host.right))
            XCTAssertTrue(token.replace(with: result, at: context, in: host))
            XCTAssertEqual(host.left, "မင်္ဂလာ🥰 " + result)
            XCTAssertEqual(host.right, ", too.")
            XCTAssertFalse(token.replace(with: result, at: context, in: host))
        }
    }

    @MainActor func testEnglishCorrectionStopsBeforeMovingANewCaret() throws {
        for switchField in [true, false] {
            let host = EditingHost("i")
            let token = try XCTUnwrap(EnglishToken(before: host.left, after: host.right))
            host.afterDelete = { field in
                if switchField { field.document = UUID() }
                else { field.selected = "selected" }
                field.left = "Keep"
                field.right = " here"
            }
            XCTAssertFalse(token.replace(with: "I", at: host.context, in: host))
            XCTAssertEqual(host.left, "Keep")
            XCTAssertEqual(host.right, " here")
            XCTAssertEqual(host.caretMoves, 1)
        }
    }

    @MainActor func testEnglishCorrectionRestoresTextWhenHostRejectsInsertion() async throws {
        for (left, right, target, rejected) in [("go ba", "d!", "bed", "e"),
                                                ("go aab", "!", "aaa", "a")] {
            let host = EditingHost(left, right: right)
            host.rejectedInput = rejected
            let token = try XCTUnwrap(EnglishToken(before: host.left, after: host.right))
            XCTAssertFalse(token.replace(with: target, at: host.context, in: host))
            XCTAssertEqual(host.left, left)
            XCTAssertEqual(host.right, right)
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testReplacementCanBeLongerThanTheVisibleHostContext() async throws {
        let host = EditingHost("go bad", right: "!")
        host.limit = 3
        let token = try XCTUnwrap(EnglishToken(before: host.context.before ?? "", after: "!"))
        XCTAssertTrue(token.replace(with: "better", at: host.context, in: host))
        XCTAssertEqual(host.left, "go better")
        XCTAssertEqual(host.right, "!")
    }

    func testSuggestionConfirmationRequiresTheExpectedHostEdit() throws {
        let document = UUID()
        func context(_ left: String?, _ right: String?, _ selected: String? = nil) -> HostContext {
            HostContext(document: document, before: left, after: right, selection: selected)
        }
        let hello = Completion(title: "hello", suffix: "lo")
        let prefix = context("say hel", "!")
        XCTAssertTrue(prefix.isHostEdit(after: context("say ", "!")))
        XCTAssertTrue(prefix.isHostEdit(after: context("say ", "!", "hey")))
        XCTAssertTrue(prefix.isHostEdit(after: context("say hello", "!")))
        XCTAssertFalse(prefix.isHostEdit(after: context("say ", "hel!")))
        XCTAssertFalse(prefix.isHostEdit(after: context("say ", "!", "hel")))
        XCTAssertFalse(prefix.isHostEdit(after: HostContext(document: UUID(), before: "hi", after: nil, selection: nil)))
        XCTAssertTrue(hello.confirmed(from: prefix, to: context("ello", "!")))
        XCTAssertFalse(hello.confirmed(from: prefix, to: prefix))
        XCTAssertFalse(hello.confirmed(from: prefix, to: context("odd hello", "!")))
        XCTAssertFalse(hello.confirmed(from: prefix, to: context("say hello", "?")))
        XCTAssertFalse(hello.confirmed(from: prefix, to: context(nil, "!")))
        XCTAssertFalse(hello.confirmed(from: prefix, to: context("say hello", "!", "x")))
        XCTAssertFalse(hello.confirmed(from: prefix, to: HostContext(document: UUID(), before: "say hello", after: "!", selection: nil)))

        let token = try XCTUnwrap(EnglishToken(before: "say he", after: "lo!"))
        let correction = Completion(title: "hello", suffix: "", action: .replace(token))
        XCTAssertTrue(correction.confirmed(from: context("say he", "lo!"), to: context("say hello", "!")))
        let selection = Completion(title: "ကျောင်း", suffix: "", action: .selection)
        XCTAssertTrue(selection.confirmed(from: context("သူ", "မှာ", "ကျော"), to: context("သူကျောင်း", "မှာ")))
    }

    @MainActor func testDeferredSpaceAfterCorrectionsInBoundedHost() throws {
        for (input, title) in [("thankyo", "thank you"), ("im", "I'm"), ("i", "I")] {
            let host = EditingHost("say " + input)
            host.limit = input.count
            let original = host.context
            let token = try XCTUnwrap(EnglishToken(before: original.before ?? "", after: ""))
            let candidate = Completion(title: title, suffix: "", action: .replace(token))
            XCTAssertTrue(token.replace(with: title, at: original, in: host))
            XCTAssertTrue(candidate.confirmed(from: original, to: host.context))
            XCTAssertEqual(host.text, "say " + title)
            var spacing = DeferredEnglishSpace()
            spacing.remember(host.context, accepted: title)
            host.limit = 100
            spacing.observe(host.context)
            XCTAssertTrue(spacing.consume(before: "f", at: host.context))
            XCTAssertFalse(spacing.consume(before: "f", at: host.context))
        }
    }

    @MainActor func testVowelOrdersWithSlidingAndDisappearingContext() async {
        let prefix = String(repeating: "paragraph ", count: 44)
        for excludesMark in [false, true] {
            for limit in [2, 64, 1000] {
                for scalarDeletion in [false, true] {
                    for taps in [["က", "ု", "ိ"], ["က", "ိ", "ု"]] {
                        let host = EditingHost(prefix, right: " end")
                        host.limit = limit
                        host.excludesMark = excludesMark
                        host.deletesScalar = scalarDeletion
                        host.hidesLeftAfterDeletion = true
                        var editor = BurmeseHostEditor()
                        for tap in taps { editor.type(tap, in: host) }
                        editor.finish(in: host)
                        XCTAssertEqual(host.left.unicodeScalars.map(\.value), (prefix + "ကို").unicodeScalars.map(\.value))
                        XCTAssertEqual(host.right, " end")
                        XCTAssertEqual(host.deletions, 0)
                    }
                }
            }
        }
    }

    @MainActor func testReplacementInAFieldThatFiltersZeroWidthSpace() async {
        let host = EditingHost("A ", right: " end")
        host.rejectedInput = "\u{200B}"
        var editor = BurmeseHostEditor()
        for tap in ["က", "ိ", "ု", "ီ"] { editor.type(tap, in: host) }
        XCTAssertEqual(host.text, "A ကီု end")
    }

    @MainActor func testLengthLimitPreservesTheExistingVowel() {
        for scalarDelete in [true, false] {
            for prefix in ["", "example ", String(repeating: "abc ", count: 30)] {
                let host = EditingHost(prefix, right: "!")
                host.excludesMark = true
                host.maximumLength = prefix.utf16.count + 3
                host.movesByGrapheme = true
                host.deletesScalar = scalarDelete
                var editor = BurmeseHostEditor()
                for key in ["က", "ု"] { editor.type(key, in: host) }
                host.delaysInsertContext = !prefix.isEmpty
                editor.type("ိ", in: host)
                host.cachedContext = nil
                editor.finish(in: host)
                XCTAssertEqual(host.left, prefix + "ကု")
                XCTAssertEqual(host.right, "!")
            }
        }
    }

    @MainActor func testVowelReplacementAfterTrimmedIntermediateWebNotification() {
        let host = EditingHost("paragraph ")
        host.excludesMark = true
        host.movesByGrapheme = true
        host.deletesScalar = true
        var editor = BurmeseHostEditor()
        for key in ["က", "ု", "ိ"] { editor.type(key, in: host) }
        let notification = HostContext(document: host.document, before: "aragraph က", after: "က", selection: nil)
        editor.check(notification, in: host)
        editor.type("ီ", in: host)
        XCTAssertEqual(host.left, "paragraph ကီု")
    }

    @MainActor func testBaseConversionsInOneCharacterWindow() {
        for (base, mark, result) in [("စ", "ျ", "ဈ"), ("ဥ", "ီ", "ဦ"), ("သ", "ြ", "ဩ")] {
            for prefix in ["A ", base, result] {
                let host = EditingHost(prefix, right: " Z")
                host.limit = 1
                host.excludesMark = true
                var editor = BurmeseHostEditor()
                editor.type(base, in: host)
                host.delaysInsertContext = prefix == result
                editor.type(mark, in: host)
                host.cachedContext = nil
                editor.finish(in: host)
                XCTAssertEqual(host.left, prefix + result)
                XCTAssertEqual(host.right, " Z")
            }
        }
    }

    @MainActor func testCursorDragAcrossACompoundCharacterInBothHostModels() {
        for grapheme in [true, false] {
            let host = EditingHost("aကို", right: "b")
            host.movesByGrapheme = grapheme
            SpacebarCursorDrag.move(-1, document: host.document, in: host)
            XCTAssertEqual(host.left, "a")
            XCTAssertEqual(host.right, "ကိုb")
            SpacebarCursorDrag.move(1, document: host.document, in: host)
            XCTAssertEqual(host.left, "aကို")
            XCTAssertEqual(host.right, "b")
        }
    }

    @MainActor func testSpaceDragClampsAtHostEdgesAndIgnoresAnotherDocument() {
        let host = EditingHost("ကို👩🏽‍💻")
        host.movesByGrapheme = true
        SpacebarCursorDrag.move(-5, document: host.document, in: host)
        XCTAssertEqual(host.left, "")
        SpacebarCursorDrag.move(1, document: UUID(), in: host)
        XCTAssertEqual(host.left, "")
        SpacebarCursorDrag.move(1, document: host.document, in: host)
        XCTAssertEqual(host.left, "ကို")
        // The alternative UTF-16 projection splits the first emoji surrogate pair.
        SpacebarCursorDrag.move(1, document: host.document, in: host)
        XCTAssertEqual(host.left, "ကို👩🏽‍💻")
        XCTAssertEqual(host.right, "")
    }

    @MainActor func testSpaceDragLeavesSelectionUntouched() {
        let host = EditingHost("ကို", right: "လ")
        host.selected = "မ"
        SpacebarCursorDrag.move(-1, document: host.document, in: host)
        SpacebarCursorDrag.move(1, document: host.document, in: host)
        XCTAssertEqual(host.caretMoves, 0)
        XCTAssertEqual(host.selected, "မ")
    }

    @MainActor func testDeclinedReplacementKeepsExistingText() async {
        for excludes in [false, true] {
            let host = EditingHost("A ", right: " end")
            host.excludesMark = excludes
            host.movesByGrapheme = excludes
            var editor = BurmeseHostEditor()
            editor.type("စ", in: host)
            host.rejectedInput = "ဈ"
            editor.type("ျ", in: host)
            XCTAssertEqual(host.left, "A စ")
            XCTAssertEqual(host.right, " end")
        }
    }

    @MainActor func testReplacingAnOwnedVowelWhenDeletionHidesLeftContext() async {
        for scalarDeletion in [false, true] {
            let host = EditingHost("A 👩🏽‍💻 ", right: " end")
            host.deletesScalar = scalarDeletion
            host.hidesLeftAfterDeletion = true
            var editor = BurmeseHostEditor()
            for tap in ["က", "ိ", "ု", "ီ"] { editor.type(tap, in: host) }
            editor.finish(in: host)
            XCTAssertEqual(host.text, "A 👩🏽‍💻 ကီု end")
            XCTAssertEqual(host.right, " end")
        }
    }

    @MainActor func testDeleteCommittedPlaceholderPreservesNeighbor() async {
        for prefix in ["A", "A ", "👩🏽‍💻"] {
            for scalarDeletion in [false, true] {
                let host = EditingHost(prefix + "\u{200C}ေ", right: " end")
                host.deletesScalar = scalarDeletion
                var editor = BurmeseHostEditor()
                editor.backspace(in: host)
                XCTAssertEqual(host.text, prefix + "\u{200C} end")
                editor.backspace(in: host)
                XCTAssertEqual(host.text, prefix + " end")
            }
        }
    }

    @MainActor func testBurmeseSpellingOnlyChangesOwnedSequences() {
        let cases = [
            ("ဉ ပ ေ ဒ", "ဥပဒေ"),
            ("ဉ ပ မ ာ", "ဥပမာ"),
            ("ရ ာ သ ီ ဉ တ ု", "ရာသီဥတု"),
            ("ဉ က ္ က ဋ္ဌ", "ဥက္ကဋ္ဌ"),
            ("ဉ က္က ဋ္ဌ", "ဥက္ကဋ္ဌ"),
            ("က ြ က ် ဉ", "ကြက်ဥ"),
            ("ဉ ီ း", "ဦး"),
            ("စ ဥ ့ ်", "စဉ့်"),
            ("စ ဥ ် ့", "စဉ့်"),
            ("ဉ ာ ဏ ်", "ဉာဏ်"),
            ("ဉ တ ်", "ဉတ်"),
            ("ဉ ုံ", "ဉုံ"),
            ("၄ င ် း", "၎င်း"),
            ("၄ င်း တ ို ့", "၎င်းတို့"),
            ("၄ င ်", "၄င်"),
            ("၁ ၄ င်း", "၁၄င်း"),
            ("2 ၄ င်း", "2၄င်း"),
            ("၄ င ် ⌫ း", "၄ငး"),
            ("၀ င ်", "ဝင်"),
            ("၀ မ ် း", "ဝမ်း"),
            ("၀ မ်း", "ဝမ်း"),
            ("၀ န ်", "ဝန်"),
            ("ေ ၀", "ဝေ"),
            ("၀ ို", "ဝို"),
            ("၁ ၀ မ်း", "၁၀မ်း"),
            ("၂ ဝ ၂ ၆", "၂၀၂၆"),
            ("၂ ဝ", "၂ဝ"),
            ("A ၂ ဝ ၃", "A၂ဝ၃"),
            ("ဉ စ ္ စ ာ", "ဥစ္စာ"),
            ("ဉ စ္စ ာ", "ဥစ္စာ"),
            ("ဉ က ္ ခ", "ဉက္ခ"),
            ("၀ မ ု ိ", "၀မို"),
            ("၄ င ု ိ", "၄ငို"),
            ("၀ ာ", "ဝာ"),
            ("၁ ဝ ၂ ⌫ င ်", "၁၀င်"),
            ("၂ ဝ ၂ ၀ မ်း", "၂၀၂၀မ်း"),
            ("၀ ၄ င ် း", "၀၄င်း"),
            ("၄ င်း ⌫ း", "၎င်း"),
            ("၇ န ်", "၇န်"),
            ("သ ္ သ", "သ္သ"),
            ("န ဲ့ ပ ြီး တ ော့ ပ ေါ့ ခ ေါ်", "နဲ့ပြီးတော့ပေါ့ခေါ်"),
            ("သ ုံး န ိုင် လ ိုက် ပ ြီ", "သုံးနိုင်လိုက်ပြီ"),
            ("ခ ွ ိ ု ꩻ ⌫", "ခွို"),
            ("ပ အ ိ ု ဝ ် ႏ ⌫", "ပအိုဝ်"),
            ("က ဴ ႇ ⌫", "ကဴ"),
            ("က ဴ ႈ ⌫ ⌫", "က"),
            ("က ꩻ ၄ င်း", "ကꩻ၎င်း"),
            ("ဝ ် ႏ ၀ င်", "ဝ်ႏဝင်"),
            ("ေ ရ်္ က္က", "ရ်္က္ကေ"),
            ("ေ ရ်္ က", "ရ်္ကေ"),
            ("ရ်္ က ⌫ ခ", "ရ်္ခ"),
            ("ေ ၑ ၐ ၖ", "ၑေၐၖ"),
        ]
        for (keys, expected) in cases {
            for excludes in [false, true] {
                let host = EditingHost("A ", right: " Z")
                host.excludesMark = excludes
                host.deletesScalar = !excludes
                var editor = BurmeseHostEditor()
                for key in keys.unicodeScalars.split(separator: " ").map(String.init) {
                    if key == "⌫" { editor.backspace(in: host) }
                    else { editor.type(key, in: host) }
                }
                editor.finish(in: host)
                XCTAssertEqual(host.text, "A " + expected + " Z", keys)
            }
        }
        let host = EditingHost("၄င်")
        var editor = BurmeseHostEditor()
        editor.type("း", in: host)
        editor.finish(in: host)
        XCTAssertEqual(host.text, "၄င်း")
    }

    @MainActor func testEitherAAKeyUsesTheSyllableSpelling() {
        for key in ["ါ", "ာ"] {
            for (prefix, expected) in [
                (["ခ"], "ခါ"), (["ဂ"], "ဂါ"), (["င"], "ငါ"), (["ဒ"], "ဒါ"),
                (["ပ"], "ပါ"), (["ဝ"], "ဝါ"), (["က"], "ကာ"), (["ဓ"], "ဓာ"),
                (["ေ", "ပ"], "ပေါ"), (["ပ", "ြ"], "ပြာ"), (["ဒ", "ွ"], "ဒွါ"),
                (["က္ခ"], "က္ခာ"), (["ဒ", "္", "ဓ"], "ဒ္ဓါ"), (["င်္", "ဂ"], "င်္ဂါ"),
                ([], key)
            ] {
                let host = EditingHost("A ", right: " Z")
                var editor = BurmeseHostEditor()
                for tap in prefix + [key] { editor.type(tap, correctingAA: true, in: host) }
                editor.finish(in: host)
                XCTAssertEqual(host.text, "A " + expected + " Z", (prefix + [key]).description)
            }
        }
    }

    @MainActor func testAmbiguousStacksKeepTheTypedVowelWithCorrectionEnabled() {
        for word in ["အဓိပ္ပာယ်", "အဓိပ္ပါယ်", "ပုဏ္ဍါး", "ဘဏ္ဍာ"] {
            for excludesMark in [true, false] {
                let host = EditingHost("A ", right: " Z")
                host.excludesMark = excludesMark
                var editor = BurmeseHostEditor()
                for key in word.unicodeScalars { editor.type(String(key), correctingAA: true, in: host) }
                editor.finish(in: host)
                XCTAssertEqual(host.text, "A " + word + " Z")
            }
        }
    }

    @MainActor func testAACompoundLateMedialDeletionAndLiteralInput() {
        for enabled in [true, false] {
            for excludesMark in [true, false] {
                let host = EditingHost("A ", right: " Z")
                host.excludesMark = excludesMark
                var editor = BurmeseHostEditor()
                func type(_ key: String) { editor.type(key, correctingAA: enabled, in: host) }
                type("ပ")
                type("ော")
                XCTAssertEqual(host.text, enabled ? "A ပေါ Z" : "A ပော Z")
                editor.backspace(in: host)
                type("ါ")
                type("ြ")
                XCTAssertEqual(host.text, enabled ? "A ပြော Z" : "A ပြေါ Z")
                type("က")
                type("ေါ")
                editor.finish(in: host)
                XCTAssertEqual(host.text, enabled ? "A ပြောကော Z" : "A ပြေါကေါ Z")
            }
        }
    }

    @MainActor func testAACorrectionUsesOnlyVisibleCaretContextWhenResuming() {
        for (left, key, expected) in [("old ခ", "ာ", "ါ"), ("old ကေ", "ါ", "ာ"),
                                     ("old ပ္ပ", "ာ", "ာ"), ("old ဏ္ဍ", "ါ", "ါ"),
                                     ("old ဤ", "ါ", "ါ"), ("old ခ ", "ာ", "ာ"), ("old ခ၊", "ာ", "ာ")] {
            let host = EditingHost(left, right: " Z")
            var editor = BurmeseHostEditor()
            editor.type(key, correctingAA: true, in: host)
            editor.finish(in: host)
            XCTAssertEqual(host.text, left + expected + " Z")
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testRecordedGboardTapsThroughHostEditor() async throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "GboardBurmese", withExtension: "tsv"))
        let cases = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        XCTAssertEqual(cases.count, 458)
        for line in cases {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 2 else { return XCTFail("Malformed Gboard fixture: \(line)") }
            let taps = fields[0].unicodeScalars.split(separator: " ").map(String.init)
            let expected = fields[1] == "{empty}" ? "" : fields[1].replacingOccurrences(of: "{ZWNJ}", with: "\u{200C}")
            for excludesMark in [false, true] {
                for scalarDeletion in [false, true] {
                    for snaps in [false, true] {
                        let host = EditingHost("A ", right: " Z")
                        host.deletesScalar = scalarDeletion
                        host.excludesMark = excludesMark
                        host.movesByGrapheme = snaps
                        var editor = BurmeseHostEditor()
                        for tap in taps {
                            if tap == "⌫" { editor.backspace(in: host) }
                            else { editor.type(tap, in: host) }
                        }
                        editor.finish(in: host)
                        XCTAssertEqual(host.text.unicodeScalars.map(\.value),
                                       ("A " + expected + " Z").unicodeScalars.map(\.value), String(fields[0]))
                    }
                }
            }
        }
    }

    @MainActor func testVowelFirstSyllableUpdatesMarkedRangeWithoutMovingTheWebCaret() {
        let cases = [(["ေ", "က"], "ကေ"), (["ေ", "မ", "ြ"], "မြေ"),
                     (["ေ", "က", "ျ", "ာ", "့"], "ကျော့"), (["ေ", "က", "္", "က"], "က္ကေ")]
        for (keys, expected) in cases {
            let host = EditingHost("A ", right: " end")
            host.excludesMark = true
            host.limit = 1
            var editor = BurmeseHostEditor()
            for key in keys {
                editor.type(key, in: host)
                editor.check(host.context, in: host)
            }
            XCTAssertEqual(editor.contextForSuggestions(host.context).before, " " + expected)
            editor.finish(in: host)
            XCTAssertEqual(host.text.unicodeScalars.map(\.value), ("A " + expected + " end").unicodeScalars.map(\.value))
            XCTAssertNil(host.marked)
            XCTAssertEqual(host.caretMoves, 0)
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testBackspaceAndRetypeInWebMarkedSyllable() {
        let host = EditingHost("left ", right: " right")
        host.excludesMark = true
        host.limit = 1
        var editor = BurmeseHostEditor()
        for key in ["ေ", "က", "ျ"] { editor.type(key, in: host) }
        editor.backspace(in: host)
        XCTAssertEqual(host.text, "left ကျ right")
        editor.type("ာ", in: host)
        editor.finish(in: host)
        XCTAssertEqual(host.text, "left ကျာ right")
        editor.type("ေ", in: host)
        editor.backspace(in: host)
        editor.backspace(in: host)
        XCTAssertEqual(host.text, "left ကျာ right")
        XCTAssertNil(host.marked)
        XCTAssertEqual(host.deletions, 0)
    }

    @MainActor func testVerifiedPlainEditsInScalarAndGraphemeCaretFields() {
        for prefix in ["", "abc ", "က ", String(repeating: "paragraph ", count: 40)] {
            for snaps in [false, true] {
                for (keys, expected) in [
                    (["က", "ု", "ိ"], "ကို"), (["က", "ိ", "ု", "ီ"], "ကီု"),
                    (["ေ", "က", "ျ", "ာ", "့"], "ကျော့"),
                    (["ေ", "က", "္", "က"], "က္ကေ"), (["ေ", "င်္", "က"], "င်္ကေ"),
                    (["ေ", "က္ခ"], "က္ခေ"), (["က","ိ","ု","က","ိ","ု"], "ကိုကို")
                ] {
                    let host = EditingHost(prefix, right: " end")
                    host.excludesMark = true
                    host.movesByGrapheme = snaps
                    host.deletesScalar = true
                    host.limit = 300
                    var editor = BurmeseHostEditor()
                    for key in keys {
                        editor.type(key, in: host)
                        XCTAssertNil(host.marked, keys.joined())
                        XCTAssertEqual(editor.contextForSuggestions(host.context), host.context)
                    }
                    editor.finish(in: host)
                    XCTAssertEqual(host.left, prefix + expected, keys.joined())
                    XCTAssertEqual(host.right, " end")
                }
            }
        }
    }

    @MainActor func testPrebaseSyllableImmediatelyAfterNgaAsat() {
        let cases = [
            (["အ", "ဆ", "င", "်", "ေ", "ပ", "ြ"], "အဆင်ပြေ"),
            (["တ", "င", "်", "ေ", "က", "ြ"], "တင်ကြေ"),
            (["ေ", "အ", "ာ", "င", "်", "ေ", "မ", "ြ"], "အောင်မြေ"),
            (["ေ", "ပ", "ြ", "လ", "ည", "်"], "ပြေလည်")
        ]
        for (keys, expected) in cases {
            for limit in [1, 100] {
                let host = EditingHost()
                host.excludesMark = true
                host.movesByGrapheme = true
                host.deletesScalar = true
                host.limit = limit
                var editor = BurmeseHostEditor()
                for key in keys {
                    let probes = host.movesLeftFromPrebase
                    editor.type(key, in: host)
                    editor.check(host.context, in: host)
                    if limit == 100 && key == "ြ" { XCTAssertEqual(host.movesLeftFromPrebase, probes) }
                }
                editor.finish(in: host)
                XCTAssertEqual(host.left, expected)
            }
        }
    }

    @MainActor func testLowerVowelAndAnusvaraInEitherOrderAfterEveryBurmeseConsonant() {
        for consonant in "ကခဂဃငစဆဇဈဉညဋဌဍဎဏတထဒဓနပဖဗဘမယရလဝသဟဠအ" {
            for marks in [["ု", "ံ"], ["ံ", "ု"]] {
                let host = EditingHost()
                host.movesByGrapheme = true
                var editor = BurmeseHostEditor()
                for key in [String(consonant)] + marks { editor.type(key, in: host) }
                editor.finish(in: host)
                XCTAssertEqual(Array(host.text.unicodeScalars), Array((String(consonant) + "ုံ").unicodeScalars))
            }
        }
    }

    @MainActor func testPhotoMarkOrderPreservesSurroundingTextAndRespectsLengthLimit() {
        for scalarDelete in [false, true] {
            for marks in [["ံ", "ု"], ["ု", "ံ"]] {
                for limited in [false, true] {
                    let host = EditingHost("A ", right: " Z")
                    host.movesByGrapheme = true
                    host.deletesScalar = scalarDelete
                    if limited { host.maximumLength = "A ဓာတ်ပံ Z".utf16.count }
                    var editor = BurmeseHostEditor()
                    for key in ["ဓ", "ာ", "တ", "်", "ပ"] + marks { editor.type(key, in: host) }
                    editor.finish(in: host)
                    let expected = limited ? "ဓာတ်ပ" + marks[0] : "ဓာတ်ပုံ"
                    XCTAssertEqual(Array(host.left.unicodeScalars), Array(("A " + expected).unicodeScalars))
                    XCTAssertEqual(host.right, " Z")
                }
            }
        }
    }

    @MainActor func testReorderingAnusvaraWhenHostIgnoresCaretMoves() {
        for scalarDelete in [false, true] {
            for limited in [false, true] {
                let host = EditingHost("ဓာတ်", right: "!")
                host.deletesScalar = scalarDelete
                host.ignoresCaretMoves = true
                if limited { host.maximumLength = "ဓာတ်ပံ!".utf16.count }
                var editor = BurmeseHostEditor()
                for key in ["ပ", "ံ", "ု"] { editor.type(key, in: host) }
                editor.finish(in: host)
                XCTAssertEqual(host.left, limited ? "ဓာတ်ပံ" : "ဓာတ်ပုံ")
                XCTAssertEqual(host.right, "!")
            }
        }
    }

    @MainActor func testVisibleMarkDoesNotImplyScalarCaretMovement() {
        let host = EditingHost("abc ", right: " tail")
        host.movesByGrapheme = true
        host.deletesScalar = true
        var editor = BurmeseHostEditor()
        for key in ["ေ", "က", "္", "က", "ျ"] {
            editor.type(key, in: host)
            XCTAssertNil(host.marked)
        }
        XCTAssertEqual(host.text, "abc က္ကျေ tail")
    }

    @MainActor func testRejectedAndDelayedVowelRewritesPreservePreviouslyTypedText() {
        for tail in ["", " tail"] {
            for scalarDelete in [false, true] {
                for rejects in [false, true] {
                    let host = EditingHost("abc ", right: tail)
                    host.excludesMark = true
                    host.movesByGrapheme = true
                    host.deletesScalar = scalarDelete
                    var editor = BurmeseHostEditor()
                    for key in ["က", "ိ", "ု"] { editor.type(key, in: host) }
                    if rejects { host.rejectedInput = scalarDelete ? "ီု" : "ကီု" }
                    host.delaysInsertContext = true
                    editor.type("ီ", in: host)
                    host.cachedContext = nil
                    editor.finish(in: host)
                    XCTAssertEqual(host.left, rejects ? "abc ကို" : "abc ကီု")
                    XCTAssertEqual(host.right, tail)
                }
            }
        }
    }

    @MainActor func testDisappearingLeftWindowResumesWithAMarkedSuffix() {
        for scalarDelete in [false, true] {
            let host = EditingHost("A ", right: " ending")
            host.limit = 3
            host.deletesScalar = scalarDelete
            host.excludesMark = true
            host.movesByGrapheme = true
            host.hidesLeftAfterDeletion = true
            var editor = BurmeseHostEditor()
            for key in ["က", "ိ", "ု", "ီ"] { editor.type(key, in: host) }
            XCTAssertEqual(host.text, "A ကီု ending")
            XCTAssertNotNil(host.marked)
            editor.type("့", in: host)
            editor.finish(in: host)
            XCTAssertEqual(host.left, "A ကီု့")
            XCTAssertEqual(host.right, " ending")
        }
    }

    @MainActor func testDelayedCommitContextIsVerifiedOnTheNextKey() {
        let host = EditingHost("abc ", right: " tail")
        host.excludesMark = true
        host.deletesScalar = true
        host.movesByGrapheme = true
        host.delaysUnmarkContext = true
        var editor = BurmeseHostEditor()
        editor.type("ေ", in: host)
        XCTAssertNil(host.marked)
        XCTAssertEqual(host.context.before, "abc ")
        editor.check(host.context, in: host)
        XCTAssertEqual(editor.contextForSuggestions(host.context).before, "abc \u{200C}ေ")
        host.cachedContext = nil
        for key in ["က", "ျ"] { editor.type(key, in: host) }
        XCTAssertEqual(host.text, "abc ကျေ tail")
        XCTAssertNil(host.marked)
    }

    @MainActor func testFilteredPrebaseJoinerUsesOnlyTheObservedVowel() {
        let host = EditingHost("abc ", right: " tail")
        host.excludesMark = true
        host.movesByGrapheme = true
        host.deletesScalar = true
        host.stripsJoiner = true
        var editor = BurmeseHostEditor()
        for key in ["ေ", "က", "ျ"] { editor.type(key, in: host) }
        XCTAssertEqual(host.text, "abc ကျေ tail")
        XCTAssertNil(host.marked)
    }

    @MainActor func testOpaqueFieldReleasesASealedMarkAndCanComposeTheNextTail() {
        let host = EditingHost("before ")
        host.excludesMark = true
        host.hidesLeft = true
        var editor = BurmeseHostEditor()
        for key in ["ေ", "က", "ျ"] { editor.type(key, in: host) }
        XCTAssertNotNil(host.marked)
        editor.type("း", in: host)
        XCTAssertNil(host.marked)
        XCTAssertEqual(editor.contextForSuggestions(host.context).before, "ကျေး")
        for key in ["ု", "ိ"] { editor.type(key, in: host) }
        XCTAssertEqual(editor.contextForSuggestions(host.context).before, "ကျေးို")
        editor.finish(in: host)
        XCTAssertEqual(host.text, "before ကျေးို")
    }

    func testTailRemainsEditableThroughStackingAndReorderableVowels() {
        for (keys, editable) in [(["ေ"], true), (["ေ","က","္"], true), (["ေ","က","ာ","့"], true),
                                 (["က","ိ","ု"], true), (["က","း"], false)] {
            var syllable = BurmeseComposition()
            for key in keys { syllable.append(key) }
            XCTAssertEqual(syllable.canStillChangeTail, editable, keys.joined())
        }
    }

    @MainActor func testBackspaceInsideUnfinishedStackAfterSpace() async {
        let host = EditingHost("မ ", right: " end")
        var editor = BurmeseHostEditor()
        for key in ["ေ", "က", "္"] { editor.type(key, in: host) }
        // UIKit can delete its entire native marked range on the next Backspace.
        editor.backspace(in: host)
        XCTAssertEqual(host.text.unicodeScalars.map(\.value), "မ \u{200C}ေက end".unicodeScalars.map(\.value))
    }

    @MainActor func testReorderInBoundedAndUnavailableContext() async {
        for hidden in [true, false] {
            let host = EditingHost("wx", right: "z")
            host.limit = 1
            host.hidesLeft = hidden
            var editor = BurmeseHostEditor()
            for key in ["ေ", "က", "ျ", "ာ"] { editor.type(key, in: host) }
            XCTAssertEqual(host.text, "wxကျောz")
            editor.finish(in: host)
            XCTAssertNil(host.marked)
            XCTAssertEqual(host.deletions, 0)
        }
    }

    @MainActor func testMyanSanReordersOnlyTheActiveSegment() async {
        let host = EditingHost("old ကု ", right: " tail")
        host.limit = 1
        var editor = BurmeseHostEditor()
        for key in ["က", "ု", "ိ", "ပ", "ု", "ေ", "ဏ", "္", "ဏ", "း", "မ"] {
            editor.type(key, in: host)
        }
        XCTAssertEqual(host.text.unicodeScalars.map(\.value),
                       "old ကု ကိုပုဏ္ဏေးမ tail".unicodeScalars.map(\.value))
        XCTAssertEqual(host.deletions, 0)
        editor.backspace(in: host)
        XCTAssertEqual(host.text, "old ကု ကိုပုဏ္ဏေး tail")
    }

    @MainActor func testMyanSanOrdersInDifferentHostEditors() async {
        for hidden in [true, false] {
            for scalarDeletion in [true, false] {
                let host = EditingHost("A ", right: " Z")
                host.hidesLeft = hidden
                host.deletesScalar = scalarDeletion
                var editor = BurmeseHostEditor()
                for key in ["က","ု","ိ","မ","ြ","့","ု","ိ","စ","ျ","ဥ","ီ"] {
                    editor.type(key, in: host)
                }
                editor.finish(in: host)
                XCTAssertEqual(host.text.unicodeScalars.map(\.value), "A ကိုမြို့ဈဦ Z".unicodeScalars.map(\.value))
            }
        }
    }

    @MainActor func testCommittedDeletionAtBoundedCaretAndSelection() async {
        for scalar in [true, false] {
            let host = EditingHost("wxကျိ", right: "z")
            host.limit = 2
            host.deletesScalar = scalar
            var editor = BurmeseHostEditor()
            editor.backspace(in: host)
            XCTAssertEqual(host.text, "wxကျz")
            host.selected = "abc"
            editor.backspace(in: host)
            XCTAssertEqual(host.text, "wxကျz")
            XCTAssertEqual(host.deletions, 2)
        }
        let host = EditingHost("ကျိ", right: "z")
        host.hidesLeftAfterDeletion = true
        var editor = BurmeseHostEditor()
        editor.backspace(in: host)
        XCTAssertEqual(host.text, "z") // No evidence to reconstruct a host deletion.
    }

    @MainActor func testBackspaceLetsHostDeleteSelectedPendingVowel() async {
        let host = EditingHost("x", right: "z")
        var editor = BurmeseHostEditor()
        editor.type("ေ", in: host)
        editor.type("က", in: host)
        if host.marked == nil { host.left = "x" } // Move the selected range out of the left context.
        host.selected = "ကေ"
        let priorDeletions = host.deletions
        editor.backspace(in: host)
        XCTAssertEqual(host.text, "xz")
        XCTAssertEqual(host.deletions - priorDeletions, 1)
    }

    @MainActor func testRewrittenNeighborCannotRestoreAnOmittedMark() {
        for changeLeft in [true, false] {
            let host = EditingHost("Café ", right: " Café")
            host.excludesMark = true
            var editor = BurmeseHostEditor()
            editor.type("၄", in: host)
            XCTAssertEqual(host.marked, "၄")
            // The host replaces the field, dropping the mark and changing only
            // the scalar spelling of a neighboring word in the visible window.
            host.marked = nil
            if changeLeft { host.left = "Cafe\u{301} " }
            else { host.right = " Cafe\u{301}" }
            let updated = host.text
            editor.finish(in: host)
            XCTAssertTrue(host.text.utf8.elementsEqual(updated.utf8))
        }
    }

    @MainActor func testCompositionStopsWhenUnmarkChangesDocumentOrSelection() {
        for (switchField, selection) in [(true, nil), (false, "Keep"), (false, "၄"), (false, nil)] {
            for key in ["", "၁", "က", "finish"] {
                let host = EditingHost()
                var editor = BurmeseHostEditor()
                editor.type("၄", in: host)
                XCTAssertEqual(host.marked, "၄")
                host.afterUnmark = { field in
                    field.afterUnmark = nil
                    if switchField { field.document = UUID() }
                    field.selected = selection
                    field.left = "Other"
                }
                if key.isEmpty { editor.backspace(in: host) }
                else if key == "finish" { XCTAssertFalse(editor.finish(in: host)) }
                else { editor.type(key, in: host) }
                editor.finish(in: host)
                XCTAssertEqual(host.left, "Other")
                XCTAssertEqual(host.selected, selection)
                XCTAssertEqual(host.deletions, 0)
            }
        }
    }

    @MainActor func testPartialMarkInBoundedFieldStillAcceptsNextMonKey() {
        let host = EditingHost("Help ", right: "!")
        host.excludesMark = true
        host.maximumLength = 10
        host.limit = 2
        var editor = BurmeseHostEditor()
        for key in ["ဂ", "ှ", "်", "ေ", "လ", "ဝ"] { editor.type(key, regional: .mon, in: host) }
        XCTAssertEqual(host.left, "Help ဂှ်လ")
        XCTAssertEqual(host.marked, "ဝ")
        editor.backspace(in: host)
        XCTAssertEqual(host.text, "Help ဂှ်လ!")
    }

    @MainActor func testCompositionStopsWhenInsertingAMarkSwitchesDocuments() {
        let host = EditingHost("ဓာတ်", right: "!")
        var editor = BurmeseHostEditor()
        for key in ["ပ", "ံ"] { editor.type(key, in: host) }
        host.afterInsert = { field, text in
            guard text == "ု" else { return }
            field.document = UUID()
            field.left = "Keep"
            field.right = " this"
        }
        editor.type("ု", in: host)
        editor.finish(in: host)
        XCTAssertEqual(host.left, "Keep")
        XCTAssertEqual(host.right, " this")
    }

    @MainActor func testExternalEditAndDocumentSwitchDiscardOwnership() async {
        let host = EditingHost()
        var editor = BurmeseHostEditor()
        editor.type("ေ", in: host)
        host.unmark()
        host.left = "new"
        editor.type("က", in: host)
        XCTAssertEqual(host.text, "newက")
        editor.type("ေ", in: host)
        host.document = UUID()
        host.left = "other"
        host.marked = nil
        editor.type("ျ", in: host)
        XCTAssertEqual(host.text, "otherျ")
    }

    @MainActor func testVowelFirstSurvivesProxyWindowChange() {
        for excludes in [true, false] {
            let original = String(repeating: "old ", count: 20)
            let tail = String(repeating: " tail", count: 15)
            let host = EditingHost(original, right: tail)
            host.limit = 60
            host.excludesMark = excludes
            var editor = BurmeseHostEditor()
            editor.type("ေ", in: host)
            host.limit = 32
            editor.check(host.context, in: host)
            editor.type("က", in: host)
            editor.finish(in: host)
            XCTAssertEqual(host.text, original + "ကေ" + tail, "excluded mark: \(excludes)")
        }
    }
    @MainActor func testFinishingRepeatedSyllableWithOneVisibleGrapheme() {
        for snaps in [false, true] {
            for alreadyCommitted in [false, true] {
                for (remainingKeys, expected) in [([], "ကေကေ!"), (["ျ", "ာ"], "ကေကျော!")] {
                    let host = EditingHost("ကေ", right: "!")
                    host.movesByGrapheme = snaps
                    host.deletesScalar = snaps
                    host.excludesMark = true
                    host.limit = 1
                    var editor = BurmeseHostEditor()
                    editor.type("ေ", in: host)
                    editor.type("က", in: host)
                    if alreadyCommitted { host.unmark() }
                    for key in remainingKeys { editor.type(key, in: host) }
                    editor.finish(in: host)
                    XCTAssertEqual(host.text, expected)
                    XCTAssertNil(host.marked)
                }
            }
        }
    }
}
