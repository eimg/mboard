import Foundation
#if os(iOS)
import os
#endif

/// MBP1 has a sorted UTF-8 row per context. Only decode a matching row,
/// never the entire dictionary. Offsets include a sentinel at the end.
struct PrefixTable: Sendable {
    private let data: Data
    private let count: Int

    init?(_ data: Data) {
        guard (12...1_048_576).contains(data.count), data.starts(with: "MBP1".utf8) else { return nil }
        let count = data.withUnsafeBytes { Self.offset(4, in: $0) }
        guard count > 0, count <= (data.count - 12) / 4,
              data.withUnsafeBytes({ Self.offset(8, in: $0) == 12 + 4 * count &&
                  Self.offset(8 + 4 * count, in: $0) == data.count }) else { return nil }
        self.data = data
        self.count = count
    }

    private static func offset(_ index: Int, in bytes: UnsafeRawBufferPointer) -> Int {
        Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: index, as: UInt32.self)))
    }

    func words(after context: String) -> [String] {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var low = 0, high = count
            while low < high {
                let mid = (low + high) / 2
                let start = Self.offset(8 + mid * 4, in: bytes)
                let end = Self.offset(12 + mid * 4, in: bytes)
                guard start >= 12 + count * 4, start < end, end <= bytes.count, end - start <= 1024,
                      let tab = bytes[start..<end].firstIndex(of: 9) else { return [] }
                let key = bytes[start..<tab]
                if key.elementsEqual(context.utf8) {
                    return bytes[(tab + 1)..<end].split(separator: 9).prefix(8).compactMap {
                        String(bytes: $0, encoding: .utf8)
                    }
                }
                if key.lexicographicallyPrecedes(context.utf8) { low = mid + 1 }
                else { high = mid }
            }
            return []
        }
    }
}

/// Immutable snapshots let a lookup finish even when the keyboard drops the mapping.
final class PrefixPredictions: @unchecked Sendable {
    static let shared = PrefixPredictions()
    private let lock = NSLock()
    private var cached: PrefixTable?

    func release() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    private func table() -> PrefixTable? {
        #if os(iOS)
        guard os_proc_available_memory() > 12 * 1024 * 1024 else { release(); return nil }
        #endif
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "PrefixPredictions", withExtension: "mbp"),
              let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        cached = PrefixTable(data)
        return cached
    }

    /// Only extend a spaced token at the end of prose. Corrections, splits,
    /// intentional case replacements and their literal stay in their original order.
    func ranked(_ original: [Completion], before: String, language: Language,
                associations: Set<String>, allCaps: Bool) -> [Completion] {
        guard original.allSatisfy({ $0.action == .append || $0.action == .keep }),
              let space = before.suffix(128).lastIndex(of: " ") else { return original }
        let prefix = String(before[before.index(after: space)...])
        guard !prefix.isEmpty, prefix.unicodeScalars.count <= 48 else { return original }
        if language == .english {
            guard prefix.allSatisfy(EnglishToken.part),
                  prefix.dropFirst().allSatisfy({ !$0.isUppercase }) || prefix == prefix.uppercased()
            else { return original }
        } else {
            guard prefix.unicodeScalars.allSatisfy(Language.isBurmeseWordScalar) else { return original }
        }
        let left = before[..<space].suffix(128)
        let tail = left.startIndex == before.startIndex ? left : left.drop(while: { !$0.isWhitespace })
        let line = tail.reversed().prefix { !$0.isWhitespace || $0 == " " }.reversed()
        let tokens = line.split(separator: " ")
        guard let last = tokens.last, let table = table() else { return original }
        let one = Completions.key(String(last))
        let earlier = tokens.dropLast().last.map { Completions.key(String($0)) }
        let pair = earlier.map { table.words(after: $0 + " " + one) } ?? []
        let needle = Completions.key(prefix)
        func matches(_ word: String) -> Bool {
            let key = Completions.key(word)
            return key.utf8.count > needle.utf8.count && key.utf8.starts(with: needle.utf8)
        }
        let model = (pair + table.words(after: one)).filter(matches)
        let built = NextWordContext.bundled(language, last: one, previous: earlier).prefix(3).filter(matches)
        guard !model.isEmpty || !built.isEmpty else { return original }

        let literal = original.first { $0.action == .keep }
        let base = original.filter { $0.action == .append }
        let personal = base.filter { associations.contains(Completions.key($0.title)) }
        let caps = language == .english && (allCaps || (prefix.count > 1 && prefix == prefix.uppercased()))
        var result = [Completion]()
        var seen = Set<String>()
        func add(_ title: String) {
            guard result.count < (literal == nil ? 3 : 2) else { return }
            let key = Completions.key(title)
            guard seen.insert(key).inserted else { return }
            if let existing = base.first(where: { Completions.key($0.title) == key }) {
                result.append(existing)
            } else {
                let rest = String(title.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
                let suffix = caps ? rest.uppercased() : rest
                result.append(Completion(title: prefix + suffix, suffix: suffix))
            }
        }
        if let first = personal.first { add(first.title) }
        if let first = model.first { add(first) }
        if let first = built.first { add(first) }
        if let first = base.first { add(first.title) }
        for item in personal { add(item.title) }
        for title in model { add(title) }
        for title in built { add(title) }
        for item in base { add(item.title) }
        if let literal { result.append(literal) }
        return result
    }
}
