# MBoard support

Open **Help & Info** below Themes on the MBoard tab or in the MSpeech Lite **…** menu. It includes email support, GitHub Issues, the privacy policy and **Credits and Licenses**.

- For private support, email [eimg@fairwayweb.com](mailto:eimg@fairwayweb.com). In Help & Info, tap the address to compose an email or the copy icon beside it to copy the address.
- For public bug reports and feature requests, use [GitHub Issues](https://github.com/eimg/mboard/issues).

When reporting a bug, include your device model, iOS or iPadOS version, and the app where it happened. Use invented text in typing examples.

To dismiss the keyboard, tap the keyboard with the down arrow on the idle toolbar. When suggestions or a speech message appear, use **MBoard logo → Hide Keyboard**. Both options preserve typed text.

For MSpeech Lite voice notes, check MBoard’s microphone permission and finish any active standalone MSpeech session. Recording notes in the app works without Full Access. If saving fails, copy the transcript before closing the app and try saving again.

To [translate a saved note](README.md#translate-a-saved-note), tap Translate beside Copy. If you see a download prompt, the model setup below also applies to notes. If a translation could not be saved, tap **Retry Save** or copy it before leaving the note. You can still read saved translations after removing the model.

For [Translate on the toolbar](README.md#translate-from-the-toolbar), open **MBoard → Translation** and check for **Ready offline**. If you already downloaded the English model in MSpeech, open updated MSpeech once and check again before downloading 424 MB. Use **Resume Download** after an interruption. **Cancel Download** clears saved progress. The toolbar works without Full Access or a running MSpeech app. On iOS 18 or later, tap the language above the preview and confirm any missing Apple language download. The next preview uses the last successful toolbar language.

When keyboard memory is low, MBoard frees idle resources and retries once. Even a single letter needs enough memory to load the model. If the warning remains, wait a moment and tap **Try Again**. Save your draft before leaving the editor. For toolbar translation, finish dictation and leave the cursor at the end of the draft without selecting text. The toolbar and Triple Back Tap accept up to 2,000 written units (32 KiB, counting each Burmese syllable once) with both apps updated. Older shortcut pairings may still stop at 240. Some editors hide the middle of a selection. Add Below always keeps the original with a blank line before the translation. Replace is disabled when the editor shows the original only in sections. A replacement may be irreversible. MBoard offers Undo only after a verified replacement. Check that the app accepted the complete addition in fields with character limits.

For the [Translate with MBoard shortcut](README.md#translate-with-mspeech), use MBoard and MSpeech 0.4.0 or later and enable Full Access. Check **MSpeech → Menu → Default Translation Language**. The shortcut requires iOS 18 for English and iOS 26 or later for other installed languages. When reporting issues, include the translation method, target language, host app and whether you selected text. Omit private text.

For keyboard voice typing, say whether you used built-in dictation or standalone MSpeech, include the MBoard version (and MSpeech version if used), and describe the Microphone and Full Access settings and any visible error. Mention whether you moved the cursor, typed or reopened the keyboard before insertion. Use an invented phrase and omit personal recordings. See the [dictation setup instructions](README.md#dictate-directly-in-the-keyboard).
