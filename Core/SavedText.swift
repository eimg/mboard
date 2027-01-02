import CryptoKit
import Foundation
#if os(iOS)
import notify
#endif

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

    // Trim only the list labels. Review, editing and insertion use the original.
    var displayTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var preview: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func matches(_ query: String) -> Bool {
        // Match partial Myanmar syllables while the user is still typing.
        query.isEmpty || title.range(of: query, options: [.literal, .caseInsensitive]) != nil
            || text.range(of: query, options: [.literal, .caseInsensitive]) != nil
    }

    var valid: Bool {
        text.utf16.count <= 4096 && title.utf16.count <= 80 && !text.contains("\0") && !title.contains("\0")
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// A section starts a new row even if the preceding section ends in a single card.
struct SavedTextGrid {
    enum Row {
        case heading(String)
        case cards([SavedText])
    }

    let columns: Int
    private(set) var rows: [Row] = []

    init(_ items: [SavedText], columns: Int) {
        self.columns = columns
        for pinned in [true, false] {
            let group = items.filter { $0.pinned == pinned }
            guard !group.isEmpty else { continue }
            rows.append(.heading(pinned ? "Pinned" : "Saved"))
            for start in stride(from: 0, to: group.count, by: columns) {
                rows.append(.cards(Array(group[start..<min(start + columns, group.count)])))
            }
        }
    }

    func row(for id: UUID) -> Int? {
        rows.firstIndex {
            guard case let .cards(cards) = $0 else { return false }
            return cards.contains { $0.id == id }
        }
    }

    func firstCard(from row: Int) -> UUID? {
        for case let .cards(cards) in rows.dropFirst(row) { return cards.first?.id }
        return nil
    }
}

struct SavedTextStore {
    #if os(iOS)
    // The app and extension may both be visible in separate iPad windows.
    // The notification carries no content. Readers check the protected file.
    private static let changed = "com.eimg.mboard.saved-text.changed"

    final class Observation {
        private let token: Int32

        init?(_ refresh: @escaping () -> Void) {
            var token: Int32 = 0
            guard notify_register_dispatch(SavedTextStore.changed, &token, .main, { _ in
                refresh()
            }) == NOTIFY_STATUS_OK else { return nil }
            self.token = token
        }

        deinit { notify_cancel(token) }
    }
    #endif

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

    // Detect additions by identity. A rename, pin or reorder must not steal
    // the scroll position in another window.
    static func addedID(in items: [SavedText], since previous: [SavedText]) -> UUID? {
        let ids = Set(previous.map(\.id))
        return items.first { !ids.contains($0.id) }?.id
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
        #if os(iOS)
        notify_post(Self.changed)
        #endif
        return sorted
    }
}
