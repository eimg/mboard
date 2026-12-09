import UIKit

enum SetupGuide {
    case tapSound

    var title: String { "ခလုတ်နှိပ်သံ ဖွင့်နည်း" }
    typealias Step = (id: String, title: String, detail: String)

    var steps: [Step] {
        [
            ("tapSoundGuide.fullAccess", "Full Access ကို ဖွင့်ထားရန် လိုအပ်ပါသည်။",
             "Settings → General → Keyboard → Keyboards → MBoard → Allow Full Access"),
            ("tapSoundGuide.systemSound", "စနစ်၏ ခလုတ်နှိပ်သံကို ဖွင့်ထားရန် လိုအပ်ပါသည်။",
             UIDevice.current.userInterfaceIdiom == .pad
                ? "Settings → Sounds → Keyboard Clicks"
                : "Settings → Sounds & Haptics → Keyboard Feedback → Sound")
        ]
    }
}

final class SetupGuideController: UITableViewController {
    private let steps: [SetupGuide.Step]

    init(_ guide: SetupGuide) {
        steps = guide.steps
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
                                     spacing: .paragraph, traits: traitCollection)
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

final class KeyboardSetupController: UITableViewController {
    private let instructions: [String] = {
        let features = KeyboardHaptics.isSupported ? "အသံဖြင့် စာရေးခြင်း၊ ခလုတ်နှိပ်သံ သို့မဟုတ် Haptic Feedback" : "အသံဖြင့် စာရေးခြင်း သို့မဟုတ် ခလုတ်နှိပ်သံ"
        return [
            "Settings → General → Keyboard → Keyboards ထဲက Add New Keyboard ကို နှိပ်ပြီး MBoard ကို ရွေးပါ။",
            "\(features) သုံးလိုပါက Keyboards စာရင်းထဲက MBoard ကို ထပ်နှိပ်ပြီး Allow Full Access ကို ဖွင့်ပါ။",
            "စာရိုက်တဲ့အခါ 🌐 ကို ဖိထားပြီး MBoard ကို ရွေးပါ။ English နဲ့ မြန်မာ ပြောင်းဖို့ Space ရဲ့ ဘယ်ဘက်က “abc” ဒါမှမဟုတ် “ကခ” ကို နှိပ်ပါ။"
        ]
    }()

    init() {
        super.init(style: .insetGrouped)
        title = "Keyboard Setup"
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.accessibilityIdentifier = "keyboardSetup"
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 100
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        instructions.count + 1
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        if indexPath.row == instructions.count {
            var content = cell.defaultContentConfiguration()
            content.text = "Settings ဖွင့်ရန်"
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.textProperties.color = view.tintColor
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "openSettings"
            cell.accessibilityTraits.insert(.button)
            cell.accessoryType = .disclosureIndicator
            return cell
        }
        let text = instructions[indexPath.row]
        cell.selectionStyle = .none
        let instruction = makeGuideTextView(text, style: .body, color: .label,
                                           spacing: .paragraph, traits: traitCollection)
        instruction.accessibilityIdentifier = "setupInstruction.\(indexPath.row)"
        cell.contentView.addSubview(instruction)
        NSLayoutConstraint.activate([
            instruction.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 20),
            instruction.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -20),
            instruction.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
            instruction.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12)
        ])
        return cell
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        indexPath.row == instructions.count ? indexPath : nil
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        openMBoardSystemSettings()
    }
}
