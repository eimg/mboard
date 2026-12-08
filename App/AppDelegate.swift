import AVFoundation
import StoreKit
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let navigation = UINavigationController(rootViewController: SetupController())
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Lets the UI suite inspect UIKit's actual marked range between key events.
private final class CompositionTestTextView: UITextView {
    override var accessibilityValue: String? {
        get { "\(markedTextRange == nil ? "plain" : "marked") \(text ?? "")" }
        set { super.accessibilityValue = newValue }
    }
}
#endif

final class SetupController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextViewDelegate, UIGestureRecognizerDelegate, SKStoreProductViewControllerDelegate {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var loadingMSpeechStore = false
    private var practiceHeight: NSLayoutConstraint?
    private let editor: UITextView = {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["MBOARD_TEST_MARKED_RANGE"] == "1" {
            return CompositionTestTextView()
        }
        #endif
        return UITextView()
    }()
    private let placeholder = UILabel()
    private lazy var practiceCell = makePracticeCell()
    private enum SetupRow {
        case practice
        case instruction(String)
        case openSettings
        case onDemandDictation, themes, getMSpeech, typingTips
        case privacy
        case support
    }

    private let sections: [(title: String?, rows: [SetupRow])] = {
        var instructions: [SetupRow] = [
            .instruction("Settings → General → Keyboard → Keyboards ထဲက Add New Keyboard ကို နှိပ်ပြီး MBoard ကို ရွေးပါ။")
        ]
        let features = KeyboardHaptics.isSupported ? "အသံဖြင့် စာရေးခြင်း၊ ခလုတ်နှိပ်သံ သို့မဟုတ် Haptic Feedback" : "အသံဖြင့် စာရေးခြင်း သို့မဟုတ် ခလုတ်နှိပ်သံ"
        instructions.append(.instruction("\(features) သုံးလိုပါက Keyboards စာရင်းထဲက MBoard ကို ထပ်နှိပ်ပြီး Allow Full Access ကို ဖွင့်ပါ။"))
        instructions.append(.instruction("စာရိုက်တဲ့အခါ 🌐 ကို ဖိထားပြီး MBoard ကို ရွေးပါ။ English နဲ့ မြန်မာ ပြောင်းဖို့ Space ရဲ့ ဘယ်ဘက်က “abc” ဒါမှမဟုတ် “ကခ” ကို နှိပ်ပါ။"))
        instructions.append(.openSettings)
        var sections: [(title: String?, rows: [SetupRow])] = [
            ("စာရိုက်စမ်းရန်", [.practice]),
            ("Keyboard ထည့်ရန်", instructions)
        ]
        sections.append((nil, [.onDemandDictation]))
        sections.append((nil, [.themes, .typingTips, .privacy, .support]))
        sections.append((nil, [.getMSpeech]))
        return sections
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "MBoard"
        navigationItem.titleView = makeTitleView()
        let preferences = UIBarButtonItem(image: UIImage(systemName: "gearshape"), style: .plain,
                                          target: self, action: #selector(openKeyboardPreferences))
        preferences.tintColor = .secondaryLabel
        preferences.accessibilityLabel = "Keyboard Preferences"
        preferences.accessibilityIdentifier = "openKeyboardPreferences"
        navigationItem.rightBarButtonItem = preferences
        view.backgroundColor = .systemGroupedBackground
        tableView.backgroundColor = .clear
        tableView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshThemeRow),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshThemeRow),
                                               name: UIResponder.keyboardDidHideNotification, object: nil)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        let fullWidth = tableView.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            tableView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            fullWidth,
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])
        editor.accessibilityLabel = "စာရိုက်စမ်းရန်"
        editor.accessibilityIdentifier = "practice"
        #if DEBUG && targetEnvironment(simulator)
        if let raw = ProcessInfo.processInfo.environment["MBOARD_TEST_KEYBOARD_TYPE"],
           let value = Int(raw), let type = UIKeyboardType(rawValue: value) {
            editor.keyboardType = type
        }
        if ProcessInfo.processInfo.environment["MBOARD_TEST_AUTOMATIC_RETURN"] == "1" {
            editor.returnKeyType = .send
            editor.enablesReturnKeyAutomatically = true
        }
        #endif
        let practiceFont = UIFont.preferredFont(forTextStyle: .title3)
        editor.font = practiceFont
        editor.adjustsFontForContentSizeCategory = true
        editor.textColor = .label
        let practiceParagraph = NSMutableParagraphStyle()
        practiceParagraph.lineSpacing = 8
        editor.typingAttributes = [
            .font: practiceFont,
            .foregroundColor: UIColor.label,
            .paragraphStyle: practiceParagraph
        ]
        editor.backgroundColor = .clear
        editor.autocorrectionType = .no
        editor.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        editor.delegate = self
        placeholder.text = "ဒီနေရာမှာ စာရိုက်စမ်းကြည့်ပါ။"
        placeholder.font = .preferredFont(forTextStyle: .body)
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.numberOfLines = 0
        placeholder.isAccessibilityElement = false
        tableView.alwaysBounceVertical = true
        tableView.keyboardDismissMode = .onDrag
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(endTyping))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        view.addGestureRecognizer(dismissTap)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshThemeRow()
    }

    @objc private func refreshThemeRow() {
        for cell in tableView.visibleCells {
            if let toggle = cell.accessoryView as? UISwitch, toggle.isEnabled {
                toggle.isOn = directVoiceEnabled
            }
        }
        if let cell = tableView.visibleCells.first(where: { $0.accessibilityIdentifier == "openThemes" }) {
            cell.contentConfiguration = themeRowContent(for: cell)
        }
    }

    private func themeRowContent(for cell: UITableViewCell) -> UIListContentConfiguration {
        var content = cell.defaultContentConfiguration()
        let theme = KeyboardTheme.current
        content.text = "Themes"
        content.image = theme.swatch(in: traitCollection)
        content.secondaryText = theme.title
        content.secondaryTextProperties.color = .secondaryLabel
        return content
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Use the host view's height so showing the keyboard does not shrink
        // the practice field. Short windows retain the compact field.
        let height = preferredPracticeHeight
        if let practiceHeight, practiceHeight.constant != height {
            practiceHeight.constant = height
            tableView.beginUpdates()
            tableView.endUpdates()
        }
    }

    private var preferredPracticeHeight: CGFloat {
        let width = min(760, view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right)
        return traitCollection.userInterfaceIdiom == .pad && width >= 600 && view.bounds.height >= 600 ? 192 : 128
    }

    private func makeTitleView() -> UIView {
        let icon = UIImageView(image: UIImage(named: "MBoardMark"))
        icon.contentMode = .scaleAspectFit
        icon.clipsToBounds = true
        icon.layer.cornerRadius = 8
        icon.layer.cornerCurve = .continuous
        icon.isAccessibilityElement = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 36),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor)
        ])

        let name = UILabel()
        name.text = title
        name.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 19, weight: .semibold))
        name.adjustsFontForContentSizeCategory = true
        name.textColor = .label
        name.accessibilityTraits.insert(.header)

        let stack = UIStackView(arrangedSubviews: [icon, name])
        stack.alignment = .center
        stack.spacing = 8
        stack.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(endTyping)))
        return stack
    }

    @objc private func endTyping() { view.endEditing(true) }

    @objc private func openKeyboardPreferences() {
        endTyping()
        navigationController?.pushViewController(KeyboardPreferencesController(), animated: true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        editor.isFirstResponder && !editor.bounds.contains(touch.location(in: editor))
    }

    override func accessibilityPerformEscape() -> Bool {
        editor.isFirstResponder ? editor.resignFirstResponder() : super.accessibilityPerformEscape()
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        placeholder.isHidden = true
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        placeholder.isHidden = !textView.text.isEmpty
    }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = sections[section].title else { return nil }
        let header = UITableViewHeaderFooterView(reuseIdentifier: nil)
        var content = UIListContentConfiguration.groupedHeader()
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.textProperties.numberOfLines = 0
        content.textProperties.transform = .none
        header.contentConfiguration = content
        header.isAccessibilityElement = true
        header.accessibilityIdentifier = "setupHeading.\(section)"
        header.accessibilityLabel = title
        header.accessibilityTraits = .header
        return header
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == sections.count - 1,
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
        let footer = UITableViewHeaderFooterView(reuseIdentifier: nil)
        var content = UIListContentConfiguration.groupedFooter()
        content.text = "Version " + version
        content.directionalLayoutMargins.top = 28
        content.textProperties.alignment = .center
        content.textProperties.font = .preferredFont(forTextStyle: .caption2)
        content.textProperties.color = .secondaryLabel
        footer.contentConfiguration = content
        footer.isAccessibilityElement = true
        footer.accessibilityTraits = .staticText
        footer.accessibilityLabel = content.text
        footer.accessibilityIdentifier = "setupVersion"
        return footer
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        switch row {
        case .practice: return practiceCell
        case .openSettings:
            content.text = "Settings ဖွင့်ရန်"
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.textProperties.color = view.tintColor
            cell.accessibilityIdentifier = "openSettings"
        case .onDemandDictation:
            content.text = "ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်"
            content.secondaryText = "Allow Full Access ကို ဖွင့်ထားပါ။ မိုက်ခရိုဖုန်းကို တစ်ချက်နှိပ်၍ ပြောပါ။ ပြောပြီး ခဏနားလျှင် အလိုအလျောက် ရပ်ပါမည်။"
            content.textProperties.numberOfLines = 0
            content.secondaryTextProperties.numberOfLines = 0
            let heading = makeGuideTextView(content.text ?? "", style: .body, color: .label,
                                            spacing: .primary, traits: traitCollection)
            heading.accessibilityIdentifier = "dictationOptionTitle"
            let detail = makeGuideTextView(content.secondaryText ?? "", style: .footnote, color: .secondaryLabel,
                                           spacing: .secondary, traits: traitCollection)
            detail.accessibilityIdentifier = "dictationOptionDetail"
            let stack = UIStackView(arrangedSubviews: [heading, detail])
            stack.axis = .vertical
            stack.spacing = 4
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 20),
                stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -12),
                stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
                stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12)
            ])
            let toggle = UISwitch()
            toggle.isOn = directVoiceEnabled
            toggle.accessibilityLabel = content.text
            toggle.accessibilityIdentifier = "onDemandDictation"
            toggle.addTarget(self, action: #selector(changeDirectVoice(_:)), for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none
            return cell
        case .themes:
            content = themeRowContent(for: cell)
            cell.accessibilityIdentifier = "openThemes"
        case .getMSpeech:
            content.text = "MSpeech ရယူရန်"
            content.secondaryText = "ပိုမိုပြည့်စုံသည့် အသံဖြင့်စာရေးစနစ်"
            let heading = makeGuideTextView(content.text ?? "", style: .body, color: .label,
                                            spacing: .primary, traits: traitCollection)
            let detail = makeGuideTextView(content.secondaryText ?? "", style: .footnote, color: .secondaryLabel,
                                           spacing: .secondary, traits: traitCollection)
            let stack = UIStackView(arrangedSubviews: [heading, detail])
            stack.axis = .vertical
            stack.spacing = 4
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 20),
                stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -12),
                stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
                stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12)
            ])
            cell.accessibilityIdentifier = "getMSpeech"
            cell.accessibilityLabel = "\(content.text ?? ""). \(content.secondaryText ?? "")"
            cell.isAccessibilityElement = true
            stack.accessibilityElementsHidden = true
            cell.accessibilityTraits.insert(.button)
            cell.accessoryType = .disclosureIndicator
            if loadingMSpeechStore {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                cell.accessoryView = spinner
            }
            return cell
        case .typingTips:
            content.text = "Typing Tips"
            cell.accessibilityIdentifier = "openTypingTips"
        case .instruction(let text):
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
        case .privacy:
            content.text = "Privacy Policy"
            cell.accessibilityIdentifier = "privacyPolicy"
        case .support:
            content.text = "Support and Credits"
            cell.accessibilityIdentifier = "support"
        }
        content.textProperties.numberOfLines = 0
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityTraits.insert(.button)
        cell.contentConfiguration = content
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = sections[indexPath.section].rows[indexPath.row]
        switch row {
        case .practice, .instruction, .onDemandDictation: break
        case .openSettings:
            endTyping()
            openMBoardSystemSettings()
        case .themes:
            endTyping()
            navigationController?.pushViewController(ThemesController(), animated: true)
        case .getMSpeech:
            endTyping()
            openMSpeechStore(at: indexPath)
        case .typingTips:
            endTyping()
            navigationController?.pushViewController(TypingTipsController(), animated: true)
        case .privacy:
            endTyping()
            let reader = UIViewController()
            reader.title = "Privacy Policy"
            let text = PrivacyPolicyTextView()
            text.backgroundColor = .systemBackground
            reader.view = text
            navigationController?.pushViewController(reader, animated: true)
        case .support:
            endTyping()
            navigationController?.pushViewController(SupportController(), animated: true)
        }
    }

    private var directVoiceEnabled: Bool {
        KeyboardPreferences.load(from: KeyboardPreferences.sharedFile).onDemandDictation == true
            && AVAudioSession.sharedInstance().recordPermission == .granted
    }

    @objc private func changeDirectVoice(_ toggle: UISwitch) {
        if toggle.isOn {
            toggle.isEnabled = false
            AVAudioSession.sharedInstance().requestRecordPermission { allowed in
                DispatchQueue.main.async {
                    toggle.isEnabled = true
                    self.saveDirectVoice(allowed, toggle: toggle)
                    if !allowed {
                        let alert = UIAlertController(title: "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် လိုအပ်ပါသည်",
                            message: "Settings တွင် MBoard အတွက် Microphone ကို ဖွင့်ပါ။", preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: "Settings", style: .default) { _ in openMBoardSystemSettings() })
                        alert.addAction(UIAlertAction(title: "ပိတ်ရန်", style: .cancel))
                        self.present(alert, animated: true)
                    }
                }
            }
        } else {
            saveDirectVoice(false, toggle: toggle)
        }
    }

    private func saveDirectVoice(_ enabled: Bool, toggle: UISwitch) {
        let file = KeyboardPreferences.sharedFile
        var preferences = KeyboardPreferences.load(from: file)
        preferences.onDemandDictation = enabled
        do {
            try preferences.save(to: file)
            toggle.setOn(enabled, animated: true)
        } catch {
            toggle.setOn(directVoiceEnabled, animated: true)
            let alert = UIAlertController(title: "ရွေးချယ်မှုကို မသိမ်းနိုင်ပါ", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "ပိတ်ရန်", style: .default))
            present(alert, animated: true)
        }
    }

    private func openMSpeechStore(at indexPath: IndexPath) {
        guard !loadingMSpeechStore else { return }
        loadingMSpeechStore = true
        tableView.reloadRows(at: [indexPath], with: .none)

        let store = SKStoreProductViewController()
        store.delegate = self
        store.loadProduct(withParameters: [SKStoreProductParameterITunesItemIdentifier: 6842864203]) { [weak self] loaded, _ in
            guard let self else { return }
            self.loadingMSpeechStore = false
            self.tableView.reloadRows(at: [indexPath], with: .none)
            guard self.navigationController?.visibleViewController === self, self.view.window != nil,
                  self.presentedViewController == nil else { return }

            if loaded {
                self.present(store, animated: true)
            } else {
                let alert = UIAlertController(title: "MSpeech ရယူရန်",
                    message: "လောလောဆယ် MSpeech ၏ App Store စာမျက်နှာကို ဖွင့်၍ မရသေးပါ။ နောက်မှ ထပ်စမ်းကြည့်ပါ။ MSpeech မရှိလည်း MBoard ဖြင့် စာရိုက်နိုင်ပါသည်။",
                    preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "အသုံးပြုနည်း", style: .default) { [weak self] _ in
                    self?.navigationController?.pushViewController(TypingTipsController(), animated: true)
                })
                alert.addAction(UIAlertAction(title: "ပိတ်ရန်", style: .cancel))
                self.present(alert, animated: true)
            }
        }
    }

    func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) {
        viewController.dismiss(animated: true)
    }

    private func makePracticeCell() -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        let content = cell.contentView
        editor.translatesAutoresizingMaskIntoConstraints = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(editor)
        content.addSubview(placeholder)
        let height = editor.heightAnchor.constraint(greaterThanOrEqualToConstant: preferredPracticeHeight)
        practiceHeight = height
        NSLayoutConstraint.activate([
            editor.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            editor.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            editor.topAnchor.constraint(equalTo: content.topAnchor),
            editor.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            height,
            placeholder.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 17),
            placeholder.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -17),
            placeholder.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            placeholder.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -12)
        ])
        return cell
    }
}

@MainActor
func openMBoardSystemSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}
