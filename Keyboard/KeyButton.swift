import CoreText
import UIKit

/// Only the gaps between typing keys need additional hit testing. UIKit handles
/// ordinary key hits, toolbar controls and gesture recognizers as usual.
final class TypingKeyArea: UIStackView {
    var keys: [KeyButton] = [] {
        didSet { appliedSizing = nil }
    }
    private var appliedSizing: (scale: CGFloat, labels: Int)?

    func updateSizing(scale: CGFloat, labelPercent: Int) {
        // UIKit can negotiate the same height several times during a switch.
        guard appliedSizing?.scale != scale || appliedSizing?.labels != labelPercent else { return }
        for key in keys { key.updateSizing(scale: scale, labelPercent: labelPercent) }
        appliedSizing = (scale, labelPercent)
    }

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
    var rowSpacing = KeyboardSizing.rowSpacing

    // Half a screen point covers rounding between neighboring key frames.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -KeyboardSizing.columnSpacing / 2 - 0.5, dy: -rowSpacing / 2 - 0.5).contains(point)
    }

    var letter: LetterKey?
    // Keycaps already provide a visible button shape. A separate label keeps
    // UIKit's Button Shapes decoration from underlining the character itself.
    private let keyLabel = UILabel()
    var keyTitle: String? { keyLabel.text }
    private let modifier: Bool
    private let symbolSize: CGFloat
    private(set) var keyScale: CGFloat = 1
    private var labelPercent = 100
    private var numberLabelMetrics: (height: CGFloat, offset: CGFloat, inkHeight: CGFloat)?
    private var characterLabelMetrics: GlyphMetrics?
    private var characterGlyphMetrics: GlyphMetrics?
    private var emojiShortcut: UIImageView?
    var showsLanguageBadge = false
    private static var languageIcon: (scale: CGFloat, image: UIImage)?
    private var commaMetrics: GlyphMetrics?
    private var alternativeHint: UILabel?
    private var hintMetrics: GlyphMetrics?
    private var hintedKeyMetrics: GlyphMetrics?
    private var reservesAlternateHintSpace = false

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

    init(title: String, symbol: String? = nil, modifier: Bool = false, symbolSize: CGFloat = 17,
         labelPercent: Int = 100) {
        surface = modifier ? .modifier : .letter
        self.modifier = modifier
        self.symbolSize = symbolSize
        self.labelPercent = labelPercent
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
            setPreferredSymbolConfiguration(.init(pointSize: symbolSize, weight: .medium), forImageIn: .normal)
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
        let title = keyTitle ?? ""
        keyLabel.font = modifier ? Self.labelFont(for: title, size: 16 * keyScale, myanmarScale: 0.91)
            : KeyLabelFit.font(my: KeyLabelFit.isMyanmar(title), percent: labelPercent, scale: keyScale)
        updatePrimaryLabelMetrics()
    }

    func updateSizing(scale: CGFloat, labelPercent: Int = 100) {
        // A rebuilt key starts at 1× even on iPad. Wait for the actual scale
        // before drawing the badge so switching layers reuses the cached image.
        if showsLanguageBadge { updateLanguageBadge(scale: scale) }
        guard keyScale != scale || self.labelPercent != labelPercent else { return }
        keyScale = scale
        self.labelPercent = labelPercent
        updatePrimaryFont()
        setPreferredSymbolConfiguration(.init(pointSize: symbolSize * scale, weight: .medium), forImageIn: .normal)
        if let face = emojiShortcut {
            face.image = UIImage(systemName: "face.smiling", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 15 * scale, weight: .medium))
        }
        alternativeHint?.font = .systemFont(ofSize: 10 * scale)
        updateHintMetrics()
        setNeedsLayout()
    }

    /// Distinguish the in-app switch from the system globe in the same row.
    private func updateLanguageBadge(scale: CGFloat) {
        if Self.languageIcon?.scale != scale {
            let configuration = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
            guard let globe = UIImage(systemName: "globe", withConfiguration: configuration) else { return }
            let size = CGSize(width: 26 * scale, height: 24 * scale)
            let icon = UIGraphicsImageRenderer(size: size).image { renderer in
                renderer.cgContext.scaleBy(x: scale, y: scale)
                globe.draw(in: CGRect(x: 0, y: 0, width: 22, height: 22))
                // Leave a transparent gap around the mark, even on borderless keys.
                UIBezierPath(roundedRect: CGRect(x: 12.5, y: 14, width: 15, height: 12),
                             cornerRadius: 5).fill(with: .clear, alpha: 1)
                let mark = UIBezierPath()
                for x in [CGFloat(15), 20] {
                    mark.move(to: CGPoint(x: x, y: 23))
                    mark.addLine(to: CGPoint(x: x, y: 18.5))
                    mark.addArc(withCenter: CGPoint(x: x + 2.5, y: 18.5), radius: 2.5,
                                startAngle: .pi, endAngle: 0, clockwise: true)
                    mark.addLine(to: CGPoint(x: x + 5, y: 23))
                }
                mark.lineCapStyle = .round
                mark.lineWidth = 2
                mark.stroke()
            }.withRenderingMode(.alwaysTemplate)
            Self.languageIcon = (scale, icon)
        }
        setImage(Self.languageIcon?.image, for: .normal)
        imageView?.contentMode = .scaleAspectFit
    }

    func showAlternativeHint(_ show: Bool) {
        let reserve = show && letter?.text.count == 1 && letter?.text.first?.isASCII == true
            && letter?.text.first?.isLetter == true
        if reserve != reservesAlternateHintSpace {
            reservesAlternateHintSpace = reserve
            setNeedsLayout()
        }
        guard show, let letter, letter.alternatives.indices.contains(letter.defaultIndex) else {
            setAlternativeHint(nil)
            return
        }
        setAlternativeHint(letter.alternatives[letter.defaultIndex])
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
        // English letters use shared metrics and Myanmar already has its glyph.
        hintedKeyMetrics = reservesAlternateHintSpace ? nil :
            (characterGlyphMetrics ?? GlyphMetrics(keyTitle ?? "", font: keyLabel.font))
    }

    static func labelFont(for text: String, size: CGFloat, myanmarScale: CGFloat = 0.83) -> UIFont {
        // Look at the glyphs so mixed symbol pages keep their Latin sizing.
        let isMyanmar = KeyLabelFit.isMyanmar(text)
        return .systemFont(ofSize: isMyanmar ? (size * myanmarScale).rounded() : size)
    }

    private func updatePrimaryLabelMetrics() {
        characterLabelMetrics = nil
        characterGlyphMetrics = nil
        commaMetrics = nil
        if let title = keyTitle, emojiShortcut != nil, title == "," || title == "၊" {
            commaMetrics = GlyphMetrics(title, font: keyLabel.font)
            return
        }
        if !modifier, let title = keyTitle,
           KeyLabelFit.isMyanmar(title) {
            let font = keyLabel.font!
            characterLabelMetrics = KeyLabelFit.reference(font)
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
        updatePrimaryLabelMetrics()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let label = keyLabel
        label.transform = .identity
        label.frame = bounds
        let myanmarLetter = characterLabelMetrics != nil && numberLabelMetrics == nil
        let hintFit = hintMetrics.map {
            KeyLabelFit.Hint(size: bounds.size, keyScale: keyScale, metrics: $0,
                             number: numberLabelMetrics != nil, letter: myanmarLetter || reservesAlternateHintSpace)
        }
        if let hint = alternativeHint, let hintMetrics, let fit = hintFit {
            hint.bounds = CGRect(x: 0, y: 0, width: hintMetrics.width, height: hintMetrics.height)
            hint.center = fit.center
            hint.transform = CGAffineTransform(scaleX: fit.scale, y: fit.scale)
        }
        if let metrics = numberLabelMetrics {
            let height = max(bounds.height, metrics.height)
            // Fit short landscape keys before expanding the drawing bounds.
            let scale = traitCollection.verticalSizeClass == .compact
                ? min(1, bounds.height / metrics.height)
                : min(1, max(1, bounds.height - 2 * keyScale) / max(1, metrics.inkHeight))
            label.frame = CGRect(x: label.frame.minX, y: (bounds.height - height) / 2 + metrics.offset * scale,
                                 width: label.frame.width, height: height)
            label.transform = CGAffineTransform(scaleX: scale, y: scale)
        } else if let metrics = characterLabelMetrics, let glyph = characterGlyphMetrics {
            let fit = KeyLabelFit.Burmese(size: bounds.size, keyScale: keyScale, font: label.font,
                                         reference: metrics, glyph: glyph, hint: hintFit)
            label.bounds = CGRect(x: 0, y: 0, width: glyph.width,
                                  height: max(bounds.height, metrics.height))
            label.center = fit.center
            label.transform = CGAffineTransform(scaleX: fit.scale, y: fit.scale)
        } else if reservesAlternateHintSpace {
            let main = KeyLabelFit.englishLetterMetrics(label.font)
            let scale = KeyLabelFit.englishScale(bounds.size, keyScale, main)
            label.bounds = CGRect(x: 0, y: 0, width: main.width, height: main.height)
            label.center = CGPoint(x: bounds.midX, y: bounds.midY)
            label.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        if let face = emojiShortcut {
            let side = min(15 * keyScale, bounds.width * 0.5, bounds.height * 0.32)
            if let comma = commaMetrics {
                // Commas sit low on the baseline. Center the visible pair as a unit.
                let gap = min(4.5 * keyScale, bounds.height * 0.115)
                let available = max(1, bounds.height - side - gap - 4 * keyScale)
                let scale = min(1, available / max(1, comma.inkHeight))
                let height = comma.inkHeight * scale
                let top = (bounds.height - side - gap - height) / 2
                face.frame = CGRect(x: bounds.midX - side / 2, y: top, width: side, height: side)
                label.bounds = CGRect(x: 0, y: 0, width: comma.width, height: comma.height)
                label.center = CGPoint(x: bounds.midX - comma.horizontalOffset * scale,
                                       y: face.frame.maxY + gap + height / 2 + comma.offset * scale)
                label.transform = CGAffineTransform(scaleX: scale, y: scale)
            } else {
                let top = (bounds.height - side) * 0.22
                face.frame = CGRect(x: bounds.midX - side / 2, y: top, width: side, height: side)
                let textTop = face.frame.maxY
                label.frame = CGRect(x: 0, y: textTop, width: bounds.width, height: bounds.height - textTop)
            }
        }
        if !modifier, characterLabelMetrics == nil, commaMetrics == nil, alternativeHint == nil,
           !reservesAlternateHintSpace, label.font.lineHeight > label.bounds.height {
            let factor = label.bounds.height / label.font.lineHeight
            label.bounds.size.height = label.font.lineHeight
            label.transform = CGAffineTransform(scaleX: factor, y: factor)
        }
        if !myanmarLetter, !reservesAlternateHintSpace, let fit = hintFit, var main = hintedKeyMetrics {
            if let numbers = numberLabelMetrics {
                main.height = numbers.height
                main.inkHeight = numbers.inkHeight
                main.offset = numbers.offset
            }
            let scale = fit.mainScale(main)
            label.transform = .identity
            label.bounds = CGRect(x: 0, y: 0, width: main.width, height: main.height)
            label.center = CGPoint(x: fit.area.midX, y: fit.area.midY + main.offset * scale)
            label.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }
}

/// One keycap on touch-down or a brief hold, then a grid on a longer hold.
final class KeyPopup: UIView {
    private weak var source: KeyButton?
    private var options: [String] = []
    // The top strip can clip Myanmar descenders and accents above Latin capitals.
    // Move only the ink that would clip, preserving the cell and its hit target.
    private final class ChoiceLabel: UILabel {
        var fitsStrip = false

        override func drawText(in rect: CGRect) {
            guard fitsStrip, let text else {
                return super.drawText(in: rect)
            }
            let glyph = GlyphMetrics(text, font: font)
            let room = max(0, (bounds.height - glyph.inkHeight) / 2 - 2)
            let shift = glyph.offset - min(room, max(-room, glyph.offset))
            super.drawText(in: rect.offsetBy(dx: 0, dy: shift))
        }
    }

    private var labels: [ChoiceLabel] = []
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
        // Extend right-edge strips to the left so existing targets stay nearest the key.
        let leading = values.count > 1 ? key.letter?.leadingHoldChoices ?? 0 : 0
        options = leading == 0 ? values : Array(values.suffix(leading) + values.dropLast(leading))
        holdStart = start
        holdPoint = start
        let isCharacterHold = start != nil && symbol == nil
        backgroundColor = isCharacterHold ? key.palette.alternate : key.palette.letter
        layer.shadowRadius = isCharacterHold ? 4 : 2
        layer.shadowOffset = CGSize(width: 0, height: isCharacterHold ? 3 : 1)
        self.defaultIndex = defaultIndex + leading
        selected = self.defaultIndex
        cell = CGSize(width: min(availableWidth, min(60, max(51, keyFrame.width + 14))),
                      height: min(48, keyFrame.height + 6))
        let originalGrid = start == nil || values.count == 1 ? nil : key.letter?.originalHoldGrid
        let preferredColumns = originalGrid?.columns ?? (values.count > 4 ? (values.count + 1) / 2 : values.count)
        let strip = isCharacterHold && key.letter?.singleRowHold == true
        let span = strip && values.count > 1 ? key.letter?.holdWidthInCells : nil
        if strip {
            // Fit the strip above the source key, using the toolbar on the top row.
            columns = values.count
            cell.width = min(cell.width, availableWidth / CGFloat(span ?? columns))
            cell.height = min(cell.height, max(1, keyFrame.minY - 4))
        } else {
            columns = min(preferredColumns, max(1, Int(availableWidth / cell.width)))
        }
        rowCount = (values.count + columns - 1) / columns
        originalRows = originalGrid.map { ($0.count + columns - 1) / columns } ?? 0
        // Anchor A and O on the previous strip, then share its width with the middle macron.
        let size = CGSize(width: CGFloat(span ?? columns) * cell.width, height: CGFloat(rowCount) * cell.height)
        let alignedX = keyFrame.midX - (CGFloat(selected % columns) + 0.5) * cell.width
        let x = min(max(2, alignedX), board.bounds.width - size.width - 2)
        cell.width = size.width / CGFloat(columns)
        layer.removeAllAnimations()
        frame = CGRect(origin: CGPoint(x: x, y: max(2, keyFrame.minY - size.height - 2)), size: size)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        for (index, value) in options.enumerated() {
            if index == labels.count {
                let label = ChoiceLabel()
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
            label.fitsStrip = strip
            label.frame = CGRect(x: CGFloat(index % columns) * cell.width,
                                 y: CGFloat(menuRow(index / columns)) * cell.height, width: cell.width, height: cell.height)
            let size = strip ? min(31, cell.height * 0.85) : 31
            label.font = KeyButton.labelFont(for: value, size: size)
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

/// UIKit's long-press menu can cover its own trigger in the keyboard extension.
/// Keep each choice above the finger, with Burmese nearest the globe.
final class LanguageMenu: UIControl {
    private let panel = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private var choices = [UIButton]()
    private var dragged = false
    private weak var anchor: UIView?
    private let select: (Int) -> Void

    init(in board: UIView, above key: UIView, titles: [String], selected: Int?, select: @escaping (Int) -> Void) {
        anchor = key
        self.select = select
        super.init(frame: board.bounds)
        accessibilityViewIsModal = true
        isAccessibilityElement = false
        backgroundColor = UIColor.black.withAlphaComponent(0.04)
        addAction(UIAction { [weak self] _ in self?.removeFromSuperview() }, for: .touchUpInside)
        let globe = key.convert(key.bounds, to: board)
        let area = board.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 8, dy: 6)
        let bottom = globe.minY - 14
        let available = bottom - area.minY - 8
        // Keep every language reachable in landscape without scrolling.
        let columns = available < CGFloat(titles.count) * 38 ? 2 : 1
        let rows = (titles.count + columns - 1) / columns
        let height = min(46, max(1, floor(available / CGFloat(rows))))
        let width = min(area.width, columns == 1 ? 204 : 320)
        let cellWidth = (width - 8) / CGFloat(columns)
        let firstCenter = globe.midX - cellWidth / 2 - 4
        let x = min(max(area.minX, firstCenter), area.maxX - width)
        let panelHeight = height * CGFloat(rows) + 8
        let shadow = UIView(frame: CGRect(x: x, y: bottom - panelHeight, width: width, height: panelHeight))
        shadow.layer.shadowOpacity = 0.24
        shadow.layer.shadowRadius = 9
        shadow.layer.shadowOffset = CGSize(width: 0, height: 3)
        shadow.layer.shadowPath = UIBezierPath(roundedRect: shadow.bounds, cornerRadius: 20).cgPath
        addSubview(shadow)
        panel.frame = shadow.bounds
        panel.layer.cornerCurve = .continuous
        panel.layer.cornerRadius = 20
        panel.clipsToBounds = true
        shadow.addSubview(panel)

        for (index, title) in titles.enumerated() {
            let button = UIButton(type: .custom)
            button.frame = CGRect(x: 4 + CGFloat(index / rows) * cellWidth,
                                  y: 4 + CGFloat(rows - 1 - index % rows) * height,
                                  width: cellWidth, height: height)
            button.contentHorizontalAlignment = .leading
            var style = UIButton.Configuration.plain()
            style.title = title
            style.baseForegroundColor = .label
            style.contentInsets = .init(top: 0, leading: 38, bottom: 0, trailing: 8)
            button.configuration = style
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.75
            button.layer.cornerRadius = 16
            button.configurationUpdateHandler = { button in
                button.backgroundColor = button.isHighlighted ? .tertiaryLabel : .clear
            }
            if index == selected {
                button.accessibilityTraits.insert(.selected)
                let check = UIImageView(image: UIImage(systemName: "checkmark"))
                check.tintColor = .label
                check.center = CGPoint(x: 20, y: height / 2)
                button.addSubview(check)
            }
            button.addAction(UIAction { [weak self] _ in self?.choose(index) }, for: .touchUpInside)
            panel.contentView.addSubview(button)
            choices.append(button)
        }
    }

    func present(in board: UIView) {
        board.addSubview(self)
        UIAccessibility.post(notification: .layoutChanged, argument: choices.first)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    private func choose(_ index: Int) {
        guard superview != nil, anchor?.window != nil else { return }
        removeFromSuperview()
        select(index)
    }

    func track(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: panel.contentView)
        let index = choices.firstIndex { $0.frame.contains(point) }
        for (i, button) in choices.enumerated() { button.isHighlighted = i == index }
        if index != nil { dragged = true }
        guard gesture.state == .ended else { return }
        if let index { choose(index) }
        else if dragged || anchor?.point(inside: gesture.location(in: anchor), with: nil) != true {
            // Use the same expanded hit area that accepted the original globe press.
            removeFromSuperview()
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        removeFromSuperview()
        UIAccessibility.post(notification: .layoutChanged, argument: anchor)
        return true
    }
}
