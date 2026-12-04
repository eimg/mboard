import UIKit

final class DictationSetupView: UIView {
    private let card = UIView()
    let heading = UILabel()
    var onClose: (() -> Void)?

    init(hasFullAccess: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        clipsToBounds = true
        backgroundColor = UIColor.black.withAlphaComponent(0.24)
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        accessibilityViewIsModal = true
        accessibilityIdentifier = "speechSetupPanel"

        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        addSubview(card)

        heading.text = "အသံဖြင့် စာရိုက်ရန်"
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.adjustsFontForContentSizeCategory = true
        heading.accessibilityTraits.insert(.header)
        heading.accessibilityIdentifier = "speechSetupHeading"
        heading.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(heading)

        let close = UIButton(type: .close)
        close.accessibilityLabel = "Close MSpeech instructions"
        close.accessibilityIdentifier = "speechSetupDone"
        close.translatesAutoresizingMaskIntoConstraints = false
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        card.addSubview(close)

        var instructions = [(String, String)]()
        if !hasFullAccess {
            instructions.append(("speechSetupAccess", "Settings → General → Keyboard → Keyboards → MBoard တွင် Allow Full Access ကို ဖွင့်ပါ။"))
        }
        instructions.append(("speechSetupMessage", "MSpeech ကို ဖွင့်ပြီး Start MBoard session ကို နှိပ်ပါ။"))
        instructions.append(("speechSetupReturn", "ကီးဘုတ်သို့ ပြန်လာပြီး မိုက်ကို နှိပ်ပါ။"))

        let steps = UIStackView()
        steps.axis = .vertical
        steps.spacing = 12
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
        card.addSubview(scroll)
        steps.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(steps)

        // Fit short instructions to their content. Only the steps scroll when space is tight.
        let fitHeight = scroll.heightAnchor.constraint(equalTo: scroll.contentLayoutGuide.heightAnchor)
        fitHeight.priority = .defaultHigh
        let fitWidth = card.widthAnchor.constraint(equalTo: widthAnchor, constant: -24)
        fitWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            card.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 520), fitWidth,
            heading.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            heading.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -6),
            heading.topAnchor.constraint(greaterThanOrEqualTo: card.topAnchor, constant: 6),
            heading.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            close.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
            close.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
            close.widthAnchor.constraint(equalToConstant: 44),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            scroll.topAnchor.constraint(equalTo: close.bottomAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            steps.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            steps.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            steps.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            steps.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -4),
            steps.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor), fitHeight
        ])
        accessibilityElements = [heading, scroll, close]
    }

    func applyTheme(_ theme: KeyboardTheme) {
        overrideUserInterfaceStyle = theme.style
        card.backgroundColor = theme == .system ? .secondarySystemGroupedBackground : theme.palette.letter
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func accessibilityPerformEscape() -> Bool {
        onClose?()
        return true
    }
}
