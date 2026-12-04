import UIKit

final class TypingTipsController: UIViewController, UITableViewDataSource {
    private struct Tip {
        let title: String
        let detail: String
        let examples: [String]
        let identifier: String
        var spokenExample: String? = nil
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
        Tip(title: "MSpeech ဖြင့် အသံသုံးရန်",
            detail: "အသံဖြင့် စာရိုက်ရန် MSpeech အက်ပ် လိုအပ်ပါသည်။ MSpeech မရှိသေးပါက MBoard အက်ပ်၏ ပင်မစာမျက်နှာရှိ “MSpeech ရယူရန်” ကို နှိပ်ပါ။ MBoard မိုက်ခရိုဖုန်းအတွက် Settings → General → Keyboard → Keyboards → MBoard တွင် Allow Full Access ကို ဖွင့်ပါ။ MSpeech တွင် “MBoard တွင် အသံဖြင့် စာရိုက်ရန်” ကို နှိပ်ပြီး မိုက်ခရိုဖုန်း သုံးခွင့်ပေးပါ။ စာရိုက်နေသည့်နေရာသို့ ပြန်သွားပြီး MBoard ပေါ်မှ မိုက်ခရိုဖုန်းကို နှိပ်၍ ပြောပါ။ ပြောနေစဉ် စာကြမ်းကို မြင်ရပြီး ခဏရပ်လိုက်လျှင် စာထည့်ပေးပါမည်။",
            examples: [],
            identifier: "typingTips.dictation")
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Typing Tips"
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
            tableView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor)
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
                                    spacing: .paragraph, traits: traitCollection)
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

    @objc private func contentSizeDidChange() {
        tableView.reloadData()
    }
}
