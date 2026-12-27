import Foundation
import XCTest
@testable import MBoardCore

final class ArithmeticSuggestionTests: XCTestCase {
    private func caret(_ before: String, after: String = "", selection: String? = nil) -> HostContext {
        HostContext(document: UUID(), before: before, after: after, selection: selection)
    }

    func testResultsKeepTheTypedEquationAndUseItsFirstDigitScript() {
        for (input, answer) in [
            ("12+7=", "19"), ("12-7=", "5"), ("12*7=", "84"), ("12/3=", "4"),
            ("႑႒+7=", "႑႙"), ("၃×႔=", "၁၂"), ("1-႓=", "-2"),
            ("၁၂+၇=", "၁၉"), ("၇-၁၂=", "-၅"), ("၁၂×၇=", "၈၄"), ("၁၂÷၃=", "၄"),
            ("၀.၁ + 0.2 =", "၀.၃"), ("1+၂=", "3"), ("-၂ * -၃=", "၆"),
            ("10/4=", "2.5"), ("1/3=", "0.333333333333"), ("၀/၇=", "၀"),
            ("၁၂\u{00A0}+\u{202F}၇ =", "၁၉"),
            ("999999999999*999999999999=", "999999999998000000000001"),
            ("0.00000000001/100000000000=", "0.0000000000000000000001"),
            ("1+2+3=", "6"), ("1+2*3=", "7"), ("1 + 2 * 3=", "7"), ("1 +2*3=", "7"),
            ("1 +\u{00A0}2 * 3=", "7"), ("1\u{202F}+2*3=", "7"),
            ("2*3+4=", "10"), ("10-2-3=", "5"), ("8/2*2=", "8"), ("2+3*4-1=", "13"),
            ("1/2+1/2=", "1"), ("၁၂+၇+၃=", "၂၂"), ("၁ + ၂ × ၃=", "၇"),
            ("1/3*3-1=", "0"), ("၁÷၃+၂÷၃-၁=", "၀"), ("1/3-1/6-1/6=", "0"),
            ("1/3*3-0.99999999999=", "0.00000000001"),
            ("200000000005/2=", "100000000002"), ("-200000000007/2=", "-100000000004"),
            ("1/-3-1/3=", "-0.666666666667"),
            ("2*-3=", "-6"), ("1+1/2=", "1.5"), ("2/3+1/3=", "1"), ("10-2*3=", "4")
        ] {
            let calculation = ArithmeticSuggestion(at: caret("Lunch is " + input, after: ", today"))
            XCTAssertEqual(calculation?.completions.map(\.title), [input + answer, answer], input)
        }
    }

    func testDivisionRoundsBySignificantDigitsEvenWithLargeDenominators() {
        // The answer needs precision beyond the first 38 fractional places.
        for (expression, answer) in [
            ("1/123456789123/123456789123/123456789123=", "0." + String(repeating: "0", count: 33) + "53144101292"),
            ("3/-999999999999/999999999999/999999999999/99=", "-0." + String(repeating: "0", count: 37) + "303030303031"),
            ("1/99999999999/99999999999/99999999999=", "0." + String(repeating: "0", count: 32) + "100000000003")
        ] {
            XCTAssertEqual(ArithmeticSuggestion(at: caret(expression))?.answer, answer, expression)
        }
    }

    func testRequiresACompleteStandaloneCalculationAtTheCaret() {
        for input in ["12+7", "7=", "1+=", "1/၀=", "1+2/0=", "1^2+3=", "1 − 2+3=",
                      "12\u{202F}345+2=", "၁ ၀၀၀.၅+၂=", "(1+2)*3=",
                      "abc12+7=", "1.2.3+4=", "1,000+2=", "12+7= ", "၁၂+၇==", "1️⃣2+7=",
                      String(repeating: "1", count: 75) + "+2=", "1234567890123+2=",
                      "999999999999*999999999999*999999999999*999999999999="] {
            XCTAssertNil(ArithmeticSuggestion(at: caret(input)), input)
        }
        XCTAssertNil(ArithmeticSuggestion(at: caret("12+7=", after: "8")))
        XCTAssertNil(ArithmeticSuggestion(at: caret("12+7=", selection: "text")))
        XCTAssertNil(ArithmeticSuggestion(at: HostContext(document: nil, before: "12+7=", after: nil, selection: nil)))
        XCTAssertEqual(ArithmeticSuggestion(at: caret("Lunch (“၁၂+၇=", after: "”)"))?.answer, "၁၉")
        XCTAssertEqual(ArithmeticSuggestion(at: caret("12+7= ၆/၂="))?.answer, "၃")
        XCTAssertEqual(ArithmeticSuggestion(at: caret("12+7=19 1+2+3="))?.answer, "6")
        XCTAssertEqual(ArithmeticSuggestion(at: caret("1 +\n2*3="))?.answer, "6")
    }

    func testNarrowPreviewsKeepPrecisionAndMagnitudeClear() throws {
        for (input, preview) in [("1/3=", "≈0.33333"), ("႑/႓=", "≈႐.႓႓႓႓႓"), ("၁/၃=", "≈၀.၃၃၃၃၃"),
                                 ("-၁/၃=", "≈-၀.၃၃၃၃"), ("၀.၀၀၀၀၀၀၀၀၀၀၁/100000000000=", "၁e-၂၂"),
                                 ("100000000000*100000000000=", "1e22")] {
            let choices = try XCTUnwrap(ArithmeticSuggestion(at: caret(input))).completions
            XCTAssertEqual(ArithmeticSuggestion.preview(for: choices[1]) { $0.count <= 8 }, preview)
            XCTAssertEqual(ArithmeticSuggestion.preview(for: choices[0]) { $0.count <= 8 }, input + "…")
        }
        let recurring = try XCTUnwrap(ArithmeticSuggestion(at: caret("1/3="))).completions
        XCTAssertEqual(ArithmeticSuggestion.preview(for: recurring[1]) { _ in true }, "≈0.333333")
        XCTAssertEqual(recurring[1].title, "0.333333333333")
        let exact = try XCTUnwrap(ArithmeticSuggestion(at: caret("၁၀/၄="))).completions
        for choice in exact { XCTAssertEqual(ArithmeticSuggestion.preview(for: choice) { _ in true }, choice.title) }
    }
}
