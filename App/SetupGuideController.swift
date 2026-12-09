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
