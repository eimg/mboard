import Foundation

/// Shared by MBoard and MSpeech. Legacy shortcut requests keep their smaller limit.
enum TranslationDraft {
    /// Burmese spelling units for limits and model boundaries only. The editor
    /// still needs its own cursor offsets and the exact, unmodified source.
    struct Units: Sequence, IteratorProtocol {
        private var rest: Substring

        init(_ text: Substring) { rest = text }

        private func isBase(_ scalar: Unicode.Scalar) -> Bool {
            RegionalLanguage.isBase(scalar) || scalar == "ႎ" || (0x1052...0x1055).contains(scalar.value)
        }

        mutating func next() -> Substring? {
            guard let first = rest.first else { return nil }
            let start = rest.startIndex
            var end = rest.index(after: start)
            if isBase(first.unicodeScalars.first!) {
                var previous = first
                while end < rest.endIndex {
                    let next = rest[end]
                    let scalar = next.unicodeScalars.first!
                    if isBase(scalar) {
                        // A virama joins the next base. A killed final belongs
                        // to the preceding base, but kinzi starts the next stack.
                        let marks = next.unicodeScalars.dropFirst().drop(while: { $0.value == 0x1037 })
                        let final = marks.first?.value == 0x103A && marks.dropFirst().first?.value != 0x1039
                        guard final || previous.unicodeScalars.last?.value == 0x1039 else { break }
                    } else if !(0x102B...0x103E).contains(scalar.value) {
                        break
                    }
                    previous = next
                    end = rest.index(after: end)
                }
            }
            let unit = rest[start..<end]
            rest = rest[end...]
            return unit
        }
    }

    /// Return the same bounded count for preview and validation. Never slice a stack.
    static func writtenCount(_ text: String, limit: Int = TranslationBridge.draftLimit,
                             byteLimit: Int = TranslationBridge.draftByteLimit) -> Int? {
        guard text.utf8.count <= byteLimit else { return nil }
        var count = 0
        for unit in Units(text[...]) {
            // Even a single pathological combining sequence must fit one section.
            guard unit.utf8.count <= TranslationBridge.draftByteLimit else { return nil }
            count += 1
            if count > limit { return nil }
        }
        return count
    }

    static func oversized(_ text: String) -> Bool { writtenCount(text) == nil }

    // Scheduling estimates use the original workload threshold. A stack can
    // still take several tokens, even though it counts once toward the limit.
    static func needsSections(_ source: String) -> Bool {
        source.count > TranslationBridge.selectionLimit || source.contains(where: \.isNewline)
    }

    struct Part {
        let text: String
        var separator: String
        var prefix = ""

        // Only the draft controls line boundaries, even if a model adds its own.
        func rendered(_ translation: String) throws -> String {
            let content = translation.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.joined(separator: " ")
            guard !content.isEmpty else { throw Failure.invalidInput }
            return prefix + content + separator
        }
    }

    enum Failure: Error { case tooLong, invalidInput }

    // Keep all line separators outside inference, including CRLF, empty lines
    // and indentation. Empty lines do not use any of the 128 model passes.
    private static func lines(_ source: String) throws -> [Part] {
        var rest = source[...]
        let leading = rest.prefix(while: { $0.isWhitespace })
        rest = rest[leading.endIndex...]
        var lines = [Part]()
        while !rest.isEmpty {
            let line = rest.prefix(while: { !$0.isNewline })
            guard let last = line.lastIndex(where: { !$0.isWhitespace }) else { throw Failure.invalidInput }
            let end = line.index(after: last)
            let gap = rest[end...].prefix(while: { $0.isWhitespace })
            rest = rest[gap.endIndex...]
            let separator = gap.contains(where: \.isNewline) ? String(gap) : ""
            let prefix = lines.isEmpty ? String(leading) : ""
            lines.append(Part(text: String(line[..<end]), separator: separator, prefix: prefix))
        }
        guard !lines.isEmpty else { throw Failure.invalidInput }
        return lines
    }

    /// The optional second language pass must respect the same boundaries
    /// without applying Burmese input limits to the expanded English result.
    @MainActor
    static func translateLines(_ english: String, using translate: (String) async throws -> String) async throws -> String {
        var result = ""
        for line in try lines(english) {
            try Task.checkCancellation()
            let output = try await translate(line.text)
            try Task.checkCancellation()
            result += try line.rendered(output)
        }
        return result
    }

    static func parts(_ source: String, savedNote: Bool = false, fits: (String) -> Bool) throws -> [Part] {
        guard savedNote || !oversized(source) else { throw Failure.tooLong }
        guard !source.utf8.contains(0) else { throw Failure.invalidInput }
        let shortDraft = source.count <= TranslationBridge.selectionLimit
        var parts = [Part]()
        for line in try lines(source) {
            try Task.checkCancellation()
            guard savedNote || parts.count < 128 else { throw Failure.tooLong }
            if shortDraft && fits(line.text) {
                parts.append(line)
            } else {
                let start = parts.count
                try splitLine(line.text, into: &parts, savedNote: savedNote, fits: fits)
                parts[start].prefix = line.prefix
                parts[parts.count - 1].separator = line.separator
            }
        }
        return parts
    }

    // Retain the existing sentence and tokenizer boundaries for long drafts.
    private static func splitLine(_ line: String, into parts: inout [Part], savedNote: Bool, fits: (String) -> Bool) throws {
        var remaining = line[...]
        while !remaining.isEmpty {
            try Task.checkCancellation()
            guard savedNote || parts.count < 128 else { throw Failure.tooLong }
            var ends = [String.Index]()
            for unit in Units(remaining).prefix(180) {
                let end = unit.endIndex
                ends.append(end)
                if let last = unit.last, "။!?！？。".contains(last) { break }
                if unit == ".", end == remaining.endIndex || remaining[end].isWhitespace { break }
            }
            guard var end = ends.last else { throw Failure.invalidInput }
            // The tokenizer may reject even a short run. Halve only at a
            // recorded boundary, and never translate a fragment of one stack.
            var length = ends.count
            while !fits(String(remaining[..<end])) {
                length /= 2
                guard length > 0 else { throw Failure.invalidInput }
                end = ends[length - 1]
            }
            var candidate = remaining[..<end]
            if candidate.endIndex < remaining.endIndex,
               !remaining[candidate.endIndex].isWhitespace,
               let last = candidate.last, !"။!?！？。".contains(last),
               let space = candidate.suffix(candidate.count / 2).lastIndex(where: { $0.isWhitespace }) {
                let shorter = candidate[..<space]
                if !shorter.isEmpty && fits(String(shorter)) { candidate = shorter }
            }
            let text = String(candidate).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, fits(text) else { throw Failure.invalidInput }
            remaining = remaining[candidate.endIndex...]
            let gap = remaining.prefix(while: { $0.isWhitespace })
            remaining = remaining[gap.endIndex...]
            let separator = remaining.isEmpty ? "" : (gap.isEmpty ? " " : String(gap))
            parts.append(Part(text: text, separator: separator))
        }
    }
}

extension TranslationDraft {
    /// Prefer sentence/word boundaries. Never split a stacked Burmese spelling unit.
    static func sections(_ text: String, limit: Int, forSpeech: Bool = false) throws -> [String] {
        var result: [String] = []
        // Let the speech frontend distinguish soft wraps from paragraph breaks.
        for line in forSpeech ? [text[...]] : text.split(whereSeparator: \.isNewline) {
            var rest = line
            while !rest.isEmpty {
                var end = rest.startIndex
                var preferred: String.Index?
                var sentence: String.Index?
                var bytes = 0
                for (index, unit) in Units(rest).enumerated() {
                    bytes += unit.utf8.count
                    if index == limit || bytes > TranslationBridge.draftByteLimit { break }
                    end = unit.endIndex
                    if index >= limit / 2 || (forSpeech && bytes >= TranslationBridge.draftByteLimit / 2),
                       let last = unit.last {
                        if last.isWhitespace || "။၊.!?".contains(last) { preferred = end }
                        if forSpeech && ("။!?。！？".contains(last) ||
                            (last == "." && end < rest.endIndex && rest[end].isWhitespace)) {
                            sentence = end
                        }
                    }
                }
                guard end > rest.startIndex else { throw CocoaError(.fileReadTooLarge) }
                if end < rest.endIndex { end = sentence ?? preferred ?? end }
                let slice = rest[..<end]
                if forSpeech {
                    result.append(String(slice))
                } else {
                    let part = slice.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !part.isEmpty { result.append(part) }
                }
                rest = rest[end...]
            }
        }
        return result
    }
}
