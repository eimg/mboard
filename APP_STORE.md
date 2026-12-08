# MBoard App Store preparation

| Field | Value |
| --- | --- |
| App Store name | MBoard - Burmese Keyboard |
| App Store Connect | https://appstoreconnect.apple.com/apps/6839504034/distribution |
| Bundle ID | com.eimg.mboard |
| Live release | 0.2.2 (22), verified December 8, 2026 |
| Prepared release | 0.3.0 (23), including the keyboard extension |
| Support | https://github.com/eimg/mboard/blob/main/SUPPORT.md |
| Privacy policy | https://github.com/eimg/mboard/blob/main/PRIVACY.md |
| Privacy answers | Data Not Collected; no tracking |

## Description

MBoard is an offline Burmese and English keyboard for iPhone and iPad. Switch languages with one tap or a swipe on Space, type Burmese vowels in either order, and complete words as you type.

Hold keys for Burmese stacked consonants or English accents. Search emoji in either language, turn on the optional number row, and choose a color or photo theme.

You can also dictate short Burmese phrases directly in the keyboard. Enable voice typing in the MBoard app, grant MBoard Microphone permission, and allow Full Access for the keyboard. Tap the microphone, speak and pause. The bundled model recognizes your speech on the device, without a download or an MSpeech installation. Tap Undo after insertion to remove the latest phrase while the cursor is unchanged.

Typing, suggestions and emoji work offline with Full Access off. Optional voice typing, keypress haptics on supported iPhones, and tap sounds require Full Access. The keyboard sends no recordings or typed text to the developer. Continuous dictation with the separate MSpeech app remains available through its Dictate with MBoard shortcut.

## What’s New in 0.3.0

Dictate Burmese directly in MBoard with the bundled offline speech model. Enable voice typing in the app, grant Microphone permission and Full Access, then tap the keyboard microphone. After a phrase inserts, tap Undo to remove it. Swipe left or right on Space to switch Burmese and English; holding Space still moves the cursor. Setup instructions and recording notices are clearer, and MBoard coordinates microphone use with MSpeech.

## App Review notes

MBoard provides offline Burmese/English typing, suggestions, and emoji without Full Access. Enable it in Settings → General → Keyboard → Keyboards → Add New Keyboard, then switch to MBoard with the globe key. There are no accounts, purchases, ads, or analytics.

Direct voice typing is new in 0.3.0 and starts disabled. To test:
1. Open the MBoard app, enable “ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်”, and grant Microphone permission.
2. Enable Allow Full Access for MBoard in iOS Keyboard settings.
3. Focus a text field with MBoard visible, tap the microphone key, and say “မင်္ဂလာပါ” (mingalaba, “hello”). Pause to finish or tap the waveform (15-second max).

Audio capture and speech recognition run locally using the bundled quantized Freococo model; no server or download is used, and no audio is saved or uploaded. The keyboard displays a waveform while recording and stops capture when dismissed. Text inserts automatically if the cursor is unchanged, or via the pending-text banner if moved; tap Undo to remove the latest insertion. Licenses are under Support and Credits.

Optional continuous dictation via the separate MSpeech app’s “Dictate with MBoard” shortcut (iOS 18+, Live Activities enabled) remains supported; direct MBoard dictation works without MSpeech.

## Screenshots

The existing App Store assets were checked on December 8, 2026. They show the old practice/setup screen and toolbar, and the iPad typing image visibly says Version 0.1.3. Both sets have been refreshed for the 0.3.0 draft. New assets keep the same subjects: Burmese typing in light and dark appearances, then emoji, using invented sample text.

Capture with `TEST_RUNNER_MBOARD_STORE_APPEARANCE=light` or `dark` and `MBoardUITests/TypingTests/testCaptureAppStoreScreenshots`. Use a simulator with MBoard already enabled, set the matching system appearance, and override its status bar to 9:41 and a full battery. Export the named PNG attachments with `xcresulttool export attachments`. Prepared assets: [iPhone](docs/images/iphone/) (1206 × 2622) and [13-inch iPad](docs/images/ipad/) (2064 × 2752).

## Review considerations

Apple’s [archived custom keyboard guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html) describes microphone capture as unavailable to custom keyboards. MBoard’s WebKit path works through WebKit’s separate process, using public APIs, but that technical behavior does not establish App Review acceptance. [Guidelines 2.5.1 and 4.4](https://developer.apple.com/app-store/review/guidelines/) require intended API usage and extension-guide compliance. Direct capture is preserved as required by this project; the user-facing feature and privacy behavior are documented in the review notes, while the internal `WKWebView` / `getUserMedia` capture mechanism is intentionally kept out of the notes and reserved for Resolution Center if Apple asks. Treat acceptance of this new path as an unresolved review risk, not as something established by successful package validation.

Real-device audio in several host apps, denied permissions, interruptions, lock/background, rapid restart and maximum-length repeated phrases remain manual release checks. A held-out multi-speaker Burmese corpus was not supplied; the bundled-model smoke tests establish loading/inference, not broad recognition quality.

## Release validation

- 158 Swift core tests passed, including composition, caret safety, dictation results, Undo and microphone reservations.
- 24 native simulator tests passed, covering capture lifecycle, malformed audio, short and maximum-length model loading/unloading, and keyboard rendering.
- Signed Release archive and App Store distribution IPA built with Xcode 27.2 / iOS 27.2 SDK using the existing API signing credentials. The archive signature verifies successfully. The app and extension are 0.3.0 (23), and the device build is installed on the maintainer’s iPhone.
- The containing app privacy manifest now declares the UserDefaults API used by compiled preference-migration helpers. Shared app/keyboard settings use local files; no additional shared UserDefaults reason is needed.

- Apple `altool --validate-app` accepted the distribution IPA with no errors. The 0.3.0 App Store Connect draft has the updated description, What’s New and reviewer notes staged; it has not been submitted.
- Setup/credits UI passed on iPhone and iPad at accessibility text sizes; Space swipe language switching passed on iPhone. The visible-keyboard dictation Undo and microphone reservation/recovery tests passed on the stable iPhone simulator.

- Build 0.3.0 (23) was uploaded, processed as VALID and selected in the unsubmitted draft. Signed local artifacts are in `releases/MBoard-0.3.0-23.xcarchive` and `releases/MBoard-0.3.0-23.ipa` (ignored by Git).
