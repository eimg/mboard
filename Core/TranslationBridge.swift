import Foundation
#if os(iOS)
import notify
#endif

/// Local, one-shot handoff. Keep this file identical in MBoard and MSpeech.
struct TranslationBridge {
    static let changes = "com.eimg.mboard.translate.v1"
    static let selectionLimit = 240
    let directory: URL

    struct Request: Codable, Equatable {
        let id: UUID
        let invoked: Date
        var includesWholeField: Bool?
    }

    // Setup can fail before a text request. Use a separate payload so even an
    // older keyboard will never send a draft in response to an error.
    enum SetupIssue: Error, Codable, Equatable {
        case missingModel
        case missingLanguage(String)
        case unsupported(String)
        case requiresNewerOS(String)
    }

    struct Notice: Codable, Equatable {
        let invoked: Date
        let issue: SetupIssue
    }

    private var noticeURL: URL { directory.appendingPathComponent("setup-issue") }

    // The shortcut serializes invocations. Retire the previous request even if
    // the producer was killed moments ago and this invocation fails setup.
    private func prepareHandoff() throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try? files.removeItem(at: directory.appendingPathComponent("request"))
        try? files.removeItem(at: noticeURL)
        for item in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where UUID(uuidString: item.lastPathComponent) != nil {
            try? files.removeItem(at: item)
        }
    }

    func report(_ issue: SetupIssue, invoked: Date) throws {
        try prepareHandoff()
        try write(JSONEncoder().encode(Notice(invoked: invoked, issue: issue)), to: noticeURL)
        signal()
    }

    func notice(now: Date = Date()) -> Notice? {
        guard let data = try? Data(contentsOf: noticeURL),
              let notice = try? JSONDecoder().decode(Notice.self, from: data),
              (0...4).contains(now.timeIntervalSince(notice.invoked)) else { return nil }
        return notice
    }

    enum Reply: Codable, Equatable {
        case selected(String)
        case tooLong
        case noSelection
    }

    #if os(iOS)
    static var shared: Self? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictationBridge.group).map {
            Self(directory: $0.appendingPathComponent("Library/Caches/MBoardTranslation-v1"))
        }
    }
    #endif

    func begin(at date: Date = Date(), includesWholeField: Bool = false) throws -> Request {
        let files = FileManager.default
        try prepareHandoff()
        let request = Request(id: UUID(), invoked: date, includesWholeField: includesWholeField ? true : nil)
        try files.createDirectory(at: folder(request), withIntermediateDirectories: false)
        do {
            try write(JSONEncoder().encode(request), to: directory.appendingPathComponent("request"))
        } catch {
            finish(request)
            throw error
        }
        signal()
        return request
    }

    func pending(now: Date = Date()) -> Request? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("request")),
              let request = try? JSONDecoder().decode(Request.self, from: data),
              (0...4).contains(now.timeIntervalSince(request.invoked)), exists(request) else { return nil }
        return request
    }

    func exists(_ request: Request) -> Bool { FileManager.default.fileExists(atPath: folder(request).path) }

    func respond(to request: Request, selection: String?) -> Bool {
        respond(to: request, reply: Self.reply(for: selection))
    }

    static func reply(for text: String?) -> Reply {
        guard let text, !text.isEmpty else { return .noSelection }
        guard text.utf8.count <= 4096, text.count <= selectionLimit else { return .tooLong }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .noSelection : .selected(text)
    }

    func respond(to request: Request, reply: Reply) -> Bool {
        guard pending() == request else { return false }
        let claim = folder(request).appendingPathComponent("keyboard")
        do {
            // Exclusive claim prevents two keyboard controllers from answering the same shortcut.
            try FileManager.default.createDirectory(at: claim, withIntermediateDirectories: false)
            try write(JSONEncoder().encode(reply), to: folder(request).appendingPathComponent("source"))
            return true
        } catch { return false }
    }

    func takeReply(_ request: Request) -> Reply? {
        let url = folder(request).appendingPathComponent("source")
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        return try? JSONDecoder().decode(Reply.self, from: data)
    }

    func publish(_ text: String, for request: Request) throws {
        try write(Data(text.utf8), to: folder(request).appendingPathComponent("english"))
        signal()
    }

    func translation(_ request: Request) -> String? {
        try? String(contentsOf: folder(request).appendingPathComponent("english"), encoding: .utf8)
    }

    func acknowledge(_ request: Request) throws {
        try write(Data(), to: folder(request).appendingPathComponent("received"))
    }

    func wasReceived(_ request: Request) -> Bool {
        FileManager.default.fileExists(atPath: folder(request).appendingPathComponent("received").path)
    }

    func finish(_ request: Request) {
        try? FileManager.default.removeItem(at: folder(request))
        signal()
    }

    private func folder(_ request: Request) -> URL { directory.appendingPathComponent(request.id.uuidString) }
    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
    private func signal() {
        #if os(iOS)
        notify_post(Self.changes)
        #endif
    }
}
