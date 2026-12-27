#if canImport(UIKit)
import UIKit

struct GlyphMetrics {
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
        // UILabel centers the typographic advance. Reserve overhang on both
        // sides before scaling so large Myanmar glyphs retain their edges.
        let overhang = max(0, -ink.minX, ink.maxX - width)
        self.width = ceil(width + 2 * overhang)
        inkWidth = ink.width
        horizontalOffset = ink.midX - width / 2
        height = ceil(max(font.lineHeight, ascent + descent + leading, ink.height))
        inkHeight = ink.height
        offset = ink.midY - (font.ascender + font.descender) / 2
    }
}

/// Use the same ink bounds, shared baseline and hint placement for drawing and
/// sizing. Only measure the regular ten-key row, independent of Shift and symbols.
@MainActor
enum KeyLabelFit {
    private static let repertoire = (KeyboardLayout.base.flatMap { $0 }
        + KeyboardLayout.shifted.flatMap { $0 } + KeyboardLayout.topShift
        + Set(KeyboardLayout.paOTones.values).union(KeyboardLayout.taAngTones.values)
            .union(KeyboardLayout.taAngKeys.values)
            .map { LetterKey.label(for: $0) }).joined(separator: " ")
    private static var references: [CGFloat: GlyphMetrics] = [:]

    static func reference(_ font: UIFont) -> GlyphMetrics {
        if let cached = references[font.pointSize] { return cached }
        let value = GlyphMetrics(repertoire, font: font)
        references[font.pointSize] = value
        return value
    }

    nonisolated static func isMyanmar(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            (0x1000...0x109F).contains($0.value) || (0xA9E0...0xA9FF).contains($0.value) ||
                (0xAA60...0xAA7F).contains($0.value)
        }
    }

    static func font(my: Bool, percent: Int, scale: CGFloat) -> UIFont {
        let size = (my ? 24 : 23) * scale * CGFloat(percent) / 100
        return .systemFont(ofSize: my ? size.rounded() : size)
    }

    // Measure each set once per size. Use the widest advance and the combined
    // vertical bounds so both cases share a baseline, even on compact keys.
    private static let englishKeys = [false, true].flatMap {
        KeyboardLayout.letters(.english, shift: $0).flatMap { $0 }
    }
    private static var englishHints: (CGFloat, GlyphMetrics)?
    private static var englishLetters: (CGFloat, GlyphMetrics)?

    private static func sharedMetrics(_ samples: [String], font: UIFont) -> GlyphMetrics {
        var widest = samples.map { GlyphMetrics($0, font: font) }.max { $0.width < $1.width }!
        let line = GlyphMetrics(samples.joined(separator: " "), font: font)
        widest.height = line.height
        widest.inkHeight = line.inkHeight
        widest.offset = line.offset
        return widest
    }

    static func englishHintMetrics(_ scale: CGFloat) -> GlyphMetrics {
        if let (size, metrics) = englishHints, size == scale { return metrics }
        let hints = englishKeys.compactMap { $0.alternatives.first }
        let value = sharedMetrics(hints, font: .systemFont(ofSize: 10 * scale))
        englishHints = (scale, value)
        return value
    }

    static func englishLetterMetrics(_ font: UIFont) -> GlyphMetrics {
        if let (size, metrics) = englishLetters, size == font.pointSize { return metrics }
        let value = sharedMetrics(englishKeys.map(\.text), font: font)
        englishLetters = (font.pointSize, value)
        return value
    }

    // Anchor the baseline before fitting individual wide letters or tall marks.
    // Core Text measures upward from the baseline, UIKit downward from the top.
    struct Burmese {
        let scale: CGFloat
        let center: CGPoint

        init(size: CGSize, keyScale: CGFloat, font: UIFont, reference: GlyphMetrics,
             glyph: GlyphMetrics, hint: Hint?) {
            let fontCenter = (font.ascender + font.descender) / 2
            let rowScale = min(1, max(1, size.height - 2 * keyScale) / max(1, reference.inkHeight))
            let baseline = size.height / 2 + (fontCenter + reference.offset) * rowScale
            let ascent = fontCenter + glyph.offset + glyph.inkHeight / 2
            let descent = glyph.inkHeight - ascent
            let width = max(1, size.width - 2 * keyScale) / max(1, glyph.inkWidth)
            // Other Myanmar layouts can extend past the Burmese reference.
            let top = max(1, baseline - keyScale) / max(1, ascent)
            let bottom = max(1, size.height - keyScale - baseline) / max(1, descent)
            let clearance = hint?.clearance(halfWidth: glyph.inkWidth / 2, ascent: ascent,
                                             baseline: baseline) ?? 1
            scale = min(rowScale, width, top, bottom, clearance)
            center = CGPoint(x: size.width / 2 - glyph.horizontalOffset * scale,
                             y: baseline - fontCenter * scale)
        }
    }

    struct Hint {
        let scale: CGFloat
        let center: CGPoint
        let area: CGRect
        private let corner: CGPoint

        init(size: CGSize, keyScale: CGFloat, metrics: GlyphMetrics, number: Bool = false, letter: Bool = false) {
            let inset = 2 * keyScale
            let side = number || size.height < 36 * keyScale
            let heightLimit = letter ? 0.20 : (side ? 0.22 : 0.32)
            scale = min(1, max(0, size.width - 2 * inset) / max(1, metrics.width),
                        min(15 * keyScale, size.height * heightLimit) / max(1, metrics.inkHeight))
            let height = metrics.inkHeight * scale
            center = CGPoint(x: size.width - inset - metrics.width * scale / 2,
                             y: inset + height / 2 + metrics.offset * scale)
            let top = side ? keyScale : inset + height + keyScale
            let width = side ? max(0, size.width - metrics.width * scale - inset - keyScale) : size.width
            area = CGRect(x: 0, y: top, width: width, height: max(0, size.height - top - keyScale))
            corner = CGPoint(x: size.width / 2 - inset - metrics.width * scale - keyScale,
                             y: inset + height + keyScale)
        }

        // A centered letter can clear the hint either beside it or below it.
        func clearance(halfWidth: CGFloat, ascent: CGFloat, baseline: CGFloat) -> CGFloat {
            max(0, corner.x / max(1, halfWidth), (baseline - corner.y) / max(1, ascent))
        }

        func mainScale(_ main: GlyphMetrics) -> CGFloat {
            min(1, area.width / max(1, main.width), area.height / max(1, main.inkHeight))
        }
    }

    static func englishScale(_ size: CGSize, _ keyScale: CGFloat, _ main: GlyphMetrics) -> CGFloat {
        let hint = Hint(size: size, keyScale: keyScale, metrics: englishHintMetrics(keyScale), letter: true)
        let aboveCenter = main.inkHeight / 2 + main.offset
        return min(1, size.width / main.width, size.height / main.height,
                   hint.clearance(halfWidth: main.width / 2, ascent: aboveCenter, baseline: size.height / 2))
    }

    static func maximum(_ setting: KeyboardAdjustment, key: CGSize, scale: CGFloat, hints: Bool) -> Int {
        guard setting != .height, key.width > 0, key.height > 0 else { return 150 }
        let my = setting == .burmeseLabels
        let row = KeyboardLayout.letters(my ? .burmese : .english, shift: false)[my ? 1 : 0]
        let face = font(my: my, percent: 150, scale: scale)
        if hints && !my {
            let factor = englishScale(key, scale, englishLetterMetrics(face))
            return max(75, Int((30 * factor).rounded()) * 5)
        }
        let capacities = row.map { letter -> CGFloat in
            let glyph = GlyphMetrics(LetterKey.label(for: letter.text), font: face)
            var hint: Hint?
            if hints, letter.alternatives.indices.contains(letter.defaultIndex) {
                let metrics = GlyphMetrics(LetterKey.label(for: letter.alternatives[letter.defaultIndex]),
                                           font: .systemFont(ofSize: 10 * scale))
                hint = Hint(size: key, keyScale: scale, metrics: metrics, letter: true)
            }
            if my { return Burmese(size: key, keyScale: scale, font: face, reference: reference(face),
                                   glyph: glyph, hint: hint).scale }
            return min(1, key.height / face.lineHeight, key.width / glyph.width)
        }.sorted()
        // Measure once at the upper bound. The middle pair avoids letting a
        // single wide letter set the ceiling. Snap to the nearest five points.
        let middle = capacities.count / 2
        let typical = (capacities[middle - 1] + capacities[middle]) / 2
        return max(75, Int((30 * typical).rounded()) * 5)
    }
}

/// Shared by the inline Settings row and the keyboard's live preview.
final class KeyboardSizeControl: PercentControl {
    let setting: KeyboardAdjustment
    private var lastKey = CGSize.zero
    private var lastScale: CGFloat = 0
    private var lastHints = false

    func fit(key: CGSize, scale: CGFloat, hints: Bool) {
        guard setting != .height, key.width > 0, key.height > 0,
              lastKey != key || lastScale != scale || lastHints != hints else { return }
        lastKey = key
        lastScale = scale
        lastHints = hints
        let limit = KeyLabelFit.maximum(setting, key: key, scale: scale, hints: hints)
        slider.maximumValue = Float(limit)
        slider.isEnabled = limit > 75
        display()
    }


    init(_ setting: KeyboardAdjustment, percent: Int) {
        self.setting = setting
        super.init(identifier: setting.identifier, title: setting.title, percent: percent,
                   range: 75...150, resetValue: 100)
    }

    required init(coder: NSCoder) { fatalError("Programmatic view") }
}

class PercentControl: UIStackView {
    // UISlider's default VoiceOver increment depends on its range and can skip steps.
    private final class StepSlider: UISlider {
        override func accessibilityIncrement() { adjust(by: 5) }
        override func accessibilityDecrement() { adjust(by: -5) }

        private func adjust(by step: Float) {
            guard isEnabled else { return }
            let next = min(maximumValue, max(minimumValue, value + step))
            guard next != value else { return }
            value = next
            sendActions(for: .valueChanged)
        }
    }

    fileprivate let slider: UISlider = StepSlider()
    private let valueLabel = UILabel()
    var changed: ((Int) -> Void)?
    private var preferred: Int
    private var unit = "%"
    var onReset: (() -> Void)?

    func configure(value: Int, range: ClosedRange<Int>, unit: String = "%", enabled: Bool = true) {
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        slider.isEnabled = enabled && range.lowerBound < range.upperBound
        self.unit = unit
        preferred = value
        display()
    }

    init(identifier: String, title: String, percent: Int, range: ClosedRange<Int>,
         resetValue: Int, enabled: Bool = true) {
        preferred = percent
        super.init(frame: .zero)
        alignment = .center
        spacing = 10
        slider.isEnabled = enabled
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        slider.accessibilityIdentifier = identifier
        slider.accessibilityLabel = title
        slider.addTarget(self, action: #selector(slide), for: [.valueChanged, .touchUpInside, .touchUpOutside, .touchCancel])
        slider.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapTrack)))
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        valueLabel.textAlignment = .right
        valueLabel.isAccessibilityElement = false
        valueLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let reset = UIButton(type: .system)
        reset.isEnabled = enabled
        reset.setTitle("Reset", for: .normal)
        reset.addAction(UIAction { [weak self] _ in
            if let onReset = self?.onReset { onReset() }
            else { self?.update(resetValue) }
        }, for: .touchUpInside)
        reset.widthAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        reset.heightAnchor.constraint(equalToConstant: 44).isActive = true
        addArrangedSubview(slider)
        addArrangedSubview(valueLabel)
        addArrangedSubview(reset)
        display()
    }

    required init(coder: NSCoder) { fatalError("Programmatic view") }

    @objc private func slide() {
        let value = Int((slider.value / 5).rounded()) * 5
        if value == min(preferred, Int(slider.maximumValue)) { display() }
        else { update(value) }
    }

    // A short track leaves very little travel per step. Allow a direct tap
    // anywhere on the track without changing the native drag gesture.
    @objc private func tapTrack(_ tap: UITapGestureRecognizer) {
        guard slider.isEnabled else { return }
        let track = slider.trackRect(forBounds: slider.bounds)
        func center(_ value: Float) -> CGFloat {
            slider.thumbRect(forBounds: slider.bounds, trackRect: track, value: value).midX
        }
        let start = center(slider.minimumValue)
        let end = center(slider.maximumValue)
        guard start != end else { return }
        let fraction = min(1, max(0, (tap.location(in: slider).x - start) / (end - start)))
        slider.value = slider.minimumValue + Float(fraction) * (slider.maximumValue - slider.minimumValue)
        slide()
    }

    private func update(_ percent: Int) {
        preferred = percent
        display()
        changed?(percent)
    }

    // Layout changes constrain the thumb without overwriting a larger preference.
    fileprivate func display() {
        let percent = max(Int(slider.minimumValue), min(preferred, Int(slider.maximumValue)))
        // Changing the thumb under the finger can move the tracking origin.
        // Preview the rounded value continuously, then snap the thumb on release.
        if !slider.isTracking { slider.value = Float(percent) }
        let value = "\(percent)\(unit)"
        slider.accessibilityValue = value
        valueLabel.text = value
    }
}
#endif
