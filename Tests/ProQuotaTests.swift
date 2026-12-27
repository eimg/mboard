import XCTest
@testable import MBoardCore

final class ProQuotaTests: XCTestCase {
    func testLeavingBYOKOnlyRechecksPreviouslyActiveInvitation() throws {
        let name = "ProSwitches." + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { suite.removePersistentDomain(forName: name) }
        let switches = ProSwitches(suite: suite)
        for active in [true, false] {
            switches.enabled = active
            switches.personal = true
            XCTAssertFalse(switches.enabled)
            switches.enabled = true
            XCTAssertFalse(suite.bool(forKey: "pro.enabled.v1"))
            let original = switches.session
            switches.personal = true // Replace the key while BYOK is enabled.
            switches.enabled = true
            XCTAssertNotEqual(switches.session, original)
            XCTAssertEqual(ProSwitches(suite: suite).resumeInvitation, active)
            switches.enabled = false
            XCTAssertFalse(switches.resumeInvitation)
            switches.personal = false
            XCTAssertFalse(switches.enabled)
        }
    }

    func testDamagedSwitchesCannotEnableProOrResumeInvitationBilling() throws {
        let name = "ProSwitches." + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { suite.removePersistentDomain(forName: name) }
        let switches = ProSwitches(suite: suite)
        for value in ["YES", "1", 1, 2] as [Any] {
            suite.set(value, forKey: "pro.enabled.v1")
            XCTAssertFalse(switches.enabled)
        }

        switches.enabled = true
        suite.set(["invalid"], forKey: "pro.personal")
        XCTAssertFalse(switches.enabled)
        XCTAssertFalse(switches.resumeInvitation)
        suite.set("on", forKey: "pro.personal")
        suite.set("yes", forKey: "pro.resumeInvitation")
        XCTAssertTrue(switches.enabled)
        XCTAssertFalse(switches.resumeInvitation)
    }

    func testLegacyAndRolloverSessionsCanStillBeActivated() throws {
        let name = "ProSwitches." + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { suite.removePersistentDomain(forName: name) }
        let switches = ProSwitches(suite: suite)
        suite.set(true, forKey: "pro.enabled.v1")
        XCTAssertTrue(switches.enabled)
        XCTAssertEqual(switches.session, 0)
        for previous in [Int.max, Int.min] {
            suite.set(previous, forKey: "pro.session")
            switches.enabled = true
            XCTAssertTrue(switches.enabled)
            XCTAssertNotEqual(switches.session, previous)
        }
    }

    func testDamagedSessionCannotKeepAnEarlierRequestAuthorized() throws {
        let name = "ProSwitches." + UUID().uuidString
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { suite.removePersistentDomain(forName: name) }
        let switches = ProSwitches(suite: suite)
        for personal in [false, true] {
            switches.personal = personal
            for invalid in ["1", true, 1.0, 1.25, ["invalid"]] as [Any] {
                suite.set(0, forKey: "pro.session")
                switches.enabled = true
                let pending = switches.session
                // Defaults can skip replacing integer 1 with double 1.0 as equal.
                suite.removeObject(forKey: "pro.session")
                suite.set(invalid, forKey: "pro.session")
                XCTAssertFalse(switches.enabled)
                XCTAssertNotEqual(switches.session, pending)
                // Editing a saved profile invalidates old work without authorizing uploads.
                switches.invalidateSession()
                XCTAssertFalse(switches.enabled)
                switches.enabled = true
                XCTAssertTrue(switches.enabled)
                XCTAssertNotEqual(switches.session, pending)
            }
        }
    }

    func testBudgetScopeAndMissingLimit() throws {
        func summary(_ json: String, personal: Bool = true) throws -> String {
            try JSONDecoder().decode(ProQuota.self, from: Data(json.utf8)).summary(personal: personal)
        }
        let uncapped = try summary(#"{"usage":1.5,"limit_remaining":null}"#)
        XCTAssertTrue(uncapped.hasSuffix("$1.50"))
        XCTAssertFalse(uncapped.contains("$0.00"))
        let limited = try summary(#"{"limit_remaining":4.237,"effective_budget":0,"limit_reset":"weekly"}"#)
        XCTAssertTrue(limited.contains("$4.24"))
        XCTAssertTrue(limited.contains("$0.00"))
        XCTAssertTrue(limited.contains("weekly"))
        let small = try summary(#"{"limit_remaining":0.009}"#)
        XCTAssertTrue(small.hasSuffix("< $0.01"))
        let cent = try summary(#"{"limit_remaining":0.01}"#)
        XCTAssertTrue(cent.hasSuffix("$0.01"))
        XCTAssertFalse(cent.contains("<"))
        let managed = try summary(#"{"percent":75,"shared":true,"resetAt":86400}"#, personal: false)
        XCTAssertTrue(managed.contains("75%"))
        XCTAssertNotEqual(managed, try summary(#"{"percent":75,"shared":false,"resetAt":86400}"#, personal: false))
    }

    func testPersonalEnvelopeCannotDecodeAsManagedOperation() throws {
        let test = BYOKTest(provider: BYOKTest.providers[0], key: "synthetic")
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(test)) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["op", "provider", "key", "providerPolicy"])
        XCTAssertEqual(fields["providerPolicy"] as? Bool, true)
        XCTAssertEqual(fields["op"] as? String, "testKey")
        XCTAssertEqual(fields["provider"] as? String, test.provider)
        XCTAssertEqual(fields["key"] as? String, test.key)
        let legacy = Data(#"{"provider":"OpenRouter","key":"synthetic","voice":"audio","writing":"text"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(ProProfile.self, from: legacy).providerPolicy)
        let profile = ProProfile(provider: "OpenRouter", key: "synthetic", voice: "audio", writing: "text")
        let body = PersonalEnvelope(personal: profile, request: ["op": "dictate"])
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any]
        XCTAssertEqual(json?["op"] as? String, "personal")
        XCTAssertEqual((json?["request"] as? [String: String])?["op"], "dictate")
        XCTAssertNil(json?["key"])
    }
}
