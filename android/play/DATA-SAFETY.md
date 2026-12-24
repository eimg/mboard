# Android Data safety worksheet

These answers were submitted to Google Play for org.eimg.mboard 0.4.2 (11). The iOS policy applies only to iPhone and iPad. Recheck the answers whenever SDKs, data handling or the publisher’s arrangements change.

## Candidate review

0.8.0 (27) includes MBoard Pro with automatic hardware-backed enrollment on supported Android devices. Before any public rollout, review the optional transfer of audio, drafts, invitation codes and device public keys, third-party processing through OpenRouter, retention of registration and usage metadata, and the corresponding Play disclosures. The historical answers below predate Pro.

In 0.7.2 (22), word learning remains off by default. Enabled regional layouts rank accepted words separately within the same on-device limit. Verify that Clear learned words includes every layout. Check all four optional voice downloads, including Htet Myat, and confirm that previews work without a network connection.

The development build adds ML Kit Digital Ink Recognition 19.0.0. Recheck [Google’s disclosures](https://developers.google.com/ml-kit/android-data-disclosure) for SDK diagnostics, usage analytics and the configured language before publishing. Verify that only an explicit request downloads the Burmese model. The app and keyboard use the same local model. Strokes and recognition results are processed on the device. The keyboard supplies no editor context to the recognizer.

Read Aloud and translation run locally. Save Audio stores the chosen reading and its generated M4A privately on the device. A user can explicitly share the text or audio through the Android chooser. Optional voice and translation downloads use GitHub and its delivery service. Requests include the file name, IP address and any resume position. Check the downloads separately from offline playback. Reassess the disclosures below before submission.

Saved Text persists only entries the user saves. Clipboard history is on by default. Users can turn it off in Keyboard Preferences. While enabled, it can read newly copied text even when the keyboard is hidden. Formatted copies contribute only their text. From 0.7.1, this includes captions paired with a link or image. Standalone HTTP and HTTPS links are also kept as text. The keyboard never opens these links or attachments. It keeps up to ten copies in memory for up to an hour and clears them on disable or service shutdown. Verify the notice, exclusions and deletion controls with synthetic data.

For system voice playback, Android’s configured speech engine receives the passage after the user taps Play. MBoard filters out network-required and uninstalled voices. Verify engine data handling separately from Nara before submission.

### Proposed Play answers for Pro

These are additions to the whole-app assessment, pending verification. Pro is optional. It uses HTTPS and has no user account. Treat the following as collected for app functionality in the [Data safety form](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en). Include off-device transfers even when processing is ephemeral.

| Play data type | Pro use | Retention assessment |
| --- | --- | --- |
| Voice or sound recordings | Dictation, continuous clips and spoken instructions sent for transcription | MBoard processes them in memory. Verify downstream retention before selecting ephemeral. |
| Other user-generated content | Transcripts, drafts, pasted or imported text submitted for editing and Refine instructions | Check the full writing route before selecting ephemeral. Assess Messages separately if the release explicitly handles messages. |
| Device or other IDs | Installation public key, its identifier and associated invitation code hash | Persistent registration. Include fraud prevention, security and compliance. A shared code is not an account login. |
| App interactions | Per-device activation and request counts, plus service usage metadata | Not ephemeral. Include fraud prevention, security and compliance for rate limiting. Check provider analytics separately. |

**Sharing.** Review server-to-server transfers through OpenRouter to ElevenLabs and the writing hosts, DigitalOcean and Fireworks AI. Document the basis for any service-provider or user-directed transfer exception. Otherwise disclose sharing for the affected types. The backend sends content to these services without the device key or invitation code. Check how the host uses IP addresses and how the temporary IP-derived activation counters affect existing disclosures.

**Retention.** Check the live account’s logging and data-use settings, [OpenRouter screening and usage metadata](https://openrouter.ai/docs/guides/privacy/data-collection) and [provider caching](https://openrouter.ai/docs/guides/features/zdr). Only mark ephemeral if the entire path keeps the data in memory solely for the specific real-time request. A ZDR route alone does not establish this. Local disable and uninstall leave the registration on the server. Verify how support handles removal requests before claiming a deletion option.

**Before submission.** Check the [User Data policy](https://support.google.com/googleplay/android-developer/answer/10144311?hl=en) against the activation screen. Explain third-party AI processing and obtain affirmative consent before transfer. Verify that declining leaves offline features usable. Test [Play review access](https://support.google.com/googleplay/android-developer/answer/15748846) from a fresh installation without developer intervention. Verify fresh enrollment on a locked physical device using a Play-signed testing track build. Check the official direct APK independently. The server checks the temporary key certificate chain against Google trust anchors and revocation data. Confirm the certificate proof is discarded after enrollment and the persistent key registration remains covered under Device or other IDs. Supply working, reusable instructions privately in English in Play Console.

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
- Test in a fresh profile with synthetic text. Observe destinations and timing separately for first open, typing, voice, English pack download, Read in Burmese and an additional language. Verify consent and microphone explanations in both entry points. Review whether separate disclosure and consent are needed for any unexpected collection before release.
- Publish the [updated policy source](web/privacy.html) to the Android site on the gh-pages branch. Compare the [public policy](https://eimg.github.io/mboard/android/privacy.html) and [support page](https://eimg.github.io/mboard/android/) over signed-out HTTPS with this release and the in-app privacy text in Help.kt.

## Sources

- [Google Play Data safety definitions and exceptions](https://support.google.com/googleplay/android-developer/answer/10787469?hl=en) and [User Data policy](https://support.google.com/googleplay/android-developer/answer/10144311?hl=en)
- [ML Kit data disclosures](https://developers.google.com/ml-kit/android-data-disclosure), [ML Kit terms and privacy](https://developers.google.com/ml-kit/terms) and [Firebase Android data disclosures](https://firebase.google.com/docs/android/play-data-disclosure)
- [GitHub privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) and [Google privacy policy](https://policies.google.com/privacy)
- Local sources include AndroidManifest.xml, res/xml/backup.xml, ModelTransfer.kt, ModelPack.kt, Offline.kt, Languages.kt, WordStore.kt, Notebook.kt and Help.kt.
