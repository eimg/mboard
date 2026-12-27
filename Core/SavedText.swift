import CryptoKit
import Foundation

struct SavedText: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var text = ""
    var pinned = false

    // Conflict checks and card taps must match the exact text saved on disk.
    // Swift String equality also accepts canonically equivalent spellings.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.pinned == rhs.pinned &&
            lhs.title.utf8.elementsEqual(rhs.title.utf8) && lhs.text.utf8.elementsEqual(rhs.text.utf8)
    }

    var valid: Bool {
        text.utf16.count <= 4096 && title.utf16.count <= 80 && !text.contains("\0") && !title.contains("\0")
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct SavedTextStore {
    enum Failure: Error { case unavailable, invalid, stale }
    static let limit = 128
    // 128 titles and bodies need under 4 MiB even at six JSON bytes per UTF-16 unit.
    private static let maximumBytes = 4 * 1024 * 1024
    var root = KeyboardPreferences.sharedFile?.deletingLastPathComponent()

    private var directory: URL? { root?.appendingPathComponent("SavedText", isDirectory: true) }

    // A card tap must check the file even if its size and modification time
    // look unchanged. Keep only a digest alongside the panel's decoded items.
    struct Snapshot {
        let items: [SavedText]
        fileprivate let digest: SHA256.Digest?
    }

    private func read() throws -> Data? {
        guard let file = directory?.appendingPathComponent("items.json") else { throw Failure.unavailable }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber,
                  size.int64Value <= Self.maximumBytes else { throw Failure.invalid }
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            guard data.count <= Self.maximumBytes else { throw Failure.invalid }
            return data
        } catch CocoaError.fileReadNoSuchFile { return nil }
        catch CocoaError.fileNoSuchFile { return nil }
    }

    private func decode(_ data: Data?) throws -> [SavedText] {
        guard let data else { return [] }
        let items = try JSONDecoder().decode([SavedText].self, from: data)
        guard Self.valid(items) else { throw Failure.invalid }
        return items
    }

    func load() throws -> [SavedText] { try decode(read()) }

    /// Return nil when the existing snapshot still describes the entire file.
    func changes(since previous: Snapshot?) throws -> Snapshot? {
        let data = try read()
        let digest = data.map { SHA256.hash(data: $0) }
        if let previous, previous.digest == digest { return nil }
        return Snapshot(items: try decode(data), digest: digest)
    }

    private static func valid(_ items: [SavedText]) -> Bool {
        items.count <= limit && Set(items.map(\.id)).count == items.count && items.allSatisfy(\.valid)
    }

    /// Serialize writers in the app and the extension. An editor left open in
    /// either process must never silently replace a newer revision.
    @discardableResult
    func save(_ items: [SavedText], replacing previous: [SavedText]) throws -> [SavedText] {
        guard Self.valid(items) else { throw Failure.invalid }
        guard var folder = directory else { throw Failure.unavailable }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let sorted = items.filter(\.pinned) + items.filter { !$0.pinned }
        let data = try JSONEncoder().encode(sorted)
        var error: NSError?
        var result: Result<Void, Error> = .failure(Failure.unavailable)
        NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent("items.json"),
                                       options: .forReplacing, error: &error) { file in
            result = Result {
                guard try load() == previous else { throw Failure.stale }
                #if os(iOS)
                try data.write(to: file, options: [.atomic, .completeFileProtection])
                #else
                try data.write(to: file, options: .atomic)
                #endif
            }
        }
        if let error { throw error }
        try result.get()
        return sorted
    }
}
