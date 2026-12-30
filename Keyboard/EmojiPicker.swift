import Accessibility
import CoreText
import UIKit

private final class EmojiGrid: UICollectionView {
    private let flow = UICollectionViewFlowLayout()

    init() {
        flow.minimumLineSpacing = 0
        flow.minimumInteritemSpacing = 0
        super.init(frame: .zero, collectionViewLayout: flow)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic grid") }

    override func layoutSubviews() {
        // Recents remain a single section of eight. Use the extra columns for
        // the catalog and search without changing the phone layout.
        let columns = traitCollection.userInterfaceIdiom == .pad && bounds.width >= 600
            ? min(24, Int(bounds.width / 52)) : EmojiRecents.capacity
        let size = CGSize(width: max(1, floor(bounds.width / CGFloat(columns))), height: 40)
        if flow.itemSize != size { flow.itemSize = size }
        super.layoutSubviews()
    }
}

private final class EmojiCell: UICollectionViewCell {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 30)
        label.textAlignment = .center
        label.frame = contentView.bounds
        label.autoresizingMask = [.flexibleHeight, .flexibleWidth]
        contentView.addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
        let selected = UIView()
        selected.backgroundColor = .tertiarySystemFill
        selected.layer.cornerRadius = 8
        selectedBackgroundView = selected
    }
    required init?(coder: NSCoder) { fatalError("Programmatic cell") }
}

private final class EmojiSectionHeader: UICollectionReusableView {
    let title = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .secondaryLabel
        title.accessibilityTraits = .header
        title.frame = bounds.insetBy(dx: 8, dy: 0)
        title.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(title)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic header") }
}

private final class EmojiQueryButton: UIButton {
    private let caret = UIView()
    private var editingQuery: String?

    init() {
        super.init(frame: .zero)
        caret.isHidden = true
        caret.isUserInteractionEnabled = false
        caret.backgroundColor = .systemBlue
        caret.layer.cornerRadius = 1
        addSubview(caret)
        NotificationCenter.default.addObserver(self, selector: #selector(updateCaret), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        if #available(iOS 18.0, *) {
            NotificationCenter.default.addObserver(self, selector: #selector(updateCaret), name: AccessibilitySettings.prefersNonBlinkingTextInsertionIndicatorDidChangeNotification, object: nil)
        }
    }

    required init?(coder: NSCoder) { fatalError("Programmatic button") }

    func display(_ query: String, editing: Bool) {
        configuration?.title = query.isEmpty ? "Search emoji" : query
        configuration?.baseForegroundColor = query.isEmpty ? .secondaryLabel : KeyColors.ink
        accessibilityValue = query.isEmpty ? nil : query
        accessibilityHint = editing ? "Keys enter an emoji search. Tap Done to return to typing." : nil
        let next = editing ? query : nil
        guard next != editingQuery else { return }
        editingQuery = next
        updateCaret()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let editingQuery, let titleLabel else { return }
        let textRect = titleLabel.textRect(forBounds: titleLabel.bounds, limitedToNumberOfLines: 1)
        let text = titleLabel.convert(textRect, to: self)
        let x = editingQuery.isEmpty ? text.minX - 2 : text.maxX + 1
        let height = min(bounds.height, ceil(titleLabel.font.lineHeight))
        caret.frame = CGRect(x: min(max(0, x), bounds.width - 2), y: (bounds.height - height) / 2, width: 2, height: height)
        bringSubviewToFront(caret)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateCaret()
    }

    @objc private func updateCaret() {
        caret.layer.removeAnimation(forKey: "blink")
        caret.isHidden = editingQuery == nil || window == nil
        guard !caret.isHidden, !UIAccessibility.isReduceMotionEnabled else { return }
        if #available(iOS 18.0, *), AccessibilitySettings.prefersNonBlinkingTextInsertionIndicator { return }
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 0, 1]
        blink.keyTimes = [0, 0.55, 1]
        blink.calculationMode = .discrete
        blink.duration = 1
        blink.repeatCount = .infinity
        caret.layer.add(blink, forKey: "blink")
    }
}

private extension EmojiRecents {
    mutating func saveSelection(_ item: EmojiItem) {
        record(item)
        UserDefaults.standard.set(newestFirst.map(\.glyph), forKey: "recentEmoji")
    }
}

/// Keep the visible order fixed while typing, even as the picker history changes.
final class EmojiRow: UIStackView {
    var onSelect: ((EmojiItem) -> Void)?
    private var loading: Task<Void, Never>?

    // A toolbar suggestion can be selected before the picker or row has loaded.
    func record(_ glyph: String) {
        let saved = EmojiCatalog.savedGlyphs(UserDefaults.standard.object(forKey: "recentEmoji"))
        var seen = Set<String>()
        let order = ([glyph] + saved).filter { seen.insert($0).inserted }
        UserDefaults.standard.set(Array(order.prefix(EmojiRecents.capacity)), forKey: "recentEmoji")
    }

    func refresh() {
        loading?.cancel()
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !isHidden else { return }
        loading = Task { [weak self] in
            let catalog = await EmojiPicker.catalogTask.value
            guard let self, !Task.isCancelled, !isHidden else { return }
            let saved = UserDefaults.standard.object(forKey: "recentEmoji")
            let recents = catalog.recentHistory(from: saved)
            for item in catalog.typingRow(recents) {
                let button = UIButton(type: .custom)
                button.setTitle(item.glyph, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 24)
                button.titleLabel?.adjustsFontSizeToFitWidth = true
                button.accessibilityIdentifier = "emojiRow." + item.glyph
                button.accessibilityLabel = item.name
                let select: (EmojiItem) -> Void = { [weak self, weak button] choice in
                    guard let self, button?.superview === self else { return }
                    self.onSelect?(choice)
                }
                button.addAction(UIAction { _ in select(item) }, for: .touchUpInside)
                let variants = catalog.variants(for: item)
                if !variants.isEmpty {
                    button.menu = UIMenu(children: variants.map { variant in
                        let action = UIAction(title: variant.glyph) { _ in select(variant) }
                        action.accessibilityLabel = variant.name
                        return action
                    })
                }
                addArrangedSubview(button)
            }
        }
    }
}

final class EmojiPicker: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    fileprivate static let catalogTask = Task.detached(priority: .userInitiated) {
        // Keep unsupported sequences out of browsing, search, recents and variants.
        let maximumVersion: Double
        if #available(iOS 26.4, *) { maximumVersion = 18 }
        else if #available(iOS 18.4, *) { maximumVersion = 16 }
        else if #available(iOS 17.4, *) { maximumVersion = 15.1 }
        else if #available(iOS 16.4, *) { maximumVersion = 15 }
        else { maximumVersion = 14 }
        let tsv = Bundle.main.url(forResource: "Emoji", withExtension: "tsv")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        // Probe the new sequences instead of guessing which OS update ships them.
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 24, nil)
        return EmojiCatalog(tsv: tsv, maximumVersion: maximumVersion) { item in
            guard item.version > 17 else { return true }
            let text = NSAttributedString(string: item.glyph, attributes: [.font: font])
            let line = CTLineCreateWithAttributedString(text)
            guard CTLineGetGlyphCount(line) == 1,
                  let run = (CTLineGetGlyphRuns(line) as? [CTRun])?.first,
                  let actual = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { return false }
            // LastResort can draw an unsupported character as one nonzero box glyph.
            guard CTFontGetSymbolicTraits(actual as! CTFont).contains(.traitColorGlyphs) else { return false }
            var glyph = CGGlyph()
            CTRunGetGlyphs(run, CFRange(location: 0, length: 1), &glyph)
            return glyph != 0
        }
    }

    var onInsert: ((String) -> Bool)?
    var onClose: (() -> Void)?
    var onSearchLayoutChange: (() -> Void)?
    private var recents = EmojiRecents()
    private var displayedRecents = [EmojiItem]()
    private(set) var isSearching = false
    var showsResults: Bool { isSearching && (!searchTerm.isEmpty || variants != nil) }

    private var catalog: EmojiCatalog?
    private var searchTask: Task<Void, Never>?
    private var browsing: Bool { !isSearching && variants == nil }
    private var shown = [EmojiItem]()
    private var allEmojiOffset = CGPoint.zero
    private var committedQuery = ""
    private var queryComposition = BurmeseComposition()
    struct QuerySnapshot {
        fileprivate let committed: String
        fileprivate let composition: BurmeseComposition
    }

    var querySnapshot: QuerySnapshot { QuerySnapshot(committed: committedQuery, composition: queryComposition) }

    func restoreQuery(_ snapshot: QuerySnapshot) {
        committedQuery = snapshot.committed
        queryComposition = snapshot.composition
    }

    var query: String { committedQuery + queryComposition.text }
    private var searchTerm: String {
        query.replacingOccurrences(of: "\u{200C}", with: "").trimmingCharacters(in: .whitespaces)
    }
    private var variants: [EmojiItem]?
    private let stack = UIStackView()
    private let header = UIStackView()
    private let backButton = KeyButton(title: "Back", symbol: "arrow.left")
    private let deleteButton: KeyButton
    private let doneButton = KeyButton(title: "Done", modifier: true)
    private let searchField = UIStackView()
    private let queryButton = EmojiQueryButton()
    private let clearQuery = UIButton(type: .system)
    private let heading = UILabel()
    private let grid = EmojiGrid()
    private let categoryBar = UIScrollView()
    private let categoryButtons = UIStackView()
    private var activeSection: Int?

    private static let categorySymbols = [
        "Smileys & Emotion": "face.smiling", "People & Body": "hand.raised",
        "Animals & Nature": "leaf", "Food & Drink": "fork.knife",
        "Travel & Places": "car", "Activities": "sportscourt",
        "Objects": "lightbulb", "Symbols": "number", "Flags": "flag"
    ]

    private lazy var variantHold = UILongPressGestureRecognizer(target: self, action: #selector(hold(_:)))
    var longPressDelay: LongPressDelay {
        didSet { variantHold.minimumPressDuration = longPressDelay.duration(relativeTo: 0.5) }
    }

    init(topInset: CGFloat, longPressDelay: LongPressDelay, deleteButton: KeyButton) {
        self.longPressDelay = longPressDelay
        self.deleteButton = deleteButton
        super.init(frame: .zero)
        // Grow the header around the existing search field and arrow center.
        let buttonSize: CGFloat = 44
        let fieldHeight: CGFloat = 32
        let extra = (buttonSize - fieldHeight) / 2
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: topAnchor, constant: topInset - extra),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)])
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 7)
        header.alignment = .center
        header.spacing = 4
        configureHeaderButton(backButton, width: buttonSize) { [weak self] in self?.goBack() }
        configureHeaderButton(deleteButton)
        configureHeaderButton(doneButton, width: 50) { [weak self] in self?.onClose?() }
        doneButton.accessibilityIdentifier = "emoji.search.done"
        doneButton.accessibilityHint = "Closes emoji search and returns to typing."
        header.addArrangedSubview(backButton)
        header.setCustomSpacing(1, after: backButton)
        header.addArrangedSubview(searchField)
        header.addArrangedSubview(doneButton)
        header.addArrangedSubview(deleteButton)
        configureSearchField()
        stack.addArrangedSubview(header)
        header.heightAnchor.constraint(equalToConstant: buttonSize).isActive = true
        searchField.heightAnchor.constraint(equalToConstant: fieldHeight).isActive = true
        for button in [backButton, doneButton, deleteButton] {
            button.heightAnchor.constraint(equalTo: header.heightAnchor).isActive = true
        }
        heading.font = .systemFont(ofSize: 12, weight: .medium)
        heading.textColor = .secondaryLabel
        stack.addArrangedSubview(heading)
        grid.backgroundColor = .clear
        grid.accessibilityIdentifier = "emoji.grid"
        grid.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26.0, *) {
            grid.topEdgeEffect.isHidden = true
            grid.bottomEdgeEffect.isHidden = true
            grid.leftEdgeEffect.isHidden = true
            grid.rightEdgeEffect.isHidden = true
        }
        grid.register(EmojiCell.self, forCellWithReuseIdentifier: "emoji")
        grid.register(EmojiSectionHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: "section")
        grid.dataSource = self
        grid.delegate = self
        variantHold.minimumPressDuration = longPressDelay.duration(relativeTo: 0.5)
        grid.addGestureRecognizer(variantHold)
        stack.addArrangedSubview(grid)
        configureCategoryBar()
        refresh()
        Task { [weak self] in
            let catalog = await Self.catalogTask.value
            guard let self else { return }
            self.catalog = catalog
            self.recents = catalog.recentHistory(from: UserDefaults.standard.object(forKey: "recentEmoji"))
            addCategoryButtons(catalog.categories)
            refresh()
        }
    }

    deinit { searchTask?.cancel() }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    private func updateRecentRow() {
        guard displayedRecents != recents.newestFirst else { return }
        displayedRecents = recents.newestFirst
        let slots = (0..<EmojiRecents.capacity).map { IndexPath(item: $0, section: 0) }
        UIView.performWithoutAnimation { grid.reconfigureItems(at: slots) }
    }

    private func configureCategoryBar() {
        categoryBar.showsHorizontalScrollIndicator = false
        categoryButtons.distribution = .fillEqually
        categoryButtons.translatesAutoresizingMaskIntoConstraints = false
        categoryBar.addSubview(categoryButtons)
        stack.addArrangedSubview(categoryBar)
        let content = categoryBar.contentLayoutGuide
        let frame = categoryBar.frameLayoutGuide
        let fit = categoryButtons.widthAnchor.constraint(equalTo: frame.widthAnchor)
        fit.priority = .defaultHigh
        let height = categoryBar.heightAnchor.constraint(equalToConstant: 40)
        height.priority = UILayoutPriority(999)  // The stack collapses the bar in search and variations.
        NSLayoutConstraint.activate([
            height,
            categoryButtons.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            categoryButtons.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            categoryButtons.topAnchor.constraint(equalTo: content.topAnchor),
            categoryButtons.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            categoryButtons.heightAnchor.constraint(equalTo: frame.heightAnchor),
            categoryButtons.widthAnchor.constraint(greaterThanOrEqualTo: frame.widthAnchor), fit
        ])
    }

    private func addCategoryButtons(_ categories: [EmojiCatalog.Category]) {
        for (section, title) in (["Recently Used"] + categories.map(\.name)).enumerated() {
            let button = UIButton(type: .system)
            let symbol = section == 0 ? "clock" : Self.categorySymbols[title] ?? "square.grid.2x2"
            button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16)), for: .normal)
            button.accessibilityLabel = title
            button.accessibilityIdentifier = "emoji.category." + title
            button.layer.cornerRadius = 8
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.jump(to: section) }, for: .touchUpInside)
            categoryButtons.addArrangedSubview(button)
        }
    }

    private func jump(to section: Int) {
        guard browsing, section == 0 || category(in: section) != nil else { return }
        grid.layoutIfNeeded()
        guard let header = grid.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader,
                        at: IndexPath(item: 0, section: section)) else { return }
        let bottom = max(0, grid.contentSize.height - grid.bounds.height)
        grid.setContentOffset(CGPoint(x: 0, y: min(header.frame.minY, bottom)), animated: false)
        UIAccessibility.post(notification: .layoutChanged,
                             argument: (grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader,
                                                               at: header.indexPath) as? EmojiSectionHeader)?.title)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === grid { updateActiveSection() }
    }

    private func updateActiveSection() {
        guard browsing, catalog != nil, grid.numberOfSections > 0 else { return }
        let section = (0..<grid.numberOfSections).reversed().first {
            let path = IndexPath(item: 0, section: $0)
            let header = grid.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: path)
            return (header?.frame.minY ?? .infinity) <= grid.contentOffset.y + 1
        } ?? 0
        guard section != activeSection else { return }
        activeSection = section
        if section != 0 { updateRecentRow() }
        for (index, view) in categoryButtons.arrangedSubviews.enumerated() {
            guard let button = view as? UIButton else { continue }
            let selected = index == section
            button.tintColor = selected ? .systemBlue : .secondaryLabel
            button.backgroundColor = selected ? UIColor.systemBlue.withAlphaComponent(0.12) : .clear
            button.accessibilityTraits = selected ? [.button, .selected] : .button
            if selected { categoryBar.scrollRectToVisible(button.frame, animated: false) }
        }
    }

    private func configureSearchField() {
        searchField.backgroundColor = .tertiarySystemFill
        searchField.layer.cornerRadius = 10
        searchField.layer.cornerCurve = .continuous
        searchField.clipsToBounds = true
        searchField.spacing = 6
        searchField.alignment = .fill
        searchField.layoutMargins = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 4)
        searchField.isLayoutMarginsRelativeArrangement = true

        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "magnifyingglass")
        configuration.preferredSymbolConfigurationForImage = .init(pointSize: 13, weight: .regular)
        configuration.imagePadding = 7
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4)
        configuration.titleLineBreakMode = .byTruncatingHead
        queryButton.configuration = configuration
        queryButton.contentHorizontalAlignment = .leading
        queryButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        queryButton.accessibilityIdentifier = "emoji.search.query"
        queryButton.accessibilityLabel = "Search emoji"
        queryButton.addAction(UIAction { [weak self] _ in self?.beginSearch() }, for: .touchUpInside)
        searchField.addArrangedSubview(queryButton)

        clearQuery.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearQuery.tintColor = .secondaryLabel
        clearQuery.accessibilityLabel = "Clear emoji search"
        let clearWidth = clearQuery.widthAnchor.constraint(greaterThanOrEqualToConstant: 30)
        clearWidth.priority = .defaultHigh
        clearWidth.isActive = true
        clearQuery.addAction(UIAction { [weak self] _ in
            self?.committedQuery = ""
            self?.queryComposition = BurmeseComposition()
            self?.variants = nil
            self?.refresh()
        }, for: .touchUpInside)
        searchField.addArrangedSubview(clearQuery)
    }

    private func configureHeaderButton(_ button: KeyButton, width: CGFloat = 38, action: (() -> Void)? = nil) {
        button.surface = .transparent
        let constraint = button.widthAnchor.constraint(equalToConstant: width)
        constraint.priority = .defaultHigh
        constraint.isActive = true
        if let action { button.addAction(UIAction { _ in action() }, for: .touchUpInside) }
    }

    private func beginSearch() {
        guard !isSearching else { return }
        if variants == nil { allEmojiOffset = grid.contentOffset }
        setSearchActive(true)
    }

    private func setSearchActive(_ active: Bool) {
        isSearching = active
        committedQuery = ""
        queryComposition = BurmeseComposition()
        variants = nil
        stack.removeArrangedSubview(header)
        stack.insertArrangedSubview(header, at: isSearching ? 2 : 0)
        refresh()
    }

    func appendToQuery(_ value: String, composingBurmese: Bool = false, correctingAA: Bool = false) {
        if value == " ", query.last?.isWhitespace != false { return }
        if composingBurmese && (!BurmeseComposition.isDigit(value) ||
            queryComposition.acceptsDigit(value, after: query)) {
            if queryComposition.startsNewSegment(value) { commitQueryComposition() }
            if queryComposition.isEmpty { queryComposition = BurmeseComposition(precedingText: committedQuery) }
            queryComposition.append(value, correctingAA: correctingAA)
            if queryComposition.isCompletedNumber { commitQueryComposition() }
        } else {
            commitQueryComposition()
            committedQuery += value
        }
        refresh()
    }

    func commitQueryComposition() {
        committedQuery += queryComposition.text
        queryComposition = BurmeseComposition()
    }

    func deleteQueryCharacter() {
        if !queryComposition.isEmpty { queryComposition.backspace() }
        else if !committedQuery.isEmpty { committedQuery.unicodeScalars.removeLast() }
        else { return }
        refresh()
    }

    func confirmSearch() {
        commitQueryComposition()
        refresh()
    }

    private func goBack() {
        if variants != nil { variants = nil; refresh() }
        else if isSearching { setSearchActive(false) }
        else { onClose?() }
    }

    private func refresh() {
        let search = searchTerm
        searchTask?.cancel()
        let needsSearch = isSearching && variants == nil && !search.isEmpty
        shown = variants ?? []
        if needsSearch, let catalog {
            searchTask = Task.detached(priority: .userInitiated) { [weak self] in
                let matches = catalog.matches(search)
                await MainActor.run { [weak self] in
                    guard !Task.isCancelled, let self else { return }
                    self.shown = matches
                    self.heading.text = matches.isEmpty ? "No results" : nil
                    self.heading.isHidden = !matches.isEmpty
                    self.grid.reloadData()
                }
            }
        }
        if browsing { displayedRecents = recents.newestFirst }
        let showingAllEmoji = !isSearching && variants == nil
        if showingAllEmoji {
            backButton.accessibilityLabel = "Back to Keyboard"
        } else if isSearching && variants != nil {
            backButton.accessibilityLabel = "Back to emoji search results"
        } else {
            backButton.accessibilityLabel = "Back to emoji list"
        }
        categoryBar.isHidden = !showingAllEmoji
        deleteButton.isHidden = !showingAllEmoji
        doneButton.isHidden = !isSearching
        queryButton.display(query, editing: isSearching)
        clearQuery.isHidden = query.isEmpty
        heading.text = variants == nil ? nil : "Choose a variation"
        heading.isHidden = heading.text == nil
        grid.reloadData()
        if showingAllEmoji && allEmojiOffset != .zero { grid.layoutIfNeeded() }
        grid.setContentOffset(showingAllEmoji ? allEmojiOffset : .zero, animated: false)
        updateActiveSection()
        onSearchLayoutChange?()
    }

    @objc private func hold(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let path = grid.indexPathForItem(at: gesture.location(in: grid)) else { return }
        guard let item = item(at: path) else { return }
        let choices = catalog?.variants(for: item) ?? []
        if choices.count > 1 {
            if !isSearching && variants == nil { allEmojiOffset = grid.contentOffset }
            variants = choices
            refresh()
        }
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        browsing ? 1 + (catalog?.categories.count ?? 0) : 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if section == 0 { return browsing ? EmojiRecents.capacity : shown.count }
        return category(in: section)?.items.count ?? 0
    }

    private func category(in section: Int) -> EmojiCatalog.Category? {
        guard browsing, section > 0, let categories = catalog?.categories,
              categories.indices.contains(section - 1) else { return nil }
        return categories[section - 1]
    }

    private func item(at path: IndexPath) -> EmojiItem? {
        // A delayed tap or hold can refer to a section or result removed by refresh().
        let items = path.section == 0 ? (browsing ? displayedRecents : shown) : category(in: path.section)?.items ?? []
        return items.indices.contains(path.item) ? items[path.item] : nil
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        referenceSizeForHeaderInSection section: Int) -> CGSize {
        browsing ? CGSize(width: collectionView.bounds.width, height: 24) : .zero
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "section",
                                                                     for: indexPath) as! EmojiSectionHeader
        header.title.text = indexPath.section == 0 ? "Recently Used" : category(in: indexPath.section)?.name
        return header
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: indexPath) as! EmojiCell
        let item = item(at: indexPath)
        cell.label.text = item?.glyph ?? "·"
        cell.label.textColor = item == nil ? .quaternaryLabel : .label
        cell.isAccessibilityElement = item != nil
        cell.accessibilityElementsHidden = item == nil
        cell.accessibilityLabel = item?.name
        let prefix = browsing && indexPath.section == 0 ? "emoji.recent." : "emoji.item."
        cell.accessibilityIdentifier = item.map { prefix + $0.glyph }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        item(at: indexPath) != nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = item(at: indexPath) else { return }
        collectionView.deselectItem(at: indexPath, animated: false)
        guard onInsert?(item.glyph) == true else { return }
        recents.saveSelection(item)
        if isSearching {
            onClose?()
            return
        }
        // A tap in the recent row must leave the same glyph under the finger.
        if browsing && indexPath.section != 0 { updateRecentRow() }
        if variants != nil {
            variants = nil
            refresh()
        }
    }
}
