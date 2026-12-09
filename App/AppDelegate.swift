import SwiftUI
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if let assets = ModelAssets.all.first(where: { $0.pack.sessionID == identifier }) { assets.handleBackgroundEvents(completionHandler) }
        else { completionHandler() }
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
    func sceneDidEnterBackground(_ scene: UIScene) {
        RecordingSession.shared.backgrounded()
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = MBoardTabs()
        window.makeKeyAndVisible()
        self.window = window
    }
}

final class MBoardTabs: UITabBarController, UITabBarControllerDelegate {
    private let lastTabKey = "lastMBoardTab"

    override func viewDidLoad() {
        super.viewDidLoad()
        let notes = UIHostingController(rootView: VoiceNotesView(session: .shared))
        notes.tabBarItem = UITabBarItem(title: "Voice Notes", image: UIImage(systemName: "waveform"), tag: 0)
        let keyboard = UINavigationController(rootViewController: KeyboardPreferencesController())
        keyboard.tabBarItem = UITabBarItem(title: "Keyboard", image: UIImage(systemName: "keyboard"), tag: 1)
        viewControllers = [notes, keyboard]
        selectedIndex = UserDefaults.standard.string(forKey: lastTabKey) == "notes" ? 0 : 1
        delegate = self
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        UserDefaults.standard.set(selectedIndex == 0 ? "notes" : "keyboard", forKey: lastTabKey)
        if selectedIndex == 1 { RecordingSession.shared.backgrounded() }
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

final class KeyboardPracticeController: UIViewController, UITextViewDelegate {
    private let editor: UITextView = {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["MBOARD_TEST_MARKED_RANGE"] == "1" {
            return CompositionTestTextView()
        }
        #endif
        return UITextView()
    }()
    private let placeholder = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Try Keyboard"
        let hide = UIBarButtonItem(image: UIImage(systemName: "keyboard.chevron.compact.down"), style: .plain,
                                   target: self, action: #selector(hideKeyboard))
        hide.accessibilityLabel = "Dismiss Keyboard"
        hide.accessibilityIdentifier = "dismissPracticeKeyboard"
        navigationItem.leftBarButtonItem = hide
        let done = UIBarButtonItem(title: "Done", style: .plain, target: self, action: #selector(closePractice))
        done.accessibilityIdentifier = "closePractice"
        navigationItem.rightBarButtonItem = done
        view.backgroundColor = .systemGroupedBackground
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
        editor.autocorrectionType = .no
        editor.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        editor.delegate = self
        placeholder.text = "ဒီနေရာမှာ စာရိုက်စမ်းကြည့်ပါ။"
        placeholder.font = .preferredFont(forTextStyle: .body)
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.numberOfLines = 0
        placeholder.isAccessibilityElement = false
        editor.backgroundColor = .secondarySystemGroupedBackground
        editor.layer.cornerRadius = 14
        editor.layer.cornerCurve = .continuous
        editor.keyboardDismissMode = .onDrag
        editor.alwaysBounceVertical = true
        editor.translatesAutoresizingMaskIntoConstraints = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(editor)
        editor.addSubview(placeholder)
        let safe = view.safeAreaLayoutGuide
        let width = editor.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -40)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            editor.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            editor.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            width,
            editor.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            editor.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12),
            placeholder.leadingAnchor.constraint(equalTo: editor.frameLayoutGuide.leadingAnchor, constant: 17),
            placeholder.trailingAnchor.constraint(equalTo: editor.frameLayoutGuide.trailingAnchor, constant: -17),
            placeholder.topAnchor.constraint(equalTo: editor.frameLayoutGuide.topAnchor, constant: 12)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        editor.becomeFirstResponder()
    }

    @objc private func hideKeyboard() { editor.resignFirstResponder() }

    @objc private func closePractice() { dismiss(animated: true) }

    override func accessibilityPerformEscape() -> Bool {
        editor.isFirstResponder ? editor.resignFirstResponder() : super.accessibilityPerformEscape()
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholder.isHidden = !textView.text.isEmpty
    }
}

@MainActor
func openMBoardSystemSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}
