# Android Data safety worksheet

The current answers cover org.eimg.mboard 0.8.0 (27). The earlier 0.4.2 (11) declaration is recorded separately below. The iOS policy applies only to iPhone and iPad. Recheck the answers whenever SDKs, data handling or the publisher’s arrangements change.

## Release review

For 0.9.1 (32), confirm that note searches stay local in history and Details, including after rotation. Inspect the empty Pro time check for identifiers or content. Verify that a clock mismatch never triggers a second upload of a draft or recording.

For this build, verify default-on local learning and upgrades with an explicit opt-out. Check that English, Burmese and mixed-language associations stay on device and that Forget and Clear remove them. Publish the updated [privacy text](web/privacy.html) with the change.

Verify that phrase matching for emoji runs offline and disabling recent emoji stops new entries. Check that the BYOK reasoning preference stays with the protected profile. Review the service totals and retention periods against the privacy policy. Check that the statistics database contains no identifiers, request text or audio.

Check that saved emails and hostnames stay local and out of ordinary prose suggestions. Test private fields, disabling remembering and clearing saved entries. Verify the new automatic registration and BYOK paths, the 60-second audio limit and the 10,000-code-point draft limit. Check that Paste & Suggest requires an explicit tap before the clipboard text goes online.

Review the selected relationship and preview sent by Suggest Replies, relationship changes and Regenerate. Check that only the matching optional writing preference accompanies each online Suggest Replies, Refine or Translate request. Check BYOK key transmission for testing, saved model refresh, quota checks and inference. Review billing, retention and sharing with each supported provider against the [privacy policy](web/privacy.html). Keep keys and invitations out of public examples.

For 0.8.5 (28), check the direct toolbar shortcuts against the [Pro disclosure](web/privacy.html). In Pro Mode, Translate sends the verified draft, Voice Instruction starts recording, and Refine waits for a style selection. Opening Language Tools alone keeps the draft local.

0.8.0 (27) includes MBoard Pro with automatic hardware-backed enrollment on supported Android devices. The current declaration includes Pro. The historical answers below predate it.

In 0.7.2 (22), word learning remains off by default. Enabled regional layouts rank accepted words separately within the same on-device limit. Verify that Clear learned words includes every layout. Check all four optional voice downloads, including Htet Myat, and confirm that previews work without a network connection.

The development build adds ML Kit Digital Ink Recognition 19.0.0. Recheck [Google’s disclosures](https://developers.google.com/ml-kit/android-data-disclosure) for SDK diagnostics, usage analytics and the configured language before publishing. Verify that only an explicit request downloads the Burmese model. The app and keyboard use the same local model. Strokes and recognition results are processed on the device. The keyboard supplies no editor context to the recognizer.

Read Aloud and offline translation run locally. Save Audio stores the chosen reading and its generated M4A privately on the device. A user can explicitly share the text or audio through the Android chooser. Optional voice and translation downloads use GitHub and its delivery service. Requests include the file name, IP address and any resume position. Check the downloads separately from offline playback. Reassess the disclosures below before submission.

Saved Text persists only entries the user saves. Clipboard history is on by default. Users can turn it off in Keyboard Preferences. While enabled, it can read newly copied text even when the keyboard is hidden. Formatted copies contribute only their text. From 0.7.1, this includes captions paired with a link or image. Standalone HTTP and HTTPS links are also kept as text. The keyboard never opens these links or attachments. It keeps up to ten copies in memory for up to an hour and clears them on disable or service shutdown. Verify the notice, exclusions and deletion controls with synthetic data.

For system voice playback, Android’s configured speech engine receives the passage after the user taps Play. MBoard filters out network-required and uninstalled voices. Verify engine data handling separately from Nara before submission.

### Data safety answers saved in Publishing overview · December 24, 2026

The [Play Console answers](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en) cover the submitted build. All six types are marked collected and shared, optional and non-ephemeral. Transfers are encrypted in transit. No account creation or external login is supported. The optional deletion badge remains unclaimed.

| Type | Purposes for collection and sharing |
| --- | --- |
| Voice or sound recordings | App functionality, fraud prevention, security and compliance |
| Other user-generated content | App functionality, analytics, fraud prevention, security and compliance |
| Device or other IDs, App interactions | App functionality, analytics, fraud prevention, security and compliance |
| Approximate location, Diagnostics | Analytics, fraud prevention, security and compliance |

**Scope.** Only requested online features send Pro recordings, pasted drafts, transcripts or spoken instructions. The app handles free-form text without accessing a messaging account. The installation key and usage counters support access control, rate limits and suspension. Neither the invitation nor the device key goes to AI providers. The existing device and interaction categories also cover SDKs and downloads.

**BYOK.** Review the credential and service-provider disclosures before distributing BYOK. The app stores a user-supplied inference key encrypted outside backups. For OpenRouter, Hugging Face, OpenAI and Google Gemini, the app sends it through MBoard over HTTPS for validation, usage checks and requested processing. MBoard does not retain the key on its server. OpenAI Compatible sends the key and requested content directly to the user’s HTTPS endpoint. Include model verification with sample text or a recorded phrase in the review. Check disclosures for provider retention and training before submission. Key usage and limit snapshots stay in screen memory.

**Providers.** The answers include onward processing through OpenRouter, ElevenLabs, DigitalOcean and Fireworks AI. They account for [safety screening, possible retention of flagged material and anonymous prompt categorization](https://openrouter.ai/docs/guides/privacy/data-collection) without relying on an exception for ephemeral processing or service providers. MBoard keeps content in memory. The backend requests zero retention and excludes endpoints with safety retention for free Pro and legacy BYOK only. Verify the [published policy](web/privacy.html) and these answers again if provider settings change.

**Review access.** Verify automatic and restricted enrollment on a fresh Play install. Keep the reusable invitation in private reviewer instructions only. Retest activation and inspect the [User Data policy](https://support.google.com/googleplay/android-developer/answer/10144311?hl=en) whenever the consent flow changes.

### Voice notes and recovery

The version 15 bundle adds `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_MICROPHONE` alongside `RECORD_AUDIO`. The private microphone service is limited to explicit ∞ recording in MSpeech Lite. Keyboard dictation and quick notes do not use it. Check the [foreground service declaration](#foreground-service-declaration) separately from Data safety.

Continuous and longer notes may temporarily store queued PCM in the private, backup-excluded notes database. Recognition replaces each processed block with text. Committing the note removes the queue. An interrupted recording can retain unprocessed blocks until recovery or explicit discard. Recovery never restarts the microphone. Completed notes include text, date, duration, continuous mode and optional original audio with paragraph timing. By default, MSpeech Lite keeps the original audio of new quick and continuous notes in private storage on this device, outside backups. This includes silence and background sounds while recording. Paused time is excluded. In the MSpeech menu, open Original Recordings to choose Off, 7 days, 30 days or Until I delete them for future notes. Existing recordings keep their original expiry dates. Lite removes expired audio when active or next opened. Delete one recording from the note menu or all recordings from Original Recordings to keep the text and translations. Deleting a note also deletes its recording. Test deletion of both a note and an unfinished recording. Keep the distinction between local processing and sending data off the device in the [Play Data safety review](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en).

### Foreground service declaration

Draft for **Play Console → App content → Foreground service permissions**, based on [Google Play’s declaration instructions](https://support.google.com/googleplay/android-developer/answer/13392821?hl=en).

- **Microphone · Background Audio Access** — A user starts a continuous Burmese voice note by tapping ∞ in MSpeech Lite. The microphone stays available through silence, screen lock and app switches. Offline recognition produces one editable note. The user can pause, resume or stop in the app. The ongoing notification offers Stop when visible.
- **Impact of a delayed start** — The opening words of a live conversation would be missing. Speech that occurred before capture started cannot be reconstructed.
- **Impact of interruption** — The note would have gaps and the most recent unprocessed speech could be lost. Reopening MSpeech can recover checkpointed sections. Only the user can start a new recording.
- **Video pending** — Film a test phone using invented speech. Show the idle screen, tap ∞, grant microphone access, speak, switch apps and return. Show the advancing timer, Pause, Resume, Stop and one saved transcript. Use an external camera for the private note screen. Supply a reviewer-accessible video link in Play Console before submission.

## Submitted Play answers · 0.4.2 (11)

MBoard uses encrypted connections for optional model downloads and translation SDK data. There are no accounts or external sign-ins. The optional data deletion badge was left unclaimed. Local deletion instructions, support contact and provider links appear in the [Android privacy policy](https://eimg.github.io/mboard/android/privacy.html).

| Type | Purposes for both collection and sharing | Basis |
| --- | --- | --- |
| Approximate location | Analytics and security | Download providers receive IP addresses that can indicate approximate location. This is a precautionary disclosure. MBoard requests no location permission. |
| App interactions | App functionality, analytics and security | Model requests, feature events and selected or detected languages. |
| Diagnostics | Analytics and security | ML Kit operation timing, configuration, input and output sizes and error codes. |
| Device or other IDs | App functionality, analytics and security | Installation identifiers used in model services and diagnostics. |

All four types are marked collected and shared, optional and not ephemeral. Typing, suggestions, dictation and recording voice notes work without translation. The release manifest removes the ML Kit automatic initializer. The translation code initializes the SDK for requested language operations. Provider retention can extend beyond a single request.

Google and GitHub describe their own service improvement and security uses. We counted transfers to these operators as sharing instead of assuming a service-provider exemption. ML Kit’s statement about onward transfers by Google addresses a different question. Session location is inferred from published provider practices. No server-side logs were inspected.

Typed text, clipboard contents, audio, notes and theme photos are processed locally. Inserting into a host editor and intentionally sharing with another app are user actions. There is no advertising or advertising ID use.

## Signed bundle checks · version 11

The signed AAB identifies org.eimg.mboard 0.4.2 (11), min SDK 26, target SDK 36. The manifest disables backup and lists RECORD_AUDIO, ACCESS_NETWORK_STATE, INTERNET and the app’s own dynamic receiver permission. There is no AD_ID permission.

The release dependency reports for codes 10 and 11 match. The AAB and dependency report agree on ML Kit Translate 17.0.3, Language ID 17.0.6, Data Transport runtime 2.2.6 and CCT 2.3.3. Firebase Components and Encoders are present. The Gradle report has no separate Firebase Analytics, Installations or Remote Config artifacts. [Google’s Translate disclosure](https://developers.google.com/ml-kit/android-data-disclosure) still covers remote configuration diagnostics and per-installation identifiers. Keep these in the assessment until verified against actual network behavior.

## Release checks

- After any dependency change, recheck the signed manifest and runtime dependency report. Check current GitHub and Google terms for use, retention, deletion and derived data. Record the final purpose, sharing and optionality selections.
- Test in a fresh profile with synthetic text. Observe destinations and timing separately for first open, typing, voice, English pack download, Paste in Language Tools and an additional language. Verify consent and microphone explanations in both entry points. Review whether separate disclosure and consent are needed for any unexpected collection before release.
- Publish the [updated policy source](web/privacy.html) to the Android site on the gh-pages branch. Compare the [public policy](https://eimg.github.io/mboard/android/privacy.html) and [support page](https://eimg.github.io/mboard/android/) over signed-out HTTPS with this release and the in-app privacy text in Help.kt.

## Sources

- [Google Play Data safety definitions and exceptions](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en) and [User Data policy](https://support.google.com/googleplay/android-developer/answer/10144311?hl=en)
- [ML Kit data disclosures](https://developers.google.com/ml-kit/android-data-disclosure), [ML Kit terms and privacy](https://developers.google.com/ml-kit/terms) and [Firebase Android data disclosures](https://firebase.google.com/docs/android/play-data-disclosure)
- [GitHub privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) and [Google privacy policy](https://policies.google.com/privacy)
- Local sources include AndroidManifest.xml, res/xml/backup.xml, ModelTransfer.kt, ModelPack.kt, Offline.kt, Languages.kt, WordStore.kt, Notebook.kt and Help.kt.
