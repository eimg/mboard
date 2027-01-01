# MBoard for Android · Google Play

### Android 0.9.1 · Production draft, build 32

All 505 host tests passed, including 458 recorded typing sequences. Debug, release and editor probe lint passed, along with the APK and bundle checks. The signed bundle passed bundletool validation and uses the same upload certificate as build 31. An Android 15 emulator passed typing, suggestions and recording playback.

The [production draft](https://play.google.com/console/u/0/developers/5114552774148533208/app/4973542312700130372/tracks/4698247139538484072/releases/12/prepare) contains signed bundle 32. The listing, screenshots and reviewer instructions are unchanged. No changes were sent for review.

The optional release notes are blank in Play Console. The proposed [English](listing/en-US/release-notes.txt) and [Burmese](listing/my-MM/release-notes.txt) notes cover offline suggestions, note search and Clipboard. Check the [device checklist](../DEVICE_CHECKLIST.md) and [Data safety worksheet](DATA-SAFETY.md) before submission.

### Android 0.9.0 · Released, build 31

Play Console showed 100% rollout on January 1, 2027. All 495 host tests passed, including 458 recorded typing sequences. Debug, release and editor probe lint passed, along with unsigned APK and bundle checks. An Android 15 emulator passed the typing, suggestion, BYOK and external editor checks.

The [production release](https://play.google.com/console/u/0/developers/5114552774148533208/app/4973542312700130372/tracks/4698247139538484072/releases/11/details) contains signed bundle 31 and release notes in English and Burmese. The upload certificate matches the previous release. Both listings clarify Pro availability and keep the existing screenshots. The reviewer instructions still cover the optional Invite Code and Suggest Replies.

The maintainer completed device testing. At release, the [Pro service](../../server/README.md) was deployed and the reviewer invitation had capacity. The [published privacy policy](https://eimg.github.io/mboard/android/privacy.html) matched the December 30 source. Play showed no outstanding declarations.

### Android 0.8.6 · Released, build 29

All 467 Android host tests passed, including 458 recorded typing sequences. Debug, release and probe lint passed, along with APK checks and verification of the release bundle’s R8 mapping and JNI names. An Android 15 emulator passed typing, BYOK setup and Language Tools smoke checks. The unsigned release APK and bundle match across 45 assets, 14 native libraries and both baseline profiles.

The [production release](https://play.google.com/console/u/0/developers/5114552774148533208/app/4973542312700130372/tracks/4698247139538484072/releases/9/prepare) contains signed bundle 29 and release notes in English and Burmese. The maintainer completed device testing. The matching [Pro service](../../server/README.md) is deployed.

The [listing draft](https://play.google.com/console/u/0/developers/5114552774148533208/app/4973542312700130372/store-listings/default/edit) preserves both descriptions. Only screenshot 02 changed for phones and both tablet sizes. Both locales show the same four images per device in order. The [sign-in instructions](REVIEW.md) are saved in Publishing overview. The release and listing are separate drafts. No changes have been sent for review.

### Android 0.8.5 · Google Play, build 28

On December 28, the [US Google Play listing](https://play.google.com/store/apps/details?id=org.eimg.mboard&hl=en&gl=US) showed 0.8.5 with older images. Play Console already had the 0.8.5 screenshots in all three device groups. The Burmese listing inherits the default images.

All 321 host tests passed, including 458 recorded typing sequences. App and probe lint and APK checks passed. The unsigned APK and app bundle match across 45 assets, 14 native libraries and both baseline profile files.

An Android 15 emulator passed the keyboard, Language Tools, external editor, offline speech and translation checks. The speech and translation checks used the packaged recognizer and verified English model.

### Android 0.8.0 · Released on Google Play, build 27

Build 27 passed 300 host tests, including 458 recorded typing sequences, plus app and probe lint and APK checks. The unsigned APK and bundle match across 45 assets, 14 native libraries and both baseline profile files. Emulator checks covered typing, suggestions, external editors and offline translation with the English model.

The Myanmar and US Google Play listings showed 0.8.0 on December 24, 2026. Pro enrollment worked on a fresh Play installation. Keep signed upgrades from 0.7.2 (22) in the [device checklist](../DEVICE_CHECKLIST.md). Check the [direct APK](DIRECT-APK.md) version separately before sharing its link.

### Android 0.7.2 · Released

Build 22 replaced draft build 21 and keeps the pending Mon ေ separate from the previous syllable. Before the next rollout, test signed upgrades from both builds and from 0.7.0 (17 and 18). Check notes, saved audio, voice selection, clipboard preferences, regional layouts and learned words. Verify that toolbar customizations survive the upgrade and a restart.

### Android 0.7.0 · December 21, 2026

[Google Play](https://play.google.com/store/apps/details?id=org.eimg.mboard) rolled out build 17 to 100%. The [standalone APK](DIRECT-APK.md) uses build 18. Both contain the same code, resources and models. Reserve version code 19 or higher for the next Play update so it can update both installations.

Build 18 was signed through the standalone bundle library without a track release. The installer check was restored after processing. Keep upload bundles and development APKs private. See the [direct download guide](DIRECT-APK.md) for offline verification and upgrade instructions.

The 0.7.0 listing introduced a new feature graphic and four screenshots per device.

Local checks for build 17 passed on December 21, 2026. They covered 270 host tests, lint, APK packaging, an unsigned app bundle, 12 instrumented runs on an Android 15 emulator and the listing files. Check keyboard switching and navigation bar height on Android 13 and 14 using the [device checklist](../DEVICE_CHECKLIST.md).

Test signed upgrades from Google Play 0.5.1 (15) and the public 0.6.0 APK (16). Check saved notes, original recordings, clipboard preferences, learned words, voice selection and saved audio. With only the former bundled Htet Myat, check the download prompt and offline samples. Repeat with a previously downloaded voice and verify playback offline.

Recheck the [microphone foreground service declaration](DATA-SAFETY.md#foreground-service-declaration), [privacy page](web/privacy.html) and [reviewer steps](REVIEW.md) before a Play submission.

### Google Play 0.5.1

Build 15 passed 262 host tests, app and probe lint, debug and release APK checks and bundletool validation. The unsigned APK and bundle have identical content for all 40 app assets, 12 native libraries and both baseline profile files. Both localized listings and 18 existing screenshots passed the format checks. See `releases/Android-0.5.1-15/` for the private packages and checksums. See the [direct APK record](DIRECT-APK.md) for signing and emulator checks.

### Earlier candidate · December 16, 2026

Build 14 passed 257 host tests, app and probe lint, and debug and release APK checks. Bundletool validated the unsigned bundle. Its manifest declares a private microphone service, and its app assets and native libraries match the release APK. The English and Burmese listing files and 18 existing screenshots passed the local format checks. These checks do not cover Play signing, store review or physical-device recording.

## Previous submission

**0.4.2 (11) · org.eimg.mboard · December 14, 2026**

Fairway Technology submitted the free app to Google Play on December 14. At submission, production showed **In review** with a full rollout to all 178 destinations, including the rest of the world. Managed publishing was off, allowing automatic publication after approval. Play App Signing is enabled. The internal test track remains a separate unpublished draft.

Version code 11 replaces code 10 in production and internal testing with the latest keyboard editing, English suggestion and long translation fixes. It keeps the same package, upload certificate, SDK versions, permissions and dependencies. Play shows a nonblocking warning about a missing deobfuscation file. This release is unminified, so R8 produces no mapping file.

The signed AAB has SHA-256 `5359e27849f5a12e15ab954a29a2102f1df5e90b9376c96eedd8e08bbb2bd8a4`. For this build, focus the [device pass](../DEVICE_CHECKLIST.md) on capitalization after accepting suggestions in mixed Burmese and English, literal spelling choices and paragraph breaks in long translations.

## Previous listing · build 11

- The app passed Play’s automated submission checks. See [Publishing overview](https://play.google.com/console/) for live status.
- MBoard is an independently published Tools app for ages 13 and up. The IARC questionnaire is complete. The app requires no sign-in and has no ads, advertising ID use, financial features or health features.
- The English store listing has the icon, feature graphic and six screenshots each for phones, 7-inch tablets and 10-inch tablets. No cropping was required. Burmese copy is available locally for a separate localization.
- The [AI asset declaration](https://support.google.com/googleplay/android-developer/answer/17262077?hl=en) identifies the original icon and feature graphic. The screenshots are unedited emulator captures with sample text.
- [Support](https://eimg.github.io/mboard/android/) and [Privacy Policy](https://eimg.github.io/mboard/android/privacy.html) are published on GitHub Pages. The site source is the android/ folder on the gh-pages branch. Keep the four files in web/ synchronized when changing the site.

The signed version 11 bundle passed bundletool validation and signature verification. The Android checks passed 193 host tests, lint and APK packaging checks. Use the local release folder `releases/Google-Play-0.4.2-11/` for the signed bundle and debug APK. The debug APK is for testing only.

Seven instrumented suites passed on a disposable Android 15 ARM64 emulator using the debug APK from the same source snapshot. They covered typing, keyboard tools, editing, external editors, Burmese ↔ English translation, long Japanese translations and the translation review controls. The real models translated all 32 English lines and all 12 Burmese paragraphs into Japanese. Both Add below and Replace could be undone. Physical device testing and checks on Play-delivered builds remain separate.

## Store listing

Open [the visual preview](preview.html). The public support contact is **eimg@fairwayweb.com**. No ads, account or in-app purchases appear in this build.

| Play field | Source |
| --- | --- |
| English (United States) | [Title](listing/en-US/title.txt) · [Short](listing/en-US/short-description.txt) · [Full](listing/en-US/full-description.txt) · [Release notes](listing/en-US/release-notes.txt) |
| Burmese | [Title](listing/my-MM/title.txt) · [Short](listing/my-MM/short-description.txt) · [Full](listing/my-MM/full-description.txt) · [Release notes](listing/my-MM/release-notes.txt) |
| App icon | [512 × 512 RGBA PNG](art/icon.png), exported from the original iOS AppIcon, with square corners |
| Feature graphic | [1024 × 500 RGB PNG](art/feature.png), bilingual for both listings |
| Screenshots | [Phone](screenshots/phone/) · [7-inch](screenshots/tablet-7/) · [10-inch](screenshots/tablet-10/), four per device in numbered order |
| Alt text | [English](listing/en-US/alt-text.txt) · [Burmese](listing/my-MM/alt-text.txt), icon and feature graphic followed by 01–04 |
| App access and testing | [Reviewer instructions](REVIEW.md) |
| App content | [Data safety worksheet](DATA-SAFETY.md) · [Privacy policy](web/privacy.html) · [Support](web/index.html) |

Use the [feature graphic](art/feature.png) in the separate Play artwork slot. The 0.8.0 graphic shows four keys for voice typing, translation, Read Aloud and handwriting. The four screenshots show Burmese typing, offline translation in Language Tools, a right-aligned English keyboard and the language menu. Keep the screenshots in that order for both locales. See [Google Play’s preview asset guidance](https://support.google.com/googleplay/android-developer/answer/9866151?hl=en).

The 0.9.1 plan reuses the 0.9.0 gallery. It keeps 01, 03 and 04 from build 28. The practice field shows Emoji Row and the keyboard toolbar. Screenshot 02 from build 30 shows EN beside the offline translation of နေကောင်းလား။ into English. The English keyboard uses Night tide, Number Row and 80% width aligned right. The picker shows Ta’ang and Pa’O alongside Burmese, English, Shan, Mon and S’gaw Karen. The 10-inch set uses landscape throughout.

### Refresh Play screenshots

Use a disposable emulator with invented data and an empty clipboard. Set `ANDROID_SERIAL`, disable any simulated camera cutout, enable airplane mode and set the Android demo status bar to 9:41. The phone is 1080 × 1920 at 420 dpi, the smaller tablet 1440 × 2560 at 350 dpi and the larger tablet 2560 × 1440 at 268 dpi. For 02 on the smaller tablet, use 340 dpi to leave room below the Themes row. From `android/`, build the debug and instrumentation APKs, then run the following for each size. This clears MBoard data, enables its keyboard and saves two full-screen captures in the debug cache.

```sh
output="$(mktemp -d)"
bash ci/smoke.sh store
adb exec-out run-as org.eimg.mboard cat cache/01-burmese.png > "$output/01-burmese.png"
adb exec-out run-as org.eimg.mboard cat cache/04-languages.png > "$output/04-languages.png"
```

Inspect the captures before replacing changed examples. For 01 and 04, use the seven layouts above with only MBoard enabled on the emulator. If the default list scrolls, turn off the two Pwo layouts in language settings, return to the practice field and hold the globe to retake 04. Check that Ta’ang and Pa’O are both visible.

For 02, use the verified [English test archive](../README.md#verify-translation). This separate opt-in run clears MBoard data again, installs the model in the disposable profile, translates နေကောင်းလား။ and captures the preview before applying it. Check for EN beside the English result and the original Burmese question in the field.

```sh
bash ci/translation.sh /path/to/MBoard-English-Myanmar.zip storeTranslation
adb exec-out run-as org.eimg.mboard cat cache/02-translation.png > "$output/02-translation.png"
```

For 03, use the English setup above, type “Good morning! How are” and tap Space for the next word suggestion.

| Keyboard height | 01 and 04 | 02 | 03 |
| --- | --- | --- | --- |
| Phone | 120% | 110% | 115% |
| 7-inch tablet | 100% | 100% | 100% |
| 10-inch tablet | 115% | 110% | 100% |

## Future updates

Follow the [store copy guide](../../CONTRIBUTING.md#store-copy) for both locales. Keep the clipboard disclosure and use the short [App access example](REVIEW.md) for reviewers.

1. Increment the Android version code for each new upload. Update the packaging checks, run the [build and tests](../README.md#build) and complete the [device checklist](../DEVICE_CHECKLIST.md). Review the [Data safety answers](DATA-SAFETY.md) after changes to SDKs or data handling.
2. From `android/`, run `bash ci/check.sh` and `./gradlew :app:bundleRelease`. The latter produces an unsigned bundle. Android Gradle plugin 8.8.2 warns that its tested compile SDK ends at 35. The submitted build compiles and targets SDK 36.
3. Sign the release bundle with the registered upload key held outside Git. Verify the signature, version, permissions, model assets and native library alignment. Validate the bundle with bundletool and test Play-delivered splits before wider distribution.
4. Recheck the listing, audience, availability and rollout settings in Play Console. Review any new policy or pre-launch findings.

[Store listing setup](https://support.google.com/googleplay/android-developer/answer/9859152?hl=en) · [Artwork rules](https://support.google.com/googleplay/android-developer/answer/9866151?hl=en) · [Localized listings](https://support.google.com/googleplay/android-developer/answer/9844778?hl=en)

## Check these files locally

Run `python3 play/verify.py` from android/ to check the PNG formats and dimensions, file sizes, listing lengths, screenshot order and local HTML links. Open preview.html to review the actual keyboard, sample text, translations and cropping. Keep only the files in web/ on the public support site.
