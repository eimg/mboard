# MBoard on the App Store

| Field | Value |
| --- | --- |
| App Store name | MBoard - Burmese Keyboard |
| App Store Connect | https://appstoreconnect.apple.com/apps/6839504034/distribution |
| Bundle ID | com.eimg.mboard |
| Subtitle | Voice Typing & Translation |
| Last recorded public version | [0.9.0 (46)](https://apps.apple.com/mm/app/id6839504034), Ready for Sale in App Store Connect |
| Last recorded draft | [0.9.1 (47)](https://appstoreconnect.apple.com/apps/6839504034/distribution/ios/version/inflight), Prepare for Submission |
| Support | https://github.com/eimg/mboard/blob/main/SUPPORT.md |
| Privacy policy | https://github.com/eimg/mboard/blob/main/PRIVACY.md |
| App Privacy | [Published responses](https://appstoreconnect.apple.com/apps/6839504034/distribution/privacy), updated December 24, 2026. No tracking. |

Follow the [store copy guide](CONTRIBUTING.md#store-copy) when revising the listing or review notes.

## Draft · 0.9.1 (47)

The signed archive reports 0.9.1 (47) for MBoard, the keyboard and Live Activity. Its 22 privacy manifests match 0.9.0. All 270 Swift package tests passed with the four local voice packs. iPhone and iPad simulator checks covered note search, recording recovery, Saved Text and keyboard controls.

Apple processed build 47 as valid. It is attached to the draft, which has not been submitted. The listing, What’s New text, reviewer details and eight screenshot checksums match 0.9.0. The proposed 0.9.1 notes below are for consideration before submission.

Before submission, check that upgrading from build 46 preserves notes, selected transcripts, translations and recordings across all pages. Verify offline suggestions and microphone capture on devices.

## Released · 0.9.0 (46)

The signed archive reports 0.9.0 (46) for the app, keyboard and Live Activity. All 266 Swift package tests passed with the four local voice packs. Simulator checks covered English completions, emoji suggestions, Pro setup with simulated verification, WebKit dictation and recording across tab changes.

App Store Connect confirmed build 46 was released. All eight screenshot checksums and the 22 archived privacy manifests match 0.8.7. The maintainer completed device testing. At release, the [Pro service](server/README.md) was deployed and the reviewer invitation had capacity.

## Released · 0.8.6 (44)

The signed archive contains 0.8.6 (44) for the app, keyboard and Live Activity. Apple processed build 44 as valid and it is attached to the draft. All 257 Swift package tests passed with the four local voice packs. Simulator checks covered Quick Reply, Burmese text at larger sizes, BYOK setup, draft recovery, WebKit capture, offline recognition and interrupted recordings. On the iPhone simulator, the original BF16 model and the unpacked `translation-v1` release both matched all 12 [reference translations](UITests/reference.jsonl) and passed the separate memory recovery, retry and input-limit checks.

The maintainer completed device testing. The matching [Pro service](server/README.md) is deployed. The draft keeps the published description and replaces only screenshot 02 in each gallery. All eight checksums matched. The version has not been sent for review.

## Released · 0.8.5 (43)

The signed archive contains 0.8.5 (43) for the app, keyboard and Live Activity. App Store Connect reports Ready for Sale. On December 28, the four screenshot checksums for each device matched the archived 0.8.5 gallery. All 232 Swift package tests passed with the four local voice packs.

Across the simulator runs, 47 keyboard and app tests and 38 shortcut and audio tests passed. These covered WebKit capture, offline inference and recovery, Undo, toolbar upgrades, long draft cancellation and iPad controls. The full offline translation comparison was skipped because the reference corpus was unavailable.

## Submission · 0.8.0 (42)

The unsigned Release build reports 0.8.0 (42) for the app and both extensions. All 228 Swift package tests passed with the four local voice packs. Simulator checks covered WebKit capture callbacks, offline inference, Pro setup and draft handling, Quick Paste and Undo, Emoji Row, regional layouts, translation and recording recovery. The Pro tests use local replies.

For upgrade testing, check an update from build 36, including saved keyboard preferences, voice selection, notes and downloaded models. Emoji Row and Pro should both start off. Fresh TestFlight enrollment worked on a physical iPhone. Keep review access details in the private App Review notes. See the [privacy policy](PRIVACY.md#optional-mboard-pro).

### Published App Privacy responses · December 24, 2026

The [App Privacy assessment](https://developer.apple.com/app-store/app-privacy-details/) covers the app, keyboard, optional MBoard Pro service and third-party SDKs. The [product page](https://appstoreconnect.apple.com/apps/6839504034/distribution/privacy) was updated separately from the release submission.

| Data type | Linked to the user | Purposes |
| --- | --- | --- |
| Device ID, Product Interaction | Yes | App Functionality and Analytics |
| Audio Data | Yes | App Functionality |
| Other User Content | Yes | App Functionality and Analytics |
| Performance Data, Other Data Types | No | App Functionality and Analytics |
| Other Diagnostic Data | No | Analytics |

The answers combine the ML Kit manifest in archive 42 with Pro. The installation key identifies signed requests, including audio and drafts. Linked data includes installation usage and limits. Pro does not send that key or the invitation to inference providers. A shared invitation does not identify an account. MBoard uses no data for tracking.

MBoard processes Pro content in memory. Review retention and any training or human review under the selected BYOK provider’s terms before submission. The declarations include audio and user content because [OpenRouter screening](https://openrouter.ai/docs/guides/privacy/data-collection) can retain flagged material. OpenRouter also describes anonymous prompt categorization. Recheck logging, [route policies](https://openrouter.ai/docs/guides/features/zdr) and SDK manifests before any provider or SDK change. Keep the provider notices and user choice visible before activation. See [Guideline 5.1.2](https://developer.apple.com/app-store/review/guidelines/#data-use-and-sharing).

## Before submitting a build with handwriting

Recheck the archive’s combined privacy report against the published answers whenever the SDK changes. Complete the [physical-device checks](CONTRIBUTING.md#check-burmese-handwriting).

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

MBoard is a Myanmar keyboard shaped by the people who use it every day.

Type, speak or write by hand. Translate your message, listen to it or find the right emoji, all from the same keyboard. Voice typing works even offline.

MBoard Pro brings mixed Burmese and English voice typing, voice instructions and writing assistance directly to your keyboard. It’s free on supported devices and requires an internet connection. You may need an Invite Code. Standard voice typing remains available offline.

From switching languages with a swipe to making Burmese words easier to type, we pay attention to the little things. Many of these improvements come directly from your suggestions.

Built-in MSpeech Lite lets you take voice notes and turn speech into text. MBoard also supports Pali and several ethnic languages.

Download handwriting, translation and Read Aloud voices as needed for offline use.

## Proposed What’s New in 0.9.1

- Get earlier word suggestions in Burmese and English, including Burmese words you often type together.
- Search saved voice notes by text or date and filter by recording.
- Hold a Saved Text card to preview it or tap Edit to manage your saved replies.

## What’s New in 0.9.0

- Tap an emoji suggestion after typing in Burmese or English.
- Fix mistyped English words and missing spaces with a tap.
- Get clearer guidance when Pro registration or a model connection fails.

## What’s New in 0.8.6

- Choose from three Quick Reply suggestions in MBoard Pro, tailored to who you’re writing to.
- Ask Voice Instruction to write a caption, make a list or compose a poem.
- Use your own API key in MBoard Pro and choose your voice and writing models.
- Translate into Urdu with MBoard Pro.

## What’s New in 0.8.5

- Language Tools brings dictation, translation and read-aloud together in the keyboard.
- Ta’ang and Pa’O now have dedicated keyboards.
- Adjustable keyboard height, width and position make one-handed typing easier.
- MBoard Pro adds proofreading and more ways to change the tone and length of a draft.

## What’s New in 0.8.0

- Add eight emoji above the toolbar. Hold a hand emoji to choose a skin tone.
- Open Saved Text beside Paste or use the chevron to return to your shortcuts.
- Type consecutive syllables more reliably in Shan, Mon, S’gaw Karen and both Pwo Karen layouts.
- Try optional online dictation and draft editing in MBoard Pro. Standard dictation still works offline.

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

## App Review notes for 0.9.1

Include a working fallback code in the private App Review field.

> Enable MBoard with Full Access and connect to the internet. In MBoard → Pro, tap Enable Pro, enter the code above if prompted and allow microphone access for dictation. No personal API key is needed.
>
> Type “Are you free tomorrow?” in the practice field. Open Language Tools → More → Suggest Replies. Choose a reply to preview it, then tap the checkmark to replace the draft. Nothing is sent to the recipient.
>
> Free Pro uses OpenRouter. Background audio supports user-started continuous notes and shortcut dictation with Live Activity.

## 0.9.1 store gallery

Use four opaque portrait PNGs each for [iPhone](docs/images/iphone/) (1320 × 2868) and [13-inch iPad](docs/images/ipad/) (2064 × 2752). Reuse the second image from build 45 in each set. It shows EN beside the English result. Choosing a different target translates the original again. Keep the typing, MSpeech Lite and keyboard picker images from the published gallery.

The release folder numbers images in upload order. The source filenames stay stable for existing links.

| Upload order | Source image | Feature |
| --- | --- | --- |
| 01 | `01-burmese-light.png` | Burmese and English typing with Emoji Row |
| 02 | `03-translation.png` | Offline translation of နေကောင်းလား into English in Language Tools |
| 03 | `04-voice-notes.png` | MSpeech Lite note with its saved translation |
| 04 | `02-languages.png` | Keyboard picker with Ta’ang and Pa’O |

Use the [capture guide](CONTRIBUTING.md) for replacement UI images.

## Physical device checks

- Compare quick and ∞ notes over a minute. During ∞, scroll up while text arrives, return to live, pause, resume, lock, unlock and stop. Verify one note, the active duration, search, paragraph editing, translation and playback. Interrupt a second test after a checkpoint and reopen. Check for duplicate text and missing sections before deleting the sample.

- With Full Access off, listen to a bilingual draft and insert a saved reply. With access on, try a new copy during Paste, then paste again. Check that the draft survives playback, Stop and switching apps. After using translation and Saved Text, play a long passage, disconnect headphones, stop and start keyboard dictation.
- Preview, download, select and remove a voice. Check that the keyboard and MSpeech Lite use the same voice and offer setup after removal of the last voice. Edit a sample note, reopen it and verify that its previous translation is gone.
- Check microphone permission denial, interruptions, backgrounding, lock, rapid restart, repeated long phrases, memory use and typing in several host apps on physical devices. A speech fixture checks inference for one recording. Broader accuracy testing needs a held-out multi-speaker corpus.
- On iOS 18 or later, replace saved MSpeech actions with the MBoard actions, verify Double and Triple Back Tap, then test both actions without standalone MSpeech. Check consecutive phrases, Stop, lock and Live Activity dismissal. For Translate with MBoard, check that the target follows Translate Draft. Verify that a selection is refused without editing. Try a cursor inside a Burmese draft, Close, Copy, Add Below, Replace and Undo. Include a length-limited field, a missing Apple language and an installed language in airplane mode.
