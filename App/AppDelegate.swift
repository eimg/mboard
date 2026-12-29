import AVFoundation
import SwiftUI
import UIKit
import notify

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG && !targetEnvironment(simulator)
        ProEnrollment.prepareDevelopmentPhone()
        #endif
        _ = VoiceDownloads.shared // Migrate installed voices even if the manager is never opened.
        DispatchQueue.global(qos: .utility).async { CustomColorTheme.recoverPhotos() }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == VoiceDownloads.identifier else { completionHandler(); return }
        VoiceDownloads.shared.reconnect(completionHandler)
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var setupObserver: Int32?
    private var readingObserver: Int32?
    func sceneDidBecomeActive(_ scene: UIScene) {
        SavedAudioLibrary.shared.activate()
        VoiceDownloads.shared.refreshInstalled()
        RecordingSession.shared.refreshPermission()
        (window?.rootViewController as? MBoardTabs)?.checkOfflineSetup()
    }
    func sceneWillResignActive(_ scene: UIScene) {
        SavedAudioLibrary.shared.deactivate()
    }
    func sceneDidDisconnect(_ scene: UIScene) {
        if let setupObserver { notify_cancel(setupObserver) }
        setupObserver = nil
        if let readingObserver { notify_cancel(readingObserver) }
        readingObserver = nil
    }
    func sceneDidEnterBackground(_ scene: UIScene) {
        RecordingSession.shared.backgrounded()
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = MBoardTabs()
        window.makeKeyAndVisible()
        self.window = window
        var token: Int32 = 0
        // A keyboard in a different iPad window can save while the library is visible.
        if notify_register_dispatch(SavedAudioStore.changes, &token, .main, { [weak self] _ in
            guard self?.window?.windowScene?.activationState == .foregroundActive else { return }
            SavedAudioLibrary.shared.refresh()
        }) == NOTIFY_STATUS_OK { readingObserver = token }
        if notify_register_dispatch(OfflineSetupRequest.notification, &token, .main, { [weak self] _ in
            guard let window = self?.window, window.windowScene?.activationState == .foregroundActive else { return }
            (window.rootViewController as? MBoardTabs)?.checkOfflineSetup()
        }) == NOTIFY_STATUS_OK { setupObserver = token }
    }
}

final class MBoardTabs: UITabBarController, UITabBarControllerDelegate {
    private let lastTabKey = "lastMBoardTab"

    override func viewDidLoad() {
        super.viewDidLoad()
        let notes = UIHostingController(rootView: VoiceNotesView(session: .shared))
        notes.tabBarItem = UITabBarItem(title: "MSpeech", image: UIImage(systemName: "waveform"), tag: 1)
        let keyboard = UINavigationController(rootViewController: SetupController())
        keyboard.tabBarItem = UITabBarItem(title: AppBrand.keyboard.rawValue, image: UIImage(systemName: "keyboard"), tag: 0)
        viewControllers = [keyboard, notes]
        selectedIndex = UserDefaults.standard.string(forKey: lastTabKey) == "notes" ? 1 : 0
        delegate = self
    }

    func checkOfflineSetup() {
        guard presentedViewController == nil, RecordingSession.shared.phase == .ready,
              let nav = viewControllers?.first as? UINavigationController,
              let setup = nav.viewControllers.first as? SetupController, let tool = OfflineSetupRequest.take() else { return }
        selectedIndex = 0
        nav.popToRootViewController(animated: false)
        setup.openTool(tool)
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        UserDefaults.standard.set(selectedIndex == 1 ? "notes" : "keyboard", forKey: lastTabKey)
        if selectedIndex == 0 { RecordingSession.shared.leftTab() }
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

enum SetupLayout {
    static let maximumWidth: CGFloat = 760
    static let sideInset: CGFloat = 20
}

extension View {
    /// Match the inset-grouped setup table, including its native side margins.
    @ViewBuilder func setupColumn(document: Bool = false) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            Group {
                if #available(iOS 17.0, *), !document {
                    self.contentMargins(.horizontal, SetupLayout.sideInset, for: .scrollContent)
                } else {
                    self
                }
            }
            .frame(maxWidth: SetupLayout.maximumWidth)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: document ? .systemBackground : .systemGroupedBackground).ignoresSafeArea())
        } else {
            self
        }
    }
}

final class SetupController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextViewDelegate, UIGestureRecognizerDelegate {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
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
        case setup, tryKeyboard, setupHelp, practice, accessReminder, proOffer, keyboardGuide
        case onDemandDictation, savedText, languages, savedAudio, offlineTools, themes, information
    }

    private var setupCheck: Task<Void, Never>?
    private var activation: KeyboardActivation?
    private var practiced = UserDefaults.standard.bool(forKey: KeyboardSetup.practiced)

    private var shouldOfferFullAccess: Bool {
        (activation == .standard || (activation == nil && practiced))
            && !UserDefaults.standard.bool(forKey: KeyboardSetup.answered)
    }
    private lazy var sections = homeSections
    private let homeSections: [(title: String?, rows: [SetupRow])] = [
        ("စာရိုက်စမ်းရန်", [.practice]),
        (nil, [.onDemandDictation]),
        (nil, [.languages]),
        (nil, [.savedText, .savedAudio]),
        (nil, [.offlineTools, .themes]),
        (nil, [.keyboardGuide, .information])
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        // Upgrades without a response are eligible too. Never overwrite a saved dismissal.
        UserDefaults.standard.register(defaults: [KeyboardSetup.offerPro: true])
        navigationItem.leftBarButtonItem = BrandHeader.barItem(for: .keyboard)
        if #available(iOS 26.0, *) { tableView.topEdgeEffect.style = .soft }
        let preferences = UIBarButtonItem(image: UIImage(systemName: "gearshape"), style: .plain,
                                          target: self, action: #selector(openKeyboardPreferences))
        preferences.accessibilityLabel = "Keyboard Preferences"
        preferences.accessibilityIdentifier = "openKeyboardPreferences"
        proButton.accessibilityIdentifier = "openPro"
        navigationItem.rightBarButtonItems = [preferences, proButton]
        view.backgroundColor = .systemGroupedBackground
        tableView.backgroundColor = .clear
        tableView.contentInset.top = 12
        tableView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: SetupLayout.sideInset,
                                                                    bottom: 0, trailing: SetupLayout.sideInset)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshThemeRow),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshThemeRow),
                                               name: UIResponder.keyboardDidHideNotification, object: nil)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        // Follow a docked keyboard, otherwise extend behind the tab bar.
        if #available(iOS 17.0, *) { view.keyboardLayoutGuide.usesBottomSafeArea = false }
        let fullWidth = tableView.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            tableView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            fullWidth,
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: SetupLayout.maximumWidth),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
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
        editor.textColor = .label
        editor.backgroundColor = .clear
        editor.autocorrectionType = .no
        editor.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        editor.delegate = self
        placeholder.textColor = .placeholderText
        placeholder.numberOfLines = 0
        placeholder.isAccessibilityElement = false
        updatePracticeTypography()
        tableView.alwaysBounceVertical = true
        tableView.keyboardDismissMode = .onDrag
        NotificationCenter.default.addObserver(self, selector: #selector(revealPractice),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
        for name in [UIApplication.didBecomeActiveNotification, UIResponder.keyboardDidShowNotification,
                     UIResponder.keyboardDidHideNotification, UITextInputMode.currentInputModeDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(checkKeyboardSetup), name: name, object: nil)
        }
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(endTyping))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        view.addGestureRecognizer(dismissTap)
    }

    private func updatePracticeTypography() {
        let font = UIFont.preferredFont(forTextStyle: .title3, compatibleWith: traitCollection)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = UIFontMetrics(forTextStyle: .title3)
            .scaledValue(for: MyanmarTypography.proseSpacing, compatibleWith: traitCollection)
        editor.font = font
        // Update existing lines in place, including when the user has a selection.
        editor.textStorage.addAttribute(.paragraphStyle, value: paragraph,
                                        range: NSRange(location: 0, length: editor.textStorage.length))
        editor.typingAttributes = [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
        placeholder.font = .preferredFont(forTextStyle: .body, compatibleWith: traitCollection)
        placeholder.setMyanmarAwareText("ဒီနေရာမှာ စာရိုက်စမ်းကြည့်ပါ။")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded, let previousTraitCollection,
              previousTraitCollection.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory else { return }
        updatePracticeTypography()
        // Rebuild attributed labels without detaching the active editor.
        let rows = sections.indices.filter { sections[$0].rows != [.practice] }
        tableView.reloadSections(IndexSet(rows), with: .none)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshThemeRow()
        checkKeyboardSetup()
    }

    @objc private func refreshThemeRow() {
        proButton.tintColor = ProConnection.enabled ? view.tintColor : .label
        for cell in tableView.visibleCells {
            guard let toggle = cell.accessoryView as? UISwitch, toggle.isEnabled,
                  let path = tableView.indexPath(for: cell) else { continue }
            switch sections[path.section].rows[path.row] {
            case .onDemandDictation: toggle.isOn = directVoiceEnabled
            default: break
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
        content.textProperties.color = view.tintColor
        content.image = theme.swatch(in: traitCollection)
        content.secondaryText = theme.title
        content.secondaryTextProperties.color = .secondaryLabel
        // A visible row is also refreshed directly when the gallery closes.
        content.applyMyanmarSpacing()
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
        let width = min(SetupLayout.maximumWidth, view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right)
        return traitCollection.userInterfaceIdiom == .pad && width >= 600 && view.bounds.height >= 600 ? 192 : 128
    }

    private func openInformation() {
        endTyping()
        present(UIHostingController(rootView: AppInformation()), animated: true)
    }

    @objc private func endTyping() { view.endEditing(true) }

    private lazy var proButton = UIBarButtonItem(title: "Pro", style: .plain, target: self, action: #selector(openPro))

    @objc private func openPro() {
        showPro(fromSetup: false)
    }

    private func showPro(fromSetup: Bool) {
        endTyping()
        let screen = UIHostingController(rootView: ProSetup(fromSetup: fromSetup))
        screen.title = "MBoard Pro"
        navigationController?.pushViewController(screen, animated: true)
    }

    @objc private func openKeyboardPreferences() {
        endTyping()
        let preferences = UINavigationController(rootViewController: KeyboardPreferencesController())
        preferences.modalPresentationStyle = .pageSheet
        present(preferences, animated: true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        editor.isFirstResponder && !editor.bounds.contains(touch.location(in: editor))
    }

    override func accessibilityPerformEscape() -> Bool {
        editor.isFirstResponder ? editor.resignFirstResponder() : super.accessibilityPerformEscape()
    }

    @objc private func checkKeyboardSetup() {
        setupCheck?.cancel()
        setupCheck = Task { [weak self] in
            // A keyboard switch may reach the app before the extension records its appearance.
            for delay in [0, 350, 1200] {
                if delay > 0 {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                }
                let defaults = UserDefaults.standard
                let checkKey = delay == 0 && defaults.bool(forKey: KeyboardSetup.offerPro)
                let (latest, savedKey) = await Task.detached {
                    (KeyboardSetup.lastAppearance(), checkKey && ProConnection.hasSavedKey)
                }.value
                guard let self, !Task.isCancelled else { return }
                if let latest { activation = latest }
                if savedKey { defaults.set(false, forKey: KeyboardSetup.offerPro) }
                updateSetupSections()
                if !editor.isFirstResponder && activation != nil { return }
            }
        }
    }

    private func updateSetupSections() {
        var next = homeSections
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: KeyboardSetup.offerPro),
           ProConnection.enabled || ProConnection.personal || defaults.bool(forKey: "pro.enrolled")
            || defaults.object(forKey: "pro.voice") != nil {
            defaults.set(false, forKey: KeyboardSetup.offerPro)
        }
        if activation == nil && !practiced {
            if UserDefaults.standard.bool(forKey: KeyboardSetup.visited) {
                next.insert((nil, [.tryKeyboard]), at: 0)
                next.insert((nil, [.setupHelp]), at: 1)
            } else {
                next.insert((nil, [.setup]), at: 0)
            }
        } else if !editor.isFirstResponder {
            if shouldOfferFullAccess {
                next.insert((nil, [.accessReminder]), at: 1)
            } else if defaults.bool(forKey: KeyboardSetup.offerPro) {
                next.insert((nil, [.proOffer]), at: 1)
            }
        }
        let finishedSteps = sections.first?.rows != [.practice] && next.first?.rows == [.practice]
        let changes = next.map { $0.rows }.difference(from: sections.map { $0.rows })
        guard !changes.isEmpty else { return }
        // Keep the practice cell attached and preserve the selection as setup disappears.
        UIView.performWithoutAnimation {
            tableView.performBatchUpdates {
                sections = next
                for change in changes {
                    switch change {
                    case .remove(let index, _, _):
                        tableView.deleteSections(IndexSet(integer: index), with: .none)
                    case .insert(let index, _, _):
                        tableView.insertSections(IndexSet(integer: index), with: .none)
                    }
                }
            }
        }
        if finishedSteps {
            // The removed steps can leave the first typed line behind the navigation bar.
            tableView.layoutIfNeeded()
            tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: false)
        }
        revealPractice()
    }

    private var systemGlobe: String {
        // iPhones with a home indicator put the system switch below the keys.
        // On other layouts it can share the row with MBoard's language globe.
        let belowKeys = traitCollection.userInterfaceIdiom == .phone && (view.window?.safeAreaInsets.bottom ?? 0) > 0
        return belowKeys ? "ကီးဘုတ်အောက်က 🌐" : "ဘယ်ဘက်အစွန်က 🌐"
    }

    private func openKeyboardGuide() {
        endTyping()
        let guide = KeyboardSetupGuide(systemGlobe: systemGlobe) { [weak self] in
            guard let self else { return }
            setupCheck?.cancel()
            activation = nil
            practiced = false
            updateSetupSections()
            tableView.scrollToRow(at: IndexPath(row: 0, section: 0), at: .top, animated: false)
            navigationController?.popViewController(animated: true)
        }
        let screen = UIHostingController(rootView: guide)
        screen.title = KeyboardSetupGuide.title
        screen.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(screen, animated: true)
    }

    private func focusPracticeAfterSetup() {
        if editor.window == nil, let section = sections.firstIndex(where: { $0.rows == [.practice] }) {
            tableView.scrollToRow(at: IndexPath(row: 0, section: section), at: .middle, animated: false)
            tableView.layoutIfNeeded()
        }
        editor.becomeFirstResponder()
    }

    @objc private func revealPractice() {
        guard editor.isFirstResponder else { return }
        tableView.scrollRectToVisible(practiceCell.frame, animated: false)
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        placeholder.isHidden = true
        #if DEBUG && targetEnvironment(simulator)
        if let sample = ProcessInfo.processInfo.environment["MBOARD_TRANSLATION_FIXTURE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                textView.text = sample
                let mode = ProcessInfo.processInfo.environment["MBOARD_TEST_RANGE"]
                let size = sample.utf16.count
                textView.selectedRange = mode == "all" ? NSRange(location: 0, length: size)
                    : NSRange(location: size, length: 0)
            }
        }
        #endif
    }

    func textViewDidChange(_ textView: UITextView) {
        // The edit completes the tutorial, not a check of the input method.
        // Don't inspect or store the text, or count just focusing the field.
        guard textView === editor, !practiced, textView.hasText, textView.markedTextRange == nil else { return }
        practiced = true
        UserDefaults.standard.set(true, forKey: KeyboardSetup.practiced)
        updateSetupSections()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        placeholder.isHidden = !textView.text.isEmpty
        checkKeyboardSetup()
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
        content.applyMyanmarSpacing()
        header.contentConfiguration = content
        header.isAccessibilityElement = true
        header.accessibilityIdentifier = "setupHeading.\(section)"
        header.accessibilityLabel = title
        header.accessibilityTraits = .header
        return header
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        switch row {
        case .practice: return practiceCell
        case .setup, .tryKeyboard:
            cell.selectionStyle = .none
            cell.contentConfiguration = UIHostingConfiguration { [systemGlobe] in
                KeyboardSetupCard(systemGlobe: systemGlobe, choosing: row == .tryKeyboard) { [weak self] in
                    if row == .tryKeyboard {
                        self?.focusPracticeAfterSetup()
                    } else {
                        KeyboardSetup.openSettings { opened in
                            if opened { self?.updateSetupSections() }
                            else { self?.openKeyboardGuide() }
                        }
                    }
                }
            }
            .margins(.all, 0)
            return cell
        case .proOffer:
            cell.selectionStyle = .none
            cell.contentConfiguration = UIHostingConfiguration {
                SetupProOffer { [weak self] accepted in
                    guard let self else { return }
                    UserDefaults.standard.set(false, forKey: KeyboardSetup.offerPro)
                    updateSetupSections()
                    if accepted { showPro(fromSetup: true) }
                }
            }
            .margins(.all, 0)
            return cell
        case .accessReminder:
            cell.selectionStyle = .none
            cell.contentConfiguration = UIHostingConfiguration {
                FullAccessReminder { [weak self] in
                    guard let self, shouldOfferFullAccess else { return }
                    UserDefaults.standard.set(true, forKey: KeyboardSetup.answered)
                    updateSetupSections()
                    checkKeyboardSetup()
                }
            }
            .margins(.all, 0)
            return cell
        case .onDemandDictation:
            content.text = "ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်"
            content.secondaryText = "Allow Full Access ကို ဖွင့်ထားပါ။"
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
        case .savedText:
            content.text = "သိမ်းထားသောစာများ"
            content.secondaryText = "Saved Text"
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.numberOfLines = 0
            content.textToSecondaryTextVerticalPadding = 8
            content.image = UIImage(systemName: "bookmark")
            content.imageProperties.reservedLayoutSize = CGSize(width: 42, height: 28)
            content.directionalLayoutMargins.top = 14
            content.directionalLayoutMargins.bottom = 14
            content.textProperties.color = view.tintColor
            cell.accessibilityIdentifier = "savedText"
            cell.accessoryType = .disclosureIndicator
        case .languages:
            content.text = KeyboardPreferencesController.Page.languages.rawValue
            content.directionalLayoutMargins.top = 12
            content.directionalLayoutMargins.bottom = 16
            content.textProperties.color = view.tintColor
            cell.accessibilityIdentifier = "openLanguages"
            cell.accessoryType = .disclosureIndicator
        case .savedAudio:
            content.text = SavedAudioView.title
            content.image = UIImage(systemName: "waveform.circle")
            content.imageProperties.reservedLayoutSize = CGSize(width: 42, height: 28)
            content.directionalLayoutMargins.top = 14
            content.directionalLayoutMargins.bottom = 14
            content.textProperties.color = view.tintColor
            cell.accessibilityIdentifier = "openSavedAudio"
            cell.accessoryType = .disclosureIndicator
        case .offlineTools:
            content.text = "Offline Tools"
            content.image = UIImage(systemName: "arrow.down.circle")
            content.imageProperties.reservedLayoutSize = CGSize(width: 42, height: 28)
            content.secondaryText = "Translation · Read Aloud · လက်ရေး"
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.numberOfLines = 0
            content.textProperties.color = view.tintColor
            cell.accessibilityIdentifier = "openOfflineTools"
            cell.accessoryType = .disclosureIndicator
        case .themes:
            content = themeRowContent(for: cell)
            cell.accessibilityIdentifier = "openThemes"
        case .setupHelp, .keyboardGuide:
            let help = row == .setupHelp
            content.text = help ? "MBoard ကို မတွေ့ရင်" : KeyboardSetupGuide.title
            content.textProperties.color = view.tintColor
            content.image = UIImage(systemName: help ? "questionmark.circle" : "book")
            content.imageProperties.reservedLayoutSize = CGSize(width: 42, height: 28)
            cell.accessibilityIdentifier = help ? "keyboardSetupHelp" : "keyboardSetupGuide"
            cell.accessoryType = .disclosureIndicator
        case .information:
            content.text = AppInformation.title
            content.textProperties.color = view.tintColor
            content.image = UIImage(systemName: "info.circle")
            content.imageProperties.reservedLayoutSize = CGSize(width: 42, height: 28)
            cell.accessibilityIdentifier = "appInformation"
        }
        content.textProperties.numberOfLines = 0
        content.applyMyanmarSpacing()
        cell.accessibilityTraits.insert(.button)
        cell.contentConfiguration = content
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = sections[indexPath.section].rows[indexPath.row]
        switch row {
        case .practice, .setup, .tryKeyboard, .accessReminder, .proOffer, .onDemandDictation: break
        case .setupHelp, .keyboardGuide:
            openKeyboardGuide()
        case .savedText:
            endTyping()
            let screen = UIHostingController(rootView: SavedTextLibrary())
            screen.title = "Saved Text"
            navigationController?.pushViewController(screen, animated: true)
        case .languages:
            endTyping()
            navigationController?.pushViewController(KeyboardPreferencesController(page: .languages), animated: true)
        case .information:
            openInformation()
        case .savedAudio:
            endTyping()
            present(UIHostingController(rootView: SavedAudioView()), animated: true)
        case .offlineTools:
            endTyping()
            let tools = OfflineTools { [weak self] in self?.openTool($0) }
            navigationController?.pushViewController(UIHostingController(rootView: tools), animated: true)
        case .themes:
            endTyping()
            let themes = ThemesController()
            themes.onThemeChange = { [weak self] in self?.refreshThemeRow() }
            let sheet = UINavigationController(rootViewController: themes)
            sheet.modalPresentationStyle = .pageSheet
            present(sheet, animated: true)
        }
    }

    func openTool(_ tool: OfflineSetupRequest.Tool) {
        endTyping()
        let screen: UIViewController
        switch tool {
        case .translation: screen = UIHostingController(rootView: TranslationSetup())
        case .voices: screen = UIHostingController(rootView: ReadingVoicesView())
        case .handwriting: screen = UIHostingController(rootView: HandwritingSetup())
        }
        navigationController?.pushViewController(screen, animated: true)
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
            if !enabled {
                ProConnection.enabled = false
                proButton.tintColor = .label
            }
            toggle.setOn(enabled, animated: true)
        } catch {
            toggle.setOn(directVoiceEnabled, animated: true)
            showSaveError()
        }
    }

    private func showSaveError() {
        let alert = UIAlertController(title: "ရွေးချယ်မှုကို မသိမ်းနိုင်ပါ", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "ပိတ်ရန်", style: .default))
        present(alert, animated: true)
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

extension UIListContentConfiguration {
    mutating func applyMyanmarSpacing() {
        if let title = MyanmarTypography.labelText(text, font: textProperties.font) {
            textProperties.numberOfLines = 0
            attributedText = title
        }
        if let detail = MyanmarTypography.labelText(secondaryText, font: secondaryTextProperties.font) {
            secondaryTextProperties.numberOfLines = 0
            secondaryAttributedText = detail
        }
    }
}

extension UITableViewCell {
    func configureSystemSettingsLink() {
        let configuration = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        let arrow = UIImageView(image: UIImage(systemName: "arrow.up.right", withConfiguration: configuration))
        arrow.tintColor = .secondaryLabel
        arrow.isAccessibilityElement = false
        accessoryView = arrow
        accessibilityHint = "Opens the Settings app"
    }
}

@MainActor
func openMBoardSystemSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}
