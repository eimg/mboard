import CoreImage
import UIKit
import XCTest

#if targetEnvironment(simulator)
@MainActor
final class KeyAppearanceTests: XCTestCase {
    func testCompactDictationFitsLastBurmeseLineAtLargestTextSize() throws {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 568, height: 320))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let panel = DictationPanel(theme: .system)
        host.view.addSubview(panel)
        panel.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        panel.updateTraitsIfNeeded()
        let height = panel.preferredHeight(typingHeight: 180, compact: true)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            panel.topAnchor.constraint(equalTo: host.view.topAnchor),
            panel.widthAnchor.constraint(equalToConstant: 568),
            panel.heightAnchor.constraint(equalToConstant: height)
        ])
        let draft = String(repeating: "အစည်းအဝေး မှတ်တမ်း ရေးကြမယ်။ ", count: 8)
        panel.show(.init(session: UUID(), phrase: UUID(), phase: .listening, preview: draft, expires: .distantFuture),
                   starting: false, final: nil, pending: false, waveform: nil, canInsert: true)
        host.view.layoutIfNeeded()

        let transcript = try XCTUnwrap(panel.subviews.compactMap { $0 as? UITextView }.first)
        let manager = transcript.layoutManager
        manager.ensureLayout(for: transcript.textContainer)
        guard manager.numberOfGlyphs > 0 else { return XCTFail("Empty transcript at \(transcript.frame) in \(panel.frame)") }
        let line = manager.lineFragmentRect(forGlyphAt: manager.numberOfGlyphs - 1, effectiveRange: nil)
            .offsetBy(dx: 0, dy: transcript.textContainerInset.top)
        XCTAssertGreaterThan(line.height, 36) // Exceeds the former compact reading area.
        XCTAssertGreaterThanOrEqual(line.minY, transcript.bounds.minY - 1)
        XCTAssertLessThanOrEqual(line.maxY, transcript.bounds.maxY + 1)
        XCTAssertLessThanOrEqual(height, 180)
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

    private func pixels(of key: KeyButton) throws -> Data {
        key.setNeedsLayout()
        key.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: key.bounds, format: format).image { context in
            key.layer.render(in: context.cgContext)
        }
        return try XCTUnwrap(image.cgImage?.dataProvider?.data) as Data
    }

    func testThemedSurfaceClipsOnlyItsTopCorners() throws {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 180, height: 100))
        let backdrop = ThemePhotoBackdrop(frame: host.bounds)
        host.addSubview(backdrop)
        let guide = UILayoutGuide()
        host.addLayoutGuide(guide)
        guide.topAnchor.constraint(equalTo: host.topAnchor, constant: 35).isActive = true
        backdrop.constrainToolbarShade(bottom: guide.topAnchor)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(bounds: host.bounds, format: format)
        let photo = renderer.image { context in
            UIColor.blue.setFill()
            context.fill(host.bounds)
        }
        let theme = KeyboardTheme.custom(CustomColorTheme(photo: ThemePhoto(averageRGB: 0x0000FF)))
        let context = CIContext()
        for includesToolbar in [false, true] {
            backdrop.display(theme, draftImage: photo, includesToolbar: includesToolbar)
            host.layoutIfNeeded()
            let output = renderer.image { host.layer.render(in: $0.cgContext) }
            let rendered = CIImage(cgImage: try XCTUnwrap(output.cgImage))
            func alpha(_ x: Int, _ y: Int) -> UInt8 {
                var pixel = [UInt8](repeating: 0, count: 4)
                context.render(rendered, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                               format: .RGBA8, colorSpace: nil)
                return pixel[3]
            }
            // Core Image measures y from the bottom.
            XCTAssertEqual(alpha(1, 98), 0)
            XCTAssertEqual(alpha(178, 98), 0)
            XCTAssertEqual(alpha(90, 98), 255)
            XCTAssertEqual(alpha(1, 1), 255)
            XCTAssertEqual(alpha(178, 1), 255)
        }
    }

    func testMenuSwatchReusesRenderingAndReflectsPaletteEdits() {
        var custom = CustomColorTheme(rgb: 0x447755)
        let traits = UITraitCollection(userInterfaceStyle: .light)
        let first = KeyboardTheme.custom(custom).swatch(in: traits)
        XCTAssertTrue(first === KeyboardTheme.custom(custom).swatch(in: traits))
        custom.rgb = 0x884433
        let edited = KeyboardTheme.custom(custom).swatch(in: traits)
        XCTAssertNotEqual(first.pngData(), edited.pngData())
        let system = KeyboardTheme.system.swatch(in: traits)
        XCTAssertNotEqual(system.pngData(), KeyboardTheme.system.swatch(in: UITraitCollection(userInterfaceStyle: .dark)).pngData())
    }

    func testSavedPhotoRendersOnlyTheVisiblePixelsAtTheSavedPosition() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        let original = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 1600), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 800, width: 800, height: 800))
        }
        try XCTUnwrap(original.jpegData(compressionQuality: 0.85)).write(to: url)
        let ci = CIContext()
        for y: CGFloat in [0, 1] {
            let photo = ThemePhoto(y: y, averageRGB: 0)
            for width in [200, 800, 1600] {
                let viewport = CGSize(width: width, height: width / 4)
                let image = try XCTUnwrap(photo.backdrop(at: url, pixels: viewport))
                // Small views need fewer pixels. Large views use all available source detail.
                XCTAssertEqual(image.width, min(800, width))
                XCTAssertEqual(image.height, image.width / 4)
                var pixel = [UInt8](repeating: 0, count: 4)
                ci.render(CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
                          bounds: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1),
                          format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                XCTAssertGreaterThan(pixel[y == 0 ? 0 : 2], 245)
                XCTAssertLessThan(pixel[y == 0 ? 2 : 0], 10)
            }
        }
    }

    func testButtonShapesPreserveKeycapRendering() throws {
        try withButtonShapes { setEnabled in
            for style in [UIUserInterfaceStyle.light, .dark] {
                for title in ["a", "A", "က", "◌ိ", "၁", "၂", "၆", "ကခ", "abc", "123", "?123", "?၁၂၃", "English", "÷×", "≤", "≥", "≠", "±", "…", "—"] {
                    let key = KeyButton(title: title)
                    key.frame = CGRect(x: 0, y: 0, width: 64, height: 60)
                    key.overrideUserInterfaceStyle = style
                    setEnabled(false)
                    let ordinary = try pixels(of: key)
                    setEnabled(true)
                    XCTAssertEqual(try pixels(of: key), ordinary, "Changed key: \(title), style: \(style.rawValue)")
                    XCTAssertNil(key.currentTitle, "Key text must stay outside UIKit's decorated button title.")
                    XCTAssertEqual(key.layer.borderWidth, 0)
                    XCTAssertTrue(key.isAccessibilityElement)
                    XCTAssertEqual(key.accessibilityLabel, title)
                    for label in key.subviews.compactMap({ $0 as? UILabel }) {
                        XCTAssertFalse(label.isAccessibilityElement)
                        XCTAssertFalse(label.isUserInteractionEnabled)
                    }
                }
            }
        }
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

    func testBorderlessLabelColorOnColorAndPhotoThemes() {
        for rgb: UInt32 in [0x000000, 0xFFFFFF] {
            for photo in [nil, ThemePhoto(averageRGB: rgb)] {
                var theme = CustomColorTheme(rgb: rgb, showsKeycaps: false, photo: photo)
                let autoInk: UIColor = rgb == 0 ? .white : .black
                XCTAssertEqual(theme.palette.customInk, autoInk)
                for (style, ink) in [(CustomColorTheme.KeyStyle.light, UIColor.white), (.dark, .black)] {
                    theme.activeStyle = style
                    let key = KeyButton(title: "က")
                    key.setAlternativeHint("ဥ")
                    key.palette = theme.palette
                    key.surface = .space
                    XCTAssertEqual(key.backgroundColor?.cgColor.alpha ?? 0, 0.24, accuracy: 0.001)
                    XCTAssertEqual(key.tintColor, ink)
                    XCTAssertTrue(key.subviews.compactMap { $0 as? UILabel }.allSatisfy { $0.textColor == ink })
                    if photo != nil {
                        let shade = ink == .white ? UIColor.black.withAlphaComponent(0.57) : UIColor.white.withAlphaComponent(0.5)
                        XCTAssertEqual(theme.photoShade, shade)
                        XCTAssertEqual(KeyboardTheme.custom(theme).toolbarInk, ink)
                    } else {
                        XCTAssertNil(theme.photoShade)
                        XCTAssertEqual(KeyboardTheme.custom(theme).toolbarInk, autoInk)
                    }
                }
                theme.activeStyle = .auto
                XCTAssertEqual(theme.palette.customInk, autoInk)
            }
        }
    }

    func testToolbarContrastFollowsBackgroundWithOppositeKeyStyle() {
        var custom = CustomColorTheme(rgb: 0xFFFFFF, keyStyle: .dark)
        XCTAssertEqual(KeyboardTheme.custom(custom).toolbarInk, .black)
        XCTAssertEqual(KeyboardTheme.custom(custom).toolbarShade, .clear)
        custom.photo = ThemePhoto(averageRGB: 0x000000)
        custom.keyStyle = .light
        XCTAssertEqual(KeyboardTheme.custom(custom).toolbarInk, .white)
        XCTAssertNotEqual(KeyboardTheme.custom(custom).toolbarShade, .clear)
        custom.showsKeycaps = false
        XCTAssertNotNil(custom.photoShade)
        XCTAssertEqual(KeyboardTheme.custom(custom).toolbarShade, .clear)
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

    func testTitleUpdatesPreserveSizingAndDisabledAccessibility() {
        let key = KeyButton(title: "a")
        key.updateSizing(scale: 1.3)
        key.isEnabled = false
        key.setKeyTitle("၂")
        XCTAssertEqual(key.keyTitle, "၂")
        XCTAssertEqual(key.accessibilityLabel, "၂")
        XCTAssertTrue(key.accessibilityTraits.contains(.button))
        XCTAssertTrue(key.accessibilityTraits.contains(.notEnabled))
        let label = key.subviews.compactMap { $0 as? UILabel }.first
        XCTAssertEqual(label?.font.pointSize, 31)
        key.setKeyTitle("A")
        XCTAssertEqual(label?.font.pointSize ?? 0, 23 * 1.3, accuracy: 0.01)
        key.updateSizing(scale: 1)
        XCTAssertEqual(label?.font.pointSize, 23)
        key.setKeyTitle("က")
        XCTAssertEqual(label?.font.pointSize, 24)
        key.isEnabled = true
        XCTAssertFalse(key.accessibilityTraits.contains(.notEnabled))
        XCTAssertTrue(key.accessibilityTraits.contains(.button))
    }
}
#endif
