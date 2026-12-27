import CoreImage
import UIKit
import XCTest

#if targetEnvironment(simulator)
@MainActor
final class KeyAppearanceTests: XCTestCase {
    func testRebuiltKeysReceiveSizingEvenAtTheSameHeight() throws {
        let area = TypingKeyArea()
        let first = KeyButton(title: "က", labelPercent: 120)
        let initialLabel = first.subviews.compactMap { $0 as? UILabel }.first { $0.text == "က" }
        XCTAssertEqual(initialLabel?.font.pointSize, KeyLabelFit.font(my: true, percent: 120, scale: 1).pointSize)
        area.keys = [first]
        area.updateSizing(scale: 1.2, labelPercent: 120)
        let replacement = KeyButton(title: "ခ")
        area.keys = [replacement]
        area.updateSizing(scale: 1.2, labelPercent: 120)
        XCTAssertEqual(replacement.keyScale, first.keyScale)
        XCTAssertEqual(replacement.keyScale, 1.2)
        area.updateSizing(scale: 1.2, labelPercent: 90)
        let label = replacement.subviews.compactMap { $0 as? UILabel }.first { $0.text == "ခ" }
        XCTAssertEqual(label?.font.pointSize, KeyLabelFit.font(my: true, percent: 90, scale: 1.2).pointSize)

        // The switcher starts at default size, then resizes with the tablet.
        let system = KeyButton(title: "Next keyboard", symbol: "globe", modifier: true)
        let language = KeyButton(title: "Switch to English", symbol: "globe", modifier: true, symbolSize: 20)
        language.showsLanguageBadge = true
        area.keys = [system, language]
        area.updateSizing(scale: 1, labelPercent: 100)
        let badge = try XCTUnwrap(language.image(for: .normal))
        XCTAssertFalse(badge.isSymbolImage)
        XCTAssertEqual(badge.renderingMode, .alwaysTemplate)
        area.updateSizing(scale: 1.2, labelPercent: 100)
        XCTAssertGreaterThan(try XCTUnwrap(language.image(for: .normal)).size.width, badge.size.width)
        XCTAssertTrue(try XCTUnwrap(system.image(for: .normal)).isSymbolImage)
    }

    func testTapsNearMiddleOfEnglishRowGapReachNearestKey() {
        let area = TypingKeyArea(frame: CGRect(x: 0, y: 0, width: 80, height: 120))
        let upper = KeyButton(title: "q")
        let lower = KeyButton(title: "a")
        let gap = KeyboardSizing.LetterRows(.english, numberRow: false).gap
        upper.frame = CGRect(x: 0, y: 0, width: 40, height: 50)
        lower.frame = upper.frame.offsetBy(dx: 20, dy: upper.bounds.height + gap)
        area.keys = [upper, lower]
        for key in area.keys {
            key.rowSpacing = gap
            area.addSubview(key)
        }
        // Both expanded targets cover the middle due to pixel rounding.
        let middle = upper.frame.maxY + gap / 2
        XCTAssertTrue(area.hitTest(CGPoint(x: 30, y: middle - 0.25), with: nil) === upper)
        XCTAssertTrue(area.hitTest(CGPoint(x: 30, y: middle + 0.25), with: nil) === lower)
    }

    // These private functions are confined to simulator tests. Shipping targets
    // use only the public UIAccessibility APIs to read the user's preference.
    private func withButtonShapes(_ body: (_ setEnabled: (Bool) -> Void) throws -> Void) throws {
        let library = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        defer { dlclose(library) }
        let symbol = try XCTUnwrap(dlsym(library, "_AXSSetButtonShapesEnabled"))
        let setEnabled = unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)
        let keySymbol = try XCTUnwrap(dlsym(library, "kAXSButtonShapesEnabledPreference"))
        let key = keySymbol.assumingMemoryBound(to: CFString.self).pointee
        let domain = "com.apple.Accessibility" as CFString
        let previousValue = CFPreferencesCopyAppValue(key, domain)
        let originallyEnabled = UIAccessibility.buttonShapesEnabled
        defer {
            setEnabled(originallyEnabled ? 1 : 0)
            CFPreferencesSetAppValue(key, previousValue, domain)
            CFPreferencesAppSynchronize(domain)
            NotificationCenter.default.post(name: UIAccessibility.buttonShapesEnabledStatusDidChangeNotification, object: nil)
        }
        try body { enabled in
            setEnabled(enabled ? 1 : 0)
            XCTAssertEqual(UIAccessibility.buttonShapesEnabled, enabled)
            NotificationCenter.default.post(name: UIAccessibility.buttonShapesEnabledStatusDidChangeNotification, object: nil)
        }
    }

    func testHapticSliderAccessibilityStepsAndReset() throws {
        let control = PercentControl(identifier: "strength", title: "Strength", percent: 65,
                                     range: 10...100, resetValue: 65)
        let slider = try XCTUnwrap(control.arrangedSubviews.first as? UISlider)
        let reset = try XCTUnwrap(control.arrangedSubviews.last as? UIButton)
        var values: [Int] = []
        control.changed = { values.append($0) }
        slider.accessibilityIncrement()
        slider.accessibilityIncrement()
        slider.accessibilityDecrement()
        reset.sendActions(for: .touchUpInside)
        XCTAssertEqual(values, [70, 75, 70, 65])
    }

    func testLabelRangeTracksKeySpaceAndRetainsThePreferredSize() throws {
        let compact = CGSize(width: 30, height: 26)
        let phone = CGSize(width: 35, height: 42)
        let large = CGSize(width: 80, height: 70)
        let control = KeyboardSizeControl(.burmeseLabels, percent: 145)
        let slider = try XCTUnwrap(control.arrangedSubviews.first as? UISlider)
        var saved: [Int] = []
        control.changed = { saved.append($0) }
        control.fit(key: phone, scale: 1, hints: false)
        let normal = slider.maximumValue
        XCTAssertTrue((100..<150).contains(Int(normal)))
        XCTAssertEqual(Int(normal) % 5, 0)
        XCTAssertEqual(slider.value, normal)
        control.fit(key: compact, scale: 1, hints: false)
        XCTAssertLessThan(slider.maximumValue, normal)
        control.fit(key: large, scale: 1, hints: false)
        XCTAssertEqual(slider.maximumValue, 150)
        XCTAssertEqual(slider.value, 145)
        XCTAssertTrue(saved.isEmpty)
        control.fit(key: compact, scale: 1, hints: true)
        XCTAssertLessThan(slider.maximumValue, normal)
        let reset = try XCTUnwrap(control.arrangedSubviews.last as? UIButton)
        reset.sendActions(for: .touchUpInside)
        XCTAssertEqual(saved, [100])
        control.fit(key: phone, scale: 1, hints: false)
        XCTAssertEqual(slider.value, 100)
        XCTAssertEqual(KeyLabelFit.maximum(.height, key: compact, scale: 1, hints: true), 150)
        XCTAssertEqual(KeyLabelFit.maximum(.englishLabels, key: phone, scale: 1, hints: false), 150)
        XCTAssertLessThan(KeyLabelFit.maximum(.englishLabels, key: compact, scale: 1, hints: false), 150)
    }

    func testBorderlessThemeKeepsOnlySpaceCappedAndPreservesContrastAndButtonShapes() throws {
        func contrast(_ fill: UIColor, _ ink: UIColor?) -> CGFloat {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            XCTAssertTrue(fill.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            func linear(_ value: CGFloat) -> CGFloat {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
            return ink == .black ? (luminance + 0.05) / 0.05 : 1.05 / (luminance + 0.05)
        }
        let key = KeyButton(title: "က")
        key.setAlternativeHint("ဥ")
        try withButtonShapes { setEnabled in
            for rgb: UInt32 in [0x000000, 0xFFFFFF, 0xFF0000, 0x0000FF, 0x757575, 0x767676] {
                var theme = CustomColorTheme(rgb: rgb, showsKeycaps: false, keyStyle: .light)
                let palette = theme.palette
                for surface in [palette.canvas, palette.letter, palette.pressed] {
                    XCTAssertGreaterThanOrEqual(contrast(surface, palette.customInk), 4.5)
                }
                key.palette = palette
                key.overrideUserInterfaceStyle = theme.usesLightKeys ? .light : .dark
                for role in [KeyboardPalette.Surface.letter, .modifier, .accent] {
                    key.surface = role
                    setEnabled(false)
                    XCTAssertEqual(key.backgroundColor, .clear)
                    XCTAssertEqual(key.layer.shadowOpacity, 0)
                    XCTAssertEqual(key.layer.borderWidth, 0)
                    setEnabled(true)
                    XCTAssertEqual(key.layer.borderWidth, 1)
                    key.isHighlighted = true
                    XCTAssertEqual(key.backgroundColor, palette.pressed)
                    key.isHighlighted = false
                    XCTAssertEqual(key.backgroundColor, .clear)
                }
                XCTAssertTrue(key.subviews.compactMap { $0 as? UILabel }.allSatisfy { $0.textColor == palette.customInk })
                XCTAssertEqual(key.accessibilityValue, "Hold for ဥ")
                key.surface = .space
                let spaceFill = palette.pressed.withAlphaComponent(0.24)
                XCTAssertEqual(key.backgroundColor, spaceFill)
                XCTAssertEqual(key.layer.shadowOpacity, 0)
                key.isHighlighted = true
                XCTAssertEqual(key.backgroundColor, palette.pressed)
                key.isHighlighted = false
                XCTAssertEqual(key.backgroundColor, spaceFill)
                XCTAssertEqual(key.layer.borderWidth, 0)
                theme.showsKeycaps = true
                for style in CustomColorTheme.KeyStyle.allCases {
                    theme.keyStyle = style
                    let capped = theme.palette
                    for surface in [capped.letter, capped.modifier, capped.accent, capped.pressed] {
                        XCTAssertGreaterThanOrEqual(contrast(surface, capped.customInk), 4.5)
                    }
                    key.palette = capped
                    key.surface = .space
                    XCTAssertEqual(key.backgroundColor, capped.letter)
                    key.surface = .letter
                    XCTAssertEqual(key.backgroundColor, capped.letter)
                    key.surface = .modifier
                    XCTAssertEqual(key.backgroundColor, capped.modifier)
                    key.surface = .accent
                    XCTAssertEqual(key.backgroundColor, capped.accent)
                    if style == .light { XCTAssertEqual(capped.customInk, .black) }
                    if style == .dark { XCTAssertEqual(capped.customInk, .white) }
                }
            }
        }
    }

    func testTransparentCommandsKeepAnAccessibleShape() throws {
        try withButtonShapes { setEnabled in
            setEnabled(false)
            let key = KeyButton(title: "Done", modifier: true)
            key.surface = .transparent
            XCTAssertEqual(key.layer.borderWidth, 0)
            setEnabled(true)
            XCTAssertEqual(key.layer.borderWidth, 1)
            for style in [UIUserInterfaceStyle.light, .dark] {
                key.overrideUserInterfaceStyle = style
                key.traitCollectionDidChange(nil)
                XCTAssertEqual(key.layer.borderColor, KeyColors.ink.resolvedColor(with: key.traitCollection).cgColor)
            }
            key.isHighlighted = true
            XCTAssertEqual(key.layer.borderWidth, 1)
            key.surface = .letter
            XCTAssertEqual(key.layer.borderWidth, 0)
            key.surface = .transparent
            XCTAssertEqual(key.layer.borderWidth, 1)
            setEnabled(false)
            XCTAssertEqual(key.layer.borderWidth, 0)
        }
    }
}
#endif
