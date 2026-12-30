import Foundation

struct EmojiItem: Equatable, Sendable {
    let category: String
    let glyph: String
    let name: String
    let keywords: String
    let version: Double

    var base: String {
        let untoned = String(String.UnicodeScalarView(glyph.unicodeScalars.filter {
            !(0x1F3FB...0x1F3FF).contains($0.value) && $0.value != 0xFE0F
        }))
        return Self.variantBases[untoned] ?? untoned
    }

    var hasSkinTone: Bool { glyph.unicodeScalars.contains { (0x1F3FB...0x1F3FF).contains($0.value) } }

    // Multi-person tone sequences use a different encoding from their default emoji.
    private static let variantBases = [
        "🫱‍🫲": "🤝", "👩‍🤝‍👩": "👭", "👩‍🤝‍👨": "👫", "👨‍🤝‍👨": "👬",
        "🧑‍❤‍💋‍🧑": "💏", "🧑‍❤‍🧑": "💑",
        "🧑‍🐰‍🧑": "👯", "👨‍🐰‍👨": "👯‍♂", "👩‍🐰‍👩": "👯‍♀",
        "🧑‍🫯‍🧑": "🤼", "👨‍🫯‍👨": "🤼‍♂", "👩‍🫯‍👩": "🤼‍♀"
    ]
}

/// Browsing follows the caret within the original field. Search edits a
/// separate query and must stop if the host changes behind it.
struct EmojiInputTarget {
    let document: UUID?
    var search: HostContext?

    func accepts(_ current: HostContext) -> Bool {
        guard let document, current.document == document else { return false }
        return search == nil || search == current
    }
}

struct EmojiRecents {
    static let capacity = 8
    private(set) var newestFirst: [EmojiItem] = []

    mutating func record(_ item: EmojiItem) {
        newestFirst.removeAll { $0.glyph == item.glyph }
        newestFirst.insert(item, at: 0)
        if newestFirst.count > Self.capacity { newestFirst.removeLast() }
    }
}

struct EmojiCatalog: Sendable {
    let items: [EmojiItem]
    struct Category: Sendable {
        let name: String
        let items: [EmojiItem]
    }
    let categories: [Category]
    private let groups: [String: [EmojiItem]]
    private let byGlyph: [String: EmojiItem]
    private let searchEntries: [SearchEntry]
    private struct SearchEntry: Sendable {
        let item: EmojiItem
        let name: String
        let terms: Set<String>
        let words: Set<String>
    }

    // A curated starting order, followed by the complete Unicode list. Emoji
    // unsupported by the current iOS version are filtered before this is applied.
    static let everydayGlyphs = """
    😀 😊 😂 🤣 🥰 😍 😘 😭 🥹 🥲 😅 🙏 👍 ❤️ 🩷 💕
    😁 😄 😆 🙂 🙃 😉 😌 😋 😜 🤪 😎 🤩 🥳 😏 😒 😔
    😞 😢 😩 😫 🥺 😤 😡 🤬 😱 😨 😰 😥 😓 🤗 🤔 🫢
    🤭 🤫 🫣 🫠 🫡 🤐 🤨 😐 😑 🙄 😬 😮 😯 😲 😳 🤯
    🥱 😴 🤤 😪 🤒 🤕 🤢 🤮 🤧 🥵 🥶 🫨 😵‍💫 🫩 🫶 🥴
    👋 🤚 ✋ 👌 ✌️ 🤞 🤟 🤘 🤙 👎 👏 🙌 🤝 💪 🫰 👀
    💔 💖 💗 💓 💞 💘 💝 💜 💙 🩵 💚 💛 🧡 🤍 🩶 🖤
    🔥 ✨ ⭐ 🌟 💯 ✅ ❌ ❗ ❓ 🎉 🎊 🎂 🎁 🎈 🌹 💐
    🌸 🌻 ☀️ 🌙 🌈 ☔ 🐱 🐶 🐻 🦋 🍀 🍕 🍔 ☕ 🍺 🥂
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    init(tsv: String, maximumVersion: Double, supported: (EmojiItem) -> Bool = { _ in true }) {
        // The bundled TSV uses ASCII delimiters. Scan them without segmenting
        // every emoji and Burmese keyword into grapheme clusters first.
        let parsed: [EmojiItem] = tsv.utf8.split(separator: 0x0A).compactMap { line in
            let fields = line.split(separator: 0x09, omittingEmptySubsequences: false)
            guard fields.count == 5, let version = Double(String(decoding: fields[4], as: UTF8.self)),
                  version <= maximumVersion else { return nil }
            let item = EmojiItem(category: String(decoding: fields[0], as: UTF8.self),
                                 glyph: String(decoding: fields[1], as: UTF8.self),
                                 name: String(decoding: fields[2], as: UTF8.self),
                                 keywords: String(decoding: fields[3], as: UTF8.self), version: version)
            return supported(item) ? item : nil
        }
        items = parsed
        let index = Dictionary(parsed.map { ($0.glyph, $0) }, uniquingKeysWith: { first, _ in first })
        byGlyph = index
        groups = Dictionary(grouping: parsed, by: \.base).filter { $0.value.count > 1 }
        let common = Self.everydayGlyphs.compactMap { index[$0] }
        let commonGlyphs = Set(common.map(\.glyph))
        let browse = common + parsed.filter { !$0.hasSkinTone && !commonGlyphs.contains($0.glyph) }
        let categorized = Dictionary(grouping: browse, by: \.category)
        var seen = Set<String>()
        categories = parsed.compactMap { item in
            guard seen.insert(item.category).inserted, let items = categorized[item.category] else { return nil }
            return Category(name: item.category, items: items)
        }
        searchEntries = browse.map { item in
            let name = Self.normalized(item.name)
            let terms = Set((item.keywords + " | " + item.name).components(separatedBy: " | ").map(Self.normalized))
            return SearchEntry(item: item, name: name, terms: terms,
                               words: Set(terms.flatMap { Self.words(in: $0) }))
        }
    }

    func recent(glyphs: [String]) -> [EmojiItem] {
        var seen = Set<String>()
        return Array(glyphs.compactMap { glyph in
            guard seen.insert(glyph).inserted else { return nil }
            return byGlyph[glyph]
        }.prefix(EmojiRecents.capacity))
    }

    func typingRow(_ history: EmojiRecents) -> [EmojiItem] {
        // Keep every tone in the picker, but give each family only one shortcut.
        var seen = Set<String>()
        let defaults = ["😂", "❤️", "😍", "🙏", "👍", "🤣", "😭", "🥰", "😊", "😀"]
        let choices = history.newestFirst + defaults.compactMap { byGlyph[$0] }
        return Array(choices.filter { seen.insert($0.base).inserted }.prefix(EmojiRecents.capacity))
    }

    func recentHistory(from saved: Any?) -> EmojiRecents {
        EmojiRecents(newestFirst: recent(glyphs: Self.savedGlyphs(saved)))
    }

    static func savedGlyphs(_ saved: Any?) -> [String] {
        // The fixed-slot picker saved the use order separately from the display order.
        if let legacy = saved as? [String: [String]] {
            let order = (legacy["newestFirst"] ?? []) + (legacy["slots"] ?? [])
            return order
        }
        return saved as? [String] ?? []
    }

    func variants(for item: EmojiItem) -> [EmojiItem] { groups[item.base] ?? [] }

    func matches(_ query: String) -> [EmojiItem] {
        let query = Self.normalized(query)
        guard !query.isEmpty else { return [] }
        if let emoji = byGlyph[query] { return [emoji] }
        let tokens = Self.words(in: query)
        guard !tokens.isEmpty else { return [] }
        var ranked = [(rank: Int, order: Int, item: EmojiItem)]()
        for (order, entry) in searchEntries.enumerated() {
            if Task.isCancelled { return [] }
            let exact = entry.terms.contains(query)
            let matches = tokens.allSatisfy { token in
                if token.unicodeScalars.contains(where: { (0x1000...0x109F).contains($0.value) }) {
                    return entry.terms.contains { $0.contains(token) }
                }
                if ["lol", "lmao", "rofl", "ok"].contains(token) { return entry.words.contains(token) }
                // Match word prefixes so "love" cannot match "Slovenia".
                return entry.words.contains { $0.hasPrefix(token) }
            }
            guard exact || matches else { continue }
            let rank: Int
            if entry.name == query { rank = 0 }
            else if exact { rank = 1 }
            else if tokens.allSatisfy({ entry.words.contains($0) }) { rank = 2 }
            else { rank = 3 }
            ranked.append((rank, order, entry.item))
        }
        return ranked.sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }.map(\.item)
    }

    private static func normalized(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "\u{200C}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func words(in value: String) -> [String] {
        value.split { character in
            let isMark = character.unicodeScalars.contains {
                $0.properties.generalCategory == .nonspacingMark || $0.properties.generalCategory == .spacingMark
            }
            return !character.isLetter && !character.isNumber && !isMark
        }.map(String.init)
    }
}

/// Exact phrases only. Never run the picker's broad keyword search on host text.
enum EmojiSuggestions {
    private static let phrases: [String: String] = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "EmojiSuggestions", withExtension: "tsv"),
              let data = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var index = [String: String]()
        for line in data.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            if fields.count == 2 { index[String(fields[0])] = String(fields[1]) }
        }
        return index
    }()

    static func match(before: String, language: Language) -> String? {
        let tail = before.unicodeScalars.suffix(49)
        guard let last = tail.last else { return nil }
        let burmese = language == .burmese
        guard burmese ? (0x1000...0x103F).contains(last.value) : last.isASCII && CharacterSet.letters.contains(last) else { return nil }
        for index in tail.indices {
            let first = tail[index]
            guard burmese ? (0x1000...0x102A).contains(first.value) : first.isASCII && CharacterSet.letters.contains(first) else { continue }
            if index != tail.startIndex {
                let prior = tail[tail.index(before: index)]
                // Burmese words can be joined. Don't start inside a stack or after a negation.
                let joined = burmese && (0x1000...0x103F).contains(prior.value) && prior != "္" && prior != "မ"
                guard joined || prior.properties.isWhitespace || "၊။([{\"“‘".unicodeScalars.contains(prior) else { continue }
            } else if index != before.unicodeScalars.startIndex { continue }
            if let glyph = phrases[String(tail[index...]).lowercased()] { return glyph }
        }
        return nil
    }

    static func adding(_ glyph: String, to words: [Completion]) -> [Completion] {
        // Preserve the literal and any corrections. Never compete with a shortcut.
        guard !words.contains(where: { $0.isTextReplacement || $0.isArithmetic || $0.title == glyph }) else { return words }
        let keep = words.filter(\.keepsSpelling)
        let others = words.filter { !$0.keepsSpelling }
        let slots = 2 - keep.count
        if others.dropFirst(slots).contains(where: { if case .replace = $0.action { return true }; return false }) {
            return words
        }
        return Array(others.prefix(slots)) + [Completion(title: glyph, suffix: glyph, action: .emoji)] + keep
    }
}
