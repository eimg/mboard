import Foundation

/// A decimal expression ending at the caret in ordinary text.
struct ArithmeticSuggestion {
    let expression: String
    let answer: String

    private static let myanmarDigits = Array("၀၁၂၃၄၅၆၇၈၉")
    private static let shanDigits = Array("႐႑႒႓႔႕႖႗႘႙")
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let boundaries = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "([{\"“‘\"'"))

    private static func decimal(_ text: Substring) -> Decimal? {
        let ascii = text.map { $0.wholeNumberValue.map(String.init) ?? String($0) }.joined()
        return Decimal(string: ascii, locale: locale)
    }

    private static func localized(_ text: String, like firstDigit: Character?) -> String {
        guard let firstDigit,
              let digits = [myanmarDigits, shanDigits].first(where: { $0.contains(firstDigit) }) else { return text }
        return String(text.map { $0.wholeNumberValue.map { digits[$0] } ?? $0 })
    }

    private static func isDigit(_ character: Character) -> Bool {
        ("0"..."9").contains(character) || myanmarDigits.contains(character) || shanDigits.contains(character)
    }

    private static func isHorizontalSpace(_ character: Character) -> Bool {
        character.isWhitespace && !character.isNewline
    }

    private static func isOperator(_ character: Character) -> Bool {
        "+-*/×÷".contains(character)
    }

    private static func expressionStart(in text: String) -> String.Index? {
        guard text.last == "=" else { return nil }
        var index = text.index(before: text.endIndex)
        func skipSpaceBack() {
            while index > text.startIndex {
                let previous = text.index(before: index)
                guard isHorizontalSpace(text[previous]) else { break }
                index = previous
            }
        }
        func parseNumberBack() -> Bool {
            var digits = 0
            var sawDot = false
            while index > text.startIndex {
                let previous = text.index(before: index)
                let character = text[previous]
                if isDigit(character) {
                    digits += 1
                    index = previous
                } else if character == ".", !sawDot, digits > 0 {
                    sawDot = true
                    index = previous
                } else {
                    break
                }
            }
            guard digits > 0 else { return false }
            if index > text.startIndex {
                let previous = text.index(before: index)
                if text[previous] == "+" || text[previous] == "-" {
                    if previous == text.startIndex {
                        index = previous
                    } else {
                        let beforeSign = text[text.index(before: previous)]
                        if isOperator(beforeSign) || beforeSign.isNewline
                            || (isBoundary(beforeSign) && !isHorizontalSpace(beforeSign)) {
                            index = previous
                        } else if isHorizontalSpace(beforeSign) {
                            var look = text.index(before: previous)
                            while look > text.startIndex, isHorizontalSpace(text[text.index(before: look)]) {
                                look = text.index(before: look)
                            }
                            if look == text.startIndex || !isDigit(text[text.index(before: look)]) {
                                index = previous
                            }
                        }
                    }
                }
            }
            return true
        }
        skipSpaceBack()
        guard parseNumberBack() else { return nil }
        var sawOperator = false
        while true {
            let afterNumber = index
            skipSpaceBack()
            guard index > text.startIndex, isOperator(text[text.index(before: index)]) else {
                index = afterNumber
                break
            }
            index = text.index(before: index)
            sawOperator = true
            skipSpaceBack()
            guard parseNumberBack() else { return nil }
        }
        return sawOperator ? index : nil
    }

    private static func isBoundary(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { boundaries.contains($0) }
    }

    private static func format(_ value: Decimal, divided: Bool) -> String? {
        guard divided else { return NSDecimalNumber(decimal: value).stringValue }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.usesSignificantDigits = true
        formatter.maximumSignificantDigits = 12
        return formatter.string(from: NSDecimalNumber(decimal: value))
    }

    private static func evaluate(_ text: Substring) -> (answer: String, firstDigit: Character)? {
        var index = text.startIndex
        func skipSpace() {
            while index < text.endIndex, isHorizontalSpace(text[index]) {
                index = text.index(after: index)
            }
        }
        func parseOperand() -> (Decimal, Character)? {
            skipSpace()
            let start = index
            if index < text.endIndex, text[index] == "+" || text[index] == "-" {
                index = text.index(after: index)
            }
            var digits = 0
            var sawDot = false
            var sawDigitAfterDot = false
            var firstDigit: Character?
            while index < text.endIndex {
                let character = text[index]
                if isDigit(character) {
                    digits += 1
                    if firstDigit == nil { firstDigit = character }
                    if sawDot { sawDigitAfterDot = true }
                    index = text.index(after: index)
                } else if character == ".", !sawDot, digits > 0 {
                    sawDot = true
                    index = text.index(after: index)
                } else {
                    break
                }
            }
            guard digits > 0, digits <= 12, !sawDot || sawDigitAfterDot,
                  let firstDigit, let value = decimal(text[start..<index]) else { return nil }
            return (value, firstDigit)
        }

        guard let first = parseOperand() else { return nil }
        var values = [first.0]
        var operators: [Character] = []
        while true {
            skipSpace()
            guard index < text.endIndex else { return nil }
            if text[index] == "=" {
                index = text.index(after: index)
                skipSpace()
                guard index == text.endIndex, !operators.isEmpty else { return nil }
                break
            }
            let op = text[index]
            guard isOperator(op) else { return nil }
            index = text.index(after: index)
            guard let operand = parseOperand() else { return nil }
            operators.append(op)
            values.append(operand.0)
        }

        var reduced: [Decimal] = [values[0]]
        var pending: [Character] = []
        var divided = false
        for (op, value) in zip(operators, values.dropFirst()) {
            switch op {
            case "*", "×":
                reduced[reduced.count - 1] *= value
            case "/", "÷":
                guard value != 0 else { return nil }
                reduced[reduced.count - 1] /= value
                divided = true
            default:
                pending.append(op)
                reduced.append(value)
            }
        }
        var result = reduced[0]
        for (op, value) in zip(pending, reduced.dropFirst()) {
            result = op == "+" ? result + value : result - value
        }
        guard let formatted = format(result, divided: divided) else { return nil }
        return (formatted, first.1)
    }

    init?(at context: HostContext) {
        guard context.document != nil, context.selection?.isEmpty != false,
              let before = context.before, before.last == "=",
              context.after?.first.map({ $0.isWhitespace || ".,!?;:)]}”’\"'၊။".contains($0) }) ?? true
        else { return nil }

        // Keep matching bounded and reject a match starting at an artificial edge.
        let window = before.suffix(65)
        let text = String(window)
        guard let start = Self.expressionStart(in: text) else { return nil }
        let expression = text[start...]
        guard expression.count <= 64, expression.last == "=",
              start != text.startIndex || window.startIndex == before.startIndex else { return nil }
        if start > text.startIndex, !Self.isBoundary(text[text.index(before: start)]) { return nil }
        // Keep a trailing fragment from standing in for a longer calculation,
        // and avoid treating the last group of a spaced number as an operand.
        var prefix = start
        var sawSpace = false
        while prefix > text.startIndex {
            let previous = text.index(before: prefix)
            if text[previous].isNewline { break }
            if !Self.isHorizontalSpace(text[previous]) {
                if "+-−*/×÷^%".contains(text[previous]) { return nil }
                if sawSpace, Self.isDigit(text[previous]) {
                    let unsigned = expression.first == "+" || expression.first == "-" ? expression.dropFirst() : expression
                    let group = unsigned.prefix(while: Self.isDigit)
                    if expression.first == "+" || expression.first == "-"
                        || (text[text.index(before: start)] != "\t" && group.count == 3) { return nil }
                }
                break
            }
            sawSpace = true
            prefix = previous
        }
        guard let evaluated = Self.evaluate(expression) else { return nil }
        self.expression = String(expression)
        answer = Self.localized(evaluated.answer, like: evaluated.firstDigit)
    }

    var completions: [Completion] {
        [Completion(title: expression + answer, suffix: answer, action: .equation),
         Completion(title: answer, suffix: "", action: .arithmeticResult(TextReplacementMatch(input: expression, replacement: answer)))]
    }

    /// Display only. Acceptance and VoiceOver use the full completion title.
    static func preview(for choice: Completion, fits: (String) -> Bool) -> String {
        let answer = choice.action == .equation ? choice.suffix : choice.title
        let longFraction = answer.split(separator: ".").dropFirst().first.map { $0.count > 8 } ?? false
        if !longFraction, fits(choice.title) { return choice.title }
        switch choice.action {
        case .equation:
            return String(choice.title.dropLast(choice.suffix.count)) + "…"
        case .arithmeticResult:
            guard let value = decimal(choice.title[...]) else { return choice.title }
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = value.magnitude < 0.001 || value.magnitude >= 1_000_000 ? .scientific : .decimal
            if formatter.numberStyle == .scientific { formatter.positiveFormat = "0.########E0" }
            formatter.exponentSymbol = "e"
            formatter.usesGroupingSeparator = false
            formatter.usesSignificantDigits = true
            let firstDigit = choice.title.first(where: \.isNumber)
            let number = NSDecimalNumber(decimal: value)
            for precision in (1...(longFraction ? 6 : 8)).reversed() {
                formatter.maximumSignificantDigits = precision
                guard let formatted = formatter.string(from: number) else { continue }
                let exact = Decimal(string: formatted, locale: locale) == value
                let amount = localized(formatted, like: firstDigit)
                let title = exact ? amount : "≈" + amount
                if fits(title) { return title }
            }
            return "…"
        default: return choice.title
        }
    }
}
