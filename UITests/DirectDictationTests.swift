import UIKit
import XCTest
import os
import Translation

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
                XCTAssertEqual(utterance.mono.count, 16_000)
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
        dictation.finish()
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
        var audioCount = 0, interruptions = 0
        capture.onAudio = { data, _ in XCTAssertEqual(data, Data([1, 0])); audioCount += 1 }
        capture.onInterrupted = { _ in interruptions += 1 }
        capture.start(in: UIView())
        capture.handleMessage(["type": "audio", "token": 1, "data": "invalid!"])
        capture.handleMessage(["type": "audio", "token": 1, "data": Data([1, 0]).base64EncodedString()])
        capture.stop()
        capture.start(in: UIView())
        capture.handleMessage(["type": "interrupted", "token": 1])
        capture.handleMessage(["type": "audio", "token": 1, "data": Data([1, 0]).base64EncodedString()])
        capture.handleMessage(["type": "interrupted", "token": 2])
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
                XCTAssertEqual(problem.message, "စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။")
            }
        }
    }
}

final class DirectTranslationTests: XCTestCase {
    @MainActor func testNativeTranslationButtonAndBurmeseNoticeHeight() throws {
        for (style, title) in [(TranslationButton.Style.review(.replace), "အစားထိုးပါ"), (.review(.append), "အောက်မှာထည့်ပါ"),
                               (.primary, "Try Again"), (.primary, "Set Up in MBoard"), (.primary, "Download")] {
            let button = TranslationButton.make(title, identifier: "action", style: style)
            // UIKit applies the minimum tap height when the stack lays out its buttons.
            let row = UIStackView(arrangedSubviews: [button])
            row.frame.size = row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            row.layoutIfNeeded()
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44, title)
            if case .review = style {
                XCTAssertEqual(button.configuration?.buttonSize, .medium)
                XCTAssertEqual(button.configuration?.background.backgroundInsets, .zero)
                XCTAssertEqual(button.bounds.height, 44, accuracy: 0.5, title)
            } else {
                XCTAssertEqual(button.configuration?.buttonSize, .small)
            }
            let expected: UIButton.Configuration
            if #available(iOS 26, *), case .review = style {
                expected = .glass()
            } else {
                expected = .gray()
            }
            XCTAssertEqual(button.configuration?.baseBackgroundColor, expected.baseBackgroundColor, title)
            XCTAssertEqual(button.configuration?.baseForegroundColor, style == .review(.replace) ? .systemRed : .systemBlue, title)
            if !TranslationTypography.containsMyanmar(title) {
                let label = try XCTUnwrap(button.titleLabel)
                XCTAssertEqual(label.center.y, button.bounds.midY, accuracy: 1, title)
                XCTAssertEqual(label.center.x, button.bounds.midX, accuracy: 1, title)
            }
            XCTAssertEqual(button.configuration?.attributedTitle.map { String($0.characters) }, title)
        }
        let notice = SuggestionButton(type: .system)
        notice.frame = CGRect(x: 0, y: 0, width: 245, height: KeyboardSizing.toolbarHeight)
        notice.usesFullTitleHeight = true
        notice.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
        notice.setTitle("အောက်တွင်ထည့်သွင်းလိုက်ပါပြီ", for: .normal)
        notice.layoutIfNeeded()
        let label = try XCTUnwrap(notice.titleLabel)
        XCTAssertEqual(label.bounds.height, notice.bounds.height, accuracy: 1)
        XCTAssertEqual(label.center.y, notice.bounds.midY, accuracy: 1)
    }

    @MainActor func testTranslationCloseUsesNativeControlAboveThePreview() throws {
        let panel = TranslationReviewPanel(canReplace: true)
        panel.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        var closed = false
        TranslationButton.installClose(in: panel.header) { _ in closed = true }
        panel.layoutIfNeeded()
        let close = try XCTUnwrap(panel.header.subviews.first { $0.accessibilityIdentifier == "cancelTranslation" } as? UIButton)
        XCTAssertEqual(close.buttonType, .close)
        XCTAssertEqual(close.frame, CGRect(x: 16, y: 12, width: 44, height: 44))
        XCTAssertLessThanOrEqual(close.frame.maxY, panel.preview.frame.minY + panel.preview.contentInset.top)
        close.sendActions(for: .touchUpInside)
        XCTAssertTrue(closed)
    }

    @MainActor func testTranslationPanelKeepsBothActionsAndBurmeseSpacing() throws {
        for canReplace in [false, true] {
            let panel = TranslationReviewPanel(canReplace: canReplace)
            panel.frame = CGRect(x: 0, y: 0, width: 320, height: 226)
            let paragraph = "ကျောင်းသို့ သွားကြည့်ကြရအောင်။\n\nအောက်တွင်ထည့်သွင်းလိုက်ပါပြီ"
            panel.preview.result = [paragraph, paragraph].joined(separator: "\n")
            panel.layoutIfNeeded()
            let footer = try XCTUnwrap(panel.arrangedSubviews.last as? UIStackView)
            let actions = try XCTUnwrap(footer.arrangedSubviews.last as? UIStackView)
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

    @MainActor func testExpansionRequiresMoreThanOneExtraRenderedLine() {
        let scroll = TranslationResultScroll(frame: CGRect(x: 0, y: 0, width: 320, height: 160))
        var requests = 0
        scroll.requestExpansion = { requests += 1; return true }
        scroll.result = "Short"
        scroll.layoutIfNeeded()
        XCTAssertEqual(requests, 0)
        let sample = UILabel()
        sample.numberOfLines = 0
        sample.font = .preferredFont(forTextStyle: .subheadline)
        sample.text = "One\nTwo\nThree"
        scroll.frame.size.height = 20 + ceil(sample.sizeThatFits(scroll.bounds.size).height)
        scroll.result = "One\nTwo\nThree\nFour"
        scroll.layoutIfNeeded()
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)
        XCTAssertEqual(requests, 0)
        scroll.result = "One\nTwo\nThree\nFour\nFive"
        scroll.layoutIfNeeded()
        XCTAssertEqual(requests, 1)
        scroll.contentOffset.y = 12
        scroll.layoutIfNeeded()
        XCTAssertEqual(requests, 1)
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

    private func stagedModel() throws -> (directory: URL, source: URL) {
        guard let directory = ProcessInfo.processInfo.environment["MBOARD_TEST_TRANSLATION_DIRECTORY"] else {
            throw XCTSkip("Set MBOARD_TEST_TRANSLATION_DIRECTORY to the verified model and reference set.")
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
        return (staging, src)
    }

    @MainActor func testOneLetterMemoryRecoveryRetriesOnceAndChecksDraft() async throws {
        let directory = try stagedModel().directory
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

    func testOfflineTranslationsAndInputLimit() async throws {
        let (staging, src) = try stagedModel()
        struct Example: Decodable { let source, english: String }
        let lines = try String(contentsOf: src.appendingPathComponent("reference.jsonl"), encoding: .utf8).split(separator: "\n")
        XCTAssertGreaterThanOrEqual(lines.count, 10)
        for line in lines {
            let example = try JSONDecoder().decode(Example.self, from: Data(line.utf8))
            let result = try await OfflineTranslator.shared.translate(example.source, directory: staging)
            XCTAssertEqual(result, example.english)
        }
        // The previous 36 MiB preflight rejected this short second request.
        // Force both load-time and mid-pass failures, then retry on the same actor.
        let example = try JSONDecoder().decode(Example.self, from: Data(lines[0].utf8))
        let mib = 1024 * 1024
        let memory = OSAllocatedUnfairLock(initialState: [Int]())
        let translator = OfflineTranslator(headroom: {
            memory.withLock { values in values.isEmpty ? 26 * mib : values.removeFirst() }
        })
        for budget in [[0, 0], [26 * mib, 8 * mib, 8 * mib]] {
            memory.withLock { $0 = budget }
            do {
                _ = try await translator.translate(example.source, directory: staging)
                XCTFail("Insufficient headroom must stop the English pass")
            } catch OfflineTranslator.Failure.memory {}
            let recovered = try await translator.translate(example.source, directory: staging)
            XCTAssertEqual(recovered, example.english)
        }
        memory.withLock { $0 = [18 * mib, 26 * mib] }
        let afterRelief = try await translator.translate(example.source, directory: staging)
        XCTAssertEqual(afterRelief, example.english)
        let native = try EnglishTranslator(directory: staging.path)
        let dense = String(repeating: "က🪷", count: 100)
        XCTAssertFalse(native.fitsInput(dense))
        let parts = try TranslationDraft.parts(dense, fits: native.fitsInput)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.map(\.text).joined(), dense)
        XCTAssertTrue(parts.allSatisfy { native.fitsInput($0.text) })
        do {
            _ = try native.translate(dense, cancelled: { _ in false })
            XCTFail("A token-heavy input must be rejected before decoding")
        } catch { XCTAssertTrue(error.localizedDescription.contains("shorter")) }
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

    func testLanguageMenuAndDefault() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(TranslationTarget.preferred(in: defaults), .english)
        defaults.set("", forKey: TranslationTarget.lastUsedKey)
        XCTAssertEqual(TranslationTarget.preferred(in: defaults), .english)
        defaults.set("th", forKey: TranslationTarget.lastUsedKey)
        if #available(iOS 18, *) {
            XCTAssertEqual(TranslationTarget.preferred(in: defaults), .thai)
        } else {
            XCTAssertEqual(TranslationTarget.preferred(in: defaults), .english)
        }
        let languages = TranslationLanguages(supported: [.japanese, .thai, .chinese, .korean])
        XCTAssertEqual(languages.choices(for: .chinese).quick, [.english, .japanese, .thai, .korean])
        XCTAssertEqual(languages.choices(for: .chinese).more, [.chinese])
    }
}
