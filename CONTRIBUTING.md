# Contributing to MBoard

For the optional MBoard Pro backend, follow the [server test guide](server/README.md#run-the-tests). Keep deployment settings outside the public tree.

For Android, follow the [Android build and test guide](android/README.md#build) from `android/`. The instructions below cover the iOS app and keyboard extension.

## Choose the smallest useful run

- **Routine** — Run the affected Swift package tests, for example `swift test --filter HostEditingTests` for editing. For dictation Undo, include a length-limited field where a repeated phrase overlaps existing text and a clipped window beside a combining mark. For keyboard UI changes, also run a representative practice-field flow. Android has [its own quick check](android/README.md#build).
- **Feature changes** — Select the relevant checks below. Keep regression coverage for distinct failures, especially lost text, unintended edits, private data and recording recovery. Use the [test guidelines](AGENTS.md#keeping-tests-focused) to decide what belongs in the suite.
- **Release** — With local translation and voice packs ready, run `MBOARD_TEST_RELEASE_PACKS=1 swift test`. Run the app-hosted suite, keyboard and recorder integration on phone and tablet, and the relevant device checks. Schedule real downloads, stress runs and store captures separately. Some cases require incompatible starting states, such as a missing versus installed language pack.

## Build from source

1. Install Xcode with an iOS simulator runtime, CMake, Ninja, and [uv](https://docs.astral.sh/uv/). Select the full Xcode developer directory with `xcode-select` if necessary. The preparation script uses uv to provide Python 3.12 and its conversion/build dependencies; alternatively set `ORT_PYTHON` to a Python 3.12 environment with ONNX Runtime 1.24.2, onnx 1.23.2, onnx-ir 1.2.0, numpy 2.5.5, packaging and flatbuffers installed.
2. From the repository root, run `Scripts/prepare-dictation.sh`. The generated model is excluded from Git and required even when direct dictation is off. The script verifies the pinned upstream downloads and quantizes the model. To reuse the pinned source model from a local MSpeech checkout, run `Scripts/prepare-dictation.sh /path/to/mspeech`. The optional `REBUILD_ORT=1` also builds the old reduced runtime for comparison.
3. The same preparation command builds SentencePiece for devices and both ARM64 and x86_64 simulators. To rebuild just the translation tokenizer, run `Scripts/build-sentencepiece.sh`.
4. [Prepare Read Aloud](#prepare-read-aloud) before the first build. Open `MBoard.xcodeproj`, select the **MBoard** scheme and an iPhone or iPad simulator, then choose **Product → Run**. Xcode installs the practice app and its keyboard extension together.
5. For a device build or archive, install CocoaPods (tested with 1.17.0) and run `Scripts/prepare-handwriting.sh` from the root. Repeat after a lockfile or toolchain change. The script builds pinned device libraries separately. The app embeds one extension-safe MBoardInk framework. Check both executables with `otool -L` for the same `@rpath/MBoardInk.framework/MBoardInk` reference. Keep using `MBoard.xcodeproj`. Simulator builds skip these libraries.
6. For your own iPhone or iPad, select your development team under **Signing & Capabilities** for the **MBoard**, **Keyboard** and **VoiceActivity** targets. Use a unique app bundle identifier and give the extension the same prefix, for example `org.example.mboard` and `org.example.mboard.keyboard`. Register the same two App Groups in `Shared/MBoard.entitlements` and `App/MBoard.entitlements`. Use an App Attest distribution profile for the Release app. Set the preferences group in `Core/KeyboardPreferences.swift` and the dictation group in `Core/DictationBridge.swift`. To test with your own signed MSpeech build, configure it to use the same dictation group. Select your paired device and run the app.

### Check Burmese handwriting

The menu and editing flow checks that a stroke disables Return, removing it restores Return, and two taps insert two newlines without leaving handwriting. It also checks that holding Backspace clears multiple spaces and releasing it preserves the next input. On device, hold through multiple strokes into the draft and release, then check cancellation by dragging off the button. Select text while holding Backspace. Confirm the selection survives the repeat and a new tap erases it.

Run `swift test` for the shared-store fixtures. Run `HandwritingTests`, `TypingTests/testHandwritingMenuAndEditing`, `TypingTests/testHandwritingAutomaticSend` (empty-field Send availability) and `TypingTests/testHandwritingSetup` in MBoardUITests on both phone and tablet simulators. On a wide iPad check the vertical actions beside the pad and verify that a short or narrow keyboard keeps the bottom row. The pinned SDK lacks an arm64 simulator binary. Simulators support drawing and editing, and only the test target supplies recognition results.

Before shipping, use a signed iPhone or iPad to test a fresh install, missing-model hint, offline download failure, retry in the app and offline recognition from another app with Full Access off and on. Check Pencil and finger input, process restarts, removal and redownload, and memory warnings while moving between handwriting, speech and translation. The SDK cache layout is undocumented. Verify these flows again on every SDK upgrade. Check the archive’s privacy report and include the generated SDK notices.

### Prepare the translation download

Use Python 3.14 with NumPy 2.5.5. Put the original `model.safetensors` and `tokenizer.model` from [Freococo MyanmarTranslator 210M Pro](https://huggingface.co/freococo/MyanmarTranslator-210M-Pro/tree/a54829110fb5e663fadd427c13270fde8636060c) in a local source directory. Run `python3 Scripts/pack-translation.py /path/to/source releases/translation-v1` with a fresh destination. The script verifies the original files, the 10-bit download and the reconstructed BF16 weights against the pinned SHA-256 hashes.

With those files present, `MBOARD_TEST_RELEASE_PACKS=1 swift test --filter TranslationPackTests` and the Android `ModelPackTest` suite also install the full release. Check a clean download, pause, resume, removal and redownload. Run `swift test --filter TranslationModelTests` to check interrupted copy cleanup and the shared publisher lock. Upgrade with the shared model installed and verify that translation works offline without a prompt. Publish all five files together as a versioned GitHub release. Keep the APK marked latest. Never replace released files in place.

On a disposable simulator without an installed model, run `TypingTests/testTranslationModelInstall` with `TEST_RUNNER_MBOARD_TEST_TRANSLATION_INSTALL=1`. It downloads the pack and checks that the app reuses it after relaunch. To test resume, first copy the tokenizer and weights into the app’s `Library/Caches/translation-v1` and truncate the end of `model.q10`.

### Prepare Read Aloud

Check that English translations use system speech and ordinary English reader text still uses Nara. In `testKeyboardTranslationAfterUpgrade`, verify an empty draft leaves keys available for immediate typing. `testReadCopiedTextWithEmptyFieldAndDraft` covers explicit clipboard access from the menu.

For system voices, use a simulator with Thai speech installed. Run `ShortcutTests/SpeechPreviewTests/testSystemPlaybackSkipsNaraAndStopsCleanly` and, with MBoard enabled, `MBoardUITests/TypingTests/testSystemVoiceReadsThaiDraftWithoutExporting`. Check missing voices and headphone disconnection on hardware before release.

Both keyboards use the same downloadable Mixed INT4/INT8 packs. For a normal build, prepare the pronunciation rules, English dictionary and renderer from the repository root with Python 3.11+ and curl. These commands skip all voice weights and need no Python packages.

```sh
python3 Scripts/voices/fetch.py
python3 android/tools/prepare_nara.py
Scripts/prepare-reader.sh
```

The first command verifies the pinned Nara frontend, notices and vocabulary. The second verifies the ONNX Runtime Web npm archive and CMUdict 1.1.1 wheel, then stages the renderer and pronunciation assets. Keep `Scripts/voices/.build/` for offline rebuilds. You can supply the npm archive with `--runtime PATH`. The third command verifies Microsoft’s ONNX Runtime 1.24.2 NuGet package and stages its static device and simulator libraries for the app, keyboard and dictation tests. MSpeech Lite and the keyboard use JavaScriptCore for the shared pronunciation rules. The keyboard maps one converted Nara voice and retains WebKit for fallback. Android uses the ONNX Runtime AAR. With Node installed, run `python3 android/tools/check_nara.py` to compare both platforms’ shared pronunciation code with the pinned Python frontend and test compound names without Array.flatMap on older Android WebViews.

Ordinary builds use the checked-in conversion plans. When updating the voice packs, regenerate the plans and manifest together on Apple silicon with `python3 Scripts/voices/keyboard_plans.py` after staging the full runtime and all four verified release ZIPs. Use a separate environment with numpy 2.5.5, onnx 1.24.0 and onnxruntime 1.24.2. Graph serialization can change between runs. Keep the resulting hashes paired with the generated plans. Run `MBOARD_TEST_RELEASE_PACKS=1 swift test -c release --filter ReadingVoiceTests` to check all converted files, replacement and removal.

On an ARM simulator, run `ShortcutTests/SpeechPreviewTests/testMappedKeyboardVoicesAndRecovery` for native rendering, replay, damaged-cache fallback, WebKit reuse and repair. Prefix xcodebuild with `TEST_RUNNER_MBOARD_TEST_RELEASE_PACKS=1` for all speakers and pass `SWIFT_OPTIMIZATION_LEVEL=-O GCC_OPTIMIZATION_LEVEL=3` so the converter and the simulator’s copy of the decoder use optimized code. During a requested hardware check, open MBoard to prepare the selected voice, then check for both mapped files in the shared `Library/Caches/MBoardKeyboardVoice` directory. Reopen the panel several times and check for gaps and memory warnings. Switch voices, reopen MBoard and check the previous cache is replaced.

For real playback, download a voice in MBoard on the test simulator first. Fetch the local test packs from the repository root with `gh release download voices-v1 --pattern 'nara-*-mixed.zip' --dir releases/voices-v1 --skip-existing`. Run `ShortcutTests/SpeechPreviewTests` for native playback and Saved Audio, plus keyboard preview and WebKit recovery. Run this suite before the Saved Audio UI tests on a fresh simulator so the test voice is installed. Use `ClipboardReaderTests/testPreviewPasteRejectsChangedClipboardAndAllowsImmediateRetry`, `TypingTests/testReadAloudParagraphPlayback` and `TypingTests/testReadAloudCopiedTextKeepsDraft` with a synthetic clipboard and MBoard enabled. Check that the preview and Copy stay visible during playback. Run `TypingTests/testReadAloudWithoutVoiceKeepsDraft` before installing a voice to check inline setup and Back. During a requested device pass, check memory, headphone removal, host changes and starting dictation after Stop.

For the MSpeech Lite reader, run `VoiceNotesTests/testReaderScrollsAndEditsLongDraft` on an iPhone simulator to check scrolling and the reachability of playback controls with a long draft.

For iOS Saved Audio, run `swift test --filter SavedAudioTests`, `ShortcutTests/SpeechPreviewTests`, `ClipboardReaderTests/testSpeechControlsAtCompactWidths`, `TypingTests/testKeyboardSavePersistsWithoutPlayback`, `VoiceNotesTests/testSavedReadingInBothTabs` and `VoiceNotesTests/testCancellingQueuedPlaybackKeepsReading`. Use a disposable simulator with MBoard enabled. The keyboard test changes Full Access and restores the original value. The MSpeech tests use a synthetic clipboard and real offline exports. The two-tab test checks that Play in the reader reuses the ready file and that clearing the draft removes its status. It cancels Clear History, then confirms it and checks that the saved reading survives. The hosted tests check recovery from damaged or missing audio.

On a phone, save a long passage during playback in another app, dismiss the keyboard, then open MBoard. Request Play during preparation and switch apps. Check that returning to MBoard prepares the complete passage silently, that both tabs show the same item, and that sharing the M4A preserves its selected speed. Check a removed voice before and after preparation.

Run `swift test --filter SavedAudioTests` for the 5,000 and 10,000 written-unit limits, UTF-8 bounds and section integrity. Use `TypingTests/testReadAloudCopiedTextKeepsDraft` and `VoiceNotesTests/testReaderPasteLimitKeepsPreviousDraft` on an iPhone simulator to check accepted and rejected pastes. The clipboard provider test also checks cancellation with an unchanged clipboard. Check that Clear followed by Undo during a slow paste keeps the restored draft. Run `swift test --filter SpeechMemoryTests` for bounded look-ahead and `ShortcutTests/SpeechPreviewTests/testMultipleParagraphsDrainAfterPauseAndResume` for native playback through the final paragraph, replay at another speed and idle release. Run `ShortcutTests/SpeechPreviewTests/testReplayResumesStoppedStreamAndRejectsStaleOrPartialAudio` to verify native prefix reuse, exact sample replay, cache eviction and export eligibility. Use `ShortcutTests/SpeechPreviewTests/testReaderAndTextOnlyNotesShareModelButDiscardPriorPassage` for transitions from synthesized text through file playback to a text-only note, and cleanup between sources. Use the Freococo sample with `ShortcutTests/ShortcutTests/testShortcutCompletionAndContinuousRecognition` to verify recognition when changing the app runtime. For sustained playback, try 500 written units of punctuated Burmese, 1,000 without sentence punctuation and 2,000 mixing Burmese and English. Record the voice and playback speed. Measure time to the first buffer separately from the number and duration of gaps after playback starts. Check Stop and reuse on shorter passages and let the longest passage finish. A lower startup time can come at the cost of more gaps even when memory is available.

Both apps use the four AAC samples and checksum catalog in `android/app/src/main/assets/voices`. Htet Myat was added to `voices-v1` after the original SHA256SUMS file. Use the catalog to verify all four downloads. Keep existing public assets intact and the Android APK marked latest.

Only when preparing **new voice packs** on macOS, create a Python 3.12 environment with `Scripts/voices/requirements-quant.txt`. Run the normal preparation above, then use that environment to run `python Scripts/voices/fetch.py --weights`, `python Scripts/voices/compress.py` and `python Scripts/voices/mobile_voices.py /path/to/new-output`. The last script uses Node, ONNX Runtime and afconvert. It requires a new directory and stages the ZIPs and checksums there, with samples and the catalog under `voices/`. Review them before copying anything into the app. Change versioned paths and the tag together for a new revision.

Run `MBOARD_TEST_RELEASE_PACKS=1 swift test --filter ReadingVoiceTests` with all four local release ZIPs present to exercise real installs. On a disposable iPhone simulator set `TEST_RUNNER_MBOARD_TEST_VOICE_DOWNLOAD=1` and run `TypingTests/testReadingVoiceDownload` and `VoiceNotesTests/testReaderPicksUpBackgroundVoiceDownload`. Start with Shoon and Thazin uninstalled. Before downloading voices, run `VoiceNotesTests/testFirstVoiceSetupKeepsDraftAndOffersOfflineSamples` and `TypingTests/testReadAloudWithoutVoiceKeepsDraft` to check setup in the app and keyboard. To check the upgrade notice with the background download test, use a disposable simulator with previous MBoard transcripts and no downloaded voices, then set `TEST_RUNNER_MBOARD_TEST_VOICE_UPGRADE=1` before first launch of the new build. The reader test closes the manager during a real Thazin download, checks that the picker refreshes without changing the selected voice, then removes the test download. Use `TEST_RUNNER_MBOARD_TEST_VOICE_KEYBOARD=1` for `TypingTests/testReadingVoiceKeyboard` on a simulator with MBoard enabled and Shoon installed. For Android, set `ANDROID_SERIAL` to a disposable emulator. From `android/` run `bash ci/smoke.sh voices ../releases/voices-v1`. This clears the emulator’s MBoard data and stages all four ZIPs in its debug cache. The suite checks each clip, installs the packs, renders a phrase with all four downloaded voices and tests removal and fallback. Test switching in the Read Aloud header after selecting a downloaded voice and retry after a paused transfer.

For 0.8.5, check that an upgrade from 0.7.0, 0.7.1, 0.7.2 or 0.8.0 retains the selected download and saved readings. Also check older upgrades with a downloaded voice and with only the previously bundled Htet Myat. Existing downloads should stay selected. Without an installed voice, check the one-time setup guidance and play each sample offline.

### Check keyboard speech threads

After preparing the web assets, use Node 22+, Chromium and Playwright Core (tested with 1.66.1). Install `playwright-core` in a parent directory of the checkout. Compare the Htet Myat ZIP's byte count and SHA-256 with `android/app/src/main/assets/voices/catalog.json` before extracting it outside the repo. From the repo root run

```sh
CHROMIUM=/usr/bin/chromium node Scripts/voices/check-web-speech.mjs /path/to/unpacked-htet-myat
```

The test intercepts requests for a synthetic HTTPS origin and uses local files. It checks rejection without isolation, blocked workers, copied memory, a stalled worker and a simulated ORT downgrade. A fresh plain page renders the single-thread baseline. Isolated pages run with two threads (hidden constructor) and three threads. Check live workers and equal sample counts. Times are milliseconds from setup to model readiness and to first PCM. Cost is summed inference seconds per second of PCM. Append `--wide` to try 144 frames after two windows. This harness cannot measure the keyboard's IPC, playback gaps or WebKit's handling of a private scheme.

Build the keyboard for iOS 16 and current iOS. On a supported simulator run the hosted `SpeechPreviewTests`, including `testFreshSingleThreadPageRendersAndReplaysAfterSetupFailure`, `testThreadedSetupRetriesOnceAndIgnoresRetiredPage`, `testStopDuringThreadedSetupPreventsRetry` and the terminated-preview, early Play and idle tests. Run the paragraph and clipboard UI tests above. On a simulator known to support shared WebAssembly memory (iOS 27.2), set `TEST_RUNNER_MBOARD_TEST_SPEECH_THREADS=1` for `testThreadedPageRendersWithoutFallingBack`. This checks that the original page renders audio with two threads and accepts larger packets after switching from 88 to 144 frames. It then simulates a first-window failure on a new passage and verifies recovery on a fresh single-thread page. Run `testKeyboardSpeechPerformanceLimits` for thermal, processor, memory and Low Power Mode thresholds. Otherwise a working single-thread fallback could hide a regression. For a Debug-only fault injection, replace the threaded warm-up body in the WebKit call with `if (threads > 1) await new Promise(() => {});` before the normal warm-up. Expect one new page at about 15 seconds and the original passage once. Repeat with an exception, Stop, dismissal and a memory warning during setup. Check that cancellation never revives a page. Undo the injection.

For the iPhone 15 Plus, use synthetic drafts only, offline with Htet Myat, Low Power Mode off and a cool device. Add `SPEECH_METRICS` to the Keyboard target's Debug active compilation conditions. Compare `SPEECH_SINGLE`, no override (two requested when eligible), then `SPEECH_THREE`. Rebuild between configurations and rotate the order over three runs. Check the actual **Speech ready** count. Two load events followed by ready at one indicate fallback. In a separate Instruments run confirm concurrent WebContent worker CPU activity during inference. If the private origin never isolates, report single-thread results only.

- Use the same 500, 1,000 and 2,000 unit passages above at 1× and 1.2×. Separate immediate Play after opening, Play after preview preparation, and replay. Time **play** to first **enqueue** and confirm audible onset separately. Count and sum **empty** to next **enqueue** intervals, excluding pauses and final drain. These are queue estimates. Check audible gaps against an audio trace.
- Each **window** reports timestamp, render milliseconds, PCM bytes and thermal state. Include preview work. Divide summed milliseconds by 1,000 and then by summed bytes / 48,000. Sustaining 1.2× requires below 0.833 seconds per audio second with room for bridge and scheduling costs. Watch thermal changes across repeated runs.
- Record peak and settled physical footprint separately for Keyboard and WebContent, including fallback, 45-second idle expiry and panel dismissal. Check jetsam, stale pages, replay after Stop, interruption and immediate direct dictation. Compare the default 512 KiB paced transfer with 128 KiB and check the small-block fallback below 12 MiB available. Confirm that larger windows only arrive after playback queues audio. Repeat at fair thermal state and check that a fresh reader can still use two threads. Check single-thread startup in Low Power Mode. Restore normal build conditions afterward.

## Try a change

Use a disposable iOS 17 or later simulator. Set `device` to its UDID, run the app once, enable MBoard in Settings and select it in the practice field with the software keyboard visible. Run UI tests serially. Use fictional notes and a synthetic clipboard.

On a fresh simulator, `TEST_RUNNER_MBOARD_ENABLE_SIM_KEYBOARD=1` lets `TypingTests/testKeyboardSetupAndPractice`, `TypingTests/testTabletToolbarAndSpace`, `TypingTests/testReadAloudWithoutVoiceKeepsDraft` and `TypingTests/testReadingVoiceKeyboard` enable MBoard through Settings. This leaves the keyboard enabled and does not grant Full Access. The installed voice test still needs the download and test flag described above.

```sh
xcodebuild test -scheme MBoard -destination "id=$device" -parallel-testing-enabled NO \
  -only-testing:MBoardUITests/TypingTests/testBurmeseAndEnglishInTextView
```

Run `ShortcutTests/ShortcutTests/testOfflineSetupIsSingleUseAndRejectsStaleRequests` for single-use setup requests and the five-minute limit.

On a disposable phone, run `TypingTests/testOfflineToolsAndGuides` for the download managers, their guide links and returning to Help & Info. Use `HandwritingTests/testMissingPackKeepsBackAndGlobeAvailable` for the manual path, explicit setup request and retired panel. With no model installed and the keyboard enabled, set `TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP` to the simulator dictation App Group directory for `TypingTests/testMissingTranslationModelOffersSetupWithoutEditing`. Verify that the direct setup link reaches Translation without starting the download. With no voices installed, run `TypingTests/testMissingVoiceOpensVoiceManagerWithoutDownloading` to check the Full Access route and the preserved practice text.

### Editing and layout

- For iOS Burmese typography, run `ShortcutTests/BurmeseTypographyTests` for SwiftUI and TextKit spacing and `MBoardUITests/HandwritingTests/testMissingPackKeepsBackAndGlobeAvailable` for the compact keyboard hint. Check a narrow layout at default and accessibility text sizes. Try `မြန်မာစာ မင်္ဂလာပါ ကမ္ဘာကြီး` mixed with English on adjacent lines, both wrapped and after Return. Check that upper and lower marks stay visible, with a gap between lines. Check the first and last lines, placeholders and error states as well as the main text.

- Run `TypingTests/testEmojiRowWithNumbersAndBurmeseComposition` on a portrait phone to check both optional rows at 120% height, stable picker height, repeated taps after a Burmese letter, language switching and emoji search.

- While holding Delete on the Burmese layout, move focus to another text view, select text or leave the host app. Verify that only the original active field loses characters and a fresh press is needed to resume. Repeat in the emoji grid. During emoji search, hold Delete to shorten the query without changing a selection in the host.
- For the emoji header, run `TypingTests/testEmojiCommonSearchAndPersistentRecents` and `TypingTests/testEmojiGridBackspaceDeletesOnceOnTapAndRepeatsOnHold`. The first checks search, variations, recents and a single tap in the padding above the Back arrow to return to typing. Run `EmojiCatalogTests` and `TypingTests/testSelectingHostTextExitsEmojiSearch` for document and caret changes. In a host that delays selection callbacks, change the selection during search. Confirm a stale result, Delete or Return dismisses search without editing the selection, sending a return or saving the result to recents. Also change or clear the query while touching the last result. Releasing or holding a removed item must not insert an emoji or close the keyboard.

- On a disposable simulator with the default toolbar, run `TypingTests/testCustomizeToolbar` for holding the offline wand, swaps, persistence after reopening the keyboard, removal, recovery from an empty row and reset. Run `TypingTests/testQuickPasteToolbarAndUndo` to check live clipboard changes over suggestions and shortcuts, compact tap widths, bookmark access, one-way dismissal of Undo and keeping it dismissed through toolbar customization.
- Run `ClipboardReaderTests/testWorkspaceToolbarMigration` for compact and wide defaults saved by 0.8.0 and for custom layouts with Refine removed.

- `TypingTests/testMicrophoneAvailabilityAcrossTextFields` also accepts an English completion in a web-search field. Run it with `testBurmeseAndEnglishInTextView` to compare ordinary and search typing.

- Run `KeyAlternativeHintTests/testEnglishLetterLabelsStayAlignedWhenHintsAreOn`, `testBurmeseHintsPreserveBaselineAcrossUpperAndLowerMarks` and `testAllDefaultHintsKeepTheirFullGlyphsInsideKeys` for English centering, Burmese baselines with Key Alternatives off and on, compact keys and clipping. Check the Android baselines with `VisualTest.nativeKeyboardLabelsAndGeometry`.

- For English holds, run `swift test --filter CoreTests`, `KeyAlternativeHintTests/testEnglishAccentStripKeepsDefaultAndFitsNarrowBoards` and the iPhone simulator flow `TypingTests/testRawangToneEntryAndDeletion`. Check the previous slide centers and the new **ā ī ō ū** targets on narrow keyboards in both cases. Slide to both Rawang choices and **ō** on O, verify the **ö** default and check that Backspace removes a whole accented letter.
- Run `TypingTests/testKeyboardSetupAndPractice` on an iPhone simulator with MBoard enabled. Verify that the practice field stays usable after onboarding disappears and that ကီးဘုတ် ထည့်သွင်းနည်း opens with Keyboard Settings visible above the instructions. Repeat on a fresh simulator with `TEST_RUNNER_MBOARD_ENABLE_SIM_KEYBOARD=1` to check the setup buttons, the MBoard ကို မတွေ့ရင် card opening the guide and returning to step two, keyboard selection, Full Access reminder and dismissal across launches. Add `TEST_RUNNER_MBOARD_TEST_ACCESS_CHANGES=1` on a disposable simulator to enable Full Access, use the keyboard, turn access off and verify that the reminder returns after the keyboard appears again. After Reset the Debug test simulates a missing keyboard report. Verify that focus alone keeps setup visible, typing finishes practice, the tip waits until the keyboard hides and both practice and dismissal survive relaunch. On a requested physical device with MBoard enabled and Full Access off, repeat with a sample key after Reset and after Try MBoard. Check the actual key and practice text even if XCTest does not expose a system keyboard element. To replay first-time setup manually, remove MBoard from Settings → General → Keyboard → Keyboards and use ကီးဘုတ် ထည့်သွင်းနည်း → Reset Keyboard Setup in a Debug build.
- For language preferences, run `CoreTests/testDamagedPreferenceDoesNotEraseUnrelatedChoicesOnNextSave`, `CoreTests/testKeyboardLanguagesAndLegacyEnglishChoice` and `TypingTests/testSingleKeyboardAndFallback` with the default bilingual setup. Check the wide Space key, bilingual emoji search and Pali switch restoration. Run `TypingTests/testPaOTonesPunctuationAndEmoji` for Pa’O selection, tone deletion, holds and ordinary Burmese keys during emoji search. On Android run `KeyboardTest.singleLayoutAndEmptySelectionRestoreBurmese`.
- For the MBoard home cards, run `TypingTests/testSaveInAppAndInsertTwiceFromKeyboard`, `TypingTests/testTaAngKeyboard` and `TypingTests/testRegionalKeyboards` on an iPhone simulator with MBoard enabled. Check that returning from each card preserves the practice text.
- For Eastern and Western Pwo Karen, run `swift test --filter Regional`, `MBoardUITests/TypingTests/testRegionalKeyboards` and `MBoardUITests/KeyAlternativeHintTests`. The simulator flow types တႄႉတႄႉ and ပဲတြီ, uses ော after ၯာင်ႋ in Eastern Pwo and starts with ြ after deleting a Western Pwo tone. The Swift and Kotlin fixtures check ambiguous Shan tap order, intervening medials and deletion of a pending sign. Both platforms check [single-character coverage](android/app/src/test/resources/Pwo.tsv) against [Unicode Technical Note 11, pp. 35–36](https://www.unicode.org/notes/tn11/UTN11_4.pdf#page=35) and the [Eastern Pwo Karen Unicode Team’s layout](https://github.com/keymanapp/keyboards/tree/master/release/e/eastern_pwo_karen). The practice flow switches through all enabled languages, types ၯာင်ႋ, slides from ေ to ော to compose ကြော and deletes one mark from ၦၧၪ့.
- For Shan, Mon and S’gaw Karen, run `python3 Scripts/build-regional-words.py --check`, `swift test --filter Regional` and the simulator flow `TypingTests/testRegionalKeyboards` for globe selection, both Space swipe directions and completions. The flow also checks Mon emoji access, types မန် and တ္ၚဲ using the ◌် hold and Shift, types ပါရောဆေရေ without spaces, checks the pending second ေ in ဆေရေ before and after deleting its consonant, replaces it with ရ and checks both punctuation marks on ရ. On Shan it slides to ꧦ, ၹ and ႟ and checks that a pretyped ႄ follows ၹ. Include `KeyAlternativeHintTests` for key changes. Its emoji shortcut check renders both commas at different key heights and label sizes to catch clipping and overlap. See [data sources and feedback](Dictionary/REGIONAL.md) and the [Android checks](android/README.md#build).

- For Burmese spelling changes, run `swift test --filter HostEditingTests` and `TypingTests/testBurmeseHoldAndSlideCompounds`. The practice field covers corrections across Shift or Number Row, the Pali & Sanskrit switch, repha and an everyday slide choice. Run `CoreTests/testBurmeseOutputsRemainReachableWithExtensions` for the four Pali and Pa’O combinations with Number Row on and off. Run `CoreTests/testTaAngKeyboard` and `TypingTests/testTaAngKeyboard` to check ႎေႏ via Shift, holds on ည, ယ and ◌း, tone deletion, the ◌ဴ tap and ◌ုံ hold, and switching back to Burmese with Pa’O enabled. The core test checks ◌ဴ ordering. Host editing tests check deletion and double-taps on all three tone keys. To verify the Pa’O top row, displaced letters, slides and emoji shortcut, run `CoreTests/testPaOTopRowAndShortcuts`, `TypingTests/testPaOTonesPunctuationAndEmoji` and `KeyAlternativeHintTests/testAllDefaultHintsKeepTheirFullGlyphsInsideKeys`. For menu changes including slides from ႎ to ဿ and ◌ဴ to ◌ုံး, also run `CoreTests/testBurmeseSlideChoicesAndDigitAccess` and `KeyAlternativeHintTests/testBurmeseSlideTargetsReachAddedChoicesAndOriginalStacks`. On Android run `SessionTest`, `TypingTest` and `KeyboardTest` to check the same sequences, including numbers and literal input. Include `LayoutsTest` and `GestureTest` for menu order, the rightmost digit and the repha preview.

- For Haptic Strength, run `swift test --filter Haptic` and `MBoardUITests/KeyAppearanceTests/testHapticSliderAccessibilityStepsAndReset`. On an iPhone, check that Gentle and Normal carry over as 65% and 100%. Compare previews with typing after reopening the keyboard with Full Access. Verify Off silences previews and preserves the percentage.

- For Tap Sound, run `swift test --filter CoreTests/testAppKeyboardPreferencesOverrideOnlyExplicitChoices`. On a signed device with Full Access, turn off iOS keyboard sound and compare Off, System and MBoard in the practice field. Only MBoard should click. Check rapid typing, Silent Mode, background music, and silence during direct and continuous dictation. Restore the original settings.
  Check that only MBoard shows Tap Sound Volume. Compare each preview with typing and verify the selection survives switching to System and back.
  `Keyboard/Resources/TapSounds/` contains trimmed, level-adjusted mono versions of `click4.wav` from [Kenney’s UI Audio](https://kenney.nl/assets/ui-audio), released under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).
- Run `swift test` for the 458 reference sequences, composition, host edits, Undo and persistence. Use `testBurmeseEditingInSafari` for real web fields and `testBackspaceDeletesASelectionAndPreservesItsNeighbors` for selection safety.
- Run `testAutomaticTextReplacementInteractions` on an English-language simulator. It adds temporary Settings entries and restores them and the keyboard preferences. Check a length-limited Safari field, Space, Undo and neighboring text. Run `HostEditingTests/testAutomaticUndoProbeRequiresBothNeighborsAndPreservesLengthLimits` for changed neighbors and clipped fields. Interrupt the caret check or a Space drag across a stacked syllable by switching apps, then return immediately. Verify no pending deletion, drag step or queued key is replayed.
- For paste and Saved Text, run `testQuickPasteToolbarAndUndo`, `testSaveInAppAndInsertTwiceFromKeyboard` and the provider and review cases in `DirectTranslationTests`. Try permission denial and a host change during paste.
- Run `TypingTests/testDockedKeyboardPosition` on a portrait phone simulator with default position to check Cancel, saving a lift, stable key height and typing. Check both orientations with `KeyboardSizingTests` and `KeyboardToolsTests`.
- Check compact and tablet sizing with `KeyboardSizingTests`, `testKeyboardHeightAcrossLayersSearchRotationAndRelaunch` and `testTabletTypingSizeSurvivesLayersSearchAndRotation`. Run `KeyAppearanceTests` for taps in the wider English gaps, label limits, the saved label size before first layout and resizing rebuilt keys at the same height. Use `testTabletToolbarAndSpace` for tablet actions and language switching by hold and tap. When both globes share the row, check that only the one beside Space has the MBoard mark. Check the plain language globe on a Face ID iPhone. Check Burmese marks and alternate choices at narrow widths and with accessibility settings enabled.
- For themes, run `swift test --filter CoreTests.testPhoto` for photo replacement, interrupted saves and cleanup with an unreadable catalog. Run `testThemesSyncBetweenAppAndKeyboard` for selection across app, extension and relaunch. Try a long mixed Burmese and English theme name in the gallery, the refreshed home row and the keyboard’s Themes panel at a narrow width and an accessibility size. Check adjacent stacked marks and the full VoiceOver label. Inspect changed artwork or wording during development. Keep only functional assertions.

### MSpeech Lite

Run `MBoardUITests/VoiceNotesTests` for tab switching, recording, retry and discard, history, saved readings and note editing. The standalone app covers its own model selection and detailed recorder navigation. For shared changes, verify both apps independently. For saved-note translation use the installed English model and `TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP` as below. The fixtures simulate missing files and failed writes without deleting the real shared model.

Keep the model, vocabulary and licenses in the embedded Keyboard.appex only. To exercise real inference, install a Debug build on the simulator, copy the [Freococo example](https://huggingface.co/freococo/myanmar_asr/resolve/e40d48e354f6ee1b8e15e4fc513cfba7d624e80a/example.mp3) or the matching MSpeech test fixture into its data container as `tmp/voice-note-test.mp3` and set `TEST_RUNNER_MBOARD_TEST_NOTE=1` for xcodebuild. The test uses a temporary history on the simulator only.

Copy the Freococo example MP3 to a simulator-readable temporary directory outside Desktop or Documents. Set `TEST_RUNNER_MBOARD_SHORTCUT_AUDIO` to that absolute path and run `ShortcutTests/LongNoteTests` for capture, interruption, recovery and original recordings. With the fixture, `testRecoveryRetriesUnreadableAudioBeforeAdvancingTheCheckpoint` checks that retry restores two queued blocks exactly once. Run `testRecordingOptOutSkipsOriginalAudioForBothModes`, `testClearHistoryAfterCheckpointReadFailureOnlyClearsSavedNotes` and `testFailedCleanupOfEmptyRecoveryReportsPendingAudio` without an audio fixture to check opt-out, malformed preferences, clearing history during recovery and failed file deletion. Use `testContinuousRecorderAndUnifiedHistory` and `testSwitchingTabsStopsStandaloneRecording` for the Lite workflow. Verify keyboard isolation with `MBoardUITests/DirectDictationTests`.

## Check toolbar translation

Run `TypingTests/testCancelLongTranslationScanRestoresEnd` on a simulator with MBoard enabled to check Close while the panel reads a draft and typing after cancellation. No translation pack is needed. In `DirectTranslationTests`, use `testWorkspaceShortcutsUseOnlyTheVerifiedOpeningDraft` for Proofread chosen during draft capture and the suggested translation target, `testVoiceInstructionShortcutOnlyStartsForAUsableSource` for microphone startup, and `testWorkspaceFitsPastedLinesAndRestoresShortText` for a paste that supersedes a pending action.

In `DirectTranslationTests`, run `testAppleTranslationWaitWarnsThenExpiresOnlyForAnIdleStage` and `testAppleTranslationWaitIgnoresProgressDismissalAndPackInstallation` with the pack-status and English-pass tests. They simulate elapsed time for a short draft, a longer passage, progress on a new line, a changed field and a pack installation. Run `TypingTests/testDirectTranslationReviewReplaceAndUndo` with the shared English model to check the draft before and after applying the preview.

`TypingTests/testCancelTranslationDuringDecodingAndRestart` checks Stop in the language capsule, restarting in place and closing while decoding. `DirectTranslationTests/testPreviewActionsStayBoundToTheReviewedText` checks cancellation of a Pro translation with a late reply. Without the English pack, run `TypingTests/testMissingTranslationModelOffersSetupWithoutEditing` to check Back and setup with the draft still visible.

On an iPhone with an additional Apple language installed, translate a short draft, read a longer passage, return to the same draft and translate again. If the system step stalls, check the slow message at six seconds and recovery actions at 15 seconds without progress (45 for long or multiline text). Check that Try Again keeps the draft intact and Show English opens the existing English preview. Close and type, then reopen Language Tools and verify the original target. Check that a late result never changes a newer preview. After pasting, check that retry keeps the copied original and that changing its source language still works. Do not count time spent installing a pack.

For copied text, run `ClipboardReaderTests` and `TypingTests/testReadCopiedTextWithEmptyFieldAndDraft` with the simulator translation pack and `TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP`. Verify that the same speaker reads the current preview before and after translation. Check local Paste, independent Insert, Undo through translation and paste, restoration of the draft and no edits on Close. Run `TypingTests/testDirectTranslationReviewReplaceAndUndo` to check the native source and target menus, the Apply row, Back and verified replacement. Both flows check **Restore original draft** in the wand menu and Undo back to the previous preview with its original editing permissions.

Copy a message and open **MBoard Menu → Language Tools**. Confirm the draft stays visible until Paste. Verify that replacing the clipboard or leaving the keyboard while Paste is pending discards the pending read. With Full Access off, test offline draft translation and listening without Paste.

For Back Tap, run `testTranslationProtectsSelectionAndReviewsWholeDraft`, `testMBoardShortcutTranslatesInsideKeyboard` and `testLongShortcutPreviewAndBlankLine`. Use the simulator dictation group below. Check a real Back Tap on an iPhone before shipping.

### Optional translation stress runs

Use a dedicated simulator with the software keyboard visible, the English pack installed, English selected as the translation target and MBoard enabled in Safari and the practice field. Set `device` to its UDID. The following tests exercise keyboard dismissal and late background notifications from another app.

```sh
dictation_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard.dictation)
TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP="$dictation_group" \
TEST_RUNNER_MBOARD_TRANSLATION_REOPENS=40 \
TEST_RUNNER_MBOARD_TRANSLATION_HOST_CYCLES=8 \
TEST_RUNNER_MBOARD_TRANSLATION_IDLE_SECONDS=120 \
xcodebuild test -scheme MBoard -destination "id=$device" -parallel-testing-enabled NO \
  -only-testing:MBoardUITests/TypingTests/testOneWordTranslationAfterKeyboardReopens \
  -only-testing:MBoardUITests/TypingTests/testTranslationAfterHostSwitchesAndIdle
```

The one-word test compares the translation before dismissal with the first result after repeated reopens and idle. The cross-app test checks the first translation in both a local Safari form and the practice field on every round trip. The final practice-field translation follows the idle interval.

Match the logged timestamps with the extension’s physical footprint and verify the PID stays constant within each test. With the keyboard visible after transitions settle, inspect the simulator keyboard with `heap -s --noContent "$keyboard_pid"`. Expect one `TypingKeyArea` and one layout’s worth of `KeyButton` objects. Check root `KeyboardInputView` counts separately as UIKit can retain empty roots. Take heap snapshots after timing measurements because profiling itself can change the footprint.

For a sustained run, use the same simulator with the default Debug scheme so the practice field can load sample drafts.

```sh
dictation_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard.dictation)
TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP="$dictation_group" \
TEST_RUNNER_MBOARD_TRANSLATION_CYCLES=100 \
TEST_RUNNER_MBOARD_TRANSLATION_IDLE_SECONDS=300 \
xcodebuild test -scheme MBoard -destination "id=$device" -parallel-testing-enabled NO \
  -only-testing:MBoardUITests/TypingTests/testRepeatedToolbarTranslation \
  -only-testing:MBoardUITests/TypingTests/testTranslationAfterDeletingLetterFollowingFullStop \
  -only-testing:MBoardUITests/TypingTests/testCancelTranslationDuringDecodingAndRestart
```

The repeated test keeps the same field open, checks the exact English preview on each pass, uses Replace and Undo every third pass and Close otherwise, and types and deletes every fifth pass. It then leaves the keyboard idle for the configured interval before translating again and checking Add Below and the next keystroke. Omit the idle setting to skip the wait in this test. The cancellation test closes three in-progress translations of a 500-character draft and verifies a complete fourth result. Monitor the `Keyboard.appex/Keyboard` process throughout. Check that its PID stays the same during the loop and compare physical footprint after each cycle with the warmed-up baseline. The log includes Unix timestamps for matching cycles to samples. Preview times include XCTest polling. The simulator skips the device headroom check, so run the injected recovery tests below and repeat on hardware before drawing conclusions about iOS memory limits.

In the iOS 27.2 simulator practice field, type `က` after `ဒီနေ့ ရုံးမသွားဘူး။`, delete the letter and open Language Tools and tap Translate. UIKit can report an empty field while the draft remains visible. The full-stop test accepts an immediate correct result or checks that a refusal preserves the draft and tapping back at the end restores translation. Look for `Empty proxy after Delete` in the test log to distinguish the recovery path.

### Translation boundaries and recovery

Run `swift test` for resumable transfers, pack verification, caret safety and Undo. Keep the shared files and checksums aligned with standalone MSpeech. Set `TEST_RUNNER_MBOARD_TEST_TRANSLATION_DIRECTORY` to the verified model, tokenizer and reference.jsonl for `DirectTranslationTests/testOfflineTranslationsAndInputLimit`.

With the shared English pack and simulator dictation group, check selection refusal, Replace and Undo in the practice field and Safari. Run `testLongDraft500` for progress and scrolling, `testContinuousDraft2000` and `testOversizedDraftRefused` for the size boundary, `testStackedDraftBeyond2000SwiftCharacters` for written units and `testLongDraft2000InSafari` for the web host. Verify the original survives Add Below, including blank lines.

Check an absent model, cancellation, retry, and reuse in both installation orders. Verify keyboard-only translation with Full Access off. On a device, check Apple’s missing pack prompt, cancellation, installed pairs offline, target persistence after a keyboard restart, short and token-heavy drafts, repeated dictation followed by translation, and physical footprint under memory pressure. Translate to English, switch to Japanese and start a second draft with Japanese remembered. The one-letter recovery test injects low memory during both model loading and inference. Check that one automatic retry succeeds when memory returns, persistent pressure offers **Try Again**, and changing the draft cancels recovery. After a memory error, verify both **Try Again** and switching to English can recover without reopening the keyboard. Check suggestions and the next microphone tap after recovery. Simulator memory limits and Apple language support differ from devices.

## Check direct keyboard dictation

Run `swift test --filter ProQuotaTests` for BYOK envelopes, quota presentation, session changes, malformed consent flags and the invitation switch state across key replacement. On a simulator with synthetic replies, verify that opening BYOK leaves the previous source unchanged, the password field remains masked and Done never enables access. Check the two model choices, a failed replacement, removal, an expired selection, shared exhaustion, an uncapped key and refresh failure with VoiceOver and large type. Check cancellation when navigating away. Verify the legacy switch stays off for BYOK. Never enter a real key or contact the live service during fixture tests.

For iOS Pro changes, run these MBoardUITests with local fixtures and Pro disabled. They make no paid calls.

- `TypingTests/testProSetup` checks Pro Guide navigation, a masked synthetic BYOK test, model search, clearing the key when switching provider, invalidation on edit, rejected keys, first-time and returning setup, automatic focus, keyboard dismissal, cancellation and clearing the code.
- `TypingTests/testSavedBYOKModels` checks the saved selection without a manual test, searches by display name and verifies that the new choice survives reopening without enabling BYOK.
- `DirectDictationTests/testProRegistrationCheck` checks that a registration lookup omits the invitation and distinguishes lost enrollment from suspension and temporary failures.
- `DirectDictationTests/testProPreviewCoversThirtySecondsWithoutExceedingModelWindow` exercises the 30-second local preview. `DirectDictationTests/testAudioOnlyDictationAndRecoveryRespectTheLocalBurmeseDraftLimit` checks stacked Burmese, audio-only requests, local recovery and Undo. `DirectDictationTests/testProDraft` and `DirectDictationTests/testQuickProWaitsForFinalAudioAndCancelsStaleReply` cover provisional text, quiet audio, ordered offline recovery, single insertion, compact controls, preview edits and Undo, automatic stopping, continuous segments, cancellation on caret changes, upload limits, permission loss and explicit retry after a busy edit. Run `DirectDictationTests/testOfflineRecoveryRequiresATapAndRejectsLateProText` for quick pauses, timeouts and late replies. Check that silence stays local and shows a different one-line notice from an empty transcript.
- `DirectTranslationTests/testWorkspaceFitsPastedLinesAndRestoresShortText` checks that a multiline Burmese paste shrinks and scrolls, then returns to larger text on resize or Undo. `DirectDictationTests/testProDraft` checks that the newest words stay visible as the live draft grows.
- `DirectTranslationTests/testSwitchingModeKeepsThePreviewAndSendsNothing` and `DirectTranslationTests/testPreviewActionsStayBoundToTheReviewedText` check that browsing Refine pages sends nothing until a style is selected, that stale menus cannot send a changed preview and that rejected enrollment leaves the preview available offline.

When a physical check is requested, verify signed activation and the returning-device switch, including revocation. Check that only the idle online mic has a theme-colored dot on the main toolbar. Try light, dark and photo themes. Verify that VoiceOver still identifies both online actions. Verify immediate capture on the marked mic and local playback in Pro. A distribution build requires an App Attest profile for the containing app and a real-device enrollment test. Keep service credentials and invitation codes outside the repository.

WebKit microphone capture and offline embedded recognition are required parts of direct dictation. Run `swift test` for unchanged-caret insertion, recovery after typing or selection, expiry, replacement and single-use claims. Run `node --test Scripts/check-dictation-capture.mjs` to simulate cancellation, page dismissal, restart and heartbeat loss while the microphone request is pending. Run the native simulator suite against the actual capture and dictation sources with the same native runtime as the keyboard:

```sh
xcodebuild test -scheme MBoard -destination "id=$device" -parallel-testing-enabled NO \
  -only-testing:MBoardUITests/DirectDictationTests
```

This covers microphone release, permission failure, interruption, cancellation during a phase change, separation of successive recordings, stale inference callbacks, WebKit recording tokens, malformed audio, and loading/unloading the bundled quantized model with one-, fifteen- and twenty-second inputs. Lifecycle tests inject capture/audio and recognition responses to keep timing and permissions deterministic. Run `ClipboardReaderTests/testPasteAndUndoAtCompactWidths` to check that dictation notices fit the suggestion strip without clipping Burmese text.

Run `TypingTests/testMicrophoneAvailabilityAcrossTextFields` to verify web search, URL, email and numeric keyboard types. The four tests below use real WebKit capture in the keyboard and substitute a local speech clip for final inference. They cover insertion and Undo in a URL field, opening and closing the toolbar during live capture, and recovery after typing and dismissal. Run the native lifecycle tests separately without the sample flag so they use their own audio inputs. Use a dedicated simulator with MBoard enabled, grant Microphone access to MBoard, and end any companion session. Put a 0.45–15 second mono MP3 speech clip named `dictation-test.mp3` in the preferences App Group. For a local fixture, convert the bundled `android/app/src/main/assets/voices/thazin.m4a` to 16 kHz mono MP3 with FFmpeg. Append the simulator-only sample flag through `OTHER_SWIFT_FLAGS` so the app keeps its `MSPEECH_LITE` compilation condition. The workspace test checks that an empty preview hides Translate and Insert, Stop stays at the mic location, and the final phrase waits for explicit Insert and supports Undo. The simulator sample build blocks Pro network calls. Its toolbar test uses a temporary marker in the preferences group to display Pro controls. Check drag cancellation, a blocked Pro request that recovers the same clip for explicit insertion and Undo, offline dictation on mic hold and release, and toolbar customization on a Language Tools hold. Check that the empty Refine shortcut shows a temporary toolbar hint. With a draft, tap Pro Mode to go offline, reopen Refine from the toolbar, swipe from the page with Proofread and Casual to the page with Longer and Sarcastic and back, and check that Back returns to Pro with the same draft.

```sh
preferences_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard)
dictation_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard.dictation)
TEST_RUNNER_MBOARD_DIRECT_DICTATION_TEST=1 \
TEST_RUNNER_MBOARD_PREFERENCES_TEST_GROUP="$preferences_group" \
TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP="$dictation_group" \
xcodebuild test -scheme MBoard -destination "id=$device" -parallel-testing-enabled NO \
  OTHER_SWIFT_FLAGS='$(inherited) -DMBOARD_DICTATION_SAMPLE' \
  -only-testing:MBoardUITests/TypingTests/testDirectDictationInAddressBar \
  -only-testing:MBoardUITests/TypingTests/testDirectDictationRecoversAfterTypingAndKeyboardDismissal \
  -only-testing:MBoardUITests/TypingTests/testWorkspaceDictationWaitsForInsert \
  -only-testing:MBoardUITests/TypingTests/testProToolbarHoldAndModeSwitch
```

Each test restores the direct-dictation preference and Full Access setting. Remove the clip afterward and restore any microphone permission changed for testing. Build normally afterward to remove the simulator-only audio substitution.

To evaluate quantization quality on a local held-out corpus, create a UTF-8 TSV with `audio` and `text` columns. Each audio path is relative to the manifest and points to a 16 kHz mono PCM16 WAV, 0.45–15 seconds long. Run `uv run --python 3.12 --with onnxruntime==1.24.2 --with numpy==2.5.5 python3 Scripts/evaluate-dictation.py /path/to/holdout.tsv --baseline /path/to/mspeech/Resources/freococo.onnx`. The report includes per-clip transcriptions, aggregate Unicode character error rates, inference timings and model size. It fails when the quantized CER exceeds the baseline by more than two percentage points; `--max-cer-regression` sets the acceptance threshold. Keep recordings and transcripts local. Include different speakers, speaking rates, quiet speech and background noise; one successful clip is a smoke check rather than a quality evaluation.

For a requested physical-device check, use real speech in several host apps, both microphone permission states, Full Access off/on, recording interruptions, lock/background, rapid restart, caret moves, selections and explicit recovery. Exercise 15-second phrases and repeated phrases while observing the keyboard process's physical memory footprint. Verify recording stops when leaving the keyboard, and regular typing remains usable throughout.

For dictation Undo, the core suite covers single-use deletion of Burmese and emoji, unchanged-caret and selection guards, clipped or hidden context, bounded context windows and rejected host deletions. `testDictationUndoRemovesOnlyLatestPhraseAndDismissesAfterTyping` checks the visible action with Word Suggestions off, earlier-text preservation, repeated phrases and dismissal after typing. The direct-capture recovery test also checks that explicit and automatic built-in insertions offer Undo.

## Check continuous dictation

Run the app-hosted `ShortcutTests` target on an iOS 18 or later simulator. To include real recognition and continuation, set `TEST_RUNNER_MBOARD_SHORTCUT_AUDIO` to the simulator-readable copy of the Freococo example MP3 described above. The tests use audio buffers and simulated keyboard replies without starting hardware capture. The fixture exercises speech arriving during recognition, a cut inside a microphone buffer and a quieter copy of the recording below the old volume cutoff. On two iPhones, compare the same speaker and sentence at the same distance with Bluetooth disconnected. Try normal and soft speech, silence, continuous speech across a cut and moving the cursor while processing. Check Offline and Pro, comparing the provisional text and the inserted result separately. Check that the Live Activity stops showing **Speak now** if the next phrase buffer expires or recognition fails. Check that both actions appear under MBoard in Shortcuts.

Device builds need the dedicated App Group shared by MBoard and its keyboard extension. The default is `group.com.eimg.mboard.dictation`. Keep this separate from MBoard’s preferences and themes group. Include the VoiceActivity extension in app signing.

Run `swift test` for stale commands, expired sessions, cleanup after process termination, microphone reservations, unreadable results and concurrent result claims. `testShortcutReservationBlocksLocalStartAndRecovers` checks the visible keyboard’s reservation, legacy readiness, release, expiry and transition to a companion session. The simulator UI regressions use invented phrases and the real keyboard. Install MBoard first, enable it in Settings and select it in the practice field. On a simulator reserved for testing, run the following commands with its UDID. The tests enable Full Access and restore its prior setting. End any active shortcut session first. The readiness test checks shortcut presses before focusing a field, while typing, while an inline setup notice is visible and after leaving the app. Inline notices preserve typing eligibility.

```sh
dictation_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard.dictation)
preferences_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard)
TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP="$dictation_group" \
TEST_RUNNER_MBOARD_PREFERENCES_TEST_GROUP="$preferences_group" xcodebuild test -scheme MBoard \
  -destination "id=$device" -parallel-testing-enabled NO \
  -only-testing:MBoardUITests/TypingTests/testShortcutReservationBlocksLocalStartAndRecovers \
  -only-testing:MBoardUITests/TypingTests/testBackTapUndoBetweenPhrasesAndAfterStopping \
  -only-testing:MBoardUITests/TypingTests/testDictationUndoRemovesOnlyLatestPhraseAndDismissesAfterTyping \
  -only-testing:MBoardUITests/TypingTests/testShortcutReadinessFollowsTheVisibleKeyboard \
  -only-testing:MBoardUITests/TypingTests/testMSpeechDraftFinalAndChangedCaret
```

On a physical iPhone, run both MBoard actions with standalone MSpeech absent. Confirm that the microphone stays off without an eligible keyboard. Check consecutive phrases, Stop, two idle minutes, lock, interruption and switching between the keyboard and voice notes. Test editing an existing shortcut and verify its Back Tap assignment.

## Check arithmetic suggestions

Run `swift test --filter ArithmeticSuggestionTests` and Android `LexiconTest` for parsing, chained operators, precedence, digit scripts, exact cancellation of fractions, half-even rounding and preview formatting. Run `testArithmeticSuggestionsInThePracticeField` on the iPhone simulator to check both tap actions, Space and Word Suggestions off. Use `KeyAlternativeHintTests/testLongArithmeticPreviewsFitNarrowSlotsAndExpandWithMoreRoom` for Burmese digits at different widths.

## Maintain English next-word suggestions

The keyboard bundles a ranked table of continuations after one or two English words. The compressed Tatoeba English CC0 snapshot in `Dictionary/` is a generator input and stays outside the app. Rebuild with `python3 Scripts/generate_english_next_words.py`, or use `--check` to compare the committed table. Generation requires at least five observations and restricts output to a reviewed conversational vocabulary. When refreshing the snapshot, update its checksum and source date, review the resulting suggestions, and update the [third-party notices](THIRD_PARTY_NOTICES.md).

Run `swift test` for lookup, boundary, spacing and learning coverage. Run `KeyAlternativeHintTests/testWordSuggestionsFitTogetherAndKeepTheLiteralOnNarrowRows` to check shared sizing, separation and the quoted spelling when resizing. Run `testNextWordsInThePracticeField` on an iPhone simulator to check fixed menu and mic positions, manual Shift through a draft scan and dismissal through Language Tools and Saved Text. Verify that editing resumes predictions, including chained English predictions, punctuation and an explicitly spaced Burmese phrase.

## Maintain the Burmese word list

Record a verified ICU typo in [corrections.tsv](Dictionary/corrections.tsv) with the original spelling, a tab and the corrected spelling. Put reviewed missing words in [additions.txt](Dictionary/additions.txt), one per line. List each approved dictionary removal in [exclusions.txt](Dictionary/exclusions.txt) using the exact ICU spelling. Include the review decision or spelling evidence in the change description.

Run `python3 Scripts/generate_burmese_words.py` and commit the reviewed entries together with the regenerated [iOS word list](Core/Resources/BurmeseWords.txt) and [Android copy](android/app/src/main/assets/language/BurmeseWords.txt). The generator checks the pinned ICU and OpenSLR inputs, rejects digits, invalid initial marks, dangling viramas, non-NFC entries and zero-width non-joiners, and preserves UTF-8 order for the mapped dictionary. Edit `Core/Resources/conversational.txt` and `BurmeseNextWords.tsv` for conversation changes. The generator refreshes both ranked lists and the Android copies of the two conversation files. Use `--source /path/to/burmesedict.txt --cache /path/to/cache` with the OpenSLR index saved as `my.tsv` in the cache for offline builds. Add `--check` to compare the committed files without rewriting them.

### Compare suggestions

Run `python3 Scripts/build-regional-words.py --check` for dictionary validation. After preparing both build environments, run `python3 Scripts/check-suggestions.py` on macOS for the [shared typing examples](android/app/src/test/resources/Suggestions.tsv). Each line contains a language, a typed prefix and one or more required titles separated by tabs. A dash requires an empty list. The script compares the first three titles and inserted suffixes from the Swift and Kotlin engines with empty history. Gradle runs offline, so run the [Android tests](android/README.md#build) once first.

To measure ranking changes, run the same command with `--samples /path/to/public-text.tsv` before and after rebuilding. Supply UTF-8 rows of `my`, `shn`, `mnw` or `ksw`, a tab and an independent public text sample. Keep samples outside Git and separate from ranking inputs. Within each continuous script run, the script checks each position with at least two code points remaining. A hit means a displayed completion would append two or more correct code points. Adjacent positions overlap. This measures opportunities to complete text, not taps or typing speed. See [ranking sources](Dictionary/REGIONAL.md#what-suggestions-can-do).

When upgrading ICU, update the source URL, checksum and [notices](THIRD_PARTY_NOTICES.md). Review any correction whose original spelling disappeared upstream, and verify that the intended spelling is still present before retiring the correction.

## Report a typing issue

Include the MBoard version, iOS or Android version, host app, keyboard language and shortest sequence of taps that reproduces the issue. For editing bugs, mark the caret or selection and include the expected and actual text. A made-up example such as `သူကျော|` is enough. For layout issues, name the keyboard you usually use, the letter or word you want to type and where you expect to find it. Mention the layer and whether you tapped or held the key. An optional screenshot of the keyboard alone can help. Crop out messages and personal suggestions.

For dictation issues, identify built-in keyboard dictation or continuous dictation, the MBoard version, Microphone and Full Access permission states, and whether you typed, moved the cursor or hid the keyboard before the result appeared. Include the visible error and expected insertion behavior. Use an invented phrase; keep personal recordings and transcripts out of public reports.

## Propose a change

Keep key feedback and text insertion responsive. Preserve surrounding text and Burmese spacing. For composition, deletion or completion changes, try the affected sequence in the practice field. Extend a core fixture if the regression is uncovered. For new dictionary or emoji data, include its upstream version, provenance and redistribution notices.

## Store copy

Use the current store listing in each language as the baseline. Compare it with [App Store copy](APP_STORE.md#description) or the [Play listings](android/play/README.md#store-listing) before editing. Keep the local copies in sync with the final submission.

- **Description.** Preserve the existing voice and structure. Change only what users need to know. A major addition like Pro gets one short paragraph about its benefit and availability. Keep platform disclosures such as Android clipboard history. Put setup steps in Help.
- **What’s New.** Pick a few changes people will notice in this version. Keep the full change list in the changelog.
- **Private review notes.** Start fresh with the current access requirements, any working review credential and one short path to test the change. Keep required permission and background-use explanations. Remove walkthroughs for unchanged features and move regression checks to the device checklist. See the [Apple example](APP_STORE.md#app-review-notes-for-085) and [Play example](android/play/REVIEW.md).
- **Before submission.** Review the diff in every locale. Check that reviewers can reach restricted features from a fresh install. Enter actual invitations only in the private review fields. Check for placeholders there and for credentials in public copy, screenshots and Git.

## Prepare a store update

Use the [App Store submission record](APP_STORE.md) for the current release notes, reviewer instructions, screenshot device sizes and validation limitations. All app and extension targets must share the release version and build number. Preserve the established API/cloud distribution signing path; an account-only command may report no local distribution certificate even when API signing works.

In Xcode Organizer, generate a privacy report from the archive. Compare the [app](App/PrivacyInfo.xcprivacy) and [keyboard](Keyboard/PrivacyInfo.xcprivacy) manifests with [Apple’s required reasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons). Both targets use private and App Group defaults, file metadata within their containers and elapsed time. Only the app checks available disk space before installing a translation pack.

Use a disposable simulator with MBoard selected in the practice field, Burmese active, the regional layouts off and the system appearance set to light. Check that setup is complete. Set `device` to the simulator UDID and install the English translation model with English selected as the target. Both store tests are opt-in.

```sh
TEST_RUNNER_MBOARD_STORE_APPEARANCE=light \
TEST_RUNNER_MBOARD_PREFERENCES_TEST_GROUP="$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard)" \
TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP="$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard.dictation)" \
xcodebuild test -scheme MBoard -destination "id=$device" -parallel-testing-enabled NO \
  -only-testing:MBoardUITests/TypingTests/testCaptureAppStoreScreenshots \
  -only-testing:MBoardUITests/TypingTests/testCaptureStoreTranslation
```

The first test temporarily enables Emoji Row and all regional layouts, types invented bilingual text and opens the globe menu. It restores the preferences file after capturing sample MSpeech Lite notes. The second types a Burmese question and waits for the offline translation and language picker. Export the named PNG attachments from the xcresult bundle. Inspect each capture and replace only changed examples in `docs/images/iphone` and `docs/images/ipad`. Use 01 for typing, 02 for the language menu, 03 for the translation attachment named 05, and 04 for MSpeech Lite. Keep optional dark captures outside the gallery.
