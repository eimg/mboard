import Foundation
import SQLite3

// Retain previously saved versions and the user's choice when editing older history.
struct SpeechModel: Codable, Hashable {
    let repositoryID: String
    static let raj = Self(repositoryID: "aungzaythant/Raj-0.6B")
    var name: String {
        repositoryID == "YeeNyunn/nara-sar" ? "Nara SAR" : String(repositoryID.split(separator: "/").last ?? "")
    }
}

struct ModelTranscript: Codable, Equatable {
    let model: SpeechModel
    let text: String
}

struct SavedTranscript: Identifiable, Codable, Equatable {
    let id: UUID
    let created: Date
    var text: String
    var alternatives: [ModelTranscript] = []
    var selectedModel: SpeechModel?
    var translations: [String: String] = [:]
    var duration: TimeInterval?
    var continuous = false
    var recording: OriginalRecording?
    var isLongNote: Bool { continuous || (duration ?? 0) > 20 }

    static func elapsed(_ duration: TimeInterval) -> String {
        guard duration >= 0, duration < Double(Int.max) else { return "–" }
        let seconds = Int(duration)
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    var displayedText: String { selectedAlternative?.text ?? text }
    func containsVersion(_ source: String) -> Bool {
        text.utf8.elementsEqual(source.utf8) || alternatives.contains { $0.text.utf8.elementsEqual(source.utf8) }
    }

    var selectedAlternative: ModelTranscript? {
        alternatives.first { $0.model == selectedModel }
    }
}

// Older builds stored an optional alternate. Keep the text the user selected when
// decoding those entries. The optional Raj text belongs to the same phrase.
extension SavedTranscript {
    private enum LegacyKeys: String, CodingKey { case mixedText, usesEnglishMix, refinedText, refinedModel }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let original = try fields.decode(String.self, forKey: .text)
        let selected = try legacy.decodeIfPresent(Bool.self, forKey: .usesEnglishMix) == true
        let alternate = selected ? try legacy.decodeIfPresent(String.self, forKey: .mixedText) : nil
        var alternatives = try fields.decodeIfPresent([ModelTranscript].self, forKey: .alternatives) ?? []
        if alternatives.isEmpty, let text = try legacy.decodeIfPresent(String.self, forKey: .refinedText) {
            let model = try legacy.decodeIfPresent(SpeechModel.self, forKey: .refinedModel) ?? .raj
            alternatives = [ModelTranscript(model: model, text: text)]
        }
        // Before selections were saved, opening history displayed the newest alternative.
        let selection = fields.contains(.selectedModel)
            ? try fields.decodeIfPresent(SpeechModel.self, forKey: .selectedModel)
            : alternatives.last?.model
        self.init(id: try fields.decode(UUID.self, forKey: .id),
                  created: try fields.decode(Date.self, forKey: .created),
                  text: alternate ?? original, alternatives: alternatives, selectedModel: selection,
                  translations: try fields.decodeIfPresent([String: String].self, forKey: .translations) ?? [:],
                  duration: try fields.decodeIfPresent(Double.self, forKey: .duration),
                  continuous: try fields.decodeIfPresent(Bool.self, forKey: .continuous) ?? false,
                  // A malformed attachment must not block the whole history. In particular,
                  // never turn an unreadable expiration date into unlimited retention.
                  recording: try? fields.decodeIfPresent(OriginalRecording.self, forKey: .recording))
    }

    private enum CodingKeys: String, CodingKey { case id, created, text, alternatives, selectedModel, translations, duration, continuous, recording }
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(created, forKey: .created)
        try fields.encode(text, forKey: .text)
        try fields.encodeIfPresent(duration, forKey: .duration)
        try fields.encodeIfPresent(recording, forKey: .recording)
        if continuous { try fields.encode(true, forKey: .continuous) }
        if !translations.isEmpty { try fields.encode(translations, forKey: .translations) }
        if !alternatives.isEmpty {
            try fields.encode(alternatives, forKey: .alternatives)
            // An explicit null records the choice of the original Freococo transcript.
            try fields.encode(selectedModel, forKey: .selectedModel)
        }
    }
}

struct TranscriptDay: Identifiable {
    let date: Date
    let entries: [SavedTranscript]
    var id: Date { date }

    static func grouped(_ entries: some Sequence<SavedTranscript>, calendar: Calendar) -> [TranscriptDay] {
        let days = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.created) }
        return days.keys.sorted(by: >).map { date in
            TranscriptDay(date: date, entries: days[date, default: []].sorted { $0.created > $1.created })
        }
    }
}

struct TranscriptFilter: Equatable {
    var text = ""
    var continuous = false
    var recorded = false
    var day: DateInterval?
    var page = 0

    // Match within an unspaced sentence, even in the middle of a composed
    // syllable. Never transform the transcript used for edits or playback.
    static func folded(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.lowercased().unicodeScalars {
            switch scalar.value {
            case 0x1040...0x1049: result.append(UnicodeScalar(48 + scalar.value - 0x1040)!)
            case 0x1090...0x1099: result.append(UnicodeScalar(48 + scalar.value - 0x1090)!)
            default: result.append(scalar)
            }
        }
        return String(result)
    }
}

struct TranscriptStore {
    // Keep the legacy URL as the anchor for sibling audio and checkpoint directories.
    let file: URL
    var database: URL { file.deletingLastPathComponent().appendingPathComponent("NoteHistory/notes.sqlite") }
    static let pageSize = 30

    struct Page {
        var notes: [SavedTranscript]
        var hasMore: Bool
    }

    struct Catalog {
        var dates = [UUID: Date]()
        var continuous = Set<UUID>()
        // A nil expiration means unlimited retention. Missing keys mean no audio.
        var recordings = [UUID: Date?]()

        mutating func add(_ note: SavedTranscript) {
            dates[note.id] = note.created
            if note.continuous { continuous.insert(note.id) }
            if let audio = note.recording { recordings.updateValue(audio.expires, forKey: note.id) }
        }

        mutating func remove(_ id: UUID) {
            dates.removeValue(forKey: id)
            continuous.remove(id)
            recordings.removeValue(forKey: id)
        }
    }

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
        file = directory.appendingPathComponent("transcripts.json")
    }

    func catalog() throws -> Catalog {
        let db = try HistoryDatabase(self)
        var result = Catalog()
        try db.rows("SELECT id,created,continuous,recorded,expires FROM notes") { row in
            guard let text = sqlite3_column_text(row, 0), let id = UUID(uuidString: String(cString: text)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            result.dates[id] = Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 1))
            if sqlite3_column_int(row, 2) != 0 { result.continuous.insert(id) }
            if sqlite3_column_int(row, 3) != 0 {
                let expires = sqlite3_column_type(row, 4) == SQLITE_NULL ? nil :
                    Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 4))
                result.recordings.updateValue(expires, forKey: id)
            }
        }
        return result
    }

    func page(_ filter: TranscriptFilter = TranscriptFilter()) throws -> Page {
        let db = try HistoryDatabase(self)
        var sql = "SELECT payload FROM notes WHERE 1"
        var values = [HistoryDatabase.Value]()
        if filter.continuous { sql += " AND continuous=1" }
        if filter.recorded {
            // A cleanup task may still be waiting to remove expired audio.
            // Exclude it before pagination, even if file deletion failed.
            sql += " AND recorded=1 AND (expires IS NULL OR (typeof(expires) IN ('integer','real') AND expires>?))"
            values.append(.number(Date().timeIntervalSinceReferenceDate))
        }
        if let day = filter.day {
            sql += " AND created>=? AND created<?"
            values += [.number(day.start.timeIntervalSinceReferenceDate), .number(day.end.timeIntervalSinceReferenceDate)]
        }
        let term = filter.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty {
            sql += " AND instr(search,?)>0"
            values.append(.string(TranscriptFilter.folded(term)))
        }
        sql += " ORDER BY position DESC LIMIT \(Self.pageSize + 1) OFFSET \(filter.page * Self.pageSize)"
        var notes = try db.notes(sql, values, cancellable: true)
        let more = notes.count > Self.pageSize
        if more { notes.removeLast() }
        return Page(notes: notes, hasMore: more)
    }

    func insert(_ note: SavedTranscript) throws {
        try HistoryDatabase(self).insert(note)
    }

    // Perform the stale-source check and write under the same writer lock.
    func update(_ id: UUID, change: (inout SavedTranscript) throws -> Void) throws -> SavedTranscript? {
        let db = try HistoryDatabase(self)
        return try db.transaction {
            guard var note = try db.note(id) else { return nil }
            try change(&note)
            try db.update(note)
            return note
        }
    }

    func detachAudio(_ ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        let db = try HistoryDatabase(self)
        try db.transaction {
            for id in ids {
                guard var note = try db.note(id), note.recording != nil else { continue }
                note.recording = nil
                try db.update(note)
            }
        }
    }

    func delete(_ id: UUID) throws {
        try HistoryDatabase(self).rows("DELETE FROM notes WHERE id=?", [.string(id.uuidString)])
    }

    func clear() throws {
        try HistoryDatabase(self).rows("DELETE FROM notes")
    }

    #if DEBUG
    // Full snapshots are only for isolated fixtures and recovery assertions.
    func load() throws -> [SavedTranscript] {
        try HistoryDatabase(self).notes("SELECT payload FROM notes ORDER BY position DESC")
    }

    func save(_ entries: [SavedTranscript]) throws {
        let db = try HistoryDatabase(self)
        try db.transaction {
            try db.rows("DELETE FROM notes")
            for note in entries.reversed() { try db.insert(note) }
        }
    }
    #endif
}

// Connections belong to a single operation. WAL lets a cancellable background
// search read its snapshot without delaying the recorder's next commit.
private final class HistoryDatabase {
    enum Value {
        case string(String), number(Double), bytes(Data), null
    }
    private var connection: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(_ store: TranscriptStore) throws {
        let url = store.database
        let folder = url.deletingLastPathComponent()
        let files = FileManager.default
        #if os(iOS)
        let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        let attributes: [FileAttributeKey: Any] = [:]
        #endif
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
        // Sidecars inherit protection from this directory. The database, like
        // the previous JSON file, is eligible for device backup.
        guard sqlite3_open(url.path, &connection) == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        sqlite3_busy_timeout(connection, 1500)
        try rows("PRAGMA secure_delete=ON")
        try rows("PRAGMA synchronous=FULL")
        var version: Int32 = 0
        try rows("PRAGMA user_version") { version = sqlite3_column_int($0, 0) }
        guard (0...2).contains(version) else { throw CocoaError(.fileReadUnknown) }
        let resuming = version == 1
        if version == 0 {
            try rows("PRAGMA journal_mode=WAL")
            try transaction {
                try rows("""
                    CREATE TABLE notes(position INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE,
                        created REAL NOT NULL, continuous INTEGER NOT NULL, recorded INTEGER NOT NULL,
                        expires REAL, search TEXT NOT NULL, payload BLOB NOT NULL)
                    """)
                // Keep calendar and recording maintenance independent of note size.
                try rows("CREATE INDEX catalog ON notes(created,id,continuous,recorded,expires)")
                if let legacy = try readLegacy(store.file) {
                    // Retain the original order even when timestamps tie.
                    for item in legacy.reversed() { try insert(item) }
                    try verify(legacy)
                    try rows("PRAGMA user_version=1")
                    version = 1
                } else {
                    try rows("PRAGMA user_version=2")
                    version = 2
                }
            }
        }
        if version == 1 {
            // After a crash between commit and removal, verify the source again.
            // Never re-import it or let a mutation race its retirement.
            if resuming, let legacy = try readLegacy(store.file) { try verify(legacy) }
            do { try files.removeItem(at: store.file) }
            catch CocoaError.fileNoSuchFile {}
            try rows("PRAGMA user_version=2")
        }
    }

    private func readLegacy(_ url: URL) throws -> [SavedTranscript]? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return try decoder.decode([SavedTranscript].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func verify(_ legacy: [SavedTranscript]) throws {
        var index = 0
        try rows("SELECT payload FROM notes ORDER BY position DESC") { row in
            guard index < legacy.count else { throw CocoaError(.fileReadCorruptFile) }
            let restored = try decode(row)
            let original = legacy[index]
            guard restored == original, restored.text.utf8.elementsEqual(original.text.utf8),
                  restored.displayedText.utf8.elementsEqual(original.displayedText.utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            index += 1
        }
        guard index == legacy.count else { throw CocoaError(.fileReadCorruptFile) }
    }

    deinit { sqlite3_close(connection) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try rows("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try rows("COMMIT")
            return value
        } catch {
            try? rows("ROLLBACK")
            throw error
        }
    }

    func rows(_ sql: String, _ values: [Value] = [], read: (OpaquePointer) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let i = Int32(offset + 1)
            let status: Int32
            switch value {
            case let .string(text):
                status = sqlite3_bind_text(statement, i, text, Int32(text.utf8.count), copy)
            case let .number(number): status = sqlite3_bind_double(statement, i, number)
            case let .bytes(data):
                status = data.withUnsafeBytes { sqlite3_bind_blob(statement, i, $0.baseAddress, Int32(data.count), copy) }
            case .null: status = sqlite3_bind_null(statement, i)
            }
            guard status == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try read(statement)
            case SQLITE_DONE: return
            case SQLITE_INTERRUPT: throw CancellationError()
            case SQLITE_FULL: throw CocoaError(.fileWriteOutOfSpace)
            default: throw CocoaError(.fileWriteUnknown)
            }
        }
    }

    private func decode(_ row: OpaquePointer) throws -> SavedTranscript {
        guard let bytes = sqlite3_column_blob(row, 0) else { throw CocoaError(.fileReadCorruptFile) }
        return try decoder.decode(SavedTranscript.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0))))
    }

    func notes(_ sql: String, _ values: [Value] = [], cancellable: Bool = false) throws -> [SavedTranscript] {
        var result = [SavedTranscript]()
        if cancellable {
            sqlite3_progress_handler(connection, 1000, { _ in Task.isCancelled ? 1 : 0 }, nil)
        }
        defer { sqlite3_progress_handler(connection, 0, nil, nil) }
        try rows(sql, values) { result.append(try decode($0)) }
        return result
    }

    func note(_ id: UUID) throws -> SavedTranscript? {
        try notes("SELECT payload FROM notes WHERE id=?", [.string(id.uuidString)]).first
    }

    private func values(_ note: SavedTranscript) throws -> [Value] {
        [.number(note.created.timeIntervalSinceReferenceDate), .number(note.continuous ? 1 : 0),
         .number(note.recording == nil ? 0 : 1),
         note.recording?.expires.map { .number($0.timeIntervalSinceReferenceDate) } ?? .null,
         .string(TranscriptFilter.folded(note.displayedText)), .bytes(try encoder.encode(note)), .string(note.id.uuidString)]
    }

    func insert(_ note: SavedTranscript) throws {
        try rows("INSERT INTO notes(created,continuous,recorded,expires,search,payload,id) VALUES(?,?,?,?,?,?,?)", values(note))
    }

    func update(_ note: SavedTranscript) throws {
        try rows("UPDATE notes SET created=?,continuous=?,recorded=?,expires=?,search=?,payload=? WHERE id=?", values(note))
    }
}

extension TranscriptStore.Catalog {
    func days(continuousOnly: Bool, calendar: Calendar) async -> Set<Date> {
        var days = Set<Date>()
        for (id, date) in dates {
            if Task.isCancelled { break }
            if !continuousOnly || continuous.contains(id) { days.insert(calendar.startOfDay(for: date)) }
        }
        return days
    }
}
