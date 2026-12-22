import Foundation
#if MSPEECH_LITE || KEYBOARD_NATIVE
import notify
#endif

enum ReadingVoice: String, Codable, CaseIterable, Identifiable {
    case htetMyat = "htet-myat", shoon, thazin, koBanyar = "ko-banyar"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .htetMyat: return "Htet Myat"
        case .shoon: return "Shoon"
        case .thazin: return "Thazin"
        case .koBanyar: return "Ko Banyar"
        }
    }
    var gender: String { self == .shoon || self == .thazin ? "အမျိုးသမီးအသံ" : "အမျိုးသားအသံ" }
    var pack: VoicePack? { VoicePack.catalog.first { $0.id == self } }

    static var installed: [Self] { allCases.filter { $0.folder != nil } }
    var folder: URL? {
        guard let pack else { return nil }
        if let root = VoicePack.root, pack.ready(in: root) { return pack.folder(in: root) }
        guard let legacy = VoicePack.legacyRoot, pack.ready(in: legacy) else { return nil }
        return pack.folder(in: legacy)
    }

    static var selected: Self? {
        if let raw = KeyboardPreferences.readingVoiceID, let voice = Self(rawValue: raw), voice.folder != nil {
            return voice
        }
        return allCases.first { $0.folder != nil }
    }

    static let selectionChanged = "com.eimg.mboard.reading-voice.changed"
    @discardableResult func select() -> Bool {
        guard folder != nil, KeyboardPreferences.saveReadingVoice(rawValue) else { return false }
        #if MSPEECH_LITE || KEYBOARD_NATIVE
        notify_post(Self.selectionChanged)
        #endif
        return true
    }
}

/// The same signed catalog is shipped on both platforms. Never discover packs
/// by enumerating user files or trusting a remote list.
struct VoicePack: Decodable {
    struct Part: Decodable {
        let name: String
        let offset, compressed, size: Int
    }
    let id: ReadingVoice
    let bytes: Int64
    let sha256: String
    let files: [Part]
    static let release = "https://github.com/eimg/mboard/releases/"
    static let revision = "voices-v1"
    var source: URL { URL(string: Self.release + "download/\(Self.revision)/nara-\(id.rawValue)-mixed.zip")! }
    static let catalog: [Self] = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "voices"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }()
    static var legacyRoot: URL? {
        KeyboardPreferences.sharedFile?.deletingLastPathComponent().appendingPathComponent(revision, isDirectory: true)
    }
    static var root: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictationBridge.group)?
            .appendingPathComponent("Library/Application Support/" + revision, isDirectory: true)
    }
    func folder(in root: URL) -> URL { root.appendingPathComponent(id.rawValue, isDirectory: true) }
    func ready(in root: URL) -> Bool {
        let dir = folder(in: root)
        guard let attributes = try? dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              attributes.isDirectory == true, attributes.isSymbolicLink == false else { return false }
        return files.allSatisfy { part in
            let values = try? dir.appendingPathComponent(part.name).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            return values?.isRegularFile == true && values?.fileSize == part.size
        }
    }
}
