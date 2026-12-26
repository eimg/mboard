import UIKit

final class KeyboardPreferencesController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    enum Page: String {
        case preferences = "Keyboard Preferences"
        case languages = "ကီးဘုတ်ဘာသာစကားများ"
    }

    private let page: Page

    init(page: Page = .preferences) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let file = KeyboardPreferences.sharedFile
    private lazy var hapticPreview = KeyboardHaptics(view: view)
    private var scale = KeyboardScale()
    private var preferences = KeyboardPreferences()
    private var languageNotice: String?
    private var activeChoices = KeyboardPreferences.Choices()

    private enum Section: Int, CaseIterable {
        case capitalization, keyAlternatives, alternateGesture, numberRow, emojiRow, keyboardHeight, keycapFontSize
        case haptics, hapticStrength, tapSound, longPressDelay, aaCorrection, englishLabelSize
        case tapSoundVolume, languages, supplementary

        var adjustment: KeyboardAdjustment? {
            switch self {
            case .keyboardHeight: return .height
            case .keycapFontSize: return .burmeseLabels
            case .englishLabelSize: return .englishLabels
            default: return nil
            }
        }

        var title: String {
            switch self {
            case .languages: return Page.languages.rawValue
            case .supplementary: return "အပိုအက္ခရာများ"
            case .aaCorrection: return "ရေးချ (ာ) နှင့် မောက်ချ (ါ) ကို အလိုအလျောက်"
            case .capitalization: return "အင်္ဂလိပ်စာများစာလုံးကြီးနှင့်စခြင်း"
            case .keyAlternatives: return "အစားထိုးအက္ခရာများ"
            case .alternateGesture: return "Double-tap နဲ့ အစားထိုးအက္ခရာရွေး"
            case .numberRow: return "၁၂၃ ဂဏန်းတန်း"
            case .emojiRow: return "Emoji တန်း"
            case .keyboardHeight: return "ကီးဘုတ်အမြင့်"
            case .keycapFontSize: return "မြန်မာကီးစာလုံးအရွယ်အစား"
            case .englishLabelSize: return "အင်္ဂလိပ်ကီးစာလုံးအရွယ်အစား"
            case .haptics: return "ခလုတ်နှိပ်ချိန်တုန်ခါမှု (Haptic Feedback)"
            case .hapticStrength: return "တုန်ခါမှုအား (Haptic Strength)"
            case .tapSound: return "ခလုတ်နှိပ်သံ"
            case .tapSoundVolume: return "ခလုတ်နှိပ်သံ အတိုးအကျယ် (Tap Sound Volume)"
            case .longPressDelay: return "ဖိထားရန်လိုအပ်ချိန် (Long-press Delay)"
            }
        }
    }

    private struct Choice {
        let id: String
        let title: String
        let example: String?
    }

    private static let preferenceSections: [Section] = [
        .capitalization, .keyAlternatives, .alternateGesture, .numberRow, .emojiRow,
        .keyboardHeight,
        .keycapFontSize, .englishLabelSize, .haptics, .hapticStrength, .tapSound, .tapSoundVolume,
        .longPressDelay, .aaCorrection
    ].filter { KeyboardHaptics.isSupported || ($0 != .haptics && $0 != .hapticStrength) }
    private var sections: [Section] = []
    private let capitalizationStyles = CapitalizationStyle.allCases
    private let enabledStates = [true, false]

    @objc private func closePreferences() {
        dismiss(animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = page.rawValue
        if page == .preferences {
            let close = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closePreferences))
            close.accessibilityIdentifier = "closeKeyboardPreferences"
            navigationItem.leftBarButtonItem = close
        }
        view.backgroundColor = .systemGroupedBackground
        tableView.backgroundColor = .clear
        tableView.accessibilityIdentifier = page == .languages ? "regionalLanguages" : "keyboardPreferences"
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
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: SetupLayout.maximumWidth),
            fullWidth,
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadChoices()
    }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .languages: return TypingLayout.all.count
        case .supplementary: return 1
        case .capitalization: return capitalizationStyles.count
        case .alternateGesture: return AlternateGesture.allCases.count
        case .keyAlternatives, .numberRow, .emojiRow, .aaCorrection: return enabledStates.count
        case .tapSound: return TapSound.allCases.count + 1
        case .tapSoundVolume: return TapSoundVolume.allCases.count
        case .haptics: return HapticMode.allCases.count + 1
        case .hapticStrength: return 1
        case .longPressDelay: return LongPressDelay.allCases.count
        case .keyboardHeight, .keycapFontSize, .englishLabelSize: return 1
        }
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard sections[section] != .languages else { return nil }
        let header = UITableViewHeaderFooterView(reuseIdentifier: nil)
        let title = sections[section].title
        let label = makeGuideTextView(title, style: .footnote, color: .secondaryLabel,
                                      spacing: .primary, traits: traitCollection)
        label.isAccessibilityElement = true
        label.accessibilityLabel = title
        label.accessibilityIdentifier = "keyboardPreferences.header.\(sections[section].rawValue)"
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
        let section = sections[indexPath.section]
        switch section {
        case .languages:
            let language = TypingLayout.all[indexPath.row]
            let hint: String?
            switch language {
            case .burmese: hint = languageNotice
            case .english: hint = "တိုင်းရင်းသားဘာသာစကားများအတွက် ă၊ ṭ၊ ā၊ ø စသည့် အက္ခရာများကို ဖိထားပြီး ရိုက်နိုင်သည်။"
            case .regional: hint = nil
            }
            return (Choice(id: language.code, title: language.preference, example: hint),
                    activeChoices.layouts.contains(language))
        case .supplementary:
            return (Choice(id: "paliSanskrit", title: "ပါဠိနှင့် သက္ကတ အက္ခရာများ",
                           example: "မြန်မာ၊ တအာင်းနှင့် ပအိုဝ်ႏ ကီးဘုတ်များတွင် အသုံးပြုနိုင်သည်။"),
                    activeChoices.paliSanskrit)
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
        case .numberRow, .emojiRow:
            let emoji = sections[indexPath.section] == .emojiRow
            let enabled = enabledStates[indexPath.row]
            let id = (emoji ? "emojiRow" : "numberRow") + (enabled ? ".on" : ".off")
            return (Choice(id: id,
                           title: enabled ? "ပင်မကီးဘုတ်တွင်ပြပါ" : "ပင်မကီးဘုတ်တွင်မပြပါနှင့်", example: nil),
                    enabled == (emoji ? activeChoices.emojiRow : activeChoices.numberRow))
        case .keyboardHeight:
            return (Choice(id: "keyboardHeight", title: "Keyboard Height", example: nil), false)
        case .keycapFontSize:
            return (Choice(id: "burmeseLabels", title: "Burmese Key Label Size", example: nil), false)
        case .englishLabelSize:
            return (Choice(id: "englishLabels", title: "English Key Label Size", example: nil), false)
        case .hapticStrength:
            return (Choice(id: "hapticStrength", title: "Haptic Strength", example: nil), false)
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
            let sound = TapSound.allCases[indexPath.row]
            let title: String
            switch sound {
            case .off: title = "ပိတ်ထားမည်"
            case .system: title = "စနစ်၏ ခလုတ်နှိပ်သံ"
            case .mboard: title = "MBoard ခလုတ်နှိပ်သံ"
            }
            return (Choice(id: "tapSound." + sound.rawValue, title: title, example: nil),
                    sound == activeChoices.tapSound)
        case .tapSoundVolume:
            let volume = TapSoundVolume.allCases[indexPath.row]
            let title: String
            switch volume {
            case .soft: title = "တိုးတိုး"
            case .normal: title = "ပုံမှန်"
            case .strong: title = "ကျယ်ကျယ်"
            }
            return (Choice(id: "tapSoundVolume." + volume.rawValue, title: title, example: nil),
                    volume == activeChoices.tapSoundVolume)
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

    private func fitLabels(_ control: KeyboardSizeControl) {
        guard control.setting != .height, let scene = view.window?.windowScene else { return }
        // A sheet can be substantially narrower than the keyboard. Estimate
        // normal portrait keys from the scene, never the preferences table.
        let window = scene.coordinateSpace.bounds.size
        let width = min(window.width, window.height)
        let language: Language = control.setting == .burmeseLabels ? .burmese : .english
        let sizing = KeyboardSizing(isPad: traitCollection.userInterfaceIdiom == .pad, width: width,
                                    availableHeight: max(window.width, window.height), compact: false,
                                    language: language, numberRow: activeChoices.numberRow,
                                    emojiRow: activeChoices.emojiRow, heightPercent: scale.height)
        let margins = scale[landscape: false].margins(in: width)
        let key = CGSize(width: (width - margins.left - margins.right - 8 - 9 * KeyboardSizing.columnSpacing) / 10,
                         height: sizing.letterKeyHeight)
        control.fit(key: key, scale: sizing.keyScale, hints: activeChoices.keyAlternatives)
    }

    private func refreshLabelRanges() {
        for cell in tableView.visibleCells {
            for case let control as KeyboardSizeControl in cell.contentView.subviews { fitLabels(control) }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        refreshLabelRanges()
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let (choice, selected) = choice(at: indexPath)
        let cell = UITableViewCell()
        let adjustment: PercentControl?
        if let setting = sections[indexPath.section].adjustment {
            cell.accessibilityIdentifier = choice.id
            cell.selectionStyle = .none
            let control = KeyboardSizeControl(setting, percent: scale[setting])
            fitLabels(control)
            control.changed = { [weak self] value in
                guard let self, value != scale[setting] else { return }
                var next = scale
                next[setting] = value
                if next.save() {
                    scale = next
                    if setting == .height { refreshLabelRanges() }
                } else {
                    reloadChoices()
                    showSaveError()
                }
            }
            adjustment = control
        } else if sections[indexPath.section] == .hapticStrength {
            cell.selectionStyle = .none
            let control = PercentControl(identifier: choice.id, title: choice.title,
                                         percent: activeChoices.hapticStrength.percent, range: 10...100,
                                         resetValue: HapticStrength.gentle.percent, enabled: activeChoices.haptics != .off)
            control.changed = { [weak self] percent in self?.setStrength(percent) }
            adjustment = control
        } else {
            adjustment = nil
        }
        if let control = adjustment {
            control.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(control)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([
                control.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                control.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
                control.topAnchor.constraint(equalTo: margins.topAnchor),
                control.bottomAnchor.constraint(equalTo: margins.bottomAnchor)
            ])
            return cell
        }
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
        let section = sections[indexPath.section]
        let hasSwitch = section == .languages || section == .supplementary
        // Myanmar glyphs sit low in TextKit's line box. Shift the whole label
        // stack up without changing the row height or the switch's center.
        let padding: CGFloat = 10
        let bodyMetrics = UIFontMetrics(forTextStyle: .body)
        let lift = hasSwitch ? min(padding, bodyMetrics.scaledValue(for: 4, compatibleWith: traitCollection) - 2) : 0
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: padding - lift),
            stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -padding - lift)
        ])
        if hasSwitch {
            let toggle = UISwitch()
            toggle.isOn = selected
            if section == .supplementary && !activeChoices.supportsPali {
                toggle.isEnabled = false
                stack.alpha = 0.45
            }
            toggle.accessibilityLabel = choice.title
            toggle.accessibilityHint = choice.example
            toggle.accessibilityIdentifier = choice.id
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let self, let toggle else { return }
                setToggle(at: indexPath, enabled: toggle.isOn)
            }, for: .valueChanged)
            cell.accessibilityIdentifier = choice.id + "Row"
            cell.accessoryView = toggle
            cell.selectionStyle = .none
            return cell
        }
        if shortcut && sections[indexPath.section] == .haptics {
            cell.configureSystemSettingsLink()
        } else {
            cell.accessoryType = shortcut ? .disclosureIndicator : (selected ? .checkmark : .none)
        }
        cell.isAccessibilityElement = true
        cell.accessibilityIdentifier = choice.id
        cell.accessibilityLabel = choice.title
        cell.accessibilityValue = choice.example
        cell.accessibilityTraits = selected ? [.button, .selected] : .button
        return cell
    }

    private func isNavigationRow(_ indexPath: IndexPath) -> Bool {
        switch sections[indexPath.section] {
        case .haptics: return indexPath.row == HapticMode.allCases.count
        case .tapSound: return indexPath.row == TapSound.allCases.count
        default: return false
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if isNavigationRow(indexPath) {
            if sections[indexPath.section] == .tapSound {
                navigationController?.pushViewController(SetupGuideController(.tapSound), animated: true)
            } else {
                openMBoardSystemSettings()
            }
            return
        }
        var updated = preferences
        switch sections[indexPath.section] {
        case .languages, .supplementary:
            setToggle(at: indexPath, enabled: !choice(at: indexPath).selected)
            return
        case .aaCorrection: updated.correctsAA = enabledStates[indexPath.row]
        case .capitalization: updated.capitalization = capitalizationStyles[indexPath.row]
        case .alternateGesture: updated.alternateGesture = AlternateGesture.allCases[indexPath.row]
        case .keyAlternatives: updated.keyAlternatives = enabledStates[indexPath.row]
        case .numberRow: updated.numberRow = enabledStates[indexPath.row]
        case .emojiRow: updated.emojiRow = enabledStates[indexPath.row]
        case .haptics: updated.haptics = HapticMode.allCases[indexPath.row]
        case .hapticStrength:
            return
        case .longPressDelay: updated.longPressDelay = LongPressDelay.allCases[indexPath.row]
        case .tapSound:
            updated.tapSoundMode = TapSound.allCases[indexPath.row]
            updated.tapSound = nil
        case .tapSoundVolume:
            let volume = TapSoundVolume.allCases[indexPath.row]
            let state = DictationBridge.shared?.state()
            if state == nil || state?.microphoneReleased == true { volume.play() }
            updated.tapSoundVolume = volume
        case .keyboardHeight, .keycapFontSize, .englishLabelSize: return
        }
        save(updated)
    }

    private func setToggle(at indexPath: IndexPath, enabled: Bool) {
        var updated = preferences
        languageNotice = nil
        if sections[indexPath.section] == .supplementary {
            guard activeChoices.supportsPali else { return }
            updated.paliSanskrit = enabled
        } else {
            let language = TypingLayout.all[indexPath.row]
            if updated.setLayout(language, enabled: enabled, current: activeChoices) {
                languageNotice = "အနည်းဆုံး ဘာသာစကားတစ်ခု ဖွင့်ထားရန် လိုအပ်ပါတယ်။"
            }
        }
        if updated == preferences { reloadChoices() }
        else { save(updated) }
        if let languageNotice {
            tableView.scrollToRow(at: IndexPath(row: 0, section: 0), at: .top, animated: false)
            UIAccessibility.post(notification: .announcement, argument: languageNotice)
        }
    }

    private func setStrength(_ percent: Int) {
        guard activeChoices.haptics != .off else { return }
        hapticPreview.play(HapticStrength(percent))
        guard preferences.hapticPercent != percent else { return }
        do {
            // Keep the tracking slider alive throughout the drag.
            preferences.hapticPercent = percent
            try preferences.save(to: file)
            activeChoices.hapticStrength = HapticStrength(percent)
        } catch {
            reloadChoices()
            showSaveError()
        }
    }

    private func save(_ updated: KeyboardPreferences) {
        guard updated != preferences else { return }
        do {
            try updated.save(to: file)
            reloadChoices()
        } catch {
            reloadChoices()
            showSaveError()
        }
    }

    private func showSaveError() {
        let alert = UIAlertController(title: "Setting ကို သိမ်းလို့မရပါ", message: "ထပ်စမ်းကြည့်ပါ။", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    @objc private func reloadChoices() {
        preferences = KeyboardPreferences.load(from: file)
        activeChoices = preferences.activeChoices(from: file)
        sections = page == .languages ? [.languages, .supplementary] : Self.preferenceSections.filter {
            $0 != .tapSoundVolume || activeChoices.tapSound == .mboard
        }
        scale = .current(activeChoices)
        tableView.reloadData()
    }

    @objc private func contentSizeDidChange() {
        tableView.reloadData()
    }
}
