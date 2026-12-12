# Contributing to MBoard

## Build from source

1. Install Xcode with an iOS simulator runtime, CMake, Ninja, and [uv](https://docs.astral.sh/uv/). Select the full Xcode developer directory with `xcode-select` if necessary. The preparation script uses uv to provide Python 3.12 and its conversion/build dependencies; alternatively set `ORT_PYTHON` to a Python 3.12 environment with ONNX Runtime 1.24.2, onnx 1.23.2, onnx-ir 1.2.0, numpy 2.5.5, packaging and flatbuffers installed.
2. From the repository root, run `Scripts/prepare-dictation.sh`. The model and runtime are generated assets excluded from Git and are required even when direct dictation is turned off. The script verifies the pinned upstream downloads, quantizes the model, and builds the minimal static runtime for ARM64 devices and ARM64/x86_64 simulators. The first runtime build can take several minutes and needs network access for upstream build dependencies. To reuse the pinned source model from a local MSpeech checkout, run `Scripts/prepare-dictation.sh /path/to/mspeech`. `ORT_BUILD_DIR` selects the runtime source/build cache; `REBUILD_ORT=1` forces a rebuild.
3. The same preparation command builds SentencePiece for devices and both ARM64 and x86_64 simulators. To rebuild just the translation tokenizer, run `Scripts/build-sentencepiece.sh`.
4. Open `MBoard.xcodeproj`, select the **MBoard** scheme and an iPhone or iPad simulator, then choose **Product → Run**. Xcode installs the practice app and its keyboard extension together.
5. For your own iPhone or iPad, select your development team under **Signing & Capabilities** for the **MBoard** and **Keyboard** targets. Use a unique app bundle identifier and give the extension the same prefix, for example `org.example.mboard` and `org.example.mboard.keyboard`. Register two App Groups for the app and keyboard in `Shared/MBoard.entitlements`. Set the preferences group in `Core/KeyboardPreferences.swift` and the dictation group in `Core/DictationBridge.swift`. To test with your own signed MSpeech build, configure it to use the same dictation group. Select your paired device and run the app.

## Try a change

The UIKit tab controller hosts the SwiftUI recorder in MSpeech Lite. The app and keyboard compile the same Dictation recognizer and link the same minimal runtime. Keep the model, vocabulary and licenses in the embedded Keyboard.appex only. Run `MBoardUITests/VoiceNotesTests` to check the About menu, history, calendar, both Back Tap guides and offline licenses. The four `testRecorder…` cases cover top notifications, the microphone permission action at large text sizes and retrying an unsaved note. To exercise real inference, install a Debug build on the simulator, copy the [Freococo example](https://huggingface.co/freococo/myanmar_asr/resolve/e40d48e354f6ee1b8e15e4fc513cfba7d624e80a/example.mp3) or the matching MSpeech test fixture into its data container as `tmp/voice-note-test.mp3` and set `TEST_RUNNER_MBOARD_TEST_NOTE=1` for xcodebuild. The test uses a temporary history on the simulator only.

For saved-note translation, use the shared English model and `TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP` described below. Run `VoiceNotesTests/testTranslateFromExpandedNote`, `testSavedNoteTranslationAndModelRemoval`, `testUnsavedTranslationCanBeCopiedAndRetriedInReader` and `testTranslationOnlyOverflowAndCachedLanguagesInReader`. The Debug simulator fixtures use temporary history, simulate a missing model and inject one failed write without removing the shared model. Run `testCancelledNotePackWaitsForRetry` to simulate cancellation and verify that hiding and showing the translation leaves Retry available. On a device, choose a missing language in a saved note. Dismiss the Apple prompt without downloading. Check that it stays closed until you tap Retry, then verify installation and translation.

The Swift package contains the composition, layout, completion, dictation bridge and direct-result state logic and can be tested independently from the repository root. WebKit capture and embedded recognition require the Xcode simulator suite below.

```sh
swift test
```

For the UI tests, use an iPhone simulator running iOS 17 or later. Run the practice app once, enable MBoard in iOS Settings, and select it in the practice field using the globe. Make sure the software keyboard is visible, then choose **Product → Test** in Xcode with the **MBoard** scheme.

For Back Tap translation, point `TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP` at the simulator’s `group.com.eimg.mboard.dictation` container. Run the five `TypingTests/testTranslat…` companion cases, excluding `testTranslationSetupInMBoard`. They simulate the companion, covering setup errors, progress, hidden suggestions, microphone exclusion, selection refusal, whole-field review, Burmese caret positions, Replace and Undo. Compare `Core/TranslationBridge.swift` and `Core/TranslationDraft.swift` with their standalone MSpeech counterparts byte for byte. Run `testMultilinePreviewAndInsertionPreserveBlankLines` with the installed English pack for exact preview and Add Below text. Repeat on device with a downloaded Apple language and verify the same blank line. Run `testLongShortcutPreviewAndBlankLine` for a 2,000-character shortcut handoff and check the scrollable preview and exact separator. Test real Back Tap with both 0.4.1 apps on an iPhone before submission.

For toolbar changes, run `testFlatLogoMenuAndHideKeyboard`, `testIdleToolbarReturnsAfterSuggestionsAndDismissesWithText` and `testThemesSyncBetweenAppAndKeyboard` in `MBoardUITests/TypingTests`. Repeat the theme test in Light Mode and Dark Mode. Check the five equal targets, dismissal with text intact, the transition to suggestions and speech, and the light Jade and dark Harbor logo variants. Run `KeyAppearanceTests/testToolbarContrastFollowsBackgroundWithOppositeKeyStyle` for custom colors and photos.

For keyboard-height changes, run `swift test` and `testKeyboardHeightAcrossLayersSearchRotationAndRelaunch` on both iPhone and 13-inch iPad simulators. The UI test checks Default/Taller selection, both languages, Number Row, symbol pages, populated emoji search, rotation, the app preferences column width and control bounds, and actual key-height persistence after relaunch, restoring its saved preferences afterward. It also rotates while the choices remain open to check the readable column and compact scrolling. Inspect the attached choices, typing and search screenshots. Core sizing tests cover compact heights and short windows, including limits that reserve room for the host and search results.

For a globe-switch height regression, run `testAppLayoutPreferencesAcrossGlobeSwitches` and record the practice field in portrait. Keep English selected and cycle through Default without Number Row, Taller without Number Row, Taller with Number Row, and Default with Number Row. Make each change from the app’s Keyboard Preferences, then return to the practice field and tap it to open MBoard. Switch away with the globe and return to MBoard in the same field. Repeat the last switch with the settings untouched as a control. Step through the recording from the first frame showing the MBoard logo and compare the toolbar position and number row with the settled keyboard. A screenshot taken after XCTest finds the keys can miss the jump.

For Space language swipes, run `testSpaceSwipeSwitchesLanguagesWithoutInsertingText` to check both directions, active Burmese composition, symbol layouts, emoji queries and ordinary taps. For Space cursor dragging, run `testSpaceDragAcrossBurmeseInPracticeField`, `testBurmeseVerticalSpaceDragKeepsCursorInPlace` and `testEnglishVerticalSpaceDragKeepsCursorInPlace`. Check that horizontal drags move by character and vertical drags leave the cursor in place even when the text contains line breaks.

For tablet layout changes, also run on the 13-inch iPad simulator. `testTabletTypingSizeSurvivesLayersSearchAndRotation` checks enlarged typing rows in both languages, Number Row, symbol switching, emoji search and rotation. Manually inspect the key labels and Burmese character holds, and try a narrower or shorter keyboard window to check that the layout returns toward phone sizing. The core sizing tests cover these space limits independently of the simulator's window modes.

For key-label changes, run `testKeycapFontSizeWhenKeyboardReopens` to check both sizes in the practice field. Run `KeyAppearanceTests` in the MBoard simulator test suite. It compiles the actual key and core sources into the test runner, compares keycap rendering with Button Shapes off and on in light and dark appearances, and checks transparent command outlines, label updates and disabled accessibility. The test-only accessibility setter runs only in the simulator and restores the previous preference; no private APIs are included in shipping targets. Keep these tests serial because Button Shapes is a simulator-wide setting.

`KeyAlternativeHintTests.testShiftedBurmesePrimaryGlyphsFitCompactKeys` checks full glyph rendering and keycap containment for the Burmese Shift layout in short keys. `testBurmesePrimaryGlyphsFitPortraitAndTabletKeys` also checks narrow phones, portrait keys and enlarged iPad keys, including wide Shift characters and Myanmar digits. `testEnglishNumberRowDistinguishesAutomaticAndManualShift` covers automatic capitals, manual symbol access, Caps Lock and returning from Burmese, restoring its saved settings afterward.

`KeyAlternativeHintTests` checks the rendered glyph bounds for every default hint at narrow-phone, portrait, landscape and iPad key sizes. It also checks that turning hints off restores the original rendering and preserves VoiceOver alternate actions. `testOptionalKeyAlternativeHints` covers changing the setting in the app and reopening the keyboard, case changes, layers, Number Row, emoji search and rotation in the practice field.

Also compare Button Shapes off and on under iOS Settings → Accessibility → Display & Text Size. English and Burmese letters, numbers and text command keys should keep the same appearance without underlines; transparent commands such as emoji Done should have an outline when enabled. Check Shift, symbol pages, Number Row, emoji search and landscape, including Myanmar digit ascenders and descenders. With VoiceOver, each key should remain one accessible button with its existing name and alternate actions. Restore the simulator's original accessibility settings afterward.

The UI suite opens a loopback-only test form in simulator Safari to verify both vowel orders, deletion and search submission. For manual Safari checks, test a webpage’s search box and a multiline text field. Type `ေ`, `က`, `ျ`, `ာ`, `့` and check for `ကျော့`. Press Search while the syllable is still active and check that the page receives that exact query once and the keyboard closes. In the multiline field, Return should add a newline and leave the keyboard open. Also try Backspace after `ေ`, `က` and check that a single `က` remains.

For text replacements, run `TextReplacementTests` and the text-replacement cases in `HostEditingTests` through `swift test`. `testSystemTextReplacementSuggestions` adds temporary English and Burmese entries in simulator Settings, checks the real supplementary lexicon, active Burmese composition, keeping shortcuts, Word Suggestions and a length-limited Safari field, and removes its entries afterward. `testAutomaticTextReplacementInteractions` checks the separate opt-in setting, native and Safari expansion/undo, quoted and accepted choices, double-Space in both layouts, punctuation/Return, suggestions off, emoji search, restricted fields and preference reloads. Its Safari cases verify undo before punctuation, single-Backspace deletion when a host rejects forward caret movement, and preservation of neighboring text at a length limit. `testAcceptedTextReplacementPreservesSavedCaseOnSeparators` checks that accepting a saved lowercase spelling prevents automatic pronoun capitalization on the following Space or punctuation. These tests restore preferences and remove their temporary system entries. Run them serially on an English-language simulator. Also verify a shortcut with digits, a Burmese shortcut with active composition, keeping the quoted shortcut, Word Suggestions off, Full Access off, and a Safari field with an insertion length limit. Changes made in iOS Settings may depend on when iOS refreshes its supplementary lexicon; reopen the keyboard after editing an entry.

For long-press changes, run `testLongPressDelayStagesAndPersistence` and `testCharacterHoldShowsDefaultBeforeExpandingAndCancelsPendingExpansion` and `testPendingAlternatesCancelWhenSourceMovesOrDisappears` in the simulator suite, plus `swift test`. Check Short, Normal and Long in both languages: brief holds show the default alternate, longer holds expand the choices, and release or cancellation prevents a late expansion. Also check Number Row, punctuation, emoji search, Space cursor dragging, Delete repeat and skin-tone choices. The hold-and-slide UI tests explicitly select Short and restore the saved delay afterward, so an existing Long preference does not change their expected timing.

Run `testTapSoundPersistsAcrossKeyboardLanguagesAndRelaunch` for the app preference and the device-specific Settings paths. Run `testTapSoundGuideFitsAccessibilityText` to check both steps at a larger text size. For audible verification on iPhone, enable Full Access and system keyboard sound, turn off Silent Mode and set haptics to Off. Compare Tap Sound Off and On in both languages. Check a letter, Space, Delete, a suggestion and a canceled tap. A held alternate should click once on acceptance. Restore the original settings afterward.

Run `testHapticModesPersistAcrossLanguagesAndRelaunch` on an English-language iPhone simulator with MBoard enabled. It opens iOS Settings, checks that haptic preferences and the Full Access Setting ဖွင့်ရန် link work with permission off and on, and restores the original permission and choice. On iPad it verifies that unsupported hardware omits the section. For haptic validation, use MBoard in a text field in another app on a physical iPhone with vibration enabled and Tap Sound off. Start with Full Access off and confirm typing and visual alternates work silently. Enable Full Access for MBoard. In Every Keypress, tap a letter, cancel a tap by dragging off the key, and hold and release a character alternate. Accept a suggested completion and a quoted spelling. Expect one tick per accepted key or suggestion and none for the cancellation. In Alternates Only, hold Burmese က for ဥ and English e for an accent. Expect one tick when the menu opens and none on sliding or release. Tap a suggestion in Alternates Only and verify it is silent. Choose Off, then revoke access with Every Keypress selected and verify silent typing in both cases. A simulator can verify the setting and resulting text. Feeling the tick requires hardware.

With a compatible MSpeech installed, compare ordinary keypresses before opening a microphone session, while listening, between phrases and after ending the session. Check that Start, Stop and explicit Insert each tick once in Every Keypress and that automatic insertion is silent. Repeat with Alternates Only and Off. Check the recorded phrase for audible tap noise.

For practice guide changes, run `testSetupLinksFollowInstructionsAndPolicyOpensLocally` and `testPracticeGuideFitsAtAccessibilityTextSize` on iPhone and iPad. Inspect the complete language-switch instruction, including its final Burmese sentence ending, at ordinary and accessibility text sizes.

For Typing Tips or keyboard menu changes, run `testTypingTipsShowsSharedShortcutsInBurmese` and `testFlatLogoMenuAndHideKeyboard`. Inspect the screenshots on iPhone and iPad for Burmese wrapping and the readable column width.

For theme changes, run `testThemesSyncBetweenAppAndKeyboard`, `testCreateEditAndSwitchBorderlessColorTheme`, and `testPhotoThemeFramingAndTyping` on iPhone and iPad. The photo test needs an image in the simulator’s Photos library. On an empty simulator, use `xcrun simctl addmedia <device-id> <image-path>` first. A portrait photo makes the vertical crop easy to see when the keyboard rotates. With Full Access off, switch between two photo themes from the keyboard menu and check the framing after rotation. For memory comparisons, measure the keyboard extension during repeated switches between the same large photos. The containing app runs in a separate process. `KeyAppearanceTests` covers toolbar contrast, borderless keys, and top corners.

For app Keyboard Preferences changes, run `testAppCapitalizationPreferenceChangesShiftWhenKeyboardReopens` and `testOptionalKeyAlternativeHints` with Full Access off. Core tests cover preserving the extension's saved preferences until the user chooses an explicit value in the app. On upgrade, open the keyboard once and verify that the app checkmarks all saved choices, including Number Row, Keyboard Height, Haptic Feedback and Long-Press Delay.

For Burmese settings copy, run `testSettingsOptionsUseBurmeseCopy` and inspect the captured preference choices for line wrapping.

## Check toolbar translation

For copied text, run `ClipboardReaderTests` and `TypingTests/testReadCopiedTextWithEmptyFieldAndDraft` with the simulator translation pack and `TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP`. The simulator can deny a cross-app paste without prompting. That path exercises the system Paste button. On an iPhone with paste permission set to Ask, copy a message in another app and choose **MBoard Menu → Read in Burmese**. Confirm that **Allow Paste** opens the result without another tap. Check that denying paste leaves the draft intact and offers Paste. Confirm that switching apps while a request is pending discards it.

Inspect the screenshots from `testLongDraft500` and `testLongShortcutPreviewAndBlankLine` before and after scrolling. Check that text stays between the fixed controls, the keyboard corners remain unchanged and the backdrop continues into the system globe row without a separate band. Check short text centering, full-height action capsules, Close, Replace and Undo with `testDirectTranslationReviewReplaceAndUndo`.

With Default height and Number Row off, compare the portrait phone’s progress view and long result. The header should rise once, the action row should stay above the globe strip, and scrolling should keep both controls in place. Switch targets during the review and verify the expanded height holds. Close, Replace and Add Below should restore the typing height immediately without sliding the header down inside the expanded keyboard. Check that Taller and Number Row each skip expansion. Run `TypingTests/testCancelTranslationDuringDecodingAndRestart` and `TypingTests/testTallerKeepsLongTranslationAtTypingHeight` for dismissal and saved height. Run `DirectTranslationTests/testExpansionRequiresMoreThanOneExtraRenderedLine` and `KeyboardSizingTests` for the overflow threshold and scene limits.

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

In the iOS 27.2 simulator practice field, type `က` after `ဒီနေ့ ရုံးမသွားဘူး။`, delete the letter and tap Translate. UIKit can report an empty field while the draft remains visible. The full-stop test accepts an immediate correct result or checks that a refusal preserves the draft and tapping back at the end restores translation. Look for `Empty proxy after Delete` in the test log to distinguish the recovery path.

Run `swift test` for resumable transfers, model publishing, removal, caret verification and undo. `TranslationTransferTests` covers cancellation, server range handling and checksum failure. Run `testCancelLongTranslationScanRestoresEnd` for the first keystroke after cancelling a scan. Check `testTranslationPanelKeepsBothActionsAndBurmeseSpacing` for narrow screens, Burmese title centering and both Replace states. Run `testCopyTranslationKeepsMultilinePreviewAndDraft` to check the clipboard, preview and unmodified source with both Full Access settings. Keep `Core/TranslationModel.swift` identical to standalone MSpeech’s `App/TranslationModel.swift`. Run `MBoardUITests/DirectTranslationTests` with `TEST_RUNNER_MBOARD_TEST_TRANSLATION_DIRECTORY` pointing to the verified model, tokenizer and reference.jsonl from MSpeech’s English evaluation. Run `TypingTests/testTranslationSetupInMBoard`, `TypingTests/testDirectTranslationReviewReplaceAndUndo`, `TypingTests/testHighlightedTranslationIsRefusedWithoutEditing`, `TypingTests/testMultiSentenceTranslation` and `TypingTests/testMultiSentenceTranslationInSafari` on an enabled simulator with the English model installed and `TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP` set to the shared group below.

Use `TranslationDraftTests` for the 2,000 written-unit boundary, byte cap and syllable-safe tokenizer cuts. Check `testPreviewMeasuresRenderedTextAndReflows` for font sizing. Run `testOversizedDraftRefused` and `testHighlightedTranslationIsRefusedWithoutEditing` for the exact Burmese notices. Use `testVisibleLongListUsesAddBelow`, the five `testContinuousDraft…` cases, `testPreserveOriginalWhenTranslationSpansSentences` and `testShortMultilineDraftUsesAddBelow` to check Add Below with both visible and windowed originals. Check that Replace remains visible and is disabled for windowed originals. A multiline result alone must never disable Replace. Check `testLongDraftWithTrailingBlankLine` and `testOversizedDraftAcrossParagraphs` with the cursor at the end. Run `testVisibleShortDraftInSafari` for Undo and rollback when Safari accepts only a prefix. A complete translation may span multiple windows even when the original fits in one. Only fully visible, verified results qualify for Undo.

Check the Burmese progress label, top-left Close button and Add Below notice in `testLongDraft500`. Verify the notice disappears on timeout and on the next keystroke in `testLongShortcutPreviewAndBlankLine`. Short verified replacements should still offer Undo. Run `testStackedDraftBeyond2000SwiftCharacters` for a 90-sentence draft beyond the former limit. Run the four `TypingTests/testLongDraft…` cases with English selected. They check 500, 1,000 and 2,000 Swift characters in the practice field and 2,000 in a Safari textarea. They compare every sentence and paragraph with independent references and verify the entire original plus the appended text. Repeat on hardware with varied real-world drafts and check the keyboard footprint, cancellation during capture and decoding, and limits in the host editor.

Check an absent model, cancellation, retry, and reuse in both installation orders. Verify keyboard-only translation with Full Access off. On a device, check Apple’s missing pack prompt, cancellation, installed pairs offline, target persistence after a keyboard restart, short and token-heavy drafts, repeated dictation followed by translation, and physical footprint under memory pressure. Translate to English, switch to Japanese and start a second draft with Japanese remembered. The one-letter recovery test injects low memory during both model loading and inference. Check that one automatic retry succeeds when memory returns, persistent pressure offers **Try Again**, and changing the draft cancels recovery. After a memory error, verify both **Try Again** and switching to English can recover without reopening the keyboard. Check suggestions and the next microphone tap after recovery. Simulator memory limits and Apple language support differ from devices.

## Check direct keyboard dictation

WebKit microphone capture and offline embedded recognition are required parts of direct dictation. Run `swift test` for unchanged-caret insertion, recovery after typing or selection, expiry, replacement and single-use claims. Run the native simulator suite against the actual capture, dictation and minimal-runtime sources:

```sh
xcodebuild test -scheme MBoard -destination "id=$device" -parallel-testing-enabled NO \
  -only-testing:MBoardUITests/DirectDictationTests
```

This covers microphone release, permission failure, interruption, stale inference callbacks, WebKit recording tokens, malformed audio, and loading/unloading the bundled quantized model with one-, fifteen- and twenty-second inputs. Lifecycle tests inject capture/audio and recognition responses to keep timing and permissions deterministic.

`testDirectDictationRecoversAfterTypingAndKeyboardDismissal` additionally exercises real WebKit capture in the keyboard, then substitutes a local speech clip for final inference. Use a dedicated simulator with MBoard enabled, grant Microphone access to MBoard, and end any companion session. Put a 0.45–15 second mono speech clip named `dictation-test.mp3` in the preferences App Group. Build this test with the existing simulator-only sample flag:

```sh
preferences_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard)
dictation_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard.dictation)
TEST_RUNNER_MBOARD_DIRECT_DICTATION_TEST=1 \
TEST_RUNNER_MBOARD_PREFERENCES_TEST_GROUP="$preferences_group" \
TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP="$dictation_group" \
xcodebuild test -scheme MBoard -destination "id=$device" -parallel-testing-enabled NO \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG MBOARD_DICTATION_SAMPLE' \
  -only-testing:MBoardUITests/TypingTests/testDirectDictationRecoversAfterTypingAndKeyboardDismissal
```

The test restores the direct-dictation preference and Full Access setting. Remove the clip afterward and restore any microphone permission changed for testing. Build normally afterward to remove the simulator-only audio substitution.

To evaluate quantization quality on a local held-out corpus, create a UTF-8 TSV with `audio` and `text` columns. Each audio path is relative to the manifest and points to a 16 kHz mono PCM16 WAV, 0.45–15 seconds long. Run `uv run --python 3.12 --with onnxruntime==1.24.2 --with numpy==2.5.5 python3 Scripts/evaluate-dictation.py /path/to/holdout.tsv --baseline /path/to/mspeech/Resources/freococo.onnx`. The report includes per-clip transcriptions, aggregate Unicode character error rates, inference timings and model size. It fails when the quantized CER exceeds the baseline by more than two percentage points; `--max-cer-regression` sets the acceptance threshold. Keep recordings and transcripts local. Include different speakers, speaking rates, quiet speech and background noise; one successful clip is a smoke check rather than a quality evaluation.

For a requested physical-device check, use real speech in several host apps, both microphone permission states, Full Access off/on, recording interruptions, lock/background, rapid restart, caret moves, selections and explicit recovery. Exercise 15-second phrases and repeated phrases while observing the keyboard process's physical memory footprint. Verify recording stops when leaving the keyboard, and regular typing remains usable throughout.

For dictation Undo, the core suite covers single-use deletion of Burmese and emoji, unchanged-caret and selection guards, clipped or hidden context, bounded context windows and rejected host deletions. `testDictationUndoRemovesOnlyLatestPhraseAndDismissesAfterTyping` checks the visible action with Word Suggestions off, earlier-text preservation, repeated phrases and dismissal after typing. The direct-capture recovery test also checks that explicit and automatic built-in insertions offer Undo.

## Check MSpeech dictation

Device builds need a dedicated App Group shared by the signed MSpeech app, MBoard and its keyboard extension. The default is `group.com.eimg.mboard.dictation`. Keep this separate from MBoard’s preferences and themes group.

Run `swift test` for stale commands, expired sessions, microphone reservations and concurrent result claims. `testShortcutReservationBlocksLocalStartAndRecovers` checks the visible keyboard’s reservation, legacy readiness, release, expiry and transition to a companion session. The simulator UI regressions use invented phrases and the real keyboard. Install MBoard first, enable it in Settings and select it in the practice field. On a simulator reserved for testing, run the following commands with its UDID. The tests enable Full Access and restore its prior setting. End any active MSpeech session first. The readiness test checks shortcut presses before focusing a field, while typing, while an inline setup notice is visible and after leaving the app. Inline notices preserve typing eligibility.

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

For a paired build, install the compatible MSpeech app on the same iPhone simulator. Grant MSpeech microphone access, set `TEST_RUNNER_MBOARD_PAIRED_SPEECH=1` and run `testPairedMSpeechSessionAppearsAndEndsInKeyboard`. This checks session availability across the two installed apps. Run MSpeech’s speech tests to exercise preview and final inference with its bundled test clip. On a physical device, verify a session in Messages, a cold start from the Action button, ending or interrupting the microphone session, moving the cursor during a phrase, and ordinary typing with Full Access off.

## Check arithmetic suggestions

Run `swift test --filter ArithmeticSuggestionTests` for parsing, digit scripts, rounding and preview formatting. Run `testArithmeticSuggestionsInThePracticeField` on the iPhone simulator to check both tap actions, Space and Word Suggestions off. The arithmetic preview tests in `KeyAlternativeHintTests` check how the full answer and Burmese digits fit at different widths.

## Maintain English next-word suggestions

The keyboard bundles a ranked table of continuations after one or two English words. The compressed Tatoeba English CC0 snapshot in `Dictionary/` is a generator input and stays outside the app. Rebuild with `python3 Scripts/generate_english_next_words.py`, or use `--check` to compare the committed table. Generation requires at least five observations and restricts output to a reviewed conversational vocabulary. When refreshing the snapshot, update its checksum and source date, review the resulting suggestions, and update the [third-party notices](THIRD_PARTY_NOTICES.md).

Run `swift test` for lookup, boundary, spacing and learning coverage. Run `testNextWordsInThePracticeField` on an iPhone simulator to check chained English predictions, punctuation and an explicitly spaced Burmese phrase.

## Maintain the Burmese word list

Record a verified ICU typo in [corrections.tsv](Dictionary/corrections.tsv) with the original spelling, a tab and the corrected spelling. Put reviewed missing words in [additions.txt](Dictionary/additions.txt), one per line. List each approved dictionary removal in [exclusions.txt](Dictionary/exclusions.txt) using the exact ICU spelling. Include the review decision or spelling evidence in the change description.

Run `python3 Scripts/generate_burmese_words.py` and commit the reviewed entries together with the regenerated [word list](Core/Resources/BurmeseWords.txt). The script checks the ICU download against its pinned SHA-256, removes duplicates and sorts the output by UTF-8 bytes for prefix lookup. Use `--source /path/to/burmesedict.txt` to rebuild offline from a local copy. Add `--check` to verify the committed output without writing it.

When upgrading ICU, update the source URL, checksum and [notices](THIRD_PARTY_NOTICES.md). Review any correction whose original spelling disappeared upstream, and verify that the intended spelling is still present before retiring the correction.

## Report a typing issue

Include the iOS version, host app, keyboard language, and shortest sequence of taps that reproduces the issue. For editing bugs, mark the caret or selection and include the expected and actual text. A made-up example such as `သူကျော|` is enough. For layout issues, identify the key, layer, and whether you tapped or held it.

For dictation issues, identify built-in keyboard dictation or the MSpeech workflow, both apps’ versions when relevant, Microphone and Full Access permission states, and whether you typed, moved the cursor or hid the keyboard before the result appeared. Include the visible error and expected insertion behavior. Use an invented phrase; keep personal recordings and transcripts out of public reports.

## Propose a change

Keep key feedback and text insertion responsive. Preserve surrounding text and Burmese spacing. If a change affects composition, deletion or completion, add a regression case under `Tests/` and try it in the practice field. For new dictionary or emoji data, include its upstream version, provenance and redistribution notices.

## Prepare a store update

Use [App Store preparation](APP_STORE.md) for the current release notes, reviewer instructions, screenshot device sizes and validation limitations. All app and extension targets must share the release version and build number. Preserve the established API/cloud distribution signing path; an account-only command may report no local distribution certificate even when API signing works.

For repeatable screenshot capture, enable MBoard on the simulator, choose the matching system appearance and set `TEST_RUNNER_MBOARD_STORE_APPEARANCE=light` or `dark` when running `MBoardUITests/TypingTests/testCaptureAppStoreScreenshots`. The test types invented bilingual text with the real keyboard. Light mode also captures emoji and MSpeech Lite history with sample notes.

For the translation preview, run `MBoardUITests/TypingTests/testCaptureStoreTranslation` in light mode with `TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP` set to the simulator's shared dictation container as described above. The test types a Burmese question, supplies an English sample reply through the companion bridge and restores the simulator's Full Access preference. Both capture tests skip ordinary runs. Export their named PNG attachments from the xcresult bundle and inspect them before replacing the files under `docs/images/iphone` and `docs/images/ipad`.
