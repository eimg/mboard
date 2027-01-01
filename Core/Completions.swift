import Foundation

struct Completion: Equatable {
    let title: String
    let suffix: String
    var learned = false
    enum Action: Equatable {
        case append, emoji, nextWord, replace(EnglishToken), selection, keep
        case textReplacement(TextReplacementMatch), keepShortcut(String)
        case equation, arithmeticResult(TextReplacementMatch)
    }
    var action = Action.append

    var keepsSpelling: Bool {
        switch action {
        case .keep, .keepShortcut: return true
        default: return false
        }
    }

    var isTextReplacement: Bool {
        if case .textReplacement = action { return true }
        return false
    }

    var isArithmetic: Bool {
        switch action {
        case .equation, .arithmeticResult: return true
        default: return false
        }
    }

    var teachesSpelling: Bool {
        action == .keep && title.last.map(EnglishToken.isLetter) == true
    }

    @MainActor func appendSuffix(at original: HostContext, in host: BurmeseEditHost) -> Bool {
        // Finishing marked text may expose a selection or move the caret.
        guard action == .append || action == .equation || action == .emoji,
              host.context.matchesCaret(in: original, before: original.before ?? "", after: original.after ?? "") else {
            return false
        }
        host.insert(suffix)
        return true
    }

    func confirmed(from original: HostContext, to result: HostContext) -> Bool {
        guard let visible = result.before, !visible.isEmpty, result != original || keepsSpelling else { return false }
        let before = original.before ?? "", after = original.after ?? ""
        switch action {
        case .keepShortcut(let input):
            return result == original && original.document != nil && original.selection?.isEmpty != false
                && before.hasSuffix(input)
        case .textReplacement(let match), .arithmeticResult(let match):
            return match.confirmed(from: original, to: result)
        case .keep:
            guard result == original, original.document != nil, original.selection?.isEmpty != false,
                  let token = EnglishToken(before: before, after: after) else { return false }
            return token.word == title
        case .append, .emoji, .nextWord, .equation:
            return result.matchesCaret(in: original, before: before + suffix, after: after)
        case .selection:
            return result.matchesCaret(in: original, before: before + title, after: after)
        case .replace(let token):
            return result.matchesCaret(in: original, before: before.dropLast(token.left.count) + title,
                                       after: String(after.dropFirst(token.right.count)))
        }
    }
}

extension HostContext {
    // A host may expose a sliding window on either side of the caret.
    func matchesCaret(in original: HostContext, before expectedLeft: String, after expectedRight: String) -> Bool {
        guard original.document != nil, document == original.document, selection?.isEmpty != false else { return false }
        let left = (before ?? "").utf8, right = (after ?? "").utf8
        let leftCount = min(left.count, expectedLeft.utf8.count)
        let rightCount = min(right.count, expectedRight.utf8.count)
        return left.isEmpty == expectedLeft.isEmpty && right.isEmpty == expectedRight.isEmpty
            && left.suffix(leftCount).elementsEqual(expectedLeft.utf8.suffix(leftCount))
            && right.prefix(rightCount).elementsEqual(expectedRight.utf8.prefix(rightCount))
    }
}

/// A decision about one verified insertion point. It is never persisted as a spelling preference.
struct EnglishCaseChoice {
    enum Action: Equatable {
        case keepSpelling, afterKeptSpelling, retryLowercase, automaticInitial, undoCapitalization(original: String)
    }
    let action: Action
    let caret: HostContext

    func action(at context: HostContext) -> Action? {
        guard caret.document != nil, caret == context, context.selection?.isEmpty != false else { return nil }
        return action
    }

    @MainActor func afterBackspace(from before: HostContext, in host: BurmeseEditHost) -> Self? {
        let after = host.context
        guard let action = action(at: before), after != before, let left = before.before, !left.isEmpty,
              after.matchesCaret(in: before, before: String(left.dropLast()), after: before.after ?? "")
        else { return nil }
        switch action {
        case .afterKeptSpelling:
            return Self(action: .keepSpelling, caret: after)
        case .automaticInitial:
            return Self(action: .retryLowercase, caret: after)
        case .undoCapitalization(let original):
            guard let token = EnglishToken(before: after.before ?? "", after: after.after ?? ""),
                  token.left == original.uppercased(), token.right.isEmpty,
                  token.replace(with: original, at: after, in: host) else { return nil }
            return Self(action: .keepSpelling, caret: host.context)
        default: return nil
        }
    }
}

/// Both segments contain only English letters and internal apostrophes. Keeping the
/// split at the original caret lets a tap edit just the word the user inspected.
struct EnglishToken: Equatable {
    let left: String
    let right: String
    var word: String { left + right }

    static func isLetter(_ c: Character) -> Bool {
        c.isLetter && c.unicodeScalars.first?.properties.name?.hasPrefix("LATIN ") == true
    }

    static func part(_ c: Character) -> Bool { isLetter(c) || c == "'" || c == "’" }

    static func standalonePronoun(at context: HostContext, before input: String) -> Self? {
        guard let left = context.before, left.last == "i", context.document != nil,
              context.selection?.isEmpty != false, let next = input.first,
              next.isWhitespace || ".,!?;:’')]}”\"—…၊။".contains(next),
              let token = Self(before: left, after: context.after ?? ""), token.left == "i",
              token.right.isEmpty else { return nil }
        return token
    }

    func previousWord(in before: String) -> String? {
        let prefix = before.dropLast(left.count)
        guard prefix.last == " " else { return nil }
        let window = prefix.reversed().prefix(97)
        let spaces = window.prefix { $0 == " " }.count
        let previous = window.dropFirst(spaces).prefix(while: { !$0.isWhitespace })
        guard spaces + previous.count < 97 else { return nil }
        let word = String(previous.reversed())
        guard let token = EnglishToken(before: word, after: ""), token.word == word else { return nil }
        return word
    }

    init?(before: String, after: String) {
        // Reject an unbroken run beyond our inspection window. Truncating and
        // matching its tail could treat part of an address as a standalone word.
        let leftRun = before.reversed().prefix(97).prefix { !$0.isWhitespace }
        let rightRun = after.prefix(97).prefix { !$0.isWhitespace }
        guard leftRun.count < 97, rightRun.count < 97 else { return nil }
        let nearby = String(leftRun.reversed()) + rightRun
        guard !nearby.contains(where: { "@#/_".contains($0) || $0.isNumber }),
              !nearby.contains("://"),
              !zip(nearby, nearby.dropFirst()).contains(where: { $0 == "." && Self.isLetter($1) })
        else { return nil }
        var leading = String(before.reversed().prefix(while: Self.part).reversed())
        var trailing = String(after.prefix(while: Self.part))
        // Opening and closing quotes belong to the surrounding sentence.
        if trailing.isEmpty, let last = leading.last, last == "'" || last == "’",
           leftRun.contains("‘") || leading.first == "'" { return nil }
        while let first = leading.first, !Self.isLetter(first) { leading.removeFirst() }
        while let last = trailing.last, !Self.isLetter(last) { trailing.removeLast() }
        guard let first = (leading + trailing).first, Self.isLetter(first),
              leading.count + trailing.count <= 48 else { return nil }
        left = leading
        right = trailing
    }

    /// Keep matching characters on both sides, including the suffix to the right
    /// of the caret. Move only through the validated word and never delete a neighbor.
    @MainActor
    func replace(with target: String, at original: HostContext, in host: BurmeseEditHost) -> Bool {
        guard original.document != nil, original.selection?.isEmpty != false,
              host.context == original,
              EnglishToken(before: original.before ?? "", after: original.after ?? "") == self
        else { return false }
        let shared = zip(word, target).prefix { $0 == $1 }.count
        let old = word.dropFirst(shared), new = target.dropFirst(shared)
        let tail = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        let untouched = String(old.suffix(tail))
        let removed = String(old.dropLast(tail))
        let inserted = String(new.dropLast(tail))
        let prefix = String((original.before ?? "").dropLast(left.count)) + word.prefix(shared)
        let remaining = untouched + (original.after ?? "").dropFirst(right.count)
        let move = right.utf16.count - untouched.utf16.count
        if move != 0 { host.moveCaret(byUTF16: move) }
        let start = host.context
        guard start.matchesCaret(in: original, before: prefix + removed, after: remaining),
              (start.before ?? "").hasSuffix(removed) else { return false }

        // A filtering field can reject a suggestion. Insert first so a rejection
        // leaves the original text intact, even if the preceding letters repeat.
        if !inserted.isEmpty {
            host.insert(inserted)
            let staged = host.context
            if staged == start {
                if move != 0 { host.moveCaret(byUTF16: -move) }
                return false
            }
            guard staged.matchesCaret(in: original, before: prefix + removed + inserted, after: remaining)
            else { return false }
            if !removed.isEmpty { host.moveCaret(byUTF16: -inserted.utf16.count) }
        }

        let advance = untouched.utf16.count + (removed.isEmpty ? 0 : inserted.utf16.count)
        var oldFragment = removed[...]
        while !oldFragment.isEmpty {
            let current = host.context
            guard current.matchesCaret(in: original, before: prefix + oldFragment, after: inserted + remaining),
                  current.before?.hasSuffix(oldFragment) == true else { return false }
            host.deleteBackward()
            oldFragment.removeLast()
            if oldFragment.isEmpty, advance != 0 {
                // A bounded window can reveal more text on the left. Check
                // the known suffix and the staged text before crossing it.
                let deleted = host.context
                let known = (current.before ?? "").dropLast().utf8
                guard deleted.document == original.document, deleted.selection?.isEmpty != false,
                      HostContext.sameText(deleted.after, current.after),
                      (deleted.before ?? "").utf8.suffix(known.count).elementsEqual(known) else { return false }
            }
        }
        if advance != 0 { host.moveCaret(byUTF16: advance) }
        return host.context.matchesCaret(in: original, before: prefix + inserted + untouched,
                                         after: String((original.after ?? "").dropFirst(right.count)))
    }
}

struct DeferredEnglishSpace {
    private var anchor: HostContext?
    private var accepted = ""

    mutating func remember(_ context: HostContext, accepted title: String) {
        anchor = nil
        accepted = title
        guard context.document != nil, matchesAcceptedEnd(context) else { return }
        anchor = context
    }

    // A confirmed replacement may be longer than the host's visible text window.
    private func matchesAcceptedEnd(_ context: HostContext) -> Bool {
        guard context.selection?.isEmpty != false, (context.after ?? "").isEmpty,
              let left = context.before, !left.isEmpty, !accepted.isEmpty,
              left.last?.isWhitespace == false else { return false }
        return left.hasSuffix(accepted) || accepted.hasSuffix(left)
    }

    func applies(at context: HostContext) -> Bool {
        guard let anchor, anchor.document == context.document, matchesAcceptedEnd(context),
              let original = anchor.before, let current = context.before else { return false }
        if original == current { return true }
        return (accepted.hasSuffix(original) && current.hasSuffix(original))
            || (accepted.hasSuffix(current) && original.hasSuffix(current))
    }

    mutating func observe(_ context: HostContext) {
        guard applies(at: context) else { anchor = nil; return }
        if let original = anchor?.before, context.before?.count ?? 0 > original.count {
            anchor = context
        }
    }

    mutating func consume(before key: String, at context: HostContext) -> Bool {
        defer { anchor = nil }
        return applies(at: context) && key.count == 1 && key.first.map(EnglishToken.isLetter) == true
    }
}

/// Owns only a contiguous run of verified key insertions. A separator stages
/// the word until the next input so deleting it immediately cancels learning.
struct TypingHistory {
    struct Entry {
        let word: String
        let previous: String?
        let intentionalCase: Bool
        var earlier: String?
        var joined = false
        var language: Language {
            word.unicodeScalars.first.map(Language.isBurmeseWordScalar) == true ? .burmese : .english
        }
    }
    private var anchor: HostContext?
    private(set) var current: Entry?
    func entry(at context: HostContext) -> Entry? { anchor == context ? current : nil }
    private var picked = false
    private var separator: Character?
    var awaitsSettlement: Bool { current != nil && separator != nil && separator != "." && separator != ":" && !picked }

    mutating func completed(at context: HostContext) -> Entry? {
        guard anchor == context, !picked else { return nil }
        picked = true
        return current
    }

    mutating func settled(at context: HostContext) -> Entry? {
        guard anchor == context, awaitsSettlement else { return nil }
        picked = true // Already counted. Keep the boundary for the next word.
        return current
    }

    mutating func finish() -> Entry? {
        defer { self = Self() }
        return separator != nil && !picked ? current : nil
    }

    mutating func observe(_ context: HostContext) {
        if anchor != context { self = Self() }
    }

    mutating func accepted(_ word: String, from before: HostContext, to after: HostContext, asNextWord: Bool = false) -> String? {
        observe(before)
        let previous = asNextWord ? current?.word : current?.previous
        let earlier = asNextWord ? current?.previous : current?.earlier
        let joined = asNextWord ? before.before?.last != " " && after.before?.hasSuffix(" " + word) != true
                                : current?.joined == true
        current = Entry(word: word, previous: previous, intentionalCase: false, earlier: earlier, joined: joined)
        picked = true
        separator = nil
        anchor = after
        return previous
    }

    // Composition can reorder scalars. Only keep a run started here when the
    // visible change accounts for exactly the owned keys (plus a mark placeholder).
    mutating func composed(_ key: String, from before: HostContext, to after: HostContext) {
        observe(before)
        let starts = picked || separator != nil || current == nil
        let old = starts ? "" : current?.word ?? ""
        guard before.document != nil, before.document == after.document,
              before.selection?.isEmpty != false, before.after?.isEmpty != false,
              after.selection?.isEmpty != false, after.after?.isEmpty != false,
              let left = before.before, let result = after.before, left.hasSuffix(old),
              !starts || picked || left.isEmpty || left.last?.isWhitespace == true,
              result.utf8.starts(with: left.dropLast(old.count).utf8) else { self = Self(); return }
        let text = String(result.unicodeScalars.dropFirst(left.unicodeScalars.count - old.unicodeScalars.count))
        let expected = (old + key).unicodeScalars.filter { $0.value != 0x200C }
        guard expected.count <= 48, expected.allSatisfy(Language.isBurmeseWordScalar),
              text.unicodeScalars.filter({ $0.value != 0x200C }).sorted() == expected.sorted() else {
            self = Self()
            return
        }
        let joined = starts ? left.last != " " && picked : current?.joined == true
        current = Entry(word: text, previous: starts ? current?.word : current?.previous,
                        intentionalCase: false, earlier: starts ? current?.previous : current?.earlier, joined: joined)
        separator = nil
        picked = false
        anchor = after
    }

    mutating func deleted(from before: HostContext, to after: HostContext) {
        observe(before)
        guard let entry = current, let old = before.before, !old.isEmpty,
              after.matchesCaret(in: before, before: String(old.dropLast()), after: before.after ?? "")
        else { self = Self(); return }
        anchor = after
        if separator != nil { separator = nil; return }
        let shorter = String(entry.word.dropLast())
        current = shorter.isEmpty ? nil : Entry(word: shorter, previous: entry.previous, intentionalCase: entry.intentionalCase, earlier: entry.earlier, joined: entry.joined)
        picked = false
    }

    mutating func inserted(_ text: String, from before: HostContext, to after: HostContext,
                           automaticInitial: Bool = false) -> Entry? {
        observe(before)
        guard before != after, before.selection?.isEmpty != false,
              after.matchesCaret(in: before, before: (before.before ?? "") + text, after: before.after ?? ""),
              let key = text.last else { self = Self(); return nil }
        let startsAfterSpace = text.count == 2 && text.first == " " && EnglishToken.isLetter(key)
            && (picked || Language.english.needsWordSpace(before: String(key), at: before))
        guard text.count == 1 || startsAfterSpace else { self = Self(); return nil }
        if startsAfterSpace { separator = " " }
        let earlier = current?.previous
        let boundary = separator
        let previous = boundary == " " ? current?.word : nil
        var completed: Entry?
        if let boundary {
            // A period followed directly by a letter may be part of an address.
            if (boundary != "." && boundary != ":") || key.isWhitespace { completed = finish() }
            else { self = Self() }
        }
        anchor = after
        if EnglishToken.part(key) {
            let word = (current?.word ?? "") + String(key)
            guard let token = EnglishToken(before: after.before ?? "", after: after.after ?? ""),
                  token.right.isEmpty, token.left == word else { self = Self(); return completed }
            current = Entry(word: word, previous: current?.previous ?? previous,
                            intentionalCase: current?.intentionalCase ?? !automaticInitial,
                            earlier: current?.earlier ?? (previous == nil ? nil : earlier))
            picked = false
        } else if let entry = current, let last = entry.word.last,
                  EnglishToken.isLetter(last) || entry.language == .burmese,
                  key.isWhitespace || ".,!?;:၊။".contains(key) {
            separator = key
        } else { self = Self() }
        return completed
    }
}

enum Completions {
    // A short allowlist also works without an installed English spelling dictionary.
    static let joinedPhrases = [
        "thank you", "see you", "good morning", "how are", "are you",
        "can you", "let me", "call me", "miss you", "love you", "on my", "of course",
        "a lot", "for you", "see ya", "right now", "talk soon", "take care",
        "hello there", "hello again", "hi there", "hey there", "happy birthday",
        "good night", "good luck"
    ]
    // Index prefixes only after the user has started the second word. For
    // shared prefixes (e.g. seey), the phrase list supplies the tie-breaker.
    private static let joinedPrefixes: [String: String] = {
        var index = [String: String]()
        for phrase in joinedPhrases {
            let words = phrase.split(separator: " ")
            var prefix = String(words[0])
            for letter in words[1] {
                prefix.append(letter)
                if index[prefix] == nil || prefix.count == phrase.count - 1 {
                    index[prefix] = phrase
                }
            }
        }
        return index
    }()

    static func joinedPhrase(for token: EnglishToken, allCaps: Bool) -> Completion? {
        let source = token.word
        guard let phrase = joinedPrefixes[key(source)],
              let space = phrase.firstIndex(of: " ") else { return nil }
        let joined = phrase.replacingOccurrences(of: " ", with: "")
        guard token.right.isEmpty || source.count == joined.count else { return nil }
        let boundary = phrase.distance(from: phrase.startIndex, to: space)
        var title = String(source.prefix(boundary)) + " " + source.dropFirst(boundary)
        title += joined.dropFirst(source.count)
        if allCaps || source == source.uppercased() { title = title.uppercased() }
        return Completion(title: title, suffix: "", action: .replace(token))
    }

    static func englishSuggestions(_ token: EnglishToken, apple: [String], guesses: [String],
                                   learned: [String], allCaps: Bool, personalCase: [String: String] = [:],
                                   context: [String] = [], associations: Set<String> = []) -> [Completion] {
        let source = token.word
        var choices: [Completion] = []
        var seen = Set([key(source)])
        func offer(_ spelling: String, learned: Bool = false) {
            guard choices.count < 3, seen.insert(key(spelling)).inserted else { return }
            let title: String
            if allCaps || source == source.uppercased() { title = spelling.uppercased() }
            else if source.first?.isUppercase == true { title = spelling.prefix(1).uppercased() + spelling.dropFirst() }
            else { title = spelling }
            choices.append(Completion(title: title, suffix: "", learned: learned, action: .replace(token)))
        }
        func offerSplit(_ phrase: String) {
            guard let space = phrase.firstIndex(of: " ") else { return }
            let boundary = phrase.distance(from: phrase.startIndex, to: space)
            offer(String(source.prefix(boundary)) + " " + source.dropFirst(boundary))
        }
        if let phrase = joinedPhrase(for: token, allCaps: allCaps) {
            choices.append(phrase)
            seen.insert(key(phrase.title))
        }
        let literal = key(source)
        let learnedWord = learned.first { key($0) == literal }
        let known = learnedWord != nil
        let preferredCase = personalCase[literal]
        let sameSpelling = (preferredCase ?? learnedWord) == source
        func canOfferPersonalCase(_ spelling: String) -> Bool {
            guard !allCaps else { return false }
            if source == source.lowercased() || spelling.hasPrefix(source) { return true }
            // A sentence-initial capital can still complete a name like iPhone.
            // Keep ordinary sentence capitalization and deliberately uppercase prefixes.
            return spelling != spelling.lowercased() && (source.count == 1 || source != source.uppercased())
        }
        let contraction = contractions[literal]
        let secondaryContraction = contraction != nil && (ambiguousContractions.contains(literal) || known)
        // Prefer an established correction over a speculative dictionary split.
        if !sameSpelling, let correction = commonTypos[literal] { offer(correction) }
        if let contraction, !secondaryContraction { offer(contraction) }
        if known, let spelling = preferredCase, canOfferPersonalCase(spelling), spelling != source {
            choices.append(Completion(title: spelling, suffix: "", learned: true, action: .replace(token)))
        }
        if choices.isEmpty, !known, contraction == nil, literal.count >= 4,
           source.dropFirst().allSatisfy(\.isLowercase) || source.allSatisfy(\.isUppercase),
           !EnglishSpacing.known(literal) {
            let singlePrefix = EnglishPrefix.prefixes[literal.utf8.first!]?.contains { $0.hasPrefix(literal) } == true
                || learned.contains { key($0).hasPrefix(literal) }
            if !singlePrefix, let phrase = EnglishSpacing.split(literal, atEnd: token.right.isEmpty, context: context) {
                offer(phrase.split(separator: " ").map { $0 == "i" ? "I" : String($0) }.joined(separator: " "))
            }
            // Apple may also know a split outside our local vocabulary.
            for guess in guesses where choices.isEmpty && !singlePrefix {
                let parts = guess.components(separatedBy: " ")
                if parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isLetter) }),
                   key(parts.joined()) == literal { offerSplit(guess) }
            }
        }
        let spellings = guesses.filter { !$0.isEmpty && $0.allSatisfy(EnglishToken.part) && key($0) != literal }
        if token.right.isEmpty {
            let extensionsOfPrefix = spellings.filter { key($0).hasPrefix(literal) }
            let completions = matches(before: source, language: .english, apple: context + apple + extensionsOfPrefix,
                                      learned: learned, allCaps: allCaps).map {
                candidate -> Completion in
                guard candidate.learned, let spelling = personalCase[key(candidate.title)], canOfferPersonalCase(spelling),
                      spelling != candidate.title else { return candidate }
                return Completion(title: spelling, suffix: "", learned: true, action: .replace(token))
            }
            let contractionKey = contraction.map(key)
            let alternatives = known ? [] : spellings.filter { !key($0).hasPrefix(literal) && key($0) != contractionKey }
            if let swap = alternatives.first(where: { isAdjacentSwap(literal, key($0)) }) { offer(swap) }
            if choices.isEmpty, !known, contraction == nil, let search = EnglishPrefix(source) {
                let fuzzy = search.corrections(exactCount: completions.count, context: context,
                                               learned: learned, associations: associations)
                if let best = fuzzy.first {
                    // Context can promote a correction above an unrelated exact prefix.
                    if let first = completions.first, first.learned || !best.contextual ||
                        context.contains(key(first.title)) {
                        choices.append(first)
                        seen.insert(key(first.title))
                    }
                    for match in fuzzy.prefix(completions.isEmpty ? 2 : 1) {
                        // Only deliberate casing should carry over from learned words.
                        let lower = key(match.word)
                        offer(personalCase[lower] ?? lower, learned: match.learned)
                    }
                }
            }
            let slots = alternatives.isEmpty && !secondaryContraction ? 3 : 2
            for candidate in completions where choices.count < slots && seen.insert(key(candidate.title)).inserted {
                choices.append(candidate)
            }
            if let contraction, secondaryContraction {
                if choices.isEmpty {
                    choices.append(Completion(title: source, suffix: "", learned: known, action: .keep))
                }
                offer(contraction)
            }
            for guess in alternatives { offer(guess) }
            for candidate in completions where choices.count < 3 && seen.insert(key(candidate.title)).inserted {
                choices.append(candidate)
            }
        } else {
            if let contraction, secondaryContraction { offer(contraction) }
            if !known { for guess in spellings { offer(guess) } }
        }
        // Keep the literal available beside a correction, even when all three slots are contested.
        if source == "i" && !choices.contains(where: { $0.title == "I" }) {
            choices.insert(Completion(title: "I", suffix: "", action: .replace(token)), at: 0)
        }
        let correction = choices.first { candidate in
            if case .replace = candidate.action { return true }
            return false
        }
        if choices.isEmpty, token.right.isEmpty, source.last.map(EnglishToken.isLetter) == true {
            choices.append(Completion(title: source, suffix: "", learned: known, action: .keep))
        } else if let correction,
           !choices.contains(where: { $0.action == .keep }) {
            let first = choices[0]
            let second = first == correction ? choices.dropFirst().first : correction
            choices = [first, second].compactMap { $0 }
            choices.append(Completion(title: source, suffix: "", learned: known, action: .keep))
        }
        return choices
    }

    private static let commonTypos = ["teh": "the", "helo": "hello", "thier": "their",
                                      "recieve": "receive", "adn": "and", "becuase": "because"]

    // Removing one apostrophe gives an exact lookup, even if UIKit considers
    // the typed form valid or the installed spelling dictionary is unavailable.
    private static let contractions = Dictionary(uniqueKeysWithValues: """
        I'm I've I'll I'd you're you've you'll you'd we're we've we'll we'd they're they've they'll they'd
        he's he'll he'd she's she'll she'd it's it'll it'd that's that'll that'd there's there'll there'd
        what's who's how's let's isn't aren't wasn't weren't don't doesn't didn't can't couldn't won't
        wouldn't shouldn't haven't hasn't hadn't mustn't needn't could've would've should've might've y'all
        """.split(whereSeparator: \.isWhitespace).map {
            (key(String($0)).replacingOccurrences(of: "'", with: ""), String($0))
        })
    private static let ambiguousContractions: Set<String> = [
        "ill", "id", "were", "well", "wed", "hell", "hed", "shell", "shed", "its", "lets", "cant", "wont", "hows", "whats"
    ]

    static func isCommonEnglishTypo(_ word: String) -> Bool {
        let spelling = key(word)
        return commonTypos[spelling] != nil || (contractions[spelling] != nil && !ambiguousContractions.contains(spelling))
    }

    private static func isAdjacentSwap(_ input: String, _ guess: String) -> Bool {
        let a = Array(input), b = Array(guess)
        guard a.count == b.count, let i = a.indices.first(where: { a[$0] != b[$0] }),
              i + 1 < a.count, a[i] == b[i + 1], a[i + 1] == b[i] else { return false }
        return a.dropFirst(i + 2).elementsEqual(b.dropFirst(i + 2))
    }

    private static func isBurmeseTokenScalar(_ scalar: Unicode.Scalar) -> Bool {
        (0x1000...0x103F).contains(scalar.value) || scalar == "ႎ" || BurmeseComposition.isExtensionTone(scalar)
    }

    static func selectedBurmese(_ selected: String, learned: [String]) -> [Completion] {
        guard !selected.isEmpty, selected.unicodeScalars.count <= 48,
              selected.unicodeScalars.allSatisfy(isBurmeseTokenScalar) else { return [] }
        return matches(before: selected, language: .burmese, learned: learned).compactMap {
            guard $0.title.utf8.starts(with: selected.utf8) else { return nil }
            var candidate = $0
            candidate.action = .selection
            return candidate
        }
    }

    static let english = """
    hello help helpful here home hope how good goodbye morning night nice next
    please thank thanks tomorrow today tonight time together there their then
    meeting message minutes much welcome weekend work working would what when
    where which will with without yes yesterday you your keyboard language
    I'll I'm I've I'd don't didn't doesn't can't couldn't won't wouldn't
    you're we're they're that's there's let's isn't aren't wasn't
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    private static let everydayEnglish = Set(english.map(key))
    static func isEverydayEnglish(_ word: String) -> Bool { everydayEnglish.contains(key(word)) }

    private static let conversationalWords = Set(bundledWords("conversational"))
    static func knownBurmese(_ word: String) -> Bool {
        conversationalWords.contains(word) || BurmeseWordList.shared.contains(word)
    }

    private static let burmeseRanked = Dictionary(grouping: bundledWords("BurmeseRanked")) {
        $0.unicodeScalars.first!
    }

    /// Only split a short, verified run after typing finishes. Reuse ranked
    /// buckets instead of building a second index over the mapped dictionary.
    static func burmeseParts(_ run: String) -> [String]? {
        let scalars = Array(run.unicodeScalars)
        guard (4...24).contains(scalars.count), scalars.allSatisfy(Language.isBurmeseWordScalar) else { return nil }
        // Prefer fewer parts, then conversational and higher-ranked words.
        // A boundary before a combining mark or inside a stack is never valid.
        var paths = Array<(cost: Int, parts: [String])?>(repeating: nil, count: scalars.count + 1)
        paths[0] = (0, [])
        for i in scalars.indices {
            guard let path = paths[i], path.parts.count < 3,
                  i == 0 || scalars[i - 1] != "္", let words = burmeseRanked[scalars[i]] else { continue }
            let tail = scalars[i...]
            for (rank, word) in words.enumerated() {
                guard tail.starts(with: word.unicodeScalars) else { continue }
                let end = i + word.unicodeScalars.count
                guard end == scalars.count || burmeseRanked[scalars[end]] != nil else { continue }
                let cost = path.cost + 10000 + (conversationalWords.contains(word) ? 0 : 1000) + min(rank, 300)
                if cost < (paths[end]?.cost ?? Int.max) {
                    paths[end] = (cost, path.parts + [word])
                }
            }
        }
        guard let parts = paths[scalars.count]?.parts, parts.count >= 2,
              Set(parts).count == parts.count else { return nil }
        return parts
    }

    static func bundledWords(_ name: String) -> [String] {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: name, withExtension: "txt"),
              let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return data.split(separator: "\n").map(String.init)
    }

    static func englishPrefix(in text: String) -> String {
        let tail = text.reversed().prefix(while: EnglishToken.part).reversed()
        return String(tail.drop(while: { !EnglishToken.isLetter($0) }))
    }

    static func key(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    private static func burmesePrefixes(in text: String) -> [String] {
        let run = Array(text.unicodeScalars.suffix(48).reversed().prefix(while: isBurmeseTokenScalar).reversed())
        return run.indices.compactMap { i in
            guard (0x1000...0x102A).contains(run[i].value) || run[i] == "ႎ",
                  i == 0 || run[i-1].value != 0x1039 else { return nil }
            return String(String.UnicodeScalarView(run[i...]))
        }
    }

    private static func insideBurmeseWord(_ prefixes: [String], after right: String?, learned: [String]) -> Bool {
        guard let right, let first = right.unicodeScalars.first else { return false }
        if (0x102B...0x103E).contains(first.value) || BurmeseComposition.isExtensionTone(first) { return true }
        guard (0x1000...0x102A).contains(first.value) || first.value == 0x103F || first == "ႎ" else { return false }
        let continuation = right.unicodeScalars.prefix(48).prefix(while: isBurmeseTokenScalar)
        let endings = String(continuation)
        let savedWords = Set(learned)
        for prefix in prefixes {
            var word = prefix
            for character in endings {
                word.append(character)
                if conversationalWords.contains(word) || savedWords.contains(word) || BurmeseWordList.shared.contains(word) {
                    return true
                }
            }
        }
        return false
    }

    private static func overlapsBurmeseContinuation(_ suffix: String, after right: String?) -> Bool {
        guard let right, !right.isEmpty else { return false }
        if suffix.first == right.first { return true }
        // A longer candidate can also end with the next word in unspaced text.
        return suffix.indices.contains { right.unicodeScalars.starts(with: suffix[$0...].unicodeScalars) }
    }

    static func matches(before: String, after: String? = nil, language: Language, apple: [String] = [],
                        learned: [String] = [], allCaps: Bool = false) -> [Completion] {
        let prefixes = language == .english ? [englishPrefix(in: before)] : burmesePrefixes(in: before)
        if language == .burmese, insideBurmeseWord(prefixes, after: after, learned: learned) { return [] }
        // Preserve personal ranking within each initial. An unspaced run
        // can otherwise scan the entire learned list for every suffix.
        let byInitial = language == .burmese && prefixes.count > 2 && learned.count >= 128
            ? Dictionary(grouping: learned, by: { $0.unicodeScalars.first }) : nil
        for prefix in prefixes where !prefix.isEmpty {
            let needle = key(prefix)
            var result = [Completion]()
            var seen = Set<String>()
            func add(_ word: String, learned: Bool = false) {
                guard result.count < 3 else { return }
                // A Burmese prefix contains only Myanmar scalars. Reject nonmatches
                // before folding case and apostrophes for duplicate detection.
                if language == .burmese, !word.utf8.starts(with: prefix.utf8) { return }
                let normalized = key(word)
                guard normalized.utf8.starts(with: needle.utf8), normalized != needle,
                      seen.insert(normalized).inserted else { return }
                let rest = word.unicodeScalars.dropFirst(prefix.unicodeScalars.count)
                let caps = language == .english && (allCaps || (prefix.filter(\.isLetter).count > 1 && prefix == prefix.uppercased()))
                let suffix: String
                if caps { suffix = String(rest).uppercased() }
                else if learned && language == .english {
                    // A previous tap may have been in an all-caps field. Use
                    // dictionary spelling for names such as iPhone when available.
                    let spelling = apple.first { key($0) == normalized && $0 != $0.uppercased() }
                    suffix = spelling.map { String($0.unicodeScalars.dropFirst(prefix.unicodeScalars.count)) }
                        ?? String(rest).lowercased()
                }
                else { suffix = String(rest) }
                if language == .burmese, overlapsBurmeseContinuation(suffix, after: after) { return }
                result.append(Completion(title: prefix + suffix, suffix: suffix, learned: learned))
            }

            let candidates = byInitial.map { $0[prefix.unicodeScalars.first] ?? [] } ?? learned
            for word in candidates {
                if result.count == 3 { break }
                add(word, learned: true)
            }
            if language == .english {
                // Keep one familiar everyday completion alongside Apple's leading choices.
                for word in apple {
                    if result.count >= 2 { break }
                    add(word)
                }
                for word in english where result.count < 3 { add(word) }
                for word in apple where result.count < 3 { add(word) }
                if result.count < 3, needle.utf8.count >= 3, let first = needle.utf8.first,
                   let words = EnglishPrefix.prefixes[first] {
                    for word in words {
                        if result.count == 3 { break }
                        if word.utf8.starts(with: needle.utf8) { add(word) }
                    }
                }
            } else {
                if let initial = prefix.unicodeScalars.first, let words = burmeseRanked[initial] {
                    for word in words {
                        if result.count == 3 { break }
                        add(word)
                    }
                }
                if result.count < 3 {
                    for word in BurmeseWordList.shared.matches(prefix) { add(word) }
                }
                // A completed expression can extend, but don't restart inside its final particle.
                if conversationalWords.contains(prefix) { return result }
            }
            if !result.isEmpty { return result }
        }
        return []
    }
}

struct BurmeseWordList {
    static let shared = BurmeseWordList()
    private let data: Data

    private init() {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        // The bundle is read-only. Let iOS reclaim clean file pages instead of
        // retaining a heap copy and an ArraySlice for every word.
        guard let url = bundle.url(forResource: "BurmeseWords", withExtension: "txt") else {
            data = Data()
            return
        }
        data = (try? Data(contentsOf: url, options: .mappedIfSafe)) ?? Data()
    }

    private func line(at start: Int, in bytes: UnsafeRawBufferPointer) -> Range<Int> {
        start..<(bytes[start...].firstIndex(of: 10) ?? bytes.count)
    }

    private func lowerBound(_ needle: String.UTF8View, in bytes: UnsafeRawBufferPointer) -> Int {
        // Both bounds are line starts (or EOF). Compare UTF-8 so partial
        // Myanmar graphemes still match the beginning of a word.
        var low = 0, high = bytes.count
        while low < high {
            var start = low + (high - low) / 2
            while start > low && bytes[start - 1] != 10 { start -= 1 }
            let range = line(at: start, in: bytes)
            if bytes[range].lexicographicallyPrecedes(needle) {
                low = min(range.upperBound + 1, bytes.count)
            } else {
                high = start
            }
        }
        return low
    }

    func contains(_ word: String) -> Bool {
        data.withUnsafeBytes { bytes in
            let start = lowerBound(word.utf8, in: bytes)
            return start < bytes.count && bytes[line(at: start, in: bytes)].elementsEqual(word.utf8)
        }
    }

    func matches(_ prefix: String) -> [String] {
        data.withUnsafeBytes { bytes in
            var start = lowerBound(prefix.utf8, in: bytes)
            var matches = [String]()
            while start < bytes.count && matches.count < 4 {
                let range = line(at: start, in: bytes)
                guard bytes[range].starts(with: prefix.utf8) else { break }
                matches.append(String(decoding: bytes[range], as: UTF8.self))
                start = range.upperBound + 1
            }
            return matches
        }
    }
}

/// Loaded on the dictionary worker. Retain only the most recently used language.
/// Scalar comparisons allow a completion to start partway through a grapheme.
struct RegionalWordList: Sendable {
    private let buckets: [Unicode.Scalar: [String]]
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cached: (RegionalLanguage, RegionalWordList)?

    static func load(_ language: RegionalLanguage) -> RegionalWordList {
        lock.lock()
        defer { lock.unlock() }
        if let cached, cached.0 == language { return cached.1 }
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        let data = bundle.url(forResource: language.rawValue, withExtension: "txt")
            .flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data()
        var groups = [Unicode.Scalar: [String]]()
        for line in data.split(separator: 10) {
            let word = String(decoding: line, as: UTF8.self)
            if let first = word.unicodeScalars.first { groups[first, default: []].append(word) }
        }
        let result = RegionalWordList(buckets: groups)
        cached = (language, result)
        return result
    }

    func matches(before: String, after: String, learned: [String]) -> [Completion] {
        if let right = after.unicodeScalars.first, Language.isBurmeseWordScalar(right) { return [] }
        let tail = Array(before.unicodeScalars.suffix(40).reversed()
            .prefix(while: RegionalLanguage.isLetterOrMark).reversed())
        for i in tail.indices {
            guard let words = buckets[tail[i]], i == 0 || tail[i - 1] != "္" else { continue }
            let prefix = String(String.UnicodeScalarView(tail[i...]))
            var results = [Completion]()
            func add(_ word: String, personal: Bool) {
                guard word.utf8.count > prefix.utf8.count, word.utf8.starts(with: prefix.utf8),
                      !results.contains(where: { $0.title == word }) else { return }
                let suffix = String(word.unicodeScalars.dropFirst(tail.count - i))
                results.append(Completion(title: word, suffix: suffix, learned: personal))
            }
            for word in learned {
                add(word, personal: true)
                if results.count == 3 { return results }
            }
            for word in words {
                add(word, personal: false)
                if results.count == 3 { return results }
            }
            if !results.isEmpty { return results }
        }
        return []
    }
}
