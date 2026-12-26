import UIKit

/// Uses the same palette and toolbar setting as the extension.
final class ThemePreviewCell: UITableViewCell {
    private let preview: ThemePreviewView

    init(theme: KeyboardTheme, themeBehindToolbar: Bool = KeyboardPreferences.load(from: KeyboardPreferences.sharedFile).themeBehindToolbar ?? false) {
        preview = ThemePreviewView(theme: theme, themeBehindToolbar: themeBehindToolbar)
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        isAccessibilityElement = true
        preview.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            preview.topAnchor.constraint(equalTo: contentView.topAnchor),
            preview.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        accessibilityLabel = preview.accessibilityLabel
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func display(_ theme: KeyboardTheme, draftImage: UIImage? = nil) {
        preview.display(theme, draftImage: draftImage)
        accessibilityLabel = preview.accessibilityLabel
    }
}

final class ThemePreviewView: UIView {
    private let backdrop = ThemePhotoBackdrop()
    private let toolbar = UIStackView()
    private let microphone = UIImageView(image: UIImage(systemName: "mic"))
    private let themeBehindToolbar: Bool
    private let keys = UIStackView()
    private let letters = UIStackView()
    private let hint = UILabel()
    private let symbols = UILabel()
    private let language = UILabel()
    private let space = UILabel()
    private let enter = UILabel()

    init(theme: KeyboardTheme, themeBehindToolbar: Bool = KeyboardPreferences.load(from: KeyboardPreferences.sharedFile).themeBehindToolbar ?? false) {
        self.themeBehindToolbar = themeBehindToolbar
        super.init(frame: .zero)
        isAccessibilityElement = true

        let mark = UIImageView(image: UIImage(named: "MBoardMark"))
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        mark.layer.cornerRadius = tablet ? 7 : 5
        mark.layer.cornerCurve = .continuous
        mark.clipsToBounds = true
        let savedText = UIImageView(image: UIImage(systemName: "bookmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)))
        let hide = UIImageView(image: UIImage(systemName: "keyboard.chevron.compact.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)))
        let refine = UIImageView(image: UIImage(systemName: "wand.and.stars", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)))
        let translate = UIImageView(image: UIImage(named: "LanguageBubble"))
        toolbar.distribution = .fillEqually
        var icons = [mark, savedText, hide, refine, translate, microphone]
        if tablet {
            icons.insert(UIImageView(image: UIImage(systemName: "pencil.tip")), at: 2)
        }
        for icon in icons {
            let slot = UIView()
            toolbar.addArrangedSubview(slot)
            slot.addSubview(icon)
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.contentMode = .scaleAspectFit
            NSLayoutConstraint.activate([
                icon.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
            ])
        }
        mark.widthAnchor.constraint(equalToConstant: tablet ? 30 : 23).isActive = true
        mark.heightAnchor.constraint(equalTo: mark.widthAnchor).isActive = true
        microphone.preferredSymbolConfiguration = .init(pointSize: 18)
        toolbar.heightAnchor.constraint(equalToConstant: 39).isActive = true

        keys.axis = .vertical
        keys.spacing = KeyboardSizing.rowSpacing
        keys.isLayoutMarginsRelativeArrangement = true
        letters.spacing = KeyboardSizing.columnSpacing
        letters.distribution = .fillEqually
        func configure(_ key: UILabel, text: String) {
            key.text = text
            key.textAlignment = .center
            key.font = .systemFont(ofSize: 19)
            key.adjustsFontSizeToFitWidth = true
            key.layer.cornerRadius = 6
            key.clipsToBounds = true
        }
        for value in ["ဆ", "တ", "န", "မ", "အ", "ပ", "က", "င", "သ", "စ"] {
            let cap = UILabel()
            configure(cap, text: value)
            letters.addArrangedSubview(cap)
            if value == "က" {
                hint.text = "ဥ"
                hint.font = .systemFont(ofSize: 9)
                hint.translatesAutoresizingMaskIntoConstraints = false
                cap.addSubview(hint)
                NSLayoutConstraint.activate([hint.topAnchor.constraint(equalTo: cap.topAnchor, constant: 1),
                                             hint.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -2)])
            }
        }
        configure(symbols, text: "?၁၂၃")
        configure(language, text: "abc")
        configure(space, text: "မြန်မာ")
        configure(enter, text: "↵")
        let lower = UIStackView(arrangedSubviews: [symbols, language, space, enter])
        lower.spacing = KeyboardSizing.columnSpacing
        for cap in [symbols, language, enter] {
            cap.widthAnchor.constraint(equalTo: lower.widthAnchor, multiplier: 0.16).isActive = true
        }
        for row in [letters, lower] {
            keys.addArrangedSubview(row)
            row.heightAnchor.constraint(equalToConstant: 38).isActive = true
        }
        addSubview(backdrop)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [toolbar, keys])
        stack.axis = .vertical
        stack.accessibilityElementsHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        backdrop.constrainToolbarShade(bottom: keys.topAnchor)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: themeBehindToolbar ? toolbar.topAnchor : keys.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: keys.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        display(theme)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func display(_ theme: KeyboardTheme, draftImage: UIImage? = nil) {
        let palette = theme.palette
        accessibilityLabel = theme.title + " keyboard preview"
        keys.overrideUserInterfaceStyle = theme.style
        let themedToolbar = themeBehindToolbar && theme != .system
        let toolbarTheme = themedToolbar ? theme : .system
        toolbar.overrideUserInterfaceStyle = toolbarTheme.toolbarStyle
        toolbar.tintColor = toolbarTheme.toolbarInk
        microphone.tintColor = toolbarTheme.microphoneTint
        toolbar.backgroundColor = themedToolbar ? .clear : .secondarySystemGroupedBackground
        keys.backgroundColor = theme == .system ? .systemGray4 : .clear
        backdrop.display(theme, draftImage: draftImage, coverage: themedToolbar ? .includingToolbar : .belowToolbar)
        let inset = theme.extraVerticalInset
        keys.directionalLayoutMargins = .init(top: 5 + inset, leading: 5, bottom: 6 + inset, trailing: 5)
        let ink = palette.customInk ?? .label
        func style(_ cap: UILabel, as surface: KeyboardPalette.Surface) {
            let fill = palette.fill(for: surface)
            cap.backgroundColor = fill
            cap.textColor = ink
            cap.layer.borderWidth = fill == .clear && UIAccessibility.buttonShapesEnabled ? 1 : 0
            cap.layer.borderColor = ink.resolvedColor(with: keys.traitCollection).cgColor
        }
        for case let cap as UILabel in letters.arrangedSubviews { style(cap, as: .letter) }
        hint.textColor = palette.customInk ?? .secondaryLabel
        style(symbols, as: .modifier)
        style(language, as: .accent)
        style(space, as: .space)
        style(enter, as: .modifier)
    }
}
