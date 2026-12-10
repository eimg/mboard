# MBoard App Store preparation

| Field | Value |
| --- | --- |
| App Store name | MBoard - Burmese Keyboard |
| App Store Connect | https://appstoreconnect.apple.com/apps/6839504034/distribution |
| Bundle ID | com.eimg.mboard |
| Previous release | 0.3.0 (23) |
| Release candidate | 0.4.0 (25), app and keyboard extension |
| Support | https://github.com/eimg/mboard/blob/main/SUPPORT.md |
| Privacy policy | https://github.com/eimg/mboard/blob/main/PRIVACY.md |
| Privacy answers | Data Not Collected, no tracking |

## Preparing a build with toolbar translation

The store copy and validation record below describe the earlier shortcut-only build 25. Local branch builds can show the same version and build number. Before submission, increment the app and keyboard build numbers together, archive the updated code and verify the selected build includes **Translate** beside the microphone. Update the screenshots, description, release notes and review steps for that build.

For review, open **MBoard → Translation** and download the shared English model if needed. Select Burmese text in the practice field and tap **Translate**. Check Cancel, Replace and Undo. This path works without standalone MSpeech or Full Access. On iOS 18 or later, switch to Japanese, confirm any missing Apple pack, then translate another draft with Japanese remembered. The iOS 26 requirement for additional languages applies to the separate MSpeech shortcut.

### Toolbar memory check · December 10, 2026

An instrumented Release keyboard on one iPhone 15 Plus running iOS 27.3 completed 18 practice drafts and three English/Japanese switches in one process. The peak physical footprint was 37.8 MiB. A separate run that included inputs at the 240-character and 128-token limits peaked at 40.7 MiB. Those longer fixtures were supplied directly to the translation engine because the host exposed shorter selections.

With temporary test allocations reducing available memory to about 19 MiB, the keyboard declined two requests. After the allocations were released, switching to English and tapping Try Again in Japanese both recovered without restarting the keyboard. The 58.4 MiB process peak in that run includes the test allocations. These are observations on one device. Keep the physical checks below for other hosts and devices.

## Description

MBoard is an offline Burmese and English keyboard for iPhone and iPad. Switch languages with one tap or a swipe on Space, type Burmese vowels in either order, and complete words as you type.

Hold keys for Burmese stacked consonants or English accents. Search emoji in either language, turn on the optional number row, and choose a color or photo theme. The idle toolbar lets you change themes or hide the keyboard with one tap.

Record short Burmese voice notes on the MSpeech tab. MSpeech Lite saves transcripts on your device so you can copy, share or delete them. You can use it with microphone permission even before adding the keyboard.

For dictation directly in a text field, enable voice typing in MBoard, grant microphone permission and allow Full Access for the keyboard. Tap the microphone, speak and pause. Tap Undo to remove the latest phrase while the cursor is unchanged.

Typing, suggestions and emoji work offline without Full Access. Keyboard dictation, keypress haptics on supported iPhones and tap sounds require Full Access. Both voice features use the same bundled model and work without a download. Continuous dictation is available through the separate MSpeech app’s Dictate with MBoard shortcut.

Translate a selected Burmese passage or a short draft with standalone MSpeech 0.4.0 and Allow Full Access. The optional shortcut uses a downloaded English model on iOS 18 or later. Other targets require iOS 26 or later and installed Apple languages. Review the result before replacing text.

## What’s New in 0.4.0

- Review offline translations in the keyboard with the Translate with MBoard shortcut from MSpeech 0.4.0. Choose the default language in MSpeech.
- Record Burmese voice notes offline with MSpeech Lite. Browse your transcripts by date, copy or share text, and delete saved notes.
- Change themes or hide the keyboard right from the idle toolbar. The logo adapts to the toolbar color.
- Find preferences under the MBoard gear and Help & Info on either tab.
- Undo the latest phrase between Back Tap dictations or after stopping during silence.

## App Review notes

No account, purchase or sign-in is required. MBoard has no advertising or analytics.

1. Open MSpeech in MBoard. Tap the microphone, allow microphone access and say “မင်္ဂလာပါ” (mingalaba, “hello”). Pause or tap again to finish. Notes are limited to 20 seconds. The app saves text and date locally. Use the note menu to share or delete it. This feature works without installing the keyboard or enabling Full Access.
2. Add MBoard in Settings → General → Keyboard → Keyboards → Add New Keyboard. Focus the practice field on the MBoard tab and select MBoard with the globe key. Typing, suggestions, emoji, Themes and Hide Keyboard work with Full Access off.
3. To try optional keyboard dictation, enable “ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်” on the MBoard tab, allow microphone access and enable Allow Full Access for MBoard in Keyboard settings. Tap the keyboard microphone, speak and pause or tap the waveform to finish. Each phrase lasts at most 15 seconds. The keyboard uses a local WebKit view for microphone capture and stops recording when dismissed.
4. With an unchanged cursor, the phrase inserts automatically. Tap Undo to remove it. If the cursor moved, use the pending insertion button. Keyboard dictation stays out of voice note history.
5. To test optional translation, use standalone MSpeech 0.4.0 on iOS 18 or later. Download the English model in Menu → View Models. Enable Full Access for MBoard and assign MSpeech → Translate with MBoard to Back Tap on iPhone. With MBoard visible, select “မင်္ဂလာပါ” or leave the cursor inside that draft. Trigger the shortcut, review the preview, tap အစားထိုးပါ, then Undo. No microphone permission is needed for translation. Earlier companion versions do not offer this shortcut.

The bundled quantized Freococo model recognizes speech on device. Audio is discarded after recognition. MBoard uploads neither audio nor transcripts. Licenses are under Help & Info → Credits and Licenses. Continuous Back Tap dictation requires the standalone MSpeech app, its Dictate with MBoard shortcut, Live Activities and iOS 18 or later.

## 0.4.0 checkpoint validation

On December 10, 2026, 173 core tests passed, including length-limited selection recovery, interrupted handoff cleanup, Unicode input limits and Undo. The iPhone simulator exercised WebKit capture with a local speech fixture, shortcut reservations, whole-field translation at different cursor positions and suppression of suggestions during review. The iPad simulator verified the setup instructions at accessibility text sizes. The signed Debug app and keyboard both report 0.4.0 (24). The keyboard contains the speech recognizer. Translation weights stay in standalone MSpeech’s optional download.

On December 9, 2026, 161 Swift tests and 26 iPhone simulator tests passed. Coverage included the idle toolbar, theme contrast, shortcut reservations, Undo, voice note history and offline recognition. The direct dictation recovery test opened WebKit microphone capture and used a local speech fixture for final recognition. The [README screenshots](docs/images/0.4.0/) show the simulator with sample content.

An unsigned iOS Release build verified 0.4.0 (24) in both bundles, both privacy manifests and one copy of the model, vocabulary and speech licenses in the embedded keyboard.

## App Store Connect · December 10, 2026

Apple validated and processed 0.4.0 (25). Both the app and keyboard have the matching build number. The distribution signature, App Groups, privacy manifests and embedded speech resources were checked. The signed IPA and archive are stored locally under `releases/MBoard-0.4.0-25.*`.

Build 25 replaces build 24 with a transparent recorder inset. Simulator tests checked live drafts, large text and scrolling the last note above the microphone. The draft reached Ready for Review with build 25, updated description, release notes and reviewer instructions. Release after approval remains enabled. Final submission is up to the maintainer.

Five [iPhone](docs/images/iphone/) and five [13-inch iPad](docs/images/ipad/) screenshots show light and dark typing, emoji, MSpeech Lite and the translation preview. The [capture tests](CONTRIBUTING.md#prepare-a-store-update) use invented text and a sample companion reply. The original PNG sizes are 1206 × 2622 and 2064 × 2752.

## Physical device checks

- Check microphone permission denial, interruptions, backgrounding, lock, rapid restart, repeated long phrases, memory use and typing in several host apps on physical devices. A speech fixture checks inference for one recording. Broader accuracy testing needs a held-out multi-speaker corpus.
- Check Translate with MBoard on a physical iPhone with both 0.4.0 apps. Try selected text, a cursor inside a Burmese draft, Cancel, Replace and Undo. Include a length-limited field, a missing Apple language and an installed language in airplane mode.

## Previous build

The 0.3.0 (23) archive and IPA used Xcode 27.2 and the iOS 27.2 SDK. The distribution IPA passed validation and the build was approved by App Review. Local artifacts under `releases/` are excluded from Git.
