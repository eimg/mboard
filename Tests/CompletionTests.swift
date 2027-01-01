import Foundation
import XCTest
@testable import MBoardCore

final class CompletionTests: XCTestCase {
    func testAddressRankingAndPrivacyBoundaries() throws {
        var history = AddressHistory()
        for value in ["me@example.org", "me@example.org", "me@example.net", "test.example.org",
                      "a@b@secret.org", "test.example.org?key=abc", "user:password@example.org",
                      "test.example.org/path", "test.example.org#fragment"] {
            history.record(value)
        }
        XCTAssertEqual(history.ranked, ["me@example.org", "test.example.org", "me@example.net"])
        func choices(_ text: String, _ field: AddressField) -> [AddressQuery.Pick] {
            AddressQuery(before: text, field: field)?.matches(history) ?? []
        }
        XCTAssertEqual(choices("me", .email).first?.title, "me@example.org")
        XCTAssertEqual(choices("you@", .email).first?.title, "example.org")
        XCTAssertEqual(choices("https://test.", .url).first?.suffix, "example.org")
        XCTAssertEqual(choices("see www.git", .prose).first?.suffix, "hub.com")
        XCTAssertEqual(choices("mail someone@g", .prose).first?.suffix, "mail.com")
        XCTAssertTrue(choices("me", .prose).isEmpty)
        XCTAssertTrue(choices("https://test.", .prose).isEmpty)
        XCTAssertTrue(choices("https://host.com/?q=foo@g", .prose).isEmpty)
        history.record("example.org")
        let domain = try XCTUnwrap(choices("you@ex", .email).first)
        XCTAssertEqual(domain.title, "example.org")
        XCTAssertNil(domain.remembered)
        XCTAssertEqual(choices("ex", .url).first?.remembered, "example.org")
        XCTAssertEqual(choices("me", .email).first?.remembered, "me@example.org")
        history.forget("me@example.org")
        XCTAssertEqual(choices("me", .email).first?.title, "me@example.net")
    }

    func testAddressRunRejectsPastesAndOnlyRetainsTheHost() {
        let id = UUID()
        func context(_ text: String) -> HostContext {
            HostContext(document: id, before: text, after: nil, selection: nil)
        }
        var run = AddressRun()
        _ = run.append("m", field: .email, from: context("pasted@example.co"), to: context("pasted@example.com"))
        XCTAssertNil(run.finish())
        var text = ""
        var saved = [String]()
        for key in "https://news.example.org/private?token=hidden" {
            let before = context(text)
            text.append(key)
            if let host = run.append(String(key), field: .url, from: before, to: context(text)) { saved.append(host) }
        }
        XCTAssertEqual(saved, ["news.example.org"])
        XCTAssertNil(run.finish())
    }

    func testSuggestionReplay() throws {
        // The same cases ship with the standalone Android test project.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let fixture = root.appendingPathComponent("android/app/src/test/resources/Suggestions.tsv")
        let replay = ProcessInfo.processInfo.environment["MBOARD_REPLAY"].map { URL(fileURLWithPath: $0) }
        let file = replay?.appendingPathComponent("queries.tsv") ?? fixture
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        XCTAssertFalse(lines.isEmpty)
        var output = ""
        for line in lines {
            let row = line.split(separator: "\t").map(String.init)
            let prefix = row[1]
            let matches: [Completion]
            if row[0] == "my" {
                matches = Completions.matches(before: prefix, after: "", language: .burmese)
            } else {
                let language = try XCTUnwrap(RegionalLanguage(rawValue: row[0]))
                matches = RegionalWordList.load(language).matches(before: prefix, after: "", learned: [])
            }
            for target in row.dropFirst(2) {
                XCTAssertTrue(target == "-" ? matches.isEmpty : matches.contains { $0.title == target }, String(line))
            }
            if replay != nil {
                output += matches.map { $0.title + "=" + $0.suffix }.joined(separator: "\t") + "\n"
            }
        }
        if let replay {
            try output.write(to: replay.appendingPathComponent("ios.tsv"), atomically: true, encoding: .utf8)
        }
    }

    func testRegionalLearningStaysWithItsKeyboard() throws {
        var history = LearnedWords()
        history.record("တၢ်", language: .burmese, regional: .karen)
        let restored = try JSONDecoder().decode(LearnedWords.self, from: JSONEncoder().encode(history))
        XCTAssertTrue(restored.ranked(for: .burmese).isEmpty)
        XCTAssertTrue(restored.ranking(for: .burmese, regional: .mon).words.isEmpty)
        let learned = restored.ranking(for: .burmese, regional: .karen).words
        let list = RegionalWordList.load(.karen)
        // A known compound wins over an unrelated shorter suffix in continuous text.
        let compound = list.matches(before: "အိၣ်တ", after: "", learned: learned)
        XCTAssertTrue(compound.first?.title.utf8.starts(with: "အိၣ်တ".utf8) == true)
        let results = list.matches(before: "ကညီတ", after: "", learned: learned)
        XCTAssertEqual(results.first?.title, "တၢ်")
        XCTAssertEqual(results.first?.learned, true)
        history.forget("တၢ်", language: .burmese, regional: .karen)
        XCTAssertTrue(history.ranking(for: .burmese, regional: .karen).words.isEmpty)
    }

    func testRegionalWordListsUseExactScalarsAndAvailableKeys() throws {
        let examples: [(RegionalLanguage, String, String)] = [
            (.shan, "မႂ", "မႂ်ႇသုင်"), (.mon, "တ္", "တ္ၚဲ"), (.karen, "တၢ", "တၢ်ဘျုး")
        ]
        for (language, prefix, word) in examples {
            let list = RegionalWordList.load(language)
            let results = list.matches(before: "abc " + prefix, after: "", learned: [])
            let match = try XCTUnwrap(results.first, language.rawValue)
            XCTAssertEqual(match.title, word)
            XCTAssertEqual(Array((prefix + match.suffix).utf8), Array(word.utf8))
            XCTAssertTrue(list.matches(before: prefix, after: "က", learned: []).isEmpty)
            let rows = language.rows(shift: false, numberRow: false)
            XCTAssertEqual(rows.map { $0.count }, language == .mon ? [11, 11, 8] : [10, 10, 7])
            var letters = rows.flatMap { $0 }
            if language == .mon { letters.append(RegionalLanguage.monRa()) }
            let keys = letters.flatMap { [$0.text] + $0.alternatives }
            let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Core/Resources/" + language.rawValue + ".txt")
            let required = Set(try String(contentsOf: path, encoding: .utf8).unicodeScalars).subtracting(["\n"])
            // A scalar inside a whole-word shortcut may still be impossible to type alone.
            let standalone = Set(keys.filter { $0.unicodeScalars.count == 1 }.compactMap { $0.unicodeScalars.first })
            XCTAssertEqual(required.subtracting(standalone), [], language.rawValue)
        }
    }


    func testNextWordsUseBundledContextAndInsertOnlyTheMissingText() throws {
        let document = UUID()
        func at(_ left: String) -> HostContext { HostContext(document: document, before: left, after: nil, selection: nil) }
        let typed = try XCTUnwrap(NextWordContext(at: at("I want "), language: .english, pendingEnglishSpace: false))
        let next = try XCTUnwrap(typed.suggestions(shift: false, allCaps: false).first)
        XCTAssertEqual(next, Completion(title: "to", suffix: "to", action: .nextWord))
        XCTAssertTrue(next.confirmed(from: at("I want "), to: at("I want to")))
        XCTAssertFalse(next.confirmed(from: at("I want "), to: at("I want ")))
        let accepted = try XCTUnwrap(NextWordContext(at: at("How are"), language: .english, pendingEnglishSpace: true))
        XCTAssertEqual(accepted.suggestions(shift: false, allCaps: false).first?.suffix, " you")
        XCTAssertEqual(accepted.suggestions(shift: true, allCaps: false).first?.title, "You")
        XCTAssertEqual(accepted.suggestions(shift: true, allCaps: true).first?.title, "YOU")

        func words(_ left: String, _ language: Language) -> [String] {
            NextWordContext(at: at(left), language: language, pendingEnglishSpace: false)?
                .suggestions(shift: false, allCaps: false).map(\.suffix) ?? []
        }
        XCTAssertEqual(words("Good ", .english).first, "morning")
        XCTAssertEqual(words("how are ", .english).first, "you")
        XCTAssertEqual(words("thank you ", .english).first, "for")
        XCTAssertNotEqual(words("thank\nyou ", .english).first, "for")
        for text in ["", "thank", "thank. ", "user@thank ", "https://thank ", "thank\n", "xqzv ", "နောက်မှ "] {
            XCTAssertTrue(words(text, .english).isEmpty, text)
        }
        XCTAssertEqual(words("ဟုတ်ကဲ့ မနက်ဖြန် ", .burmese).first, "ပြန်တွေ့မယ်")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let table = root.appendingPathComponent("Core/Resources/BurmeseNextWords.tsv")
        for line in try String(contentsOf: table, encoding: .utf8).split(separator: "\n") {
            let row = line.split(separator: "\t").map(String.init)
            XCTAssertEqual(words(row[0] + " ", .burmese), Array(row.dropFirst()))
            for target in row.dropFirst() {
                let prefix = String(target.unicodeScalars.prefix(1))
                let text = row[0] + " " + prefix
                let base = Completions.matches(before: text, after: "", language: .burmese)
                let items = PrefixPredictions.shared.ranked(base, before: text, language: .burmese,
                    associations: [], allCaps: false)
                let match = try XCTUnwrap(items.first { $0.title == target }, text)
                XCTAssertEqual(match.action, .append)
                XCTAssertEqual(Array((prefix + match.suffix).utf8), Array(target.utf8))
            }
        }
        for text in ["မနက်ဖြန်", "သွားမနက်ဖြန် ", "မနက်ဖြန်။ ", "မနက်ဖြန်\n", "good "] {
            XCTAssertTrue(words(text, .burmese).isEmpty, text)
        }
        for (right, selection) in [("existing", ""), ("", "selected")] {
            let caret = HostContext(document: document, before: "thank ", after: right, selection: selection)
            XCTAssertNil(NextWordContext(at: caret, language: .english, pendingEnglishSpace: false))
        }
    }

    func testSpacedPrefixesUseMappedContextWithoutDisplacingEdits() throws {
        let model = PrefixPredictions.shared
        var history = LearnedWords()
        func options(_ text: String) throws -> [Completion] {
            let token = try XCTUnwrap(EnglishToken(before: text, after: ""))
            let ranking = history.ranking(for: .english, previous: token.previousWord(in: text),
                earlier: "book", prefix: token.word, fuzzy: EnglishPrefix(token.word))
            let base = Completions.englishSuggestions(token, apple: [], guesses: [], learned: ranking.words,
                allCaps: false, context: NextWordContext.continuations(before: text, token: token),
                associations: ranking.associations)
            let result = model.ranked(base, before: text, language: .english,
                                      associations: ranking.associations, allCaps: false)
            XCTAssertLessThanOrEqual(result.count, 3)
            if base.contains(where: { $0.action != .append && !$0.keepsSpelling }) {
                XCTAssertEqual(result, base)
            }
            return result
        }
        XCTAssertNil(PrefixTable(Data("MBP1".utf8)))
        XCTAssertEqual(try options("book a t").first, Completion(title: "table", suffix: "able"))
        model.release()
        XCTAssertEqual(try options("book a T").first, Completion(title: "Table", suffix: "able"))
        XCTAssertEqual(try options("book a TA").first, Completion(title: "TABLE", suffix: "BLE"))
        XCTAssertFalse(try options("book a\nt").contains { $0.title == "table" })
        XCTAssertEqual(try options("book a jeyb").first?.title, "keyboard")
        XCTAssertEqual(try options("book a hellowrold").first?.title, "hello world")
        XCTAssertEqual(try options("book a hellowrold").last?.action, .keep)
        XCTAssertEqual(try options("good mir").first?.title, "morning")
        let quoted = Completion(title: "ta", suffix: "", action: .keep)
        let short = model.ranked([quoted], before: "book a ta", language: .english, associations: [], allCaps: false)
        XCTAssertEqual(short.first?.title, "table")
        XCTAssertEqual(short.last, quoted)
        history.record("ticket", language: .english, previous: "a", earlier: "book")
        let personal = try options("book a t")
        XCTAssertEqual(personal.first, Completion(title: "ticket", suffix: "icket", learned: true))
        XCTAssertTrue(personal.contains { $0.title == "table" })
        let my = model.ranked([], before: "ကျောင်း မ", language: .burmese, associations: [], allCaps: false)
        XCTAssertEqual(my.first, Completion(title: "မှာ", suffix: "ှာ"))
    }

    func testPersonalContinuationsSurviveReloadAndForgetEveryPosition() throws {
        var history = LearnedWords()
        for _ in 0..<8 {
            history.record("Department", language: .english, previous: "Technology", earlier: "Information")
        }
        for _ in 0..<3 {
            history.record("Technology", language: .english, previous: "Fairway", typed: true, intentionalCase: true)
        }
        history.record("Page", language: .english, previous: "Technology", earlier: "Fairway")
        history.record("မှာ", language: .burmese, previous: "Page", earlier: "Technology")
        history.record("meeting", language: .english, previous: "ဒီနေ့")
        history.record("သွားမယ်", language: .burmese, previous: "ကျောင်း", joined: true)
        history = try JSONDecoder().decode(LearnedWords.self, from: JSONEncoder().encode(history))
        func predict(_ last: String, _ prior: String? = nil, joined: Bool = false) -> [String] {
            history.ranking(for: .english, previous: last, earlier: prior, joined: joined, prediction: true).words
        }
        XCTAssertEqual(predict("fairway"), ["Technology"])
        XCTAssertEqual(predict("Technology", "FAIRWAY").first, "Page")
        XCTAssertEqual(predict("Technology").first, "Department")
        XCTAssertEqual(predict("Page"), ["မှာ"])
        XCTAssertEqual(predict("ဒီနေ့"), ["meeting"])
        XCTAssertEqual(predict("ကျောင်း", joined: true), ["သွားမယ်"])
        XCTAssertTrue(predict("ကျောင်း").isEmpty)
        history.forget("Fairway", language: .english)
        XCTAssertEqual(predict("Technology", "Fairway").first, "Department")
        history.forget("Page", language: .english)
        XCTAssertTrue(predict("Page", "Technology").isEmpty)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(history), as: UTF8.self).lowercased().contains("page"))
    }

    func testBurmeseRunsAndMixedPredictionsOnlyLearnVerifiedBoundaries() throws {
        let document = UUID()
        func at(_ left: String) -> HostContext { HostContext(document: document, before: left, after: "", selection: nil) }
        var tracker = TypingHistory()
        _ = tracker.accepted("Page", from: at("Pa"), to: at("Page"))
        _ = tracker.inserted(" ", from: at("Page"), to: at("Page "))
        tracker.composed("က", from: at("Page "), to: at("Page က"))
        tracker.composed("ု", from: at("Page က"), to: at("Page ကု"))
        tracker.composed("ိ", from: at("Page ကု"), to: at("Page ကို"))
        _ = tracker.inserted(" ", from: at("Page ကို"), to: at("Page ကို "))
        let run = try XCTUnwrap(tracker.settled(at: at("Page ကို ")))
        XCTAssertEqual(run.word, "ကို")
        XCTAssertEqual(run.previous, "Page")
        XCTAssertFalse(run.joined)
        var words = LearnedWords()
        for _ in 0..<3 {
            words.record(run.word, language: run.language, previous: run.previous, typed: true)
            words.record("ကျောင်းကျောင်းကျောင်း", language: .burmese, typed: true)
        }
        XCTAssertEqual(words.ranked(for: .burmese), ["ကို"])
        func predict(_ word: String, spaced: Bool = false) -> [String] {
            NextWordContext.personal(in: words, after: word, earlier: nil,
                spaced: spaced, shift: false, allCaps: false).map(\.suffix)
        }
        XCTAssertEqual(predict("Page"), [" ကို"])
        XCTAssertEqual(predict("Page", spaced: true), ["ကို"])
        words.record("meeting", language: .english, previous: "ဒီနေ့")
        XCTAssertEqual(predict("ဒီနေ့"), [" meeting"])
        _ = tracker.accepted("ကျောင်း", from: at("ကျ"), to: at("ကျောင်း"))
        tracker.composed("သ", from: at("ကျောင်း"), to: at("ကျောင်းသ"))
        let prior = tracker.accepted("သွားမယ်", from: at("ကျောင်းသ"), to: at("ကျောင်းသွားမယ်"))
        XCTAssertEqual(prior, "ကျောင်း")
        XCTAssertEqual(tracker.current?.joined, true)
        words.record("သွားမယ်", language: .burmese, previous: prior, joined: true)
        XCTAssertEqual(predict("ကျောင်း"), ["သွားမယ်"])
        tracker.composed("က", from: at("outside"), to: at("outsideက"))
        XCTAssertNil(tracker.current)
    }

    func testRepeatedJoinedBurmeseLearnsUnitsAndForgetsAssociations() throws {
        let run = "မနက်ဖြန်သွားမယ်"
        XCTAssertEqual(Completions.burmeseParts(run), ["မနက်ဖြန်", "သွားမယ်"])
        XCTAssertEqual(Completions.burmeseParts("မနက်ဖြန်အိမ်လာမယ်"), ["မနက်ဖြန်", "အိမ်", "လာမယ်"])
        var history = LearnedWords()
        for bad in ["အိမ်္လာမယ်", "ကျောင်းကျောင်းကျောင်း", "အိမ်xလာမယ်", String(repeating: "အိမ်", count: 9)] {
            XCTAssertNil(Completions.burmeseParts(bad))
        }
        history.record(run, language: .burmese, typed: true)
        XCTAssertNil(history.joinedBurmese(prefix: "မ"))
        history.record(run, language: .burmese, typed: true)
        let data = try JSONEncoder().encode(history)
        var restored = try JSONDecoder().decode(LearnedWords.self, from: data)
        // A learned join carries more evidence than either standalone part.
        XCTAssertTrue(restored.ranked(for: .burmese).isEmpty)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(run))
        for prefix in ["မ", "မနက်ဖြန်သ"] {
            let pair = try XCTUnwrap(restored.joinedBurmese(prefix: prefix))
            XCTAssertEqual(pair.title, run)
            XCTAssertEqual(Array((prefix + pair.suffix).utf8), Array(run.utf8))
        }
        XCTAssertEqual(NextWordContext.personal(in: restored, after: "မနက်ဖြန်", earlier: nil,
            spaced: false, shift: false, allCaps: false).first?.suffix, "သွားမယ်")
        XCTAssertNil(restored.joinedBurmese(prefix: "မနက်ဖြန်"))
        XCTAssertNil(restored.joinedBurmese(prefix: "မ", at: Date().addingTimeInterval(60 * 86400)))
        restored.forget(run, language: .burmese)
        XCTAssertNil(restored.joinedBurmese(prefix: "မ"))
        history.forget("သွားမယ်", language: .burmese)
        XCTAssertNil(history.joinedBurmese(prefix: "မ"))
        var triple = LearnedWords()
        for _ in 0..<2 { triple.record("မနက်ဖြန်အိမ်လာမယ်", language: .burmese, typed: true) }
        XCTAssertEqual(triple.joinedBurmese(prefix: "မနက်ဖြန်အိမ်"),
                       Completion(title: "လာမယ်", suffix: "လာမယ်", learned: true, action: .nextWord))
        triple.forget("အိမ်", language: .burmese)
        XCTAssertNil(triple.joinedBurmese(prefix: "မနက်ဖြန်အိမ်"))
        for word in ["သူတို့", "ဆိုတာ", "ဖြစ်ပါတယ်", "မကောင်းဘူး"] {
            XCTAssertTrue(Completions.knownBurmese(word))
        }
    }

    func testNextWordPicksLearnOnlyKeyboardOwnedPredecessors() {
        let document = UUID()
        func at(_ left: String) -> HostContext { HostContext(document: document, before: left, after: nil, selection: nil) }
        var history = TypingHistory()
        _ = history.inserted("a", from: at(""), to: at("a"))
        _ = history.inserted(" ", from: at("a"), to: at("a "))
        XCTAssertEqual(history.settled(at: at("a "))?.word, "a")
        XCTAssertEqual(history.accepted("lot", from: at("a "), to: at("a lot"), asNextWord: true), "a")
        XCTAssertEqual(history.accepted("of", from: at("a lot"), to: at("a lot of"), asNextWord: true), "lot")
        XCTAssertEqual(history.current?.earlier, "a")
        XCTAssertNil(history.accepted("for", from: at("thank you "), to: at("thank you for"), asNextWord: true))
        XCTAssertNil(history.finish())
    }

    func testQuotedSpellingLearnsExactCaseFromOnePickAndCanBeForgotten() throws {
        for word in ["MBoard", "XQZ", "O’Zenn"] {
            let token = try XCTUnwrap(EnglishToken(before: word, after: ""))
            let suggestions = Completions.englishSuggestions(token, apple: [], guesses: [], learned: [], allCaps: false)
            XCTAssertEqual(suggestions.count, 1)
            let literal = try XCTUnwrap(suggestions.first)
            XCTAssertEqual(literal.title, word)
            XCTAssertTrue(literal.teachesSpelling)
            let caret = HostContext(document: UUID(), before: word, after: "", selection: nil)
            XCTAssertTrue(literal.confirmed(from: caret, to: caret))
            var history = LearnedWords()
            history.record(literal.title, language: .english, intentionalCase: true)
            let ranked = history.ranking(for: .english)
            let prefix = try XCTUnwrap(EnglishToken(before: Completions.key(String(word.prefix(2))), after: ""))
            let first = Completions.englishSuggestions(prefix, apple: [], guesses: [], learned: ranked.words,
                                                        allCaps: false, personalCase: ranked.personalCase).first
            XCTAssertEqual(first?.title, word)
            XCTAssertEqual(first?.learned, true)
            history.forget(word, language: .english)
            XCTAssertTrue(history.ranked(for: .english).isEmpty)
        }
        XCTAssertFalse(Completion(title: "abc", suffix: "", action: .keepShortcut("abc")).teachesSpelling)
        for (left, right) in [("Zqx", "vv"), ("Zqx'", "")] {
            let token = try XCTUnwrap(EnglishToken(before: left, after: right))
            XCTAssertTrue(Completions.englishSuggestions(token, apple: [], guesses: [], learned: [], allCaps: false).isEmpty)
        }
    }

    func testEnglishCorrectionAndPhraseCandidates() throws {
        func titles(_ left: String, _ right: String, _ guesses: [String] = []) throws -> [String] {
            let token = try XCTUnwrap(EnglishToken(before: left, after: right))
            return Completions.englishSuggestions(token, apple: [], guesses: guesses, learned: [],
                                                  allCaps: false).map(\.title)
        }
        XCTAssertEqual(try titles("say he", "lo!"), ["hello", "helo"])
        XCTAssertEqual(try titles("", "Helo!").first, "Hello")
        XCTAssertTrue(try titles("say ", "hello").isEmpty)
        XCTAssertEqual(try titles("THANKYOU", "").first, "THANK YOU")
        XCTAssertEqual(try titles("see", "you").first, "see you")
        XCTAssertEqual(try titles("gotit", "", ["got it", "go tit"]), ["got it", "gotit"])
        for (typed, phrase) in [("helloworld", "hello world"), ("Hellowor", "Hello world"),
                                ("thisis", "this is"), ("pleasesend", "please send"), ("goodafternoon", "good afternoon"),
                                ("howareyou", "how are you"), ("iloveyou", "I love you"), ("iwantto", "I want to"),
                                ("letmekn", "let me know"), ("SEEYOUTOM", "SEE YOU TOMORROW"),
                                ("hellowrold", "hello world"), ("hellpworld", "hello world"),
                                ("goodmornign", "good morning")] {
            let choices = try titles(typed, "")
            XCTAssertEqual(choices.first, phrase, "\(typed) → \(choices)")
            XCTAssertEqual(choices.last, typed)
        }
        XCTAssertEqual(try titles("hello", "world!").first, "hello world")
        XCTAssertFalse(try titles("hello", "wor").contains("hello world"))
        for word in ["something", "another", "together", "notebook", "keyboard", "everyone", "someone",
                     "someon", "homework", "helloWorld", "MBoard"] {
            XCTAssertFalse(try titles(word, "").contains { $0.contains(" ") }, word)
        }
        let saved = try XCTUnwrap(EnglishToken(before: "helloworld", after: ""))
        XCTAssertFalse(Completions.englishSuggestions(saved, apple: [], guesses: ["hello world"],
            learned: ["helloworld"], allCaps: false).contains { $0.title == "hello world" })
        XCTAssertFalse(try titles("already", "").contains("al ready"))
        for (left, right) in [("me@thank", "you"), ("www.thankyou", ""), ("see_", "you"),
                              ("https://a/", "thankyou"), ("thankyou2", "")] {
            XCTAssertNil(EnglishToken(before: left, after: right))
        }
        XCTAssertEqual(Completions.selectedBurmese("ကျော", learned: []).first?.title, "ကျောင်း")
        XCTAssertTrue(Completions.selectedBurmese("သူ ကျော", learned: []).isEmpty)
    }

    func testCorrectionsWhileTypingKeepPrefixesAndOnlyEditOnTap() throws {
        func suggestions(_ prefix: String, apple: [String] = [], guesses: [String] = [],
                         learned: [String] = []) throws -> [Completion] {
            let token = try XCTUnwrap(EnglishToken(before: prefix, after: ""))
            return Completions.englishSuggestions(token, apple: apple, guesses: guesses, learned: learned, allCaps: false)
        }
        let contraction = try XCTUnwrap(suggestions("I").first { $0.title == "I'll" })
        XCTAssertEqual(contraction.action, .append)
        XCTAssertEqual(contraction.suffix, "'ll")
        let correction = try XCTUnwrap(suggestions("Teh").first)
        XCTAssertEqual(correction.title, "The")
        XCTAssertEqual(correction.action, .replace(try XCTUnwrap(EnglishToken(before: "Teh", after: ""))))
        XCTAssertEqual(try suggestions("helo", guesses: ["he lo", "hello"]).first?.title, "hello")
        XCTAssertEqual(try suggestions("freind", guesses: ["fried", "friend"]).first?.title, "friend")
        let partial = try suggestions("hel", apple: ["hello", "help", "helmet"], guesses: ["hell", "he'll"])
        XCTAssertEqual(partial.map(\.title), ["hello", "he'll", "hel"])
        XCTAssertEqual(partial.last?.action, .keep)
        XCTAssertEqual(try suggestions("wondr", guesses: ["wonder"]).first?.title, "wonder")
        XCTAssertEqual(try suggestions("squirre", guesses: ["squirrel"]).first?.action, .append)
        XCTAssertEqual(try suggestions("teh", learned: ["Teh"]).first?.title, "the")
        XCTAssertFalse(try suggestions("Teh", learned: ["Teh"]).contains { $0.title == "The" })
    }

    func testEnglishTyposBeforeTheEndOfAPrefix() throws {
        var history = LearnedWords()
        func options(_ text: String, apple: [String] = []) throws -> [Completion] {
            let token = try XCTUnwrap(EnglishToken(before: text, after: ""))
            let ranking = history.ranking(for: .english, previous: token.previousWord(in: text),
                                          prefix: token.word, fuzzy: EnglishPrefix(token.word))
            return Completions.englishSuggestions(token, apple: apple, guesses: [], learned: ranking.words,
                allCaps: false, personalCase: ranking.personalCase,
                context: NextWordContext.continuations(before: text, token: token), associations: ranking.associations)
        }
        for (input, target) in [("mir", "morning"), ("mirn", "morning"), ("mirni", "morning"),
                                ("Jeyb", "Keyboard"), ("kyeb", "keyboard"), ("keeyb", "keyboard"),
                                ("kybo", "keyboard"), ("KRYBOAT", "KEYBOARD"), ("hwl", "hello"),
                                ("how are yiu", "you"), ("see you tin", "tonight")] {
            let choices = try options(input)
            XCTAssertTrue(choices.contains { $0.title == target && $0.action != .append }, "\(input): \(choices)")
            XCTAssertEqual(choices.last?.action, .keep)
        }
        let exact = ["mirror", "mirrors", "miracle"]
        XCTAssertEqual(try options("mir", apple: exact).map(\.title), exact)
        XCTAssertEqual(try options("good mir", apple: exact).map(\.title), ["morning", "mirror", "mir"])
        XCTAssertEqual(try options("good\nmir", apple: exact).map(\.title), exact)
        XCTAssertEqual(try options("keyb").first?.action, .append)
        XCTAssertFalse(try options("keyb").contains { $0.title == "key" })
        XCTAssertFalse(try options("mi").contains { $0.title == "morning" })
        XCTAssertFalse(try options("weather").contains { $0.title == "whether" })
        history.record("MORNING", language: .english)
        XCTAssertEqual(try options("mirn").first?.title, "morning")
        history.record("Miranda", language: .english, previous: "call", intentionalCase: true)
        let personal = try options("call mur")
        XCTAssertEqual(personal.first?.title, "Miranda")
        XCTAssertEqual(personal.first?.learned, true)
        history.forget("Miranda", language: .english)
        XCTAssertFalse(try options("call mur").contains { $0.title == "Miranda" })
    }

    func testMissingApostrophesAndAmbiguousWordsWithoutSystemGuesses() throws {
        func results(_ text: String, apple: [String] = []) throws -> [Completion] {
            let token = try XCTUnwrap(EnglishToken(before: text, after: ""))
            return Completions.englishSuggestions(token, apple: apple, guesses: [], learned: [], allCaps: false)
        }
        for (literal, intended) in [("Im", "I'm"), ("im", "I'm"), ("Ive", "I've"), ("Youre", "You're"),
                                    ("dont", "don't"), ("theyre", "they're"), ("shouldve", "should've")] {
            XCTAssertEqual(try results(literal).first?.title, intended)
        }
        for (literal, intended) in [("well", "we'll"), ("were", "we're"), ("its", "it's"), ("ill", "I'll")] {
            let choices = try results(literal)
            XCTAssertTrue(choices.dropFirst().contains { $0.title == intended })
            XCTAssertNotEqual(choices.first?.title, intended)
        }
        let alternatives = try results("well", apple: ["wellness", "wellbeing", "wellies"])
        XCTAssertEqual(alternatives.map(\.title), ["wellness", "we'll", "well"])
        let keep = try XCTUnwrap(results("well").first)
        XCTAssertEqual(keep.action, .keep)
        let caret = HostContext(document: UUID(), before: "I'm well", after: "", selection: nil)
        XCTAssertTrue(keep.confirmed(from: caret, to: caret))
        let other = HostContext(document: UUID(), before: "I'm well", after: "", selection: nil)
        XCTAssertFalse(keep.confirmed(from: caret, to: other))
    }

    func testTokenInspectionBoundsAndClosingQuotes() throws {
        XCTAssertNil(EnglishToken(before: String(repeating: "-", count: 97) + "Im", after: ""))
        XCTAssertNil(EnglishToken(before: String(repeating: "a.", count: 10_000) + "Im", after: ""))
        XCTAssertNil(EnglishToken(before: "Im", after: String(repeating: "b", count: 10_000)))
        XCTAssertNil(EnglishToken(before: "say ‘Im’", after: ""))
        XCTAssertNil(EnglishToken(before: "say 'Im'", after: ""))
        XCTAssertEqual(EnglishToken(before: "say ‘Im", after: "’")?.word, "Im")
        XCTAssertEqual(EnglishToken(before: "say don’", after: "")?.word, "don’")
    }

    func testPersonalRankingUsesConfirmedRepetitionAndPrecedingWord() throws {
        let time = Date()
        var history = LearnedWords()
        func type(_ word: String, _ previous: String) {
            history.record(word, language: .english, previous: previous, typed: true, intentionalCase: true, at: time)
        }
        type("Yangon", "visit")
        type("Yangon", "visit")
        XCTAssertFalse(history.ranked(for: .english, at: time).contains("Yangon"))
        type("Yangon", "visit")
        for _ in 0..<5 { type("yank", "please") }
        let token = try XCTUnwrap(EnglishToken(before: "visit yan", after: ""))
        XCTAssertEqual(token.previousWord(in: "they visit yan"), "visit")
        XCTAssertNil(token.previousWord(in: "visit. yan"))
        XCTAssertNil(token.previousWord(in: "visit\n yan"))
        func titles(_ previous: String?) -> [Completion] {
            let ranked = history.ranking(for: .english, previous: previous, at: time)
            return Completions.englishSuggestions(token, apple: [], guesses: [], learned: ranked.words,
                                                  allCaps: false, personalCase: ranked.personalCase)
        }
        XCTAssertEqual(titles(nil).first?.title, "yank")
        XCTAssertEqual(titles("VISIT").first, Completion(title: "Yangon", suffix: "", learned: true, action: .replace(token)))
        history.forget("visit", language: .english)
        XCTAssertEqual(titles("visit").first?.title, "yank")
        history.forget("Yangon", language: .english)
        XCTAssertFalse(titles(nil).contains { $0.title == "Yangon" })
        type("morning", "good")
        XCTAssertFalse(history.ranked(for: .english, at: time).contains("morning"))
        type("morning", "good")
        XCTAssertTrue(history.ranked(for: .english, at: time).contains("morning"))
        for _ in 0..<5 { type("teh", "saw") }
        XCTAssertFalse(history.ranked(for: .english, at: time).contains("teh"))
        for _ in 0..<3 { type("Teh", "hello") }
        XCTAssertTrue(history.ranked(for: .english, at: time).contains("Teh"))
        history.record("more", language: .english, at: time)
        XCTAssertLessThan(try XCTUnwrap(history.ranked(for: .english, at: time).firstIndex(of: "more")),
                          try XCTUnwrap(history.ranked(for: .english, at: time).firstIndex(of: "morning")))
    }

    func testLearningTracksOwnedKeysBoundariesAndUndo() {
        let doc = UUID()
        func context(_ text: String) -> HostContext { HostContext(document: doc, before: text, after: "", selection: nil) }
        var tracker = TypingHistory()
        var buffer = "pasted "
        var entries = [TypingHistory.Entry]()
        func type(_ keys: String) {
            for key in keys {
                let before = context(buffer)
                buffer.append(key)
                if let entry = tracker.inserted(String(key), from: before, to: context(buffer)) { entries.append(entry) }
            }
        }
        type("good mornx ")
        XCTAssertEqual(entries.map(\.word), ["good"])
        XCTAssertNil(entries.first?.previous)
        for _ in 0..<2 {
            let before = context(buffer)
            buffer.removeLast()
            tracker.deleted(from: before, to: context(buffer))
        }
        type("ing ")
        let morning = tracker.settled(at: context(buffer))
        XCTAssertEqual(morning?.word, "morning")
        XCTAssertEqual(morning?.previous, "good")
        XCTAssertNil(tracker.settled(at: context(buffer)))
        type("again. next ")
        XCTAssertEqual(entries.map(\.word), ["good", "again"])
        XCTAssertEqual(entries.last?.previous, "morning")
        XCTAssertNil(tracker.finish()?.previous)
        entries = []
        type("host.example user@example.com https://site.org/path ")
        XCTAssertTrue(entries.isEmpty)
        XCTAssertNil(tracker.finish())
        type("partial")
        buffer = "changed"
        type("x ")
        XCTAssertNil(tracker.finish())
        XCTAssertNil(tracker.inserted("t", from: context(buffer), to: context(buffer)))

        buffer = "မြန်မာ A"
        XCTAssertNil(tracker.inserted(" A", from: context("မြန်မာ"), to: context(buffer), automaticInitial: true))
        type("pp ")
        let mixed = tracker.settled(at: context(buffer))
        XCTAssertEqual(mixed?.word, "App")
        XCTAssertEqual(mixed?.intentionalCase, false)
        XCTAssertNil(mixed?.previous)
    }

    func testDamagedTypedCountCannotOverflowWhenTheWordIsUsedAgain() throws {
        let date = Date()
        let item: [String: Any] = ["word": "sample", "language": Language.english.rawValue,
                                   "weight": 1, "lastPicked": date.timeIntervalSinceReferenceDate,
                                   "typedCount": Int.max, "picked": true]
        let data = try JSONSerialization.data(withJSONObject: ["choices": [item]])
        var words = try JSONDecoder().decode(LearnedWords.self, from: data)
        words.record("sample", language: .english, typed: true, at: date)
        let saved = try JSONEncoder().encode(words)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: [[String: Any]]])
        XCTAssertEqual(object["choices"]?.first?["typedCount"] as? Int, 255)
        XCTAssertEqual(words.ranked(for: .english, at: date), ["sample"])
    }

    func testUnreadableLegacyHistorySurvivesNewTypingUntilExplicitClear() async throws {
        let name = "mboard.review." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".json")
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: file)
        }
        let key = "learnedCompletions.v1"
        let damaged = Data("{".utf8)
        defaults.set(damaged, forKey: key)
        let store = LearnedWordStore(defaults: defaults, file: file)
        store.record("later", language: .english)
        _ = await store.ranked(for: .english)
        XCTAssertEqual(defaults.data(forKey: key), damaged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        store.clear()
        let empty = await store.ranked(for: .english)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertNil(defaults.data(forKey: key))
    }

    func testReadsLegacyHistoryAndPersistsTypedPairCounts() async throws {
        let suite = "com.eimg.mboard.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        let legacy = ["choices": [["word": "older", "language": Language.english.rawValue,
                                    "weight": 1, "lastPicked": Date().timeIntervalSinceReferenceDate]]]
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "learnedCompletions.v1")
        let store = LearnedWordStore(defaults: defaults, file: file)
        for _ in 0..<3 { store.record("Yonder", language: .english, previous: "over", typed: true, intentionalCase: true) }
        let general = await store.ranked(for: .english)
        XCTAssertEqual(general, ["older", "Yonder"])
        let reopened = LearnedWordStore(defaults: defaults, file: file)
        let contextual = await reopened.ranking(for: .english, previous: "over")
        XCTAssertEqual(contextual.words, ["Yonder", "older"])
        XCTAssertEqual(contextual.personalCase["yonder"], "Yonder")
        reopened.clear()
        let cleared = await reopened.ranking(for: .english, previous: "over")
        XCTAssertTrue(cleared.words.isEmpty)
        XCTAssertNil(defaults.data(forKey: "learnedCompletions.v1"))
    }

    func testJoinedPhraseAppearsWhileTypingTheSecondWord() throws {
        func candidates(_ left: String, _ right: String = "", allCaps: Bool = false) throws -> [String] {
            let token = try XCTUnwrap(EnglishToken(before: left, after: right))
            let ranked = Completions.englishSuggestions(token, apple: ["thankyou"], guesses: ["thank you"],
                                                        learned: ["thankyou"], allCaps: allCaps)
            if let immediate = Completions.joinedPhrase(for: token, allCaps: allCaps) {
                XCTAssertEqual(ranked.first, immediate)
                XCTAssertEqual(ranked.filter { $0.title == immediate.title }.count, 1)
            }
            return ranked.map(\.title)
        }
        for prefix in ["thanky", "thankyo", "thankyou"] {
            XCTAssertEqual(try candidates("say " + prefix).first, "thank you")
        }
        XCTAssertEqual(try candidates("Thankyo").first, "Thank you")
        XCTAssertEqual(try candidates("THANKY").first, "THANK YOU")
        XCTAssertEqual(try candidates("thankyo", allCaps: true).first, "THANK YOU")
        XCTAssertEqual(try candidates("seey").first, "see you")
        XCTAssertEqual(try candidates("seeya").first, "see ya")
        for (left, right) in [("thank", ""), ("thanks", ""), ("thankyo", "x"), ("thank", "yo")] {
            XCTAssertFalse(try candidates(left, right).contains("thank you"))
        }
    }

    func testDeferredSpaceBelongsToTheAcceptedCaret() {
        let doc = UUID()
        func at(_ left: String, _ right: String = "") -> HostContext {
            HostContext(document: doc, before: left, after: right, selection: nil)
        }
        var pending = DeferredEnglishSpace()
        let end = at("say hello")
        for key in ["w", ",", " ", "’", "က", "🥰", "\n"] {
            pending.remember(end, accepted: "hello")
            XCTAssertEqual(pending.consume(before: key, at: end), key == "w")
            XCTAssertFalse(pending.consume(before: "x", at: end))
        }
        pending.remember(end, accepted: "hello")
        pending.observe(at("say hel", "lo"))
        XCTAssertFalse(pending.consume(before: "w", at: end))
        pending.remember(at("hello", ","), accepted: "hello")
        XCTAssertFalse(pending.applies(at: at("hello", ",")))
    }

    func testAcceptedReplacementWithTrailingWhitespaceDoesNotAddAnotherSpace() {
        for expansion in ["On my way ", "Regards\n", "Name\t", "Hello\u{00A0}", "မင်္ဂလာပါ\n"] {
            let context = HostContext(document: UUID(), before: "PRE " + expansion, after: "", selection: nil)
            var pending = DeferredEnglishSpace()
            pending.remember(context, accepted: expansion)
            XCTAssertFalse(pending.applies(at: context), expansion.debugDescription)
            XCTAssertFalse(pending.consume(before: "x", at: context), expansion.debugDescription)
        }
    }

    func testStandalonePronounAtWordBoundaries() {
        func qualifies(_ left: String, _ input: String, right: String = "", selection: String? = nil) -> Bool {
            let context = HostContext(document: UUID(), before: left, after: right, selection: selection)
            return EnglishToken.standalonePronoun(at: context, before: input) != nil
        }
        for boundary in [" ", "\n", ",", ".", "’", "!"] { XCTAssertTrue(qualifies("say i", boundary)) }
        for key in ["t", "1", "_", "@"] { XCTAssertFalse(qualifies("say i", key)) }
        for prefix in ["ski", "user@i", "host.i", "key_i"] { XCTAssertFalse(qualifies(prefix, " ")) }
        XCTAssertFalse(qualifies("i", " ", right: "ce"))
        XCTAssertFalse(qualifies("i", " ", selection: "words"))
    }

    func testBurmeseSuggestionsRespectTextOnBothSidesOfCaret() {
        func titles(after right: String) -> [String] {
            Completions.matches(before: "သူကျော", after: right, language: .burmese).map(\.title)
        }
        XCTAssertTrue(titles(after: "င်း").isEmpty)
        XCTAssertTrue(titles(after: "င်းတက်").isEmpty)
        XCTAssertFalse(titles(after: "သား").contains("ကျောင်းသား"))
        XCTAssertTrue(titles(after: "်း").isEmpty)
        for right in ["", " ", "တက်", "ငယ်", "သား"] {
            XCTAssertTrue(titles(after: right).contains("ကျောင်း"), right)
        }
    }

    func testEnglishCaretBoundariesAndLearnedCase() {
        for right in ["llo", "'t", "’ll", "é"] { XCTAssertEqual(EnglishToken(before: "he", after: right)?.right, right) }
        for right in ["", " ", ".", "ကျောင်း"] { XCTAssertEqual(EnglishToken(before: "he", after: right)?.right, "") }
        for (prefix, expected) in [("he", "hello"), ("He", "Hello"), ("HE", "HELLO")] {
            XCTAssertEqual(Completions.matches(before: prefix, language: .english, learned: ["HELLO"]).first?.title, expected)
        }
        XCTAssertEqual(Completions.matches(before: "iP", language: .english, apple: ["iPhone"],
                                           learned: ["IPHONE"]).first?.title, "iPhone")
        XCTAssertEqual(Completions.matches(before: "H", language: .english, learned: ["hello"], allCaps: true).first?.title, "HELLO")
    }

    func testMappedBurmeseDictionaryMatchesSortedLines() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Core/Resources/BurmeseWords.txt")
        let words = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        let list = BurmeseWordList.shared
        for index in stride(from: 0, to: words.count, by: 137) {
            let word = words[index]
            XCTAssertTrue(list.contains(word), word)
            XCTAssertEqual(list.matches(word), Array(words[index...].prefix(4).prefix { $0.utf8.starts(with: word.utf8) }))
        }
        XCTAssertTrue(list.contains(try XCTUnwrap(words.last)))
        XCTAssertFalse(list.contains("a"))
        XCTAssertTrue(list.matches("🪷").isEmpty)
    }

    func testBundledICUAndConversationalBurmese() {
        XCTAssertTrue(Completions.matches(before: "ကမ္ဘာစ", language: .burmese)
            .contains(Completion(title: "ကမ္ဘာစစ်", suffix: "စ်")))
        let la = Completions.matches(before: "လား", language: .burmese).map(\.title)
        XCTAssertTrue(Set(la).isDisjoint(with: ["လားပုပ်", "လားခြင်းလောင်း", "လားပုပ်ထား"]))
        XCTAssertTrue(Completions.matches(before: "လားရှ", language: .burmese).contains { $0.title == "လားရှိုး" })
        XCTAssertTrue(Completions.matches(before: "ကီလိုဂရ", language: .burmese).contains(Completion(title: "ကီလိုဂရမ်", suffix: "မ်")))
        let phrases = Completions.matches(before: "အဆင်ပြေ", language: .burmese)
        XCTAssertTrue(phrases.contains(Completion(title: "အဆင်ပြေလား", suffix: "လား")))
        XCTAssertTrue(phrases.contains(Completion(title: "အဆင်ပြေပါတယ်", suffix: "ပါတယ်")))
        let taAng = Completions.matches(before: "ႎေ", language: .burmese, learned: ["ႎေႏ"])
        XCTAssertEqual(taAng.first, Completion(title: "ႎေႏ", suffix: "ႏ", learned: true))
        let ranked = ["ကျောင်းသား", "ကျောင်းသူ"]
        let large = Array(repeating: "မနက်ဖြန်", count: 128) + ranked
        for after in ["", "င်း", "သား"] {
            XCTAssertEqual(Completions.matches(before: "သူပြန်ကျော", after: after, language: .burmese, learned: large),
                           Completions.matches(before: "သူပြန်ကျော", after: after, language: .burmese, learned: ranked))
        }
        let learned = Completions.matches(before: "သူကျော", language: .burmese, learned: ["ကျောင်းသား"])
        XCTAssertEqual(learned.first, Completion(title: "ကျောင်းသား", suffix: "င်းသား", learned: true))
        XCTAssertEqual("သူကျော" + (learned.first?.suffix ?? ""), "သူကျောင်းသား")
        XCTAssertEqual(Set(learned.map(\.title)).count, learned.count)
        XCTAssertLessThanOrEqual(learned.count, 3)
    }

    func testStorePersistsOnlyPicksAndForgetsInOrder() async throws {
        let suite = "com.eimg.mboard.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        let store = LearnedWordStore(defaults: defaults, file: file)
        store.recordAddress("test@example.org")
        store.record("he’ll", language: .english)
        store.record("ကျောင်းသား", language: .burmese)
        let ranked = await store.ranked(for: .english)
        XCTAssertEqual(ranked, ["he’ll"])
        let reopened = LearnedWordStore(defaults: defaults, file: file)
        let addresses = await reopened.snapshot().addresses
        XCTAssertEqual(addresses?.ranked, ["test@example.org"])
        let persisted = await reopened.ranked(for: .burmese)
        XCTAssertEqual(persisted, ["ကျောင်းသား"])
        reopened.forget("HE'LL", language: .english)
        let forgotten = await store.ranked(for: .english)
        XCTAssertTrue(forgotten.isEmpty)
        let retained = await reopened.ranked(for: .burmese)
        XCTAssertEqual(retained, ["ကျောင်းသား"])
        reopened.clear()
        let afterClear = await store.snapshot()
        XCTAssertNil(afterClear.addresses)
        let cleared = await store.ranked(for: .burmese)
        XCTAssertTrue(cleared.isEmpty)
        let fresh = await LearnedWordStore(defaults: defaults, file: file).ranked(for: .english)
        XCTAssertTrue(fresh.isEmpty)
    }

    func testLearnedWordRemovalReportsStorageFailuresAndCanRetry() async throws {
        let name = "mboard.review." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let folder = root.appendingPathComponent("history")
        let held = root.appendingPathComponent("held")
        let file = folder.appendingPathComponent("words.json")
        let store = LearnedWordStore(defaults: defaults, file: file)
        store.record("first", language: .english)
        store.record("second", language: .english)
        let original = await store.ranked(for: .english)
        XCTAssertEqual(Set(original), ["first", "second"])

        // The history folder is temporarily unavailable. Both edits must report failure.
        try FileManager.default.moveItem(at: folder, to: held)
        try Data().write(to: folder)
        let refused = expectation(description: "failed removals")
        refused.expectedFulfillmentCount = 2
        store.forget("first", language: .english) { saved in
            XCTAssertFalse(saved)
            refused.fulfill()
        }
        store.clear { saved in
            XCTAssertFalse(saved)
            refused.fulfill()
        }
        await fulfillment(of: [refused], timeout: 5)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: held, to: folder)
        let restored = await store.ranked(for: .english)
        XCTAssertEqual(Set(restored), ["first", "second"])

        let saved = expectation(description: "successful retries")
        saved.expectedFulfillmentCount = 2
        store.forget("first", language: .english) { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        let remaining = await store.ranked(for: .english)
        XCTAssertEqual(remaining, ["second"])
        store.clear { success in
            XCTAssertTrue(success)
            saved.fulfill()
        }
        await fulfillment(of: [saved], timeout: 5)
        let reopened = LearnedWordStore(defaults: defaults, file: file)
        let empty = await reopened.ranked(for: .english)
        XCTAssertTrue(empty.isEmpty)
    }

    func testClearSurvivesWriteFromPreviouslyLoadedInstance() async throws {
        let name = "mboard.review." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".json")
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: file)
        }
        let first = LearnedWordStore(defaults: defaults, file: file)
        first.record("sample", language: .english)
        _ = await first.ranked(for: .english)
        let other = LearnedWordStore(defaults: defaults, file: file)
        _ = await other.ranked(for: .english)
        first.clear()
        _ = await first.ranked(for: .english)
        other.record("later", language: .english)
        _ = await other.ranked(for: .english)
        let fresh = LearnedWordStore(defaults: defaults, file: file)
        let saved = await fresh.ranked(for: .english)
        XCTAssertEqual(saved, ["later"])
    }
}
