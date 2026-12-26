import UIKit

enum KeyColors {
    private static func adaptive(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in
            let color = traits.userInterfaceStyle == .dark ? dark : light
            return color.resolvedColor(with: traits)
        }
    }
    static let letter = adaptive(light: .white, dark: .systemGray3)
    static let alternateSurface = adaptive(light: UIColor(white: 0.90, alpha: 1),
                                           dark: UIColor(white: 0.39, alpha: 1))
    static let alternateSelection = adaptive(light: UIColor(red: 0.70, green: 0.82, blue: 0.95, alpha: 1),
                                             dark: UIColor(red: 0.22, green: 0.35, blue: 0.49, alpha: 1))
    static let modifier = adaptive(light: .systemGray4, dark: .systemGray5)
    static let languageSwitch = adaptive(light: UIColor(red: 0.75, green: 0.86, blue: 1, alpha: 1),
                                         dark: UIColor(red: 0.13, green: 0.29, blue: 0.45, alpha: 1))
    static let pressed = adaptive(light: .systemGray3, dark: .systemGray2)
    static let ink = UIColor.label

    static func speechDraftOpacity(online: Bool, traits: UITraitCollection) -> CGFloat {
        guard online else { return 0.65 }
        return traits.userInterfaceStyle == .dark ? 0.52 : 0.60
    }
}

struct KeyboardPalette {
    let canvas, letter, modifier, accent, pressed, alternate, selection: UIColor

    enum Surface { case letter, space, modifier, accent, transparent }

    var showsKeycaps = true
    var customInk: UIColor?
    var characterOpacity: CGFloat = 1

    // Keep the accent hue on both Pro dots. The toolbar and Language Tools
    // can have different light or dark backdrops.
    var onlineDotTint: UIColor {
        UIColor { [accent] traits in
            let dark = traits.userInterfaceStyle == .dark
            var hue: CGFloat = 0
            var saturation: CGFloat = 0
            accent.resolvedColor(with: traits).getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
            return UIColor(hue: hue, saturation: min(saturation * 3, dark ? 0.4 : 0.75),
                           brightness: dark ? 1 : 0.4, alpha: 0.8)
        }
    }

    func fill(for surface: Surface) -> UIColor {
        if !showsKeycaps {
            return surface == .space ? pressed.withAlphaComponent(0.24) : .clear
        }
        switch surface {
        case .letter: return characterOpacity == 1 ? letter : letter.withAlphaComponent(characterOpacity)
        case .space: return letter
        case .modifier: return modifier
        case .accent: return accent
        case .transparent: return .clear
        }
    }

    static let system = Self(canvas: .clear, letter: KeyColors.letter, modifier: KeyColors.modifier,
                             accent: KeyColors.languageSwitch, pressed: KeyColors.pressed,
                             alternate: KeyColors.alternateSurface, selection: KeyColors.alternateSelection)

}

private extension KeyboardPalette {
    init(_ canvas: UInt32, _ letter: UInt32, _ modifier: UInt32, _ accent: UInt32) {
        func color(_ rgb: UInt32) -> UIColor {
            UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        self.init(canvas: color(canvas), letter: color(letter), modifier: color(modifier),
                  accent: color(accent), pressed: color(canvas), alternate: color(letter), selection: color(accent))
    }
}

extension CustomColorTheme {
    private var baseRGB: UInt32 { photo?.averageRGB ?? rgb }

    var photoShade: UIColor? {
        guard photo != nil, !showsKeycaps else { return nil }
        return usesLightKeys ? UIColor.white.withAlphaComponent(0.5) : UIColor.black.withAlphaComponent(0.57)
    }

    private func component(_ rgb: UInt32, shift: Int) -> CGFloat {
        CGFloat((rgb >> shift) & 255) / 255
    }

    private var luminance: CGFloat {
        func linear(_ shift: Int) -> CGFloat {
            let c = component(baseRGB, shift: shift)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    var usesLightKeys: Bool {
        switch activeStyle {
        case .auto: return usesDarkCanvasInk
        case .light: return showsKeycaps
        case .dark: return !showsKeycaps
        }
    }

    fileprivate var usesDarkCanvasInk: Bool {
        // Crossover where black and white have equal contrast with the canvas.
        return luminance >= 0.17913
    }

    private func tint(toward target: UInt32, by fraction: CGFloat) -> UIColor {
        func blend(_ shift: Int) -> CGFloat {
            component(baseRGB, shift: shift) * (1 - fraction) + component(target, shift: shift) * fraction
        }
        return UIColor(red: blend(16), green: blend(8), blue: blend(0), alpha: 1)
    }

    var palette: KeyboardPalette {
        let light = usesLightKeys
        let canvas = tint(toward: 0, by: 0)
        let letter = tint(toward: light ? 0xFFFDFC : 0x303239, by: showsKeycaps && photo == nil ? 0.70 : 0.82)
        let modifier = tint(toward: light ? 0xD0CDD1 : 0x21232A, by: showsKeycaps ? 0.71 : 0.83)
        let darkAccent: UInt32 = showsKeycaps ? 0x363D4F : 0x444D61
        let accent = tint(toward: light ? 0xD4E6EF : darkAccent, by: showsKeycaps ? 0.72 : 0.78)
        let pressColor: UInt32
        if showsKeycaps {
            pressColor = light ? 0xAAAEB8 : 0x515B69
        } else if light {
            pressColor = luminance < 0.5 ? 0xFFFFFF : 0xA7AAAF
        } else {
            pressColor = luminance < 0.065 ? 0x515B69 : 0x17191B
        }
        let pressed = tint(toward: pressColor, by: 0.88)
        return KeyboardPalette(canvas: canvas, letter: letter, modifier: modifier, accent: accent,
                               pressed: pressed, alternate: letter, selection: accent,
                               showsKeycaps: showsKeycaps, customInk: light ? .black : .white,
                               characterOpacity: photo == nil ? 1 : 0.86)
    }
}

extension KeyboardTheme {
    var microphoneTint: UIColor {
        if self == .system { return .systemBlue }
        // Choose the blue against the toolbar backdrop, independently of the keycap style.
        return toolbarStyle == .light
            ? UIColor(red: 0.02, green: 0.16, blue: 0.40, alpha: 1)
            : UIColor(red: 0.72, green: 0.87, blue: 1, alpha: 1)
    }

    // The toolbar can have a light canvas with dark keycaps or vice versa.
    var toolbarStyle: UIUserInterfaceStyle {
        guard case .custom(let theme) = self else { return style }
        if theme.photo != nil && !theme.showsKeycaps { return style }
        return theme.usesDarkCanvasInk ? .light : .dark
    }

    var toolbarInk: UIColor {
        switch toolbarStyle {
        case .light: return .black
        case .dark: return .white
        default: return .label
        }
    }

    var toolbarShade: UIColor {
        // Borderless photos already have a contrast overlay across the backdrop.
        guard case .custom(let theme) = self, theme.photo != nil, theme.showsKeycaps else { return .clear }
        return theme.usesDarkCanvasInk ? UIColor.white.withAlphaComponent(0.5) : UIColor.black.withAlphaComponent(0.57)
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .builtIn(.system): return .unspecified
        case .custom(let theme): return theme.usesLightKeys ? .light : .dark
        case .builtIn(.dark), .builtIn(.dusk), .builtIn(.harbor): return .dark
        case .builtIn(.light), .builtIn(.jade), .builtIn(.rosewood): return .light
        }
    }

    var palette: KeyboardPalette {
        switch self {
        case .custom(let theme): return theme.palette
        case .builtIn(.system): return .system
        case .builtIn(.light): return KeyboardPalette(0xDDDDE0, 0xFFFFFF, 0xC6C8CE, 0xBFD7F3)
        case .builtIn(.dark): return KeyboardPalette(0x242528, 0x494B50, 0x35363B, 0x344D68)
        case .builtIn(.jade): return KeyboardPalette(0xB9D0C5, 0xEFF7EF, 0xD2E3D5, 0x94C4AE)
        case .builtIn(.rosewood): return KeyboardPalette(0xD7BBB6, 0xFFF1E9, 0xEACFC7, 0xDEA99F)
        case .builtIn(.dusk): return KeyboardPalette(0x302C40, 0x504A63, 0x40394F, 0x655071)
        case .builtIn(.harbor): return KeyboardPalette(0x152B34, 0x304C59, 0x233D48, 0x32645F)
        }
    }

    private final class Swatch {
        let theme: KeyboardTheme
        let traits: UITraitCollection
        let image: UIImage

        init(theme: KeyboardTheme, traits: UITraitCollection, image: UIImage) {
            self.theme = theme
            self.traits = traits
            self.image = image
        }
    }

    // Reuse the finished menu image across selections. Keeping the intermediate
    // photo thumbnail as well would retain a second bitmap for the same swatch.
    private static let swatches: NSCache<NSString, Swatch> = {
        let cache = NSCache<NSString, Swatch>()
        cache.countLimit = 48
        cache.totalCostLimit = 2 * 1024 * 1024
        return cache
    }()

    static func releaseSwatches() {
        swatches.removeAllObjects()
    }

    func swatch(in traits: UITraitCollection) -> UIImage {
        let key = id as NSString
        if let cached = Self.swatches.object(forKey: key), cached.theme == self,
           cached.traits.displayScale == traits.displayScale, cached.traits.displayGamut == traits.displayGamut,
           !traits.hasDifferentColorAppearance(comparedTo: cached.traits) {
            return cached.image
        }
        let colors = palette
        let size = CGSize(width: 42, height: 28)
        let format = UIGraphicsImageRendererFormat(for: traits)
        var loadedPhoto = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            func tile(_ color: UIColor, _ rect: CGRect, radius: CGFloat) {
                color.resolvedColor(with: traits).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
            }
            let canvas = self == .system ? UIColor.systemGray3 : colors.canvas
            tile(canvas, CGRect(origin: .zero, size: size), radius: 6)
            if case .custom(let theme) = self, let photo = theme.photo {
                let bounds = CGRect(origin: .zero, size: size)
                UIBezierPath(roundedRect: bounds, cornerRadius: 6).addClip()
                loadedPhoto = photo.drawSwatch(in: bounds)
                if let shade = theme.photoShade { tile(shade, bounds, radius: 6) }
            }
            for row in 0..<2 {
                for column in 0..<3 {
                    if !colors.showsKeycaps && (row == 0 || column != 1) {
                        tile(colors.customInk ?? .label, CGRect(x: 7 + column * 12, y: 7 + row * 11, width: 4, height: 3), radius: 1)
                        continue
                    }
                    let color: UIColor
                    if row == 0 { color = colors.letter }
                    else if column == 1 { color = colors.fill(for: .space) }
                    else { color = column == 0 ? colors.accent : colors.modifier }
                    tile(color, CGRect(x: 4 + column * 12, y: 4 + row * 11, width: 10, height: 9), radius: 2)
                }
            }
        }.withRenderingMode(.alwaysOriginal)
        if loadedPhoto, let bitmap = image.cgImage {
            let entry = Swatch(theme: self, traits: traits, image: image)
            Self.swatches.setObject(entry, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
        }
        return image
    }
}
