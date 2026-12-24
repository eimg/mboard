# MBoard on the App Store

| Field | Value |
| --- | --- |
| App Store name | MBoard - Burmese Keyboard |
| App Store Connect | https://appstoreconnect.apple.com/apps/6839504034/distribution |
| Bundle ID | com.eimg.mboard |
| Subtitle | Voice Typing & Translation |
| Last verified store version | [0.6.0](https://apps.apple.com/us/app/id6839504034), verified December 21, 2026 |
| Candidate | 0.8.0 (42), app, keyboard and Live Activity extensions |
| Released version | 0.7.2 (36), app, keyboard and Live Activity extensions |
| Support | https://github.com/eimg/mboard/blob/main/SUPPORT.md |
| Privacy policy | https://github.com/eimg/mboard/blob/main/PRIVACY.md |
| Privacy answers for the previous build | Data Not Collected, no tracking |

## Candidate · 0.8.0 (42)

The unsigned Release build reports 0.8.0 (42) for the app and both extensions. All 228 Swift package tests passed with the four local voice packs. Simulator checks covered WebKit capture callbacks, offline inference, Pro setup and draft handling, Quick Paste and Undo, Emoji Row, regional layouts, translation and recording recovery. The Pro tests use local replies.

Before submission, check an upgrade from build 36, including saved keyboard preferences, voice selection, notes and downloaded models. Emoji Row and Pro should both start off. Verify the distribution profile and production App Attest enrollment on hardware, arrange private review access, and review App Privacy answers for Pro audio, drafts, access codes, device keys, usage metadata and third-party processing. See the [privacy policy](PRIVACY.md#optional-mboard-pro).

### App Privacy worksheet for Pro

The current field reads **Access Code**. When it changes to **Invite Code**, update the bundled policy, app description, screenshots and private reviewer instructions together. Describe the actual invitation process and any eligibility conditions. Keep working codes out of public materials.

Draft for the next submission. The previous **Data Not Collected** answer does not cover Pro. Include the app, keyboard, MBoard service, AI providers and SDKs in the [App Privacy assessment](https://developer.apple.com/app-store/app-privacy-details/). A feature being optional does not by itself exempt it.

| Data type | Proposed answer and purpose | What to verify |
| --- | --- | --- |
| Device ID | Collected, linked to device, App Functionality | The registered public key identifies an installation. It remains associated with the access-code hash after local disable. Check the production App Attest flow. |
| Product Interaction | Collected, linked to device, App Functionality | Per-device request counts outlive a single request. They support access limits and abuse prevention. Distinguish them from aggregate spending. |
| Audio Data and Other User Content | Include voice clips, spoken instructions, transcripts and free-form drafts in the assessment for App Functionality | Apple excludes data accessible only for the time required to serve a real-time request. Verify downstream handling before relying on this. If retained, disclose the affected types, purposes and actual linkage. |

Check the use of temporary IP-derived limits and the code hash against the final identifier disclosures. A shared code does not by itself identify an account. No advertising or tracking use is intended for Pro. Reconcile both app and keyboard privacy manifests with the signed archive, SDK reports and App Store Connect answers.

- Confirm input/output logging and data-use opt-ins are off in the production OpenRouter account. Check [content screening and metadata](https://openrouter.ai/docs/guides/privacy/data-collection) and [in-memory caching](https://openrouter.ai/docs/guides/features/zdr) for both speech and writing. Do not infer an exemption from the ZDR label alone.
- Before sharing personal data, explain in the activation flow which third-party AI services receive speech and drafts, why, and how to decline or disable Pro. Verify explicit agreement under [Guideline 5.1.2](https://developer.apple.com/app-store/review/guidelines/#data-use-and-sharing). Microphone and Full Access permissions alone do not communicate this choice.
- Confirm the [published policy](https://github.com/eimg/mboard/blob/main/PRIVACY.md) matches the bundled copy. Verify activation from a fresh distribution install with the backend available. Put reusable access details only in private App Review notes. Explain how users obtain access and whether payment is involved. Review [Guideline 3.1.1](https://developer.apple.com/app-store/review/guidelines/#in-app-purchase) separately if access depends on payment.

## Before submitting a build with handwriting

Recheck the archive’s combined privacy report, update App Store Connect disclosures for Google ML Kit and publish the matching policy before submission. The SDK declares unlinked device ID, product interaction, performance, other diagnostic data, other user content and other data types. Complete the [physical-device checks](CONTRIBUTING.md#check-burmese-handwriting) first.

## Release · 0.7.2 (36)

Build 36 replaced draft build 35 and keeps the pending Mon ေ separate from the previous syllable. For the next submission, check the selected voice on hardware after upgrading from builds 33, 34 and 36. Verify native playback, cache replacement and playback with the cache missing. Follow the [Read Aloud checks](CONTRIBUTING.md#prepare-read-aloud). Confirm microphone capture, handwriting and the privacy report for the new build.

## Previous candidate · December 21, 2026

Build 33 follows the public 0.6.0 version. The gallery was prepared locally. Complete the device and privacy checks before creating a distribution archive. The signed export and submission records below belong to previous builds.

Local checks passed for the unsigned device build, 220 core tests with all four voice packs, 26 app-hosted tests and 58 distinct UI tests across iPhone and iPad simulators. Simulator checks included first-run voice setup, keyboard switching, editing, translation, dictation controls and saved audio. Live microphone capture and handwriting recognition still need hardware checks.

## Superseded candidate · December 17, 2026

Build 31 includes the original recording controls, revised translation navigation and the saved transcript selector. Keep the archive and symbols in `releases/MBoard-0.5.1-31.xcarchive`. No 0.5.1 upload, submission or release has been made. Check the previous 0.5.0 (30) upload in App Store Connect before choosing a version for review.

The local App Store distribution export is `releases/MBoard-0.5.1-31.ipa` (SHA-256 `d275f67875113ef7bf0ba96f543581bf1a82b6fd01346d19507e12a0f812605b`). The signatures, versions, app groups and matching debug symbols were checked for the app and both extensions. All 229 core tests and 19 selected simulator tests passed. Complete the device review and Apple validation before upload.

Check the current screenshots, microphone behavior, keyboard handoff, privacy answers and distribution validation before submission. Coordinate MBoard availability with MSpeech so users can migrate their shortcuts.

## Previous candidate · December 16, 2026

The 0.5.0 archive contains the app, keyboard and Live Activity extension at build 30. Local signature and debug symbol checks passed. All 229 Swift package tests and 44 selected simulator tests passed, including offline recognition, interrupted notes, shortcuts, keyboard dictation, clipboard translation and reader accessibility. The translation test used a verified local English model. The [physical device checks](#physical-device-checks) and App Store distribution steps remain separate.

## Submission · December 14, 2026

Apple received 0.4.2 (28) with five screenshots each for iPhone and iPad. At submission, App Store Connect showed Waiting for Review, automatic release after approval, no phased rollout and all 175 storefronts enabled. Check [App Store Connect](https://appstoreconnect.apple.com/apps/6839504034/distribution) for live status.

The submitted build passed 207 Swift package tests. The delayed Paste fix and new keyboard tools are included in the [0.5.1 release candidate](CHANGELOG.md). Keep signed archives and debug symbols outside Git.

## Promotional text

Type in Burmese and English or add Shan, Mon and S’gaw Karen. Dictate in Burmese offline. Preview four voices and download one to listen to your drafts.

## Description

Write a Burmese greeting and an English reply in the same message. Enable Shan, Mon or S’gaw Karen on the MBoard tab for offline word suggestions. Add Eastern and Western Pwo Karen for typing, or enable Ta’ang and Pa’O characters on the Burmese keyboard. Hold the globe to choose a layout or swipe left or right on Space to switch. MBoard works on iPhone and iPad.

Speak in Burmese
Tap the keyboard microphone, speak and pause to insert a phrase. To use voice typing, enable it in MBoard and allow Microphone and Full Access. Standard dictation runs offline with a built-in model.

MBoard Pro is optional and requires an access code. It sends recordings and drafts you choose to process online for dictation, voice instructions and rewriting. Hold the Pro microphone for offline dictation.

Translate a draft
Place the cursor at the end of a Burmese draft and tap Translate Draft. Review the English result, copy it, add it below your draft or replace the original when the entire draft is visible.

Read a reply in Burmese
Copy a message and choose Read in Burmese from the MBoard logo menu. Check the detected language and change it if needed. Reading copied text requires Full Access and leaves your draft untouched.

Download the 266 MB model once in MBoard under Translation. Burmese and English translation then works offline. On iOS 18 or later, additional languages use Apple Translation through English and may need a separate language download.

Keep voice notes
Open the MSpeech tab to record a quick note or tap ∞ for continuous recording, even before installing the keyboard. Pause and resume, or keep recording with the screen locked. Browse transcripts by date, replay recordings, edit a saved note or translate it. Choose how long to keep original audio or turn it off. Notes stay on your device.

Listen offline
Tap the speaker on the keyboard to listen to a draft without changing it. In MSpeech, type or paste Burmese and English text to hear it aloud. Preview four voices offline and download your favorite for offline reading.

Make the keyboard yours
Type the Burmese e vowel before or after the consonant. Hold keys for stacked consonants or English accents. Adjust vibration strength on supported iPhones. Change keyboard height and letter sizes, save reusable replies in Saved Text, search emoji in either language, turn on the number or emoji row or choose a color or photo theme. Typing, suggestions, emoji and draft translation work with Full Access off.

Try Burmese handwriting after downloading the model in MBoard. Open လက်ရေး in the keyboard menu, write with a finger or stylus and tap a suggestion. Hold the symbols key for a calculator-style number pad with Myanmar and English digits.

## What’s New in 0.8.0

- Add eight emoji above the toolbar. Hold a hand emoji to choose a skin tone.
- Open Saved Text beside Paste or use the chevron to return to your shortcuts.
- Type consecutive syllables more reliably in Shan, Mon, S’gaw Karen and both Pwo Karen layouts.
- With an access code, try optional online dictation and draft editing in MBoard Pro. Standard dictation still works offline.

## What’s New in 0.7.2

- Follow the two-step keyboard setup and try typing in the practice field. Find language options and Saved Text on the MBoard tab.
- Enable Ta’ang to type ႎ and ႏ. Type ေ before each consonant in Mon words such as ဆေရေ.
- Adjust vibration strength on supported iPhones.
- Paste up to 5,000 written units in keyboard Read Aloud or 10,000 in MSpeech Lite. Save readings of up to 10,000 units.

## What’s New in 0.7.1

- Hold a keyboard shortcut to customize your toolbar. Add, swap or remove buttons.
- Add Eastern or Western Pwo Karen. Try the new Mon layout, more Shan letters and English key holds for Rawang and Parauk Wa.
- Find common words sooner with updated offline suggestions in Burmese, Shan, Mon and S’gaw Karen.
- Scroll longer drafts in MSpeech Lite, listen across paragraphs and replay a reading at a different speed.
- Use Return directly from the handwriting pad.

## What’s New in 0.7.0

- Add Shan, Mon and S’gaw Karen keyboards with offline suggestions. Hold the globe to choose one, or swipe left and right on Space to move between layouts.
- Turn on Pa’O or Pali & Sanskrit in Keyboard Preferences. Hold English letters for more accents. Adjust the MBoard tap sound and its volume.
- Preview four Read Aloud voices offline. Download one for your own text, including Htet Myat if you used it in an earlier build.
- Write Burmese by hand, or hold the symbols key to open the new number pad.
- Listen to drafts and translations with installed Apple voices. Save Burmese and English readings with a Nara voice and share them as M4A files.
- On a wide iPad, compare drafts and translations side by side, browse Saved Text in two columns and read a note beside its history.
- Replay the original audio of a voice note and choose how long to keep recordings. Find note actions under … in MSpeech Lite.
- The English translation download is now 266 MB. Existing installations keep working.

## Previous draft · 0.5.1

Record a whole conversation as one Burmese note. Tap ∞ in MSpeech Lite to keep recording through pauses, while using another app or with your screen locked. Pause and resume, then search the transcript, edit a paragraph or listen to the note offline. Quick notes now continue past 20 seconds while you speak. Replay original audio from history or while editing. Choose how long to keep it, turn recording storage off or delete just the audio.

Dictate with MBoard and Translate with MBoard are now available directly in MBoard on iOS and iPadOS 18 or later. If you use the MSpeech actions, open Help & Info to update your saved shortcuts and check Back Tap.

Listen to drafts, copied messages and notes in Burmese and English. One voice is included and three more are available to download.

Save your favorite replies, paste a recent copy from the toolbar and edit voice notes in MSpeech Lite. Adjust keyboard height and letter sizes, and hold Burmese keys for more Burmese and Pali combinations.

## What’s New in 0.4.2

Copy a message, open the MBoard logo menu and tap Read in Burmese. Check the detected language or change it yourself. Your draft stays in place while you read.

Shift and Delete are wider. Key vibrations now default to Gentle. Choose Normal in Keyboard Preferences under Haptic Strength for the previous feel.

## App Review notes for 0.8.0

In Keyboard Preferences, enable **Emoji တန်း (Emoji Row)** below Number Row. Tap an emoji above the toolbar twice and hold a hand emoji to choose a skin tone. Copy a short sample in the practice field. Check that the bookmark remains available beside Paste and that the chevron restores the toolbar.

Pro is optional and off by default. On an eligible device, open MBoard → Pro, enter the separately supplied review code, allow microphone access and enable Full Access. Tap the badged mic in the practice field. Opening the panel leaves the mic idle. Paste sample text locally, choose Refine to process it online and confirm the preview. Hold the Pro microphone for Offline Dictation.

On the MBoard tab, open တိုင်းရင်းသားဘာသာစကားများ and enable တအာင်း (Ta’ang). On the Burmese keyboard, tap ႎ or hold it for သ. On devices with haptics, try the strength slider in Keyboard Preferences.

In the practice field, hold Translate Draft and choose Read in Burmese. Close the editor and check the new shortcut. Hold it and choose Reset to Default to restore the toolbar.

In MBoard → တိုင်းရင်းသားဘာသာစကားများ, enable Eastern or Western Pwo Karen for typing, or Shan, Mon or S’gaw Karen for typing with suggestions. In the practice field, hold the globe beside Space to choose the layout. With suggestions on, try မ in Shan, တ in Mon or တ in S’gaw Karen. Swipe left on Space for the next layout and right for the previous one.

For handwriting, download the optional Burmese model under လက်ရေး in the app. In the practice field open the MBoard logo menu → လက်ရေး, draw a letter and tap a result to insert it. Recognition works offline after setup.

To test Saved Audio without enabling the keyboard, open MSpeech → speaker, type “မင်္ဂလာပါ။ Hello.”, download Htet Myat from Choose a voice, return and tap Save Audio. Keep the app open and select Menu → Saved Audio to play or share the M4A. Saving from the keyboard requires Full Access. Apple voices are for playback only.

To test continuous notes, open MSpeech in the app, tap ∞ and grant microphone access. No keyboard setup, Full Access or account is needed. Speak in Burmese, switch apps and return. The audio background mode lets this explicitly started note continue through silence, app switches and screen lock. Pause excludes speech and stops the timer. Resume, speak again and tap the red Stop button. Check the save confirmation in history and tap the waveform to hear the original. Open Details to inspect the transcript. Recognition runs locally. The MSpeech menu’s Original Recordings setting controls how long new notes keep audio on this device. The default is until deletion. Delete the sample from its note menu.

To test quick dictation, tap the round microphone instead. A pause in speech, leaving MSpeech or locking the screen ends a quick note. Keyboard dictation and the shortcut below do not add to this history.

Both optional Shortcuts actions require Full Access and a visible MBoard keyboard. Dictate with MBoard uses the app’s microphone permission, Live Activity and background audio for continuous offline dictation. Pause to insert a phrase. Run the action again to stop or wait two idle minutes. Translate with MBoard opens the keyboard’s draft translation preview. Neither action requires standalone MSpeech.

Typing, draft translation and listening to a draft work without Full Access. Try the speaker in the practice field, or tap the speaker above or to the left of the MSpeech microphone before enabling the keyboard. Playback needs no microphone. Optional voices and the translation model download from GitHub in the app. Quick Paste, pasting into Read Aloud and managing Saved Text from the keyboard require Full Access. Keyboard dictation requires Full Access and microphone permission. Read in Burmese requires Full Access and reads copied text only on request. Download the optional 266 MB model in MBoard → Translation.

## 0.8.0 store gallery

Use the four numbered images in [iPhone](docs/images/iphone/) (1320 × 2868) and [13-inch iPad](docs/images/ipad/) (2064 × 2752). All are opaque portrait PNGs. Slots 01–03 use build 42. Slot 04 keeps the MSpeech Lite example from build 33.

1. Type in Burmese and English with Emoji Row enabled.
2. Hold the globe to show the regional keyboard menu.
3. Translate နေကောင်းလား into English inside the keyboard with the installed model.
4. Open a sample note and its saved translation in MSpeech Lite.

Use the [capture guide](CONTRIBUTING.md) for replacement UI images.

## Physical device checks

- Compare quick and ∞ notes over a minute. During ∞, scroll up while text arrives, return to live, pause, resume, lock, unlock and stop. Verify one note, the active duration, search, paragraph editing, translation and playback. Interrupt a second test after a checkpoint and reopen. Check for duplicate text and missing sections before deleting the sample.

- With Full Access off, listen to a bilingual draft and insert a saved reply. With access on, try a new copy during Paste, then paste again. Check that the draft survives playback, Stop and switching apps. After using translation and Saved Text, play a long passage, disconnect headphones, stop and start keyboard dictation.
- Preview, download, select and remove a voice. Check that the keyboard and MSpeech Lite use the same voice and offer setup after removal of the last voice. Edit a sample note, reopen it and verify that its previous translation is gone.
- Check microphone permission denial, interruptions, backgrounding, lock, rapid restart, repeated long phrases, memory use and typing in several host apps on physical devices. A speech fixture checks inference for one recording. Broader accuracy testing needs a held-out multi-speaker corpus.
- On iOS 18 or later, replace saved MSpeech actions with the MBoard actions, verify Double and Triple Back Tap, then test both actions without standalone MSpeech. Check consecutive phrases, Stop, lock and Live Activity dismissal. For Translate with MBoard, check that the target follows Translate Draft. Verify that a selection is refused without editing. Try a cursor inside a Burmese draft, Close, Copy, Add Below, Replace and Undo. Include a length-limited field, a missing Apple language and an installed language in airplane mode.
