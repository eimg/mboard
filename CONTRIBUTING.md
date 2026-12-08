# Contributing to MBoard

## Build from source

1. On a Mac with Xcode and an iOS simulator runtime installed, open `MBoard.xcodeproj`.
2. Select the **MBoard** scheme and an iPhone or iPad simulator, then choose **Product → Run**. Xcode installs the practice app and its keyboard extension together.
3. For your own iPhone or iPad, select your development team under **Signing & Capabilities** for both the **MBoard** and **Keyboard** targets. Use a unique app bundle identifier and give the extension the same prefix, for example `org.example.mboard` and `org.example.mboard.keyboard`. Register two App Groups for both targets in `Shared/MBoard.entitlements`. Set the preferences group in `Core/KeyboardPreferences.swift` and the dictation group in `Core/DictationBridge.swift`. To test with your own signed MSpeech build, configure it to use the same dictation group. Select your paired device and run the app.

## Try a change

The app and extension use UIKit. The Swift package contains the composition, layout and completion logic and can be tested independently from the repository root.

```sh
swift test
```

For the UI tests, use an iPhone simulator running iOS 17 or later. Run the practice app once, enable MBoard in iOS Settings, and select it in the practice field using the globe. Make sure the software keyboard is visible, then choose **Product → Test** in Xcode with the **MBoard** scheme.

For keyboard-height changes, run `swift test` and `testKeyboardHeightAcrossLayersSearchRotationAndRelaunch` on both iPhone and 13-inch iPad simulators. The UI test checks Default/Taller selection, both languages, Number Row, symbol pages, populated emoji search, rotation, the app preferences column width and control bounds, and actual key-height persistence after relaunch, restoring its saved preferences afterward. It also rotates while the choices remain open to check the readable column and compact scrolling. Inspect the attached choices, typing and search screenshots. Core sizing tests cover compact heights and short windows, including limits that reserve room for the host and search results.

For a globe-switch height regression, run `testAppLayoutPreferencesAcrossGlobeSwitches` and record the practice field in portrait. Keep English selected and cycle through Default without Number Row, Taller without Number Row, Taller with Number Row, and Default with Number Row. Make each change from the app’s Keyboard Preferences, then return to the practice field and tap it to open MBoard. Switch away with the globe and return to MBoard in the same field. Repeat the last switch with the settings untouched as a control. Step through the recording from the first frame showing the MBoard logo and compare the toolbar position and number row with the settled keyboard. A screenshot taken after XCTest finds the keys can miss the jump.

For Space language swipes, run `testSpaceSwipeSwitchesLanguagesWithoutInsertingText` to check both directions, active Burmese composition, symbol layouts, emoji queries and ordinary taps. For Space cursor dragging, run `testSpaceDragAcrossBurmeseInPracticeField`, `testVerticalSpaceDragInPracticeField` and `testEnglishVerticalSpaceDragAtLineAndDocumentEdges`. These cover character movement, explicit line breaks and document edges.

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

## Check MSpeech dictation

Device builds need a dedicated App Group shared by the signed MSpeech app, MBoard and its keyboard extension. The default is `group.com.eimg.mboard.dictation`. Keep this separate from MBoard’s preferences and themes group.

Run `swift test` for stale commands, expired sessions and concurrent result claims. The simulator UI regression uses an invented phrase and the real keyboard. Install MBoard first, enable it in Settings and select it in the practice field. On a simulator reserved for testing, run the following commands with its UDID. The tests enable Full Access and restore its prior setting. End any active MSpeech session first. The readiness test checks shortcut presses before focusing a field, while typing, while the keyboard’s setup guide is open, after closing the guide and after leaving the app.

```sh
dictation_group=$(xcrun simctl get_app_container "$device" com.eimg.mboard group.com.eimg.mboard.dictation)
TEST_RUNNER_MBOARD_DICTATION_TEST_GROUP="$dictation_group" xcodebuild test -scheme MBoard \
  -destination "id=$device" -parallel-testing-enabled NO \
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

## Propose a change

Keep key feedback and text insertion responsive. Preserve surrounding text and Burmese spacing. If a change affects composition, deletion or completion, add a regression case under `Tests/` and try it in the practice field. For new dictionary or emoji data, include its upstream version, provenance and redistribution notices.
