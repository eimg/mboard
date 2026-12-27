import UIKit

enum GuideTextSpacing {
    case paragraph, primary, secondary
}

func makeGuideTextView(_ text: String, style: UIFont.TextStyle, color: UIColor,
                       spacing: GuideTextSpacing, traits: UITraitCollection,
                       alignment: NSTextAlignment = .natural) -> UITextView {
    // TextKit measures every wrapped line, including Burmese fallback glyphs and emoji.
    let textView = UITextView()
    textView.isEditable = false
    textView.isSelectable = false
    textView.isScrollEnabled = false
    textView.backgroundColor = .clear
    textView.textContainerInset = .zero
    textView.textContainer.lineFragmentPadding = 0
    textView.translatesAutoresizingMaskIntoConstraints = false

    let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
    textView.font = font
    textView.adjustsFontForContentSizeCategory = true
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    let metrics = UIFontMetrics(forTextStyle: style)
    let myanmar = MyanmarTypography.containsMyanmar(text)
    if spacing == .paragraph {
        paragraph.lineSpacing = metrics.scaledValue(for: myanmar ? MyanmarTypography.proseSpacing : 6, compatibleWith: traits)
    } else if myanmar {
        paragraph.minimumLineHeight = ceil(font.pointSize * (spacing == .secondary ? 1.5 : 1.7))
        paragraph.lineSpacing = metrics.scaledValue(for: spacing == .secondary ? 4 : 6, compatibleWith: traits)
    }
    textView.attributedText = NSAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: color, .paragraphStyle: paragraph
    ])
    return textView
}
