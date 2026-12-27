import UIKit

final class ThemesController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let table = UITableView(frame: .zero, style: .insetGrouped)
    var onThemeChange: (() -> Void)?
    private var selected = KeyboardTheme.current {
        didSet { if selected != oldValue { onThemeChange?() } }
    }
    private var customs: [CustomColorTheme] = []
    private let toolbarSwitch = UISwitch()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Themes"
        toolbarSwitch.accessibilityLabel = "Use Theme Behind Toolbar"
        toolbarSwitch.addTarget(self, action: #selector(updateToolbarPreference), for: .valueChanged)
        let close = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closeThemes))
        close.accessibilityIdentifier = "closeThemes"
        navigationItem.leftBarButtonItem = close
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(createTheme))
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Create Theme"
        view.backgroundColor = .systemGroupedBackground
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)
        let safe = view.safeAreaLayoutGuide
        let width = table.widthAnchor.constraint(equalTo: safe.widthAnchor)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            width, table.widthAnchor.constraint(lessThanOrEqualToConstant: SetupLayout.maximumWidth),
            table.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            table.topAnchor.constraint(equalTo: view.topAnchor),
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    @objc private func closeThemes() { dismiss(animated: true) }

    @objc private func createTheme() {
        navigationController?.pushViewController(ColorThemeEditor(theme: nil), animated: true)
    }

    @objc private func refresh() {
        customs = (try? CustomColorTheme.load()) ?? []
        selected = .current
        toolbarSwitch.isOn = KeyboardPreferences.load(from: KeyboardPreferences.sharedFile).themeBehindToolbar ?? false
        table.reloadData()
    }

    @objc private func updateToolbarPreference() {
        let file = KeyboardPreferences.sharedFile
        var preferences = KeyboardPreferences.load(from: file)
        preferences.themeBehindToolbar = toolbarSwitch.isOn
        do {
            try preferences.save(to: file)
            table.reloadRows(at: [IndexPath(row: 0, section: 0)], with: .none)
        } catch {
            refresh()
            let alert = UIAlertController(title: "Couldn’t save toolbar setting", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection)
            || traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory {
            table.reloadData()
        }
    }

    func numberOfSections(in tableView: UITableView) -> Int { customs.isEmpty ? 2 : 3 }

    private func isCustomSection(_ section: Int) -> Bool { !customs.isEmpty && section == 1 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard !customs.isEmpty, section > 0 else { return nil }
        return isCustomSection(section) ? "My Themes" : "Built-in"
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return 2 }
        return isCustomSection(section) ? customs.count : KeyboardTheme.builtIns.count
    }

    private func theme(at indexPath: IndexPath) -> KeyboardTheme {
        isCustomSection(indexPath.section) ? .custom(customs[indexPath.row]) : KeyboardTheme.builtIns[indexPath.row]
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 && indexPath.row == 0 {
            return ThemePreviewCell(theme: selected, themeBehindToolbar: toolbarSwitch.isOn)
        }
        let cell = UITableViewCell()
        if indexPath.section == 0 {
            var content = cell.defaultContentConfiguration()
            content.text = toolbarSwitch.accessibilityLabel
            cell.contentConfiguration = content
            cell.accessoryView = toolbarSwitch
            cell.selectionStyle = .none
            return cell
        }
        let theme = theme(at: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = theme.title
        content.applyMyanmarSpacing()
        content.image = theme.swatch(in: traitCollection)
        cell.accessibilityIdentifier = "theme." + theme.id
        cell.accessibilityTraits.insert(.button)
        if theme == selected {
            cell.accessoryType = .checkmark
            cell.accessibilityTraits.insert(.selected)
        }
        if case .custom(let custom) = theme {
            cell.accessoryType = .detailButton
            if theme == selected { content.secondaryText = "Selected" }
            cell.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Edit Theme") { [weak self] _ in
                self?.edit(custom)
                return true
            }]
        }
        cell.contentConfiguration = content
        return cell
    }

    private func edit(_ theme: CustomColorTheme) {
        navigationController?.pushViewController(ColorThemeEditor(theme: theme), animated: true)
    }

    func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        if case .custom(let theme) = theme(at: indexPath) { edit(theme) }
    }

    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        indexPath.section == 0 ? nil : indexPath
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        table.deselectRow(at: indexPath, animated: true)
        let theme = theme(at: indexPath)
        guard theme != selected else { return }
        guard theme.save() else {
            let alert = UIAlertController(title: "Couldn’t save theme", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        selected = theme
        table.reloadData()
    }
}
