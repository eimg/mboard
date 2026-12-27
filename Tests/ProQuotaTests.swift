import XCTest
@testable import MBoardCore

final class ProQuotaTests: XCTestCase {
    func testBudgetScopeAndMissingLimit() throws {
        func summary(_ json: String, personal: Bool = true) throws -> String {
            try JSONDecoder().decode(ProQuota.self, from: Data(json.utf8)).summary(personal: personal)
        }
        let uncapped = try summary(#"{"usage":1.5,"limit_remaining":null}"#)
        XCTAssertTrue(uncapped.contains("$1.5000"))
        XCTAssertFalse(uncapped.contains("$0.0000"))
        let limited = try summary(#"{"limit_remaining":4,"effective_budget":0,"limit_reset":"weekly"}"#)
        XCTAssertTrue(limited.contains("$4.0000"))
        XCTAssertTrue(limited.contains("$0.0000"))
        XCTAssertTrue(limited.contains("weekly"))
        let managed = try summary(#"{"percent":75,"shared":true,"resetAt":86400}"#, personal: false)
        XCTAssertTrue(managed.contains("75%"))
        XCTAssertNotEqual(managed, try summary(#"{"percent":75,"shared":false,"resetAt":86400}"#, personal: false))
    }

    func testPersonalEnvelopeCannotDecodeAsManagedOperation() throws {
        let profile = ProProfile(provider: "OpenRouter", key: "synthetic", voice: "audio", writing: "text")
        let body = PersonalEnvelope(personal: profile, request: ["op": "dictate"])
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any]
        XCTAssertEqual(json?["op"] as? String, "personal")
        XCTAssertEqual((json?["request"] as? [String: String])?["op"], "dictate")
        XCTAssertNil(json?["key"])
    }
}
