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
            ("၁၂+၇=", "၁၉"), ("၇-၁၂=", "-၅"), ("၁၂×၇=", "၈၄"), ("၁၂÷၃=", "၄"),
            ("၀.၁ + 0.2 =", "၀.၃"), ("1+၂=", "3"), ("-၂ * -၃=", "၆"),
            ("10/4=", "2.5"), ("1/3=", "0.333333333333"), ("၀/၇=", "၀"),
            ("၁၂\u{00A0}+\u{202F}၇ =", "၁၉"),
            ("999999999999*999999999999=", "999999999998000000000001"),
            ("0.00000000001/100000000000=", "0.0000000000000000000001")
        ] {
            let calculation = ArithmeticSuggestion(at: caret("Lunch is " + input, after: ", today"))
            XCTAssertEqual(calculation?.completions.map(\.title), [input + answer, answer], input)
        }
    }

    func testRequiresACompleteStandaloneCalculationAtTheCaret() {
        for input in ["12+7", "7=", "1+=", "1/၀=", "1+2*3=", "1 + 2 * 3=", "1 +2*3=", "1^2+3=",
                      "1 +\u{00A0}2 * 3=", "1\u{202F}+2*3=", "1 − 2+3=",
                      "12\u{202F}345+2=", "၁ ၀၀၀.၅+၂=",
                      "abc12+7=", "1.2.3+4=", "1,000+2=", "12+7= ", "၁၂+၇==",
                      String(repeating: "1", count: 75) + "+2=", "1234567890123+2="] {
            XCTAssertNil(ArithmeticSuggestion(at: caret(input)), input)
        }
        XCTAssertNil(ArithmeticSuggestion(at: caret("12+7=", after: "8")))
        XCTAssertNil(ArithmeticSuggestion(at: caret("12+7=", selection: "text")))
        XCTAssertNil(ArithmeticSuggestion(at: HostContext(document: nil, before: "12+7=", after: nil, selection: nil)))
        XCTAssertEqual(ArithmeticSuggestion(at: caret("Lunch (“၁၂+၇=", after: "”)"))?.answer, "၁၉")
        XCTAssertEqual(ArithmeticSuggestion(at: caret("12+7= ၆/၂="))?.answer, "၃")
        XCTAssertEqual(ArithmeticSuggestion(at: caret("1 +\n2*3="))?.answer, "6")
    }

    func testNarrowPreviewsKeepPrecisionAndMagnitudeClear() throws {
        for (input, preview) in [("1/3=", "≈0.33333"), ("၁/၃=", "≈၀.၃၃၃၃၃"),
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
