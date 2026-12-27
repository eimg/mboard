import UIKit

/// Displays the policy shipped with this version, including when the keyboard has no network access.
final class PrivacyPolicyTextView: UITextView {
    private let source: String

    init() {
        let url = Bundle(for: PrivacyPolicyTextView.self).url(forResource: "PRIVACY", withExtension: "md")
        source = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "The privacy policy could not be loaded."
        super.init(frame: .zero, textContainer: nil)
        backgroundColor = .clear
        isEditable = false
        textContainerInset = UIEdgeInsets(top: 8, left: 12, bottom: 12, right: 12)
        accessibilityIdentifier = "privacyPolicyText"
        render()
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory { render() }
    }

    private func render() {
        let result = NSMutableAttributedString()
        for line in source.components(separatedBy: .newlines) where !line.isEmpty && !line.hasPrefix("# ") {
            let heading = line.hasPrefix("## ")
            let text = heading ? String(line.dropFirst(3)) :
                (line.hasPrefix("- ") ? "• " + line.dropFirst(2) : line)
            let paragraph = (try? NSMutableAttributedString(markdown: text,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? NSMutableAttributedString(string: text)
            let textStyle: UIFont.TextStyle = heading ? .headline : .body
            let style = NSMutableParagraphStyle()
            if MyanmarTypography.containsMyanmar(text) {
                style.lineSpacing = UIFontMetrics(forTextStyle: textStyle)
                    .scaledValue(for: MyanmarTypography.proseSpacing, compatibleWith: traitCollection)
            }
            style.paragraphSpacing = 10
            paragraph.addAttributes([.font: UIFont.preferredFont(forTextStyle: textStyle, compatibleWith: traitCollection),
                                     .foregroundColor: UIColor.label, .paragraphStyle: style],
                                    range: NSRange(location: 0, length: paragraph.length))
            result.append(paragraph)
            result.append(NSAttributedString(string: "\n"))
        }
        attributedText = result
    }
}
