# MBoard App Store preparation

| Field | Value |
| --- | --- |
| App Store name | MBoard - Burmese Keyboard |
| App Store Connect | https://appstoreconnect.apple.com/apps/6839504034/distribution |
| Bundle ID | com.eimg.mboard |
| Previous release | 0.3.0 (23) |
| Release candidate | 0.4.1 (27), app and keyboard extension |
| Support | https://github.com/eimg/mboard/blob/main/SUPPORT.md |
| Privacy policy | https://github.com/eimg/mboard/blob/main/PRIVACY.md |
| Privacy answers | Data Not Collected, no tracking |

## Release candidate · December 11, 2026

Build 27 includes saved-note translation, long drafts, updated preview controls and resumable model downloads. The keyboard also releases old key layouts and ignores late background notifications from other hosts.

**Hold for the maintainer’s final device test and approval.** The original build 27 archive predates both keyboard fixes. Do not export or upload it. After approval, create a fresh archive from the tested source, verify both targets and replace build 26 in the draft only after distribution validation and processing.

All 204 core tests passed. Simulator coverage included offline translation, cancellation and restart, repeated Replace and Undo, multiline Add Below, saved-note translations after model removal and WebKit microphone capture with a local speech fixture for recognition.

### Keyboard memory and host switching · December 11, 2026

After 22 openings in a matched simulator comparison, the updated keyboard retained one key layout and 46 key buttons. The earlier keyboard retained 22 layouts and 1,012 buttons. UIKit can still retain empty input views.

On an iPhone 15 Plus running iOS 27.3, one keyboard process completed 40 reopens, 100 translations, 33 Replace and Undo cycles and a translation after five minutes idle. Median physical footprint over the last 50 translations was 30.64 MiB. The highest recorded sample was 33.03 MiB. Instruments missed most of the idle interval, with 30.64 MiB recorded before it and 30.58 MiB on return. A separate run passed eight Safari and MBoard round trips. These checks used toolbar translation. The paired MSpeech shortcut and physical Back Tap still need a final check.

### Previous upload · December 10, 2026

Apple validated and processed build 26. It was attached to the 0.4.1 draft with release after approval enabled. Submission remains with the maintainer. The signed archive and IPA are stored locally under `releases/MBoard-0.4.1-26.*`. The app and extension versions, distribution signatures, shared App Group and embedded speech model were verified.

## Toolbar translation in 0.4.1

The app and keyboard share the English model with MSpeech 0.4.1. The translation weights are an optional download.

For review, open **MBoard → Translation** and download the shared English model if needed. Type Burmese in the practice field and tap **Translate** without selecting text. Check Close, Copy, Replace, Add Below and Undo. This path works without standalone MSpeech or Full Access. On iOS 18 or later, switch to Japanese, confirm any missing Apple pack, then translate another draft with Japanese remembered. The iOS 26 requirement for additional languages applies to the separate MSpeech shortcut.

### Burmese drafts and review controls · December 11, 2026

Both translation paths now count up to 2,000 written units, grouping stacked Burmese letters and marks with their syllable. The 32 KiB limit still applies. In the simulator, both paths translated the same 90-sentence draft beyond 2,000 Swift characters and matched every reference sentence. The shortcut test used a simulated keyboard reply. The two review panels share the same native buttons. Check on-device memory pressure and the physical Back Tap gesture before release.

The simulator also verified a short multiline draft with the offline English model. The toolbar preview, Add Below insertion and MSpeech shortcut result preserved the typed breaks and blank line. Test a downloaded Apple language on device before release.

### Long draft tests · December 10, 2026

These tests cover changes made after the previous upload. On the iPhone simulator the toolbar translated 500, 1,000 and 2,000 characters in the practice field and 2,000 in a Safari textarea. The largest test compares all 89 sentences and the paragraph breaks with known English outputs. It checks Add Below against the full original plus the translation. The simulator keyboard process reached a measured peak of about 59 MiB in the repeated test run. Before release, repeat with the new keyboard on physical hardware, including after dictation. The updated MSpeech and MBoard builds also support 2,000-character shortcut drafts. Test the actual Triple Back Tap gesture on hardware before release.

### Toolbar memory check · December 10, 2026

Before long-draft support, an instrumented Release keyboard on one iPhone 15 Plus running iOS 27.3 completed 18 practice drafts and three English/Japanese switches in one process. The peak physical footprint was 37.8 MiB. A separate run that included inputs at the 240-character and 128-token limits peaked at 40.7 MiB. Those longer fixtures were supplied directly to the translation engine because the host exposed shorter selections.

With temporary test allocations reducing available memory to about 19 MiB, the keyboard declined two requests. After the allocations were released, switching to English and tapping Try Again in Japanese both recovered without restarting the keyboard. The 58.4 MiB process peak in that run includes the test allocations. These are observations on one device. Keep the physical checks below for other hosts and devices.

## Description

MBoard is an offline Burmese and English keyboard for iPhone and iPad. Switch languages with a tap or a swipe on Space, type Burmese vowels in either order, and complete words as you type.

Translate Burmese right on the keyboard. Leave the cursor at the end of your draft and tap Translate beside the microphone. Review the result before replacing the original or adding the translation below it. Undo can restore a verified replacement.

Download the Burmese-to-English model (424 MB) once in MBoard under Translation. It works offline without Full Access, a microphone or a separate app. On iOS 18 or later, tap the language above the translation to choose another supported language. Apple Translation uses the English result and may need an additional language download.

Hold keys for Burmese stacked consonants or English accents. Search emoji in either language, turn on the number row, or choose a color or photo theme. Typing, suggestions and emoji work without Full Access.

Record short Burmese voice notes in the MSpeech tab, even before you install the keyboard. Browse transcripts by date and translate a saved note with the same English model. Copy the original or the translation separately, share the transcript or delete the note.

To dictate into a text field, enable voice typing in MBoard, allow microphone access and turn on Full Access for the keyboard. Tap the microphone, speak and pause. Both voice features work offline with the built-in speech model. For continuous dictation, the separate MSpeech app offers the Dictate with MBoard shortcut.

## What’s New in 0.4.1

Translate Burmese drafts of up to 2,000 written units without leaving the keyboard. Tap Translate beside the microphone to preview the result. Copy it, add it below your draft or replace a fully visible original. Undo is available for verified replacements.

Download the English model once in MBoard. You can pause and resume the download. On iOS 18 or later, tap the language in the preview for more options.

Record offline voice notes in the MSpeech tab. Tap Translate beside Copy on a saved note to see both versions. Translations stay with the note on your device.

## App Review notes

To test on-keyboard translation, add MBoard in Settings → General → Keyboard → Keyboards → Add New Keyboard. Full Access, microphone access and the separate MSpeech app are unnecessary for this test.

1. In MBoard → Translation, download the English model (424 MB).
2. Paste နေကောင်းလား into the practice field and select MBoard with the globe key.
3. Leave the cursor at the end with no selection. Tap Translate beside the microphone. Review the English result, tap အစားထိုးပါ (Replace), then Undo. Translation runs on device.
4. To test voice notes separately, open MSpeech, tap the microphone, allow recording and speak a short Burmese phrase. Pause, then tap Translate beside Copy on the saved note. This works without installing the keyboard or enabling Full Access.

## Screenshots

The [iPhone](docs/images/iphone/) and [13-inch iPad](docs/images/ipad/) sets show light typing, direct translation, dark typing, emoji and MSpeech Lite in that order. The keyboard translated နေကောင်းလား with the installed model on both simulators. The original PNG sizes are 1320 × 2868 and 2064 × 2752.

## 0.4.0 checkpoint validation

On December 10, 2026, 173 core tests passed, including length-limited selection recovery, interrupted handoff cleanup, Unicode input limits and Undo. The iPhone simulator exercised WebKit capture with a local speech fixture, shortcut reservations, whole-field translation at different cursor positions and suppression of suggestions during review. The iPad simulator verified the setup instructions at accessibility text sizes. The signed Debug app and keyboard both report 0.4.0 (24). The keyboard contains the speech recognizer. Translation weights stay in standalone MSpeech’s optional download.

On December 9, 2026, 161 Swift tests and 26 iPhone simulator tests passed. Coverage included the idle toolbar, theme contrast, shortcut reservations, Undo, voice note history and offline recognition. The direct dictation recovery test opened WebKit microphone capture and used a local speech fixture for final recognition. The [README screenshots](docs/images/0.4.0/) show the simulator with sample content.

An unsigned iOS Release build verified 0.4.0 (24) in both bundles, both privacy manifests and one copy of the model, vocabulary and speech licenses in the embedded keyboard.

## Withdrawn 0.4.0 submission · December 10, 2026

Apple validated and processed 0.4.0 (25). Both the app and keyboard have the matching build number. The distribution signature, App Groups, privacy manifests and embedded speech resources were checked. The signed IPA and archive are stored locally under `releases/MBoard-0.4.0-25.*`.

Build 25 replaces build 24 with a transparent recorder inset. Simulator tests checked live drafts, large text and scrolling the last note above the microphone. The draft reached Ready for Review with build 25, updated description, release notes and reviewer instructions. The maintainer withdrew the submission before review to prepare 0.4.1.

## Physical device checks

- Check microphone permission denial, interruptions, backgrounding, lock, rapid restart, repeated long phrases, memory use and typing in several host apps on physical devices. A speech fixture checks inference for one recording. Broader accuracy testing needs a held-out multi-speaker corpus.
- Check Translate with MBoard on a physical iPhone with both 0.4.1 apps. Verify that a selection is refused without editing. Try a cursor inside a Burmese draft, Close, Copy, Add Below, Replace and Undo. Include a length-limited field, a missing Apple language and an installed language in airplane mode.

## Previous build

The 0.3.0 (23) archive and IPA used Xcode 27.2 and the iOS 27.2 SDK. The distribution IPA passed validation and the build was approved by App Review. Local artifacts under `releases/` are excluded from Git.
