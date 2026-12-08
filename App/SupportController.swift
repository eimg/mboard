import UIKit

final class SupportController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private enum Contact: CaseIterable {
        case email, issues
    }

    private let credits: [(title: String, detail: String, source: String?)] = [
        ("Freococo", "Burmese speech model by freococo · Apache License 2.0",
         "https://huggingface.co/freococo/myanmar_asr"),
        ("ONNX export", "Export by thura2 from the Freococo model",
         "https://huggingface.co/thura2/freococo-myanmar-asr-onnx"),
        ("MBoard model conversion", "Modified for the keyboard with 4-bit matrix weights and FP16 convolution weights. Recognition runs offline on your device.", nil),
        ("ONNX Runtime 1.24.2", "Microsoft · Minimal static runtime · MIT License",
         "https://github.com/microsoft/onnxruntime/tree/v1.24.2"),
        ("MSpeech", "Recognition and audio conversion adapted under the MIT License",
         "https://github.com/eimg/mspeech")
    ]

    private static let emailAddress = "eimg@fairwayweb.com"
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Support and Credits"
        view.backgroundColor = .systemGroupedBackground
        tableView.backgroundColor = .clear
        tableView.accessibilityIdentifier = "supportContacts"
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 80
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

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

    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Support" : "Speech Recognition Credits"
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? Contact.allCases.count : credits.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        if indexPath.section == 1 {
            let credit = credits[indexPath.row]
            var content = cell.defaultContentConfiguration()
            content.text = credit.title
            content.secondaryText = credit.detail
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.textProperties.numberOfLines = 0
            content.secondaryTextProperties.numberOfLines = 0
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "speechCredit.\(indexPath.row)"
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = credit.title
            cell.accessibilityValue = credit.detail
            cell.accessoryType = credit.source == nil ? .none : .disclosureIndicator
            cell.selectionStyle = credit.source == nil ? .none : .default
            if credit.source != nil { cell.accessibilityTraits.insert(.link) }
            return cell
        }
        let contact = Contact.allCases[indexPath.row]
        var content: UIListContentConfiguration
        let symbol: String
        switch contact {
        case .email:
            content = .subtitleCell()
            content.text = "Email Support"
            content.secondaryText = Self.emailAddress
            symbol = "envelope"
            cell.accessibilityIdentifier = "supportEmail"
        case .issues:
            content = .cell()
            content.text = "GitHub Issues"
            symbol = "arrow.up.right"
            cell.accessibilityIdentifier = "supportIssues"
            cell.accessibilityHint = "Opens GitHub."
        }
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        let configuration = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: configuration))
        icon.tintColor = .secondaryLabel
        icon.isAccessibilityElement = false
        cell.accessoryView = icon
        cell.contentConfiguration = content
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = content.text
        cell.accessibilityValue = content.secondaryText
        cell.accessibilityTraits.insert(.link)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            if let source = credits[indexPath.row].source, let url = URL(string: source) { UIApplication.shared.open(url) }
            return
        }
        switch Contact.allCases[indexPath.row] {
        case .email:
            emailSupport()
        case .issues:
            if let url = URL(string: "https://github.com/eimg/mboard/issues") { UIApplication.shared.open(url) }
        }
    }

    private func emailSupport() {
        guard let url = URL(string: "mailto:" + Self.emailAddress) else { return }
        UIApplication.shared.open(url) { [weak self] opened in
            guard !opened, let self else { return }
            let alert = UIAlertController(title: "Email Support", message: Self.emailAddress, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Copy Email Address", style: .default) { _ in
                UIPasteboard.general.string = Self.emailAddress
            })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            present(alert, animated: true)
        }
    }
}
