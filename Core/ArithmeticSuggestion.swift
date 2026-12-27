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
        // A keycap emoji can sort between ASCII digits, but Decimal would
        // stop at its combining marks and silently ignore the rest of the number.
        (character.isASCII && character.isNumber) || myanmarDigits.contains(character) || shanDigits.contains(character)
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

    // Decimal can silently drop low digits beyond its 38-digit precision.
    // Check the unscaled product and the aligned addends before relying on them.
    private static func product(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
        let limit = Decimal(sign: .plus, exponent: 38, significand: 1)
        guard lhs.significand * rhs.significand < limit else { return nil }
        return lhs * rhs
    }

    private static func sum(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
        if lhs == 0 { return rhs }
        if rhs == 0 { return lhs }
        let limit = Decimal(sign: .plus, exponent: 38 + min(lhs.exponent, rhs.exponent), significand: 1)
        guard lhs.magnitude < limit, rhs.magnitude < limit, (lhs + rhs).magnitude < limit else { return nil }
        return lhs + rhs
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
        // Keep each product as a fraction until the whole expression is
        // combined. Rounding 1/3 before multiplying by 3 leaves a false residue.
        var total: Decimal = 0, denominator: Decimal = 1
        var term = first.0, divisor: Decimal = 1
        var divided = false, sawOperator = false
        func addTerm() -> Bool {
            guard let left = product(total, divisor), let right = product(term, denominator),
                  let next = sum(left, right), let bottom = product(denominator, divisor) else { return false }
            total = next
            denominator = bottom
            return true
        }
        while true {
            skipSpace()
            guard index < text.endIndex else { return nil }
            let op = text[index]
            index = text.index(after: index)
            if op == "=" {
                guard index == text.endIndex, sawOperator, addTerm() else { return nil }
                break
            }
            guard isOperator(op), let (value, _) = parseOperand() else { return nil }
            sawOperator = true
            switch op {
            case "*", "×":
                guard let next = product(term, value) else { return nil }
                term = next
            case "/", "÷":
                guard value != 0, let next = product(divisor, value) else { return nil }
                divisor = next
                divided = true
            default:
                guard addTerm() else { return nil }
                term = op == "-" ? -value : value
                divisor = 1
            }
        }
        var result = total
        if divided && total != 0 {
            // Decimal division can truncate after 38 fractional places. Divide
            // at comparable magnitudes so a tiny answer still gets 12 digits.
            func places(_ value: Decimal) -> Int {
                NSDecimalNumber(decimal: value.significand).stringValue.count + value.exponent
            }
            let shift = places(total) - places(denominator)
            let scaled = Decimal(sign: total.sign, exponent: total.exponent - shift, significand: total.significand)
            var quotient = scaled / denominator // 0.1 <= magnitude < 10
            NSDecimalRound(&result, &quotient, quotient.magnitude < 1 ? 12 : 11, .bankers)
            result = Decimal(sign: result.sign, exponent: result.exponent + shift, significand: result.significand)
        }
        return (NSDecimalNumber(decimal: result).stringValue, first.1)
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
