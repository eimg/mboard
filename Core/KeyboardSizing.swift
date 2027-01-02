import Foundation

/// Sizes the typing surface without using its own height as an input. The host
/// can relayout a keyboard repeatedly while negotiating its requested height.
struct KeyboardSizing {
    static let topInset: CGFloat = 10
    static let toolbarHeight: CGFloat = 33
    static let toolbarSpacing: CGFloat = 5
    static let columnSpacing: CGFloat = 5
    static let rowSpacing: CGFloat = 6

    static let compactEmojiSearchResultsHeight: CGFloat = 92
    static let emojiSearchResultsHeight: CGFloat = 140

    // Spend spare space on the editor first. Compact windows keep both targets
    // reachable by sharing a row between the title and body.
    static func draftHeight(available: CGFloat, keys: CGFloat, pad: Bool, saved: Bool, compact: Bool,
                            fieldHeight: CGFloat = 46) -> CGFloat {
        let budget = available * (pad ? 0.55 : compact ? 0.70 : 0.60) - keys
        // Reserve the native header and a full line of Myanmar text in each field.
        let minimum = 70 + fieldHeight + (saved && !compact ? 8 + fieldHeight : 0)
        return max(minimum, min(saved ? 208 : 160, budget))
    }

    struct LetterRows {
        let count: CGFloat // Rows above Space, including digits when enabled.
        let gap: CGFloat
        let bottomBonus: CGFloat

        init(_ language: Language, numberRow: Bool) {
            count = (language == .english ? 3 : 4) + (numberRow ? 1 : 0)
            gap = count == 3 ? 9 : KeyboardSizing.rowSpacing
            bottomBonus = language == .burmese ? 2 : 0
        }

        // Share the cost of a taller bottom row over the rows above it.
        func letterHeight(in height: CGFloat) -> CGFloat {
            (height - count * gap) / (count + 1) - bottomBonus / count
        }
    }

    static let emojiRowHeight: CGFloat = 44
    static let emojiRowTopInset: CGFloat = 6
    let emojiRowSpace: CGFloat
    var showsEmojiRow: Bool { emojiRowSpace > 0 }
    let typingHeight: CGFloat
    let letterKeyHeight: CGFloat
    let keyScale: CGFloat
    let verticalThemeInset: CGFloat
    let translationGrowth: CGFloat

    init(isPad: Bool, width: CGFloat, availableHeight: CGFloat, compact: Bool,
         language: Language, numberRow: Bool, emojiRow: Bool = false, heightStyle: KeyboardHeight = .default,
         heightPercent: Int? = nil, theme: KeyboardTheme = .system) {
        let base: CGFloat = compact ? 199 : 275
        // Size the host using the denser Burmese layout for both languages.
        // This keeps the top edge fixed even with custom heights and limited space.
        let rows: CGFloat = numberRow ? 6 : 5
        let nonKeyHeight = Self.toolbarHeight + Self.toolbarSpacing + 4
        let fixedHeight = nonKeyHeight + (rows - 1) * Self.rowSpacing
        let baseHeight = base + (numberRow ? (compact ? 24 : 47) : 0)
        let fullGrowth: CGFloat = numberRow ? 120 : 100
        // Leave room for the host and populated emoji search. Reserving search
        // space up front keeps typing keys the same size when search opens.
        let searchGrowth = Self.emojiSearchResultsHeight - Self.toolbarHeight
        let spareHeight = max(0, availableHeight * 0.55 - Self.topInset - baseHeight - searchGrowth)
        let growth = isPad && !compact
            ? min(1, max(0, (width - 600) / 400), spareHeight / fullGrowth) : 0
        let standardHeight = baseHeight + fullGrowth * growth
        // Grow only the keycaps, leaving the toolbar, gaps and label scale alone.
        // Reserve search space before growing so opening results never shrinks keys.
        let percent = min(150, max(75, heightPercent ?? (heightStyle == .taller ? 120 : 100)))
        let extra = max(0, standardHeight - fixedHeight) * CGFloat(percent - 100) / 100
        let heightLimit = availableHeight * (isPad ? 0.55 : 0.70)
        let room = max(0, heightLimit - Self.topInset - searchGrowth - standardHeight)
        let minimumHeight = min(standardHeight, fixedHeight + 22 * rows)
        let baseTypingHeight = max(minimumHeight, standardHeight + min(extra, compact ? 0 : room))
        // Only spend spare height on color around the keys, even when emoji results open.
        let searchPanel: CGFloat = compact ? Self.compactEmojiSearchResultsHeight : Self.emojiSearchResultsHeight
        let spare = max(0, heightLimit - Self.topInset - baseTypingHeight - (searchPanel - Self.toolbarHeight))
        verticalThemeInset = min(theme.extraVerticalInset, floor(spare / 2))
        // The strip and search results never coexist. Spend only spare space and
        // keep key and label geometry identical when the strip is unavailable.
        let strip = Self.emojiRowTopInset + Self.emojiRowHeight
        let fits = Self.topInset + baseTypingHeight + 2 * verticalThemeInset + strip <= heightLimit
        emojiRowSpace = emojiRow && fits ? strip : 0
        typingHeight = baseTypingHeight + emojiRowSpace
        letterKeyHeight = LetterRows(language, numberRow: numberRow).letterHeight(in: baseTypingHeight - nonKeyHeight)
        keyScale = 1 + 0.3 * growth

        // Respect the typing preferences even if a short window caps Taller.
        let reviewHeight: CGFloat = 345
        let extraReadingSpace = reviewHeight - (Self.topInset + typingHeight + 2 * verticalThemeInset)
        let canExpand = percent <= 100 && !numberRow && !compact && availableHeight > width
        translationGrowth = canExpand && reviewHeight <= heightLimit && extraReadingSpace >= 30 ? extraReadingSpace : 0
    }
}

enum Language: String {
    case burmese = "my", english = "en"
    var title: String { self == .burmese ? "မြန်မာ" : "English" }
}
