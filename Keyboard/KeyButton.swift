import CoreText
import UIKit

/// Only the gaps between typing keys need additional hit testing. UIKit handles
/// ordinary key hits, toolbar controls and gesture recognizers as usual.
final class TypingKeyArea: UIStackView {
    var keys: [KeyButton] = []

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        if hit is UIControl {
            guard let key = hit as? KeyButton, !key.bounds.contains(key.convert(point, from: self)) else { return hit }
        }
        guard let first = keys.first, first.convert(point, from: self).y >= 0 else { return hit }

        var nearest: KeyButton?
        var bestDistance = CGFloat.infinity
        for key in keys {
            let local = key.convert(point, from: self)
            guard key.point(inside: local, with: event) else { continue }
            let dx = max(-local.x, local.x - key.bounds.width, 0)
            let dy = max(-local.y, local.y - key.bounds.height, 0)
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                nearest = key
                bestDistance = distance
            }
        }
        return nearest ?? hit
    }
}

final class KeyButton: UIButton {
    static let columnSpacing: CGFloat = 4
    static let rowSpacing = KeyboardSizing.rowSpacing
    private static let myanmarCharacterScale: CGFloat = 24.0 / 23.0

    // Half a screen point covers rounding between neighboring key frames.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -Self.columnSpacing / 2 - 0.5, dy: -Self.rowSpacing / 2 - 0.5).contains(point)
    }

    var letter: LetterKey?
    // Keycaps already provide a visible button shape. A separate label keeps
    // UIKit's Button Shapes decoration from underlining the character itself.
    private let keyLabel = UILabel()
    var keyTitle: String? { keyLabel.text }
    private let modifier: Bool
    private var keyScale: CGFloat = 1
    private var fontSize = KeycapFontSize.default
    private var numberLabelMetrics: (height: CGFloat, offset: CGFloat, inkHeight: CGFloat)?
    private var characterLabelMetrics: GlyphMetrics?
    private var characterGlyphMetrics: GlyphMetrics?
    private static let burmeseCharacterReference = (KeyboardLayout.base.flatMap { $0 }
        + KeyboardLayout.shifted.flatMap { $0 } + KeyboardLayout.topHolds.flatMap { $0 }).joined(separator: " ")
    private static var characterMetricsBySize: [CGFloat: GlyphMetrics] = [:]
    private var emojiShortcut: UIImageView?
    private var alternativeHint: UILabel?
    private var hintMetrics: GlyphMetrics?
    private var hintedKeyMetrics: GlyphMetrics?

    private struct GlyphMetrics {
        let width: CGFloat
        let inkWidth: CGFloat
        let horizontalOffset: CGFloat
        var height: CGFloat
        var inkHeight: CGFloat
        var offset: CGFloat

        init(_ text: String, font: UIFont) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            self.width = ceil(max(width, ink.maxX))
            inkWidth = ink.width
            horizontalOffset = ink.midX - width / 2
            height = ceil(max(font.lineHeight, ascent + descent + leading, ink.height))
            inkHeight = ink.height
            offset = ink.midY - (font.ascender + font.descender) / 2
        }
    }
    var surface: KeyboardPalette.Surface { didSet { updateFill() } }
    var palette = KeyboardTheme.system.palette {
        didSet {
            keyLabel.textColor = palette.customInk ?? KeyColors.ink
            tintColor = keyLabel.textColor
            alternativeHint?.textColor = palette.customInk ?? .secondaryLabel
            updateFill()
        }
    }
    override var isHighlighted: Bool { didSet { updateFill() } }
    override var isEnabled: Bool {
        didSet {
            if isEnabled { accessibilityTraits.remove(.notEnabled) }
            else { accessibilityTraits.insert(.notEnabled) }
        }
    }
    @objc private func updateFill() {
        let fill = palette.fill(for: surface)
        backgroundColor = isHighlighted ? palette.pressed : fill
        layer.shadowOpacity = palette.showsKeycaps && fill != .clear && !isHighlighted ? 0.18 : 0
        // Transparent commands (such as emoji Done) have no keycap to convey
        // their shape, so provide an outline when Button Shapes is enabled.
        layer.borderWidth = fill == .clear && UIAccessibility.buttonShapesEnabled ? 1 : 0
        layer.borderColor = KeyColors.ink.resolvedColor(with: traitCollection).cgColor
    }

    init(title: String, symbol: String? = nil, modifier: Bool = false) {
        surface = modifier ? .modifier : .letter
        self.modifier = modifier
        super.init(frame: .zero)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0.5
        tintColor = KeyColors.ink
        keyLabel.textColor = KeyColors.ink
        keyLabel.adjustsFontSizeToFitWidth = true
        keyLabel.minimumScaleFactor = 0.5
        keyLabel.lineBreakMode = .byClipping
        keyLabel.textAlignment = .center
        keyLabel.baselineAdjustment = .alignCenters
        keyLabel.isAccessibilityElement = false
        keyLabel.isUserInteractionEnabled = false
        if let symbol {
            setImage(UIImage(systemName: symbol), for: .normal)
            setPreferredSymbolConfiguration(.init(pointSize: 17, weight: .medium), forImageIn: .normal)
        } else {
            addSubview(keyLabel)
            setKeyTitle(title)
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
        NotificationCenter.default.addObserver(self, selector: #selector(updateFill),
                                              name: UIAccessibility.buttonShapesEnabledStatusDidChangeNotification,
                                              object: nil)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        updateFill()
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.hasDifferentColorAppearance(comparedTo: traitCollection) != false {
            updateFill()
        }
    }

    func setKeyTitle(_ title: String) {
        keyLabel.text = title
        accessibilityLabel = title
        updatePrimaryFont()
        updateHintMetrics()
        setNeedsLayout()
    }

    private func updatePrimaryFont() {
        keyLabel.font = Self.labelFont(for: keyTitle ?? "", size: (modifier ? 16 : 23) * keyScale,
                                      myanmarScale: (modifier ? 0.91 : Self.myanmarCharacterScale) * fontSize.scale)
        updatePrimaryLabelMetrics()
    }

    func updateSizing(scale: CGFloat, fontSize: KeycapFontSize = .default) {
        guard keyScale != scale || self.fontSize != fontSize else { return }
        keyScale = scale
        self.fontSize = fontSize
        updatePrimaryFont()
        setPreferredSymbolConfiguration(.init(pointSize: 17 * scale, weight: .medium), forImageIn: .normal)
        if let face = emojiShortcut {
            face.image = UIImage(systemName: "face.smiling", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 15 * scale, weight: .medium))
        }
        alternativeHint?.font = .systemFont(ofSize: 10 * scale)
        updateHintMetrics()
        setNeedsLayout()
    }

    func setAlternativeHint(_ value: String?) {
        guard let value else {
            guard alternativeHint != nil else { return }
            alternativeHint?.removeFromSuperview()
            alternativeHint = nil
            hintMetrics = nil
            hintedKeyMetrics = nil
            accessibilityValue = nil
            setNeedsLayout()
            return
        }
        let hint = alternativeHint ?? UILabel()
        hint.text = LetterKey.label(for: value)
        hint.font = .systemFont(ofSize: 10 * keyScale)
        hint.textColor = palette.customInk ?? .secondaryLabel
        hint.isUserInteractionEnabled = false
        hint.isAccessibilityElement = false
        if alternativeHint == nil { addSubview(hint) }
        alternativeHint = hint
        updateHintMetrics()
        accessibilityValue = "Hold for " + LetterKey.label(for: value)
        setNeedsLayout()
    }

    private func updateHintMetrics() {
        guard let hint = alternativeHint, let text = hint.text else { return }
        hintMetrics = GlyphMetrics(text, font: hint.font)
        hintedKeyMetrics = characterGlyphMetrics ?? GlyphMetrics(keyTitle ?? "", font: keyLabel.font)
    }

    static func labelFont(for text: String, size: CGFloat, myanmarScale: CGFloat = 0.83) -> UIFont {
        // Look at the glyphs so mixed symbol pages keep their Latin sizing.
        let isMyanmar = text.unicodeScalars.contains { (0x1000...0x109F).contains($0.value) }
        return .systemFont(ofSize: isMyanmar ? (size * myanmarScale).rounded() : size)
    }

    private func updatePrimaryLabelMetrics() {
        characterLabelMetrics = nil
        characterGlyphMetrics = nil
        if !modifier, let title = keyTitle,
           title.unicodeScalars.contains(where: { (0x1000...0x109F).contains($0.value) }) {
            let font = keyLabel.font!
            let metrics = Self.characterMetricsBySize[font.pointSize]
                ?? GlyphMetrics(Self.burmeseCharacterReference, font: font)
            Self.characterMetricsBySize[font.pointSize] = metrics
            characterLabelMetrics = metrics
            characterGlyphMetrics = GlyphMetrics(title, font: font)
        }
        guard let title = keyTitle, !title.isEmpty,
              title.unicodeScalars.allSatisfy({ (0x1040...0x1049).contains($0.value) }) else {
            numberLabelMetrics = nil
            return
        }
        let font = keyLabel.font!
        // Measure the whole digit set so every key shares one natural baseline:
        // ၂ descends and ၆ ascends. Keep the fallback's full drawing height.
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "၁၂၃၄၅၆၇၈၉၀", attributes: [.font: font]))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        numberLabelMetrics = (ceil(max(font.lineHeight, ascent + descent + leading)),
                              ink.midY - (font.ascender + font.descender) / 2, ink.height)
    }

    func showEmojiShortcut() {
        let symbol = UIImage(systemName: "face.smiling", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        let face = UIImageView(image: symbol)
        face.contentMode = .scaleAspectFit
        face.isAccessibilityElement = false
        addSubview(face)
        emojiShortcut = face
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let label = keyLabel
        label.transform = .identity
        label.frame = bounds
        if let metrics = numberLabelMetrics {
            let height = max(bounds.height, metrics.height)
            // Fit short landscape keys before expanding the drawing bounds.
            let scale = traitCollection.verticalSizeClass == .compact
                ? max(label.minimumScaleFactor, min(1, bounds.height / metrics.height)) : 1
            label.frame = CGRect(x: label.frame.minX, y: (bounds.height - height) / 2 + metrics.offset * scale,
                                 width: label.frame.width, height: height)
            label.transform = CGAffineTransform(scaleX: scale, y: scale)
        } else if alternativeHint == nil, let metrics = characterLabelMetrics, let glyph = characterGlyphMetrics {
            // Fit keys against the whole character set, preserving a
            // shared natural baseline rather than centering each glyph's ink.
            let scale = min(1, max(1, bounds.height - 2 * keyScale) / max(1, metrics.inkHeight),
                            max(1, bounds.width - 2 * keyScale) / max(1, glyph.inkWidth))
            label.bounds = CGRect(x: 0, y: 0, width: glyph.width,
                                  height: max(bounds.height, metrics.height))
            label.center = CGPoint(x: bounds.midX - glyph.horizontalOffset * scale,
                                   y: bounds.midY + metrics.offset * scale)
            label.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        if let face = emojiShortcut {
            let side = min(15 * keyScale, bounds.width * 0.5, bounds.height * 0.32)
            let top = (bounds.height - side) * 0.22
            face.frame = CGRect(x: bounds.midX - side / 2, y: top, width: side, height: side)
            let textTop = face.frame.maxY
            label.frame = CGRect(x: 0, y: textTop, width: bounds.width, height: bounds.height - textTop)
        }
        if let hint = alternativeHint, let metrics = hintMetrics, var main = hintedKeyMetrics {
            // UILabel's intrinsic size can omit Myanmar fallback ascenders.
            // Fit the actual ink, keeping the main glyph below the hint.
            let inset = 2 * keyScale
            let usesSideHint = numberLabelMetrics != nil || bounds.height < 36 * keyScale
            let scale = min(1, max(0, bounds.width - 2 * inset) / max(1, metrics.width),
                            min(15 * keyScale, bounds.height * (usesSideHint ? 0.22 : 0.32)) / max(1, metrics.inkHeight))
            let hintHeight = metrics.inkHeight * scale
            hint.bounds = CGRect(x: 0, y: 0, width: metrics.width, height: metrics.height)
            hint.center = CGPoint(x: bounds.maxX - inset - metrics.width * scale / 2,
                                  y: inset + hintHeight / 2 + metrics.offset * scale)
            hint.transform = CGAffineTransform(scaleX: scale, y: scale)
            if let numbers = numberLabelMetrics {
                main.height = numbers.height
                main.inkHeight = numbers.inkHeight
                main.offset = numbers.offset
            }
            // Wide, short keys and number rows have room beside the hint.
            // Preserve their main-label size instead of squeezing two rows in.
            let top = usesSideHint ? keyScale : inset + hintHeight + keyScale
            let availableHeight = max(0, bounds.height - top - keyScale)
            let availableWidth = usesSideHint ? max(0, bounds.width - metrics.width * scale - inset - keyScale) : bounds.width
            let mainScale = min(1, availableWidth / max(1, main.width), availableHeight / max(1, main.inkHeight))
            label.transform = .identity
            label.bounds = CGRect(x: 0, y: 0, width: main.width, height: main.height)
            label.center = CGPoint(x: availableWidth / 2, y: top + availableHeight / 2 + main.offset * mainScale)
            label.transform = CGAffineTransform(scaleX: mainScale, y: mainScale)
        }
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }
}

/// One keycap on touch-down or a brief hold, then a grid on a longer hold.
final class KeyPopup: UIView {
    private weak var source: KeyButton?
    private var options: [String] = []
    private var labels: [UILabel] = []
    private var holdStart: CGPoint?
    private var holdPoint: CGPoint?
    private var expansionTimer: Timer?
    private var sourceFrame = CGRect.zero
    private var boardBounds = CGRect.zero
    private var defaultIndex = 0
    private var selected = 0
    private var columns = 1
    private var originalRows = 0
    private var rowCount = 1
    private var cell = CGSize.zero

    var isChoosingAlternate: Bool { holdStart != nil }
    func isChoosingAlternate(for key: KeyButton) -> Bool { source === key && isChoosingAlternate }
    var selectedAlternate: String? { isChoosingAlternate ? options[selected] : nil }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        backgroundColor = KeyColors.letter
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        layer.shadowOpacity = 0.23
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func showAlternates(_ letter: LetterKey, for key: KeyButton, in board: UIView,
                        start: CGPoint, expansionDelay: TimeInterval) {
        guard letter.alternatives.indices.contains(letter.defaultIndex) else { return }
        show([letter.alternatives[letter.defaultIndex]], for: key, in: board, start: start)
        guard isChoosingAlternate(for: key), letter.alternatives.count > 1 else { return }
        let timer = Timer(timeInterval: expansionDelay, repeats: false) { [weak self, weak key, weak board] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let key, let board else { self.dismiss(); return }
                guard self.isChoosingAlternate(for: key) else { return }
                guard self.sourceGeometryIsCurrent else { self.dismiss(); return }
                let point = self.holdPoint ?? start
                self.show(letter.alternatives, for: key, in: board, defaultIndex: letter.defaultIndex, start: start)
                self.track(point)
            }
        }
        expansionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func show(_ values: [String], for key: KeyButton, in board: UIView,
              defaultIndex: Int = 0, start: CGPoint? = nil, symbol: UIImage? = nil) {
        expansionTimer?.invalidate()
        expansionTimer = nil
        let keyFrame = key.convert(key.bounds, to: board)
        let availableWidth = board.bounds.width - 4
        guard availableWidth > 0, values.indices.contains(defaultIndex) else { return }
        overrideUserInterfaceStyle = key.traitCollection.userInterfaceStyle
        source = key
        sourceFrame = keyFrame
        boardBounds = board.bounds
        options = values
        holdStart = start
        holdPoint = start
        let isCharacterHold = start != nil && symbol == nil
        backgroundColor = isCharacterHold ? key.palette.alternate : key.palette.letter
        layer.shadowRadius = isCharacterHold ? 4 : 2
        layer.shadowOffset = CGSize(width: 0, height: isCharacterHold ? 3 : 1)
        self.defaultIndex = defaultIndex
        selected = defaultIndex
        cell = CGSize(width: min(availableWidth, min(60, max(51, keyFrame.width + 14))),
                      height: min(48, keyFrame.height + 6))
        let originalGrid = start == nil || values.count == 1 ? nil : key.letter?.originalHoldGrid
        let preferredColumns = originalGrid?.columns ?? (values.count > 4 ? (values.count + 1) / 2 : values.count)
        columns = min(preferredColumns, max(1, Int(availableWidth / cell.width)))
        rowCount = (values.count + columns - 1) / columns
        originalRows = originalGrid.map { ($0.count + columns - 1) / columns } ?? 0
        let size = CGSize(width: CGFloat(columns) * cell.width, height: CGFloat(rowCount) * cell.height)
        let alignedX = keyFrame.midX - (CGFloat(selected % columns) + 0.5) * cell.width
        let x = min(max(2, alignedX), board.bounds.width - size.width - 2)
        layer.removeAllAnimations()
        frame = CGRect(origin: CGPoint(x: x, y: max(2, keyFrame.minY - size.height - 2)), size: size)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        for (index, value) in values.enumerated() {
            if index == labels.count {
                let label = UILabel()
                label.textAlignment = .center
                label.adjustsFontSizeToFitWidth = true
                label.minimumScaleFactor = 0.6
                label.textColor = KeyColors.ink
                label.layer.cornerRadius = layer.cornerRadius
                label.layer.cornerCurve = .continuous
                label.clipsToBounds = true
                addSubview(label)
                labels.append(label)
            }
            let label = labels[index]
            label.frame = CGRect(x: CGFloat(index % columns) * cell.width,
                                 y: CGFloat(menuRow(index / columns)) * cell.height, width: cell.width, height: cell.height)
            label.font = KeyButton.labelFont(for: value, size: 31)
            if let symbol {
                let attachment = NSTextAttachment(image: symbol)
                attachment.bounds = CGRect(origin: CGPoint(x: 0, y: label.font.descender), size: symbol.size)
                label.attributedText = NSAttributedString(attachment: attachment)
            } else {
                label.text = LetterKey.label(for: value)
            }
            label.isHidden = false
            label.backgroundColor = index == selected && values.count > 1 ? key.palette.selection : .clear
        }
        for label in labels.dropFirst(values.count) { label.isHidden = true }
        alpha = 1
        board.addSubview(self)
    }

    // Place added rows above the captured menu, preserving order within both groups.
    private func menuRow(_ row: Int) -> Int {
        (row + rowCount - originalRows) % rowCount
    }

    private var sourceGeometryIsCurrent: Bool {
        guard let source, let board = superview, source.isDescendant(of: board) else { return false }
        return board.bounds == boardBounds && source.convert(source.bounds, to: board) == sourceFrame
    }

    func track(_ point: CGPoint) {
        guard let holdStart else { return }
        guard sourceGeometryIsCurrent else { dismiss(); return }
        holdPoint = point
        let local = convert(point, from: superview)
        let column = max(0, min(columns - 1, Int(floor(local.x / cell.width))))
        let row = max(0, min(rowCount - 1, Int(floor(local.y / cell.height))))
        // The board's top edge can push the popup down over the source key.
        // Horizontal drags from anywhere on that key still use its original row.
        let optionRow = originalRows > 0 && abs(point.y - holdStart.y) < 8
            ? defaultIndex / columns : (row + originalRows) % rowCount
        // Lifting in place chooses the default even if the popup was clamped at an edge.
        let next = hypot(point.x - holdStart.x, point.y - holdStart.y) < 8
            ? defaultIndex : min(options.count - 1, optionRow * columns + column)
        guard next != selected else { return }
        labels[selected].backgroundColor = .clear
        selected = next
        labels[next].backgroundColor = source?.palette.selection
    }

    func release(_ key: KeyButton) {
        guard source === key, !isChoosingAlternate else { return }
        source = nil
        if UIAccessibility.isReduceMotionEnabled { dismiss(); return }
        UIView.animate(withDuration: 0.09, animations: { self.alpha = 0 }) { finished in
            if finished && self.source == nil { self.removeFromSuperview() }
        }
    }

    func dismiss() {
        expansionTimer?.invalidate()
        expansionTimer = nil
        source = nil
        holdStart = nil
        holdPoint = nil
        layer.removeAllAnimations()
        removeFromSuperview()
    }
}
