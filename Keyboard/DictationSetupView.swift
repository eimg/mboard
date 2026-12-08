import UIKit

final class DictationSetupView: UIView {
    private let steps = UIStackView()
    let backButton = UIButton(type: .system)
    var onClose: (() -> Void)?
    var onHide: (() -> Void)?

    init(errorMessage: String? = nil, detail: String? = nil) {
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

        let title = errorMessage == nil ? "အသံဖြင့် စာရိုက်ရန်" : "အသံဖြင့် စာရေး၍ မရပါ"
        let heading = makeGuideTextView(title, style: .headline, color: .label,
                                        spacing: .primary, traits: traitCollection, alignment: .center)
        heading.isAccessibilityElement = true
        heading.accessibilityTraits = [.staticText, .header]
        heading.accessibilityLabel = title
        heading.accessibilityIdentifier = "speechSetupHeading"

        steps.axis = .vertical
        steps.spacing = 12
        steps.isLayoutMarginsRelativeArrangement = true
        steps.directionalLayoutMargins = .init(top: 12, leading: 14, bottom: 12, trailing: 14)
        steps.layer.cornerRadius = 10
        steps.layer.cornerCurve = .continuous
        func addInstruction(_ text: String, identifier: String, secondary: Bool = false) {
            let step = makeGuideTextView(text, style: secondary ? .footnote : .callout,
                                         color: secondary ? .secondaryLabel : .label,
                                         spacing: secondary ? .secondary : .primary, traits: traitCollection)
            step.setContentCompressionResistancePriority(.required, for: .vertical)
            step.isAccessibilityElement = true
            step.accessibilityTraits = .staticText
            step.accessibilityLabel = text
            step.accessibilityIdentifier = identifier
            steps.addArrangedSubview(step)
        }
        if let errorMessage {
            addInstruction(errorMessage, identifier: "speechErrorMessage")
            if let detail { addInstruction(detail, identifier: "speechErrorDetail", secondary: true) }
        } else {
            addInstruction("ကီးဘုတ်မိုက်ခရိုဖုန်းကို သုံးရန် MBoard အက်ပ်တွင် “ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်” ကို ဖွင့်ပါ။ iOS Settings တွင် MBoard အတွက် Allow Full Access ကိုလည်း ဖွင့်ပါ။",
                           identifier: "speechSetupOnDemand")
            addInstruction("MSpeech App ကို ဖွင့်ပြီး “MBoard တွင် အသံဖြင့် စာရိုက်ရန်” ကို နှိပ်ပါ။",
                           identifier: "speechSetupMessage")
            addInstruction("MSpeech မရှိသေးပါက ရယူရန်လင့်ခ်ကို MBoard App တွင် ကြည့်ပါ။",
                           identifier: "speechSetupCompanion", secondary: true)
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
