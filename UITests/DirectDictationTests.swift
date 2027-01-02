import UIKit
import WebKit
import XCTest
import os
import Translation
import struct SwiftUI.Binding

@MainActor
private final class DictationCaptureFixture: DictationAudioCapture {
    var onStarted: ((Double) -> Void)?
    var onAudio: ((Data, Float) -> Void)?
    var onInterrupted: ((String) -> Void)?
    var onFailed: ((String) -> Void)?
    var stopped = true
    func attach(to hostView: UIView) {}
    func detach() { stop() }
    func start(in hostView: UIView) { stopped = false; onStarted?(48_000) }
    func stop() { stopped = true }
    func speech() { onAudio?(Array(repeating: Int16(2_000), count: 16_000).withUnsafeBytes { Data($0) }, 0.06) }
}

final class DirectDictationTests: XCTestCase {
    @MainActor func testMemoryRecoveryDetachesIdleWebKitAndPreservesActiveCapture() async {
        let capture = WebAudioCapture()
        var unloads = 0
        let voice = LocalDictation(capture: capture, microphoneAllowed: { true }, unload: { unloads += 1 })
        let host = UIView()
        voice.reattachIfCapturing(in: host)
        XCTAssertFalse(capture.isAttached)
        capture.attach(to: host)
        XCTAssertTrue(capture.isAttached)
        await voice.releaseIfIdle()
        XCTAssertFalse(capture.isAttached)
        XCTAssertEqual(unloads, 1)
        voice.start(in: host, phrase: UUID())
        defer { voice.tearDown() }
        let nextHost = UIView()
        voice.reattachIfCapturing(in: nextHost)
        XCTAssertTrue(host.subviews.isEmpty)
        await voice.releaseIfIdle()
        XCTAssertTrue(capture.isAttached)
        XCTAssertNotEqual(voice.phase, .idle)
        XCTAssertEqual(unloads, 1)
    }

    @MainActor func testSessionRetainsCompletionWithoutAKeyboardController() async {
        let capture = DictationCaptureFixture()
        let voice = LocalDictation(capture: capture, microphoneAllowed: { true },
                                  transcribe: { _, _ in ["စာ"] }, unload: {})
        let session = DirectDictationSession(voice: voice)
        let context = HostContext(document: UUID(), before: "", after: "", selection: nil)
        let id = session.result.begin(at: context)
        let finished = expectation(description: "session completed without a view callback")
        session.onChange = { if voice.phase == .idle { finished.fulfill() } }
        voice.start(in: UIView(), phrase: id)
        capture.speech()
        session.result.observe(context, eligible: false)
        voice.finish()
        await fulfillment(of: [finished], timeout: 3)
        await voice.releaseIfIdle()
        XCTAssertNil(session.result.take(id, at: context, eligible: true, automatically: true))
        XCTAssertEqual(session.result.take(id, at: context, eligible: true), "စာ")
    }

    @MainActor func testCaptureFinishesWithItsPhraseIdentityAndReleasesTheMicrophone() async {
        let capture = DictationCaptureFixture()
        let dictation = LocalDictation(capture: capture, microphoneAllowed: { true },
            transcribe: { utterance, _ in
                XCTAssertEqual(utterance.mono.count, 43_200)
                XCTAssertEqual(utterance.sampleRate, 16_000)
                return ["မြန်မာ", "စာ"]
            }, unload: {})
        let phrase = UUID()
        let finished = expectation(description: "phrase recognized")
        dictation.onText = { id, text in
            XCTAssertEqual(id, phrase)
            XCTAssertEqual(text, "မြန်မာစာ")
            finished.fulfill()
        }
        dictation.start(in: UIView(), phrase: phrase)
        XCTAssertEqual(dictation.phase, .recording)
        capture.speech()
        capture.onAudio?(Data(count: 51_200), 0)
        XCTAssertFalse(capture.stopped)
        capture.onAudio?(Data(count: 3_200), 0)
        XCTAssertTrue(capture.stopped)
        await fulfillment(of: [finished], timeout: 3)
        XCTAssertEqual(dictation.phase, .idle)
    }

    @MainActor func testInterruptionAndPermissionFailureReleaseCapture() {
        let capture = DictationCaptureFixture()
        var failures = 0
        let dictation = LocalDictation(capture: capture, microphoneAllowed: { true },
                                      transcribe: { _, _ in XCTFail("No inference after interruption"); return [] }, unload: {})
        dictation.onFailure = { _, _ in failures += 1 }
        dictation.start(in: UIView(), phrase: UUID())
        capture.onInterrupted?("track-ended")
        XCTAssertTrue(capture.stopped)
        XCTAssertEqual(dictation.phase, .idle)
        XCTAssertEqual(failures, 1)
        let denied = LocalDictation(capture: capture, microphoneAllowed: { false }, unload: {})
        denied.onFailure = { _, _ in failures += 1 }
        denied.start(in: UIView(), phrase: UUID())
        XCTAssertTrue(capture.stopped)
        XCTAssertEqual(denied.phase, .idle)
        XCTAssertEqual(failures, 2)
    }

    @MainActor func testCancelDuringPhaseChangeCannotStartCaptureOrSendTheOldAudio() async {
        let capture = DictationCaptureFixture()
        let voice = LocalDictation(capture: capture, microphoneAllowed: { true },
                                   transcribe: { _, _ in XCTFail("Cancelled input"); return [] }, unload: {})
        voice.onChange = { [weak voice] in
            if voice?.phase == .starting { voice?.cancel() }
        }
        voice.start(in: UIView(), phrase: UUID())
        XCTAssertTrue(capture.stopped)
        XCTAssertEqual(voice.phase, .idle)

        // A field change can cancel the old action while its status is being displayed.
        // The next request must never see the previous microphone buffer.
        let upload = expectation(description: "old audio reached the new recognizer")
        upload.isInverted = true
        let next = UUID()
        voice.onChange = { [weak voice] in
            guard let voice, voice.phase == .transcribing else { return }
            voice.cancel()
            voice.start(in: UIView(), phrase: next) { _ in
                upload.fulfill()
                return "unexpected"
            }
        }
        voice.start(in: UIView(), phrase: UUID())
        capture.speech()
        voice.finish()
        await fulfillment(of: [upload], timeout: 0.5)
        XCTAssertEqual(voice.phraseID, next)
        XCTAssertEqual(voice.phase, .recording)
        voice.cancel()
    }

    @MainActor func testCanceledInferenceCannotDeliverIntoANewerPhrase() async {
        let capture = DictationCaptureFixture()
        let started = expectation(description: "first inference started")
        let finished = expectation(description: "new phrase delivered")
        let stale = expectation(description: "old phrase must not be delivered")
        stale.isInverted = true
        var release: CheckedContinuation<[String], Never>?
        var calls = 0
        let dictation = LocalDictation(capture: capture, microphoneAllowed: { true }, transcribe: { _, _ in
            calls += 1
            if calls == 1 {
                return await withCheckedContinuation { continuation in
                    release = continuation
                    started.fulfill()
                }
            }
            return ["new"]
        }, unload: {})
        let old = UUID(), new = UUID()
        dictation.onText = { id, text in
            if id == old { stale.fulfill() }
            else { XCTAssertEqual(id, new); XCTAssertEqual(text, "new"); finished.fulfill() }
        }
        dictation.start(in: UIView(), phrase: old)
        capture.speech()
        dictation.finish()
        await fulfillment(of: [started], timeout: 3)
        dictation.cancel()
        dictation.start(in: UIView(), phrase: new)
        capture.speech()
        dictation.finish()
        release?.resume(returning: ["old"])
        await fulfillment(of: [finished, stale], timeout: 0.5)
        XCTAssertEqual(dictation.phase, .idle)
    }

    @MainActor func testWebKitMessagesRejectOldRecordingTokensAndMalformedAudio() {
        let capture = WebAudioCapture()
        defer { capture.detach() }
        var audioCount = 0, interruptions = 0, starts = 0
        capture.onAudio = { data, _ in XCTAssertEqual(data, Data([1, 0])); audioCount += 1 }
        capture.onInterrupted = { _ in interruptions += 1 }
        capture.onStarted = { _ in starts += 1 }
        let host = UIView()
        capture.start(in: host)
        guard let first = host.subviews.first as? WKWebView else { return XCTFail("Missing capture view") }
        let audio = Data([1, 0]).base64EncodedString()
        capture.handleMessage(["type": "started", "token": 1, "sampleRate": Double.greatestFiniteMagnitude], from: first)
        capture.handleMessage(["type": "started", "token": 1, "sampleRate": 48_000], from: first)
        XCTAssertEqual(starts, 1)
        for invalid in ["invalid!", "", Data([1]).base64EncodedString(), Data([1, 0, 1]).base64EncodedString()] {
            capture.handleMessage(["type": "audio", "token": 1, "data": invalid], from: first)
        }
        for token in [NSNumber(value: true), NSNumber(value: 1.5)] {
            capture.handleMessage(["type": "audio", "token": token, "data": audio], from: first)
        }
        capture.handleMessage(["type": "audio", "token": 1, "data": audio, "rms": Double.infinity], from: first)
        capture.handleMessage(["type": "audio", "token": 1, "data": audio], from: first)
        capture.stop()
        capture.detach()
        capture.start(in: host)
        guard let second = host.subviews.first as? WKWebView else { return XCTFail("Missing replacement view") }
        capture.handleMessage(["type": "interrupted", "token": 2], from: first)
        capture.webViewWebContentProcessDidTerminate(first)
        XCTAssertEqual(interruptions, 0)
        capture.handleMessage(["type": "interrupted", "token": 1], from: second)
        capture.handleMessage(["type": "audio", "token": 1, "data": audio], from: second)
        capture.handleMessage(["type": "interrupted", "token": 2], from: second)
        XCTAssertEqual(audioCount, 1)
        XCTAssertEqual(interruptions, 1)
    }

    func testQuantizedModelLoadsAndUnloadsAcrossShortAndMaximumLengthInputs() async throws {
        let transcriber = Transcriber(bundle: Bundle(for: Self.self))
        // The keyboard caps phrases at 15 seconds and MSpeech Lite allows 20.
        for seconds in [1, 15, 20, 1] {
            do {
                _ = try await transcriber.syllables(in: Utterance(mono: Array(repeating: 0, count: seconds * 16_000),
                                                                 sampleRate: 16_000))
                XCTFail("Silence should not produce a transcript")
            } catch let problem as SpeechProblem {
                // Distinguish successful inference with blank output from missing assets or invalid input.
                XCTAssertEqual(problem.message, SpeechProblem.noTranscript.message)
            }
        }
    }
}

@MainActor private func descendants(_ view: UIView) -> [UIView] {
    [view] + view.subviews.flatMap { descendants($0) }
}

@MainActor private func styleButton(_ name: String, in panel: WorkspacePanel) throws -> UIButton {
    try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "refine." + name } as? UIButton)
}

@MainActor private func actions(_ button: UIButton) -> [UIAction] {
    (button.menu?.children.compactMap { $0 as? UIMenu } ?? []).flatMap { $0.children.compactMap { $0 as? UIAction } }
}

@MainActor private func chooseLanguage(_ id: String, in panel: WorkspacePanel) throws {
    let picker = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "translationLanguage" } as? UIButton)
    let target = try XCTUnwrap(picker.menu?.children.compactMap { $0 as? UIAction }
        .first { $0.identifier.rawValue == "language." + id })
    picker.sendAction(target)
}

final class DirectTranslationTests: XCTestCase {
    @MainActor func testSuggestRepliesRequiresAChoiceAndKeepsTheOriginal() async throws {
        let panel = WorkspacePanel(online: true, fullAccess: true, microphone: true, canInsert: true,
                                   proEnabled: { true }, current: { true }, close: {})
        defer { panel.retire() }
        panel.frame = CGRect(x: 0, y: 0, width: 320, height: 230)
        panel.begin(TranslationField(anchor: ProTestField().context))
        func button(_ id: String) -> UIButton? {
            descendants(panel).first { $0.accessibilityIdentifier == id } as? UIButton
        }
        let more = try XCTUnwrap(button("workspaceMore"))
        func reply() throws -> UIAction {
            try XCTUnwrap(actions(more).first { $0.identifier.rawValue == "quickReply" })
        }
        let first = try reply()
        let preview = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        let choices = ["မင်္ဂလာပါ။\nကျွန်တော်တို့ အဆင်ပြေပါတယ်။", "See you soon 👋", "Later?"]
        var requests = [ProRequest](), inserted = [String]()
        panel.writingPreference = { $0.rawValue }
        panel.insertText = { inserted.append($0) }
        panel.process = { request in
            requests.append(request)
            return ProReply(replies: choices)
        }
        panel.paste(itemProviders: [NSItemProvider(object: "Hey!" as NSString)])
        for _ in 0..<80 where preview.text != "Hey!" { try await Task.sleep(for: .milliseconds(10)) }
        more.sendAction(first)
        await Task.yield()
        XCTAssertTrue(requests.isEmpty)
        for attempt in 1...5 {
            switch attempt {
            case 2:
                let selector = try XCTUnwrap(button("replyRelationship"))
                let items = selector.menu?.children.compactMap { $0 as? UIAction } ?? []
                selector.sendAction(try XCTUnwrap(items.first { $0.title == "Auto" }))
                XCTAssertEqual(requests.count, 1)
                selector.sendAction(try XCTUnwrap(items.first { $0.title == "Colleague" }))
            case 3: try XCTUnwrap(button("replyRefresh")).sendActions(for: .touchUpInside)
            case 5:
                panel.paste(itemProviders: [NSItemProvider(object: "Another message" as NSString)])
                for _ in 0..<80 where preview.text != "Another message" { try await Task.sleep(for: .milliseconds(10)) }
                more.sendAction(try reply())
            default: more.sendAction(try reply())
            }
            for _ in 0..<80 where button("reply.0") == nil { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(requests.count, attempt)
            let colleague = (2...4).contains(attempt)
            let incoming = attempt == 5 ? "Another message" : "Hey!"
            XCTAssertEqual(requests.last?.style, colleague ? "Quick Reply: Colleague" : "Quick Reply")
            XCTAssertEqual(button("replyRelationship")?.accessibilityValue, colleague ? "Colleague" : "Auto")
            XCTAssertEqual(requests.last?.preference, "reply")
            XCTAssertEqual(requests.last?.draft, incoming)
            XCTAssertNil(requests.last?.audio)
            XCTAssertTrue(inserted.isEmpty)
            XCTAssertEqual(preview.text, incoming)
            panel.layoutIfNeeded()
            let option = try XCTUnwrap(button("reply.0"))
            XCTAssertEqual(option.accessibilityLabel, choices[0])
            XCTAssertGreaterThan(option.bounds.height, 44)
            if #available(iOS 17, *) {
                let label = try XCTUnwrap(option.subviews.compactMap { $0 as? UILabel }.first { $0.text == choices[0] })
                let original = label.font.pointSize
                panel.traitOverrides.preferredContentSizeCategory = .accessibilityLarge
                panel.updateTraitsIfNeeded()
                panel.layoutIfNeeded()
                XCTAssertGreaterThan(label.font.pointSize, original)
                XCTAssertEqual(label.text, choices[0])
                XCTAssertGreaterThan(label.frame.minY, 0)
                XCTAssertLessThan(label.frame.maxY, option.bounds.maxY)
                XCTAssertGreaterThanOrEqual(label.bounds.height + 1, label.sizeThatFits(
                    CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height)
                panel.traitOverrides.preferredContentSizeCategory = .large
                panel.updateTraitsIfNeeded()
            }
            if attempt == 3 || attempt == 4 {
                try XCTUnwrap(button("replyBack")).sendActions(for: .touchUpInside)
                option.sendActions(for: .touchUpInside)
            } else if attempt == 5 {
                try XCTUnwrap(button("reply.1")).sendActions(for: .touchUpInside)
            }
        }
        XCTAssertTrue(inserted.isEmpty)
        XCTAssertEqual(preview.text, choices[1])
        try XCTUnwrap(button("proInsert")).sendActions(for: .touchUpInside)
        XCTAssertEqual(inserted, [choices[1]])
    }

    @MainActor func testReplyShortcutRequiresExplicitPasteOrAWholeDraftAndAChoice() async throws {
        for count in [0, 199, 200, 201] {
            var closed = false
            let panel = WorkspacePanel(online: true, fullAccess: true, microphone: false, canInsert: true,
                                       proEnabled: { true }, current: { true }, close: { closed = true })
            defer { panel.retire() }
            panel.frame = CGRect(x: 0, y: 0, width: 320, height: 218)
            func button(_ id: String) -> UIButton? {
                descendants(panel).first { $0.accessibilityIdentifier == id } as? UIButton
            }
            var reads = 0, requests = [ProRequest](), inserted = [String](), replaced = [String]()
            let message = count == 0 ? "Coming?" : String(repeating: "ကျောင်း", count: count)
            let anchor = HostContext(document: UUID(), before: message, after: "", selection: nil)
            panel.shortcutPasteItems = {
                reads += 1
                if reads == 1 { return [] }
                return [NSItemProvider(object: message as NSString)]
            }
            panel.process = { request in
                requests.append(request)
                return ProReply(replies: ["Yes!", "No", "Later"])
            }
            panel.insertText = { inserted.append($0) }
            panel.applyField = { value, source, action in
                XCTAssertEqual(source.anchor, anchor)
                XCTAssertEqual(action, .replace)
                replaced.append(value)
            }
            panel.begin(count == 0 ? nil : TranslationField(anchor: anchor), opening: .suggestReplies)
            XCTAssertEqual(reads, 0)
            if count == 0 {
                panel.layoutIfNeeded()
                let stale = try XCTUnwrap(button("pasteAndSuggest"))
                let header = try XCTUnwrap(descendants(panel).first {
                    $0 is UILabel && $0.accessibilityTraits.contains(.header) && $0.superview === panel.subviews.last
                })
                XCTAssertTrue(panel.bounds.contains(header.convert(header.bounds, to: panel)))
                XCTAssertGreaterThanOrEqual(stale.bounds.height, 44)
                XCTAssertLessThan(stale.bounds.width, panel.bounds.width * 0.9)
                stale.sendActions(for: .touchUpInside)
                stale.sendActions(for: .touchUpInside)
                XCTAssertEqual(reads, 1)
                XCTAssertTrue(requests.isEmpty)
                try XCTUnwrap(button("pasteAndSuggest")).sendActions(for: .touchUpInside)
            }
            for _ in 0..<80 where button("reply.0") == nil { try await Task.sleep(for: .milliseconds(10)) }
            try XCTUnwrap(button("replyRefresh")).sendActions(for: .touchUpInside)
            for _ in 0..<80 where button("reply.0") == nil { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(requests.compactMap { $0.draft }, [message, message])
            XCTAssertEqual(reads, count == 0 ? 2 : 0)
            XCTAssertTrue(inserted.isEmpty && replaced.isEmpty)
            if count == 199 {
                let close = try XCTUnwrap(button("replyBack"))
                XCTAssertEqual(close.accessibilityLabel, "Close")
                close.sendActions(for: .touchUpInside)
                XCTAssertTrue(closed)
                XCTAssertTrue(inserted.isEmpty && replaced.isEmpty)
                continue
            }
            try XCTUnwrap(button("reply.0")).sendActions(for: .touchUpInside)
            XCTAssertEqual(inserted, count == 0 ? ["Yes!"] : [])
            XCTAssertEqual(replaced, count == 200 ? ["Yes!"] : [])
            if count > 200 {
                try XCTUnwrap(button("proInsert")).sendActions(for: .touchUpInside)
                XCTAssertNotNil(button("workspaceBack"))
            }
        }
    }

    @MainActor func testSuggestRepliesWithoutInsertionKeepsTheChoiceLocalAndUndoable() async throws {
        let panel = WorkspacePanel(online: true, fullAccess: true, microphone: true, canInsert: false,
                                   proEnabled: { true }, current: { true }, close: {})
        defer { panel.retire() }
        panel.begin(nil)
        panel.insertText = { _ in XCTFail("A reply must not overwrite a selection") }
        panel.applyField = { _, _, _ in XCTFail("A reply cannot replace the original draft") }
        panel.process = { _ in ProReply(replies: ["Yes!", "Next time?", "What time?"]) }
        func button(_ id: String) -> UIButton? {
            descendants(panel).first { $0.accessibilityIdentifier == id } as? UIButton
        }
        let preview = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        let message = "Free tonight?"
        panel.paste(itemProviders: [NSItemProvider(object: message as NSString)])
        for _ in 0..<80 where preview.text != message { try await Task.sleep(for: .milliseconds(10)) }
        let more = try XCTUnwrap(button("workspaceMore"))
        more.sendAction(try XCTUnwrap(actions(more).first { $0.identifier.rawValue == "quickReply" }))
        for _ in 0..<80 where button("reply.0") == nil { try await Task.sleep(for: .milliseconds(10)) }
        try XCTUnwrap(button("reply.0")).sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, "Yes!")
        XCTAssertTrue(try XCTUnwrap(button("proCopy")).isEnabled)
        XCTAssertFalse(try XCTUnwrap(button("proInsert")).isEnabled)
        try XCTUnwrap(button("workspaceUndo")).sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, message)
    }

    func testQuickPasteWindowExpiresAndDismissalSurvivesReopening() {
        let suite = "QuickPaste-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var offer = QuickPasteWindow(defaults: defaults)
        let now = Date()
        offer.observe(2, now: now)
        XCTAssertEqual(offer.remaining(for: 2, at: now), 60)
        offer.observe(2, now: now.addingTimeInterval(50))
        XCTAssertEqual(offer.remaining(for: 2, at: now.addingTimeInterval(60)), 0)
        offer.observe(3, now: now)
        offer.dismiss(3)
        offer.observe(3, now: now)
        XCTAssertEqual(offer.remaining(for: 3, at: now), 0)
        offer.observe(4, now: now)
        offer.dismiss(3) // An outgoing host's timer must not dismiss the new copy.
        XCTAssertEqual(offer.remaining(for: 3, at: now), 0)
        let other = QuickPasteWindow(defaults: defaults)
        other.enabled = false
        XCTAssertEqual(offer.remaining(for: 4, at: now), 0)
        other.enabled = true
        XCTAssertEqual(offer.remaining(for: 4, at: now), 60)
    }

    @MainActor func testSwitchingModeKeepsThePreviewAndSendsNothing() async throws {
        let field = ProTestField(), mic = DictationCaptureFixture()
        let panel = WorkspacePanel(online: true, fullAccess: true, microphone: true, canInsert: true,
                                   proEnabled: { true }, current: { true }, capture: mic, close: {})
        defer { panel.retire() }
        var requests = 0
        panel.process = { _ in requests += 1; return ProReply(text: "Revised text") }
        panel.begin(TranslationField(anchor: field.context))
        func control(_ name: String) throws -> UIControl {
            try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == name } as? UIControl)
        }
        let mode = try control("workspaceMode"), continuous = try control("proContinuous")
        let refine = try XCTUnwrap(control("proRefine") as? UIButton)
        let preview = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        let text = preview.text
        XCTAssertEqual(mode.accessibilityLabel, "Pro Mode")
        refine.sendActions(for: .touchUpInside)
        let stale = try styleButton("Natural", in: panel)
        try control("refineBack").sendActions(for: .touchUpInside)
        mode.sendActions(for: .touchUpInside)
        XCTAssertEqual(mode.accessibilityLabel, "Offline Mode")
        XCTAssertEqual(preview.text, text)
        XCTAssertTrue(continuous.isHidden)
        XCTAssertNil(refine.menu)
        XCTAssertFalse(try control("workspaceTranslate").accessibilityLabel?.contains("online") == true)
        // A Pro menu left open from before the switch must not send the draft.
        stale.sendActions(for: .touchUpInside)
        await Task.yield()
        XCTAssertEqual(requests, 0)
        mode.sendActions(for: .touchUpInside)
        XCTAssertFalse(continuous.isHidden)
        continuous.sendActions(for: .touchUpInside)
        XCTAssertFalse(mode.isUserInteractionEnabled, "Recording keeps its mode.")
        mode.sendActions(for: .touchUpInside)
        XCTAssertEqual(mode.accessibilityLabel, "Pro Mode")
        continuous.sendActions(for: .touchUpInside)
        refine.sendActions(for: .touchUpInside)
        try styleButton("Natural", in: panel).sendActions(for: .touchUpInside)
        for _ in 0..<80 where preview.text == text { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(preview.text, "Revised text")
        let tools = try XCTUnwrap(control("workspaceMore") as? UIButton)
        let restore = try XCTUnwrap(actions(tools)
            .first { $0.identifier.rawValue == "workspaceRestore" })
        tools.sendAction(restore)
        XCTAssertEqual(preview.text, text)
        try control("workspaceUndo").sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, "Revised text")
        XCTAssertEqual(requests, 1)
        panel.process = { _ in requests += 1; throw URLError(.notConnectedToInternet) }
        try control("workspaceTranslate").sendActions(for: .touchUpInside)
        for _ in 0..<80 where !mode.isUserInteractionEnabled { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(mode.accessibilityLabel, "Pro Mode")
        mode.sendActions(for: .touchUpInside)
        XCTAssertEqual(mode.accessibilityLabel, "Offline Mode")
        XCTAssertEqual(preview.text, "Revised text")
        mode.sendActions(for: .touchUpInside)
        XCTAssertEqual(requests, 2)
        panel.process = { _ in throw ProConnection.Failure.enrollment }
        refine.sendActions(for: .touchUpInside)
        try styleButton("Natural", in: panel).sendActions(for: .touchUpInside)
        for _ in 0..<80 where panel.online { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(mode.accessibilityLabel, "Offline Mode")
        XCTAssertFalse(mode.isUserInteractionEnabled)
        XCTAssertTrue(continuous.isHidden)
        let local = actions(tools)
        XCTAssertEqual(local.map { $0.identifier.rawValue }, ["workspaceRestore", "proClear"])
        tools.sendAction(restore)
        XCTAssertEqual(preview.text, "Revised text")
        tools.sendAction(try XCTUnwrap(local.first))
        XCTAssertEqual(preview.text, text)
        XCTAssertFalse(refine.isEnabled)
        try control("workspaceUndo").sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, "Revised text")
        try control("workspaceUndo").sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, text)
        XCTAssertTrue(try control("workspaceTranslate").isEnabled)
        mode.sendActions(for: .touchUpInside)
        XCTAssertFalse(panel.online)
    }

    @MainActor func testWorkspaceShortcutsUseOnlyTheVerifiedOpeningDraft() async throws {
        let field = TranslationField(anchor: HostContext(document: UUID(), before: "Hello", after: "", selection: nil))
        for action in [WorkspacePanel.Opening.refine, .translate] {
            let panel = WorkspacePanel(online: true, fullAccess: true, microphone: false, canInsert: true,
                                       proEnabled: { true }, current: { true }, close: {})
            defer { panel.retire() }
            var requests = [ProRequest]()
            var applied = [String]()
            panel.applyField = { result, original, action in
                XCTAssertEqual(original.anchor, field.anchor)
                XCTAssertEqual(action, .replace)
                applied.append(result)
            }
            panel.writingPreference = { $0.rawValue }
            panel.process = { request in
                requests.append(request)
                return ProReply(text: "Revised")
            }
            panel.frame = CGRect(x: 0, y: 0, width: 320, height: 218)
            panel.prepareForDraft(opening: action)
            if action == .refine {
                let short = try styleButton("Shorter", in: panel)
                let funny = try styleButton("Funny", in: panel)
                for size in [CGSize(width: 320, height: 218), CGSize(width: 740, height: 180)] {
                    panel.frame.size = size
                    panel.layoutIfNeeded()
                    let first = short.convert(short.bounds, to: panel)
                    let second = funny.convert(funny.bounds, to: panel)
                    XCTAssertGreaterThanOrEqual(second.height, 44)
                    XCTAssertTrue(panel.bounds.contains(second))
                    XCTAssertEqual(first.midY, second.midY, accuracy: 1)
                    XCTAssertLessThan(first.maxX, second.minX)
                }
                let proofread = try styleButton("Proofread", in: panel)
                XCTAssertNotNil(proofread.configuration?.image)
                proofread.sendActions(for: .touchUpInside)
            }
            XCTAssertTrue(requests.isEmpty)
            panel.begin(field, opening: action)
            for _ in 0..<80 where requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(requests.count, 1)
            XCTAssertEqual(requests.first?.preference, action == .refine ? "refine" : "translate")
            XCTAssertEqual(requests.first?.draft, field.source)
            XCTAssertEqual(requests.first?.style, action == .refine ? "Proofread" : "မြန်မာ")
            if action == .translate {
                XCTAssertTrue(applied.isEmpty)
                try chooseLanguage("th", in: panel)
                for _ in 0..<80 where requests.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertEqual(requests.last?.draft, field.source)
                XCTAssertEqual(requests.last?.style, "Thai")
                XCTAssertTrue(applied.isEmpty)
                let apply = descendants(panel).first { $0.accessibilityIdentifier == "proInsert" }
                try XCTUnwrap(apply as? UIButton).sendActions(for: .touchUpInside)
            }
            XCTAssertEqual(applied, ["Revised"])
        }
    }

    @MainActor func testProofreadKeepsLongDraftAndReportsLimits() async throws {
        let text = String(repeating: "ကျောင်း\n", count: 1_500)
        XCTAssertNotNil(ReadingLimit.pro.count(text))
        XCTAssertGreaterThan(text.unicodeScalars.count, ProConnection.maximumScalars)
        let anchor = HostContext(document: UUID(), before: text, after: "", selection: nil)
        for early in [true, false] {
            let panel = WorkspacePanel(online: true, fullAccess: true, microphone: false, canInsert: true,
                                       proEnabled: { true }, current: { true }, close: { XCTFail("Dismissed draft") })
            defer { panel.retire() }
            panel.process = { _ in XCTFail("Sent oversized draft"); return ProReply(text: "Unexpected") }
            panel.frame = CGRect(x: 0, y: 0, width: 320, height: 245)
            panel.prepareForDraft(opening: .refine)
            func finishRead() {
                panel.finishDraftRead(.selected(text), at: anchor, fullyVisible: true, limit: .pro, opening: .refine)
            }
            if !early { finishRead() }
            try styleButton("Proofread", in: panel).sendActions(for: .touchUpInside)
            if early { finishRead() }
            await Task.yield()
            panel.layoutIfNeeded()
            let views = descendants(panel)
            let status = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proStatus" } as? UILabel)
            XCTAssertFalse(status.text?.isEmpty ?? true)
            let label = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
            let scroll = try XCTUnwrap(label.superview as? UIScrollView)
            XCTAssertEqual(label.text, text)
            XCTAssertGreaterThan(scroll.contentSize.height, label.bounds.height)
            XCTAssertLessThanOrEqual(label.bounds.height, 3 * ceil(scroll.bounds.height))
            scroll.contentOffset.y = scroll.contentSize.height - scroll.bounds.height
            scroll.layoutIfNeeded()
            XCTAssertGreaterThan(label.frame.maxY, scroll.bounds.midY)
            XCTAssertEqual(label.text, text)
        }
    }

    @MainActor func testOversizedScanDropsQueuedProofreadAtUnverifiedCaret() async throws {
        let panel = WorkspacePanel(online: true, fullAccess: true, microphone: false, canInsert: true,
                                   proEnabled: { true }, current: { true }, close: { XCTFail("Dismissed notice") })
        defer { panel.retire() }
        panel.process = { _ in XCTFail("Sent unverified draft"); return ProReply(text: "Unexpected") }
        panel.prepareForDraft(opening: .refine)
        try styleButton("Proofread", in: panel).sendActions(for: .touchUpInside)
        panel.beginDetachedPreview(notice: ReadingLimit.pro.message)
        let views = descendants(panel)
        let status = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proStatus" } as? UILabel)
        XCTAssertEqual(status.text, ReadingLimit.pro.message)
        XCTAssertFalse(views.contains { $0.accessibilityIdentifier == "retryDraft" && !$0.isHidden })
        let preview = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        panel.paste(itemProviders: [NSItemProvider(object: "Shorter" as NSString)])
        for _ in 0..<80 where preview.text != "Shorter" { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(preview.text, "Shorter")
        let insert = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proInsert" } as? UIButton)
        XCTAssertFalse(insert.isEnabled)
    }

    @MainActor func testProofreadMemoryWarningCancelsPendingAndInFlightWork() async throws {
        let field = TranslationField(anchor: ProTestField().context)
        let panel = WorkspacePanel(online: true, fullAccess: true, microphone: false, canInsert: true,
                                   proEnabled: { true }, current: { true }, close: { XCTFail("Dismissed workspace") })
        defer { panel.retire() }
        var requests = 0
        panel.process = { _ in
            requests += 1
            try? await Task.sleep(for: .seconds(5))
            return ProReply(text: "Late reply")
        }
        panel.applyField = { _, _, _ in XCTFail("Applied a cancelled edit") }
        panel.prepareForDraft(opening: .refine)
        try styleButton("Proofread", in: panel).sendActions(for: .touchUpInside)
        panel.handleMemoryWarning()
        XCTAssertTrue(panel.draftInterrupted)
        panel.finishDraftRead(.noSelection, at: field.anchor, fullyVisible: false, limit: .pro, opening: .refine)
        panel.readDraft = { action in
            XCTAssertEqual(action, .preview)
            panel.begin(field, opening: action)
        }
        let retry = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "retryDraft" } as? UIButton)
        retry.sendActions(for: .touchUpInside)
        await Task.yield()
        XCTAssertEqual(requests, 0)
        let refine = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proRefine" } as? UIButton)
        refine.sendActions(for: .touchUpInside)
        try styleButton("Proofread", in: panel).sendActions(for: .touchUpInside)
        for _ in 0..<80 where requests == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(requests, 1)
        panel.handleMemoryWarning()
        try await Task.sleep(for: .milliseconds(30))
        let views = descendants(panel)
        XCTAssertEqual((views.first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)?.text, field.source)
        let status = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proStatus" } as? UILabel)
        XCTAssertFalse(status.text?.isEmpty ?? true)
        XCTAssertTrue(refine.isEnabled)
    }

    @MainActor func testReadAloudShortcutWaitsForPasteAndClosesToTyping() throws {
        var closed = false
        let panel = WorkspacePanel(online: false, fullAccess: true, microphone: false, canInsert: true,
                                   proEnabled: { false }, current: { true }, close: { closed = true })
        defer { panel.retire() }
        panel.shortcutPasteItems = { XCTFail("No clipboard reads on open"); return [] }
        panel.begin(nil, opening: .readAloud)
        let keys = descendants(panel).compactMap { $0 as? UIButton }
        XCTAssertNotNil(keys.first { $0.accessibilityIdentifier == "shortcutPaste" })
        try XCTUnwrap(keys.first { $0.accessibilityIdentifier == "shortcutClose" }).sendActions(for: .touchUpInside)
        XCTAssertTrue(closed)
    }

    @MainActor func testShortcutReviewBoundaries() async throws {
        let short = String(repeating: "ကျောင်း", count: 200)
        for (original, result, complete, oneTap) in [
            (short, "OK", true, true), (short + "!", "OK", true, false),
            ("Hello", short, true, true), ("Hello", short + "!", true, false),
            ("Hello", "OK", false, false), ("Hello", "Hello", true, false)
        ] {
            let panel = WorkspacePanel(online: true, fullAccess: true, microphone: false, canInsert: true,
                                       proEnabled: { true }, current: { true }, close: {})
            defer { panel.retire() }
            let anchor = HostContext(document: UUID(), before: original, after: nil, selection: nil)
            var applied = [String]()
            panel.applyField = { text, _, _ in applied.append(text) }
            panel.insertText = { _ in XCTFail("Never insert over a draft") }
            panel.process = { _ in ProReply(text: result) }
            panel.begin(TranslationField(anchor: anchor, canReplace: complete), opening: .translate)
            let preview = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
            for _ in 0..<80 where applied.isEmpty && preview.accessibilityIdentifier != "translationPreview" {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(applied.isEmpty)
            XCTAssertEqual(preview.text, result)
            if oneTap {
                let checkmark = descendants(panel).first { $0.accessibilityIdentifier == "proInsert" }
                try XCTUnwrap(checkmark as? UIButton).sendActions(for: .touchUpInside)
                XCTAssertEqual(applied, [result])
            }
            if result == short + "!" {
                // A subsequent short edit belongs to the workspace, even though
                // the original and the new result both fit the shortcut limit.
                panel.process = { _ in ProReply(text: "Hi") }
                let wand = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proRefine" } as? UIButton)
                wand.sendActions(for: .touchUpInside)
                try styleButton("Shorter", in: panel).sendActions(for: .touchUpInside)
                for _ in 0..<80 where preview.text != "Hi" { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertEqual(preview.text, "Hi")
                XCTAssertTrue(applied.isEmpty)
                let checkmark = descendants(panel).first { $0.accessibilityIdentifier == "proInsert" }
                try XCTUnwrap(checkmark as? UIButton).sendActions(for: .touchUpInside)
                XCTAssertEqual(applied, ["Hi"])
            }
        }
    }

    @MainActor func testVoiceInstructionShortcutOnlyStartsForAUsableSource() async throws {
        for (empty, unreadable) in [(true, false), (false, false), (false, true)] {
            let mic = DictationCaptureFixture()
            let panel = WorkspacePanel(online: true, fullAccess: true, microphone: true, canInsert: true,
                                       proEnabled: { true }, current: { true }, capture: mic, close: {})
            if !empty { panel.prepareForDraft(opening: .instruction) }
            XCTAssertTrue(mic.stopped)
            let field = TranslationField(anchor: HostContext(document: UUID(), before: "Hi", after: nil, selection: nil))
            var edits = [String]()
            panel.stillEmpty = { empty }
            panel.insertText = { edits.append("insert " + $0) }
            panel.applyField = { text, _, _ in edits.append("replace " + text) }
            panel.process = { _ in ProReply(text: "Hello") }
            panel.begin(empty || unreadable ? nil : field, notice: unreadable ? "Unavailable" : nil,
                        opening: .instruction, retryRead: unreadable)
            XCTAssertEqual(mic.stopped, unreadable)
            if unreadable {
                var retried: WorkspacePanel.Opening?
                panel.readDraft = { retried = $0 }
                let retry = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "retryDraft" } as? UIButton)
                retry.sendActions(for: .touchUpInside)
                XCTAssertTrue(panel.loadingDraft)
                XCTAssertTrue(retry.isHidden)
                XCTAssertEqual(retried, .preview)
                panel.begin(field, opening: try XCTUnwrap(retried))
                XCTAssertTrue(mic.stopped)
            } else {
                mic.speech()
                mic.onAudio?(Data(count: 56_000), 0)
                for _ in 0..<80 where edits.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertEqual(edits, [empty ? "insert Hello" : "replace Hello"])
            }
            panel.retire()
            XCTAssertTrue(mic.stopped)
        }
    }

    @MainActor func testPreviewActionsStayBoundToTheReviewedText() async throws {
        let field = ProTestField()
        let panel = WorkspacePanel(online: true, fullAccess: true, microphone: false, canInsert: true,
                                   proEnabled: { true }, current: { true }, close: {})
        defer { panel.retire() }
        panel.begin(TranslationField(anchor: field.context))
        func button(_ name: String) throws -> UIButton {
            try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == name } as? UIButton)
        }
        let refine = try button("proRefine")
        let picker = try button("translationLanguage")
        refine.sendActions(for: .touchUpInside)
        let oldStyle = try styleButton("Polite", in: panel)
        try button("refineBack").sendActions(for: .touchUpInside)
        let oldTarget = try XCTUnwrap(picker.menu?.children.compactMap { $0 as? UIAction }
            .first { $0.identifier.rawValue == "language.th" })
        let preview = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        var edits = 0
        panel.process = { _ in
            edits += 1
            return ProReply(text: "Revised text")
        }
        func paste() { panel.paste(itemProviders: [NSItemProvider(object: "New message" as NSString)]) }
        // A paste delivered after a menu opens must not be sent by the old menu.
        paste()
        for _ in 0..<80 where preview.text != "New message" { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(preview.text, "New message")
        let direction = picker.accessibilityValue
        picker.sendAction(oldTarget)
        XCTAssertEqual(picker.accessibilityValue, direction)
        oldStyle.sendActions(for: .touchUpInside)
        XCTAssertTrue(refine.isEnabled)
        await Task.yield()
        XCTAssertEqual(edits, 0)
        // A cancelled request may finish after a later preview edit.
        let translate = try button("workspaceTranslate")
        let send = panel.process
        let started = expectation(description: "Translating pasted draft")
        let stopped = expectation(description: "Translation cancelled")
        panel.process = { _ in
            started.fulfill()
            try? await Task.sleep(for: .seconds(5))
            XCTAssertTrue(Task.isCancelled)
            stopped.fulfill()
            return ProReply(text: "Late translation")
        }
        translate.sendActions(for: .touchUpInside)
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(translate.accessibilityLabel, "Stop translation")
        XCTAssertFalse(picker.isEnabled)
        XCTAssertFalse(try button("proInsert").isEnabled)
        translate.sendActions(for: .touchUpInside)
        XCTAssertTrue(picker.isEnabled)
        XCTAssertEqual(picker.accessibilityValue, direction)
        XCTAssertEqual(preview.text, "New message")
        try button("workspaceUndo").sendActions(for: .touchUpInside)
        await fulfillment(of: [stopped], timeout: 2)
        XCTAssertEqual(preview.text, TranslationField(anchor: field.context).source)
        XCTAssertFalse(try button("workspaceUndo").isEnabled)
        panel.process = send
        refine.sendActions(for: .touchUpInside)
        let pages = try XCTUnwrap(descendants(panel).first { $0 is UIPageControl } as? UIPageControl)
        pages.currentPage = 1
        pages.sendActions(for: .valueChanged)
        XCTAssertEqual(edits, 0)
        try styleButton("Romantic", in: panel).sendActions(for: .touchUpInside)
        for _ in 0..<80 where preview.text != "Revised text" { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(edits, 1)
        XCTAssertEqual(preview.text, "Revised text")
        // Opening Apply wins over a still-pending paste.
        paste()
        try button("proInsert").sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(preview.text, "Revised text")
        XCTAssertTrue(try button("replaceTranslation").isEnabled)
    }

    @MainActor func testQuickPasteDiscardsRetiredProvidersAndDoesNotRepeat() async throws {
        var results = [String]()
        let text = NSItemProvider(object: "sample" as NSString)
        func target() -> QuickPasteTarget {
            QuickPasteTarget(count: 5, document: UUID()) {
                { results.append($0 ?? "invalid") }
            }
        }
        let stale = target()
        stale.requestPaste([text])
        stale.retire()
        let current = target()
        current.suspended = true
        current.requestPaste([text])
        current.requestPaste([text])
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(results.isEmpty)
        current.suspended = false
        for _ in 0..<100 where results.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(results, ["sample"])
    }

    @MainActor func testPreviewEditsRespectWrittenUnitsAndByteLimits() throws {
        for limit in [ReadingLimit.keyboard, .pro] {
            let line = "ကျောင်း\n"
            let source = String(repeating: line, count: limit.units / 2 - 1) + "က"
            let panel = InlineDraftView(text: source, name: nil, caption: "Edit preview", previewLimit: limit)
            let field = try XCTUnwrap(descendants(panel).compactMap { $0 as? UITextView }.first)
            let doc = panel.body
            XCTAssertNotNil(doc.counter)
            doc.move(to: line.utf16.count)
            doc.insertText("က")
            doc.setMarkedText("ိ", selectedRange: NSRange(location: 1, length: 0))
            let full = line + "ကိ" + source.dropFirst(line.count)
            XCTAssertEqual(limit.count(full), limit.units)
            XCTAssertTrue(doc.text.utf8.elementsEqual(full.utf8))
            let caret = doc.caret
            // Replacing the marked sign with an extra base would exceed the limit.
            doc.setMarkedText("ခ", selectedRange: NSRange(location: 1, length: 0))
            XCTAssertEqual(doc.caret, caret)
            doc.unmarkText()
            XCTAssertFalse(doc.canPaste("ခ"))
            doc.insertText(String(repeating: "ကျောင်း", count: 12))
            XCTAssertTrue(doc.text.utf8.elementsEqual(full.utf8))
            XCTAssertTrue(field.text.utf8.elementsEqual(full.utf8))
            XCTAssertEqual(doc.caret, caret)
            XCTAssertNotEqual(panel.heading.text, doc.counter)
            doc.deleteBackward()
            doc.insertText("ခ")
            XCTAssertEqual(limit.count(doc.text), limit.units)
            XCTAssertTrue(field.text.utf8.elementsEqual(doc.text.utf8))
            XCTAssertEqual(panel.heading.text, doc.counter)
        }

        // A dense stack can reach the byte limit before the written-unit limit.
        let cap = ReadingLimit.keyboard.bytes
        let unit = "က" + String(repeating: "ု", count: 9)
        let exact = String(repeating: unit, count: cap / unit.utf8.count) + String(repeating: "x", count: cap % unit.utf8.count)
        XCTAssertNotNil(ReadingLimit.keyboard.count(exact))
        let doc = InlineDocument(exact, limit: .preview(.keyboard))
        XCTAssertNotNil(doc.counter)
        XCTAssertFalse(doc.canPaste("က"))
        XCTAssertFalse(doc.canPaste(String(repeating: "မြန်မာ", count: 100_000)))
        doc.insertText("x")
        XCTAssertTrue(doc.text.utf8.elementsEqual(exact.utf8))
    }

    @MainActor func testLongBurmeseDisplayBreaksMapBackToTheOriginalCaret() throws {
        let unit = "ကျောင်း"
        let source = String(repeating: unit, count: 1500)
        var display = DraftDisplay()
        let rendered = display.render(source)
        let paragraphs = rendered.split(separator: "\n")
        XCTAssertGreaterThan(paragraphs.count, 1)
        XCTAssertTrue(paragraphs.joined().utf8.elementsEqual(source.utf8))
        let storage = NSTextStorage(string: rendered)
        let boundary = try XCTUnwrap(paragraphs.first).utf16.count
        XCTAssertEqual(boundary % unit.utf16.count, 0)
        for offset in [0, boundary - unit.utf16.count, boundary, boundary + unit.utf16.count, source.utf16.count] {
            XCTAssertEqual(display.sourceOffset(display.displayOffset(offset)), offset)
        }
        XCTAssertEqual(display.sourceOffset(boundary), display.sourceOffset(boundary + 1))
        XCTAssertNil(display.adjust(NSRange(location: boundary, length: 0), replacement: "ိ", storage: storage))
        let edit = try XCTUnwrap(display.adjust(NSRange(location: 0, length: 0), replacement: "က", storage: storage))
        storage.replaceCharacters(in: edit, with: "က")
        XCTAssertEqual(display.sourceOffset(boundary + 2), boundary + 1)
        XCTAssertEqual(display.displayOffset(source.utf16.count + 1), storage.length)
    }

    @MainActor func testSavedDraftFitsScaledBurmeseInBothLayouts() throws {
        guard #available(iOS 17, *) else { return }
        let title = "သင်္ကြန်ပွဲတော်"
        let body = "မြန်မာစာ မင်္ဂလာပါ ကမ္ဘာကြီး\nသင်္ကြန်ပွဲတော် mixed English"
        let panel = InlineDraftView(text: body, name: title, caption: "Edit text")
        panel.traitOverrides.preferredContentSizeCategory = .accessibilityMedium
        panel.updateTraitsIfNeeded()
        for compact in [false, true, false] {
            panel.compactFields(compact)
            let height = KeyboardSizing.draftHeight(available: compact ? 320 : 667, keys: compact ? 205 : 285,
                                                     pad: false, saved: true, compact: compact, fieldHeight: panel.fieldHeight)
            panel.frame = CGRect(x: 0, y: 0, width: compact ? 667 : 320, height: height)
            panel.layoutIfNeeded()
            let fields = descendants(panel).compactMap { $0 as? UITextView }
            XCTAssertEqual(fields.map(\.text), [title, body])
            for field in fields {
                let style = try XCTUnwrap(field.attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
                let insets = field.textContainerInset
                XCTAssertGreaterThanOrEqual(field.bounds.height - insets.top - insets.bottom, style.minimumLineHeight)
                XCTAssertGreaterThan(style.lineSpacing, 0)
            }
        }
    }

    @MainActor func testSavedTextDraftPreservesWhitespaceAndComposesAtTheCaret() {
        let draft = InlineDocument("  👋🏽\n  ", limit: .utf16(4096))
        let host = ProxyEditHost(proxy: draft)
        var composer = BurmeseHostEditor()
        draft.move(to: 3) // Inside a surrogate pair.
        XCTAssertEqual(draft.caret, draft.text.utf16.count)
        draft.move(to: 2)
        composer.type("ေ", in: host)
        composer.type("က", in: host)
        XCTAssertTrue(composer.finish(in: host))
        XCTAssertEqual(draft.text, "  ကေ👋🏽\n  ")
        draft.insertText("!")
        draft.deleteBackward()
        XCTAssertEqual(draft.text, "  ကေ👋🏽\n  ")
        draft.move(to: draft.caret + "👋🏽".utf16.count)
        draft.deleteBackward()
        XCTAssertEqual(draft.text, "  ကေ\n  ")
        let title = InlineDocument("abc", limit: .utf16(4))
        XCTAssertNotEqual(title.documentIdentifier, draft.documentIdentifier)
        title.insertText("👋🏽")
        XCTAssertEqual(title.text, "abc")
        title.insertText("d")
        XCTAssertEqual(title.text, "abcd")

        let text = String(repeating: "ကျောင်း", count: 585)
        let panel = InlineDraftView(text: text, name: "", caption: "Edit text")
        let body = panel.body
        panel.title.insertText(String(repeating: "က", count: 71))
        XCTAssertNil(panel.title.counter)
        panel.title.insertText("ခ")
        XCTAssertNotNil(panel.title.counter)
        XCTAssertEqual(body.caret, 4095)
        XCTAssertFalse(body.canPaste("👋"))
        XCTAssertFalse(body.canPaste(String(repeating: "ကျောင်း", count: 100_000)))
        XCTAssertFalse(body.edit {
            body.insertText(" ")
            body.insertText("က")
        })
        XCTAssertEqual(body.text, text)
        body.insertText("က")
        XCTAssertEqual(body.caret, 4096)
        body.insertText("ခ")
        XCTAssertEqual(body.text, text + "က")
        body.deleteBackward()
        body.insertText("ခ")
        XCTAssertEqual(body.text, text + "ခ")
    }

    @MainActor func testWorkspaceManualEditReturnsToReviewWithUndo() throws {
        let panel = WorkspacePanel(online: false, fullAccess: false, microphone: false, canInsert: true,
                                   proEnabled: { false }, current: { true }, close: {})
        defer { panel.retire() }
        var opened: String?
        panel.editPreview = { opened = $0 }
        panel.insertText = { _ in XCTFail("Editing the preview must not insert text") }
        panel.begin(nil)
        let more = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "workspaceMore" } as? UIButton)
        let edit = try XCTUnwrap(more.menu?.children.compactMap { $0 as? UIMenu }
            .flatMap { $0.children }.compactMap { $0 as? UIAction }.first { $0.identifier.rawValue == "workspaceEdit" })
        more.sendAction(edit)
        XCTAssertEqual(opened, "")
        panel.resumeEditing("မင်္ဂလာပါ")
        let undo = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "workspaceUndo" } as? UIButton)
        XCTAssertTrue(undo.isEnabled)
        undo.sendActions(for: .touchUpInside)
        XCTAssertFalse(undo.isEnabled)
    }

    @MainActor func testSavedTextPasteRequiresReviewAndExplicitSave() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        let panel = SavedTextPanel(store: store, writable: true, current: { true },
                                   insert: { _ in XCTFail("Pasting to review must not type into the host") }, close: {})
        let text = "  မြန်မာနိုင်ငံ\nသင်္ကြန်ပွဲတော်  "
        var dismissedSave: UIButton?
        for save in [false, true] {
            panel.paste(itemProviders: [NSItemProvider(object: text as NSString)])
            for _ in 0..<100 where panel.heading.text != "Preview" {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            let views = descendants(panel)
            let preview = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "savedTextPreview" } as? UILabel)
            XCTAssertEqual(preview.text, text)
            XCTAssertTrue(try store.load().isEmpty)
            let button = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "Save" } as? UIButton)
            if save {
                try XCTUnwrap(dismissedSave).sendActions(for: .touchUpInside)
                XCTAssertTrue(try store.load().isEmpty)
                XCTAssertEqual(panel.heading.text, "Preview")
                button.sendActions(for: .touchUpInside)
            } else {
                dismissedSave = button
                panel.leading.sendActions(for: .touchUpInside)
            }
            XCTAssertEqual(panel.heading.text, "Saved Text")
            XCTAssertEqual(try store.load().map(\.text), save ? [text] : [])
        }

        let original = try store.load()
        var edit = try XCTUnwrap(original.first)
        edit.text = String(repeating: "ကျောင်း", count: 585) + "က"
        let newer = try store.save(original + [SavedText(text: "New card")], replacing: original)
        XCTAssertThrowsError(try panel.commit(edit, adding: false)) { error in
            XCTAssertEqual(error as? SavedTextStore.Failure, .stale)
        }
        XCTAssertEqual(try store.load(), newer)
    }

    @MainActor func testOpenSavedTextRevealsAdditionsAndRefreshesAfterDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        var inserted = [String]()
        let panel = SavedTextPanel(store: store, writable: false, current: { true },
                                   insert: { inserted.append($0) }, close: {})
        panel.frame = CGRect(x: 0, y: 0, width: 320, height: 270)
        panel.layoutIfNeeded()
        let previous = (0..<20).map { SavedText(text: "Reply \($0)") }
        try store.save(previous, replacing: [])
        for _ in 0..<100 where !descendants(panel).contains(where: { $0 is UITableView }) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        panel.layoutIfNeeded()
        let table = try XCTUnwrap(descendants(panel).compactMap { $0 as? UITableView }.first)
        XCTAssertFalse(descendants(panel).contains { $0.accessibilityIdentifier == "pasteToSave" })
        let new = SavedText(title: "  ", text: "\n\n\nမြန်မာ\nသင်္ကြန်  ")
        let updated = try store.save(previous + [new], replacing: previous)
        let expected = SavedTextGrid(updated, columns: 2)
        for _ in 0..<100 where table.numberOfRows(inSection: 0) != expected.rows.count {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        panel.layoutIfNeeded()
        table.layoutIfNeeded()
        let visible = table.visibleCells.flatMap { descendants($0) }
        let card = try XCTUnwrap(visible.first { $0.accessibilityLabel == new.preview } as? UIButton)
        XCTAssertFalse(card.accessibilityCustomActions?.contains { $0.name == "Edit" } == true)
        card.sendActions(for: .touchUpInside)
        XCTAssertEqual(inserted, [new.text])
        try store.save([], replacing: updated)
        for _ in 0..<100 where table.superview != nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(descendants(panel).contains { $0.accessibilityIdentifier == "savedTextEmpty" })
        card.sendActions(for: .touchUpInside)
        XCTAssertEqual(inserted, [new.text])
    }

    @MainActor func testSavedTextIgnoresPendingPasteAfterAnotherAction() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        try store.save([SavedText(text: "Reply")], replacing: [])
        var inserted = [String]()
        let panel = SavedTextPanel(store: store, writable: true, current: { true },
                                   insert: { inserted.append($0) }, close: {})
        panel.frame = CGRect(x: 0, y: 0, width: 375, height: 345)
        panel.layoutIfNeeded()
        let card = try XCTUnwrap(descendants(panel).compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "Reply" })
        for tap in [true, false] {
            let stale = XCTNSPredicateExpectation(predicate: NSPredicate(format: "text == 'Preview'"), object: panel.heading)
            stale.isInverted = true
            panel.paste(itemProviders: [NSItemProvider(object: "Old paste" as NSString)])
            if tap { card.sendActions(for: .touchUpInside) }
            else { panel.paste(itemProviders: []) }
            await fulfillment(of: [stale], timeout: 0.5)
            XCTAssertEqual(panel.heading.text, "Saved Text")
        }
        XCTAssertEqual(inserted, ["Reply"])
        XCTAssertEqual(try store.load().map(\.text), ["Reply"])
    }

    @MainActor func testSavedTextReflowsAtNewTextSize() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("Trait overrides require iOS 17") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        let mixed = "မြန်မာ Mixed\nသင်္ကြန်ပွဲတော်"
        try store.save([SavedText(text: mixed)], replacing: [])
        let panel = SavedTextPanel(store: store, writable: true, current: { true }, insert: { _ in }, close: {})
        panel.frame = CGRect(x: 0, y: 0, width: 320, height: 345)
        var previousCard: CGFloat = 0
        for category in [UIContentSizeCategory.extraSmall, .accessibilityMedium] {
            panel.traitOverrides.preferredContentSizeCategory = category
            panel.updateTraitsIfNeeded()
            XCTAssertEqual(panel.traitCollection.preferredContentSizeCategory, category)
            panel.setNeedsLayout()
            panel.layoutIfNeeded()
            let table = try XCTUnwrap(descendants(panel).compactMap { $0 as? UITableView }.first)
            table.layoutIfNeeded()
            let paste = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "pasteToSave" })
            XCTAssertFalse(paste.isHidden)
            XCTAssertFalse(paste.frame.intersects(panel.heading.frame))
            let add = try XCTUnwrap(descendants(panel).first { $0.accessibilityLabel == "Add text" })
            let undo = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "savedTextUndo" })
            XCTAssertFalse(add.frame.intersects(panel.heading.frame))
            XCTAssertFalse(add.frame.intersects(undo.frame))
            XCTAssertTrue(panel.bounds.contains(undo.frame))
            let visible = table.visibleCells.flatMap { descendants($0) }
            let card = try XCTUnwrap(visible.first { $0.accessibilityLabel == mixed } as? UIButton)
            XCTAssertTrue(card.accessibilityCustomActions?.contains { $0.name == "Edit" } == true)
            let width = category.isAccessibilityCategory ? table.bounds.width : (table.bounds.width - 8) / 2
            XCTAssertEqual(card.bounds.width, width, accuracy: 1)
            let labels = visible.compactMap { $0 as? UILabel }
            let label = labels.first { $0.text == mixed }
            let text = try XCTUnwrap(label?.attributedText)
            let font = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
            let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertGreaterThan(font.pointSize, previousCard)
            XCTAssertGreaterThanOrEqual(style.minimumLineHeight, ceil(font.pointSize * 1.7))
            XCTAssertGreaterThanOrEqual(style.lineSpacing, ceil(font.pointSize * 0.25))
            previousCard = font.pointSize
        }
    }

    @MainActor func testTabletSavedTextReflowsOnWindowResize() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTextStore(root: root)
        let items = [SavedText(title: "Home address", text: "Yangon, Myanmar", pinned: true),
                     SavedText(text: "မနက်ဖြန် တွေ့ကြမယ်နော်။ ကျေးဇူးတင်ပါတယ်။"),
                     SavedText(title: "Website", text: "https://example.com")]
        try store.save(items, replacing: [])
        let panel = SavedTextPanel(store: store, writable: true, current: { true }, insert: { _ in }, close: {})
        for width in [956, 460, 680, 390] {
            panel.frame = CGRect(x: 0, y: 0, width: width, height: 385)
            panel.layoutIfNeeded()
            let table = try XCTUnwrap(descendants(panel).compactMap { $0 as? UITableView }.first)
            table.layoutIfNeeded()
            let columns = width >= 680 ? 3 : 2
            let grid = SavedTextGrid(items, columns: columns)
            XCTAssertEqual(table.numberOfRows(inSection: 0), grid.rows.count)
            table.scrollToRow(at: IndexPath(row: try XCTUnwrap(grid.row(for: items[2].id)), section: 0),
                              at: .middle, animated: false)
            table.layoutIfNeeded()
            let last = try XCTUnwrap(descendants(table).first { $0.accessibilityLabel == "Website, https://example.com" })
            XCTAssertEqual(last.bounds.width, (table.bounds.width - CGFloat(columns - 1) * 8) / CGFloat(columns), accuracy: 1)
        }
    }

    @MainActor func testTranslationPanelKeepsBothActionsAndBurmeseSpacing() throws {
        for canReplace in [false, true] {
            let panel = TranslationReviewPanel(canReplace: canReplace)
            panel.frame = CGRect(x: 0, y: 0, width: 320, height: 226)
            let paragraph = "ကျောင်းသို့ သွားကြည့်ကြရအောင်။\n\nအောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"
            panel.preview.result = [paragraph, paragraph].joined(separator: "\n")
            panel.layoutIfNeeded()
            let footer = try XCTUnwrap(panel.arrangedSubviews.last as? UIStackView)
            let actions = try XCTUnwrap(descendants(footer).compactMap { $0 as? UIStackView }.first {
                $0.arrangedSubviews.first?.accessibilityIdentifier == "replaceTranslation"
            })
            let replace = try XCTUnwrap(actions.arrangedSubviews.first as? UIButton)
            let append = try XCTUnwrap(actions.arrangedSubviews[1] as? UIButton)
            let copy = try XCTUnwrap(panel.header.subviews.first { $0.accessibilityIdentifier == "copyTranslation" } as? UIButton)
            XCTAssertEqual(actions.arrangedSubviews.count, 2)
            XCTAssertEqual(replace.configuration?.baseForegroundColor, .systemRed)
            XCTAssertEqual(append.configuration?.baseForegroundColor, .systemBlue)
            XCTAssertEqual(copy.accessibilityLabel, "Copy translation")
            XCTAssertNotNil(copy.configuration?.image)
            XCTAssertNil(copy.configuration?.title)
            XCTAssertEqual(copy.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(copy.bounds.height, 44)
            XCTAssertEqual(copy.frame.maxX, panel.bounds.width - 16)
            XCTAssertLessThanOrEqual(copy.frame.maxY, panel.preview.frame.minY + panel.preview.contentInset.top)
            for button in [replace, append] {
                let title = try XCTUnwrap(button.titleLabel)
                let line = CTLineCreateWithAttributedString(try XCTUnwrap(title.attributedText))
                let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                let baseline = title.center.y + (title.font.ascender + title.font.descender) / 2
                XCTAssertEqual(baseline - ink.midY, button.bounds.midY, accuracy: 1)
                XCTAssertEqual(title.textAlignment, .center)
                XCTAssertGreaterThanOrEqual(title.bounds.height, ink.height)
                XCTAssertGreaterThanOrEqual(title.bounds.width, ink.width)
            }
            XCTAssertEqual(replace.isEnabled, canReplace)
            XCTAssertTrue(append.isEnabled)
            XCTAssertGreaterThanOrEqual(append.frame.width, replace.frame.width)
            let preview = panel.preview
            XCTAssertEqual(preview.frame.height, 106, accuracy: 0.5)
            XCTAssertEqual(preview.frame.minY, copy.frame.maxY + 6, accuracy: 0.5)
            XCTAssertEqual(preview.frame.maxY, footer.frame.minY - 6, accuracy: 0.5)
            XCTAssertTrue(preview.clipsToBounds)
            XCTAssertEqual(preview.label.frame.minY, 10, accuracy: 0.5)
            let overflow = preview.contentSize.height - preview.bounds.height
            XCTAssertGreaterThan(overflow, 0)
            let readingFrame = preview.frame
            for offset in [0, overflow / 2, overflow] {
                preview.contentOffset.y = offset
                preview.layoutIfNeeded()
                XCTAssertEqual(preview.frame, readingFrame)
                if #available(iOS 26, *) {
                    XCTAssertTrue(preview.topEdgeEffect.isHidden)
                    XCTAssertTrue(preview.bottomEdgeEffect.isHidden)
                }
            }
            XCTAssertEqual(preview.label.frame.maxY, preview.bounds.maxY - 10, accuracy: 0.5)
            XCTAssertEqual(preview.label.convert(preview.label.bounds, to: panel).minX, 26, accuracy: 1)
            let label = panel.preview.label
            let style = try XCTUnwrap(label.attributedText?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertEqual(style.alignment, .natural)
            XCTAssertGreaterThanOrEqual(style.minimumLineHeight, label.font.pointSize * 1.7)
            XCTAssertGreaterThan(style.lineSpacing, 0)
            panel.preview.result = "One line"
            panel.frame.size.width = 402
            panel.layoutIfNeeded()
            XCTAssertEqual(replace.frame.width, append.frame.width, accuracy: 1)
            XCTAssertEqual(label.textAlignment, .center)
            if #available(iOS 26, *) {
                XCTAssertTrue(preview.topEdgeEffect.isHidden)
                XCTAssertTrue(preview.bottomEdgeEffect.isHidden)
            }
            XCTAssertEqual(preview.contentOffset.y, -preview.contentInset.top, accuracy: 1)
            XCTAssertEqual(label.convert(label.bounds, to: panel).midY,
                           (TranslationButton.contentTop + footer.frame.minY - panel.spacing) / 2, accuracy: 1)

            if UIDevice.current.userInterfaceIdiom == .pad {
                panel.frame.size.width = 760
                panel.layoutIfNeeded()
                XCTAssertEqual(actions.bounds.width, 480, accuracy: 1)
                XCTAssertEqual(actions.convert(actions.bounds, to: panel).midX, panel.bounds.midX, accuracy: 1)
                XCTAssertLessThanOrEqual(label.frame.width, 704)
            }

            // Exercise the largest supported titles without relying on a
            // detached view inheriting the simulator's content size category.
            panel.frame.size.width = 320
            for button in [replace, append] {
                button.configurationUpdateHandler = nil
                var title = try XCTUnwrap(button.configuration?.attributedTitle)
                title.font = UIFont.systemFont(ofSize: 19, weight: .medium)
                button.configuration?.attributedTitle = title
            }
            panel.layoutIfNeeded()
            XCTAssertGreaterThan(append.frame.width, replace.frame.width)
            for button in [replace, append] {
                let title = try XCTUnwrap(button.titleLabel)
                let line = CTLineCreateWithAttributedString(try XCTUnwrap(title.attributedText))
                let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                XCTAssertGreaterThanOrEqual(title.bounds.width, width * 0.7)
            }
        }
    }

    @MainActor func testWorkspaceFitsPastedLinesAndRestoresShortText() async throws {
        let panel = WorkspacePanel(online: false, fullAccess: true, microphone: false, canInsert: true,
                                   proEnabled: { false }, current: { true }, close: {})
        defer { panel.retire() }
        panel.frame = CGRect(x: 0, y: 0, width: 320, height: 245)
        let original = TranslationField(anchor: ProTestField().context)
        panel.prepareForDraft()
        panel.layoutIfNeeded()
        let label = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        let scroll = try XCTUnwrap(label.superview as? UIScrollView)
        let passage = Array(repeating: "ကျောင်းသို့ သွားကြမယ်။", count: 12).joined(separator: "\n")
        panel.paste(itemProviders: [NSItemProvider(object: passage as NSString)])
        panel.begin(original, opening: .translate)
        let large = label.font.pointSize
        for _ in 0..<80 where label.text != passage { try await Task.sleep(for: .milliseconds(10)) }
        panel.layoutIfNeeded()
        XCTAssertEqual(label.text, passage)
        XCTAssertLessThan(label.font.pointSize, large)
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)
        XCTAssertGreaterThanOrEqual(scroll.contentSize.height, label.frame.maxY)
        panel.frame.size = CGSize(width: 640, height: 780)
        panel.layoutIfNeeded()
        XCTAssertEqual(label.font.pointSize, large)
        panel.frame.size = CGSize(width: 320, height: 245)
        panel.layoutIfNeeded()
        XCTAssertLessThan(label.font.pointSize, large)
        let undo = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "workspaceUndo" } as? UIControl)
        undo.sendActions(for: .touchUpInside)
        panel.layoutIfNeeded()
        XCTAssertEqual(label.text, original.source)
        XCTAssertEqual(label.font.pointSize, large)
    }

    @MainActor func testPreviewMeasuresRenderedTextAndReflows() {
        let scroll = TranslationResultScroll(frame: CGRect(x: 0, y: 0, width: 360, height: 150))
        let body = UIFont.preferredFont(forTextStyle: .body)
        let small = UIFont.preferredFont(forTextStyle: .subheadline)
        // Equal character counts can have very different rendered widths.
        scroll.result = String(repeating: "i", count: 150)
        scroll.layoutIfNeeded()
        XCTAssertEqual(scroll.label.font.pointSize, body.pointSize)
        XCTAssertEqual(scroll.label.center.y, scroll.bounds.midY, accuracy: 1)
        scroll.result = String(repeating: "W", count: 150)
        scroll.layoutIfNeeded()
        XCTAssertEqual(scroll.label.font.pointSize, small.pointSize)
        XCTAssertEqual(scroll.label.frame.minY, 10, accuracy: 0.5)
        XCTAssertEqual(scroll.contentSize.height - scroll.label.frame.maxY, 10, accuracy: 0.5)
        scroll.frame.size.height = 600
        scroll.layoutIfNeeded()
        XCTAssertEqual(scroll.label.font.pointSize, body.pointSize)
        scroll.result = "ကျောင်း"
        scroll.layoutIfNeeded()
        XCTAssertEqual(scroll.label.center.y, scroll.bounds.midY, accuracy: 1)
    }

    @MainActor
    func testColdLanguagePackStatusBeforeDownloadPrompt() async throws {
        guard #available(iOS 18, *) else { throw XCTSkip("Apple Translation requires iOS 18.") }
        typealias Status = LanguageAvailability.Status
        for (initial, confirmed, requested) in [(Status.supported, Status.installed, false),
                                               (.supported, .supported, false),
                                               (.installed, .installed, false),
                                               (.unsupported, .unsupported, false),
                                               (.supported, .supported, true)] {
            var checks = 0
            let status = try await DirectTranslationView.packStatus(downloadRequested: requested) {
                checks += 1
                return checks == 1 ? initial : confirmed
            }
            XCTAssertEqual(status, confirmed)
            XCTAssertEqual(checks, initial == .supported && !requested ? 2 : 1)
        }
    }

    @MainActor func testAppleTranslationWaitWarnsThenExpiresOnlyForAnIdleStage() async {
        var state: AppleTranslationWait? = AppleTranslationWait()
        let binding = Binding(get: { state }, set: { state = $0 })
        var delays = [Duration]()
        var expired = 0
        await AppleTranslationWait.observe(binding, source: "စာ", current: { true }, sleep: { delay in
            XCTAssertEqual(state?.isSlow, !delays.isEmpty)
            delays.append(delay)
        }, expired: { expired += 1 })
        XCTAssertEqual(delays, [.seconds(6), .seconds(9)])
        XCTAssertEqual(expired, 1)
        XCTAssertNil(state)
        XCTAssertEqual(AppleTranslationWait.timeout(for: String(repeating: "a", count: 240)), .seconds(15))
        XCTAssertEqual(AppleTranslationWait.timeout(for: String(repeating: "a", count: 241)), .seconds(45))
        XCTAssertEqual(AppleTranslationWait.timeout(for: "first\nsecond"), .seconds(45))
    }

    @MainActor func testAppleTranslationWaitIgnoresProgressDismissalAndPackInstallation() async {
        var state: AppleTranslationWait?
        let binding = Binding(get: { state }, set: { state = $0 })
        for step in [1, 2] {
            for action in ["next line", "install", "changed field"] {
                state = AppleTranslationWait()
                var active = true
                var sleeps = 0
                await AppleTranslationWait.observe(binding, source: "စာ", current: { active }, sleep: { _ in
                    sleeps += 1
                    guard sleeps == step else { return }
                    switch action {
                    case "next line": state = AppleTranslationWait()
                    case "install": state = nil
                    default: active = false
                    }
                }, expired: { XCTFail("Stale timer fired after \(action)") })
                XCTAssertEqual(sleeps, step)
                if action == "next line" { XCTAssertEqual(state?.isSlow, false) }
            }
        }
        state = nil
        await AppleTranslationWait.observe(binding, source: "စာ", current: { true },
                                           sleep: { _ in XCTFail("No timer during pack installation") },
                                           expired: { XCTFail("No expiry during pack installation") })
    }

    func testSwitchingTargetOnlyRestartsFailedEnglishPass() {
        var pass = EnglishPass()
        pass.retryIfFailed()
        XCTAssertEqual(pass.attempt, 0)
        pass.failure = "Low memory"
        pass.retryIfFailed()
        XCTAssertNil(pass.failure)
        XCTAssertEqual(pass.attempt, 1)
        pass.text = "Hello"
        pass.retryIfFailed()
        XCTAssertEqual(pass.attempt, 1)
        XCTAssertEqual(pass.text, "Hello")
    }

    private func stagedModel() throws -> URL {
        guard let directory = ProcessInfo.processInfo.environment["MBOARD_TEST_TRANSLATION_DIRECTORY"] else {
            throw XCTSkip("Set MBOARD_TEST_TRANSLATION_DIRECTORY to the unpacked weights and tokenizer.")
        }
        let fm = FileManager.default
        let src = URL(fileURLWithPath: directory)
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        addTeardownBlock { try? fm.removeItem(at: staging) }
        for asset in TranslationModel.assets {
            try fm.copyItem(at: src.appendingPathComponent(asset.name), to: staging.appendingPathComponent(asset.name))
        }
        try Data().write(to: staging.appendingPathComponent("ready"))
        return staging
    }

    @MainActor func testOneLetterMemoryRecoveryRetriesOnceAndChecksDraft() async throws {
        let directory = try stagedModel()
        let mib = 1024 * 1024
        let memory = OSAllocatedUnfairLock(initialState: [Int]())
        let translator = OfflineTranslator(headroom: {
            memory.withLock { values in values.isEmpty ? 26 * mib : values.removeFirst() }
        })
        // The first two low readings include allocator relief. Exercise both
        // a blocked load and an interrupted inference, then the same letter.
        for budget in [[19, 19], [26, 8, 8]] {
            memory.withLock { $0 = budget.map { $0 * mib } }
            var releases = 0
            let result = try await EnglishPass.translate("က", directory: directory, using: translator,
                current: { true }, releaseMemory: { releases += 1 })
            XCTAssertFalse(result.isEmpty)
            XCTAssertEqual(releases, 1)
        }
        var releases = 0
        memory.withLock { $0 = Array(repeating: 19 * mib, count: 4) }
        do {
            _ = try await EnglishPass.translate("က", directory: directory, using: translator,
                current: { true }, releaseMemory: { releases += 1 })
            XCTFail("Persistent pressure must stop after one retry")
        } catch OfflineTranslator.Failure.memory {}
        XCTAssertEqual(releases, 1)
        XCTAssertTrue(memory.withLock { $0.isEmpty })

        memory.withLock { $0 = [19 * mib, 19 * mib, 26 * mib] }
        var current = true
        do {
            _ = try await EnglishPass.translate("က", directory: directory, using: translator,
                current: { current }, releaseMemory: { current = false })
            XCTFail("The draft changed during cleanup")
        } catch is CancellationError {}
        XCTAssertEqual(memory.withLock { $0 }, [26 * mib])
        do {
            _ = try await EnglishPass.translate("က", directory: directory.appendingPathComponent("absent"),
                using: translator, current: { true }, releaseMemory: { XCTFail("Only memory failures can retry") })
            XCTFail("A missing model must request setup")
        } catch OfflineTranslator.Failure.missingModel {}
    }

    func testOfflineTranslationsMatchReference() async throws {
        struct Example: Decodable { let source, english: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reference", withExtension: "jsonl"))
        let decoder = JSONDecoder()
        let examples = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try decoder.decode(Example.self, from: Data($0.utf8))
        }
        XCTAssertGreaterThanOrEqual(Set(examples.map(\.source)).count, 10)
        let staging = try stagedModel()
        for example in examples {
            let result = try await OfflineTranslator.shared.translate(example.source, directory: staging)
            XCTAssertEqual(result, example.english, example.source)
        }
    }

    func testOfflineTranslationRecoversAfterMemoryPressure() async throws {
        let staging = try stagedModel()
        let source = "တံခါးပိတ်ပေးပါ။"
        let expected = "Please close the door."
        // The previous 36 MiB preflight rejected this short second request.
        // Force both load-time and mid-pass failures, then retry on the same actor.
        let mib = 1024 * 1024
        let memory = OSAllocatedUnfairLock(initialState: [Int]())
        let translator = OfflineTranslator(headroom: {
            memory.withLock { values in values.isEmpty ? 26 * mib : values.removeFirst() }
        })
        for budget in [[0, 0], [26 * mib, 8 * mib, 8 * mib]] {
            memory.withLock { $0 = budget }
            do {
                _ = try await translator.translate(source, directory: staging)
                XCTFail("Insufficient headroom must stop the English pass")
            } catch OfflineTranslator.Failure.memory {}
            let recovered = try await translator.translate(source, directory: staging)
            XCTAssertEqual(recovered, expected)
        }
        memory.withLock { $0 = [18 * mib, 26 * mib] }
        let afterRelief = try await translator.translate(source, directory: staging)
        XCTAssertEqual(afterRelief, expected)
    }

    func testOfflineTranslationInputLimit() throws {
        let native = try EnglishTranslator(directory: stagedModel().path)
        let dense = String(repeating: "က🪷", count: 100)
        XCTAssertFalse(native.fitsInput(dense))
        let parts = try TranslationDraft.parts(dense, fits: native.fitsInput)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.map(\.text).joined(), dense)
        XCTAssertTrue(parts.allSatisfy { native.fitsInput($0.text) })
        XCTAssertThrowsError(try native.translate(dense) { _ in
            XCTFail("A token-heavy input must be rejected before inference")
            return true
        }) { error in
            XCTAssertEqual((error as NSError).domain, "MSpeech.Translation")
        }
    }

    func testPackCancellationDoesNotBecomeAnInstallationFailure() {
        XCTAssertTrue(TranslationLanguages.wasCancelled(CancellationError()))
        XCTAssertTrue(TranslationLanguages.wasCancelled(URLError(.cancelled)))
        XCTAssertTrue(TranslationLanguages.wasCancelled(CocoaError(.userCancelled)))
        XCTAssertFalse(TranslationLanguages.wasCancelled(URLError(.notConnectedToInternet)))
        if #available(iOS 26, *) {
            XCTAssertTrue(TranslationLanguages.wasCancelled(TranslationError.alreadyCancelled))
        }
    }
}

extension DirectDictationTests {
    @MainActor func testProRegistrationCheck() throws {
        let request = ProConnection.Registration(op: "check", publicKey: Data([1]), code: nil)
        let fields = try JSONDecoder().decode([String: String].self, from: ProConnection.encoded(request))
        XCTAssertEqual(Set(fields.keys), ["op", "publicKey"])
        let failures: [Int: ProConnection.Failure] = [
            401: .verification, 410: .enrollment, 423: .suspended, 402: .limited, 503: .busy, 424: .rejectedKey
        ]
        for op in ["publicChallenge", "publicActivate"] {
            let step = ProConnection.Registration(op: op, publicKey: Data([1]), code: nil)
            let payload = try JSONDecoder().decode([String: String].self, from: ProConnection.encoded(step))
            XCTAssertNil(payload["code"])
            XCTAssertThrowsError(try ProConnection.decodeReply(428, Data(), registration: step)) {
                XCTAssertEqual($0 as? ProConnection.Failure, .inviteRequired)
            }
            XCTAssertThrowsError(try ProConnection.decodeReply(422, Data(), registration: step)) {
                XCTAssertEqual($0 as? ProConnection.Failure, .unsupported)
            }
        }
        let personal = ProConnection.Registration(op: "personalChallenge", publicKey: Data([1]), code: nil)
        let managed = ProConnection.Registration(op: "publicChallenge", publicKey: Data([1]), code: nil)
        var challenge = ProReply(challenge: String(repeating: "a", count: 64), attest: false)
        XCTAssertFalse(try personal.activationChallenge(challenge).needsProof)
        challenge.attest = true
        XCTAssertTrue(try managed.activationChallenge(challenge).needsProof)
        XCTAssertThrowsError(try personal.activationChallenge(challenge)) {
            XCTAssertEqual($0 as? ProConnection.Failure, .byokRegistration)
        }
        for (op, status) in [("personalChallenge", 401), ("personalActivate", 422)] {
            let step = ProConnection.Registration(op: op, publicKey: Data([1]), code: nil)
            XCTAssertThrowsError(try ProConnection.decodeReply(status, Data(), registration: step)) {
                XCTAssertEqual($0 as? ProConnection.Failure, .byokRegistration)
            }
        }
        for (status, expected) in failures {
            XCTAssertThrowsError(try ProConnection.decodeReply(status, Data(), registration: request)) {
                XCTAssertEqual($0 as? ProConnection.Failure, expected)
            }
        }
        for (status, hint, expected) in [(406, "voice_model", ProConnection.Failure.voiceModel),
                                         (503, "voice_output", .voiceOutput), (503, "text_output", .textOutput),
                                         (406, "no_text", .noText), (402, "provider_quota", .providerQuota),
                                         (424, "provider_access", .providerAccess), (422, "retry_registration", .registrationRetry),
                                         (401, "voice_model", .verification), (406, "untrusted", .modelUnavailable)] {
            XCTAssertThrowsError(try ProConnection.decodeReply(status, Data(), reason: hint)) {
                XCTAssertEqual($0 as? ProConnection.Failure, expected)
            }
        }
        XCTAssertTrue(ProConnection.permitsSpeechRecovery(ProConnection.Failure.voiceOutput))
        XCTAssertFalse(ProConnection.permitsSpeechRecovery(ProConnection.Failure.providerAccess))
        // Leave space for the toolbar controls on a narrow phone.
        for failure in ProConnection.Failure.allCases {
            let notice = ProConnection.keyboardMessage(failure)
            let width = (notice as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 15)]).width
            XCTAssertLessThanOrEqual(width, 190, "\(failure)")
            XCTAssertFalse(ProConnection.message(failure, provider: "untrusted").contains("untrusted"))
        }
    }

    @MainActor func testQuickProWaitsForFinalAudioAndCancelsStaleReply() async throws {
        let mic = DictationCaptureFixture()
        let voice = LocalDictation(capture: mic, microphoneAllowed: { true }, transcribe: { _, keepLoaded in
            XCTAssertTrue(keepLoaded, "Only speculative passes may run locally in Pro.")
            return ["Draft"]
        }, unload: {})
        var results = [String]()
        voice.onText = { _, text in results.append(text) }
        let host = UIView()
        let quiet = expectation(description: "Quiet capture stays local")
        voice.onFailure = { message, _ in
            XCTAssertEqual(message, SpeechProblem.insufficientSpeech.message)
            quiet.fulfill()
        }
        voice.start(in: host, phrase: UUID()) { _ in XCTFail("Uploaded silence"); return "" }
        mic.onAudio?(Data(count: 192_000), 0)
        await fulfillment(of: [quiet], timeout: 2)
        XCTAssertTrue(mic.stopped)
        voice.onFailure = nil
        for cancel in [true, false] {
            voice.start(in: host, phrase: UUID()) { audio in
                XCTAssertTrue(mic.stopped)
                XCTAssertEqual(audio.count, 96_000)
                XCTAssertEqual(audio.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 6400, as: Int16.self) }, 640)
                XCTAssertEqual(voice.previewText, "Draft")
                try? await Task.sleep(for: .milliseconds(60))
                return cancel ? "Stale" : "Final"
            }
            let draft = expectation(description: "Local preview during quiet Pro speech")
            voice.onPreviewChange = { draft.fulfill() }
            mic.onAudio?(Data(count: 6400), 0.0002)
            mic.onAudio?(Array(repeating: Int16(80), count: 12_800).withUnsafeBytes { Data($0) }, 80 / 32768)
            await fulfillment(of: [draft], timeout: 3)
            XCTAssertTrue(voice.isOnline)
            XCTAssertEqual(voice.previewText, "Draft")
            XCTAssertTrue(results.isEmpty)
            mic.onAudio?(Data(count: 64_000), 0)
            XCTAssertTrue(mic.stopped)
            if cancel {
                await Task.yield()
                voice.cancel()
            }
        }
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(results, ["Final"])
        XCTAssertFalse(voice.isOnline)

        let full = expectation(description: "One full-minute upload")
        voice.onPreviewChange = nil
        voice.start(in: host, phrase: UUID()) { audio in
            XCTAssertEqual(audio.count, 60 * 32_000)
            full.fulfill()
            return "Complete"
        }
        for _ in 0..<59 { mic.speech() }
        XCTAssertFalse(mic.stopped)
        mic.speech()
        XCTAssertTrue(mic.stopped)
        await fulfillment(of: [full], timeout: 3)
    }

    @MainActor func testOfflineRecoveryRequiresATapAndRejectsLateProText() async throws {
        let mic = DictationCaptureFixture()
        var passes = [ContinuousClock.Instant]()
        let voice = LocalDictation(capture: mic, microphoneAllowed: { true }, transcribe: { audio, _ in
            passes.append(.now)
            XCTAssertEqual(audio.mono.count, 43_200)
            return ["Complete offline phrase"]
        }, unload: {})
        let session = DirectDictationSession(voice: voice)
        let field = ProTestField()
        session.onResult = { _ in XCTFail("Offline recovery must never auto-insert") }
        let host = UIView()
        for slow in [false, true] {
            let id = session.result.begin(at: field.context)
            voice.start(in: host, phrase: id) { _ in
                if !slow { throw URLError(.notConnectedToInternet) }
                try? await Task.sleep(for: .seconds(10))
                return "Late reply"
            }
            mic.speech()
            mic.onAudio?(Data(count: 51_200), 0) // Still listening after 1.6 seconds.
            XCTAssertFalse(mic.stopped)
            let started = ContinuousClock.now
            mic.onAudio?(Data(count: 3_200), 0)
            XCTAssertTrue(mic.stopped)
            for _ in 0..<350 where session.result.pending() == nil && voice.offlineOffer == nil {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(passes.count, 1)
            let preparation = started.duration(to: try XCTUnwrap(passes.first))
            passes.removeAll()
            if slow {
                XCTAssertGreaterThanOrEqual(preparation, .seconds(2))
                XCTAssertLessThan(preparation, .seconds(5))
                XCTAssertGreaterThanOrEqual(started.duration(to: .now), .seconds(5))
                XCTAssertEqual(voice.takeOfflineOffer(id), "Complete offline phrase")
                XCTAssertNil(voice.takeOfflineOffer(id))
                try await Task.sleep(for: .milliseconds(50))
                XCTAssertNil(session.result.pending())
            } else {
                XCTAssertLessThan(preparation, .seconds(2))
                XCTAssertLessThan(started.duration(to: .now), .seconds(5))
                XCTAssertTrue(session.result.pending()?.recoveredOffline == true)
                XCTAssertNil(session.result.take(id, at: field.context, eligible: true, automatically: true))
                XCTAssertEqual(session.result.take(id, at: field.context, eligible: true), "Complete offline phrase")
                XCTAssertNil(session.result.take(id, at: field.context, eligible: true))
            }
        }
    }

    @MainActor func testProPreviewCoversSixtySecondsWithoutExceedingModelWindow() async {
        let preview = DictationPreview()
        let seen = expectation(description: "Tail remains visible")
        var ranges = [Range<Int>]()
        preview.start(snapshot: { Array(repeating: 0, count: 60 * 16_000) }, transcribe: { part, _ in
            XCTAssertLessThanOrEqual(part.mono.count, 15 * 16_000)
            let start = ranges.last?.upperBound ?? 0
            ranges.append(start..<(start + part.mono.count - part.skipStart - part.skipEnd))
            return [String(ranges.count)]
        }, show: { text in
            XCTAssertEqual(text, "12345")
            seen.fulfill()
        })
        await fulfillment(of: [seen], timeout: 3)
        preview.stop()
        XCTAssertEqual(ranges.last?.upperBound, 60 * 16_000)
        var frames = 0
        let recovered = await DictationPreview.complete(Array(repeating: 0, count: 60 * 16_000)) { part, _ in
            XCTAssertLessThanOrEqual(part.mono.count, 20 * 16_000)
            frames += part.mono.count - part.skipStart - part.skipEnd
            return [part.skipStart == 0 ? "First" : (part.skipEnd == 0 ? "Last" : "Middle")]
        }
        XCTAssertEqual(frames, 60 * 16_000)
        XCTAssertEqual(recovered, "FirstMiddleMiddleLast")
    }

    @MainActor func testAudioOnlyDictationAndRecoveryRespectTheLocalBurmeseDraftLimit() async throws {
        let source = String(repeating: "က္က", count: 3333)
        XCTAssertEqual(source.unicodeScalars.count, 9999)
        let mic = DictationCaptureFixture()
        let panel = WorkspacePanel(online: true, fullAccess: true, microphone: true, canInsert: true,
                                   proEnabled: { true }, current: { true }, capture: mic, close: {})
        defer { panel.retire() }
        var sends = 0
        panel.process = { request in
            sends += 1
            XCTAssertEqual(request.op, "dictate")
            XCTAssertNil(request.draft)
            if sends == 2 { throw URLError(.timedOut) }
            return ProReply(text: "ok")
        }
        panel.transcribePreview = { _, _ in ["next"] }
        panel.begin(TranslationField(anchor: HostContext(document: UUID(), before: source, after: "", selection: nil)))
        let views = descendants(panel)
        let dictate = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proDictate" } as? UIButton)
        let preview = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        let undo = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "workspaceUndo" } as? UIControl)
        for suffix in [" ok", " ok next"] {
            dictate.sendActions(for: .touchUpInside)
            mic.speech()
            dictate.sendActions(for: .touchUpInside)
            for _ in 0..<100 where !dictate.isEnabled { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(preview.text, source + suffix)
        }
        let instruct = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "proInstruction" } as? UIControl)
        instruct.sendActions(for: .touchUpInside)
        XCTAssertTrue(mic.stopped, "A spoken instruction would send the over-limit draft")
        XCTAssertEqual(sends, 2)
        undo.sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, source + " ok")
        undo.sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, source)
    }

    @MainActor func testProDraft() async throws {
        let mic = DictationCaptureFixture()
        let maximum = ProRequest(op: "intent", audio: Data(repeating: 255, count: 1_920_000),
                                 draft: String(repeating: "က", count: 10_000), cloud: true)
        XCTAssertLessThanOrEqual(try ProConnection.encoded(maximum).count, 2_800_000)
        let clipped = ProTestField()
        clipped.window = 6
        let original = clipped.context
        XCTAssertNotNil(original.insertPreview("long phrase", in: clipped))
        XCTAssertNil(original.insertPreview("long phrase", in: clipped))
        XCTAssertEqual(clipped.left, "Hello long phrase")
        let field = ProTestField()
        let anchor = field.context
        var permitted = true
        let panel = WorkspacePanel(online: true, fullAccess: true, microphone: true, canInsert: true,
                                   proEnabled: { true }, current: { permitted && anchor.matchesWorkspace(field.context) },
                                   capture: mic, close: {})
        panel.onContext = { anchor.matchesWorkspace($0) }
        defer { panel.retire() }
        func find(_ root: UIView, _ id: String) -> UIControl? {
            if let control = root as? UIControl, control.accessibilityIdentifier == id { return control }
            for view in root.subviews { if let found = find(view, id) { return found } }
            return nil
        }
        let dictate = try XCTUnwrap(find(panel, "proDictate") as? UIButton)
        let instruction = try XCTUnwrap(find(panel, "proInstruction"))
        let insert = try XCTUnwrap(find(panel, "proInsert"))
        let more = try XCTUnwrap(find(panel, "workspaceMore") as? UIButton)
        func clear() throws {
            more.sendAction(try XCTUnwrap(actions(more).first { $0.identifier.rawValue == "proClear" }))
        }
        let refine = try XCTUnwrap(find(panel, "proRefine") as? UIButton)
        let undo = try XCTUnwrap(find(panel, "workspaceUndo"))
        func refineDraft(_ style: String = "Natural") throws {
            refine.sendActions(for: .touchUpInside)
            try styleButton(style, in: panel).sendActions(for: .touchUpInside)
        }
        var requests = [ProRequest]()
        var confirmed = [String]()
        panel.insertText = { confirmed.append($0) }
        let reply = String(repeating: "နောက် Version မှာ ပါပါမယ်။ မနက်ဖြန် အကြောင်းပြန်ပေးပါမယ်။\n", count: 4) + "ကျေးဇူးတင်ပါတယ်။"
        panel.writingPreference = { $0.rawValue }
        panel.process = { request in
            if request.op != "style" { XCTAssertNil(request.preference) }
            requests.append(request)
            if request.style == "English" { return ProReply(text: "Arriving tomorrow.") }
            if request.style == "Natural", request.draft == "Coming soon." { return ProReply(text: "I’ll be there soon.") }
            return ProReply(text: request.op == "dictate" ? "Version အသစ်" :
                               (request.op == "style" ? "Coming soon." : reply))
        }
        panel.frame = CGRect(x: 0, y: 0, width: 390, height: 285)
        panel.layoutIfNeeded()
        let translate = try XCTUnwrap(find(panel, "workspaceTranslate"))
        XCTAssertGreaterThanOrEqual(dictate.frame.width, 44)
        XCTAssertTrue(translate.superview?.isHidden == true)
        XCTAssertTrue(insert.isHidden)
        XCTAssertFalse(insert.isEnabled)
        XCTAssertFalse(refine.isEnabled)
        XCTAssertNil(dictate.configuration?.title)
        XCTAssertFalse(more.isEnabled)
        XCTAssertFalse(undo.isEnabled)
        let liveDraft = Array(repeating: "Local draft", count: 15).joined(separator: "\n")
        panel.transcribePreview = { _, _ in [liveDraft] }
        let liveLabel = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        for button in [dictate, dictate, instruction] {
            button.sendActions(for: .touchUpInside)
            XCTAssertFalse(mic.stopped)
            mic.speech()
            if requests.count == 1 {
                for _ in 0..<100 where liveLabel.text?.hasSuffix("Local draft") != true {
                    try await Task.sleep(for: .milliseconds(20))
                }
                XCTAssertEqual(liveLabel.text, "Version အသစ် " + liveDraft)
                panel.layoutIfNeeded()
                let viewport = try XCTUnwrap(liveLabel.superview as? UIScrollView)
                XCTAssertGreaterThan(viewport.contentSize.height, viewport.bounds.height)
                XCTAssertGreaterThanOrEqual(viewport.bounds.maxY, liveLabel.frame.maxY)
                XCTAssertFalse(insert.isEnabled)
                XCTAssertEqual(requests.count, 1)
                let text = try XCTUnwrap(liveLabel.attributedText)
                let original = text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
                let pending = text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? UIColor
                if !UIAccessibility.isDarkerSystemColorsEnabled { XCTAssertNotEqual(original, pending) }
                mic.onAudio?(Data(count: 38_400), 0)
                XCTAssertFalse(mic.stopped)
                mic.onAudio?(Data(count: 25_600), 0)
            } else { button.sendActions(for: .touchUpInside) }
            XCTAssertTrue(mic.stopped)
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertTrue(insert.isEnabled)
            XCTAssertTrue(undo.isEnabled)
            XCTAssertTrue(refine.isEnabled)
        }
        XCTAssertEqual(requests.map(\.op), ["dictate", "dictate", "intent"])
        XCTAssertNil(requests.first?.draft)
        XCTAssertEqual(requests.last?.draft, "Version အသစ် Version အသစ်")
        XCTAssertEqual(field.left, "Hello ")
        panel.layoutIfNeeded()
        XCTAssertEqual(dictate.frame.midY, instruction.frame.midY, accuracy: 1)
        let preview = try XCTUnwrap(panel.subviews.compactMap { $0 as? UIScrollView }
            .flatMap { $0.subviews }.first { $0.accessibilityIdentifier == "proPreview" } as? UILabel)
        let scroll = try XCTUnwrap(preview.superview as? UIScrollView)
        let paragraph = try XCTUnwrap(preview.attributedText?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.alignment, .center)
        XCTAssertGreaterThan(paragraph.minimumLineHeight, preview.font.lineHeight)
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)
        XCTAssertGreaterThanOrEqual(scroll.contentSize.height, preview.frame.maxY)
        panel.frame.size = CGSize(width: 640, height: 199)
        panel.layoutIfNeeded()
        panel.layoutIfNeeded()
        XCTAssertGreaterThan(scroll.bounds.height, preview.font.lineHeight)
        XCTAssertFalse(translate.convert(translate.bounds, to: panel).intersects(dictate.convert(dictate.bounds, to: panel)))
        panel.frame.size = CGSize(width: 390, height: 285)
        panel.layoutIfNeeded()
        let picker = try XCTUnwrap(find(panel, "translationLanguage") as? UIButton)
        panel.frame.size = CGSize(width: 320, height: 220)
        panel.layoutIfNeeded()
        for key in [picker, translate, try XCTUnwrap(find(panel, "proContinuous")), dictate, instruction, insert] {
            XCTAssertGreaterThanOrEqual(key.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(key.bounds.height, 44)
        }
        XCTAssertEqual(picker.frame.maxX, translate.frame.minX, accuracy: 1)
        XCTAssertEqual(translate.convert(translate.bounds, to: panel).midY,
                       dictate.convert(dictate.bounds, to: panel).midY, accuracy: 1)
        let beforePicking = requests.count
        let beforeDirection = picker.accessibilityValue
        let menu = try XCTUnwrap(picker.menu)
        XCTAssertTrue(picker.showsMenuAsPrimaryAction)
        let targets = menu.children.compactMap { $0 as? UIAction }
        XCTAssertEqual(targets.map { $0.identifier.rawValue }, ["my", "en", "th", "ja", "ko"].map { "language." + $0 })
        let languagesMenu = try XCTUnwrap(menu.children.compactMap { $0 as? UIMenu }.first { $0.title == "More Languages" })
        let extras = languagesMenu.children.compactMap { $0 as? UIAction }.map(\.identifier.rawValue)
        XCTAssertTrue(extras.contains("language.zh-Hans"))
        XCTAssertTrue(extras.contains("language.hi"))
        XCTAssertEqual(requests.count, beforePicking)
        picker.sendAction(targets[1])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(requests.last?.draft, reply)
        XCTAssertEqual(requests.last?.style, "English")
        XCTAssertEqual(preview.text, "Arriving tomorrow.")
        let translatedDirection = picker.accessibilityValue
        XCTAssertTrue(translatedDirection?.hasSuffix(" to English") == true)
        XCTAssertTrue(refine.isEnabled)
        XCTAssertNil(find(panel, "replaceTranslation"))
        XCTAssertTrue(confirmed.isEmpty)
        try refineDraft("Professional")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(requests.last?.draft, "Arriving tomorrow.")
        XCTAssertEqual(preview.text, "Coming soon.")
        let reverse = picker.accessibilityValue
        XCTAssertTrue(reverse?.hasPrefix("English to ") == true)
        try refineDraft("Shorter")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(preview.text, "Coming soon.")
        try refineDraft()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(requests.last?.draft, "Coming soon.")
        XCTAssertEqual(requests.last?.style, "Natural")
        XCTAssertEqual(picker.accessibilityValue, reverse)
        undo.sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, "Coming soon.")
        undo.sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, "Arriving tomorrow.")
        XCTAssertEqual(picker.accessibilityValue, translatedDirection)
        undo.sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, reply)
        XCTAssertEqual(picker.accessibilityValue, beforeDirection)
        XCTAssertTrue(confirmed.isEmpty)
        try refineDraft()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(insert.isEnabled)
        XCTAssertEqual(field.left, "Hello ")
        panel.layoutIfNeeded()
        XCTAssertEqual(dictate.frame.midY, insert.frame.midY, accuracy: 1)
        insert.sendActions(for: .touchUpInside)
        XCTAssertEqual(confirmed.last, "Coming soon.")
        XCTAssertEqual(field.left, "Hello ")
        try clear()
        XCTAssertEqual(field.left, "Hello ")
        XCTAssertEqual(field.context.after, " World")
        // Pasting is a local preview. Refining must not silently insert clipboard content.
        let count = requests.count
        let paste = try XCTUnwrap(find(panel, "proPaste") as? UIPasteControl)
        XCTAssertFalse(paste.isHidden)
        panel.paste(itemProviders: [NSItemProvider(object: "Hello မြန်မာ" as NSString)])
        for _ in 0..<40 where !insert.isEnabled { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertEqual(preview.text, "Hello မြန်မာ")
        XCTAssertEqual(requests.count, count)
        XCTAssertTrue(insert.isEnabled)
        XCTAssertTrue(refine.isEnabled)
        XCTAssertEqual(field.left, "Hello ")
        let send = panel.process
        panel.process = { _ in throw ProConnection.Failure.busy }
        try refineDraft()
        try await Task.sleep(nanoseconds: 100_000_000)
        let retry = try XCTUnwrap(find(panel, "proRetry"))
        XCTAssertFalse(retry.isHidden)
        XCTAssertEqual(preview.text, "Hello မြန်မာ")
        XCTAssertEqual(field.left, "Hello ")
        panel.process = send
        retry.sendActions(for: .touchUpInside)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(retry.isHidden)
        XCTAssertEqual(requests.count, count + 1)
        XCTAssertEqual(requests.last?.draft, "Hello မြန်မာ")
        XCTAssertEqual(field.left, "Hello ")
        insert.sendActions(for: .touchUpInside)
        XCTAssertEqual(confirmed.last, "Coming soon.")
        XCTAssertEqual(field.left, "Hello ")
        try clear()
        XCTAssertEqual(field.left, "Hello ")
        let continuous = try XCTUnwrap(find(panel, "proContinuous"))
        panel.layoutIfNeeded()
        let stopPosition = continuous.center
        continuous.sendActions(for: .touchUpInside)
        mic.onAudio?(Data(count: 200_000), 0)
        XCTAssertFalse(mic.stopped)
        let first = requests.count
        for _ in 0..<2 {
            mic.speech()
            mic.onAudio?(Data(count: 56_000), 0)
            try await Task.sleep(for: .milliseconds(60))
            panel.layoutIfNeeded()
            XCTAssertEqual(continuous.center, stopPosition)
            XCTAssertTrue(insert.isHidden)
            XCTAssertTrue(translate.superview?.isHidden == true)
        }
        XCTAssertFalse(mic.stopped)
        continuous.sendActions(for: .touchUpInside)
        XCTAssertTrue(mic.stopped)
        try await Task.sleep(nanoseconds: 160_000_000)
        XCTAssertEqual(requests.count, first + 2)
        XCTAssertFalse(insert.isHidden)
        XCTAssertTrue(translate.superview?.isHidden == false)
        XCTAssertEqual(field.left, "Hello ")
        let normal = panel.process
        // A silent host edit while Refine is in flight must not replace the local preview.
        panel.process = { _ in
            field.left = "Changed elsewhere"
            return ProReply(text: "Late reply", raw: "Late transcript")
        }
        try refineDraft()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(field.left, "Changed elsewhere")
        XCTAssertEqual(preview.text, "Version အသစ် Version အသစ်")
        field.left = "Hello "
        panel.process = { _ in ProReply(text: " \n ") }
        try refineDraft()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(preview.text, "Version အသစ် Version အသစ်")
        // The compact panel must distinguish silence from an empty transcript
        // without hiding the draft or wrapping the retry message.
        let status = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "proStatus" } as? UILabel)
        XCTAssertNotEqual(SpeechProblem.noTranscript.message, SpeechProblem.insufficientSpeech.message)
        var uploads = 0
        panel.process = { _ in uploads += 1; return ProReply(text: "", raw: "") }
        for (spoken, problem) in [(false, SpeechProblem.insufficientSpeech), (true, SpeechProblem.noTranscript)] {
            dictate.sendActions(for: .touchUpInside)
            if spoken { mic.speech() }
            mic.onAudio?(Data(count: 192_000), 0)
            for _ in 0..<80 where status.text != problem.message { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(uploads, spoken ? 1 : 0)
            XCTAssertEqual(status.text, problem.message)
            panel.layoutIfNeeded()
            let width = (problem.message as NSString).size(withAttributes: [.font: status.font!]).width
            XCTAssertLessThanOrEqual(width, status.bounds.width + 1)
            XCTAssertEqual(preview.text, "Version အသစ် Version အသစ်")
        }
        panel.process = { _ in throw ProConnection.Failure.limited }
        instruction.sendActions(for: .touchUpInside)
        mic.speech()
        mic.onAudio?(Data(count: 56_000), 0)
        XCTAssertTrue(mic.stopped)
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(field.left, "Hello ")
        // Recover the in-flight, queued and still recording parts in order.
        panel.process = { _ in throw URLError(.timedOut) }
        var pass = 0
        panel.transcribePreview = { _, _ in pass += 1; return ["part" + String(pass)] }
        continuous.sendActions(for: .touchUpInside)
        for _ in 0..<2 { mic.speech(); mic.onAudio?(Data(count: 56_000), 0) }
        mic.speech()
        for _ in 0..<100 where !insert.isEnabled { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(mic.stopped)
        XCTAssertEqual(preview.text, "Version အသစ် Version အသစ် part1 part2 part3")
        XCTAssertEqual(field.left, "Hello ")
        undo.sendActions(for: .touchUpInside)
        XCTAssertEqual(preview.text, "Version အသစ် Version အသစ်")
        instruction.sendActions(for: .touchUpInside)
        mic.speech()
        instruction.sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(pass, 3)
        XCTAssertEqual(preview.text, "Version အသစ် Version အသစ်")
        panel.process = normal
        try clear()
        // A revoked session must stop on the next buffer and never upload.
        let alreadySent = requests.count
        dictate.sendActions(for: .touchUpInside)
        mic.speech()
        permitted = false
        mic.speech()
        XCTAssertTrue(mic.stopped)
        XCTAssertEqual(requests.count, alreadySent)
        permitted = true
        dictate.sendActions(for: .touchUpInside)
        mic.speech()
        dictate.sendActions(for: .touchUpInside)
        field.left = "Other text"
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(requests.count, alreadySent)
        XCTAssertEqual(field.left, "Other text")
        field.left = "Hello "
        // A cursor change must stop capture and cancel a segment already queued to send.
        continuous.sendActions(for: .touchUpInside)
        mic.speech()
        mic.onAudio?(Data(count: 56_000), 0)
        XCTAssertFalse(mic.stopped)
        field.left = "Other text"
        panel.observe(field.context)
        XCTAssertTrue(mic.stopped)
        field.left = "Hello "
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(field.left, "Hello ")
        XCTAssertEqual(preview.text, "")
        XCTAssertEqual(requests.count, alreadySent)
        panel.retire()
        XCTAssertTrue(mic.stopped)
    }
}

@MainActor private final class ProTestField: BurmeseEditHost {
    let id = UUID()
    var left = "Hello "
    var window = Int.max
    var context: HostContext { HostContext(document: id, before: String(left.suffix(window)), after: " World", selection: nil) }
    var hasText: Bool { true }
    func insert(_ text: String) { left += text }
    func mark(_ text: String) { XCTFail() }
    func unmark() { XCTFail() }
    func deleteBackward() { if !left.isEmpty { left.removeLast() } }
    func moveCaret(byUTF16 offset: Int) { XCTFail() }
}
