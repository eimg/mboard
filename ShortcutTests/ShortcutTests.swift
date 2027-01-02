import AVFoundation
import Combine
import DeviceCheck
import SQLite3
import SwiftUI
import UIKit
import WebKit
import XCTest
import notify
@testable import MBoard

private extension SpeechCapture {
    /// Feed mono fixtures through the same PCM buffer entry point as the microphone taps.
    func append(_ samples: UnsafePointer<Float>, count: Int) -> Bool {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].update(from: samples, count: count)
        return append(buffer)
    }
}

#if targetEnvironment(simulator)
final class ProEnrollmentTests: XCTestCase {
    private final class Apple: ProAttesting {
        let isSupported = true
        var keys = 0
        var hashes = [Data]()
        var failure: DCError.Code? = .serverUnavailable

        func generateKey() async throws -> String {
            keys += 1
            return "test-\(keys)"
        }

        func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
            XCTAssertEqual(keyId, "test-\(keys)")
            hashes.append(clientDataHash)
            if let failure { throw DCError(failure) }
            return Data([1])
        }
    }

    func testCompatibleCatalogAndKeyboardVerification() async throws {
        let domain = "test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        for unsafe in ["http://host/v1", "https://user@host", "https://host/?key=x", "https://host/../a",
                       "https://host/#frag", "https://host:65536"] { XCTAssertNil(CompatibleAPI.endpoint(unsafe)) }
        let profile = ProProfile(provider: CompatibleAPI.name, key: "fixture-secret", voice: "private-stt",
                                 writing: "chat", providerPolicy: true, baseURL: "https://example.invalid/gateway/v1")
        var calls = [URLRequest]()
        var code = 200
        var response = #"{"data":[{"id":"chat"},{"id":"private-stt"},{"id":"fixture-secret"},{"id":"chat"}]}"#
        let api = CompatibleAPI(profile, store: prefs) { request in
            calls.append(request)
            XCTAssertEqual(request.url?.host, "example.invalid")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-MBoard-Key"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-secret")
            return (code, Data(response.utf8))
        }
        let catalog = try await api.catalog()
        XCTAssertEqual(catalog.catalog?.voices, ["private-stt", CompatibleAPI.offline, "chat"])
        XCTAssertEqual(catalog.catalog?.writings, ["chat", "private-stt"])
        XCTAssertEqual(calls.first?.httpMethod, "GET")
        XCTAssertEqual(api.check(true), .untested)
        let status = try await api.status(current: {})
        XCTAssertEqual(status.configured, true)
        XCTAssertEqual(status.asr, profile.voice)
        response = #"{"data":[{"id":"chat"},{"id":"alias","supported_endpoints":["/audio/transcriptions"]}]}"#
        let aliased = try await api.catalog()
        XCTAssertEqual(aliased.catalog?.voices.first, "alias")
        response = #"{"data":[{"id":"chat"}]}"#
        let textOnly = try await api.catalog()
        XCTAssertEqual(textOnly.catalog?.voices.first, CompatibleAPI.offline)
        let speech = ProRequest(op: "dictate", audio: Data(repeating: 0, count: 1_920_000))
        response = #"{"text":"မင်္ဂလာပါ"}"#
        let first = try await api.perform(speech)
        XCTAssertEqual(first.text, "မင်္ဂလာပါ")
        let audio = try XCTUnwrap(calls.last?.httpBody)
        XCTAssertLessThan(audio.count, 1_921_024)
        XCTAssertNotNil(audio.range(of: Data("WAVEfmt ".utf8)))
        XCTAssertNil(audio.range(of: Data(profile.key.utf8)))
        XCTAssertEqual(api.check(true), .verified)
        XCTAssertEqual(api.check(false), .untested)
        let edit = ProRequest(op: "style", draft: "Hello", style: "Natural", preference: "Keep it short")
        response = #"{"choices":[{"finish_reason":"stop","message":{"content":"Hi"}}]}"#
        _ = try await api.perform(edit, test: true)
        XCTAssertEqual(api.check(false), .verified)
        func messages() throws -> [[String: String]] {
            let body = try XCTUnwrap(calls.last?.httpBody)
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            return try XCTUnwrap(request["messages"] as? [[String: String]])
        }
        func user() throws -> [String: String] {
            let content = try XCTUnwrap(messages().last?["content"])
            return try JSONDecoder().decode([String: String].self, from: Data(content.utf8))
        }
        XCTAssertEqual(try messages().count, 2)
        XCTAssertTrue(try messages()[0]["content"]!.contains("JSON preference"))
        XCTAssertEqual(try user(), ["draft": "Hello", "preference": "Keep it short"])
        let mixed = "Hello က\n\"draft\""
        _ = try await api.perform(ProRequest(op: "style", draft: mixed, style: "Natural"))
        XCTAssertTrue(try messages().contains { $0["role"] == "assistant" })
        XCTAssertFalse(try messages()[0]["content"]!.contains("JSON preference"))
        XCTAssertEqual(try user(), ["draft": mixed])
        _ = try await api.perform(ProRequest(op: "style", draft: mixed, style: "English"))
        XCTAssertTrue(try messages()[0]["content"]!.contains("idiomatic English"))
        response = #"{"choices":[{"finish_reason":"stop","message":{"content":"[\"a\",\"b\",\"c\"]"}}]}"#
        let replies = try await api.perform(ProRequest(op: "style", draft: mixed, style: "Quick Reply: Partner",
                                                       preference: "  short  "))
        XCTAssertEqual(replies.replies, ["a", "b", "c"])
        XCTAssertTrue(try messages()[0]["content"]!.contains("romantic partner"))
        XCTAssertEqual(try user(), ["incoming": mixed, "preference": "short"])
        let prior = calls.count
        do { _ = try await api.perform(ProRequest(op: "style", draft: mixed, style: "../index")); XCTFail() }
        catch ProConnection.Failure.textRequest {}
        XCTAssertEqual(calls.count, prior)
        for error in [401, 403, 429, 503, 400] {
            code = error
            do { _ = try await api.perform(speech); XCTFail() } catch {}
            XCTAssertEqual(api.check(true), .verified)
        }
        response = #"{"error":{"code":"unsupported_model"}}"#
        do { _ = try await api.perform(speech); XCTFail() } catch is CompatibleAPI.VoiceUnavailable {}
        XCTAssertEqual(api.check(true), .incompatible)
        XCTAssertEqual(api.check(false), .verified)
        let count = calls.count
        let local = try await api.perform(speech, localVoice: { _ in "local" })
        XCTAssertEqual(local.text, "local")
        XCTAssertEqual(calls.count, count)
        code = 200
        response = #"{"choices":[{"finish_reason":"stop","message":{"content":"Hi"}}]}"#
        for draft in ["", mixed] {
            _ = try await api.perform(ProRequest(op: "intent", audio: speech.audio, draft: draft),
                                      localVoice: { _ in "make it friendly" })
            let fields = try user()
            XCTAssertEqual(fields["instruction"], "make it friendly")
            XCTAssertEqual(fields["draft"], draft.isEmpty ? nil : draft)
            XCTAssertNil(fields["preference"])
            let example = try JSONDecoder().decode([String: String].self, from: Data(messages()[1]["content"]!.utf8))
            XCTAssertEqual(example["draft"] == nil, draft.isEmpty)
        }
        XCTAssertEqual(calls.count, count + 2)
        var other = profile
        other.baseURL = "https://elsewhere.invalid"
        XCTAssertEqual(CompatibleAPI(other, store: prefs).check(true), .untested)
        code = 200
        response = #"{"text":"Hello"}"#
        _ = try await api.perform(speech, test: true)
        XCTAssertEqual(api.check(true), .verified)
        response = #"{"text":"fixture-secret"}"#
        do { _ = try await api.perform(speech); XCTFail() } catch ProConnection.Failure.voiceOutput {}
    }

    func testManualModelsAndDirectResponses() async throws {
        let domain = "test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        func makeProfile(_ voice: String, _ writing: String) -> ProProfile {
            ProProfile(provider: CompatibleAPI.name, key: "fixture-secret", voice: voice,
                       writing: writing, providerPolicy: true, baseURL: "https://example.invalid/v1",
                       manualModels: true)
        }
        let profile = makeProfile("asr", "chat")
        var speech = "  ", output = "", status = 200, writes = 0
        let api = CompatibleAPI(profile, store: prefs) { request in
            XCTAssertEqual(request.httpMethod, "POST")
            if status == 429 { return (status, Data(output.utf8)) }
            if request.url?.lastPathComponent == "transcriptions" {
                return (200, try JSONSerialization.data(withJSONObject: ["text": speech]))
            }
            writes += 1
            return (200, try JSONSerialization.data(withJSONObject: [
                "choices": [["finish_reason": "stop", "message": ["content": output]]]
            ]))
        }
        let request = ProRequest(op: "intent", audio: Data(count: 6400), draft: "Send me the report.")
        let silence = try await api.perform(request)
        XCTAssertEqual(silence.raw, "")
        XCTAssertNil(silence.text)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(api.check(true), .untested)
        speech = "[EMPTY]"
        do { _ = try await api.perform(request); XCTFail() } catch ProConnection.Failure.voiceOutput {}
        XCTAssertEqual(writes, 0)
        for (raw, echo) in [("Make it friendly", "MAKE it friendly!"),
                            ("မနက်ဖြန် လာမယ်လို့ ပြောပေး", "မနက်ဖြန်လာမယ်လို့ ပြောပေးပါ။"),
                            ("Shorter", "Shorter"), ("Rewrite this", "[EMPTY]"), ("Rewrite this", "...")] {
            speech = raw
            output = echo
            do { _ = try await api.perform(request); XCTFail() } catch ProConnection.Failure.textOutput {}
        }
        XCTAssertEqual(writes, 5)
        XCTAssertEqual(api.check(false), .untested)
        do { _ = try await api.status(current: {}); XCTFail() } catch ProConnection.Failure.modelUnavailable {}
        output = "Could you send me the report?"
        _ = try await api.perform(request)
        let saved = try await api.status(current: {})
        XCTAssertEqual(saved.configured, true)
        XCTAssertTrue(CompatibleAPI(makeProfile(CompatibleAPI.offline, "chat"), store: prefs).verifiedModels)
        XCTAssertFalse(CompatibleAPI(makeProfile(CompatibleAPI.offline, "different"), store: prefs).verifiedModels)
        status = 429
        for field in ["code", "type"] {
            output = #"{"error":{"\#(field)":"insufficient_quota"}}"#
            do { _ = try await api.perform(request); XCTFail() } catch ProConnection.Failure.providerQuota {}
        }
        output = "{}"
        do { _ = try await api.perform(request); XCTFail() } catch ProConnection.Failure.providerBusy {}
        XCTAssertTrue(api.verifiedModels)
    }

    func testAppAttestRetry() async throws {
        let attempt = ProEnrollment()
        let apple = Apple()
        var time = ContinuousClock.now
        var challenges = 0
        var uploads = 0
        func register(_ request: ProConnection.Registration) async throws -> ProReply {
            if request.op == "publicChallenge" {
                challenges += 1
                return ProReply(challenge: String(repeating: String(challenges), count: 64), attest: true)
            }
            XCTAssertEqual(request.op, "publicActivate")
            XCTAssertEqual(request.challenge, String(repeating: String(challenges), count: 64))
            XCTAssertEqual(request.keyID, "test-\(challenges)")
            XCTAssertEqual(request.proof, Data([1]))
            uploads += 1
            return ProReply(configured: true)
        }
        func activate() async throws {
            _ = try await attempt.activate(.automatic, service: apple, register: register, now: { time })
        }
        for _ in 0..<2 {
            do { try await activate(); XCTFail("Expected temporary failure") }
            catch ProEnrollment.ProofFailure.temporary {}
        }
        XCTAssertEqual(apple.keys, 1)
        XCTAssertEqual(challenges, 1)
        XCTAssertEqual(uploads, 0)
        XCTAssertEqual(apple.hashes.count, 2)
        XCTAssertEqual(apple.hashes.first, apple.hashes.last)
        apple.failure = nil
        try await activate()
        XCTAssertEqual(challenges, 1)
        XCTAssertEqual(uploads, 1)

        // A consumed challenge, expired challenge and rejected key each require a fresh start.
        apple.failure = .serverUnavailable
        do { try await activate(); XCTFail() } catch ProEnrollment.ProofFailure.temporary {}
        XCTAssertEqual(challenges, 2)
        time = time.advanced(by: .seconds(181))
        apple.failure = .invalidKey
        do { try await activate(); XCTFail() } catch ProConnection.Failure.unsupported {}
        XCTAssertEqual(challenges, 3)
        apple.failure = nil
        try await activate()
        XCTAssertEqual(challenges, 4)
        XCTAssertEqual(apple.keys, 4)
        XCTAssertEqual(uploads, 2)

        // A support code must use its own challenge even if an automatic retry is pending.
        apple.failure = .serverUnavailable
        do { try await activate(); XCTFail() } catch ProEnrollment.ProofFailure.temporary {}
        var steps = [String]()
        let token = String(repeating: "e", count: 64)
        _ = try await attempt.activate(.invite("SAMPLE"), service: apple, register: { request in
            steps.append(request.op)
            XCTAssertEqual(request.code, "SAMPLE")
            XCTAssertNil(request.keyID)
            XCTAssertNil(request.proof)
            if request.op == "challenge" { return ProReply(challenge: token, attest: false) }
            XCTAssertEqual(request.challenge, token)
            return ProReply(configured: true)
        })
        XCTAssertEqual(steps, ["challenge", "activate"])
    }

    @MainActor func testInviteRequestOnlyIncludesSupportAddressAndReason() throws {
        for mode in [ProInvitationMode.required, .verificationFailed] {
            let mail = try XCTUnwrap(URLComponents(url: mode.requestURL, resolvingAgainstBaseURL: false))
            XCTAssertEqual(mail.scheme, "mailto")
            XCTAssertEqual(mail.path, AppInformation.supportEmail)
            XCTAssertEqual(mail.queryItems?.map(\.name), ["subject"])
            XCTAssertEqual(mail.queryItems?.first?.value?.contains("verification failed"), mode == .verificationFailed)
        }
    }
}

final class SpeechPreviewTests: XCTestCase {
    // Run on a disposable simulator. Never ship test weights in a target.
    private func installTestVoice() throws -> URL {
        if let existing = ReadingVoice.htetMyat.folder { return existing }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let pack = try XCTUnwrap(ReadingVoice.htetMyat.pack)
        let archive = repo.appendingPathComponent("releases/voices-v1/" + pack.source.lastPathComponent)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: archive.path), "Stage the local Htet Myat release ZIP")
        try pack.install(archive: archive, in: XCTUnwrap(VoicePack.root))
        return try XCTUnwrap(ReadingVoice.htetMyat.folder)
    }

    @MainActor func testMappedKeyboardVoicesAndRecovery() async throws {
        try XCTSkipUnless(KeyboardVoiceCache.supported, "Requires ARM dot product instructions")
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let assets = try XCTUnwrap(Bundle.keyboardResources.url(forResource: "nara", withExtension: nil))
        let cache = KeyboardVoiceCache(root: root.appendingPathComponent("keyboard"),
                                       plans: assets.appendingPathComponent("plans"))
        let all = ProcessInfo.processInfo.environment["MBOARD_TEST_RELEASE_PACKS"] == "1"
        let host = UIView()
        XCTAssertEqual(Set(VoicePack.catalog.map(\.id)), Set(ReadingVoice.allCases))
        for pack in VoicePack.catalog where all || pack.id == .htetMyat {
            let archive = repo.appendingPathComponent("releases/voices-v1/" + pack.source.lastPathComponent)
            if !all { try XCTSkipUnless(fm.fileExists(atPath: archive.path), "Stage the Htet Myat release ZIP") }
            let folder = pack.folder(in: root)
            try await Task.detached {
                try pack.install(archive: archive, in: root)
                try cache.prepare(pack.id, from: folder)
            }.value
            let reader = KeyboardSpeechRenderer(host: host, folder: folder, cache: cache)
            defer { reader.close() }
            let passage = "မင်္ဂလာပါ။\n\nHello world."
            var input: String? = passage
            var samples = Data()
            while let window = try await reader.next(input, wide: false) {
                XCTAssertTrue(reader.native, pack.id.name)
                samples.append(window.pcm)
                input = nil
            }
            XCTAssertGreaterThan(samples.count, 24000)
            XCTAssertTrue(samples.contains { $0 != 0 })
            guard pack.id == .htetMyat else { continue }
            reader.stopStream(discardReplay: false)
            let replay = try await reader.next(passage, wide: false)
            XCTAssertEqual(replay?.renderSeconds, 0)
            XCTAssertTrue(samples.starts(with: try XCTUnwrap(replay).pcm))
            reader.close()
            let encoder = try cache.directory(for: pack.id).appendingPathComponent("encoder.ort")
            try Data("damaged".utf8).write(to: encoder, options: .atomic)
            let retry = KeyboardSpeechRenderer(host: host, folder: folder, cache: cache)
            defer { retry.close() }
            let fallback = try await retry.next("Hello.", wide: false)
            XCTAssertNotNil(fallback)
            XCTAssertFalse(retry.native)
            retry.stopStream(discardReplay: true)
            // When iOS purges one file, editing text should keep the loaded
            // fallback alive until the app republishes the complete pair.
            let page = try XCTUnwrap(host.subviews.first as? WKWebView)
            try fm.removeItem(at: encoder)
            let edited = try await retry.next("Hello again.", wide: false)
            XCTAssertNotNil(edited)
            XCTAssertTrue(host.subviews.first === page)
            retry.stopStream(discardReplay: true)
            try await Task.detached { try cache.prepare(pack.id, from: folder) }.value
            let recovered = try await retry.next("Goodbye.", wide: false)
            XCTAssertNotNil(recovered)
            XCTAssertTrue(retry.native)
            XCTAssertTrue(host.subviews.isEmpty)
        }
    }

    @MainActor func testSavedAudioRebuildsDamagedOutputAndDropsMissingFile() async throws {
        _ = try installTestVoice()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SavedAudioStore(root: root)
        let item = SavedAudio(text: "Hello world.", voice: .htetMyat, speed: 1)
        try store.save(item)
        let library = SavedAudioLibrary(store: store)
        defer {
            library.deactivate()
            try? FileManager.default.removeItem(at: root)
        }
        let url = try store.folder(item.id).appendingPathComponent(SavedAudioStore.audioName)
        try Data("incomplete".utf8).write(to: url)
        library.setListening(true)
        let indexed = expectation(description: "Indexed saved requests despite damaged audio")
        let observation = library.$items.dropFirst().prefix(1).sink { _ in indexed.fulfill() }
        defer { observation.cancel() }
        library.activate()
        await fulfillment(of: [indexed], timeout: 15)
        XCTAssertEqual(library.items, [item])
        XCTAssertNil(library.files[item.id])
        XCTAssertNil(library.rendering)
        library.prepare(item.id)
        library.setListening(false)
        for _ in 0..<800 where library.files[item.id] == nil && library.failures.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        let file = try XCTUnwrap(library.files[item.id])
        XCTAssertEqual(file.url, url)
        XCTAssertGreaterThan(file.duration, 0)
        XCTAssertGreaterThan(try AVAudioPlayer(contentsOf: url).duration, 0)
        library.setListening(true)
        try FileManager.default.removeItem(at: url)
        library.refresh()
        for _ in 0..<100 where library.files[item.id] != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(library.files[item.id])
        XCTAssertEqual(library.items, [item])
        library.delete([item])
        XCTAssertTrue(try store.load().isEmpty)
    }

    @MainActor func testInterruptedSavedAudioKeepsOnlyTheRequest() async throws {
        let installed = try installTestVoice()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedAudioStore(root: root)
        let item = SavedAudio(text: "Hello world. Please save this reading.", voice: .htetMyat, speed: 1)
        try store.save(item)
        let folder = try store.folder(item.id)
        let task = Task { try await SavedAudioRender.generate(item, folder: folder, voice: installed) }
        let scratch = folder.appendingPathComponent("source.wav")
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: scratch.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: scratch.path))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("An interrupted render should not publish audio.")
        } catch is CancellationError {}
        XCTAssertEqual(try store.load(), [item])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["reading.json"])
    }

    @MainActor func testReplayResumesStoppedStreamAndRejectsStaleOrPartialAudio() async throws {
        let folder = try installTestVoice()
        let reader = NativeSpeechRenderer(folder: folder)
        defer { reader.close() }
        let text = "မင်္ဂလာပါ။ Hello world. This is a second sentence."
        let original = try await reader.next(text, wide: false)
        let first = try XCTUnwrap(original)
        reader.stopStream(discardReplay: false)
        let partial = await reader.cachedAudio(for: text, voice: folder)
        XCTAssertNil(partial)
        let again = try await reader.next(text, wide: false)
        XCTAssertEqual(again?.pcm, first.pcm)
        XCTAssertEqual(again?.renderSeconds, 0)
        var samples = [first.pcm]
        while let next = try await reader.next(nil, wide: false) { samples.append(next.pcm) }
        XCTAssertGreaterThan(samples.count, 1)
        reader.stopStream(discardReplay: false)
        let cached = await reader.cachedAudio(for: text, voice: folder)
        XCTAssertEqual(cached, samples)
        let wrongVoice = await reader.cachedAudio(for: text, voice: folder.deletingLastPathComponent())
        XCTAssertNil(wrongVoice)
        let edit = await reader.cachedAudio(for: text + "!", voice: folder)
        XCTAssertNil(edit)
        for (index, pcm) in samples.enumerated() {
            let replay = try await reader.next(index == 0 ? text : nil, wide: true)
            XCTAssertEqual(replay?.pcm, pcm)
            XCTAssertEqual(replay?.renderSeconds, 0)
        }
        let end = try await reader.next(nil, wide: true)
        XCTAssertNil(end)
        reader.stopStream(discardReplay: true)
        let cleared = await reader.cachedAudio(for: text, voice: folder)
        XCTAssertNil(cleared)
        let changed = try await reader.next("Goodbye.", wide: false)
        XCTAssertGreaterThan(changed?.renderSeconds ?? 0, 0)

        var limited = SpeechReplay(limit: first.pcm.count)
        limited.begin(text)
        limited.append(first)
        limited.append(first)
        limited.append(nil)
        XCTAssertNil(limited.audio(for: text))
    }

    @MainActor func testSavedAudioIsPlayableAtTheChosenSpeed() async throws {
        let installed = try installTestVoice()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedAudioStore(root: root)
        let reader = NativeSpeechRenderer(folder: installed)
        defer { reader.close() }
        let text = "မင်္ဂလာပါ။ Hello world."
        var input: String? = text
        while try await reader.next(input, wide: false) != nil { input = nil }
        let cached = await reader.cachedAudio(for: text, voice: installed)
        XCTAssertNotNil(cached)
        var durations = [TimeInterval]()
        for speed: Float in [0.8, 1.2] {
            let item = SavedAudio(text: text, voice: .htetMyat, speed: speed)
            try store.save(item)
            let folder = try store.folder(item.id)
            let file = try await SavedAudioRender.generate(item, folder: folder, voice: installed, cached: cached)
            let player = try AVAudioPlayer(contentsOf: file.url)
            XCTAssertGreaterThan(player.duration, 0.5)
            durations.append(player.duration)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                           ["reading.json", "Reading.m4a"])
        }
        XCTAssertEqual(durations[0] / durations[1], 1.5, accuracy: 0.08)

        // Separate two audible sections with silent padding. A prefix-only
        // export would be playable but half as long.
        let long = text + String(repeating: " ", count: 9_900) + text
        let item = SavedAudio(text: long, voice: .htetMyat, speed: 1.2)
        try store.save(item)
        let file = try await SavedAudioRender.generate(item, folder: store.folder(item.id), voice: installed)
        let duration = try AVAudioPlayer(contentsOf: file.url).duration
        XCTAssertEqual(duration / durations[1], 2, accuracy: 0.15)
    }

    @MainActor private func waitForPreview(_ voice: ReadAloud) async throws {
        for _ in 0..<700 where !voice.previewReady {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(voice.previewReady)
        XCTAssertFalse(voice.active)
        XCTAssertEqual(voice.status, "")
    }

    @MainActor private func waitForPlayback(_ voice: ReadAloud) async throws {
        for _ in 0..<700 where voice.isPreparing {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(voice.status, ReadAloud.reading)
    }

    @MainActor func testSystemPlaybackSkipsNaraAndStopsCleanly() async throws {
        let host = UIView()
        let voice = ReadAloud(host: host)
        defer { voice.close() }
        XCTAssertNil(voice.systemCode("ဒီနေ့ meeting ရှိတယ်"))
        let english = "Your appointment is at 10:30 on Friday. Please arrive ten minutes early."
        XCTAssertNil(voice.systemCode(english))
        if SystemReading.voice("en") != nil {
            voice.start(english, target: "en", current: { true }, prepare: {})
            try await waitForPlayback(voice)
            XCTAssertTrue(voice.systemActive)
            XCTAssertTrue(host.subviews.isEmpty)
            voice.stop()
            let long = "Hello." + String(repeating: " ", count: 4_900) + "Goodbye."
            voice.start(long, limit: .keyboard, target: "en", current: { true }, prepare: {})
            try await waitForPlayback(voice)
            for _ in 0..<200 where voice.active { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertFalse(voice.active)
            XCTAssertEqual(voice.status, "")
        }
        XCTAssertEqual(voice.systemCode("日本語です"), "ja")
        XCTAssertEqual(voice.systemCode(String(repeating: "日", count: 512) + "です"), "ja")
        XCTAssertEqual(voice.systemCode("你好"), "zh-CN")
        let text = String(repeating: "สวัสดีครับ วันนี้คุณเป็นอย่างไรบ้าง ", count: 6)
        XCTAssertEqual(voice.systemCode(text), "th")
        voice.preview(text, current: { true }, prepare: { XCTFail("Unexpected Nara setup") })
        XCTAssertTrue(host.subviews.isEmpty)
        voice.start(text, target: "xx-Invalid", current: { true }, prepare: {})
        XCTAssertFalse(voice.active)
        XCTAssertFalse(voice.status.isEmpty)
        guard SystemReading.voice("th") != nil else { throw XCTSkip("Install the Thai system voice") }
        voice.start(text, current: { true }, prepare: {})
        try await waitForPlayback(voice)
        XCTAssertTrue(voice.systemActive)
        voice.togglePause()
        XCTAssertTrue(voice.paused)
        voice.rate = 1.2
        voice.togglePause()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(voice.status, ReadAloud.reading)
        voice.stop()
        XCTAssertFalse(voice.active)
        XCTAssertTrue(host.subviews.isEmpty)
    }

    @MainActor func testSilentPreviewWaitsForPlayAndDiscardsReplacedAudio() async throws {
        _ = try installTestVoice()
        let host = UIView()
        let voice = ReadAloud(host: host)
        defer { voice.close() }
        let original = "Hello world. This is the second sentence."
        let replacement = "မင်္ဂလာပါရှင်။" + String(repeating: " ", count: 4_900) + "နေကောင်းလား။"
        voice.preview(original, current: { true }, prepare: {})
        try await waitForPreview(voice)
        voice.preview(replacement, current: { true }, prepare: {})
        XCTAssertFalse(voice.previewReady)
        try await waitForPreview(voice)
        voice.rate = 1.2
        voice.start(replacement, limit: .keyboard, current: { true }, prepare: {})
        XCTAssertTrue(voice.active)
        XCTAssertFalse(voice.previewReady)
        try await waitForPlayback(voice)
        voice.stop()
        voice.preview(original, current: { true }, prepare: {})
        try await waitForPreview(voice)
        voice.close()
        XCTAssertFalse(voice.previewReady)
        XCTAssertFalse(voice.active)
        XCTAssertTrue(host.subviews.isEmpty)
    }

    @MainActor func testReaderAndTextOnlyNotesShareModelButDiscardPriorPassage() async throws {
        let folder = try installTestVoice()
        let speech = NoteSpeech()
        defer { speech.close() }
        let draft = "မင်္ဂလာပါ။ Hello world."
        speech.play(draft, from: .reader)
        try await waitForPlayback(speech.voice)
        let renderer = try XCTUnwrap(SavedAudioLibrary.shared.reader)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "htet-myat", withExtension: "m4a", subdirectory: "voices"))
        speech.playFile(sample, source: .savedAudio(UUID()))
        XCTAssertNotNil(speech.original)
        XCTAssertFalse(speech.voice.active)
        XCTAssertFalse(renderer.failed)
        speech.leaveSource()
        XCTAssertNil(speech.original)
        XCTAssertNil(speech.source)
        let previous = await renderer.cachedAudio(for: draft, voice: folder)
        XCTAssertNil(previous)
        let id = UUID()
        speech.play("နေကောင်းလား။", from: .note(id))
        try await waitForPlayback(speech.voice)
        XCTAssertTrue(SavedAudioLibrary.shared.reader === renderer)
        speech.stopNote(id)
        XCTAssertFalse(renderer.failed)
        speech.close()
        XCTAssertTrue(renderer.failed, "A memory warning between sources must unload the renderer")
    }

    @MainActor func testMultipleParagraphsDrainAfterPauseAndResume() async throws {
        let folder = try installTestVoice()
        let voice = ReadAloud(idleTimeout: .seconds(1))
        defer { voice.close() }
        let text = "Hello world.\n\nမင်္ဂလာပါ။\n\nမနက်စောစော လမ်းလျှောက်ထွက်တော့ မိုးဖွဲဖွဲလေး ရွာနေတယ်။\n\nGoodbye."
        voice.start(text, current: { true }, prepare: {})
        try await waitForPlayback(voice)
        voice.togglePause()
        XCTAssertTrue(voice.paused)
        voice.rate = 1.2
        voice.togglePause()
        for _ in 0..<900 where voice.active {
            XCTAssertFalse(voice.isPreparing, "Playback ran out of audio between paragraphs")
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(voice.active)
        XCTAssertEqual(voice.status, "")
        let renderer = try XCTUnwrap(SavedAudioLibrary.shared.reader)
        let audio = await renderer.cachedAudio(for: text, voice: folder)
        XCTAssertNotNil(audio)
        voice.rate = 0.8
        voice.start(text, current: { true }, prepare: {})
        try await waitForPlayback(voice)
        voice.stop(discardReplay: true)
        XCTAssertFalse(renderer.failed)
        let cleared = await renderer.cachedAudio(for: text, voice: folder)
        XCTAssertNil(cleared)
        for _ in 0..<50 where !renderer.failed { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(renderer.failed, "Idle reader should release the model")
    }

    @MainActor func testThreadedSetupRetriesOnceAndIgnoresRetiredPage() throws {
        let host = UIView()
        let renderer = WebSpeechRenderer(in: host, folder: FileManager.default.temporaryDirectory, threads: 2)
        defer { renderer.close() }
        let first = try XCTUnwrap(host.subviews.first as? WKWebView)
        renderer.webViewWebContentProcessDidTerminate(first)
        let second = try XCTUnwrap(host.subviews.first as? WKWebView)
        XCTAssertNil(first.superview)
        XCTAssertFalse(first === second)
        renderer.webViewWebContentProcessDidTerminate(first)
        XCTAssertFalse(renderer.failed)
        XCTAssertEqual(host.subviews, [second])
        renderer.webViewWebContentProcessDidTerminate(second)
        XCTAssertTrue(renderer.failed)
        XCTAssertTrue(host.subviews.isEmpty)
    }

    @MainActor func testStopDuringThreadedSetupPreventsRetry() throws {
        let host = UIView()
        let renderer = WebSpeechRenderer(in: host, folder: FileManager.default.temporaryDirectory, threads: 2)
        let page = try XCTUnwrap(host.subviews.first as? WKWebView)
        renderer.stopStream(discardReplay: false)
        renderer.webViewWebContentProcessDidTerminate(page)
        XCTAssertTrue(host.subviews.isEmpty)
    }

    func testKeyboardSpeechPerformanceLimits() {
        func allowed(_ thermal: ProcessInfo.ThermalState, lowPower: Bool = false,
                     gib: UInt64 = 4, cores: Int = 4) -> Bool {
            SpeechRenderer.keyboardPerformance(memory: gib << 30, processors: cores,
                                               lowPower: lowPower, thermal: thermal)
        }
        XCTAssertTrue(allowed(.nominal))
        XCTAssertTrue(allowed(.fair))
        XCTAssertFalse(allowed(.serious))
        XCTAssertFalse(allowed(.critical))
        XCTAssertFalse(allowed(.fair, lowPower: true))
        XCTAssertFalse(allowed(.nominal, gib: 3))
        XCTAssertFalse(allowed(.nominal, cores: 3))
    }

    @MainActor func testThreadedPageRendersWithoutFallingBack() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MBOARD_TEST_SPEECH_THREADS"] == "1",
                          "Requires a simulator with isolated WebKit workers")
        let host = UIView()
        let renderer = WebSpeechRenderer(in: host, folder: try installTestVoice(), threads: 2)
        defer { renderer.close() }
        let page = try XCTUnwrap(host.subviews.first as? WKWebView)
        let window = try await renderer.next("မင်္ဂလာပါ။ လမ်းထောင့်က လက်ဖက်ရည်ဆိုင်မှာ ခဏဝင်ထိုင်ရင်း သူငယ်ချင်းဟောင်းတစ်ယောက်နဲ့ ပြန်ဆုံခဲ့တယ်။")
        XCTAssertFalse(try XCTUnwrap(window).pcm.isEmpty)
        var largest = 0
        while let next = try await renderer.next(nil, wide: true) {
            largest = max(largest, next.pcm.count)
        }
        XCTAssertGreaterThan(largest, 110_000, "Exercise a packet larger than the narrow window limit")
        // Successful audio alone would also pass after a silent downgrade.
        XCTAssertTrue(host.subviews.first === page)
        let threads = try await page.evaluateJavaScript("ort.env.wasm.numThreads")
        XCTAssertEqual(threads as? Int, 2)

        // Simulate a failure after session setup but before the next passage
        // returns its first packet. Recovery must retire the threaded page.
        _ = try await page.evaluateJavaScript("nextSpeech = async () => { throw Error('first window') }; true")
        let recovered = try await renderer.next("Hello again.")
        XCTAssertNotNil(recovered)
        XCTAssertNil(page.superview)
        let replacement = try XCTUnwrap(host.subviews.first as? WKWebView)
        let fallbackThreads = try await replacement.evaluateJavaScript("ort.env.wasm.numThreads")
        XCTAssertEqual(fallbackThreads as? Int, 1)
    }

    @MainActor func testFreshSingleThreadPageRendersAndReplaysAfterSetupFailure() async throws {
        let host = UIView()
        let renderer = WebSpeechRenderer(in: host, folder: try installTestVoice(), threads: 2)
        defer { renderer.close() }
        let original = try XCTUnwrap(host.subviews.first as? WKWebView)
        renderer.webViewWebContentProcessDidTerminate(original)
        let text = "Hello world."
        var audio = [Data]()
        while let window = try await renderer.next(audio.isEmpty ? text : nil) {
            audio.append(window.pcm)
        }
        XCTAssertFalse(audio.isEmpty)
        XCTAssertNil(original.superview)
        XCTAssertEqual(host.subviews.count, 1)
        let page = try XCTUnwrap(host.subviews.first as? WKWebView)
        let threads = try await page.evaluateJavaScript("ort.env.wasm.numThreads")
        XCTAssertEqual(threads as? Int, 1)
        renderer.stopStream(discardReplay: false)
        for (index, pcm) in audio.enumerated() {
            let window = try await renderer.next(index == 0 ? text : nil)
            XCTAssertEqual(window?.pcm, pcm)
            XCTAssertEqual(window?.renderSeconds, 0)
        }
        let end = try await renderer.next(nil)
        XCTAssertNil(end)
    }

    @MainActor func testPlayRebuildsTerminatedPreview() async throws {
        _ = try installTestVoice()
        let host = UIView()
        let voice = ReadAloud(host: host)
        defer { voice.close() }
        let text = "Hello world. This is the second sentence."
        voice.preview(text, current: { true }, prepare: {})
        try await waitForPreview(voice)
        let page = try XCTUnwrap(host.subviews.first as? WKWebView)
        page.navigationDelegate?.webViewWebContentProcessDidTerminate?(page)
        voice.start(text, current: { true }, prepare: {})
        XCTAssertNil(page.superview)
        try await waitForPlayback(voice)
    }

    @MainActor func testIdleReleaseDuringSynthesisAndPlayBeforePreviewCompletes() async throws {
        _ = try installTestVoice()
        let host = UIView()
        let voice = ReadAloud(host: host, idleTimeout: .milliseconds(250))
        defer { voice.close() }
        let text = "Hello world. Please read this message aloud."
        voice.preview(text, current: { true }, prepare: {})
        for _ in 0..<60 where host.subviews.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(host.subviews.isEmpty)
        for _ in 0..<60 where !host.subviews.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(host.subviews.isEmpty)
        XCTAssertFalse(voice.active)
        XCTAssertFalse(voice.previewReady)

        var preparations = 0
        voice.preview(text, current: { true }, prepare: { preparations += 1 })
        voice.start(text, current: { true }, prepare: { XCTFail("Play restarted preview setup") })
        try await waitForPlayback(voice)
        XCTAssertEqual(preparations, 1)
        XCTAssertEqual(host.subviews.count, 1)
    }

    @MainActor func testMemoryWarningDuringDraftScanPreventsAutomaticReload() async throws {
        _ = try installTestVoice()
        let host = UIView()
        let voice = ReadAloud(host: host)
        defer { voice.close() }
        voice.prewarm { XCTFail("Cancelled setup ran") }
        voice.close("Low keyboard memory. Try again.")
        voice.preview("Hello", current: { true }, prepare: { XCTFail("Retried without Play") })
        await Task.yield()
        XCTAssertTrue(host.subviews.isEmpty)
        XCTAssertFalse(voice.active)
    }
}
#endif

final class BurmeseTypographyTests: XCTestCase {
    @MainActor func testMixedLinesGainClearanceWithDynamicType() throws {
        let sample = "ကမ္ဘာကြီး MBoard\nမင်္ဂလာပါ"
        func extraHeight(_ size: DynamicTypeSize) -> CGFloat {
            let text = Text(verbatim: sample).font(.body)
            let plain = UIHostingController(rootView: text.dynamicTypeSize(size))
            let spaced = UIHostingController(rootView: text.burmeseLineSpacing().dynamicTypeSize(size))
            let bounds = CGSize(width: 320, height: 2000)
            return spaced.sizeThatFits(in: bounds).height - plain.sizeThatFits(in: bounds).height
        }
        let normal = extraHeight(.large)
        XCTAssertGreaterThan(normal, 0)
        XCTAssertGreaterThan(extraHeight(.accessibility3), normal)

        func guideSpacing(_ size: UIContentSizeCategory) throws -> CGFloat {
            let guide = makeGuideTextView(sample, style: .body, color: .label, spacing: .paragraph,
                                          traits: UITraitCollection(preferredContentSizeCategory: size))
            XCTAssertEqual(guide.text, sample)
            let style = try XCTUnwrap(guide.attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            return style.lineSpacing
        }
        let spacing = try guideSpacing(.large)
        XCTAssertGreaterThan(spacing, 0)
        XCTAssertGreaterThan(try guideSpacing(.accessibilityExtraLarge), spacing)

        func themeSpacing(_ size: UIContentSizeCategory) throws -> CGFloat {
            let traits = UITraitCollection(preferredContentSizeCategory: size)
            var row = UIListContentConfiguration.cell()
            row.text = sample
            row.secondaryText = sample
            row.textProperties.font = .preferredFont(forTextStyle: .body, compatibleWith: traits)
            row.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
            row.applyMyanmarSpacing()
            XCTAssertEqual(row.textProperties.numberOfLines, 0)
            XCTAssertEqual(row.secondaryTextProperties.numberOfLines, 0)
            let title = try XCTUnwrap(row.attributedText)
            let detail = try XCTUnwrap(row.secondaryAttributedText)
            for text in [title, detail] {
                XCTAssertEqual(Array(text.string.utf8), Array(sample.utf8))
                let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
                XCTAssertGreaterThan(style.lineSpacing, 0)
            }
            return try XCTUnwrap(detail.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle).lineSpacing
        }
        XCTAssertGreaterThan(try themeSpacing(.accessibilityExtraLarge), try themeSpacing(.large))
    }
}

final class ShortcutTests: XCTestCase {
    func testOfflineSetupIsSingleUseAndRejectsStaleRequests() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for age in [301.0, -60, 1] {
            let request = OfflineSetupRequest(tool: .voices, date: Date().addingTimeInterval(-age))
            try JSONEncoder().encode(request).write(to: file, options: .atomic)
            XCTAssertEqual(OfflineSetupRequest.take(from: file), age == 1 ? .voices : nil)
            XCTAssertNil(OfflineSetupRequest.take(from: file))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    @MainActor func testTranslationActionRequestsKeyboardPreview() async throws {
        guard #available(iOS 18, *) else { throw XCTSkip("Requires App Shortcuts") }
        let bridge = try XCTUnwrap(TranslationBridge.shared)
        try XCTSkipIf(bridge.pending() != nil, "Finish any active translation first.")
        let action = Task { try await TranslateWithMBoard().perform() }
        defer { action.cancel() }
        for _ in 0..<50 where bridge.pending() == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let request = try XCTUnwrap(bridge.pending())
        XCTAssertTrue(request.allowsLongDrafts)
        XCTAssertEqual(request.translateInKeyboard, true)
        XCTAssertTrue(bridge.startReading(request))
        try bridge.acknowledge(request)
        _ = try await action.value
        XCTAssertFalse(bridge.exists(request))
    }

    @MainActor func testShortcutRequiresKeyboardAtInvocation() async throws {
        guard #available(iOS 18, *) else { throw XCTSkip("Requires the recording shortcut") }
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let keyboard = KeyboardDictation(bridge: bridge)
        defer { bridge.clear() }
        let invoked = Date()
        var readySince = invoked.addingTimeInterval(-1)
        var token: Int32 = 0
        XCTAssertEqual(notify_register_dispatch(DictationBridge.shortcutChecks, &token, .main) { _ in
            bridge.confirmShortcut(readySince: readySince)
        }, UInt32(NOTIFY_STATUS_OK))
        let confirmed = try await bridge.keyboardWasReady(at: invoked)
        XCTAssertTrue(confirmed)
        // The cursor appears after the press. Neither this reply nor the previous one can start audio.
        readySince = invoked.addingTimeInterval(1)
        let late = try await keyboard.startFromShortcut(invoked: invoked)
        XCTAssertFalse(late)
        notify_cancel(token)
        let hidden = try await keyboard.startFromShortcut()
        XCTAssertFalse(hidden)
        XCTAssertFalse(keyboard.active)
        XCTAssertNil(bridge.state())
    }

    @MainActor func testCancelledShortcutReleasesReservationWithoutStartingAudio() async throws {
        guard #available(iOS 18, *) else { throw XCTSkip("Requires the recording shortcut") }
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let keyboard = KeyboardDictation(bridge: bridge)
        defer { keyboard.end(); bridge.clear() }
        var observer: Int32 = 0
        var request: Task<Bool, Error>?
        XCTAssertEqual(notify_register_dispatch(DictationBridge.shortcutChecks, &observer, .main) { _ in
            bridge.confirmShortcut(readySince: .distantPast, reservingMicrophone: true)
            request?.cancel()
        }, UInt32(NOTIFY_STATUS_OK))
        defer { notify_cancel(observer) }
        let task = Task { try await keyboard.startFromShortcut() }
        request = task
        do {
            _ = try await task.value
            XCTFail("A cancelled shortcut must not start audio.")
        } catch is CancellationError {
            XCTAssertFalse(keyboard.active)
            XCTAssertNil(bridge.shortcutReservation())
        }
    }

    @MainActor func testNewSessionRemovesAnExpiredUnclaimedResult() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bridge = DictationBridge(directory: directory)
        let id = UUID()
        try bridge.prepare()
        try bridge.save("မြန်မာစာ", for: id)
        var retained = DictationBridge.State(session: UUID(), phrase: id, phase: .finished,
                                             preview: "", expires: Date().addingTimeInterval(60),
                                             microphoneReleased: true)
        try bridge.publish(retained)
        let keyboard = KeyboardDictation(bridge: bridge)
        // Model a resume after expiry, before the scheduled cleanup has run.
        retained.expires = .distantPast
        try bridge.publish(retained)
        keyboard.beginSession()
        defer { keyboard.end() }
        XCTAssertEqual(bridge.state()?.phase, .ready)
        XCTAssertFalse(bridge.hasResult(id))
    }

    @MainActor func testSilentShortcutWaitsForSpeechUntilToggledOff() async throws {
        guard #available(iOS 18, *) else { throw XCTSkip("Requires the recording shortcut") }
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let keyboard = KeyboardDictation(bridge: bridge)
        try bridge.prepare()
        keyboard.beginSession()
        defer { keyboard.end() }
        let capture = SpeechCapture(rate: 16_000, waitsForSpeech: true)
        keyboard.listen(capture, id: UUID(), externalStart: Date())
        let silence = [Float](repeating: 0, count: 16_000)
        for _ in 0..<25 { XCTAssertFalse(capture.append(silence, count: silence.count)) }
        XCTAssertEqual(bridge.state()?.phase, .listening)
        try await keyboard.startFromShortcut()
        XCTAssertFalse(keyboard.active)
        XCTAssertNil(bridge.state())
    }

    @MainActor func testShortcutStartPreservesAnUninsertedResult() async throws {
        guard #available(iOS 18, *) else { throw XCTSkip("Requires the recording shortcut") }
        let bridge = DictationBridge(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let keyboard = KeyboardDictation(bridge: bridge)
        try bridge.prepare()
        defer { bridge.clear() }
        let phrase = UUID()
        try bridge.save("မြန်မာစာ", for: phrase)
        try bridge.publish(.init(session: UUID(), phrase: phrase, phase: .finished, preview: "",
                                 expires: Date().addingTimeInterval(60), microphoneReleased: true))
        var observer: Int32 = 0
        XCTAssertEqual(notify_register_dispatch(DictationBridge.shortcutChecks, &observer, .main) { _ in
            bridge.confirmShortcut(readySince: .distantPast, reservingMicrophone: true)
        }, UInt32(NOTIFY_STATUS_OK))
        defer { notify_cancel(observer) }
        do {
            try await keyboard.startFromShortcut()
            XCTFail("Starting another session should wait for the pending phrase.")
        } catch let problem as SpeechProblem {
            XCTAssertTrue(problem.message.contains("စာထည့်ရန်"))
        }
        XCTAssertFalse(keyboard.active)
        XCTAssertEqual(bridge.state()?.phrase, phrase)
        XCTAssertEqual(bridge.take(phrase), "မြန်မာစာ")
    }

    #if targetEnvironment(simulator)
    func testShortcutBoundaryKeepsTheRestOfTheMicrophoneBuffer() throws {
        let input = PhraseInput()
        let first = SpeechCapture(rate: 16_000, waitsForSpeech: true)
        let next = SpeechCapture(rate: 16_000, waitsForSpeech: true)
        input.route(to: first, then: next)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000 * 21))
        pcm.frameLength = pcm.frameCapacity
        let channel = try XCTUnwrap(pcm.floatChannelData?[0])
        for i in 0..<Int(pcm.frameLength) { channel[i] = Float(1 + i % 71) / 100 }
        XCTAssertTrue(input.append(pcm) === first)
        let recovered = try XCTUnwrap(first.finish()).mono + XCTUnwrap(next.finish()).mono
        XCTAssertEqual(recovered, Array(UnsafeBufferPointer(start: channel, count: Int(pcm.frameLength))))
    }

    @MainActor func testShortcutCompletionAndContinuousRecognition() async throws {
        guard #available(iOS 18, *) else { throw XCTSkip("Requires the recording shortcut") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bridge = DictationBridge(directory: directory)
        let input = PhraseInput()
        let keyboard = KeyboardDictation(bridge: bridge, input: input)
        guard let fixture = ProcessInfo.processInfo.environment["MBOARD_SHORTCUT_AUDIO"] else {
            throw XCTSkip("Supply the Freococo example audio path for offline inference.")
        }
        let audio = try AVAudioFile(forReading: URL(fileURLWithPath: fixture))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: UInt32(audio.length)))
        try audio.read(into: pcm)
        enum Finish { case shortcut, pause }
        for finish in [Finish.shortcut, .pause] {
            try bridge.prepare()
            keyboard.beginSession()
            let id = UUID()
            let start = Date()
            let phrase = SpeechCapture(rate: audio.processingFormat.sampleRate, waitsForSpeech: true)
            keyboard.listen(phrase, id: id, externalStart: start)
            _ = phrase.append(try XCTUnwrap(pcm.floatChannelData?[0]), count: Int(pcm.frameLength))
            switch finish {
            case .pause:
                let silence = [Float](repeating: 0, count: Int(phrase.rate * 2))
                XCTAssertTrue(phrase.append(silence, count: silence.count))
                keyboard.finishPhrase()
                // The next utterance arrives before the first result is ready.
                XCTAssertNil(input.append(pcm))
                let insertionDeadline = ContinuousClock.now.advanced(by: .seconds(15))
                while bridge.state()?.phase != .finished && ContinuousClock.now < insertionDeadline {
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                XCTAssertTrue(keyboard.active)
                XCTAssertNil(bridge.state()?.microphoneReleased)
                var token: Int32 = 0
                XCTAssertEqual(notify_register_dispatch(DictationBridge.shortcutChecks, &token, .main) { _ in
                    bridge.confirmShortcut(readySince: .distantPast, verifiedInsertion: id)
                }, UInt32(NOTIFY_STATUS_OK))
                defer { notify_cancel(token) }
                XCTAssertTrue(try XCTUnwrap(bridge.take(id)).hasPrefix("စစ်ကောင်စီ"))
                let resumeDeadline = ContinuousClock.now.advanced(by: .seconds(4))
                while keyboard.capture == nil && ContinuousClock.now < resumeDeadline {
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                let next = try XCTUnwrap(keyboard.capture)
                let nextID = try XCTUnwrap(bridge.state()?.phrase)
                XCTAssertNotEqual(id, nextID)
                XCTAssertTrue(next.waitsForSpeech)
                XCTAssertEqual(next.nextPreview()?.mono.count, Int(pcm.frameLength))
                keyboard.finishPhrase()
                // Stop during recognition of the second phrase and retain its text exactly once.
                try await keyboard.startFromShortcut()
                let stopDeadline = ContinuousClock.now.advanced(by: .seconds(15))
                while keyboard.active && ContinuousClock.now < stopDeadline {
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                XCTAssertFalse(keyboard.active)
                XCTAssertEqual(bridge.state()?.shortcutCompleted, true)
                XCTAssertTrue(try XCTUnwrap(bridge.take(nextID)).hasPrefix("စစ်ကောင်စီ"))
                XCTAssertNil(bridge.take(nextID))
                continue
            case .shortcut:
                try await keyboard.startFromShortcut()
                XCTAssertFalse(keyboard.active, "The stop intent must finish saving the final words before returning.")
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while keyboard.active && ContinuousClock.now < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTAssertFalse(keyboard.active)
            let result = try XCTUnwrap(bridge.state())
            XCTAssertEqual(result.phase, .finished)
            XCTAssertEqual(result.microphoneReleased, true)
            XCTAssertEqual(result.shortcutCompleted, true)
            XCTAssertEqual(result.externalStart, start)
            XCTAssertTrue(try XCTUnwrap(bridge.take(id)).hasPrefix("စစ်ကောင်စီ"))
            XCTAssertNil(bridge.state())
        }
    }
    #endif
}

private extension NoteCapture {
    /// Feed mono fixtures through the same PCM buffer entry point as the microphone taps.
    func append(_ samples: UnsafePointer<Float>, count: Int) -> Bool {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].update(from: samples, count: count)
        return append(buffer)
    }
}

final class LongNoteTests: XCTestCase {
    func testRecordingOptOutSkipsOriginalAudioForBothModes() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(RecordingRetention.selected(in: defaults), .forever)
        for value: Any in [RecordingRetention.off.rawValue, "unknown", ["invalid"]] {
            defaults.set(value, forKey: RecordingRetention.key)
            for continuous in [false, true] {
                let capture = NoteCapture(rate: 16_000, continuous: continuous, retention: .selected(in: defaults))
                XCTAssertNil(capture.original)
                capture.closeStream()
            }
        }
    }

    func testUninterruptedSpeechRollsAcrossBoundariesWithoutLosingSamples() async throws {
        let capture = NoteCapture(rate: 16_000)
        let samples = (0..<(16_000 * 47 + 123)).map { Float($0 % 101) / 110 }
        XCTAssertFalse(capture.append(samples, count: samples.count))
        let silence = [Float](repeating: 0, count: 16_000 * 2)
        XCTAssertTrue(capture.append(silence, count: silence.count))
        capture.closeStream()
        var recovered = [Float]()
        for await section in capture.sections {
            let u = section.audio
            XCTAssertLessThanOrEqual(u.mono.count, 16_000 * 16)
            recovered += u.mono.dropFirst(u.skipStart).dropLast(u.skipEnd)
        }
        XCTAssertTrue(recovered == samples + silence)
        XCTAssertGreaterThan(capture.completed, 2)
    }

    func testLongReadingAndTranslationSectionsKeepBurmeseStacks() throws {
        let spaced = "က\n" + String(repeating: " \t\r\n", count: 1100) + "က္က ခ"
        XCTAssertEqual(NoteText.excerpt(spaced, length: 4), String("က\nက္က ခ".prefix(4)))
        let line = String(repeating: "ကြည့်", count: 3500)
        for limit in [100, 1500] {
            let parts = try TranslationDraft.sections(line + "\n\n" + line, limit: limit)
            XCTAssertGreaterThan(parts.count, 2)
            XCTAssertEqual(parts.joined(), line + line)
            for part in parts {
                XCTAssertFalse(TranslationDraft.oversized(part))
                XCTAssertTrue(part.hasPrefix("ကြည့်") && part.hasSuffix("ကြည့်"))
            }
        }
    }

    private func exampleSpeech() throws -> Utterance {
        guard let path = ProcessInfo.processInfo.environment["MBOARD_SHORTCUT_AUDIO"] else {
            throw XCTSkip("Supply the Freococo example audio path for offline inference.")
        }
        let audio = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: UInt32(audio.length)))
        try audio.read(into: buffer)
        let mono = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        return Utterance(mono: mono, sampleRate: audio.processingFormat.sampleRate)
    }

    func testQuietSpeechBelowOldThresholdReachesBundledModel() async throws {
        let sample = try exampleSpeech()
        let capture = SpeechCapture(rate: sample.sampleRate)
        let size = Int(sample.sampleRate * 0.04)
        let frames = stride(from: 0, to: sample.mono.count, by: size).map {
            sample.mono[$0..<min(sample.mono.count, $0 + size)]
        }
        let loudest = try XCTUnwrap(frames.map { frame in
            sqrt(frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(frame.count))
        }.max())
        let scaled = sample.mono.map { $0 * (0.005 / loudest) }
        let quiet = [Float](repeating: 0, count: size)
        for _ in 0..<6 { _ = capture.append(quiet, count: size) }
        scaled.withUnsafeBufferPointer { audio in
            for i in stride(from: 0, to: audio.count, by: size) {
                _ = capture.append(audio.baseAddress! + i, count: min(audio.count - i, size))
            }
        }
        let phrase = try XCTUnwrap(capture.finish())
        let transcriber = Transcriber(bundle: .keyboardResources)
        let text = try await transcriber.syllables(in: phrase).joined()
        XCTAssertTrue(text.hasPrefix("စစ်ကောင်စီ"))
    }

    @MainActor private func waitForNote(_ session: RecordingSession) async throws -> SavedTranscript {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while session.phase != .ready && ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        XCTAssertEqual(session.phase, .ready)
        return try XCTUnwrap(session.entries.first)
    }

    @MainActor func testContinuousPauseBackgroundAndReturnToHistory() async throws {
        let store = TranscriptStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }
        let sample = try exampleSpeech()
        let capture = NoteCapture(rate: sample.sampleRate, continuous: true, retention: .week)
        let session = RecordingSession(store: store)
        session.listen(to: capture)
        var liveParagraphs: [String] = []
        let observation = session.$confirmed.sink { if !$0.isEmpty { liveParagraphs = $0 } }
        defer { observation.cancel() }
        XCTAssertFalse(capture.append(sample.mono, count: sample.mono.count))
        session.backgrounded()
        XCTAssertEqual(session.phase, .recording)
        session.togglePause()
        XCTAssertTrue(session.paused)
        let start = capture.elapsed
        XCTAssertFalse(capture.append(sample.mono, count: sample.mono.count))
        XCTAssertEqual(capture.elapsed, start)
        session.togglePause()
        let quiet = [Float](repeating: 0, count: Int(sample.sampleRate * 4))
        for _ in 0..<4 {
            XCTAssertFalse(capture.append(quiet, count: quiet.count))
            XCTAssertFalse(capture.append(sample.mono, count: sample.mono.count))
        }
        session.stop()
        let note = try await waitForNote(session)
        XCTAssertTrue(note.continuous)
        XCTAssertGreaterThan(note.duration ?? 0, 20)
        XCTAssertEqual(note.text.components(separatedBy: "စစ်ကောင်စီ").count, 6, note.text)
        XCTAssertEqual(note.text.components(separatedBy: "\n\n").count, 5)
        XCTAssertEqual(liveParagraphs.joined(separator: "\n\n"), note.text)
        XCTAssertTrue(session.confirmed.isEmpty)
        XCTAssertNil(session.openNote)
        XCTAssertEqual(session.lastSavedID, note.id)
        let original = try XCTUnwrap(note.recording)
        XCTAssertNotNil(original.expires)
        XCTAssertEqual(original.paragraphs.count, 5)
        XCTAssertEqual(try AVAudioPlayer(contentsOf: store.recordingURL(note.id)).duration, capture.elapsed, accuracy: 0.1)
        XCTAssertEqual(try store.load(), [note])
        XCTAssertNil(try RecordingJournal(store: store).restore())
        try session.saveEdit("အမှန်ပြင်ပြီး", for: note)
        XCTAssertEqual(try store.load().first?.duration, note.duration)
        XCTAssertEqual(try store.load().first?.continuous, true)
    }

    @MainActor func testJournalReplaySkipsCommittedAudioAndRemovesTemporaryFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        let journal = RecordingJournal(store: store)
        let sample = try exampleSpeech()
        let note = SavedTranscript(id: UUID(), created: Date(), text: "ပထမပိုင်း", continuous: true)
        let initial = RecordingJournal.Progress(note: note, through: 1)
        try journal.start(initial)
        let part = NoteCapture.Section(audio: sample, elapsed: 44, paragraph: true, continuous: true)
        _ = try journal.enqueue(part, number: 1)
        _ = try journal.enqueue(part, number: 2)
        let session = RecordingSession(store: store)
        let result = try await waitForNote(session)
        XCTAssertTrue(result.text.hasPrefix("ပထမပိုင်း\n\nစစ်ကောင်စီ"))
        XCTAssertEqual(result.text.components(separatedBy: "စစ်ကောင်စီ").count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.directory.path))
        try journal.start(initial)
        XCTAssertEqual(RecordingSession(store: store).entries, [result])
        XCTAssertNil(try journal.restore())
    }

    @MainActor func testDamagedCheckpointRequiresExplicitDiscardAndPreservesHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        let journal = RecordingJournal(store: store)
        let saved = SavedTranscript(id: UUID(), created: Date(), text: "Saved")
        try store.save([saved])
        for missing in [false, true] {
            try journal.start(.init(note: SavedTranscript(id: UUID(), created: Date(), text: "")))
            let part = NoteCapture.Section(audio: try exampleSpeech(), elapsed: 4, paragraph: false, continuous: true)
            let item = try journal.enqueue(part, number: 1)
            let checkpoint = journal.directory.appendingPathComponent("progress.json")
            if missing { try FileManager.default.removeItem(at: checkpoint) }
            else { try Data("broken".utf8).write(to: checkpoint) }
            let session = RecordingSession(store: store)
            XCTAssertTrue(session.invalidCheckpoint)
            await session.record(continuous: true)
            XCTAssertEqual(session.phase, .ready)
            XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(item.file).path))
            session.discardUnfinishedRecording()
            XCTAssertFalse(session.invalidCheckpoint)
            XCTAssertNil(try journal.restore())
            XCTAssertEqual(try store.load(), [saved])
        }
    }

    @MainActor func testClearHistoryAfterCheckpointReadFailureOnlyClearsSavedNotes() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        let journal = RecordingJournal(store: store)
        let saved = SavedTranscript(id: UUID(), created: Date(), text: "Saved")
        let pending = SavedTranscript(id: UUID(), created: Date(), text: "မပြီးသေးပါ")
        for note in [saved, pending] {
            try store.save([saved])
            try journal.start(.init(note: note, through: 1))
            // Make the checkpoint temporarily unreadable without corrupting its contents.
            let checkpoint = journal.directory.appendingPathComponent("progress.json")
            let backup = directory.appendingPathComponent("held.json")
            try files.moveItem(at: checkpoint, to: backup)
            try files.createDirectory(at: checkpoint, withIntermediateDirectories: false)
            let session = RecordingSession(store: store)
            XCTAssertEqual(session.notice?.kind, .history)
            XCTAssertFalse(session.invalidCheckpoint)
            do {
                try await session.clearHistory()
                XCTFail("Unreadable checkpoint should prevent deletion")
            } catch {}
            XCTAssertEqual(try store.load(), [saved])
            try files.removeItem(at: checkpoint)
            try files.moveItem(at: backup, to: checkpoint)
            try await session.clearHistory()
            XCTAssertTrue(try store.load().isEmpty)
            if note.id == saved.id {
                XCTAssertNil(try journal.restore())
            } else {
                XCTAssertEqual(try XCTUnwrap(journal.restore()).0.note, pending)
                await session.record(continuous: true)
                let recovered = try await waitForNote(session)
                XCTAssertEqual(recovered, pending)
                XCTAssertNil(try journal.restore())
            }
        }
    }

    @MainActor func testRecoveryRetriesUnreadableAudioBeforeAdvancingTheCheckpoint() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        let journal = RecordingJournal(store: store)
        let note = SavedTranscript(id: UUID(), created: Date(), text: "First", continuous: true)
        try journal.start(.init(note: note, through: 1))
        let part = NoteCapture.Section(audio: try exampleSpeech(), elapsed: 30, paragraph: true, continuous: true)
        let second = try XCTUnwrap(journal.enqueue(part, number: 2).file)
        _ = try journal.enqueue(part, number: 3)
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: second.path)
        XCTAssertThrowsError(try Data(contentsOf: second))
        let session = RecordingSession(store: store)
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while session.phase != .ready && ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.notice?.kind, .history)
        XCTAssertTrue(try store.load().isEmpty)
        let (progress, remaining) = try XCTUnwrap(journal.restore())
        XCTAssertEqual(progress.through, 1)
        XCTAssertEqual(remaining.map(\.number), [2, 3])

        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: second.path)
        await session.record(continuous: true)
        let recovered = try await waitForNote(session)
        XCTAssertEqual(recovered.text.components(separatedBy: "စစ်ကောင်စီ").count, 3)
        XCTAssertTrue(recovered.text.hasPrefix("First\n\nစစ်ကောင်စီ"))
        XCTAssertNil(try journal.restore())
    }

    @MainActor func testLiveNoteRetriesUnreadableBlockWithoutSavingPartialHistory() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        let journal = RecordingJournal(store: store)
        let session = RecordingSession(store: store)
        let sample = try exampleSpeech()
        let capture = NoteCapture(rate: sample.sampleRate, continuous: true, retention: .week)
        session.listen(to: capture)
        for _ in 0..<3 {
            XCTAssertFalse(capture.append(sample.mono, count: sample.mono.count))
            session.togglePause()
            session.togglePause()
        }
        defer { session.stop() }

        // The detached writer publishes independently. Block access to its
        // second file before yielding the main actor to the consumer.
        let second = journal.directory.appendingPathComponent("2.audio")
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !files.fileExists(atPath: second.path) && ContinuousClock.now < deadline { usleep(1_000) }
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: second.path)
        XCTAssertThrowsError(try Data(contentsOf: second))
        for attempt in 1...2 {
            if attempt == 2 { await session.record() }
            let finish = ContinuousClock.now.advanced(by: .seconds(30))
            while session.phase != .ready && ContinuousClock.now < finish {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTAssertEqual(session.phase, .ready)
            XCTAssertEqual(session.notice?.kind, .history)
            XCTAssertTrue(try store.load().isEmpty)
            let (progress, remaining) = try XCTUnwrap(journal.restore())
            XCTAssertEqual(progress.through, 1)
            XCTAssertEqual(remaining.map(\.number), [2, 3])
        }

        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: second.path)
        await session.record()
        let recovered = try await waitForNote(session)
        XCTAssertEqual(recovered.text.components(separatedBy: "စစ်ကောင်စီ").count, 4)
        XCTAssertEqual(recovered.recording?.paragraphs.count, 3)
        XCTAssertNotNil(recovered.recording?.expires)
        XCTAssertTrue(files.fileExists(atPath: store.recordingURL(recovered.id).path))
        XCTAssertTrue(recovered.continuous)
        XCTAssertEqual(recovered.duration, capture.elapsed)
        XCTAssertEqual(try store.load(), [recovered])
        XCTAssertNil(try journal.restore())
    }

    @MainActor func testFailedCleanupOfEmptyRecoveryReportsPendingAudio() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = TranscriptStore(directory: directory)
        let journal = RecordingJournal(store: store)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: journal.directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        try journal.start(.init(note: SavedTranscript(id: UUID(), created: Date(), text: "")))
        let audio = journal.directory.appendingPathComponent("1.audio")
        try Data("damaged".utf8).write(to: audio)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: journal.directory.path)
        let session = RecordingSession(store: store)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while session.phase != .ready && ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(session.phase, .ready)
        XCTAssertTrue(session.entries.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.path))
        XCTAssertEqual(session.notice?.kind, .history)

        // Losing the checkpoint while storage is unavailable must still block the next recording.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: journal.directory.path)
        try FileManager.default.removeItem(at: journal.directory.appendingPathComponent("progress.json"))
        await session.record(continuous: true)
        XCTAssertTrue(session.invalidCheckpoint)
        XCTAssertEqual(session.phase, .ready)
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.path))
    }

    func testRecoveryRejectsOversizedAudioBeforeDecoding() async throws {
        let files = FileManager.default
        let file = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: file) }
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 32 * 1024 * 1024)
        try handle.close()
        let item = RecordingJournal.Item(number: 1, file: file, memory: nil)
        do {
            _ = try await item.read()
            XCTFail("Oversized speech block was accepted")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadTooLarge)
        }
    }

    @MainActor func testCorruptAudioMetadataKeepsCheckpointAndLaterSpeech() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        let journal = RecordingJournal(store: store)
        let saved = SavedTranscript(id: UUID(), created: Date(), text: "First", continuous: true)
        try journal.start(.init(note: saved))
        let sample = try exampleSpeech()
        var bad = sample
        bad.skipStart = Int.max
        bad.skipEnd = 1
        _ = try journal.enqueue(.init(audio: bad, elapsed: 5, paragraph: false, continuous: true), number: 1)
        _ = try journal.enqueue(.init(audio: sample, elapsed: 10, paragraph: true, continuous: true), number: 2)
        let session = RecordingSession(store: store)
        let result = try await waitForNote(session)
        XCTAssertTrue(result.text.hasPrefix("First […] \n\nစစ်ကောင်စီ"))
        XCTAssertEqual(result.duration, 10)
        XCTAssertNil(try journal.restore())
        XCTAssertEqual(SavedTranscript.elapsed(.greatestFiniteMagnitude), "–")
    }
}

extension LongNoteTests {
    @MainActor func testInterruptionSavesCompletedContinuousSpeech() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = RecordingSession(store: TranscriptStore(directory: directory))
        let sample = try exampleSpeech()
        let capture = NoteCapture(rate: sample.sampleRate, continuous: true)
        session.listen(to: capture)
        XCTAssertFalse(capture.append(sample.mono, count: sample.mono.count))
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        let result = try await waitForNote(session)
        XCTAssertTrue(result.text.hasPrefix("စစ်ကောင်စီ"))
        XCTAssertTrue(result.continuous)
        XCTAssertEqual(session.notice?.kind, .history)
    }
}

extension LongNoteTests {
    @MainActor func testQuickOriginalAtHardwareRateAndCleanup() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        let session = RecordingSession(store: store)
        let samples = try exampleSpeech().mono.flatMap { [$0, $0, $0] }
        let capture = NoteCapture(rate: 48_000, retention: .forever)
        session.listen(to: capture)
        for start in stride(from: 0, to: samples.count, by: 1024) {
            let chunk = Array(samples[start..<min(samples.count, start + 1024)])
            _ = capture.append(chunk, count: chunk.count)
        }
        session.stop()
        let entry = try await waitForNote(session)
        let recording = try XCTUnwrap(entry.recording, session.notice?.text ?? "")
        XCTAssertNil(recording.expires)
        let url = store.recordingURL(entry.id)
        XCTAssertEqual(try AVAudioPlayer(contentsOf: url).duration, capture.elapsed, accuracy: 0.1)
        let missing = SavedTranscript(id: UUID(), created: Date(), text: "missing", recording: recording)
        let expired = SavedTranscript(id: UUID(), created: Date(), text: "expired",
                                      recording: .init(expires: .distantPast, sections: []))
        let other = SavedTranscript(id: UUID(), created: Date(), text: "other", recording: recording)
        let orphan = UUID()
        for id in [expired.id, other.id, orphan] { try FileManager.default.copyItem(at: url, to: store.recordingURL(id)) }
        try store.save([entry, expired, missing, other])
        let restored = RecordingSession(store: store)
        XCTAssertEqual(restored.entries.count, 4)
        XCTAssertNil(restored.entries[1].recording)
        XCTAssertNil(restored.entries[2].recording)
        for id in [expired.id, orphan] { XCTAssertFalse(FileManager.default.fileExists(atPath: store.recordingURL(id).path)) }
        restored.delete(entry)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.recordingURL(other.id).path))
        try await restored.clearHistory()
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: store.recordings.path).isEmpty)
    }

    @MainActor func testUnavailableRecordingDirectoryStillSavesAndRestoresText() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        try store.save([])
        try Data().write(to: store.recordings)
        let session = RecordingSession(store: store)
        let sample = try exampleSpeech()
        let capture = NoteCapture(rate: sample.sampleRate, retention: .month)
        session.listen(to: capture)
        _ = capture.append(sample.mono, count: sample.mono.count)
        session.stop()
        let note = try await waitForNote(session)
        XCTAssertNil(note.recording)
        XCTAssertFalse(note.text.isEmpty)
        XCTAssertEqual(session.notice?.kind, .history)
        XCTAssertEqual(RecordingSession(store: store).entries, [note])
    }

    @MainActor func testEditingRemovesOnlyTranslationsForDiscardedTranscriptBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        for shared in [false, true] {
            let original = SavedTranscript(id: UUID(), created: Date(), text: "Café",
                                           alternatives: [.init(model: .raj, text: shared ? "Café" : "အခြားစာ")])
            let request = NoteTranslationRequest(original, target: .japanese)
            var transient = NoteTranslationState()
            transient.unsaved[request.englishKey] = "Retry save"
            transient.failures[request.cacheKey] = .unavailable
            try store.save([original])
            let session = RecordingSession(store: store)
            try session.saveTranslation("Cached", for: request)
            try session.saveEdit("Cafe\u{301}", for: original)
            let updated = try XCTUnwrap(session.entries.first)
            let version = NoteTranslationState.Version(entry: updated)
            XCTAssertNotEqual(NoteTranslationState.Version(entry: original), version)
            transient.removeObsoleteResults(for: original, after: version)
            XCTAssertEqual(transient.unsaved[request.englishKey] != nil, shared)
            XCTAssertEqual(transient.failures[request.cacheKey] != nil, shared)
            XCTAssertEqual(updated.translations[request.cacheKey] != nil, shared)
            try session.saveTranslation("Stale", for: request)
            XCTAssertEqual(try store.load().first?.translations, updated.translations)
            XCTAssertThrowsError(try session.saveEdit("Stale edit", for: original))
        }
    }

    func testTranscriptMigrationAndPagedSearch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        try FileManager.default.createDirectory(at: store.recordings, withIntermediateDirectories: true)
        let now = Date(timeIntervalSinceReferenceDate: 10000)
        var notes = (0..<TranscriptStore.pageSize).map {
            SavedTranscript(id: UUID(), created: now, text: "Recent \($0)")
        }
        let old = SavedTranscript(id: UUID(), created: now.addingTimeInterval(-1), text: "Original",
                                  alternatives: [.init(model: .raj, text: "မှတ်စု၁၂Ab%_")], selectedModel: .raj,
                                  translations: ["en": "Note"], duration: 42, continuous: true,
                                  recording: .init(expires: nil, sections: []))
        notes.append(old)
        try Data([1]).write(to: store.recordingURL(old.id))
        try JSONEncoder().encode(notes).write(to: store.file)

        var catalog = try store.catalog()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file.path))
        XCTAssertEqual(catalog.dates.count, notes.count)
        XCTAssertEqual(catalog.continuous, [old.id])
        try store.reconcileRecordings(&catalog)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.recordingURL(old.id).path))
        let first = try store.page()
        XCTAssertTrue(first.hasMore)
        XCTAssertEqual(first.notes, Array(notes.dropLast()))
        let last = try store.page(.init(page: 1))
        XCTAssertFalse(last.hasMore)
        XCTAssertEqual(last.notes, [old])

        let day = DateInterval(start: old.created, end: now)
        for term in ["စု12ab%_", "႑႒", "  AB%_  "] {
            XCTAssertEqual(try store.page(.init(text: term, continuous: true, recorded: true, day: day)).notes, [old])
        }
        XCTAssertTrue(try store.page(.init(text: "Original")).notes.isEmpty)
        XCTAssertTrue(try store.page(.init(text: "Recent", day: day)).notes.isEmpty)
        _ = try store.update(old.id) { $0.selectedModel = nil }
        XCTAssertTrue(try store.page(.init(text: "%_")).notes.isEmpty)
        XCTAssertEqual(try store.page(.init(text: "original")).notes.first?.translations, old.translations)
        try store.detachAudio([old.id])
        XCTAssertTrue(try store.page(.init(recorded: true)).notes.isEmpty)
        try store.delete(old.id)
        XCTAssertFalse(try store.page().hasMore)
        XCTAssertEqual(try store.load(), first.notes)
    }

    func testFailedTranscriptMigrationPreservesSourceForRetry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let note = SavedTranscript(id: UUID(), created: Date(), text: "Keep this")
        for invalid in [Data("[".utf8), try JSONEncoder().encode([note, note])] {
            try invalid.write(to: store.file)
            XCTAssertThrowsError(try store.catalog())
            XCTAssertEqual(try Data(contentsOf: store.file), invalid)
        }
        try JSONEncoder().encode([note]).write(to: store.file)
        XCTAssertEqual(try store.load(), [note])

        // Recreate both interruption windows around retirement of the JSON file.
        func interruptCleanup() throws {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_open(store.database.path, &db), SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(db, "PRAGMA user_version=1", nil, nil, nil), SQLITE_OK)
        }
        try interruptCleanup()
        try JSONEncoder().encode([note]).write(to: store.file)
        XCTAssertEqual(try store.load(), [note])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file.path))
        try interruptCleanup()
        XCTAssertEqual(try store.load(), [note])
        try store.delete(note.id)
        XCTAssertTrue(try TranscriptStore(directory: directory).load().isEmpty)
    }

    @MainActor func testSavedRecordingOnHiddenPageSurvivesLaunchAndClearsWithHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptStore(directory: directory)
        try FileManager.default.createDirectory(at: store.recordings, withIntermediateDirectories: true)
        let old = SavedTranscript(id: UUID(), created: .distantPast, text: "Older",
                                  recording: .init(expires: nil, sections: []))
        let expired = SavedTranscript(id: UUID(), created: .distantPast, text: "Expired",
                                      recording: .init(expires: .distantPast, sections: []))
        try Data([1]).write(to: store.recordingURL(old.id))
        try Data([2]).write(to: store.recordingURL(expired.id))
        try store.save((0..<TranscriptStore.pageSize).map {
            SavedTranscript(id: UUID(), created: Date(), text: "Recent \($0)")
        } + [old, expired])
        // A recorded-only search must also work before startup cleanup.
        XCTAssertEqual(try store.page(.init(recorded: true)).notes, [old])
        XCTAssertEqual(try store.page(.init(page: 1)).notes, [old, expired])
        let session = RecordingSession(store: store)
        XCTAssertNil(session.notice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.recordingURL(expired.id).path))
        XCTAssertTrue(session.hasOlderNotes)
        XCTAssertFalse(session.entries.contains(old))
        try await session.showPage(.init(recorded: true))
        XCTAssertEqual(session.entries, [old])
        try session.saveEdit("Edited", for: old)
        try await session.showPage(.init())
        XCTAssertFalse(session.entries.contains { $0.id == old.id })
        XCTAssertEqual(try store.page(.init(text: "edited")).notes.first?.id, old.id)
        try await session.clearHistory()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.recordingURL(old.id).path))
        XCTAssertTrue(try store.load().isEmpty)
    }

    @MainActor func testDamagedSectionTimingDoesNotHideHistoryOrDiscardAudio() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "htet-myat", withExtension: "m4a", subdirectory: "voices"))
        let id = UUID()
        let other = UUID()
        let expiry = Date().addingTimeInterval(86_400)
        for invalid in [#"{"start":0,"paragraph":true}"#, #"{"start":2,"end":1,"paragraph":true}"#] {
            let store = TranscriptStore(directory: directory.appendingPathComponent(UUID().uuidString))
            try FileManager.default.createDirectory(at: store.recordings, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: sample, to: store.recordingURL(id))
            let json = """
            [{"id":"\(id)","created":2,"text":"First","recording":{"expires":\(expiry.timeIntervalSinceReferenceDate),
              "sections":[{"start":0,"end":1,"paragraph":true},\(invalid)]}},
             {"id":"\(other)","created":1,"text":"Second","recording":{"expires":"invalid"}}]
            """
            try Data(json.utf8).write(to: store.file)
            let session = RecordingSession(store: store)
            XCTAssertEqual(session.entries.map(\.text), ["First", "Second"])
            XCTAssertNil(session.entries.last?.recording)
            let entry = try XCTUnwrap(session.entries.first)
            let recording = try XCTUnwrap(entry.recording)
            XCTAssertEqual(recording.expires, expiry)
            XCTAssertTrue(recording.sections.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.recordingURL(id).path))
            try session.saveEdit("Updated", for: entry)
            XCTAssertEqual(try store.load().first?.recording, recording)
        }
    }
}
