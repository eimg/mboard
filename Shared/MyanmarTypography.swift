import SwiftUI
import UIKit

// The system font's Myanmar fallback has marks above and below the Latin line box.
// Apply spacing to the view so the text itself stays intact for editing and copying.
extension View {
    func burmeseLineSpacing(relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(BurmeseLineSpacing(style: style))
    }
}

private struct BurmeseLineSpacing: ViewModifier {
    @ScaledMetric private var spacing: CGFloat

    init(style: Font.TextStyle) {
        _spacing = ScaledMetric(wrappedValue: MyanmarTypography.proseSpacing, relativeTo: style)
    }

    func body(content: Content) -> some View {
        content.lineSpacing(spacing)
    }
}

enum MyanmarTypography {
    static let proseSpacing: CGFloat = 8

    static func containsMyanmar(_ text: String) -> Bool {
        KeyLabelFit.isMyanmar(text)
    }

    // UILabel needs room for the glyphs themselves as well as space between lines.
    static func paragraph(_ font: UIFont, alignment: NSTextAlignment) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.minimumLineHeight = ceil(font.pointSize * 1.7)
        style.lineSpacing = ceil(font.pointSize * 0.25)
        return style
    }

    static func labelText(_ text: String?, font: UIFont, alignment: NSTextAlignment = .natural) -> NSAttributedString? {
        guard let text, containsMyanmar(text) else { return nil }
        return NSAttributedString(string: text, attributes: [
            .font: font, .paragraphStyle: paragraph(font, alignment: alignment)
        ])
    }
}

extension UILabel {
    func setMyanmarAwareText(_ value: String?) {
        if let spaced = MyanmarTypography.labelText(value, font: font, alignment: textAlignment) {
            attributedText = spaced
        } else {
            text = value
        }
    }
}
