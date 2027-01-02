# MBoard

<img src="Shared/Brand.xcassets/MBoardMark.imageset/Light.png" alt="MBoard icon" width="80" height="80">

**MBoard - Burmese Keyboard** · Voice Typing & Translation

<a href="https://apps.apple.com/app/id6839504034"><img src="docs/images/badges/app-store.svg" alt="Download on the App Store" height="40" align="middle"></a>
<a href="https://play.google.com/store/apps/details?id=org.eimg.mboard"><img src="docs/images/badges/google-play.png" alt="Get it on Google Play" height="60" align="middle"></a>

For automatic updates on Android, use [Google Play](https://play.google.com/store/apps/details?id=org.eimg.mboard). If you can’t access Play, [download the official APK](https://github.com/eimg/mboard/releases/latest/download/MBoard.apk) from GitHub.

*Android 8.0+ · ARM64 / x86_64 · Free and open source*

MBoard is a native Burmese and English keyboard for iPhone, iPad and Android. Both platforms support offline Burmese voice typing, [continuous voice notes](#mspeech-lite-voice-notes), [Read Aloud](#read-aloud), Saved Text and on-device translation with a downloadable model.

[MBoard Pro’s server source and tests](server/) cover the optional online features on both platforms. See [how Pro handles speech and drafts](PRIVACY.md#optional-mboard-pro).

**MBoard 0.9.1** is in preparation for iOS and Android. See the [changelog](CHANGELOG.md) for changes by version.

From 0.7.2, choose regional languages on the MBoard tab. In 0.7.0 and 0.7.1, open Keyboard Preferences. Hold the globe to switch layouts. If you used the included Htet Myat voice, download it once after upgrading. All four samples play offline.

## Android

**Updating from an earlier APK?** Keep MBoard installed. Tap **Update** on [Google Play](https://play.google.com/store/apps/details?id=org.eimg.mboard) if offered, or open the [latest official APK](https://github.com/eimg/mboard/releases/latest/download/MBoard.apk) and choose **Update**. Updating in place keeps your notes, saved audio and preferences. If Android reports a conflict, [contact support](https://eimg.github.io/mboard/android/) before removing anything. Uninstalling erases local data.

[Android release notes and checksum](https://github.com/eimg/mboard/releases/latest) · [Clipboard history](android/README.md#keyboard-tools)

[Setup and development](android/README.md) · [Android support](https://eimg.github.io/mboard/android/) · [Android privacy policy](https://eimg.github.io/mboard/android/privacy.html)

## iPhone and iPad

MBoard is an offline English and Burmese (မြန်မာ) keyboard for iPhone and iPad. You can switch languages without leaving the keyboard, complete a Burmese word in the middle of an unspaced sentence, and search emoji in either language.

The keyboard and **MSpeech Lite** share one offline Burmese speech model. Dictate into a text field or record a voice note on the **MSpeech** tab. Open **Language Tools** beside the microphone to translate Burmese offline after a one-time model download. MBoard includes shortcuts for continuous dictation and translation.

Requires iOS or iPadOS 16 or later.

The [0.4.2 App Store submission](APP_STORE.md) (build 28) added Read in Burmese for copied messages.

<p>
  <a href="docs/images/iphone/01-burmese-light.png"><img src="docs/images/iphone/01-burmese-light.png" width="24%" alt="Burmese and English typing with Emoji Row on iPhone"></a>
  <a href="docs/images/iphone/03-translation.png"><img src="docs/images/iphone/03-translation.png" width="24%" alt="English translation inside the keyboard on iPhone"></a>
  <a href="docs/images/iphone/04-voice-notes.png"><img src="docs/images/iphone/04-voice-notes.png" width="24%" alt="MSpeech Lite voice notes on iPhone"></a>
  <a href="docs/images/iphone/02-languages.png"><img src="docs/images/iphone/02-languages.png" width="24%" alt="Regional keyboard menu on iPhone"></a>
</p>

<details>
<summary>iPad gallery</summary>

<p>
  <a href="docs/images/ipad/01-burmese-light.png"><img src="docs/images/ipad/01-burmese-light.png" width="24%" alt="Burmese and English typing with Emoji Row on iPad"></a>
  <a href="docs/images/ipad/03-translation.png"><img src="docs/images/ipad/03-translation.png" width="24%" alt="English translation inside the keyboard on iPad"></a>
  <a href="docs/images/ipad/04-voice-notes.png"><img src="docs/images/ipad/04-voice-notes.png" width="24%" alt="MSpeech Lite voice notes on iPad"></a>
  <a href="docs/images/ipad/02-languages.png"><img src="docs/images/ipad/02-languages.png" width="24%" alt="Regional keyboard menu on iPad"></a>
</p>
</details>

## MSpeech Lite voice notes

Open the **MSpeech** tab in MBoard and tap the microphone to dictate in Burmese. You can do this before installing the keyboard or granting Full Access. The app opens on the **MBoard** tab at first launch and remembers your last tab after that. Quick dictation continues past 20 seconds while you speak. Pause for about two seconds, tap the waveform or leave the tab or app to finish.

Tap **∞** below the microphone on the empty screen or to its right in history for a continuous note. Recording continues through silence, screen lock and app switches. Pause and Resume exclude time and speech from the note. Scroll back to review the live transcript and tap the down arrow to follow new text. Tap the red stop button to finish. Recognition may take a moment to catch up.

Stop returns to history and confirms when the continuous note is saved. Open **Details** on a long note to search, edit, translate, listen, copy or share. Hold a paragraph to copy it or edit the original. Copy and Share use the displayed language. The menu can filter history to continuous notes.

Tap the magnifying glass to search all saved notes, including older pages. Type part of a Burmese sentence or an English phrase. The numbers `12`, `၁၂` and `႑႒` match each other. Choose a date, turn on **With recording**, or combine these with **Continuous Notes Only** in the menu. Open **Details** on a long result to see matching paragraphs. Search uses the saved transcript and runs on your device.

Tap **…** in the header to open Menu. Open Saved Audio, voice management or help inside the sheet. Back returns to Menu and Close dismisses the sheet. From Voice Notes, you can also open Translation and manage recordings. On an individual note, **…** opens a compact menu with Edit and Share Text above a divider. Delete Recording appears only for notes with audio. Delete Note comes last.

New quick and continuous notes keep their original audio on this device by default. In **MSpeech → Menu (…) → Original Recordings**, choose **Off**, **7 days**, **30 days** or **Until I delete them** for future notes. Existing recordings keep their original expiry dates. Delete a single recording from the note menu or all recordings in settings without removing text or translations. Deleting a note also removes its audio.

Tap the waveform to play the original, adjust the speed or seek. In **Details**, tap a timed paragraph to listen from there. **Play Original** also works while editing. Notes without recordings offer **Read Aloud**. Close an inline translation with × or use the translate icon with the left chevron to return to the original in long notes.

For continuous notes and longer dictation, the app temporarily queues unprocessed audio in private storage on the device. It replaces each block in this temporary queue with text as recognition finishes. Reopen MSpeech after an interruption to recover saved sections. The last unfinished section can be lost.

On a wide iPad with two or more saved notes, choose a note on the left to read it or use its actions on the right. Both sides scroll independently. Use **Details** for long notes.

Freococo works offline immediately. Short notes show up to five lines. Long notes show up to seven lines and a duration. Tap **Expand** on a truncated short note to read and copy the full text. Copy and Share always use the complete selected version. Open a note’s menu to share or delete it. The calendar appears during search or once you have notes on seven distinct days. **MSpeech → Menu (…) → Clear History** asks for confirmation. Keyboard dictation stays out of this history. Standalone MSpeech keeps its own notes, speech downloads and preferences. Both apps can use the same downloaded English translation model.

MSpeech Lite and the keyboard share the bundled quantized Freococo model. Both use native ONNX Runtime for recognition and Read Aloud. If a dictation shortcut is starting or active, finish that session before recording a note. Only notes with previously saved alternatives show a speech model selector. **Menu (…) → About MSpeech** explains the difference in Burmese and links to the standalone app for additional models and retranscription.

### Listen in MSpeech Lite

On the **MSpeech** tab, tap the speaker above the microphone on the empty screen or to its left in history to open **အသံထွက်ဖတ်ရန်** (Read Aloud). Type or paste Burmese, English or a mix of both. If you see **Choose a voice**, tap it to preview the voices and download one. Your draft stays in the reader. Tap **အသံထွက်ဖတ်ပါ** to listen offline. Pause, resume, stop or choose 0.8×, 1× or 1.2×. Tap the voice name to switch installed voices or open **Manage Voices**. Clear offers Undo. Tap **Back** to return to your notes. Playback stops and your draft stays in memory. Reader text never becomes a saved note. Playback needs no microphone permission, keyboard setup or translation download.

MSpeech Lite prepares the next sentences on the device while you listen. You may hear a pause if generation falls behind playback.

For longer passages, tap **Save Audio** beside Play with a downloaded voice selected. Keep MBoard open and wait for **Saved audio ready** in the reader. Tap Play to listen and seek through the finished audio without waiting between paragraphs. Find it again in **… → Saved Audio**.

For a text-only note, tap the speaker on the card or in its expanded reader to read the entire selected transcript, including lines hidden in the preview. English translations have a separate speaker. Opening the expanded note keeps the same playback controls. Changing transcript version or deleting a note stops playback. MSpeech Lite Read Aloud and Saved Audio accept up to 10,000 written units and 256 KiB.

### Translate a saved note

Tap **Translate** beside Copy on a short saved note or in the expanded reader. The translation appears below the Burmese transcript. Tap again to hide it. Each text has a five-line preview. If either is longer, **Expand** shows both in full. The translation has its own Copy button. The note’s Copy and Share actions still use the complete selected transcript.

Lite reuses the keyboard’s English model. If it’s missing, tap **Download Model (266 MB)** on the note or in **MBoard → Offline Tools → Translation**. On iOS 18 or later, tap the language above the result to choose another target. Apple Translation uses the English result and may ask to download a language pack. If you dismiss the prompt, tap **ပြန်လုပ်ကြည့်မည်** on the note to try again. After setup, translation works offline without installing the keyboard or enabling Full Access.

Lite starts with English and remembers the last successful language choice separately from the keyboard and standalone MSpeech. Each open note keeps its own choice. Lite saves translations with the note by source text and language, including the English result for other languages. Removing the model leaves saved translations available. Deleting the note deletes its translations. If a translation fails to save, you can copy it or tap **Retry Save** without translating again.

### Continuous dictation

Use [Dictate with MBoard](#dictate-with-mboard) to dictate several phrases in a row. [Update an existing shortcut](#update-an-existing-shortcut) if you used the MSpeech version.

## Enable MBoard

1. Tap **Enable MBoard**. In Settings, open **Keyboards** and turn on **MBoard**. Turn on **Allow Full Access** for keyboard dictation, Quick Paste and copied-text translation.
2. Return to the app and tap **Try MBoard**. If another keyboard appears, hold the system globe 🌐 and choose **MBoard**. Look below the keyboard on iPhones with a home indicator. If two globes share a row, hold the leftmost one.

If MBoard is missing, tap **MBoard ကို မတွေ့ရင်** to open the guide with **Keyboard Settings** and the manual steps. Tap Back to return to **Try MBoard**. If iOS opens the main Settings page, go to **General → Keyboard → Keyboards → Add New Keyboard** and choose **MBoard**.

Type in the practice field to finish the introduction. If MBoard has already reported that it opened, the app skips these steps. Any keyboard can complete practice. When you hide the keyboard, you may see a Full Access tip with **Open Settings** and **Not Now**. The tip can also appear when the app has no permission report. Check the switch in iOS Settings to verify its current value. Basic typing works either way. Open **ကီးဘုတ် ထည့်သွင်းနည်း** above **Help & Info** to review the instructions or return to **Keyboard Settings**.

If you haven’t used Pro, you may see **Try MBoard Pro** below practice after setup or an update. Tap it to review activation or choose **Not Now**. Either choice dismisses the card permanently on this installation. Pro stays available in the header.

Tap outside the practice field or drag the list to hide the keyboard. Open **Help & Info** below **ကီးဘုတ် ထည့်သွင်းနည်း** on the MBoard tab or from the MSpeech Lite ellipsis menu for the version, Typing Tips, support, privacy policy and credits. On iPhones running iOS 18 or later, **Help & Info** has separate Back Tap guides for dictation and translation. The MBoard gear opens preferences. The MSpeech Lite ellipsis opens the actions menu.

## Offline Tools

Open **MBoard → Offline Tools** to check downloads, choose a reading voice or manage handwriting. Burmese voice typing is included. Only offline Burmese translation needs the 266 MB model. Pro Mode translates online. MSpeech Lite and translation shortcuts still use the offline model.

With Full Access, tap the keyboard setup action and open MBoard within five minutes to go directly to the corresponding screen. Choose what to download there. Without Full Access, follow the path shown on the keyboard. Open **Help & Info → Offline & Pro** for the mode controls, or **Language Tools** for a walkthrough.

## MBoard Pro on iOS

Open **MBoard → Pro**. The bottom row opens **Pro Guide**. Turn on **MBoard Pro**, review what gets sent and tap **Enable Pro**. If Apple verification is temporarily unavailable, tap **Try Again** or **Use Invite Code**. When prompted for a code, enter one from support, tap **Request Invite Code** to email support, or choose **Use Your Own API Key**.

In **Pro → Writing Preferences**, edit the instructions for Suggest Replies, Refine and Translate on one screen. Tap **Save** to apply all your changes. For example, ask Suggest Replies to use ကျွန်မ or Translate to use conversational Burmese. Preferences are stored on your device. When you use a Pro tool, MBoard sends its matching preference with the draft to your writing model. Clear the text and tap **Save** to restore the default.

To use your own key, open **BYOK**, choose OpenRouter, Hugging Face, OpenAI or Google Gemini, enter a matching inference key and tap **Test Connection**. MBoard registers your installation’s public signing key and passes your API key securely through its server to the provider. BYOK needs no Invite Code or hardware verification. Testing leaves your current setup unchanged. Choose a voice and text model for that key. Search by name or model ID. Read the provider notice before turning on **Use BYOK**. New credentials use your provider’s data policies. Your phone stores the key securely. MBoard’s server never stores it. Your provider may charge for online use and may retain requests. Model availability and Burmese accuracy vary. For Hugging Face, use a fine-grained token with permission to call Inference Providers.

For supported text models, **Reasoning** starts off. Turning it on can help with complex writing and may take longer or cost more. Models that require reasoning use their lowest available setting when off. The switch affects writing only.

For **OpenAI Compatible**, enter a trusted HTTPS Base URL including its API path, such as `https://example.com/v1`, and a bearer key. **Test Connection** lists models without sending audio or drafts. Choose the suggested models or search by ID. If MBoard cannot identify a speech model it suggests **Offline (On Device)**. The endpoint needs Chat Completions for writing and multipart Audio Transcriptions for online voice.

If your server has no model list, turn on **Enter Model IDs Manually**. Enter the exact Text Model ID. Leave Voice Model ID blank for offline dictation. Verify each remote model before enabling BYOK. When editing a saved profile, tap **Save Models** to apply verified changes. Manual profiles skip model discovery when reopened.

**Test Voice** sends a short recording and **Test Text** sends a sample sentence. Both may use API credits and are optional for models selected from a list. A successful test or keyboard request marks that model verified for the task. An incompatible model stays blocked until you retest it or choose another. The device connects directly to your server, which may retain requests. With offline voice, Voice Instruction sends the transcript and draft for writing.

You can change the setup while Pro is on. Reopen **BYOK** to see your saved models immediately. For catalog profiles, MBoard refreshes the choices in the background using the saved key. Catalog model changes save automatically without switching billing. Older OpenRouter setups keep zero data retention when you toggle Reasoning, turn Use BYOK back on or choose other eligible models. MBoard asks before saving a model that requires switching to the provider’s data policy. Turning **Use BYOK** off keeps the key. **Delete Key** removes it from this device. Check your daily percentage or available BYOK key budget below the Pro switch. Only OpenRouter reports a BYOK balance here. MBoard shows the smaller of the available key balance and effective budget. An unknown balance does not mean zero. Tap refresh or reopen Pro for an updated reading.

Allow microphone access and enable Full Access in iOS keyboard settings. Once enrolled, use the switch on this same screen to turn Pro on or off. Turning it back on checks your device registration for MBoard routes or the selected models for a direct connection.

- A small dot in your theme color marks the toolbar microphone when dictation is online. Tap the microphone to record a phrase of up to 60 seconds. Lighter text shows the on-device preview as you speak. Pause or tap Stop. The online result may differ. Pro inserts the finished phrase at the unchanged cursor. Check the words and tap Undo if needed. If Pro is slow or the connection fails, tap the **Offline** result when available to insert it instead. A later reply cannot overwrite it.
- Open **Language Tools** to review before inserting. The center mic adds a phrase to the preview. The speaking head writes or edits from an instruction. Tap **∞** for continuous dictation in segments of up to 30 seconds, then Stop. If the connection fails, recording stops and the panel adds any speech it can recover offline to the draft. Review it before inserting.
- The workspace opens without recording. Paste or finish dictating to see translation controls in an empty preview. Paste, playback and opening the language menu stay local. Choosing a language or tapping the blue translation icon sends the source and target to the Pro writing model. The wand sends the visible preview when you choose a style.
- Refine a translation with the wand or a spoken instruction. Undo steps back through each version. Tap the checkmark to insert a new preview or choose how to apply edits to an original draft. Check names, negations and numbers.
- For one offline phrase, hold the marked mic until **Offline** appears, release, then speak. In **Language Tools**, tap **Pro Mode** to use Offline for that session. Slide off to cancel. Your next ordinary tap uses Pro again.

[How Pro processes recordings and drafts](PRIVACY.md#optional-mboard-pro)

## Dictate directly in the keyboard

With Pro off, you can dictate Burmese offline without leaving the app where you are typing. This optional feature is disabled by default and requires your explicit choice to enable it in the MBoard app. Microphone permission and Full Access alone do not enable it. You can leave it off and continue typing normally. The speech model ships inside MBoard; no model download, account or MSpeech installation is needed to use this workflow.

1. Open the **MBoard app** and turn on **ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်** below the keyboard setup instructions. Allow MBoard to use the microphone when iOS asks. The switch starts off.
2. In **Settings → General → Keyboard → Keyboards → MBoard**, turn on **Allow Full Access**.
3. Return to an ordinary text field, select MBoard, tap its toolbar microphone and speak in Burmese. The keyboard stays available, the waveform shows microphone activity and the suggestion strip previews your words.
4. Pause to finish the phrase, or tap the waveform to finish early. Each offline recording ends after at most 15 seconds. Tap the microphone again for another phrase.

The completed phrase inserts automatically while the original cursor remains unchanged. Typing, moving the cursor or selecting text keeps the result for explicit insertion through **စာထည့်ရန်** for up to two minutes after recognition. Hiding the keyboard stops recording and finishes recognition; the result can survive reopening while the extension process remains alive. Clear any selection before inserting. Starting another phrase replaces the pending result. Turning off direct dictation or Full Access clears it.

After a phrase inserts, tap the blue **Undo** action in the suggestion area to remove that latest phrase once. This works with built-in dictation and Back Tap shortcuts, including with Word Suggestions off. Typing, moving the cursor, closing the keyboard or manually starting another phrase dismisses Undo. With Back Tap, Undo stays available between phrases and after stopping during silence. The next draft or transcription replaces it. It appears only when the host exposes and confirms the full inserted phrase at the unchanged cursor.

Start offline dictation by tapping the offline microphone or holding and releasing the marked Pro microphone. Enabling the switch or opening the keyboard does not start recording. The microphone closes automatically after detecting the end of your speech (about 1.7 seconds of silence); it stays off until you tap again. Capture and recognition work fully offline with the bundled model. No audio recording is saved or uploaded: audio stays in memory through recognition and is then discarded. Dictated words do not train suggestions. You can dictate in search boxes, browser address bars and email fields. The microphone stays unavailable for passwords, one-time codes, payment details, phone and numeric fields, and emoji search. If capture fails, check MBoard’s Microphone permission and Full Access, then retry. [Dictation privacy](PRIVACY.md#optional-on-demand-keyboard-dictation)

<a id="voice-typing-with-mspeech"></a>

## Update an existing shortcut

**Dictate with MBoard** and **Translate with MBoard** now run from MBoard on iOS and iPadOS 18 or later. Standalone MSpeech remains available for voice notes and larger models.

1. Update MBoard. In Shortcuts, tap **…** on your saved shortcut.
2. Remove the MSpeech action and add the matching action from **MBoard** in the same position. Keep any other steps. Save your changes.
3. On a supported iPhone, check **Settings → Accessibility → Touch → Back Tap**. Confirm Double Tap or Triple Tap still points to your saved shortcut. Test it with MBoard visible in a text field.

Repeat for each shortcut you use. The Burmese guides in **MBoard → Help & Info** cover both actions.

## Dictate with MBoard

Use iOS or iPadOS 18 or later. Keyboard dictation stays out of voice note history.

1. In MBoard, turn on **ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်** to grant microphone access. Allow Live Activities for MBoard and enable **Allow Full Access** for its keyboard.
2. In **Shortcuts**, add **MBoard → Dictate with MBoard**. On a compatible iPhone, assign it under **Settings → Accessibility → Touch → Back Tap → Double Tap**. In MBoard, open **Help & Info → Back Tap အသုံးပြု၍ အသံဖြင့်စာရေးနည်း** for the setup guide.
3. Focus a text field, select MBoard and trigger the shortcut. Start speaking when MBoard shows **နားထောင်နေသည်…** or you feel the ready vibration. Pause to insert each phrase, then speak again when the text appears.
4. Run the shortcut again to finish and close the microphone, or tap **မိုက်ပိတ်ရန်** on MBoard’s MSpeech Lite tab. Two idle minutes also end the session.

Finish direct keyboard dictation before triggering the shortcut. It checks that MBoard’s typing keys and an eligible cursor were already active. Otherwise the microphone stays off. If you type, move the cursor or reopen the keyboard during a phrase, tap **စာထည့်ရန်** to insert the finished phrase at an eligible cursor with no selection.

## Burmese handwriting on iPhone and iPad

On iPhone or iPad, open **MBoard → Offline Tools → လက်ရေး** to download the Burmese handwriting model (about 12 MB). You can also remove it there. In an ordinary text field, tap the MBoard logo and choose **လက်ရေး**. Wide iPads also show a pen on the idle toolbar. When there is room, the editing buttons move to the right to give you a taller writing area. Write a word with a finger or Apple Pencil, then tap the suggestion you want. The Burmese model can sometimes read clear English words. Backspace removes a stroke first. After choosing a word or clearing the pad, tap **↵** to start a new line without leaving handwriting. Some apps show an action such as Send or Search instead. Tap the back arrow to resume typing.

Recognition runs on the device. See [privacy](PRIVACY.md#handwriting) for ML Kit diagnostics and [device validation](CONTRIBUTING.md#check-burmese-handwriting) for the remaining checks.

## Read Aloud

Tap the speaker on a translation to hear the result in its own language. In Read Aloud, tap the voice name to switch between **Automatic**, a Burmese voice and system languages. Thai, Chinese, Japanese and Korean text can be recognized automatically. For ambiguous text, choose a language yourself. One voice reads the entire passage. Install additional offline voices in device settings. System voices support playback only; use Nara for Save Audio.

For the Burmese guide, open **စာကို နားထောင်နည်း** below the voice list or in **Help & Info**.

Open **MBoard → Offline Tools → အသံထွက်ဖတ်ပြခြင်း**. Tap ▶ to hear an offline sample of each voice. Download Htet Myat (recommended), Shoon, Thazin or Ko Banyar (about 58 MB each). The first download selects that voice for offline reading. Tap another installed name to switch. Use **⋯ → Remove Voice** to free space. Standalone MSpeech can reuse the shared downloads. Removing a shared voice affects both apps. With more than one voice installed, tap the name in the Read Aloud header to switch. The same voice reads Burmese translations. [Nara Mini v1](https://huggingface.co/YeeNyunn/nara-mini-v1) by Nara contributors, [optimized for MBoard](https://github.com/eimg/mboard/releases/tag/voices-v1).

On supported iPhones and iPads, MBoard prepares the selected voice for faster keyboard playback using about 167 MB of extra storage. Changing voices replaces this copy. After an update or a voice change in the keyboard, open MBoard to let it finish setup. You can still listen offline while it prepares.

Open **Language Tools** beside the microphone or in the logo menu. Tap the speaker for the original or translated passage. Hold the speaker for playback controls without starting audio. Listening works offline with Pro on or off. Offline Mode reads up to 2,000 written units and 32 KiB from the field. A Burmese stack counts as one unit. Leave the cursor at the end without selecting text for best results. Tap **Paste** to replace the preview with up to 5,000 written units offline. In Pro Mode you can read or paste up to 10,000 written units. Both paste limits include a 128 KiB size cap. Pro accepts up to 10,000 Unicode code points per request and up to 60 seconds per single recording. Your draft stays unchanged. On iOS, Paste requires Allow Full Access. Longer sentences take more time to prepare. You can read English and Burmese together. Unfamiliar English words may be spelled out. Choose a voice or speed, pause or resume from the bottom row. Tap Back or the highlighted speaker to stop and return to editing.

## Read copied text in Burmese

With **Allow Full Access**, open **Language Tools** and tap **Paste**. Check the suggested target, then tap the blue translation icon. Tap the speaker on the result to listen. Your reply stays in the field. Undo returns to the pasted message. Tap Undo again to restore the preview you had before pasting, if any.

In Pro Mode, tap **More → Suggest Replies** to send the visible preview to the writing model for three suggestions. Tap **Auto** beside the person icon to choose who you’re replying to and get fresh suggestions. Regenerate keeps that choice. A new paste resets it. Choose a reply to preview it. Tap the checkmark to insert an independent reply, replace a verified short draft or review options for longer drafts. You control when to send the message.

Add **Suggest Replies** in **Customize Toolbar** for faster access. With an empty field, copy an incoming message and tap **Paste & Suggest** to send it to the writing model. Choose a reply to insert it. With text already in the field, the shortcut sends the whole draft. Choosing a reply replaces a verified short draft when both texts fit the 200-unit limit. Longer drafts and replies open for review.

To return directly to the reply you started with, tap **More → Restore Original Draft**. This works in both modes after pasting, clearing, translating, dictating or editing a draft. Tap **Undo** to bring back the previous preview.

Copy the result, or tap the checkmark to insert it at the current cursor. Closing the panel leaves your field alone. For offline translation into Burmese, install the model under **MBoard → Offline Tools → Translation**. Other supported languages use Apple Translation on iOS 18 or later and may need a one-time language download.

## Translate from the toolbar

Leave the cursor at the end of your Burmese draft without selecting text. Open **Language Tools** beside the microphone. Check the draft and suggested language, then tap the blue translation icon. Review the result in the same preview. The checkmark directly replaces a verified short draft when both texts fit the 200-unit limit. Otherwise it shows the available options. **အောက်မှာထည့်ပါ** (Add Below) keeps the original and adds the translation after a blank line. **အစားထိုးပါ** (Replace) removes the original. It stays visible but disabled when the editor cannot show the entire original at once. The toolbar Copy button copies the complete translation, including blank lines, and keeps the preview open without editing your draft. Tap **×** at the top left to close the preview without changing your draft. MBoard offers Undo only for verified replacements. Offline draft translation works without Full Access, standalone MSpeech or a shortcut. For the Burmese guide, open **Language Tools** in **MBoard → Offline Tools → Translation** or **Help & Info**.

Open **MBoard → Offline Tools → Translation**. **Ready offline** means the model shared by MBoard and MSpeech is installed. Otherwise, tap **Download Model (266 MB)**. MBoard downloads it from GitHub and uses 424 MB after installation. The progress bar shows downloaded MB and percent. Pause keeps the partial files in MBoard’s cache. Resume Download continues from the saved bytes when available. Cancel Download discards them. Removing the shared model affects both apps. The keyboard reads the model locally. It never downloads files itself. With Full Access, **Set Up in MBoard** requests the setup screen the next time you open MBoard. You can also navigate there manually.

Tap the language code on the left and choose a target to translate immediately. Burmese, English, Thai, Japanese and Korean appear first. Use **More Languages** for other targets. Offline, that list follows the installed language support and **From** corrects the detected source. Pro includes Chinese, Hindi, Urdu, Indonesian, Vietnamese, Arabic and several European languages. The blue icon translates the source to the displayed language. Switching languages translates the original again. The keyboard starts with English and remembers its last successful target for the toolbar and shortcut. Offline on iOS 18 or later, other languages use Apple Translation on the English result. Confirm Download if the language pack is missing. You can also install packs from **MBoard → Offline Tools → Translation**.

For an excerpt, first put it in a separate field. Offline toolbar translation accepts up to 2,000 written units (32 KiB). A Burmese syllable counts once, including its stacked letters and marks. Other text counts by grapheme, including spaces and punctuation. It reads the field in both directions, then translates longer passages in sections. The offline toolbar and MBoard shortcut preserve typed line breaks and blank lines in every target language. They translate lines separately, so check meaning across lines. Some editors hide text or report ambiguous cursor positions. If MBoard cannot verify the whole draft, try a shorter excerpt in a separate field. Check the result before sending, especially in fields with length limits. If memory is low, MBoard frees idle resources and retries once. If the warning remains, wait a moment and tap **Try Again**.

## Translate with MBoard

On iOS or iPadOS 18 or later, check **MBoard → Offline Tools → Translation** for **Ready offline** and enable **Allow Full Access**. This shortcut needs no microphone permission or Live Activities.

1. In Shortcuts, save **MBoard → Translate with MBoard**. On a supported iPhone, assign it to **Settings → Accessibility → Touch → Back Tap → Triple Tap**. In MBoard, open **Help & Info → Back Tap နှင့် ဘာသာပြန်စနစ်အသုံးပြုနည်း** for the setup guide.
2. Finish dictation. Leave the cursor at the end of the draft without selecting text. The same 2,000 written units and 32 KiB limits apply as for offline draft translation.
3. Run the shortcut. Review the translation and choose Add Below, Replace when enabled, or Cancel. Add Below leaves a blank line after the original. Undo restores a verified replacement while the cursor stays in place. Some apps restrict input length or hide the result, which can prevent verification and Undo.

The shortcut stays offline and shares the preferred target with the keyboard. Tap the language above the result to change it. MSpeech’s default language applies only to its own notes.

## Typing with MBoard

Choose **MBoard → Customize Toolbar** or hold any customizable toolbar shortcut. Select a position or **+**, then choose a tool. Pick a tool already on the row to swap positions. Tap the trash icon to remove it. Changes save immediately. The logo and microphone stay fixed. Tap the left chevron beside Paste or Undo to show your shortcuts. On iOS this dismisses the current offer. Use the logo menu to add buttons again or reset the layout.

Tap **Translate** to preview a translation in the suggested language. Change the language to translate the original again. Tap **✓** to apply the result or **×** to leave the draft unchanged. In Pro Mode, tapping **Translate** sends the draft online immediately. **Refine** waits for you to choose a style. Swipe left in Refine for nine more styles. **Read Aloud** starts playback. If the field is empty, Refine and Translate briefly remind you to type or paste into the field. To work on a copy separately, use **Paste** in **Language Tools**. Read Aloud offers **Paste & Listen**. Close a shortcut with **×** to return to typing. Inside **Language Tools**, Back returns to the preview. **Voice Instruction** starts recording so you can describe an edit or ask for new text in an empty field. Refine, Voice Instruction and Suggest Replies stay dimmed offline.

**For short messages**, use Refine or Voice Instruction directly from the toolbar. Leave the cursor at the end without selecting text. MBoard automatically replaces the whole draft when it can verify the original and both the draft and result are at most 200 written units each. Voice Instruction can insert a short result into an empty field. Longer texts and drafts that cannot be safely replaced open for review. Check the result before sending. Tap **Undo** when available to restore the original. For a preview every time, open **Language Tools** first.

The default idle toolbar shows **MBoard Menu**, **Saved Text**, **Hide Keyboard**, **Refine**, **Language Tools** and **Dictation**. Tap the keyboard icon with the down arrow to dismiss the keyboard without losing text. Wide iPad keyboards keep these actions beside suggestions and calculations. In ordinary text fields, the idle iPad toolbar also offers လက်ရေး. Hold Space and drag to move the cursor. Wide draft reviews show the original and translation side by side. On smaller keyboards, tap the left chevron beside the microphone to reveal the actions. The next edit brings suggestions back. You can always find **Themes** and **Hide Keyboard** in the logo menu.

On iPhone and iPad, open **MBoard → Text editing** or add it to your toolbar. Leave the cursor anywhere in the field without selecting text. **Copy All** copies the whole verified draft and returns the cursor to its original position. **Paste** inserts at the cursor. Both clipboard actions need Full Access. Tap **Delete All** once to clear the field. MBoard checks the entire draft twice, including blank lines. If the app hides too much text to verify the draft, Delete All stays unavailable. Tap the blue **Undo** arrow at the top right before editing again to restore the draft. If you paste instead, Undo removes the paste. Line controls follow explicit line breaks. Double arrows move by word or written Myanmar syllable.

**Quick Paste** is on by default. With **Allow Full Access**, the bookmark and **Paste** button appear together for up to a minute after the keyboard first detects copied text. Tap it to insert one text item. iOS may ask permission. After a successful paste, tap **Undo** if available on iOS or **Undo paste** on Android. Typing dismisses the offer. To turn it off, tap **MBoard → Keyboard Options → Quick Paste**.

- Tap the globe beside Space or swipe left on Space for the next layout. Swipe right for the previous one. Hold the globe to choose a layout directly. Hold Space before dragging to move the cursor. Hold a Burmese key for an alternate or slide to choose a compound. Hold an English letter for its accents. To use two quick taps for the default alternate, choose **Double-tap နဲ့ အစားထိုးအက္ခရာရွေး → အသုံးပြုမည်** in Keyboard Preferences, or choose **မြန်မာအတွက်သာအသုံးပြုမည်** to enable it only on the Burmese layout. For example, double-tap **က** for **ဥ**. Pause between taps to repeat the letter, or hold to see more choices. Choose **၁၂၃ ဂဏန်းတန်း → ပင်မကီးဘုတ်တွင်ပြပါ** (Show Number Row) in the MBoard app’s **Keyboard Preferences** for digits in either language. Holding a Myanmar digit enters its ASCII equivalent.
- To have MBoard choose ာ or ါ while typing, open **Keyboard Preferences → ရေးချ (ာ) နှင့် မောက်ချ (ါ) ကို အလိုအလျောက်** and choose **ပြင်ပါ**. The setting starts off. Both vowel keys keep their own forms after ပ္ပ and ဏ္ဍ.
- Tap the MBoard logo → **Resize Keyboard**. Choose **Lift** for space below the keys or **Height** for taller keys. Reduce **Width** to move the keys left or right with **Align**. You can also drag the preview. **Reset** restores standard height, full width and no gap. **×** cancels and **✓** saves. Portrait and landscape remember their own positions. Height applies to both. Short windows may limit the gap.
- In the app, open **MBoard → သိမ်းထားသောစာများ (Saved Text)** to add a reusable reply, address or link. Search by title or any part of the text. Clear the search to drag entries into order within each group. Tap the bookmark on the keyboard or choose **Saved Text** in the logo menu. Tap a card to insert it. Use **Undo** in the header to reverse the latest verified insertion. Pinned cards appear above other saved cards. Hold a card for **Preview**. With Full Access, tap the clipboard icon to review a copy, then tap **Save**. Hold a card to pin, edit or delete it. Tap **+** to create a card with the regular keyboard. While editing, use **Hide Keyboard** on the toolbar or **Hide typing keys** in the MBoard menu. Tap a field to resume typing. Saving a card leaves the active text field untouched.
- Tap the logo → **Key Label Size** to preview lettering for the current language. Use **Keyboard Preferences** for separate Burmese and English sliders. Both default to 100%. You can adjust each from 75% up to the largest size that fits typical letters, capped at 150%. The limit can change with keyboard height, key width or alternate hints. A smaller window keeps your preferred size for when more room is available. Reset restores the selected language to 100%. The old Smaller choice carries over as 90% for Burmese. Wide or tall characters shrink to fit their keys.
- Use **ကီးဘုတ်အမြင့်** (Keyboard Height) in Keyboard Preferences to adjust the same height from 75% to 150%. The slider saves immediately. Short windows limit the extra height. App settings, tips and privacy text use a centered, readable column on wide iPads.
- Hold **ဝ** for **◌ွ** or slide for **ကျပ်**. With double-tap alternates enabled, tap **ဝ** twice quickly for **◌ွ**.
- Hold **◌ော** and slide to **◌ေါ်**, **◌ော့** or **◌ေါ့**. Try **န** + **◌ဲ့** (hold **◌ါ**) for **နဲ့**, or **ပ** + **◌ြီး** (hold **◌ြ**) for **ပြီး**. Hold **◌ုံ** for **◌ုံး**. Slide on **◌ူ** for **◌ူး** or **◌ူ့**. For kinzi (**င်္**), hold **င** and slide. Hold **အ** for **ဤ**. Use the symbol pages or numpad for arithmetic.
- Open **MBoard → ကီးဘုတ်ဘာသာစကားများ → အပိုအက္ခရာများ** and turn on **ပါဠိနှင့် သက္ကတ အက္ခရာများ** (Pali & Sanskrit) for more long-press choices. Enable Burmese, Ta’ang or Pa’O to use this setting. In 0.7.2 and 0.8.0, find the switch on the MBoard tab. Hold **မ** and slide to **မ္ဖ**, or hold **ရ**, **လ** or **ယ** for Sanskrit characters. For ရေဖ (repha), hold **ရ** and slide to the mark above the dotted circle between **◌ၗ** and **ၑ**, then type the consonant. The setting starts off. You can always stack manually with **◌္**.
- Open **MBoard → ကီးဘုတ်ဘာသာစကားများ** to choose keyboards. **ဗမာ (မြန်မာ)** and **English** start on. Keep just one keyboard for a wider Space key. If you turn off the last one, MBoard restores Burmese.
- In **MBoard → ကီးဘုတ်ဘာသာစကားများ**, enable **ရှမ်း · တႆး**, **မွန် · မန်** or **စကောကရင် · ကညီ**. Hold the globe beside Space to choose an enabled keyboard directly. Hold a letter for more choices. With Word Suggestions on, try **မ → မႂ်ႇသုင်** in Shan, **တ → တ္ၚဲ** in Mon or **တ → တၢ်ဘျုး** in S’gaw Karen. Suggestions work offline.
- Starting in **0.7.1**, you can also enable **အရှေ့ပိုးကရင် · ဖၠုံ** (Eastern Pwo Karen) or **အနောက်ပိုးကရင် · ဖျိၩ့** (Western Pwo Karen) there. Both start off and support typing without dictionary suggestions. In Eastern Pwo, hold **ၯ** for **ၮ**. In Western Pwo, hold **ထ** for **ၦ**.
- Enable **MBoard → ကီးဘုတ်ဘာသာစကားများ → တအာင်း**, then hold the globe and choose **ဟံမ်းတအာင်း**. Space shows the same name. If you had Ta’ang enabled, it stays enabled as a separate keyboard. Tap the fourth key on the top letter row for **◌ဴ**, hold it for **◌ုံ** or slide to **◌ုံး**. Use Shift or a short hold for **ည → ◌ႇ**, **ယ → ◌ႈ**, **◌း → ◌ႏ** and **ႎ → သ**. Slide on those keys for **ဉ**, **ဧ**, **ဏ္ဌ** and **ဿ** respectively. The slides from **◌့** to **◌ႇ** and **◌း** to **◌ႈ** still work. Ta’ang supports typing without dictionary suggestions.
- Enable **MBoard → ကီးဘုတ်ဘာသာစကားများ → ပအိုဝ်ႏ**. Hold the globe and choose **ပအိုဝ်ႏ**. Space shows the same name. If you used Pa’O on Burmese in an earlier version, the new keyboard is already enabled. Tap **ႏ** (third key on the top letter row) and **ꩻ** (last key) to type **နီခွိုꩻပအိုဝ်ႏ**. Hold them for **ဋ** and **၏** respectively. Hold **ရ** and slide to **◌့ႏ**, or hold **ဂ** and slide to **◌ုဲ**. Tap **၊** and **။** for punctuation. Hold **၊** for emoji.
- With **Number Row** off, hold the top Burmese letters to choose **၁–၀**. With it on, Burmese **Shift** shows symbols above the top row of shortcuts, including **ကျပ်** on **ဝ**. English automatic capitals and Caps Lock keep digits; manual one-shot Shift shows symbols.
- Tap **?123** or **?၁၂၃** for numbers and common symbols, including `= % < > [ ] { }`. **÷×** opens more symbols such as `\ | ≤ ≥ ≠ ± … —`. Tap the digit-labeled key to return, or **abc** / **ကခ** for letters.
- Hold **?123** or **?၁၂၃** for the numpad, or tap the **3×3 grid** key on the first symbols page. Tap **!?#** to return to symbols. Switch between **123** and **၁၂၃** without changing your typing language. Hold **00** for three zeros or **ကျပ်** for more currencies.
- With **Word Suggestions** on, type a calculation such as `12+7=` or `၁၂+၇=`. Tap the answer to replace the expression, tap the full equation to append the answer, or press Space to keep typing.
- After an English word, tap Space to see likely next words. You can also tap consecutive suggestions, as in **thank → you → for**. Suggestions and learning start on and work offline. Repeatedly typing or choosing a phrase can bring each next word to the top, including across English and Burmese. Burmese can continue a word without a space or suggest expressions after Space, such as **မနက်ဖြန် → ပြန်တွေ့မယ်**.
- Type `book a t` to see `table`. With Word Learning on, typing a combination like `မနက်ဖြန်သွားမယ်` repeatedly can teach MBoard to suggest the words together without a space.
- Type `good mir` to see `morning` or `hellowrold` to see `hello world`. Tap to correct the word or add missing spaces. Space keeps your spelling.
- Tap a suggestion to complete a word, correct a spelling, or restore a missing apostrophe. The top suggestion appears in the center. Tap a quoted English word to remember its spelling and capitalization on this device. One tap makes it eligible for future suggestions. **Word Suggestions** controls the dictionary bar. Turn off **Word Learning** to keep dictionary suggestions without personal ranking or new learning. Hold a learned suggestion to forget it, or use **Keyboard Options → Clear Learned Words → Clear for All Languages** in the keyboard menu.
- Hold Space and drag left or right to move the cursor by character. Double-tap Space after a word in ordinary text to end the sentence. English adapts punctuation and action keys to the field. Email and URL fields use literal spaces. Numeric fields start on symbols when iOS allows the extension.
- **Emoji Suggestions** starts on with Word Suggestions. Type `ချစ်တယ်` or `thanks` and tap the suggested emoji to add it after the phrase. Turn it off under **MBoard logo → Keyboard Options**.
- Enable **Emoji တန်း (Emoji Row)** below Number Row in **Keyboard Preferences** for one-tap emoji above the toolbar. It starts off. Common choices fill unused spots in the row. If space is tight, the row hides to preserve key sizes.
- Hold the key with the smiley and lift to open emoji. Tap a category icon to browse, or search by name in English or Burmese. Recently Used has eight slots above the fixed categories. Hold an emoji for skin tones. Choosing a search result returns you to typing. Tap **Done** to leave search without inserting anything.
- In Burmese, hold `။` and release for English period `.`. Slide left for comma `,`, then `? ! : ;`. Tap still enters `။`.
- Tap the gear on the MBoard tab to open **Keyboard Preferences**. Changes save immediately. Tap **Close** (×) to return to the keyboard setup screen. The checkmarks show the selected settings for **အင်္ဂလိပ်စာများစာလုံးကြီးနှင့်စခြင်း** (Auto-Capitalization) and **အစားထိုးအက္ခရာများ** (Key Alternatives). The keyboard applies changes when it opens. Choose **ပင်မကီးဘုတ်တွင်ပြပါ** under **အစားထိုးအက္ခရာများ** for a small hint showing the default hold result, such as `ဥ` on `က` or `é` on `e`. Hints start off and apply to all layouts.
- Choose **ဖိထားရန်လိုအပ်ချိန် (Long-press Delay) → တို** (Short, the default), **ပုံမှန်** (Normal) or **ရှည်** (Long) in the app’s **Keyboard Preferences**. A brief hold shows the default alternate. Keep holding to open all choices. The same preference adjusts the emoji shortcut, Space cursor dragging, Delete repeat start and emoji variations.
- Tap **Themes** on the MBoard tab to preview the seven built-in palettes in a sheet. Tap **Close** (×) to return. Tap **+** to create a theme. Pick a background color or tap **Choose Photo** and drag to frame the part you want behind the keys. Turn **Show keycaps** off to keep only the space bar capped. Under **Key label color**, choose **Auto** for automatic contrast, **Light** for white labels, or **Dark** for black labels, then save. The info button beside a saved theme opens its editor. System follows the active field’s appearance. Turn on **Use Theme Behind Toolbar** in Themes to extend the background behind suggestions and toolbar controls for all your themes. The logo and controls adapt to the toolbar background, even when the device uses the opposite appearance.
- In email and website fields, type `me@g` or `git` and tap a domain to complete it. Frequently used addresses appear first. Hold a full saved email address or website name to forget it. Under **MBoard → Keyboard Options → Email & Websites**, turn suggestions or remembering off or clear the saved list. Clear Learned Words also removes remembered addresses.
- Tap the MBoard logo for Language Tools, Saved Text, Emoji, လက်ရေး, Text editing, Customize Toolbar, Keyboard Options, Resize Keyboard, Key Label Size, Themes and Hide Keyboard. Open **Keyboard Options** for Quick Paste, Word Suggestions, Emoji Suggestions, Word Learning, Auto Text Replacement and Clear Learned Words. Emoji search still offers Burmese and English. Closing search returns to the keyboard you were using. Open **Help & Info → Typing Tips** from either tab for Burmese and English examples.
- **Tap Sound** starts off for all layouts. In **Keyboard Preferences → ခလုတ်နှိပ်သံ**, choose **MBoard ခလုတ်နှိပ်သံ** for a soft click even when iOS keyboard sounds are off, or **စနစ်၏ ခလုတ်နှိပ်သံ** to follow the iOS keyboard sound setting. Both require Full Access and respect Silent Mode. Tap **ခလုတ်နှိပ်သံ ဖွင့်နည်း** for setup instructions. Haptic Feedback has its own setting.
  With MBoard sound selected, tap **Soft**, **Normal** (default) or **Strong** under **Tap Sound Volume** to preview and save the level. Reopen the keyboard to hear it while typing.
- On supported iPhones, tap **Full Access Setting ဖွင့်ရန်** in Keyboard Preferences to open Settings, then open MBoard in the **Keyboards** list and turn on **Allow Full Access**. You can choose a feedback mode with permission on or off. In the app’s **Keyboard Preferences**, **ခလုတ်နှိပ်ချိန်တုန်ခါမှု (Haptic Feedback)** defaults to **နှိပ်လိုက်တိုင်း** (Every Keypress), including one light tick when you accept a suggestion. Choose **ဖိ၍ရွေးချိန်တွင်သာ** (Alternates Only) for a tick when the default alternate is ready, or **ပိတ်ထားပါ** (Off) to disable vibration. Typing, suggestions and emoji work with Full Access off. [Full Access and privacy](PRIVACY.md#optional-keyboard-full-access)
- In **Keyboard Preferences → တုန်ခါမှုအား (Haptic Strength)**, tap or drag the slider to preview and save a strength from 10% to 100%. Reset restores 65% (Gentle). Normal carries over as 100%. Reopen the keyboard to use the new strength. Setting Haptic Feedback to Off keeps your strength and silences previews and key taps.

iOS uses its system keyboard in secure fields and in apps that require it.

MBoard also offers complete iOS **Text Replacement** shortcuts as suggestions in either language. Tap the expansion to insert it. Enable the separate **Auto Text Replacement** setting to expand complete, unambiguous shortcuts on Space; it starts off. Immediate Backspace can restore the shortcut, and the next Space keeps that occurrence literal. **Word Suggestions** controls the suggestion bar separately. Both features work without Full Access. Manage shortcuts in iOS Settings; changes are requested when the keyboard reopens, subject to the lexicon iOS supplies. Host fields can truncate expansions to their own length limits.

## MBoard resources

- [Release notes](CHANGELOG.md)
- [Contributing, running tests, and reporting typing issues](CONTRIBUTING.md)
- [Privacy and on-device storage](PRIVACY.md)
- [Support and contact](SUPPORT.md)
- [Product specification](PROJECT_SPEC.md)
- [Security reporting](SECURITY.md)
- [MIT license for MBoard’s original code](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md)
