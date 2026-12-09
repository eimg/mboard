import AVFoundation
import SwiftUI
import UIKit

final class KeyboardPreferencesController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let file = KeyboardPreferences.sharedFile
    private var activeChoices = KeyboardPreferences.Choices()

    private enum Section: Int, CaseIterable {
        case capitalization, keyAlternatives, alternateGesture, numberRow, keyboardHeight, keycapFontSize, haptics, tapSound, longPressDelay, aaCorrection

        var title: String {
            switch self {
            case .aaCorrection: return "ရေးချ (ာ) နှင့် မောက်ချ (ါ) ကို အလိုအလျောက်"
            case .capitalization: return "အင်္ဂလိပ်စာများစာလုံးကြီးနှင့်စခြင်း"
            case .keyAlternatives: return "အစားထိုးအက္ခရာများ"
            case .alternateGesture: return "Double-tap နဲ့ အစားထိုးအက္ခရာရွေး"
            case .numberRow: return "၁၂၃ ဂဏန်းတန်း"
            case .keyboardHeight: return "ကီးဘုတ်အမြင့်"
            case .keycapFontSize: return "မြန်မာကီးစာလုံးအရွယ်အစား"
            case .haptics: return "ခလုတ်နှိပ်ချိန်တုန်ခါမှု (Haptic Feedback)"
            case .tapSound: return "ခလုတ်နှိပ်သံ"
            case .longPressDelay: return "ဖိထားရန်လိုအပ်ချိန် (Long-press Delay)"
            }
        }
    }

    private struct Choice {
        let id: String
        let title: String
        let example: String?
    }

    private let sections = Section.allCases.filter { $0 != .haptics || KeyboardHaptics.isSupported }
    private let capitalizationStyles = CapitalizationStyle.allCases
    private let enabledStates = [true, false]

    private enum Tool: Int, CaseIterable { case setup, themes, onDemandDictation }
    private lazy var practice = UINavigationController(rootViewController: KeyboardPracticeController())

    @objc private func openPractice() {
        present(practice, animated: true)
    }

    @objc private func openInformation() {
        present(UIHostingController(rootView: AppInformation()), animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "Keyboard"
        let info = UIBarButtonItem(image: UIImage(systemName: "info.circle"), style: .plain,
                                   target: self, action: #selector(openInformation))
        info.accessibilityLabel = "App Information"
        info.accessibilityIdentifier = "appInformation"
        navigationItem.leftBarButtonItem = info
        let test = UIBarButtonItem(image: UIImage(systemName: "keyboard"), style: .plain,
                                   target: self, action: #selector(openPractice))
        test.accessibilityLabel = "Try Keyboard"
        test.accessibilityIdentifier = "openPractice"
        navigationItem.rightBarButtonItem = test
        view.backgroundColor = .systemGroupedBackground
        tableView.backgroundColor = .clear
        tableView.accessibilityIdentifier = "keyboardPreferences"
        tableView.dataSource = self
        tableView.delegate = self
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NotificationCenter.default.addObserver(self, selector: #selector(contentSizeDidChange),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadChoices),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)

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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadChoices()
    }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count + 1 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return Tool.allCases.count }
        switch sections[section - 1] {
        case .capitalization: return capitalizationStyles.count
        case .alternateGesture: return AlternateGesture.allCases.count
        case .keyAlternatives, .numberRow, .aaCorrection: return enabledStates.count
        case .tapSound: return enabledStates.count + 1
        case .haptics: return HapticMode.allCases.count + 1
        case .longPressDelay: return LongPressDelay.allCases.count
        case .keyboardHeight: return KeyboardHeight.allCases.count
        case .keycapFontSize: return KeycapFontSize.allCases.count
        }
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section > 0 else { return nil }
        let header = UITableViewHeaderFooterView(reuseIdentifier: nil)
        let title = sections[section - 1].title
        let label = makeGuideTextView(title, style: .footnote, color: .secondaryLabel,
                                      spacing: .primary, traits: traitCollection)
        label.isAccessibilityElement = true
        label.accessibilityLabel = title
        label.accessibilityIdentifier = "keyboardPreferences.header.\(sections[section - 1].rawValue)"
        label.accessibilityTraits.insert(.header)
        header.contentView.addSubview(label)
        let margins = header.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            label.topAnchor.constraint(equalTo: header.contentView.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: header.contentView.bottomAnchor, constant: -8)
        ])
        return header
    }

    private func choice(at indexPath: IndexPath) -> (Choice, selected: Bool) {
        let section = sections[indexPath.section - 1]
        switch section {
        case .aaCorrection:
            let enabled = enabledStates[indexPath.row]
            return (Choice(id: enabled ? "aaCorrection.on" : "aaCorrection.off",
                           title: enabled ? "ပြင်ပါ" : "မပြင်ပါနှင့်", example: nil),
                    enabled == activeChoices.correctsAA)
        case .alternateGesture:
            let gesture = AlternateGesture.allCases[indexPath.row]
            let id: String
            let title: String
            switch gesture {
            case .doubleTap: (id, title) = ("on", "အသုံးပြုမည်")
            case .doubleTapBurmeseOnly: (id, title) = ("burmeseOnly", "မြန်မာအတွက်သာအသုံးပြုမည်")
            case .longPress: (id, title) = ("off", "အသုံးမပြုပါ")
            }
            return (Choice(id: "doubleTapAlternates." + id, title: title, example: nil),
                    gesture == activeChoices.alternateGesture)
        case .keyAlternatives:
            let enabled = enabledStates[indexPath.row]
            return (Choice(id: enabled ? "keyAlternatives.on" : "keyAlternatives.off",
                           title: enabled ? "ပင်မကီးဘုတ်တွင်ပြပါ" : "ပင်မကီးဘုတ်တွင်မပြပါနှင့်", example: nil),
                    enabled == activeChoices.keyAlternatives)
        case .numberRow:
            let enabled = enabledStates[indexPath.row]
            return (Choice(id: enabled ? "numberRow.on" : "numberRow.off",
                           title: enabled ? "ပင်မကီးဘုတ်တွင်ပြပါ" : "ပင်မကီးဘုတ်တွင်မပြပါနှင့်", example: nil),
                    enabled == activeChoices.numberRow)
        case .keyboardHeight:
            let height = KeyboardHeight.allCases[indexPath.row]
            return (Choice(id: "keyboardHeight." + height.rawValue,
                           title: height == .default ? "ပုံမှန်အတိုင်းထားမည်" : "ပိုမြှင့်ထားမည်", example: nil),
                    height == activeChoices.keyboardHeight)
        case .keycapFontSize:
            let size = KeycapFontSize.allCases[indexPath.row]
            return (Choice(id: "keycapFontSize." + size.rawValue,
                           title: size == .default ? "ကြီးမည်" : "သေးမည်", example: nil),
                    size == activeChoices.keycapFontSize)
        case .haptics:
            if isNavigationRow(indexPath) {
                return (Choice(id: "haptics.openFullAccess", title: "Full Access Setting ဖွင့်ရန်", example: nil), false)
            }
            let mode = HapticMode.allCases[indexPath.row]
            let title: String
            switch mode {
            case .everyKeypress: title = "နှိပ်လိုက်တိုင်း"
            case .alternatesOnly: title = "ဖိ၍ရွေးချိန်တွင်သာ"
            case .off: title = "ပိတ်ထားပါ"
            }
            return (Choice(id: "haptics." + mode.rawValue, title: title, example: nil), mode == activeChoices.haptics)
        case .tapSound:
            if isNavigationRow(indexPath) {
                return (Choice(id: "tapSound.guide", title: SetupGuide.tapSound.title, example: nil), false)
            }
            let enabled = indexPath.row == 1
            return (Choice(id: enabled ? "tapSound.on" : "tapSound.off",
                           title: enabled ? "ဖွင့်ထားမည်" : "ပိတ်ထားမည်", example: nil),
                    enabled == activeChoices.tapSound)
        case .longPressDelay:
            let delay = LongPressDelay.allCases[indexPath.row]
            let title: String
            switch delay {
            case .short: title = "တို"
            case .normal: title = "ပုံမှန်"
            case .long: title = "ရှည်"
            }
            return (Choice(id: "longPressDelay." + delay.rawValue, title: title, example: nil),
                    delay == activeChoices.longPressDelay)
        case .capitalization:
            return capitalizationChoice(at: indexPath.row)
        }
    }

    private func capitalizationChoice(at row: Int) -> (Choice, selected: Bool) {
        let style = capitalizationStyles[row]
        let title: String
        let example: String
        switch style {
        case .off: (title, example) = ("ပိတ်ထားပါ", "hello. see you soon.")
        case .sentenceStarts: (title, example) = ("အင်္ဂလိပ်စာကြောင်းသီးသန့်မှသာ စမည်", "The team meets today.")
        case .firstEnglishWord: (title, example) = ("မြန်မာစာနောက် ပထမဆုံးအင်္ဂလိပ်စာလုံး", "ဒီနေ့ Team meeting")
        case .everyEnglishWord: (title, example) = ("မြန်မာနောက် အင်္ဂလိပ်စာလုံးတိုင်း", "ဒီနေ့ Team Meeting")
        }
        return (Choice(id: "capitalization." + style.rawValue, title: title, example: example),
                style == activeChoices.capitalization)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 { return toolCell(Tool.allCases[indexPath.row]) }
        let (choice, selected) = choice(at: indexPath)
        let cell = UITableViewCell()
        let shortcut = isNavigationRow(indexPath)
        let title = makeGuideTextView(choice.title, style: .body, color: shortcut ? view.tintColor : .label,
                                     spacing: .primary, traits: traitCollection)
        let stack = UIStackView(arrangedSubviews: [title])
        if let example = choice.example {
            stack.addArrangedSubview(makeGuideTextView(example, style: .subheadline, color: .secondaryLabel,
                                                      spacing: .secondary, traits: traitCollection))
        }
        stack.axis = .vertical
        stack.spacing = 4
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10)
        ])
        cell.accessoryType = shortcut ? .disclosureIndicator : (selected ? .checkmark : .none)
        cell.isAccessibilityElement = true
        cell.accessibilityIdentifier = choice.id
        cell.accessibilityLabel = choice.title
        cell.accessibilityValue = choice.example
        cell.accessibilityTraits = selected ? [.button, .selected] : .button
        return cell
    }

    private func isNavigationRow(_ indexPath: IndexPath) -> Bool {
        switch sections[indexPath.section - 1] {
        case .haptics: return indexPath.row == HapticMode.allCases.count
        case .tapSound: return indexPath.row == enabledStates.count
        default: return false
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            switch Tool.allCases[indexPath.row] {
            case .setup: navigationController?.pushViewController(KeyboardSetupController(), animated: true)
            case .themes: navigationController?.pushViewController(ThemesController(), animated: true)
            case .onDemandDictation: break
            }
            return
        }
        if isNavigationRow(indexPath) {
            if sections[indexPath.section - 1] == .tapSound {
                navigationController?.pushViewController(SetupGuideController(.tapSound), animated: true)
            } else {
                openMBoardSystemSettings()
            }
            return
        }
        let current = KeyboardPreferences.load(from: file)
        var updated = current
        switch sections[indexPath.section - 1] {
        case .aaCorrection: updated.correctsAA = enabledStates[indexPath.row]
        case .capitalization: updated.capitalization = capitalizationStyles[indexPath.row]
        case .alternateGesture: updated.alternateGesture = AlternateGesture.allCases[indexPath.row]
        case .keyAlternatives: updated.keyAlternatives = enabledStates[indexPath.row]
        case .numberRow: updated.numberRow = enabledStates[indexPath.row]
        case .haptics: updated.haptics = HapticMode.allCases[indexPath.row]
        case .longPressDelay: updated.longPressDelay = LongPressDelay.allCases[indexPath.row]
        case .tapSound: updated.tapSound = indexPath.row == 1
        case .keyboardHeight: updated.keyboardHeight = KeyboardHeight.allCases[indexPath.row]
        case .keycapFontSize: updated.keycapFontSize = KeycapFontSize.allCases[indexPath.row]
        }
        guard updated != current else { return }
        do {
            try updated.save(to: file)
            reloadChoices()
        } catch {
            let alert = UIAlertController(title: "Setting ကို သိမ်းလို့မရပါ", message: "ထပ်စမ်းကြည့်ပါ။", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
        }
    }

    @objc private func reloadChoices() {
        let preferences = KeyboardPreferences.load(from: file)
        activeChoices = preferences.activeChoices(from: file)
        tableView.reloadData()
    }

    @objc private func contentSizeDidChange() {
        tableView.reloadData()
    }

    private func toolCell(_ row: Tool) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = cell.defaultContentConfiguration()
        switch row {
        case .setup:
            content.text = "Keyboard ထည့်ရန်"
            content.image = UIImage(systemName: "keyboard.badge.ellipsis")
            cell.accessibilityIdentifier = "openKeyboardSetup"
        case .themes:
            let theme = KeyboardTheme.current
            content.text = "Themes"
            content.image = theme.swatch(in: traitCollection)
            content.secondaryText = theme.title
            content.secondaryTextProperties.color = .secondaryLabel
            cell.accessibilityIdentifier = "openThemes"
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
        }
        content.textProperties.numberOfLines = 0
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityTraits.insert(.button)
        cell.contentConfiguration = content
        return cell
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
        var preferences = KeyboardPreferences.load(from: file)
        preferences.onDemandDictation = enabled
        do {
            try preferences.save(to: file)
            toggle.setOn(enabled, animated: true)
            reloadChoices()
        } catch {
            toggle.setOn(directVoiceEnabled, animated: true)
            let alert = UIAlertController(title: "ရွေးချယ်မှုကို မသိမ်းနိုင်ပါ", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "ပိတ်ရန်", style: .default))
            present(alert, animated: true)
        }
    }
}
