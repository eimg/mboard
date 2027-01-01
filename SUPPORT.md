# MBoard support

For Android, see [MBoard for Android support](https://eimg.github.io/mboard/android/).

## iPhone and iPad

Open **Help & Info** below **ကီးဘုတ် ထည့်သွင်းနည်း** on the MBoard tab or in the MSpeech Lite **…** menu. It includes email support, GitHub Issues, the privacy policy and **Credits and Licenses**.

- For private support, email [eimg@fairwayweb.com](mailto:eimg@fairwayweb.com). In Help & Info, tap the address to compose an email or the copy icon beside it to copy the address.
- For public bug reports and feature requests, use [GitHub Issues](https://github.com/eimg/mboard/issues).

When reporting a bug, include your device model, iOS or iPadOS version, and the app where it happened. Use invented text in typing examples.

To dismiss the keyboard, tap the keyboard with the down arrow on the idle toolbar. When suggestions or a speech message appear, use **MBoard logo → Hide Keyboard**. Both options preserve typed text.

Choose your keyboards in **MBoard → ကီးဘုတ်ဘာသာစကားများ**. With one keyboard enabled, Space widens and the globe disappears. Turning off the last keyboard restores Burmese. In 0.7.2 and 0.8.0, the language page is called **တိုင်းရင်းသားဘာသာစကားများ**. **တအာင်း** and **ပအိုဝ်ႏ** now have separate keyboards. If either was already enabled, hold the globe and choose **ဟံမ်းတအာင်း** or **ပအိုဝ်ႏ**. In 0.7.0 and 0.7.1, find regional layouts in **Keyboard Preferences**. Hold the globe beside Space to choose a layout. Swipe left on Space for the next one and right for the previous one. To move the cursor, hold Space before dragging.

From 0.9.0, type `thanks` or `ချစ်တယ်` and tap the suggested emoji. To hide these suggestions, turn off **Emoji Suggestions** under **Keyboard Options** on iOS or **Keyboard Preferences** on Android. Word Suggestions must be on to change this setting.

From 0.8.0, enable **Emoji တန်း (Emoji Row)** below Number Row in Keyboard Preferences. If there is too little room, the keyboard hides the row to keep the keys usable.

To remove a saved email address or website, hold the full suggestion and choose **Forget This Suggestion**. Open **MBoard logo → Keyboard Options → Email & Websites** to clear all addresses or turn off remembering. Common domains remain available until you turn off **Email & URL Suggestions**.

For optional online dictation, open **MBoard → Pro**. If Apple verification is temporarily unavailable, tap **Try Again**. If a registration attempt expires, try enabling Pro again. If your iPhone, iPad or Android device still cannot be verified, tap **Request Invite Code** and keep the suggested email subject. Tell support which step failed. An ordinary invitation may still require verification. Support can check whether a recovery code is available. Never send your API key or invitation code.

**BYOK** works without Apple or Android device verification. MBoard first registers your installation. If that step fails, retry before changing your key. **Test Connection** checks credentials and model lists without sending audio or text. Actual requests can still require additional permissions or credit.

| Keyboard or setup notice | What to do |
| --- | --- |
| Voice Model or Text Model | Open **Pro → BYOK** and change the indicated model. If the list is empty, check provider access or try another provider. |
| Key access or balance | Check your provider’s API permissions, billing and usage limits. If MBoard cannot read the saved key on this device, unlock it and try again before re-entering the key. |
| Model list failed to refresh | Your saved choices remain visible. Tap **Retry** when online. |
| Pro limit | Check the balance and reset time in **Pro**. You can keep using offline dictation. |

Hold a marked mic until **Offline** appears, then release to dictate offline once. In **Language Tools**, tap **Pro Mode** to use Offline for that session. Turn Pro off for offline use by default.

Tap the bookmark to open Saved Text. Hold a card and choose **Preview** to check the full text before inserting it. Open **MBoard logo → Saved Text** when suggestions hide it. With Full Access off, add or edit entries in **MBoard → သိမ်းထားသောစာများ** (in 0.7.0 and 0.7.1, **Keyboard Preferences → Saved Text**). Turn off **MBoard logo → Keyboard Options → Quick Paste** to hide the temporary Paste button. Undo appears only when MBoard can verify the insertion.

For MSpeech Lite voice notes, check MBoard’s microphone permission and end any active dictation shortcut. Recording notes in the app works without Full Access. If saving fails, copy the transcript before closing the app and try saving again.

In 0.9.1, tap the magnifying glass on the **MSpeech** tab to search saved transcripts across all pages. Try a short phrase from the original note. Clear the date and **Continuous Notes Only** filters to widen the search. Turn off **With recording** to include notes whose audio has expired.

To [translate a saved note](README.md#translate-a-saved-note), tap Translate beside Copy. If you see a download prompt, the model setup below also applies to notes. If a translation could not be saved, tap **Retry Save** or copy it before leaving the note. You can still read saved translations after removing the model.

For [offline translation on the toolbar](README.md#translate-from-the-toolbar), open **MBoard → Offline Tools → Translation** and check for **Ready offline**. MBoard and MSpeech share the installed model. The 266 MB download needs about 690 MB of free space during installation. The installed model uses 424 MB. Use **Resume Download** after an interruption. **Cancel Download** clears saved progress. Offline translation of a typed draft works without Full Access or a running MSpeech app. Pro Mode translates online and skips the model download. On iOS 18 or later, tap the language below the preview and confirm any missing Apple language download. The next preview uses the last successful toolbar language.

For copied text, choose **Read in Burmese** from the logo menu or add it through **Customize Toolbar**. Tap **အသံထွက်ဖတ်ပြပါ** to hear the Burmese result. To hear a draft or pasted text in its original language, use **Read Aloud**. It works without the translation model.

For a single longer note, tap **∞** in MSpeech Lite. The timer counts only active recording time. Tap the down arrow to catch up after scrolling back. Tap the red Stop button and allow time for recognition to finish. Use **Details** to search the note and hold a paragraph to correct it. The regular microphone finishes a quick note when you pause speaking or leave MSpeech.

New quick and continuous notes keep their original audio on this device by default. In **MSpeech → Menu (…) → Original Recordings**, choose **Off**, **7 days**, **30 days** or **Until I delete them** for future notes. Existing recordings keep their original expiry dates. Delete a single recording from the note menu or all recordings in settings without removing text or translations. Deleting a note also removes its audio.

Tap the waveform to play the original, adjust the speed or seek. In **Details**, tap a timed paragraph to listen from there. **Play Original** also works while editing. Notes without recordings offer **Read Aloud**. Close an inline translation with × or use the translate icon with the left chevron to return to the original in long notes.

If a call or audio change interrupts a note, reopen MSpeech and check the recovered text. Speech since the last saved section may be missing. If saving fails, copy the text somewhere safe and retry after freeing storage. **Discard Unfinished Recording** permanently deletes an unreadable recording. It leaves saved notes intact.

If **Htet Myat** was included in your previous version, download it once in **MBoard → Offline Tools → အသံထွက်ဖတ်ပြခြင်း**. All four samples play offline. The first voice you download is selected automatically and works offline without microphone permission. If you copy something else while Paste is loading, tap Paste again.

If **Read Aloud** says “Couldn’t play speech,” check the selected voice and audio output, then try a short sample at **1×**. If it happens again, tell support your device, OS and MBoard versions, the voice and speed, and whether it happened in the keyboard or MSpeech Lite. Mention any pause, speed change or headphone disconnect. Keep private text and recordings out of the report.

When keyboard memory is low, MBoard frees idle resources and retries once. Even a single letter needs enough memory to load the model. If the warning remains, wait a moment and tap **Try Again**. Save your draft before leaving the editor. For toolbar translation, finish dictation and leave the cursor at the end of the draft without selecting text. The toolbar and Triple Back Tap accept up to 2,000 written units (32 KiB, counting each Burmese syllable once). Some editors hide the middle of a selection. Add Below always keeps the original with a blank line before the translation. Replace is disabled when the editor shows the original only in sections. A replacement may be irreversible. MBoard offers Undo only after a verified replacement. Check that the app accepted the complete addition in fields with character limits.

For [MBoard shortcuts](README.md#update-an-existing-shortcut), enable Full Access on iOS or iPadOS 18 or later. If Back Tap stopped working, replace the old MSpeech action in each saved shortcut. For dictation, allow Microphone and Live Activities for MBoard. For translation, check **MBoard → Offline Tools → Translation** and choose the language in the keyboard preview.

For keyboard voice typing, say whether you used built-in dictation or Dictate with MBoard, include the MBoard version, and describe the Microphone and Full Access settings and any visible error. Mention whether you moved the cursor, typed or reopened the keyboard before insertion. Use an invented phrase and omit personal recordings. See the [dictation setup instructions](README.md#dictate-directly-in-the-keyboard).
