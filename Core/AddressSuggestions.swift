import Foundation

/// The only persistent values are complete mailboxes and DNS hostnames.
/// Keep them out of the general spelling and next-word indexes.
struct AddressHistory: Codable {
    private struct Entry: Codable {
        let value: String
        let count: Int
    }
    private var entries: [Entry] = []

    var ranked: [String] {
        entries.prefix(128).filter { Self.valid($0.value) }.enumerated().sorted {
            $0.element.count == $1.element.count ? $0.offset < $1.offset : $0.element.count > $1.element.count
        }.map(\.element.value)
    }

    mutating func forget(_ value: String) {
        entries.removeAll { $0.value == value }
    }

    mutating func record(_ value: String) {
        guard Self.valid(value) else { return }
        let count = entries.first { $0.value == value }?.count ?? 0
        forget(value)
        entries.insert(Entry(value: value, count: min(count, 9999) + 1), at: 0)
        entries = Array(entries.prefix(128))
    }

    static func valid(_ value: String) -> Bool {
        guard value.utf8.count <= 254, value.utf8.allSatisfy({ $0 < 128 }) else { return false }
        let parts = value.components(separatedBy: "@")
        if parts.count == 2 {
            let name = parts[0]
            guard !name.isEmpty, name.count <= 64, !name.hasPrefix("."), !name.hasSuffix("."),
                  !name.contains(".."), name.allSatisfy({ $0.isLetter || $0.isNumber || "._+-".contains($0) })
            else { return false }
        } else if parts.count != 1 { return false }
        let labels = parts.last!.components(separatedBy: ".")
        return labels.count >= 2 && labels.last!.count >= 2 && labels.last!.allSatisfy(\.isLetter)
            && labels.allSatisfy { label in
                (1...63).contains(label.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                    && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            }
    }
}

enum AddressField { case email, url, prose }

struct AddressQuery: Equatable {
    struct Pick: Equatable {
        let title: String
        let suffix: String
        let remembered: String?
    }
    private static let mail = ["gmail.com", "outlook.com", "yahoo.com", "icloud.com", "hotmail.com",
                               "googlemail.com", "proton.me", "live.com", "protonmail.com"]
    private static let sites = ["google.com", "youtube.com", "facebook.com", "github.com", "gitlab.com",
                                "gmail.com", "wikipedia.org", "instagram.com", "linkedin.com", "reddit.com",
                                "chatgpt.com", "x.com", "tiktok.com", "amazon.com", "apple.com", "microsoft.com"]
    let field: AddressField
    let token: String
    private let prefix: String
    private let mail: Bool

    static func host(_ value: String) -> String {
        for scheme in ["https://", "http://"] where value.lowercased().hasPrefix(scheme) {
            return String(value.dropFirst(scheme.count))
        }
        return value
    }

    init?(before: String, field: AddressField) {
        guard before.last?.isWhitespace == false else { return nil }
        let token = String(before.suffix(260).split(whereSeparator: \.isWhitespace).last ?? "")
        guard !token.isEmpty, token.utf8.count < 260 else { return nil }
        let host = Self.host(token)
        let web = host != token || token.lowercased().hasPrefix("www.")
        let parts = token.components(separatedBy: "@")
        let mail = field == .email || (field == .prose && !web && parts.count > 1)
        guard field != .prose || mail || web else { return nil }
        self.field = field
        self.token = token
        self.mail = mail
        self.prefix = mail ? parts.last! : host
    }

    func matches(_ history: AddressHistory) -> [Pick] {
        let known = field == .prose ? [] : history.ranked
        let choices: [String]
        if mail {
            if token.contains("@") {
                guard AddressHistory.valid(String(token.prefix { $0 != "@" }) + "@example.org"),
                      token.filter({ $0 == "@" }).count == 1 else { return [] }
                choices = known.filter { $0.contains("@") }.map { String($0.split(separator: "@").last!) } + Self.mail
            } else {
                guard prefix.count >= 2 else { return [] }
                choices = known.filter { $0.contains("@") }
            }
        } else {
            let www = prefix.lowercased().hasPrefix("www.")
            choices = known.filter { !$0.contains("@") } + Self.sites.map { www ? "www." + $0 : $0 }
        }
        var seen = Set<String>()
        var picks: [Pick] = []
        for choice in choices where choice.count > prefix.count && choice.lowercased().hasPrefix(prefix.lowercased()) {
            guard seen.insert(choice.lowercased()).inserted else { continue }
            // A mailbox domain may also be a saved website. Never delete that unrelated entry.
            let canForget = !mail || choice.contains("@")
            picks.append(Pick(title: choice, suffix: String(choice.dropFirst(prefix.count)),
                              remembered: canForget && known.contains(choice) ? choice : nil))
            if picks.count == 3 { break }
        }
        return picks
    }
}

/// Require a continuous, verified run starting at an empty field. Never adopt a
/// host-provided prefix, a paste or any text following the hostname.
struct AddressRun {
    private var document: UUID?
    private var field: AddressField?
    private var typed = ""

    mutating func append(_ key: String, field: AddressField, from before: HostContext, to after: HostContext) -> String? {
        guard field != .prose, before.document != nil, before.selection?.isEmpty != false,
              before.after?.isEmpty != false, (before.before ?? "") == typed, typed.isEmpty || (document == before.document && self.field == field),
              !key.isEmpty, key.utf8.count + typed.utf8.count <= 262,
              after.document == before.document,
              after.selection?.isEmpty != false, after.after?.isEmpty != false, after.before == typed + key else { self = AddressRun(); return nil }
        if field == .url, ["/", "?", "#"].contains(key), !["http:", "https:", "http:/", "https:/"].contains(typed.lowercased()) {
            return finish()
        }
        document = before.document
        self.field = field
        typed += key
        return nil
    }

    mutating func finish() -> String? {
        defer { self = AddressRun() }
        let value = field == .url ? AddressQuery.host(typed).lowercased() : typed
        guard let field, (field == .email) == value.contains("@"), AddressHistory.valid(value) else { return nil }
        return value
    }
}
