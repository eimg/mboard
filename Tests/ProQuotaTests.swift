import XCTest
@testable import MBoardCore

final class ProQuotaTests: XCTestCase {
    @available(macOS 13, *)
    func testProSigningTime() {
        let clock = ProSigningClock()
        let start = ContinuousClock.now
        let server: Int64 = 1_798_681_162
        XCTAssertNil(clock.time(at: start))
        XCTAssertEqual(clock.observe("Thu, 31 Dec 2026 01:39:22 GMT", started: start, received: start), server)
        for invalid in [nil, "Fri, 31 Dec 2026 01:39:22 GMT", "Thu, 31 Dec 2026 01:39:22 PST"] {
            XCTAssertNil(clock.observe(invalid, started: start, received: start))
        }
        XCTAssertEqual(clock.time(at: start.advanced(by: .seconds(3_600))), server + 3_600)
        XCTAssertNil(clock.time(at: start.advanced(by: .seconds(21_600))))
        XCTAssertNil(clock.observe("Thu, 31 Dec 2026 01:39:22 GMT", started: start,
                                   received: start.advanced(by: .seconds(121))))
        let refresh = start.advanced(by: .seconds(21_600))
        XCTAssertEqual(clock.observe("Thu, 31 Dec 2026 01:39:23 GMT", started: refresh, received: refresh), server + 1)
        let older = refresh.advanced(by: .seconds(-1))
        XCTAssertNil(clock.observe("Thu, 31 Dec 2026 01:39:22 GMT", started: older, received: older))
        XCTAssertEqual(clock.time(at: refresh.advanced(by: .seconds(2))), server + 3)
        for delta: Int64 in [-3_600, -601, -600, 0, 600, 601, 3_600] {
            XCTAssertEqual(ProSigningClock.clockRejected(status: 401, stamp: server + delta, server: server),
                           abs(delta) > 600)
        }
        XCTAssertFalse(ProSigningClock.clockRejected(status: 401, stamp: server, server: nil))
        XCTAssertFalse(ProSigningClock.clockRejected(status: 503, stamp: server + 900, server: server))
    }

    func testWritingPreferencesStaySeparateAndDoNotTruncate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = WritingPreferences(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(store.read(.reply))
        XCTAssertEqual(WritingTool.count("ကျောင်း မြန်မာ။"), 5)
        XCTAssertEqual(WritingTool.count("သင်္ကြန်ပွဲတော်\nသင်္ကြန်ပွဲတော်"), 9)
        XCTAssertNil(WritingTool.count("က" + String(repeating: "ိ", count: 3000)))
        let value = String(repeating: "ကျောင်း", count: 299) + "👩🏽‍💻"
        XCTAssertEqual(WritingTool.count(value), 300)
        try store.save([.reply: value, .refine: "ကျွန်မ\nEnglish"])
        XCTAssertThrowsError(try store.save([.reply: "changed", .translate: value + "x"]))
        XCTAssertThrowsError(try store.save([.refine: "x\0y"]))
        XCTAssertEqual(store.read(.reply), value)
        XCTAssertEqual(store.read(.refine), "ကျွန်မ\nEnglish")
        XCTAssertNil(store.read(.translate))
        try store.save([.reply: value, .refine: " \n", .translate: "Conversational"])
        XCTAssertEqual(store.read(.translate), "Conversational")
        XCTAssertNil(store.read(.refine))
        XCTAssertEqual(WritingPreferences(root: root).read(.reply), value)
        try store.reset()
        XCTAssertNil(store.read(.reply))
    }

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
        func display(_ json: String, personal: Bool = true) throws -> ProQuota.Display {
            try JSONDecoder().decode(ProQuota.self, from: Data(json.utf8)).display(personal: personal)
        }
        let uncapped = try display(#"{"usage":1.5,"limit_remaining":null}"#)
        XCTAssertTrue(uncapped.unknown)
        XCTAssertNil(uncapped.fraction)
        XCTAssertFalse(uncapped.balance.contains("$"))
        let limited = try display(#"{"limit":10,"limit_remaining":4.237,"effective_budget":0,"limit_reset":"weekly"}"#)
        XCTAssertTrue(limited.balance.contains("$0.00"))
        XCTAssertTrue(limited.exhausted)
        XCTAssertFalse(limited.balance.contains("$4.24"))
        XCTAssertEqual(limited.fraction, 0)
        XCTAssertTrue(limited.reset.isEmpty)
        let key = try display(#"{"limit_remaining":4.237,"effective_budget":5,"limit_reset":"weekly","effectiveResetAt":86400}"#)
        XCTAssertTrue(key.balance.hasSuffix("$4.24"))
        XCTAssertTrue(key.reset.contains("အပတ်စဉ်"))
        let same = try display(#"{"limit_remaining":5,"effective_budget":5,"limit_reset":"weekly","effectiveResetAt":86400}"#)
        XCTAssertEqual(same.balance.filter { $0 == "$" }.count, 1)
        XCTAssertFalse(same.reset.isEmpty)
        XCTAssertEqual(same.reset, try display(#"{"effective_budget":5,"effectiveResetAt":86400}"#).reset)
        let small = try display(#"{"effective_budget":0.009}"#)
        XCTAssertTrue(small.balance.hasSuffix("< $0.01"))
        XCTAssertFalse(small.exhausted)
        XCTAssertNil(small.fraction)
        let cent = try display(#"{"limit_remaining":0.01,"effective_budget":5}"#)
        XCTAssertTrue(cent.balance.hasSuffix("$0.01"))
        XCTAssertFalse(cent.balance.contains("<"))
        let managed = try display(#"{"percent":75,"shared":true,"resetAt":86400}"#, personal: false)
        XCTAssertTrue(managed.balance.contains("75%"))
        XCTAssertEqual(managed.fraction, 0.75)
        XCTAssertFalse(managed.warning.isEmpty)
        XCTAssertFalse(managed.reset.isEmpty)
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
        XCTAssertNil(body.personal.reasoning)
        var saved = profile
        saved.providerPolicy = true
        for choice in [nil, false, true] as [Bool?] {
            saved.reasoning = choice
            let request = PersonalEnvelope(personal: saved, request: ["op": "style"])
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
            XCTAssertEqual((fields["personal"] as? [String: Any])?["reasoning"] as? Bool, choice)
        }
    }
}
