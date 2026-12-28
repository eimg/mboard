import Foundation
import Translation

struct TranslationTarget: RawRepresentable, Hashable, Sendable {
    let rawValue: String

    static let english = Self(rawValue: "en")
    static let urdu = Self(rawValue: "ur")
    static let lastUsedKey = "keyboard.translation.lastSuccessfulTarget"
    static func preferred(in defaults: UserDefaults = .standard, online: Bool = false) -> Self {
        guard let saved = defaults.string(forKey: lastUsedKey), !saved.isEmpty else { return .english }
        let target = Self(rawValue: saved)
        if online { return target }
        // The offline shortcut shares this preference, but Apple Translation lacks Urdu.
        guard #available(iOS 18, *), target != .urdu else { return .english }
        return target
    }

    static let japanese = Self(rawValue: "ja")
    static let thai = Self(rawValue: "th")
    static let chinese = Self(rawValue: "zh-Hans")
    static let korean = Self(rawValue: "ko")
    static let primary: [Self] = [.english, .japanese, .thai, .korean]

    init(rawValue: String) { self.rawValue = rawValue }

    init(_ language: Locale.Language) {
        // Preserve the original Chinese cache key and distinguish the two scripts.
        if language.languageCode == "zh" {
            rawValue = language.script == "Hant" ? "zh-Hant" : "zh-Hans"
        } else {
            rawValue = language.minimalIdentifier
        }
    }

    var staysInMoreLanguages: Bool { rawValue == "zh-Hans" || rawValue == "zh-Hant" }

    var name: String {
        switch rawValue {
        case "zh-Hans": return "Simplified Chinese"
        case "zh-Hant": return "Traditional Chinese"
        default: return Locale(identifier: "en").localizedString(forIdentifier: rawValue) ?? rawValue
        }
    }

    var menuTitle: String {
        switch rawValue {
        case "zh-Hans": return "\(name) · 简体中文"
        case "zh-Hant": return "\(name) · 繁體中文"
        default:
            guard let native = Locale(identifier: rawValue).localizedString(forIdentifier: rawValue),
                  native != name else { return name }
            return "\(name) · \(native)"
        }
    }
}

struct TranslationLanguages {
    let primary: [TranslationTarget]
    let more: [TranslationTarget]
    var installed: Set<TranslationTarget>

    init(supported: Set<TranslationTarget>, installed: Set<TranslationTarget> = []) {
        self.installed = installed
        primary = TranslationTarget.primary.filter { $0 == .english || supported.contains($0) }
        more = supported.subtracting(TranslationTarget.primary).sorted { $0.name < $1.name }
    }

    func choices(for selected: TranslationTarget) -> (quick: [TranslationTarget], more: [TranslationTarget]) {
        if selected.staysInMoreLanguages {
            // A saved Chinese result stays selectable while the device catalog loads.
            let submenu = more.contains(selected) ? more : (more + [selected]).sorted { $0.name < $1.name }
            return (primary, submenu)
        }
        let quick = primary.contains(selected) ? primary : [selected] + primary
        return (quick, more.filter { $0 != selected })
    }

    static func wasCancelled(_ error: Error) -> Bool {
        if #available(iOS 26, *), case TranslationError.alreadyCancelled = error { return true }
        return error is CancellationError || (error as? URLError)?.code == .cancelled
            || (error as? CocoaError)?.code == .userCancelled
    }

    @available(iOS 18, *)
    static func load(toEnglish: Bool = false) async -> Self {
        let availability = LanguageAvailability()
        let english = Locale.Language(identifier: "en")
        var supported = Set<TranslationTarget>()
        var installed = Set<TranslationTarget>()
        for language in await availability.supportedLanguages where language.languageCode != "en" {
            if Task.isCancelled { break }
            let status = await availability.status(from: toEnglish ? language : english, to: toEnglish ? english : language)
            if status == .installed || status == .supported {
                supported.insert(TranslationTarget(language))
                if status == .installed { installed.insert(TranslationTarget(language)) }
            }
        }
        return Self(supported: supported, installed: installed)
    }
}

/// Only setup preferences cross the app boundary. Never write the draft here.
struct OfflineSetupRequest: Codable {
    enum Tool: String, Codable { case translation, voices, handwriting }
    let tool: Tool
    let date: Date

    private static var file: URL? {
        KeyboardPreferences.sharedFile?.deletingLastPathComponent()
            .appendingPathComponent("Library/Caches/OfflineSetup-v1")
    }
    static let notification = "com.eimg.mboard.offlineSetup"

    static func request(_ tool: Tool) -> Bool {
        guard let file else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Self(tool: tool, date: Date())).write(to: file, options: [.atomic, .completeFileProtection])
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(notification as CFString), nil, nil, true)
            return true
        } catch { return false }
    }

    static func take(from file: URL? = file) -> Tool? {
        guard let file else { return nil }
        // Claim the request before reading it. A new keyboard tap can replace
        // the shared file while a scene is still handling the previous one.
        let claimed = file.appendingPathExtension(UUID().uuidString)
        do { try FileManager.default.moveItem(at: file, to: claimed) }
        catch { return nil }
        defer { try? FileManager.default.removeItem(at: claimed) }
        guard let data = try? Data(contentsOf: claimed),
              let request = try? JSONDecoder().decode(Self.self, from: data),
              (0...300).contains(Date().timeIntervalSince(request.date)) else { return nil }
        return request.tool
    }
}
