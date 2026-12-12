# MBoard

<img src="Shared/Brand.xcassets/MBoardMark.imageset/Light.png" alt="MBoard icon" width="80" height="80">

MBoard is an offline English and Burmese (မြန်မာ) keyboard for iPhone and iPad. You can switch languages without leaving the keyboard, complete a Burmese word in the middle of an unspaced sentence, and search emoji in either language.

The keyboard and **MSpeech Lite** share one offline Burmese speech model. Dictate into a text field or record a short voice note on the **MSpeech** tab. Tap **Translate** beside the microphone to translate Burmese offline after a one-time model download. Standalone MSpeech also provides continuous dictation and translation shortcuts.

**[Download MBoard on the App Store](https://apps.apple.com/app/id6839504034)** · Requires iOS or iPadOS 16 or later.

**Release candidate 0.4.1 (build 27)** translates Burmese drafts and saved MSpeech Lite notes with one shared offline English model. [Release notes](CHANGELOG.md) · [App Store preparation](APP_STORE.md)

<p>
  <a href="docs/images/iphone/01-burmese-light.png"><img src="docs/images/iphone/01-burmese-light.png" width="30%" alt="MBoard keyboard with Translate beside the microphone"></a>
  <a href="docs/images/iphone/05-translation.png"><img src="docs/images/iphone/05-translation.png" width="30%" alt="English translation preview in the iPhone keyboard"></a>
  <a href="docs/images/iphone/04-voice-notes.png"><img src="docs/images/iphone/04-voice-notes.png" width="30%" alt="MSpeech Lite voice notes"></a>
</p>

<details>
<summary>0.4.1 iPhone and iPad screenshots</summary>

<p>
  <a href="docs/images/iphone/01-burmese-light.png"><img src="docs/images/iphone/01-burmese-light.png" width="30%" alt="Burmese keyboard in system light mode"></a>
  <a href="docs/images/iphone/02-burmese-dark.png"><img src="docs/images/iphone/02-burmese-dark.png" width="30%" alt="Burmese keyboard in system dark mode"></a>
  <a href="docs/images/iphone/03-emoji.png"><img src="docs/images/iphone/03-emoji.png" width="30%" alt="MBoard emoji picker"></a>
  <a href="docs/images/iphone/04-voice-notes.png"><img src="docs/images/iphone/04-voice-notes.png" width="30%" alt="MSpeech Lite voice notes on iPhone"></a>
  <a href="docs/images/iphone/05-translation.png"><img src="docs/images/iphone/05-translation.png" width="30%" alt="Translation preview in the iPhone keyboard"></a>
</p>

<p>iPad</p>
<p>
  <a href="docs/images/ipad/01-burmese-light.png"><img src="docs/images/ipad/01-burmese-light.png" width="31%" alt="Burmese keyboard in system light mode on iPad"></a>
  <a href="docs/images/ipad/02-burmese-dark.png"><img src="docs/images/ipad/02-burmese-dark.png" width="31%" alt="Burmese keyboard in system dark mode on iPad"></a>
  <a href="docs/images/ipad/03-emoji.png"><img src="docs/images/ipad/03-emoji.png" width="31%" alt="MBoard emoji picker on iPad"></a>
  <a href="docs/images/ipad/04-voice-notes.png"><img src="docs/images/ipad/04-voice-notes.png" width="31%" alt="MSpeech Lite voice notes on iPad"></a>
  <a href="docs/images/ipad/05-translation.png"><img src="docs/images/ipad/05-translation.png" width="31%" alt="Translation preview in the iPad keyboard"></a>
</p>
</details>

## MSpeech Lite voice notes

Open the **MSpeech** tab in MBoard and tap the microphone to dictate in Burmese. You can do this before installing the keyboard or granting Full Access. The app opens on the **MBoard** tab at first launch and remembers your last tab after that. Leaving the MSpeech tab or backgrounding the app ends a standalone recording. A pause or a tap stops the recording, with a 20-second limit per note.

Freococo works offline immediately. History cards show up to five lines. Tap **Expand** on a longer note to read and copy the full text. Copy and Share always use the complete selected version. Open a note’s menu to share or delete it. The calendar appears after you have notes on seven distinct days. **MSpeech → More (…) → Clear History** asks for confirmation. Keyboard dictation stays out of this history. Standalone MSpeech keeps its own notes, speech downloads and preferences. Both apps can use the same downloaded English translation model.

MSpeech Lite and the keyboard use the same bundled quantized Freococo model and minimal ONNX Runtime. The app keeps the transcript and discards the audio after recognition. If a shortcut is starting or standalone MSpeech is using the microphone, finish that session before recording a note. Previously saved transcript versions remain readable and selectable. **More (…) → About MSpeech** explains the difference in Burmese and links to the standalone app for additional models and retranscription.

### Translate a saved note

Tap **Translate** beside Copy on a saved note or in the expanded reader. The translation appears below the Burmese transcript. Tap again to hide it. Each text has a five-line preview. If either is longer, **Expand** shows both in full. The translation has its own Copy button. The note’s Copy and Share actions still use the complete selected transcript.

Lite reuses the keyboard’s English model. If it’s missing, tap **Download Model (424 MB)** on the note or in **MBoard → Translation**. On iOS 18 or later, tap the language above the result to choose another target. Apple Translation uses the English result and may ask to download a language pack. If you dismiss the prompt, tap **ပြန်လုပ်ကြည့်မည်** on the note to try again. After setup, translation works offline without installing the keyboard or enabling Full Access.

Lite starts with English and remembers the last successful language choice separately from the keyboard and standalone MSpeech. Each open note keeps its own choice. Lite saves translations with the note by source text and language, including the English result for other languages. Removing the model leaves saved translations available. Deleting the note deletes its translations. If a translation fails to save, you can copy it or tap **Retry Save** without translating again.

### Continuous dictation

For continuous dictation on iOS 18 or later, use the standalone **MSpeech → Dictate with MBoard** shortcut. Allow microphone access and Live Activities for MSpeech and Full Access for the MBoard keyboard. If you created a shortcut using the MBoard action in a development build, replace that action with the MSpeech action and check your Back Tap assignment.

## Enable MBoard

1. Once MBoard is installed, open **Settings → General → Keyboard → Keyboards → Add New Keyboard**.
2. Choose **MBoard**.
3. In a text field, touch and hold the globe 🌐 and choose **MBoard**.

The MBoard tab’s **Keyboard ထည့်ရန်** guide shows keyboard setup, optional Full Access for voice typing, the MSpeech translation shortcut, tap sounds and supported haptics, then the language-switch tip. **iPhone Settings ဖွင့်ရန်** or **iPad Settings ဖွင့်ရန်** opens MBoard’s page in the system Settings app. The ↗ arrow also marks the Full Access link in Keyboard Preferences. Tap outside the practice field or drag the list to hide the keyboard. Open **Help & Info** below Themes on the MBoard tab or from the MSpeech Lite ellipsis menu for the version, Typing Tips, support, privacy policy and credits. On iPhones running iOS 18 or later, **Help & Info** has separate Back Tap guides for dictation and translation. The MBoard gear opens preferences. The MSpeech Lite ellipsis opens the actions menu.

## Dictate directly in the keyboard

You can dictate Burmese without leaving the app where you are typing. This optional feature is disabled by default and requires your explicit choice to enable it in the MBoard app. Microphone permission and Full Access alone do not enable it. You can leave it off and continue typing normally. The speech model ships inside MBoard; no model download, account or MSpeech installation is needed to use this workflow.

1. Open the **MBoard app** and turn on **ကီးဘုတ်တွင် အသံဖြင့် စာရေးရန်** below the keyboard setup instructions. Allow MBoard to use the microphone when iOS asks. The switch starts off.
2. In **Settings → General → Keyboard → Keyboards → MBoard**, turn on **Allow Full Access**.
3. Return to an ordinary text field, select MBoard, tap its toolbar microphone and speak in Burmese. The keyboard stays available, the waveform shows microphone activity and the suggestion strip previews your words.
4. Pause to finish the phrase, or tap the waveform to finish early. Each recording ends after at most 15 seconds. Tap the microphone again for another phrase.

The completed phrase inserts automatically while the original cursor remains unchanged. Typing, moving the cursor or selecting text keeps the result for explicit insertion through **စာထည့်ရန်** for up to two minutes after recognition. Hiding the keyboard stops recording and finishes recognition; the result can survive reopening while the extension process remains alive. Clear any selection before inserting. Starting another phrase replaces the pending result. Turning off direct dictation or Full Access clears it.

After a phrase inserts, tap the blue **Undo** action in the suggestion area to remove that latest phrase once. This works with built-in dictation, Back Tap shortcuts and MSpeech, including with Word Suggestions off. Typing, moving the cursor, closing the keyboard or manually starting another phrase dismisses Undo. With Back Tap, Undo stays available between phrases and after stopping during silence. The next draft or transcription replaces it. It appears only when the host exposes and confirms the full inserted phrase at the unchanged cursor.

Built-in dictation records only when you tap the microphone icon. Enabling the switch or opening the keyboard does not start recording. The microphone closes automatically after detecting the end of your speech (about 1.7 seconds of silence); it stays off until you tap again. Capture and recognition work fully offline with the bundled model. No audio recording is saved or uploaded: audio stays in memory through recognition and is then discarded. Dictated words do not train suggestions. Dictation is unavailable in restricted fields and emoji search. If capture fails, check MBoard’s Microphone permission and Full Access, then retry or use MSpeech. [Dictation privacy](PRIVACY.md#optional-on-demand-keyboard-dictation)

<a id="voice-typing-with-mspeech"></a>

## Companion dictation with MSpeech

MSpeech remains available for continuous Burmese dictation through **Dictate with MBoard**. Its microphone permission is separate from MBoard’s built-in dictation permission. An active MSpeech session or its unclaimed transcript takes precedence over the embedded recognizer. End the companion session and insert its pending result before returning to direct dictation.

1. Allow Microphone access in **MSpeech**, enable its Live Activities, and turn on **Allow Full Access** for MBoard. The MSpeech 0.2.2 shortcut requires iOS 18 or later and MBoard 0.2.2 or later.
2. In **Shortcuts**, add **MSpeech → Dictate with MBoard**. On a compatible iPhone, assign it under **Settings → Accessibility → Touch → Back Tap → Double Tap**. In MBoard, open **Help & Info → Back Tap အသုံးပြု၍ အသံဖြင့်စာရေးနည်း** for the setup guide.
3. Focus a text field, select MBoard and trigger the shortcut. Start speaking when MBoard shows **နားထောင်နေသည်…** or you feel the ready vibration. Pause to insert each phrase, then speak again when the text appears.
4. Trigger the shortcut again to finish and close the microphone, or stop the session from MSpeech’s banner. Two idle minutes also end it.

Finish direct keyboard dictation before triggering the shortcut. It checks that MBoard’s typing keys and an eligible cursor were already active; otherwise the microphone stays off. If you type, move the cursor or reopen the keyboard during a phrase, tap **စာထည့်ရန်** to insert the finished phrase at an eligible cursor with no selection.

Earlier MSpeech builds also offer **MBoard တွင် အသံဖြင့် စာရိုက်ရန်** to start a companion session in the app, compatible with MBoard 0.2.0 or later. Older one-phrase shortcut builds close the microphone after recognition. Standalone MSpeech recordings can still be copied and pasted. [MSpeech dictation guide](https://github.com/eimg/mspeech#voice-typing-with-mboard)

## Read copied text in Burmese

Download the model under **MBoard → Translation** and enable **Allow Full Access** for the keyboard. Copy a message, tap the MBoard logo and choose **Read in Burmese**. You can also hold **Translate** or tap **Translate** in an empty field and choose **Read in Burmese**. If prompted, allow pasting. If iOS withholds the text, tap **Paste** inside the reader.

Read the Burmese translation above the original. Tap the detected language to correct it. Close with **×** to resume typing. English works with the existing model. Other supported languages use Apple Translation on iOS 18 or later and may need a one-time language download.

## Translate from the toolbar

Leave the cursor at the end of your Burmese draft without selecting text. The keyboard translates the whole field. Tap **Translate** beside the microphone. Review the result. **အောက်မှာထည့်ပါ** (Add Below) keeps the original and adds the translation after a blank line. **အစားထိုးပါ** (Replace) removes the original. It stays visible but disabled when the editor cannot show the entire original at once. Both choices work with short, long and multiline translations. The top-right Copy button copies the complete translation, including blank lines, and keeps the preview open without editing your draft. Tap **×** at the top left to close the preview without changing your draft. MBoard offers Undo only for verified replacements. The toolbar works without Full Access, standalone MSpeech or a shortcut. For the Burmese guide, open **ကီးဘုတ်တွင် ဘာသာပြန်ခြင်း** in **MBoard → Translation** or **Help & Info**.

If you already downloaded the English model in MSpeech, open updated MSpeech once to share it. In **MBoard → Translation**, skip the 424 MB download if you see **Ready offline**. The progress bar shows downloaded MB and percent. Pause keeps the partial files in MBoard’s cache. Resume Download continues from the saved bytes when available. Cancel Download discards them. Removing the shared model affects both apps. The keyboard reads the model locally. It never downloads files itself. With Full Access, **Set Up in MBoard** requests the setup screen the next time you open MBoard. You can also navigate there manually.

On iOS 18 or later, tap the language above the preview to choose another supported target. The keyboard starts with English and remembers its last successful target independently of MSpeech’s shortcut preference. Other languages use Apple Translation on the English result. Confirm Download if the language pack is missing. You can also install packs from **MBoard → Translation**.

For an excerpt, first put it in a separate field. Toolbar translation accepts up to 2,000 written units (32 KiB). A Burmese syllable counts once, including its stacked letters and marks. Other text counts by grapheme, including spaces and punctuation. It reads the field in both directions, then translates longer passages in sections. The toolbar and MSpeech shortcut preserve typed line breaks and blank lines in every target language. They translate lines separately, so check meaning across lines. Some editors hide text or report ambiguous cursor positions. If MBoard cannot verify the whole draft, try a shorter excerpt in a separate field. Check the result before sending, especially in fields with length limits. If memory is low, MBoard frees idle resources and retries once. If the warning remains, wait a moment and tap **Try Again**.

## Translate with MSpeech

Use MBoard and standalone MSpeech 0.4.0 or later. Install the English model (424 MB) under **MSpeech → Menu → View Models** and turn on **Allow Full Access** for MBoard. Translation works without microphone permission or Live Activities.

1. In Shortcuts, save **MSpeech → Translate with MBoard**. On a supported iPhone, assign it to **Settings → Accessibility → Touch → Back Tap → Triple Tap**. In MBoard, open **Help & Info → Back Tap နှင့် ဘာသာပြန်စနစ်အသုံးပြုနည်း** for the setup guide.
2. Finish any dictation session. Leave the cursor at the end without selecting text. Update both apps for the same 2,000 written units and 32 KiB limit as the toolbar. Older pairings may still stop at 240 characters.
3. Run the shortcut. Review the translation and choose Add Below, Replace when enabled, or Cancel. Add Below leaves a blank line after the original. Undo restores a verified replacement while the cursor stays in place. Some apps restrict input length or hide the result, which can prevent verification and Undo.

**MSpeech → Menu → Default Translation Language** applies to the shortcut and new note translations in standalone MSpeech. MSpeech Lite keeps its own preference. Last Used starts with English and follows the last successful language choice in a note. Pick a named language to keep it pinned. The translation shortcut requires iOS 18 or later for English. Other targets require iOS 26 or later and installed Apple languages. To download them, translate a saved note into that language in MSpeech. The keyboard shows progress and short Burmese recovery messages in the suggestion strip.

## Typing with MBoard

From left to right, the idle toolbar shows **MBoard Menu**, **Themes**, **Hide Keyboard**, **Translate** and **Dictation**. Tap the keyboard icon with the down arrow to dismiss the keyboard without losing text. Suggestions, calculations, dictation and Undo use the middle space when needed. You can always find **Themes** and **Hide Keyboard** in the logo menu.

- Tap the **abc** or **ကခ** key immediately left of Space to switch languages. A quick left or right swipe on Space also switches languages without inserting text; hold before dragging to move the cursor. Hold a Burmese key for an alternate or slide to choose a compound. Hold an English letter for its accents. To use two quick taps for the default alternate, choose **Double-tap နဲ့ အစားထိုးအက္ခရာရွေး → အသုံးပြုမည်** in Keyboard Preferences, or choose **မြန်မာအတွက်သာအသုံးပြုမည်** to enable it only on the Burmese layout. For example, double-tap **က** for **ဥ**. Pause between taps to repeat the letter, or hold to see more choices. Choose **၁၂၃ ဂဏန်းတန်း → ပင်မကီးဘုတ်တွင်ပြပါ** (Show Number Row) in the MBoard app’s **Keyboard Preferences** for digits in either language. Holding a Myanmar digit enters its ASCII equivalent.
- To have MBoard choose ာ or ါ while typing, open **Keyboard Preferences → ရေးချ (ာ) နှင့် မောက်ချ (ါ) ကို အလိုအလျောက်** and choose **ပြင်ပါ**. The setting starts off. Both vowel keys keep their own forms after ပ္ပ and ဏ္ဍ.
- Choose **ပုံမှန်အတိုင်းထားမည်** (Default) or **ပိုမြှင့်ထားမည်** (Taller) under **ကီးဘုတ်အမြင့်** (Keyboard Height) in the same preferences. Taller adds up to 20% more vertical tapping room without changing letter sizes. Both layout choices apply the next time the keyboard opens. Short windows limit the extra height, and compact landscape keeps the default size. App settings, tips and privacy text use a centered, readable column on wide iPads.
- With **Number Row** on, Burmese **Shift** shows symbols above the top letters’ hold alternatives. English automatic capitals and Caps Lock keep digits; manual one-shot Shift shows symbols.
- Tap **?123** or **?၁၂၃** for numbers and common symbols, including `= % < > [ ] { } \ |`. **÷×** opens more symbols such as `≤ ≥ ≠ ± … —`. Tap the digit-labeled key to return, or **abc** / **ကခ** for letters.
- With **Word Suggestions** on, type a calculation such as `12+7=` or `၁၂+၇=`. Tap the answer to replace the expression, tap the full equation to append the answer, or press Space to keep typing.
- After an English word, tap Space to see likely next words. You can also tap consecutive suggestions, as in **thank → you → for**. Predictions work offline from first use. Burmese offers a few familiar continuations after a typed space, such as **မနက်ဖြန် → ပြန်တွေ့မယ်**.
- Tap a suggestion to complete a word, correct a spelling, or restore a missing apostrophe. The top suggestion appears in the center. Tap a quoted English word to remember its spelling and capitalization on this device. One tap makes it eligible for future suggestions. **Word Suggestions** controls suggestions and new learning. Hold a learned suggestion to forget it, or use **Clear Learned Words → Clear for Both Languages** in the keyboard menu.
- Hold Space and drag left or right to move the cursor by character. Double-tap Space after a word in ordinary text to end the sentence. English adapts punctuation and action keys to the field. Email and URL fields use literal spaces. Numeric fields start on symbols when iOS allows the extension.
- Hold the punctuation key with the smiley and lift to open emoji. Tap a category icon to browse, or search by name in English or Burmese. Recently Used has eight slots above the fixed categories. Hold an emoji for skin tones. Tap **Done** in search to return to typing.
- In Burmese, hold `။` and release for English period `.`. Slide left for comma `,`, then `? ! : ;`. Tap still enters `။`.
- Tap the gear on the MBoard tab to open **Keyboard Preferences**. Changes save immediately. Tap **Close** (×) to return to the keyboard setup screen. The checkmarks show the selected settings for **အင်္ဂလိပ်စာများစာလုံးကြီးနှင့်စခြင်း** (Auto-Capitalization) and **အစားထိုးအက္ခရာများ** (Key Alternatives). The keyboard applies changes when it opens. Choose **ပင်မကီးဘုတ်တွင်ပြပါ** under **အစားထိုးအက္ခရာများ** for a small hint showing the default hold result, such as `ဥ` on `က` or `é` on `e`. Hints start off and apply to both languages.
- Choose **ဖိထားရန်လိုအပ်ချိန် (Long-press Delay) → တို** (Short, the default), **ပုံမှန်** (Normal) or **ရှည်** (Long) in the app’s **Keyboard Preferences**. A brief hold shows the default alternate. Keep holding to open all choices. The same preference adjusts the emoji shortcut, Space cursor dragging, Delete repeat start and emoji variations.
- Tap **Themes** on the MBoard tab to preview the seven built-in palettes in a sheet. Tap **Close** (×) to return. Tap **+** to create a theme. Pick a background color or tap **Choose Photo** and drag to frame the part you want behind the keys. Turn **Show keycaps** off to keep only the space bar capped. Under **Key label color**, choose **Auto** for automatic contrast, **Light** for white labels, or **Dark** for black labels, then save. The info button beside a saved theme opens its editor. System follows the active field’s appearance. Turn on **Use Theme Behind Toolbar** in Themes to extend the background behind suggestions and toolbar controls for all your themes. The logo and controls adapt to the toolbar background, even when the device uses the opposite appearance.
- Tap the MBoard logo for Read in Burmese, Themes, English Keyboard, Word Suggestions, Auto Text Replacement, Clear Learned Words and Hide Keyboard. Turning off **English Keyboard** selects Burmese and widens Space for typing. Emoji search still offers both languages and remembers its own selection while English Keyboard is off. Open **Help & Info → Typing Tips** from either tab for Burmese and English examples.
- **Tap Sound** starts off for both languages. To hear an iOS keyboard click, choose **Keyboard Preferences → ခလုတ်နှိပ်သံ → ဖွင့်ထားမည်**. Tap **ခလုတ်နှိပ်သံ ဖွင့်နည်း** in the same section for a Burmese guide to enabling MBoard’s Full Access and the system keyboard sound on your iPhone or iPad. Haptic Feedback has its own setting.
- On supported iPhones, tap **Full Access Setting ဖွင့်ရန်** in Keyboard Preferences to open Settings, then open MBoard in the **Keyboards** list and turn on **Allow Full Access**. You can choose a feedback mode with permission on or off. In the app’s **Keyboard Preferences**, **ခလုတ်နှိပ်ချိန်တုန်ခါမှု (Haptic Feedback)** defaults to **နှိပ်လိုက်တိုင်း** (Every Keypress), including one light tick when you accept a suggestion. Choose **ဖိ၍ရွေးချိန်တွင်သာ** (Alternates Only) for a tick when the default alternate is ready, or **ပိတ်ထားပါ** (Off) to disable vibration. Typing, suggestions and emoji work with Full Access off. [Full Access and privacy](PRIVACY.md#optional-full-access-for-haptic-feedback)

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
