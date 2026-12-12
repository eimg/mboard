import Foundation

/// Sizes the typing surface without using its own height as an input. The host
/// can relayout a keyboard repeatedly while negotiating its requested height.
struct KeyboardSizing {
    static let topInset: CGFloat = 10
    static let toolbarHeight: CGFloat = 33
    static let rowSpacing: CGFloat = 5
    static let compactEmojiSearchResultsHeight: CGFloat = 92
    static let emojiSearchResultsHeight: CGFloat = 140

    let typingHeight: CGFloat
    let keyScale: CGFloat
    let verticalThemeInset: CGFloat
    let translationGrowth: CGFloat

    init(isPad: Bool, width: CGFloat, availableHeight: CGFloat, compact: Bool,
         language: Language, numberRow: Bool, heightStyle: KeyboardHeight = .default, theme: KeyboardTheme = .system) {
        let base: CGFloat = compact ? 199 : 275
        let numberHeight: CGFloat = numberRow ? (compact ? 24 : (language == .english ? 58 : 47)) : 0
        let keyRows = CGFloat(language.letterRowCount + 1)
        let fullGrowth: CGFloat = 100 * (numberRow ? 1 + 1 / keyRows : 1)
        // Leave room for the host and populated emoji search. Reserving search
        // space up front keeps typing keys the same size when search opens.
        let searchGrowth = Self.emojiSearchResultsHeight - Self.toolbarHeight
        let spareHeight = max(0, availableHeight * 0.55 - Self.topInset - base - numberHeight - searchGrowth)
        let growth = isPad && !compact
            ? min(1, max(0, (width - 600) / 400), spareHeight / fullGrowth) : 0
        let standardHeight = base + numberHeight + fullGrowth * growth
        // Grow only the keycaps, leaving the toolbar, gaps and label scale alone.
        // Reserve search space before growing so opening results never shrinks keys.
        let rows = keyRows + (numberRow ? 1 : 0)
        let fixedHeight = Self.toolbarHeight + 2 * Self.rowSpacing + 4 + (rows - 2) * Self.rowSpacing
        let extra = max(0, standardHeight - fixedHeight) * 0.20
        let heightLimit = availableHeight * (isPad ? 0.55 : 0.70)
        let room = max(0, heightLimit - Self.topInset - searchGrowth - standardHeight)
        typingHeight = standardHeight + (heightStyle == .taller && !compact ? min(extra, room) : 0)
        // Only spend spare height on color around the keys, even when emoji results open.
        let searchPanel: CGFloat = compact ? Self.compactEmojiSearchResultsHeight : Self.emojiSearchResultsHeight
        let spare = max(0, heightLimit - Self.topInset - typingHeight - (searchPanel - Self.toolbarHeight))
        verticalThemeInset = min(theme.extraVerticalInset, floor(spare / 2))
        keyScale = 1 + 0.3 * growth

        // Respect the typing preferences even if a short window caps Taller.
        let reviewHeight: CGFloat = 345
        let extraReadingSpace = reviewHeight - (Self.topInset + typingHeight + 2 * verticalThemeInset)
        let canExpand = heightStyle == .default && !numberRow && !compact && availableHeight > width
        translationGrowth = canExpand && reviewHeight <= heightLimit && extraReadingSpace >= 30 ? extraReadingSpace : 0
    }
}

enum Language: String {
    case burmese = "my", english = "en"
    var title: String { self == .burmese ? "မြန်မာ" : "English" }
    var letterRowCount: Int { self == .english ? 3 : 4 }
}
