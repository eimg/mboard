import UIKit

final class SuggestionButton: UIButton {
    var visualInsets = UIEdgeInsets.zero
    var usesFullTitleHeight = false {
        didSet { if oldValue != usesFullTitleHeight { setNeedsLayout() } }
    }
    private var arithmeticChoice: Completion?
    private var previewLabel: UILabel?
    private var previewWidth: CGFloat?
    var displayedLabel: UILabel? { previewLabel ?? titleLabel }

    func showNotice(_ message: String) {
        usesFullTitleHeight = true
        titleLabel?.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 13), maximumPointSize: 16)
        titleLabel?.numberOfLines = 1
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.7
        titleLabel?.lineBreakMode = .byTruncatingTail
        setTitle(message, for: .normal)
        accessibilityLabel = message
        isEnabled = false
        isHidden = false
    }

    func showUndo(hint: String) {
        setTitle("  Undo", for: .normal)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.7
        setImage(UIImage(systemName: "arrow.uturn.backward"), for: .normal)
        accessibilityLabel = "Undo"
        accessibilityHint = hint
    }

    func showArithmetic(_ choice: Completion, font: UIFont) {
        let label = UILabel()
        label.font = font
        label.textColor = tintColor
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.isAccessibilityElement = false
        addSubview(label)
        previewLabel = label
        arithmeticChoice = choice
        accessibilityLabel = choice.title
        accessibilityHint = choice.action == .equation ? "Complete the equation." : "Insert the answer."
        setNeedsLayout()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        previewLabel?.textColor = tintColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let band = bounds.inset(by: visualInsets)
        if let choice = arithmeticChoice, let label = previewLabel {
            let width = max(0, band.width - 8)
            if width != previewWidth {
                previewWidth = width
                let attributes: [NSAttributedString.Key: Any] = [.font: label.font!]
                let title = ArithmeticSuggestion.preview(for: choice) {
                    ceil(($0 as NSString).size(withAttributes: attributes).width) <= width
                }
                label.text = title
                label.bounds.size.width = min(width, ceil((title as NSString).size(withAttributes: attributes).width))
            }
            label.bounds.size.height = band.height
            label.center = CGPoint(x: band.midX, y: band.midY)
        } else if let label = titleLabel {
            if usesFullTitleHeight || currentTitle?.unicodeScalars.contains(where: { (0x1040...0x1049).contains($0.value) }) == true {
                // UIButton's system-font height can clip Myanmar fallback descenders.
                label.bounds.size.height = usesFullTitleHeight ? band.height : max(label.bounds.height, band.height)
            }
            label.center.y = band.midY
        }
    }
}
