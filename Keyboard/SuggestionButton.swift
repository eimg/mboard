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

    func showOfflineOffer(_ text: String) {
        // Balance the chevron's optical offset without shrinking the tap target.
        visualInsets.left = 10
        usesFullTitleHeight = true
        setTitle(text + " · offline", for: .normal)
        accessibilityLabel = "Insert offline dictation"
        accessibilityValue = text
    }

    func showNotice(_ message: String) {
        visualInsets = .zero
        accessibilityValue = nil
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
            if visualInsets.left > 0 || visualInsets.right > 0 {
                label.bounds.size.width = min(label.bounds.width, max(0, band.width))
                label.center.x = band.midX
            }
            label.center.y = band.midY
        }
    }
}

/// Keep ranking separate from the visible order so resizing can restore the third choice.
final class SuggestionRow: UIView {
    private var choices: [(choice: Completion, button: SuggestionButton)] = []
    private var normalSize: CGFloat = 16
    var isTracking: Bool { choices.contains { $0.button.isTracking } }

    func clear() {
        isHidden = true
        choices.forEach { $0.button.removeFromSuperview() }
        choices.removeAll(keepingCapacity: true)
    }

    func canAdd(_ choice: Completion) -> Bool {
        choices.count < 3 && !choices.contains {
            $0.choice.title == choice.title || ($0.choice.keepsSpelling && choice.keepsSpelling)
        }
    }

    func add(_ button: SuggestionButton, choice: Completion, size: CGFloat) {
        normalSize = size
        if choice.isArithmetic {
            button.showArithmetic(choice, font: .systemFont(ofSize: size))
        } else {
            button.setTitle(choice.keepsSpelling ? "“" + choice.title + "”" : choice.title, for: .normal)
            button.titleLabel?.lineBreakMode = .byTruncatingMiddle
            button.usesFullTitleHeight = true
        }
        // A shortcut or split can be followed by dictionary results after the typed spelling.
        let index = choices.firstIndex { $0.choice.keepsSpelling } ?? choices.count
        choices.insert((choice, button), at: index)
        addSubview(button)
        isHidden = false
        setNeedsLayout()
    }

    private func fit(_ buttons: [SuggestionButton]) -> [CGFloat]? {
        let equal = bounds.width / CGFloat(buttons.count)
        let minimum = min(equal, max(44, ceil(equal * 0.7)))
        for (i, button) in buttons.enumerated() {
            button.visualInsets.left = i == 0 ? 2 : 6
            button.visualInsets.right = i == buttons.count - 1 ? 0 : 6
        }
        for size in stride(from: normalSize, through: 14, by: -1) {
            let font = UIFont.systemFont(ofSize: size)
            let needs = buttons.map { button -> CGFloat in
                let text = (button.currentTitle ?? "") as NSString
                let width = ceil(text.size(withAttributes: [.font: font]).width)
                return max(minimum, width + button.visualInsets.left + button.visualInsets.right)
            }
            let fits = needs.reduce(0, +) <= bounds.width
            guard fits || (size == 14 && buttons.count < 3) else { continue }
            var widths = Array(repeating: equal, count: buttons.count)
            // Allocate the widest labels first. When two overflow, protect the shorter
            // label up to half the row so it never needs an unnecessary ellipsis.
            var remaining = bounds.width
            for (n, i) in needs.indices.sorted(by: { needs[$0] > needs[$1] }).enumerated() {
                let count = CGFloat(needs.count - n)
                let share = floor(remaining / count)
                let limit = count == 2 ? remaining - min(share, needs.min() ?? share) : remaining
                widths[i] = min(max(needs[i], share), limit)
                remaining -= widths[i]
                buttons[i].titleLabel?.font = font
                buttons[i].setNeedsLayout()
            }
            return widths
        }
        return nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let first = choices.first, bounds.width > 0 else { return }
        let arithmetic = first.choice.isArithmetic
        var visible = choices.map(\.button)
        if (arithmetic && visible.count == 2) || visible.count == 3 { visible.swapAt(0, 1) }
        let widths: [CGFloat]
        if arithmetic {
            widths = Array(repeating: bounds.width / CGFloat(visible.count), count: visible.count)
        } else if let fitted = fit(visible) {
            widths = fitted
        } else {
            // Keep the best word and the explicit action when long titles force a pair.
            let last = choices[2].choice
            visible.remove(at: last.keepsSpelling || last.action == .emoji ? 0 : 2)
            guard let pair = fit(visible) else { return }
            widths = pair
        }
        for (_, button) in choices { button.isHidden = !visible.contains(button) }
        var x: CGFloat = 0
        for (i, button) in visible.enumerated() {
            let end = i == visible.count - 1 ? bounds.width : x + widths[i]
            button.frame = CGRect(x: x, y: 0, width: end - x, height: bounds.height)
            x = end
        }
    }
}
