import CoreGraphics
import Foundation
import Security

enum BuiltInTheme: String, CaseIterable {
    case system, light, dark, jade, rosewood, dusk, harbor
}

struct ThemePhoto: Codable, Equatable {
    var id = UUID()
    var x: CGFloat = 0.5
    var y: CGFloat = 0.5
    let averageRGB: UInt32

    var file: URL? {
        KeyboardPreferences.sharedFile.map { file(in: $0.deletingLastPathComponent()) }
    }

    private static let prefix = "theme-photo-"

    func file(in directory: URL) -> URL {
        directory.appendingPathComponent(Self.prefix + id.uuidString + ".jpg")
    }

    static func copyID(_ file: URL) -> UUID? {
        guard file.pathExtension == "jpg" else { return nil }
        let stem = file.deletingPathExtension().lastPathComponent
        guard stem.hasPrefix(prefix), let id = UUID(uuidString: String(stem.dropFirst(prefix.count))),
              stem == prefix + id.uuidString else { return nil }
        return id
    }

    /// Visible portion of the source, in unit coordinates. The saved position
    /// spans the full overflow on each axis as the keyboard changes shape.
    func crop(image: CGSize, viewport: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let ratio = (viewport.width / viewport.height) / (image.width / image.height)
        let width = min(1, ratio), height = min(1, 1 / ratio)
        return CGRect(x: (1 - width) * min(1, max(0, x)), y: (1 - height) * min(1, max(0, y)),
                      width: width, height: height)
    }
}

struct CustomColorTheme: Codable, Equatable, Identifiable {
    enum KeyStyle: String, Codable, CaseIterable { case auto, light, dark }

    var id = UUID()
    var name = ""
    var rgb: UInt32 = 0x586D99
    var showsKeycaps = true
    var keyStyle = KeyStyle.auto
    var labelStyle: KeyStyle?
    var photo: ThemePhoto?

    var activeStyle: KeyStyle {
        get { showsKeycaps ? keyStyle : (labelStyle ?? .auto) }
        set {
            if showsKeycaps { keyStyle = newValue }
            else { labelStyle = newValue }
        }
    }

    var title: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return photo == nil ? String(format: "Color #%06X", rgb) : "Photo Theme"
    }

    private static var file: URL? {
        KeyboardPreferences.sharedFile?.deletingLastPathComponent().appendingPathComponent("color-themes.json")
    }

    // Only the containing app edits this library. The keyboard reads it without Full Access.
    private static let photoLock = NSLock()

    private static func readCatalog(_ file: URL) throws -> [Self] {
        try JSONDecoder().decode([Self].self, from: Data(contentsOf: file))
    }

    // A stop between the two atomic writes, or before removing the old photo,
    // can leave an unreferenced JPEG. Never infer an empty catalog on read failure.
    static func recoverPhotos(from file: URL? = Self.file) {
        photoLock.lock()
        defer { photoLock.unlock() }
        guard let file, let themes = try? readCatalog(file) else { return }
        let retained = Set(themes.compactMap { $0.photo?.id })
        let files = FileManager.default
        guard let copies = try? files.contentsOfDirectory(at: file.deletingLastPathComponent(),
                                                          includingPropertiesForKeys: nil) else { return }
        for copy in copies {
            guard let id = ThemePhoto.copyID(copy), !retained.contains(id),
                  (try? copy.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            try? files.removeItem(at: copy)
        }
    }

    static func load(from file: URL? = Self.file) throws -> [Self] {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        do {
            return try readCatalog(file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func write(deleting: Bool = false, photoData: Data? = nil, to file: URL? = Self.file) throws {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        Self.photoLock.lock()
        defer { Self.photoLock.unlock() }
        let directory = file.deletingLastPathComponent()
        var themes = try Self.load(from: file)
        let previous = themes.first(where: { $0.id == id })?.photo
        if let index = themes.firstIndex(where: { $0.id == id }) {
            if deleting { themes.remove(at: index) } else { themes[index] = self }
        } else if !deleting {
            themes.append(self)
        }
        let catalog = try JSONEncoder().encode(themes)
        // Publish a replacement under its own ID before switching the catalog.
        let photoFile = photo?.file(in: directory)
        if let photoData {
            guard !deleting, let photoFile else { throw CocoaError(.fileWriteInvalidFileName) }
            // Recovery needs a valid catalog even if the very first save stops here.
            if !FileManager.default.fileExists(atPath: file.path) {
                try Data("[]".utf8).write(to: file, options: .atomic)
            }
            try photoData.write(to: photoFile, options: .atomic)
        } else if !deleting, let photoFile, !FileManager.default.fileExists(atPath: photoFile.path) {
            throw CocoaError(.fileReadNoSuchFile)
        }
        do { try catalog.write(to: file, options: .atomic) }
        catch {
            if photoData != nil, let photoFile, photo?.id != previous?.id {
                try? FileManager.default.removeItem(at: photoFile)
            }
            throw error
        }
        if let previous, !themes.contains(where: { $0.photo?.id == previous.id }) {
            try? FileManager.default.removeItem(at: previous.file(in: directory))
        }
    }
}

enum KeyboardTheme: Equatable {
    case builtIn(BuiltInTheme), custom(CustomColorTheme)
    static let system = Self.builtIn(.system)
    static let builtIns = BuiltInTheme.allCases.map(Self.builtIn)

    var id: String {
        switch self {
        case .builtIn(let preset): return preset.rawValue
        case .custom(let theme): return theme.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .builtIn(let preset): return preset.rawValue.capitalized
        case .custom(let theme): return theme.title
        }
    }

    var extraVerticalInset: CGFloat { self == .system ? 0 : 4 }

    private static let service = "com.eimg.mboard.keyboard-theme"

    static var current: Self {
        guard let data = KeyboardPreferences.read(service: service, file: KeyboardPreferences.sharedFile),
              let id = String(data: data, encoding: .utf8) else { return .system }
        if let preset = BuiltInTheme(rawValue: id) { return .builtIn(preset) }
        guard let theme = try? CustomColorTheme.load().first(where: { $0.id.uuidString == id }) else { return .system }
        return .custom(theme)
    }

    func save() -> Bool {
        KeyboardPreferences.store(Data(id.utf8), service: Self.service, file: KeyboardPreferences.sharedFile)
    }
}

enum CapitalizationStyle: String, CaseIterable, Codable {
    case off, sentenceStarts, firstEnglishWord, everyEnglishWord
}

enum KeyboardHeight: String, CaseIterable, Codable {
    case `default`, taller

    static let preferenceKey = "keyboardHeight"

    init(defaults: UserDefaults) {
        self = defaults.string(forKey: Self.preferenceKey).flatMap(Self.init(rawValue:)) ?? .default
    }
}

/// Decode the two pre-slider choices from existing preferences.
enum KeycapFontSize: String, Codable {
    case `default`, smaller
}

enum AlternateGesture: String, CaseIterable, Codable {
    case doubleTap, doubleTapBurmeseOnly, longPress

    func enablesDoubleTap(for language: Language) -> Bool {
        switch self {
        case .doubleTap: return true
        case .doubleTapBurmeseOnly: return language == .burmese
        case .longPress: return false
        }
    }
}

enum LongPressDelay: String, CaseIterable, Codable {
    case short, normal, long

    static let preferenceKey = "longPressDelay"

    init(defaults: UserDefaults) {
        self = defaults.string(forKey: Self.preferenceKey).flatMap(Self.init(rawValue:)) ?? .short
    }

    /// Each stage of a character hold: default alternate, then the full list.
    var duration: TimeInterval {
        switch self {
        case .short: return 0.20
        case .normal: return 0.35
        case .long: return 0.50
        }
    }

    /// Keep the original relative delays for Delete and emoji variants.
    func duration(relativeTo normalDuration: TimeInterval) -> TimeInterval {
        normalDuration * (duration / Self.normal.duration)
    }
}

enum LegacyHapticStrength: String, CaseIterable, Codable {
    case gentle, normal
}

struct HapticStrength: Equatable {
    let percent: Int
    static let gentle = Self(65)
    static let normal = Self(100)

    init(_ value: Int) {
        percent = (min(100, max(10, value)) + 2) / 5 * 5
    }

    // Preserve the original UIKit light impact at the top of the range.
    var lightImpactIntensity: CGFloat? {
        percent == 100 ? nil : CGFloat(percent) / 100
    }
}

enum HapticMode: String, CaseIterable, Codable {
    case everyKeypress, alternatesOnly, off

    static let preferenceKey = "hapticFeedback"

    init(defaults: UserDefaults) {
        self = defaults.string(forKey: Self.preferenceKey).flatMap(Self.init(rawValue:)) ?? .everyKeypress
    }
}

enum TapSound: String, CaseIterable, Codable {
    case off, system, mboard
}

enum TapSoundVolume: String, CaseIterable, Codable {
    case soft, normal, strong
}

/// The app writes explicit choices. Until then, the extension uses its own saved
/// settings, including values from versions before the app could change them.
struct KeyboardPreferences: Codable, Equatable {
    static let defaultCapitalization: CapitalizationStyle = .everyEnglishWord
    struct Choices {
        var capitalization = KeyboardPreferences.defaultCapitalization
        var correctsAA = false
        var alternateGesture = AlternateGesture.longPress
        var keyAlternatives = false
        var numberRow = false
        var emojiRow = false
        var paliSanskrit = false
        var supportsPali: Bool { layouts.contains(where: \.supportsPali) }
        var activePali: Bool { paliSanskrit && supportsPali }
        var languages = Set<String>()
        var burmeseEnabled = true
        var englishEnabled = true

        var layouts: [TypingLayout] {
            let enabled = TypingLayout.all.filter { layout in
                switch layout {
                case .burmese: return burmeseEnabled
                case .english: return englishEnabled
                case .regional(let value): return languages.contains(value.rawValue)
                }
            }
            return enabled.isEmpty ? [.burmese] : enabled
        }

        var keyboardHeight = KeyboardHeight.default
        var keycapFontSize = KeycapFontSize.default
        var haptics = HapticMode.everyKeypress
        var hapticStrength = HapticStrength.gentle
        var tapSound = TapSound.off
        var tapSoundVolume = TapSoundVolume.normal
        var longPressDelay = LongPressDelay.short
        var themeBehindToolbar = false
    }
    private static let appGroup = "group.com.eimg.mboard"

    static var sharedContainer: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    static var sharedFile: URL? {
        sharedContainer?.appendingPathComponent("keyboard-preferences.json")
    }

    var onDemandDictation: Bool?
    var capitalization: CapitalizationStyle?
    var correctsAA: Bool?
    var alternateGesture: AlternateGesture?
    var keyAlternatives: Bool?
    var numberRow: Bool?
    var emojiRow: Bool?
    var paliSanskrit: Bool?
    // Former Burmese extensions, folded into languages on load.
    var paO: Bool?
    var taAng: Bool?
    var languages: Set<String>?
    var burmeseEnabled: Bool?
    var englishEnabled: Bool?
    var keyboardHeight: KeyboardHeight?
    var keycapFontSize: KeycapFontSize?
    var haptics: HapticMode?
    var hapticFeedbackStrength: LegacyHapticStrength?
    var hapticPercent: Int?
    var tapSound: Bool? // Original Off/On choice.
    var tapSoundMode: TapSound?
    var tapSoundVolume: TapSoundVolume?
    var longPressDelay: LongPressDelay?
    var themeBehindToolbar: Bool?

    private static func decodeChoices(_ data: Data) -> Self? {
        let decoder = JSONDecoder()
        if let choices = try? decoder.decode(Self.self, from: data) { return choices }

        // Every choice is optional. If one value is malformed or from a newer
        // enum, keep the other choices when the app next saves this file.
        guard let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let valid = fields.filter { key, value in
            guard let field = try? JSONSerialization.data(withJSONObject: [key: value]) else { return false }
            return (try? decoder.decode(Self.self, from: field)) != nil
        }
        guard let recovered = try? JSONSerialization.data(withJSONObject: valid) else { return nil }
        return try? decoder.decode(Self.self, from: recovered)
    }

    static func load(from file: URL?) -> Self {
        guard let file, let data = try? Data(contentsOf: file),
              var preferences = decodeChoices(data) else { return Self() }
        if preferences.taAng == true {
            preferences.languages = (preferences.languages ?? []).union([RegionalLanguage.taAng.rawValue])
        }
        if preferences.paO == true {
            preferences.languages = (preferences.languages ?? []).union([RegionalLanguage.paO.rawValue])
        }
        preferences.paO = nil
        preferences.taAng = nil
        return preferences
    }

    func save(to file: URL?) throws {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    func activeChoices(legacy: Self?) -> Choices {
        Choices(capitalization: capitalization ?? legacy?.capitalization ?? Self.defaultCapitalization,
                correctsAA: correctsAA ?? false,
                alternateGesture: alternateGesture ?? .longPress,
                keyAlternatives: keyAlternatives ?? legacy?.keyAlternatives ?? false,
                numberRow: numberRow ?? legacy?.numberRow ?? false,
                emojiRow: emojiRow ?? false,
                paliSanskrit: paliSanskrit ?? false,
                languages: languages ?? [],
                burmeseEnabled: burmeseEnabled ?? true,
                englishEnabled: englishEnabled ?? legacy?.englishEnabled ?? true,
                keyboardHeight: keyboardHeight ?? legacy?.keyboardHeight ?? .default,
                keycapFontSize: keycapFontSize ?? .default,
                haptics: haptics ?? legacy?.haptics ?? .everyKeypress,
                hapticStrength: hapticPercent.map(HapticStrength.init)
                    ?? (hapticFeedbackStrength == .normal ? .normal : .gentle),
                tapSound: tapSoundMode ?? (tapSound == true ? .system : .off),
                tapSoundVolume: tapSoundVolume ?? .normal,
                longPressDelay: longPressDelay ?? legacy?.longPressDelay ?? .short,
                themeBehindToolbar: themeBehindToolbar ?? false)
    }

    // Persist the fallback together with the switch that would leave the list empty.
    mutating func setLayout(_ layout: TypingLayout, enabled: Bool, current: Choices) -> Bool {
        switch layout {
        case .burmese: burmeseEnabled = enabled
        case .english: englishEnabled = enabled
        case .regional(let value):
            var codes = current.languages
            if enabled { codes.insert(value.rawValue) } else { codes.remove(value.rawValue) }
            languages = codes
        }
        let restored = !enabled && current.layouts == [layout]
        if restored { burmeseEnabled = true }
        return restored
    }

    func activeChoices(from file: URL?) -> Choices {
        activeChoices(legacy: Self.loadLegacyChoices(for: file))
    }

    // The extension can share these older choices while its App Group file is read-only.
    @discardableResult
    func publishLegacyChoices(for file: URL?) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        return Self.store(data, service: Self.legacyService, file: file)
    }

    private static let legacyService = "com.eimg.mboard.legacy-keyboard-preferences"

    private static func loadLegacyChoices(for file: URL?) -> Self {
        guard let data = read(service: legacyService, file: file) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    fileprivate static func store(_ data: Data, service: String, file: URL?) -> Bool {
        guard let query = query(service: service, file: file) else { return false }
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let attributes = [kSecValueData as String: data]
            return SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess
        }
        return status == errSecSuccess
    }

    fileprivate static func read(service: String, file: URL?) -> Data? {
        guard var query = query(service: service, file: file) else { return nil }
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return data
    }

    fileprivate static func query(service: String, file: URL?) -> [String: Any]? {
        guard let file else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccessGroup as String: appGroup,
                kSecAttrService as String: service,
                // Scope the snapshot to the current shared container so it cannot carry over after reinstall.
                kSecAttrAccount as String: file.deletingLastPathComponent().lastPathComponent]
    }
}

// Last appearance for this installation, not a live iOS permission check.
// Older builds only recorded that the keyboard had appeared.
enum KeyboardActivation: UInt8 {
    case appeared = 1, standard, fullAccess, standardDismissed

    private static let service = "com.eimg.mboard.keyboard-appeared"

    #if DEBUG
    static func reset() -> Bool {
        guard let query = KeyboardPreferences.query(service: service, file: KeyboardPreferences.sharedFile) else {
            return false
        }
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
    #endif

    static func recorded() -> Self? {
        guard let byte = KeyboardPreferences.read(service: service, file: KeyboardPreferences.sharedFile)?.first else {
            return nil
        }
        return Self(rawValue: byte)
    }

    // Keep the response with the last observed permission. An intervening
    // grant ends the dismissal even if the containing app never ran.
    func record() -> Bool {
        let previous = Self.recorded()
        if previous == self || (self == .standard && previous == .standardDismissed) { return true }
        if self == .standardDismissed && previous != .standard { return false }
        return KeyboardPreferences.store(Data([rawValue]), service: Self.service, file: KeyboardPreferences.sharedFile)
    }
}

enum KeyboardAdjustment {
    case height, burmeseLabels, englishLabels

    static func labels(for language: Language) -> Self {
        language == .burmese ? .burmeseLabels : .englishLabels
    }

    var title: String {
        switch self {
        case .height: return "Keyboard Height"
        case .burmeseLabels: return "Burmese Key Label Size"
        case .englishLabels: return "English Key Label Size"
        }
    }

    var identifier: String {
        switch self {
        case .height: return "keyboardScale"
        case .burmeseLabels: return "burmeseLabelSize"
        case .englishLabels: return "englishLabelSize"
        }
    }
}

/// Lift is in points. Alignment runs from left to right over the remaining travel.
struct DockPosition: Codable, Equatable {
    var lift = 0
    var width = 100
    var alignment = 50

    var bounded: Self {
        Self(lift: min(80, max(0, lift)), width: min(100, max(50, width)),
             alignment: min(100, max(0, alignment)))
    }

    static func minimumWidth(in available: CGFloat) -> Int {
        min(100, max(50, Int(ceil(300 * 20 / max(1, available))) * 5))
    }

    func margins(in available: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let percent = max(Self.minimumWidth(in: available), bounded.width)
        let travel = floor(max(0, available) * CGFloat(100 - percent) / 100)
        let left = (travel * CGFloat(bounded.alignment) / 100).rounded()
        return (left, travel - left)
    }

    static func liftLimit(availableHeight: CGFloat, content: CGFloat, pad: Bool) -> Int {
        let spare = availableHeight * (pad ? 0.55 : 0.70) - content
        return Int(min(80, max(0, spare))) / 5 * 5
    }
}

/// A separate shared record lets the keyboard save adjustments even when the
/// App Group preferences file is read-only. Old presets seed the first draft.
struct KeyboardScale: Codable, Equatable {
    var height = 100
    // Older records only contain height. Keep missing labels distinguishable
    // from an explicit reset so the old Smaller choice is applied just once.
    var burmeseLabelPercent: Int?
    var englishLabelPercent: Int?
    var portraitPosition: DockPosition?
    var landscapePosition: DockPosition?

    subscript(landscape landscape: Bool) -> DockPosition {
        get { (landscape ? landscapePosition : portraitPosition) ?? DockPosition() }
        set {
            if landscape { landscapePosition = newValue.bounded }
            else { portraitPosition = newValue.bounded }
        }
    }

    subscript(_ setting: KeyboardAdjustment) -> Int {
        get {
            switch setting {
            case .height: return height
            case .burmeseLabels: return burmeseLabelPercent ?? 100
            case .englishLabels: return englishLabelPercent ?? 100
            }
        }
        set {
            let percent = Self.clamp(newValue)
            switch setting {
            case .height: height = percent
            case .burmeseLabels: burmeseLabelPercent = percent
            case .englishLabels: englishLabelPercent = percent
            }
        }
    }

    private static func clamp(_ value: Int) -> Int { min(150, max(75, value)) }

    var bounded: Self {
        Self(height: Self.clamp(height), burmeseLabelPercent: burmeseLabelPercent.map(Self.clamp),
             englishLabelPercent: englishLabelPercent.map(Self.clamp),
             portraitPosition: portraitPosition?.bounded, landscapePosition: landscapePosition?.bounded)
    }

    func migrating(_ choices: KeyboardPreferences.Choices) -> Self {
        var scale = bounded
        if scale.burmeseLabelPercent == nil && choices.keycapFontSize == .smaller {
            scale.burmeseLabelPercent = 90
        }
        return scale
    }

    private static let service = "com.eimg.mboard.keyboard-scale"

    static func current(_ choices: KeyboardPreferences.Choices, file: URL? = KeyboardPreferences.sharedFile) -> Self {
        if let data = KeyboardPreferences.read(service: service, file: file),
           let scale = try? JSONDecoder().decode(Self.self, from: data) { return scale.migrating(choices) }
        return Self(height: choices.keyboardHeight == .taller ? 120 : 100).migrating(choices)
    }

    func save(file: URL? = KeyboardPreferences.sharedFile) -> Bool {
        guard let data = try? JSONEncoder().encode(bounded) else { return false }
        return KeyboardPreferences.store(data, service: Self.service, file: file)
    }
}

extension KeyboardPreferences {
    // The keyboard may read shared packs even when it cannot write group files.
    private static let voiceService = "com.eimg.mboard.reading-voice"
    static var readingVoiceID: String? {
        read(service: voiceService, file: sharedFile).flatMap { String(data: $0, encoding: .utf8) }
    }
    static func saveReadingVoice(_ id: String) -> Bool {
        store(Data(id.utf8), service: voiceService, file: sharedFile)
    }
}
