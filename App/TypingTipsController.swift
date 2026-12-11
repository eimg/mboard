import UIKit

final class TypingTipsController: UIViewController, UITableViewDataSource {
    private struct Tip {
        let title: String
        let detail: String
        let examples: [String]
        let identifier: String
        var spokenExample: String? = nil
        var inlineMicrophoneLabel: String? = nil
    }

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let tips: [Tip] = [
        Tip(title: "အစားထိုးအက္ခရာ",
            detail: "ခလုတ်ကို ခဏဖိထားပြီး လွှတ်ရင် အစားထိုးအက္ခရာ ရပါမယ်။ ကြာကြာဖိထားရင် ရွေးချယ်စရာတွေ ရပါမယ်။",
            examples: ["က → ဥ"],
            identifier: "typingTips.burmese.hold",
            spokenExample: "က ကို ဖိထားပြီး နေရာမရွှေ့ဘဲ လွှတ်ရင် ဥ ကို ရပါမယ်။"),
        Tip(title: "ပါဌ်ဆင့် ရိုက်ရန်",
            detail: "အသတ် ( ် ) ၏ အစားထိုးအက္ခရာဖြစ်သော ( ္ ) ကိုသုံးပါ။ ( Shift + ် ) သို့မဟုတ် ( ် ) ကို ခဏဖိပြီးလွှတ်ပါ။",
            examples: ["က + ◌္ + က → က္က"],
            identifier: "typingTips.burmese.stacking",
            spokenExample: "က၊ ပါဌ်ဆင့်၊ က ကို အစဉ်လိုက် နှိပ်ရင် က္က ကို ရပါမယ်။"),
        Tip(title: "Cursor ရွှေ့ရန်",
            detail: "Space ကို ဖိထားပြီး ဘယ်ညာ ရွှေ့ပါ။",
            examples: ["← Space →"],
            identifier: "typingTips.cursor"),
        Tip(title: "Double-tap Space",
            detail: "Space ကို Double-tap နှိပ်လျှင် အင်္ဂလိပ်စာအတွက် Full Stop နှင့် Space ကို ရရှိပြီး မြန်မာစာအတွက် ပုဒ်မ နှင့် Space ကို ရရှိသည်။",
            examples: ["Hello → Hello. ␣", "ဟုတ်ကဲ့ → ဟုတ်ကဲ့။ ␣"],
            identifier: "typingTips.doubleSpace"),
        Tip(title: "အသံဖြင့် စာရေးရန်",
            detail: "MBoard အက်ပ်တွင် “ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်” ကို ဖွင့်ပြီး မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။ iOS Settings တွင် MBoard အတွက် Allow Full Access ကို ဖွင့်ပါ။ ကီးဘုတ်၏ မိုက်ခရိုဖုန်းခလုတ်ကို နှိပ်၍ ပြောပါ။ ခဏနားလျှင် စာထည့်ပေးပါမည်။ ပြီးစီးရန် မိုက်ခရိုဖုန်းကို ထပ်နှိပ်နိုင်ပါသည်။",
            examples: [],
            identifier: "typingTips.dictation",
            inlineMicrophoneLabel: "မိုက်ခရိုဖုန်းခလုတ်"),
        Tip(title: "ကီးဘုတ်မှ ဘာသာပြန်ရန်",
            detail: "MBoard → Translation တွင် English မော်ဒယ်ကို ပြင်ဆင်ပါ။ စာမရွေးဘဲ မြန်မာစာထဲတွင် တစ်ချက်တို့ပြီး မိုက်ခရိုဖုန်းဘေးမှ Translate ကို နှိပ်ပါ။ ဘာသာပြန်ချက်ကို စစ်ဆေးပြီး “အစားထိုးပါ” သို့မဟုတ် “အောက်မှာ ထည့်ပါ” ကို နှိပ်ပါ။",
            examples: [],
            identifier: "typingTips.translation")
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        tableView.backgroundColor = .clear
        tableView.accessibilityIdentifier = "typingTips"
        tableView.allowsSelection = false
        tableView.dataSource = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NotificationCenter.default.addObserver(self, selector: #selector(contentSizeDidChange),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)

        let safeArea = view.safeAreaLayoutGuide
        let fullWidth = tableView.widthAnchor.constraint(equalTo: safeArea.widthAnchor)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            tableView.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualTo: safeArea.widthAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            fullWidth,
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        tips.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let tip = tips[indexPath.row]
        let title = makeGuideTextView(tip.title, style: .headline, color: .label,
                                     spacing: .primary, traits: traitCollection)
        let body = makeGuideTextView(tip.detail, style: .body, color: .label,
                                    spacing: tip.inlineMicrophoneLabel == nil ? .paragraph : .primary, traits: traitCollection)
        if let label = tip.inlineMicrophoneLabel, let font = body.font {
            let configuration = UIImage.SymbolConfiguration(font: font.withSize(font.pointSize * 1.125))
            let symbol = UIImage(systemName: "mic", withConfiguration: configuration)
                ?? UIImage(systemName: "mic.circle", withConfiguration: configuration)
            if let symbol, let range = tip.detail.range(of: label) {
                let attachment = NSTextAttachment()
                let ink = KeyboardTheme.system.microphoneTint.resolvedColor(with: traitCollection)
                attachment.image = symbol.withTintColor(ink, renderingMode: .alwaysOriginal)
                let attributed = NSMutableAttributedString(attributedString: body.attributedText)
                let word = NSRange(range, in: tip.detail)
                attributed.replaceCharacters(in: word, with: "\u{fffc}")
                attributed.addAttribute(.attachment, value: attachment, range: NSRange(location: word.location, length: 1))
                body.attributedText = attributed
            }
        }
        let examples = UIStackView(arrangedSubviews: tip.examples.map { text in
            makeGuideTextView(text, style: .subheadline, color: .systemBlue,
                              spacing: .secondary, traits: traitCollection)
        })
        examples.axis = .vertical
        examples.spacing = 12

        let stack = UIStackView(arrangedSubviews: [title, body, examples])
        stack.axis = .vertical
        stack.spacing = 8
        stack.isUserInteractionEnabled = false
        stack.accessibilityElementsHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        let cell = UITableViewCell()
        cell.contentView.addSubview(stack)
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12)
        ])
        cell.isAccessibilityElement = true
        cell.accessibilityIdentifier = tip.identifier
        cell.accessibilityLabel = [tip.title + ".", tip.detail, tip.spokenExample].compactMap { $0 }.joined(separator: " ")
        cell.accessibilityTraits = .staticText
        return cell
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded && traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            tableView.reloadData()
        }
    }

    @objc private func contentSizeDidChange() {
        tableView.reloadData()
    }
}
