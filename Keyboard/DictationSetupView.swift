import UIKit

final class DictationSetupView: UIView {
    private let steps = UIStackView()
    let backButton = UIButton(type: .system)
    var onClose: (() -> Void)?
    var onHide: (() -> Void)?

    init(hasFullAccess: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        clipsToBounds = true
        accessibilityViewIsModal = true
        accessibilityIdentifier = "speechSetupPanel"

        backButton.setTitle("Back", for: .normal)
        backButton.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        backButton.titleLabel?.font = .systemFont(ofSize: 14)
        backButton.accessibilityLabel = "Back to Keyboard"
        backButton.accessibilityIdentifier = "speechSetupDone"
        backButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)

        let hide = UIButton(type: .system)
        hide.setImage(UIImage(systemName: "keyboard.chevron.compact.down"), for: .normal)
        hide.setPreferredSymbolConfiguration(.init(pointSize: 14), forImageIn: .normal)
        hide.accessibilityLabel = "Hide Keyboard"
        hide.addAction(UIAction { [weak self] _ in self?.onHide?() }, for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [backButton, UIView(), hide])
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        let heading = UILabel()
        heading.text = "အသံဖြင့် စာရိုက်ရန်"
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.adjustsFontForContentSizeCategory = true
        heading.numberOfLines = 0
        heading.textAlignment = .center
        heading.accessibilityTraits.insert(.header)
        heading.accessibilityIdentifier = "speechSetupHeading"

        var instructions = [(String, String)]()
        if !hasFullAccess {
            instructions.append(("speechSetupAccess", "Settings → General → Keyboard → Keyboards → MBoard တွင် Allow Full Access ကို ဖွင့်ပါ။"))
        }
        instructions.append(("speechSetupMessage", "MSpeech ကို ဖွင့်ပြီး Start MBoard session ကို နှိပ်ပါ။"))
        instructions.append(("speechSetupReturn", "ကီးဘုတ်သို့ ပြန်လာပြီး မိုက်ကို နှိပ်ပါ။"))

        steps.axis = .vertical
        steps.spacing = 12
        steps.isLayoutMarginsRelativeArrangement = true
        steps.directionalLayoutMargins = .init(top: 12, leading: 14, bottom: 12, trailing: 14)
        steps.layer.cornerRadius = 10
        steps.layer.cornerCurve = .continuous
        for (index, instruction) in instructions.enumerated() {
            let step = makeGuideTextView(instruction.1, style: .callout, color: .label,
                                         spacing: .paragraph, traits: traitCollection)
            step.setContentCompressionResistancePriority(.required, for: .vertical)
            step.isAccessibilityElement = true
            step.accessibilityTraits = .staticText
            step.accessibilityLabel = instruction.1
            step.accessibilityIdentifier = instruction.0

            let number = UILabel()
            number.font = .preferredFont(forTextStyle: .callout)
            number.adjustsFontForContentSizeCategory = true
            number.text = ["၁", "၂", "၃"][index]
            number.textColor = .secondaryLabel
            number.isAccessibilityElement = false
            number.setContentHuggingPriority(.required, for: .horizontal)
            number.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [number, step])
            row.alignment = .firstBaseline
            row.spacing = 10
            steps.addArrangedSubview(row)
        }

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26.0, *) {
            scroll.topEdgeEffect.isHidden = true
            scroll.bottomEdgeEffect.isHidden = true
        }
        addSubview(scroll)
        let content = UIStackView(arrangedSubviews: [heading, steps])
        content.axis = .vertical
        content.spacing = 16
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)

        let fullWidth = header.widthAnchor.constraint(equalTo: widthAnchor, constant: -16)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: KeyboardSizing.topInset),
            header.centerXAnchor.constraint(equalTo: centerXAnchor),
            header.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -16),
            header.widthAnchor.constraint(lessThanOrEqualToConstant: 760), fullWidth,
            header.heightAnchor.constraint(equalToConstant: 44),
            backButton.widthAnchor.constraint(equalToConstant: 60),
            hide.widthAnchor.constraint(equalToConstant: 44),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
    }

    func applyTheme(_ theme: KeyboardTheme) {
        overrideUserInterfaceStyle = theme.style
        backgroundColor = theme == .system ? .clear : theme.palette.letter
        steps.backgroundColor = theme == .system ? .secondarySystemGroupedBackground : theme.palette.modifier
        if theme == .system {
            tintColor = nil
        } else {
            tintColor = .label
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func accessibilityPerformEscape() -> Bool {
        onClose?()
        return true
    }
}
