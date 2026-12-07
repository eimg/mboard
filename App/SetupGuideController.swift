import UIKit

enum SetupGuide {
    case tapSound, backTap

    var title: String {
        switch self {
        case .tapSound: return "ခလုတ်နှိပ်သံ ဖွင့်နည်း"
        case .backTap: return "အသံဖြင့် အမြန်စာရေးရန်"
        }
    }

    typealias Step = (id: String, title: String, detail: String)

    var steps: [Step] {
        switch self {
        case .tapSound:
            return [
                ("tapSoundGuide.fullAccess", "Full Access ကို ဖွင့်ထားရန် လိုအပ်ပါသည်။",
                 "Settings → General → Keyboard → Keyboards → MBoard → Allow Full Access"),
                ("tapSoundGuide.systemSound", "စနစ်၏ ခလုတ်နှိပ်သံကို ဖွင့်ထားရန် လိုအပ်ပါသည်။",
                 UIDevice.current.userInterfaceIdiom == .pad
                    ? "Settings → Sounds → Keyboard Clicks"
                    : "Settings → Sounds & Haptics → Keyboard Feedback → Sound")
            ]
        case .backTap:
            return [
                ("backTapGuide.prepare", "အကြိုပြင်ဆင်ခြင်း",
                 "MSpeech ကို ဖွင့်ပြီး “တို့ပြီး ပြောပါ” ကို နှိပ်၍ အသံဖြင့် စာရေးကြည့်ပါ။ မိုက်ခရိုဖုန်း အသုံးပြုခွင့် တောင်းလျှင် ခွင့်ပြုပေးပါ။ MSpeech မရှိသေးပါက MBoard ပင်မစာမျက်နှာရှိ “MSpeech ရယူရန်” ကို နှိပ်ပါ။ MBoard အတွက် Allow Full Access နှင့် MSpeech အတွက် Live Activities ကို ဖွင့်ထားပါ။"),
                ("backTapGuide.shortcut", "Shortcut ပြင်ဆင်ခြင်း",
                 "Shortcuts အက်ပ်ကို ဖွင့်ပြီး + ကို နှိပ်ပါ။ MSpeech ကို ရှာပြီး Dictate with MBoard ကို ရွေးပါ။ Shortcut ကို Dictate with MBoard ဟု အမည်ပေး၍ သိမ်းပါ။"),
                ("backTapGuide.assign", "အသံဖြင့် အမြန်ရေးရန်",
                 "Settings → Accessibility → Touch → Back Tap သို့ သွားပါ။ Double Tap ကို နှိပ်ပြီး Shortcuts ထဲမှ Dictate with MBoard ကို ရွေးပါ။ စာရေးမည့်နေရာတွင် MBoard ကီးဘုတ်ကို ဖွင့်ထားပြီး iPhone ၏ ကျောဘက်ကို နှစ်ချက်တို့၍ ပြောပါ။ ခဏရပ်လိုက်လျှင် ပြောထားသည့်စာကို ထည့်ပေးပါမည်။")
            ]
        }
    }
}

final class SetupGuideController: UITableViewController {
    private let steps: [SetupGuide.Step]
    private let detailSpacing: GuideTextSpacing

    init(_ guide: SetupGuide) {
        steps = guide.steps
        detailSpacing = guide == .backTap ? .primary : .paragraph
        super.init(style: .insetGrouped)
        title = guide.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.allowsSelection = false
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 116
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { steps.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let step = steps[indexPath.row]
        let heading = makeGuideTextView(step.title, style: .headline, color: .label,
                                        spacing: .primary, traits: traitCollection)
        let detail = makeGuideTextView(step.detail, style: .body, color: .secondaryLabel,
                                     spacing: detailSpacing, traits: traitCollection)
        let stack = UIStackView(arrangedSubviews: [heading, detail])
        stack.accessibilityElementsHidden = true
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        let cell = UITableViewCell()
        cell.contentView.addSubview(stack)
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -14)
        ])
        cell.isAccessibilityElement = true
        cell.accessibilityIdentifier = step.id
        cell.accessibilityLabel = step.title
        cell.accessibilityValue = step.detail
        cell.accessibilityTraits = .staticText
        return cell
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            tableView.reloadData()
        }
    }
}
