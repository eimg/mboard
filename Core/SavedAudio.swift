import Foundation

/// Capture and translation keep their own limits. Only explicit reader inputs
/// can span multiple bounded synthesis requests.
struct ReadingLimit {
    let units: Int
    let bytes: Int
    let message: String

    static let draft = Self(units: TranslationBridge.draftLimit, bytes: TranslationBridge.draftByteLimit,
                            message: "စာလုံးရေ ၂၀၀၀ သို့မဟုတ် 32 KiB ထက် မကျော်ရပါ။")
    static let keyboard = Self(units: 5_000, bytes: 128 << 10,
                               message: "စာလုံးရေ ၅၀၀၀ သို့မဟုတ် 128 KiB ထက် မကျော်ရပါ။")
    static let pro = Self(units: 10_000, bytes: 128 << 10,
                          message: "စာလုံးရေ ၁၀၀၀၀ သို့မဟုတ် 128 KiB ထက် မကျော်ရပါ။")
    static let reader = Self(units: 10_000, bytes: 256 << 10,
                             message: "စာလုံးရေ ၁၀၀၀၀ သို့မဟုတ် 256 KiB ထက် မကျော်ရပါ။")

    func count(_ text: String) -> Int? {
        TranslationDraft.writtenCount(text, limit: units, byteLimit: bytes)
    }

    static func sections(_ text: String) throws -> [String] {
        if !TranslationDraft.oversized(text) { return [text] }
        return try TranslationDraft.sections(text, limit: 1500, forSpeech: true)
            .filter { !$0.allSatisfy(\.isWhitespace) }
    }
}

/// Immutable input to the app's renderer. The keyboard never has to wait for synthesis.
struct SavedAudio: Codable, Identifiable, Equatable {
    let id: UUID
    let created: Date
    let text: String
    let voice: ReadingVoice
    let speed: Float

    init(text: String, voice: ReadingVoice, speed: Float) {
        id = UUID()
        created = Date()
        self.text = text
        self.voice = voice
        self.speed = speed
    }

    var valid: Bool {
        [Float(0.8), 1, 1.2].contains(speed) && ReadingLimit.reader.count(text) != nil
            && !text.utf8.contains(0) && !text.allSatisfy(\.isWhitespace)
    }
}

/// Each save has its own folder. Atomic publication avoids a cross-process
/// read/modify/write of the library and keeps keyboard work independent of its size.
struct SavedAudioStore {
    static let changes = "com.eimg.mboard.savedAudio.v1"
    static let audioName = "Reading.m4a"
    enum Failure: Error { case unavailable, invalid }
    var root = KeyboardPreferences.sharedContainer?.appendingPathComponent("SavedAudio", isDirectory: true)

    func folder(_ id: UUID) throws -> URL {
        guard let root else { throw Failure.unavailable }
        return root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func save(_ item: SavedAudio) throws {
        guard item.valid else { throw Failure.invalid }
        guard var root else { throw Failure.unavailable }
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        let folder = try folder(item.id)
        #if os(iOS)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false,
                                    attributes: [.protectionKey: FileProtectionType.complete])
        #else
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        #endif
        do {
            let data = try JSONEncoder().encode(item)
            let file = folder.appendingPathComponent("reading.json")
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: file, options: .atomic)
            #endif
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }

    func load(reusing previous: [UUID: SavedAudio] = [:]) throws -> [SavedAudio] {
        guard let root else { throw Failure.unavailable }
        let folders: [URL]
        do {
            folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        } catch CocoaError.fileReadNoSuchFile { return [] }
        return try folders.compactMap { folder -> SavedAudio? in
            try Task.checkCancellation()
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  id.uuidString == folder.lastPathComponent else { return nil }
            let data: Data
            do {
                guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { return nil }
                // Reading requests are immutable. Editing or resaving creates a new ID.
                if let existing = previous[id] { return existing }
                let file = folder.appendingPathComponent("reading.json")
                // Bound the read before decoding. Allow six bytes per escaped character plus metadata.
                let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      let size = attributes[.size] as? NSNumber,
                      size.int64Value <= 6 * ReadingLimit.reader.bytes + 1024 else { return nil }
                data = try Data(contentsOf: file)
            } catch CocoaError.fileReadNoSuchFile { return nil } // Still being written or just deleted.
            catch CocoaError.fileNoSuchFile { return nil }
            guard let item = try? JSONDecoder().decode(SavedAudio.self, from: data),
                  item.id == id, item.valid else { return nil }
            return item
        }.sorted {
            if $0.created == $1.created { return $0.id.uuidString < $1.id.uuidString }
            return $0.created > $1.created
        }
    }

    func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: folder(id))
    }
}
