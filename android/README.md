# MBoard for Android • မြန်မာ / English

MBoard is a native system keyboard with a launcher, practice field, MSpeech Lite and an offline translator. It supports Android 8.0+ on **arm64-v8a** and **x86_64**. Typing, suggestions, emoji, Burmese speech recognition and four voice samples are in the APK. The optional 266 MB translation model downloads from GitHub. Allow about 690 MB of free space for installation. The installed model uses 424 MB. No account is required. Internet access supports model downloads and Google ML Kit, which sends usage and diagnostic metrics. Offline translation runs on the device. Optional Pro translation sends the requested draft for online processing.

### Install or update MBoard

[**Get MBoard on Google Play**](https://play.google.com/store/apps/details?id=org.eimg.mboard) for automatic updates. Without Play access, [download MBoard.apk](https://github.com/eimg/mboard/releases/latest/download/MBoard.apk) and open it on your device. [Release notes and SHA-256 checksum](https://github.com/eimg/mboard/releases/latest)

**Keep your existing installation.** Open the official APK and choose **Update** to keep your notes, saved audio and settings. If you prefer Play, open the listing and tap **Update** when offered. If Android reports a conflict or asks you to uninstall, stop and [contact support](https://eimg.github.io/mboard/android/). Uninstalling erases local data.

The 0.8.6 candidate uses build 29. The previous 0.8.5 draft used build 28. Google Play released 0.8.0 as build 27. The published Android 0.7.2 release uses build 22. The 0.7.1 Play bundle uses build 19 and the standalone APK uses build 20. Google Play can update a standalone installation when a higher version code is available for your device and account.

If you used the built-in Htet Myat voice, download it once after updating. Existing voice downloads and saved audio remain available.

## MBoard Pro

Open **MBoard → Pro**. The bottom row opens **Pro Guide**. Turn on **MBoard Pro**, review what gets sent and tap **Enable Pro**. If automatic activation fails device verification or access is restricted, enter an **Invite Code** when prompted. Choose **Request Invite Code** to email MBoard privately or **Use Your Own API Key** to set up BYOK.

In **Pro → Writing Preferences**, edit the instructions for Suggest Replies, Refine and Translate on one screen. Tap **Save** to apply all your changes. For example, ask Suggest Replies to use ကျွန်မ or Translate to use conversational Burmese. Preferences are stored on your device. When you use a Pro tool, MBoard sends its matching preference with the draft to your writing model. Clear the text and tap **Save** to restore the default.

To use your own key, open **BYOK**, choose OpenRouter, Hugging Face, OpenAI or Google Gemini, enter a matching inference key and tap **Test Connection**. MBoard registers your installation’s public signing key and passes your API key securely through its server to the provider. BYOK needs no Invite Code or hardware verification. Testing leaves your current setup unchanged. Choose a voice and text model for that key. Search by name or model ID. Read the provider notice before turning on **Use BYOK**. If microphone access is denied, tap **Open Settings**, grant access and switch **Use BYOK** on again. Your entries stay in the open form through rotation. This applies your provider’s data policies, including when replacing a previously saved zero-retention setup. Your phone stores the key securely. MBoard’s server never stores it. Your provider may charge for online use and may retain requests. Model availability and Burmese accuracy vary. For Hugging Face, use a fine-grained token with permission to call Inference Providers.

You can change the setup while Pro is on. Reopen **BYOK** to see your saved models immediately. MBoard refreshes the choices in the background using the saved key. Model changes save automatically without switching billing. Older zero-retention setups ask for confirmation before changing policies. Turning **Use BYOK** off keeps the key. **Delete Key** removes it from this device. Check your daily percentage or available BYOK key budget below the Pro switch. Only OpenRouter reports a BYOK balance here. MBoard shows the smaller of the available key balance and effective budget. An unknown balance does not mean zero. Tap refresh or reopen Pro for an updated reading.

Run `./gradlew :app:testDebugUnitTest --tests '*ProSetupTest' --tests '*PolicyTest'` for saving multiple writing preferences together, Burmese counting, raw input limits and confirmed reset, automatic and restricted enrollment, private Invite Code requests after failed verification, BYOK setup without attestation, delayed replies and permission results after reactivation, keeping the tested key and model selection after microphone denial, failed validation, exact-fit and oversized keyboard entries for keys and invitation codes, pasting over a masked key, switching with Pro on, searching model names and IDs, automatically saving model changes, showing saved choices offline and retrying, clearing keys and rejecting queued actions on provider change, confirmed deletion across open setup screens, a late catalog reply during interrupted deletion, missing encrypted storage, interrupted profile writes, legacy switch isolation, restoring only previously active invitation access, quota balances and reset selection. Run `KeyboardTest.proDictatesInlineAndMovingOrTypingStopsItBeforeUpload` and `KeyboardTest.proWorkspacePastesLocallyAndPrivateFieldsKeepOfflineDictation` to check that reactivation or changing billing sources discards pending audio. On a disposable Android 11+ phone emulator in portrait, run `bash ci/smoke.sh byok` with the debug and test APKs built as below. It uses synthetic responses to check provider selection and key clearing in the bottom sheet, then verifies that model search fits above the keyboard, survives rotation and returns the choice to the tested form. Check TalkBack, large type, permission denial, refresh cancellation and offline recovery with synthetic responses. Verify ciphertext only under no-backup storage and removal after deletion. Keep live keys out of tests.

### Free Pro access

MBoard Pro adds optional online tools. On a supported device, choose **MBoard → Pro**, turn on **MBoard Pro** and tap **Enable Pro**. Allow microphone access. Turning Pro off keeps your device registration. Turning it back on checks access over the internet. If your registration has ended, confirm again and enter an Invite Code if prompted. The official Play app and the Play-signed direct APK verify automatically using Android hardware key attestation. Automatic access and ordinary invitations require a supported Google-rooted hardware proof. Phones with an unlocked bootloader that report Android’s ORANGE boot state can use the same activation steps. These installations share an additional daily spending limit. If verification fails, support can issue a limited recovery code for the same Invite Code field. Existing development pins remain restricted to their approved keys. Ordinary typing and the standard microphone continue to work offline.

Run `PolicyTest` to check the challenge binding and `VisualTest.setupAndPalettes` to check that opening setup requires no code. Run `AppearanceTest.existingKeyboardSelectionOffersProOnce` for upgrades and dismissal. Run `ProSetupTest` for eligibility, the onboarding shortcut, consent, automatic activation, restricted access, keyboard dismissal, returning users, microphone denial, retry, registration loss and disabling during a status check. Test initial enrollment on a supported device using a Play-signed build. A debug build cannot substitute for release verification.

### Using Pro in the keyboard

A small dot in your theme color marks the toolbar mic when dictation is online. Tap the mic to dictate a phrase online at the cursor. Lighter text shows a temporary on-device preview. If Pro is slow or the connection fails, tap the **Offline** result when available to insert it instead. In Language Tools, a connection failure stops dictation and adds any speech recovered offline to the draft for review. Hold the microphone until **Offline** appears, then release for offline dictation. In **Language Tools**, tap **Pro Mode** to use Offline for that session. Choose **∞** for continuous dictation, the microphone for a single phrase, or the speaking head to give an instruction. **Paste** previews text locally. Use the wand for tone and the translate icon for languages, then confirm with the checkmark. Close the panel to discard its history.

In Pro Mode, tap **More → Suggest Replies** to send the visible preview to the writing model for three suggestions. Tap **Auto** beside the person icon to choose who you’re replying to and get fresh suggestions. Regenerate keeps that choice. A new paste resets it. Choose a reply to preview it. Tap the checkmark to insert it or review changes to the original draft. You control when to send the message.

Add **Suggest Replies** in **Customize Toolbar** for faster access. With an empty field, copy an incoming message and tap **Paste & Suggest** to send it to the writing model. Choose a reply to insert it. With text already in the field, the shortcut sends the whole draft. Choosing a reply replaces a verified short draft when both texts fit the 200-unit limit. Longer drafts and replies open for review.

In either mode, choose **More → Restore Original Draft** to return to the text you started with. This changes only the preview. Tap **Undo** to bring back the previous version.

## Keyboard tools

- Hold **◌ော** and slide to **◌ေါ်**, **◌ော့** or **◌ေါ့**. Try **န** + **◌ဲ့** (hold **◌ါ**) for **နဲ့**, or **ပ** + **◌ြီး** (hold **◌ြ**) for **ပြီး**. Hold **◌ုံ** for **◌ုံး**. Slide on **◌ူ** for **◌ူး** or **◌ူ့**. For kinzi (**င်္**), hold **င** and slide. Hold **အ** for **ဤ**. Use the symbol pages or numpad for arithmetic.
- In **0.8.6**, open **MBoard → ကီးဘုတ်ဘာသာစကားများ → အပိုအက္ခရာများ** and turn on **ပါဠိနှင့် သက္ကတ အက္ခရာများ** (Pali & Sanskrit) for more long-press choices. Enable Burmese, Ta’ang or Pa’O to use this setting. In 0.7.2 and 0.8.0, find the switch on the MBoard tab. Hold **မ** and slide to **မ္ဖ**, or hold **ရ**, **လ** or **ယ** for Sanskrit characters. For ရေဖ (repha), hold **ရ** and slide to the mark above the dotted circle between **◌ၗ** and **ၑ**, then type the consonant. The setting starts off. You can always stack manually with **◌္**.
- In **0.8.6**, open **MBoard → ကီးဘုတ်ဘာသာစကားများ** to choose keyboards. **ဗမာ (မြန်မာ)** and **English** start on. Keep just one keyboard for a wider Space key. If you turn off the last one, MBoard restores Burmese.
- In **MBoard → ကီးဘုတ်ဘာသာစကားများ**, enable **ရှမ်း · တႆး**, **မွန် · မန်** or **စကောကရင် · ကညီ**. Hold the globe beside Space to choose an enabled keyboard directly. Hold a letter for more choices. With Word Suggestions on, try **မ → မႂ်ႇသုင်** in Shan, **တ → တ္ၚဲ** in Mon or **တ → တၢ်ဘျုး** in S’gaw Karen. Suggestions work offline.
- Starting in **0.7.1**, you can also enable **အရှေ့ပိုးကရင် · ဖၠုံ** (Eastern Pwo Karen) or **အနောက်ပိုးကရင် · ဖျိၩ့** (Western Pwo Karen) there. Both start off and support typing without dictionary suggestions. In Eastern Pwo, hold **ၯ** for **ၮ**. In Western Pwo, hold **ထ** for **ၦ**.
- In **0.8.6**, enable **MBoard → ကီးဘုတ်ဘာသာစကားများ → တအာင်း**, then hold the globe and choose **ဟံမ်းတအာင်း**. Space shows the same name. If you had Ta’ang enabled, it stays enabled as a separate keyboard. Tap the fourth key on the top letter row for **◌ဴ**, hold it for **◌ုံ** or slide to **◌ုံး**. Use Shift or a short hold for **ည → ◌ႇ**, **ယ → ◌ႈ**, **◌း → ◌ႏ** and **ႎ → သ**. Slide on those keys for **ဉ**, **ဧ**, **ဏ္ဌ** and **ဿ** respectively. The slides from **◌့** to **◌ႇ** and **◌း** to **◌ႈ** still work. Ta’ang supports typing without dictionary suggestions.
- In **0.8.6**, enable **MBoard → ကီးဘုတ်ဘာသာစကားများ → ပအိုဝ်ႏ**. Hold the globe and choose **ပအိုဝ်ႏ**. Space shows the same name. If you used Pa’O on Burmese in an earlier version, the new keyboard is already enabled. Tap **ႏ** (third key on the top letter row) and **ꩻ** (last key) to type **နီခွိုꩻပအိုဝ်ႏ**. Hold them for **ဋ** and **၏** respectively. Hold **ရ** and slide to **◌့ႏ**, or hold **ဂ** and slide to **◌ုဲ**. Tap **၊** and **။** for punctuation. Hold **၊** for emoji.
- Touch a character to see it above your finger. Hold to see its alternate. Command keys and sensitive fields skip character previews.
- **Keyboard Preferences → တုန်ခါမှုအား (Haptic Strength)** uses the Android system tap by default. Turn on custom strength and drag the slider to preview and save 10–100%. Phones with fixed vibration strength adjust pulse duration instead. Reset restores System. Haptic Feedback controls when the keyboard vibrates.
- **Keyboard Preferences → ခလုတ်နှိပ်သံ** offers Off (default), System and MBoard. System follows Android Touch sounds. MBoard works with Touch sounds off. Tap **Tap Sound Volume** to preview and save Soft, Normal (default) or Strong. Silent, vibrate and muted system audio still silence the click.

- Starting in 0.7.1, hold a toolbar shortcut or choose **MBoard → Customize Toolbar**. Select a position or **+**, then choose a tool. Pick a tool already on the row to swap positions. Tap the trash icon to remove it. Changes save immediately. The logo and microphone stay fixed. Tap the left chevron beside Paste or Undo to show your shortcuts. Closing a tool can bring back Undo if the edit is still available. Use the logo menu to add buttons again or reset the layout.
- The default **Refine** wand opens a style picker in Pro. Choose a style to rewrite the draft, or tap Back to see the draft without sending it. Swipe left or tap the page dots for nine more styles. Hold any shortcut to customize the toolbar. **Translate** immediately uses the suggested language, sending the verified draft online in Pro Mode. **Read Aloud** starts playback. With an empty field, these shortcuts and Refine briefly suggest typing first. Open **Language Tools** to paste or dictate. **Voice Instruction** starts recording so you can describe an edit or ask for new text in an empty field. Refine, Voice Instruction and Suggest Replies stay dimmed offline.
- **For short messages**, use Translate, Refine or Voice Instruction directly from the toolbar. Leave the cursor at the end without selecting text. MBoard automatically replaces the whole draft when it can verify the original and both the draft and result are at most 200 written units each. Voice Instruction can also insert a short result into an empty field. Longer texts and drafts that cannot be safely replaced open for review. Check the result before sending. Tap **Undo** when available to restore the original. For a preview every time, open **Language Tools** first.
- By default on a wide docked tablet, the idle toolbar includes the လက်ရေး pen. Suggestions take its place while you type. Hold Space and drag to move the cursor.
- Tap the MBoard logo and choose **လက်ရေး** (Handwriting). Wide docked tablets also show a **pen** on the idle toolbar. When there is room, the editing buttons move to the right to give you a taller writing area. Download the Burmese model once (about 12 MB). Write a word with a finger or stylus, then tap a suggestion to insert it. The same model can recognize some English words. Use Space between words. After choosing a word or clearing the pad, tap **↵** to start a new line without leaving handwriting. Some apps show an action such as Send or Search instead. Undo erases a stroke. Hold Backspace to remove strokes, then text when the pad is empty. Tap the top-left Back arrow to return to typing.
- **MBoard → Offline Tools → လက်ရေး** lets you download or remove the model. Handwriting works offline after setup. Strokes stay in memory while the pad is open. Google ML Kit may receive diagnostics and usage data.

- Hold **?123** for the numpad or tap the **3×3 grid** key on the first symbols page. Tap **!?#** to return to symbols. Switch between **123** and **၁၂၃** without changing the letter keyboard. Hold **00** for three zeros or **ကျပ်** for more currencies.
- Tap the MBoard logo → **Floating keyboard**. Drag the bottom bar to move the keyboard. Tap the bar or choose **Resize keyboard**, then drag a corner. The keyboard fades after three seconds of inactivity. Your first tap still types. To dock, tap the keyboard icon by the bar or drag the bar to the bottom edge. Floating size and position are remembered separately from docked height.
- While docked, tap the MBoard logo → **Resize keyboard**. Choose **Lift** for space below the keys or **Height** for taller keys. Reduce **Width** to move the keys left or right with **Align**. You can also drag the preview. **Reset** restores standard height, full width and no gap. **Cancel** discards changes and **Done** saves. Portrait and landscape remember their own positions. Height applies to both. Short windows may limit the gap.
- Choose **Key label size** from the logo menu to preview lettering for the current language. Keyboard Preferences has separate Burmese and English sliders. Both default to 100%. You can adjust each from 75% up to the largest size that fits typical letters, capped at 150%. The limit can change with keyboard height, key width or alternate hints. A smaller window keeps your preferred size for when more room is available. Reset restores the selected language to 100%. The old Smaller choice carries over as 85% for Burmese. Large characters shrink to fit the keys.
- Open **MBoard → Offline Tools → အသံထွက်ဖတ်ပြခြင်း**. Tap ▶ to hear an offline sample of each voice. Download Htet Myat (recommended), Shoon, Thazin or Ko Banyar (about 58 MB each). The first download selects that voice for offline reading. Tap another installed name to switch. Use **⋯ → Remove Voice** to free space. Removing the selected voice switches to another installed voice or returns to setup. With more than one voice installed, hold the speaker in Language Tools and tap the voice name to switch. The same voice reads Burmese translations. [Nara Mini v1](https://huggingface.co/YeeNyunn/nara-mini-v1) by Nara contributors, [optimized for MBoard](https://github.com/eimg/mboard/releases/tag/voices-v1).
- Open **Language Tools** from the toolbar or logo menu and tap the speaker. On wide tablets the toolbar stays available beside suggestions. On smaller keyboards tap the left chevron beside the microphone to show it. Check your draft, or tap the clipboard icon to replace the preview. The preview accepts up to 5,000 written units offline or 10,000 in Pro, both up to 128 KiB. Pro can send up to 10,000 Unicode code points per draft and record a single phrase for up to 60 seconds. Offline translation accepts up to 2,000 and 32 KiB. Each Burmese stack counts once. Hold the speaker to choose a voice or speed, or to save audio without playing it. On devices with enough free memory, the keyboard prepares the first sentence silently and keeps completed audio for quick replay while the controls are open. Your draft stays unchanged.
- **Quick Paste** is on by default. A clipboard button appears beside the bookmark for up to a minute after copying. If you copy while the keyboard is visible and Clipboard history captures the text, the button previews it for up to ten seconds. Tap it to paste up to 16,384 UTF-16 units without formatting. Quick Paste and history use the caption when copied with a link or image. They also accept standalone HTTP and HTTPS links. If Quick Paste is unavailable, hold the text field and choose **Paste** or try **MBoard → Text editing → Paste**. The receiving app controls what it accepts. When the curved arrow appears, tap it to undo. Tap the bookmark to choose a recent copy or saved item. Use Android Back to dismiss the keyboard. Quick Paste skips sensitive clips and private fields. Typing dismisses it. Turn it off from the logo menu or Keyboard Preferences.
- Tap the bookmark on the keyboard or choose **Saved Text** in the logo menu to insert a reusable reply, address or link. When **Undo** appears in the header, tap it to reverse the latest insertion. Hold a row to preview, pin, edit or delete it. Tap the clipboard icon to review a copy before saving it. Use **Manage** or open **MBoard → သိမ်းထားသောစာများ** to add or reorder entries.
- **Keyboard Preferences → Clipboard history** is on by default. Copy text in any app and tap the keyboard bookmark to see **Recently copied** above saved items. Formatted copies keep their text and line breaks. History and Saved Text each accept up to 4,096 UTF-16 units per item. MBoard keeps up to 10 distinct copies in memory for up to an hour, even with the keyboard hidden. It skips private fields and copies marked sensitive, but other apps may leave secrets unmarked. Copies can be missed if Android stops the keyboard service. Hold a recent row to save or delete it. Turning history off clears recent copies and keeps saved entries. Quick Paste works independently.

## First five minutes

1. Open MBoard, tap **Enable MBoard**, return from Android settings and tap **Choose keyboard**. Keep another keyboard available. Android issues its standard keyboard warning. If you haven’t used Pro, you may see **Try MBoard Pro** below practice after setup or an update. Tap it to review activation or choose **Not Now**. Either choice dismisses the card permanently on this installation. Pro stays available in the header.
2. Tap the practice field. Try ေ then က for ကေ. Tap the globe beside Space or swipe left on Space for the next layout. Swipe right for the previous one. Hold the globe to choose a layout or switch to another keyboard app above the divider. Slide and release or tap a row. On a long list, pause at the top or bottom edge while dragging to scroll. Hold a key to preview the first alternate. Keep holding, then slide across or up in the popup and lift. Hold `၊` or `,` and lift for emoji. Hold Space and drag for cursor movement.
3. Try `helo`, `how are `, `မနက်ဖြန် ` and `၃×4=`. Tap a suggestion to insert it and keep typing. Tap the MBoard logo for **Keyboard tools**, including text editing, suggestion and replacement switches, themes and preferences. In **Text editing**, tap Select and use the arrows to highlight text. Double arrows move by word. Tap Deselect to keep the cursor at the active end. Word boundaries and Undo/Redo depend on the app. The idle toolbar also has Saved Text, Language Tools and the microphone. On phones, the default Hide keyboard button sits beside the bookmark, Paste or Undo. When suggestions are showing, tap the left chevron first. Android navigation also works. English capitals follow editor flags. Suggestions and on-device learning default to on. Existing choices are preserved. To disable learning, open **Keyboard Preferences → စာလုံးမှတ်သားမှုနှင့် မှတ်တမ်း**. Automatic replacement starts off.
4. Open **MSpeech** and tap the microphone to request access. You can do this before keyboard setup. Speak in Burmese and pause. MSpeech saves the text on this device automatically. Tap the waveform to finish early. If saving fails, copy or retry the note. Keyboard dictation is on by default. If needed, grant microphone permission below the practice field on **MBoard**. Tap the microphone above the keys to dictate. This also works in private text fields that disable keyboard learning. The microphone stays dimmed for passwords and non-text inputs. Watch the draft where suggestions normally appear. Pause or tap the waveform to insert automatically. Hold the waveform to cancel. Tap Undo to remove the phrase. If you type or move the cursor, place it where you want the phrase and tap **စာထည့်ရန်** within two minutes. Hold **စာထည့်ရန်** to preview or discard the phrase. Hiding and reopening the keyboard can recover a finished phrase in the same editor session. Switching fields or restarting input clears it. Keyboard dictation stays out of note history.
5. For offline Burmese translation, open **Offline Tools → Translation → Download Model (266 MB)** or translate an MSpeech note to start setup. Pause and resume if needed. The app verifies the model before installing it. For another language, tap the language beside the translate icon or choose **Additional languages** in Translation. Confirm the pack download from Google. Once installed, translation runs offline via English. In the keyboard, open **Language Tools** and tap the translate icon. Review the result, then tap the checkmark to replace your draft or add the translation below. Tap **Paste** first to read a copied message without changing the draft. Tap the speaker to hear the visible text.

If an additional language pack is missing or fails, tap **Show English** to preview your draft or MSpeech note in English. Your original text and preferred language stay the same. To keep a new English preview with a note, tap **Save translation with note**.

With one keyboard enabled, the globe is hidden in ordinary text. Emoji search still offers Burmese and English. Use **Select keyboard** in the keyboard menu while the globe is hidden. **Clear learned words** asks for confirmation and keeps shortcuts and emoji. In the emoji grid, hold Delete to erase from the editor. During search, Delete edits the query only. If the editor selects text while Delete is repeating, the keyboard stops. Tap again to erase the selection.

In **Keyboard Preferences**, enable **Emoji တန်း (Emoji Row)** below Number Row for one-tap emoji above the toolbar. It starts off. Common emoji fill empty spots until you use the picker or row. The row hides if the keyboard needs the space.

Scroll through emoji or tap one of the nine category icons. Hold an emoji for available skin tones. Search in English or Burmese, for example `flag`, `မင်္ဂလာပါ` or `ဟားဟား`. When the results exceed the preview, tap **All** for the full grid. Emoji availability depends on the phone’s fonts.

Open **Help & Info** for Burmese guides to voice typing, Language Tools, Read Aloud, handwriting and managing downloads. **Pro** also links to **Offline & Pro** and **Language Tools**. Pro Mode translates online without the offline model. MSpeech Lite still uses the offline model. **Offline Tools** shows download status and the current voice. Keyboard setup actions take you directly to the relevant manager.

MSpeech and the keyboard remember their outgoing languages separately. Tap **Translate** on a saved note to review the result inline. Tap again to collapse it. The full reader also offers translation. MSpeech automatically saves new translations with the note, one per language and direction. If the result is uncertain, matches the original or would replace a saved translation, review it and tap **Save translation with note** to keep it. Choose a language marked **Saved** to read it offline after removing a model. Editing the source clears all its saved translations.

If the editor limits draft access, MBoard offers **Add below** only when it can verify all the text. Otherwise copy the text yourself and tap **Paste** in Language Tools.

If **Replace** fails, the translation stays available to copy. Check the text in the app first. If the translation is missing, tap **Copy**, close the preview and paste it where you want it.

With **Word suggestions** on, ordinary text fields that request no suggestions or supply their own autocomplete can still show MBoard’s offline dictionary. Tap a suggestion to accept it. Handwriting is available in those fields even with **Word suggestions** off. These fields skip learned words and personal shortcuts. Private fields, passwords, names, postal addresses, email addresses, URLs and numeric fields remain excluded.

English completions and corrections share an on-device frequency list and require a tap. In ordinary text the default mixed-language capitalization applies to each English word after Burmese, including after a suggestion. Additional language packs translate long drafts in short sections and preserve paragraph breaks. The full repository includes `python3 android/tools/english_spelling.py` to regenerate the shared spelling list from the pinned CC0 snapshot.

Open **Themes** to select Auto, Light or Dark for the app. On Android 12 and newer, choose System colors or MBoard Blue. Earlier versions use MBoard Blue. The System keyboard follows your phone’s light or dark mode. Select **Natural Light** or **Natural Dark** directly below System for a neutral keyboard that stays light or dark regardless of your wallpaper or device settings. To switch themes while typing, tap the MBoard logo and choose **Keyboard themes**. Other tiles offer fixed colors or a local photo. The preview updates as you select.

[Android support](https://eimg.github.io/mboard/android/) · [Privacy policy](https://eimg.github.io/mboard/android/privacy.html) · [Google Play submission](play/README.md)

For development, see the [specification](ANDROID_SPEC.md) and [device checklist](DEVICE_CHECKLIST.md). The debug APK is for testing. The submitted Play release uses a signed Android App Bundle.

## Continuous notes

Tap **∞** below the microphone on the empty screen or to its right in history for a continuous note. Recording continues through silence, screen lock and app switches. Pause and Resume exclude time and speech from the note. Scroll back to review the live transcript and tap the down arrow to follow new text. Tap the red stop button to finish. Recognition may take a moment to catch up.

On a wide tablet with two or more notes on the page, select a note on the left to read it or use its actions on the right. Both sides scroll independently.

Stop returns to history and confirms when the continuous note is saved. Open **Details** on a long note to search, edit, translate, listen, copy or share. Hold a paragraph to copy it or edit the original. In the editor, use the top bar to copy your draft or save. Back returns to the reader and asks before discarding changes. Copy and Share use the displayed language. Choose **Continuous Notes Only** under **Library** to filter history. A checkmark shows when the filter is on. Tap it again to see all notes.

Tap **…** in the header to open Menu. In both Voice Notes and Read Aloud, **Saved Audio** comes first under **Library**. Both menus also offer Manage Voices, About MSpeech and Help & Info. Voice Notes also offers Translation and Original Recordings. Back from a settings page returns to Menu. Back again returns to your notes or reader draft. On an individual note, **…** opens a compact menu with Edit and Share Text above a divider. Delete Recording appears only for notes with audio. Delete Note comes last.

New quick and continuous notes keep their original audio on this device by default. In **MSpeech → Menu (…) → Original Recordings**, choose **Off**, **7 days**, **30 days** or **Until I delete them** for future notes. Existing recordings keep their original expiry dates. Delete a single recording from the note menu or all recordings in settings without removing text or translations. Deleting a note also removes its audio.

Tap the waveform to play the original, adjust the speed or seek. In **Details**, tap a timed paragraph to listen from there. **Play Original** also works while editing. Notes without recordings offer **Read Aloud**. Close an inline translation with × or use the translate icon with the left chevron to return to the original in long notes.

For continuous notes and longer dictation, the app temporarily queues unprocessed audio in private storage on the device. It replaces each block in this temporary queue with text as recognition finishes. Reopen MSpeech after an interruption to recover saved sections. The last unfinished section can be lost.

## Saved Audio

Tap **Save Audio** beside Play in the MSpeech reader. In Language Tools, hold the speaker to show it. The checkmark confirms that the text, voice and speed are saved on your device. You can keep listening or typing. Open MBoard to prepare the audio offline.

Open **MBoard → သိမ်းထားသောအသံများ** or **MSpeech → Menu → Saved Audio**. Each reading shows **Waiting**, **Preparing** or **Ready** with its duration. Tap Play or Share Audio to prepare a reading first. Keep the app open until it’s ready. You can also copy or share the text, filter by date, and delete one or all readings. Clearing voice note history leaves Saved Audio intact.

If a transcript is too long to save as one note, choose **Copy parts…** when MSpeech offers recovery. Select each part in order, then paste it into your destination before copying the next one. Each copy replaces the system clipboard. The full transcript stays on this device until you confirm **Discard…**. Check your saved copy first.

The recovery tests in `./gradlew :app:testDebugUnitTest --tests '*PrivateDataTest.*Discard*' --tests '*PrivateDataTest.oversizedRecording*' --tests '*LongNoteTest.recordingAtExactly*'` cover the storage limit, copying a longer transcript, discarding an unfinished recording and a delayed confirmation after a newer recording has reused its queue rows.

## Listen in MSpeech Lite

Tap a translation speaker to hear the result. Tap the voice name in the playback controls for **Automatic** or a language override. Automatic recognizes Thai, Japanese kana, Korean Hangul and Chinese characters. Other languages may need manual selection. Play sends the passage to your Android speech engine using an installed offline voice. Manage these voices in Android text-to-speech settings. System voices are for playback only.

Translation packs and speech voices are separate. Tap **Add Korean voice** (or the language shown), choose the language in the Android voice list and download it. If Android opens text-to-speech settings instead, tap the gear beside the engine and choose **Install voice data**. Return to MBoard and tap the speaker again.

On the **MSpeech** tab, tap the speaker above the microphone on the empty screen or to its left in history to open **အသံထွက်ဖတ်ရန်** (Read Aloud). Type or paste Burmese, English or a mix of both. If you see **Choose a voice**, tap it to preview the voices and download one. Your draft stays in the reader. Tap **အသံထွက်ဖတ်ပါ** to listen offline. Pause, resume, stop or choose 0.8×, 1× or 1.2×. Tap the voice name to switch installed voices or open **Manage Voices**. Clear offers Undo. Tap **Back** to return to your notes. Playback stops and your draft stays in memory. Reader text never becomes a saved note. Playback needs no microphone permission, keyboard setup or translation download.

For longer passages, tap **Save Audio** beside Play with a downloaded voice selected. Keep MBoard open and wait for **Saved audio ready** in the reader. Tap Play to listen and seek through the finished audio without waiting between paragraphs. Find it again in **… → Saved Audio**.

Once you have notes on seven different days, tap the calendar in the toolbar to filter by date. For a text-only note, tap the speaker to read its full text. Opening the note keeps its playback controls. Burmese and English translation results have a separate speaker. The reader retains its draft across rotation in memory. Leaving MSpeech can discard the draft. MSpeech Lite Read Aloud and Saved Audio accept up to 10,000 written units and 256 KiB.

## Build

For Emoji Row, run `EmojiTest` and `KeyboardTest` for starter choices, variation order, privacy, editor changes during composition and resizing the floating keyboard.

For docked positioning, run `KeyboardTest.dockedPositionMovesTheTouchTargetsAndLeavesFloatingIndependent` for drag, save, reset, cancellation and returning from floating. It also checks that handwriting keeps its full width and closing it restores the narrower keys.

For typing layout changes, run `VisualTest.nativeKeyboardLabelsAndGeometry` for key spacing, the Burmese bottom row, stable layer changes, Burmese baselines with hints, English centering and alignment in both cases at normal and enlarged sizes. Include `VisualTest.actualCompactSearchBudget` and `VisualTest.tabletLandscapeCentersKeysAndKeepsRowsStableDuringEmojiSearch` for small and wide search layouts.

`KeyboardTest.handwritingBackspaceAndClearProtectEditorTextWhileThereIsInk` checks taps, repeats, cancellation and dismissal. The `KeyboardTest.heldDelete*` cases exercise changes in selection during a hold, including private fields, delayed selection callbacks, missing absolute offsets, emoji and handwriting. Run `KeyboardTest.*WithoutAbsoluteOffsets*` and `BoundaryTest.refuseTruncatedDraftAndInconsistentOffsets` for selections reported with relative or partial text during composition and deletion. `KeyboardTest.handwritingReturnWaitsForInkAndUsesTheEditorAction` covers pending ink, newlines, Send, Search and stale buttons. `VisualTest.tabletInkAndNoteSelection` checks the side column and short-window fallback. On API 29 and later, `bash ci/smoke.sh editing` uses a simulated ready model to check Return and Backspace in the practice field with Google Keep’s note flags and no download.

For a repository checkout, [prepare the pronunciation assets](../CONTRIBUTING.md#prepare-read-aloud) from the repository root. The standalone source ZIP includes these generated assets, verified against `ci/read-aloud.sha256`. For reader, saved and aloud checks, put `nara-htet-myat-mixed.zip` from [voices-v1](https://github.com/eimg/mboard/releases/tag/voices-v1) in `../releases/voices-v1/` or pass its folder as the second argument. On a disposable emulator with `ANDROID_SERIAL` set, run `bash ci/smoke.sh aloud` to verify silent preview replacement, immediate replay at 0.8×, mixed Burmese-English text, a longer Burmese paragraph, multi-section keyboard playback and cancellation. The same test plays a multi-section note on the lower-memory profile while the keyboard preview waits, then resumes the preview with its original voice. Run `./gradlew :app:testDebugUnitTest --tests '*SpeechQueueTest' --tests '*PassageTest'` to check written-unit and UTF-8 limits, section ordering, buffering and safe phrase boundaries when resuming synthesis.

Run `./gradlew :app:testDebugUnitTest --tests "*SavedAudioTest"` to check invalid Save Audio input, pitch, duration and continuity across model windows at all three speeds. Run `PrivateDataTest.savedAudioPausingAnotherWindowCannotLeaveDeletedReadingsOrPendingPlaybackOnScreen` for interruption and deletion while two windows are open. Run `KeyboardTest.oversizedOfflineTranslationLeavesReaderAndSaveOnOriginalDraft` for the preview limit after translation. Run `bash ci/smoke.sh saved` on a disposable emulator to check saving a multi-section passage while paused, status and playback of the ready file in the reader, cancelling a queued Play, offline export, playback, share access, recovery from a damaged M4A, playback after removing its voice and deletion.

Run `NotebookTest` for recording retention, damaged expiry metadata, history upgrades and lossless note and translation saves. Run `PrivateDataTest.paragraphEditorRejectsOverLimitImeReplacementAsAWhole` to exercise keyboard paste at the note size limit. Run `PrivateDataTest.longReaderLimitsAttachedRowsAndKeepsFilteredParagraphOffsets` for long-note view counts, search highlights and editing a filtered paragraph at its original recording time. The same check covers mixed line endings and trailing spaces after Save. Check a single long paragraph with Burmese stacks and emoji in `PrivateDataTest.oneLongParagraphKeepsAllSearchMatchesAndOneEditRange`. Run `LongNoteTest.replaySkipsCompletedBlocksAndCommitIsAtomic` to verify that a failed decode keeps its audio for retry. The recovery cases in `LongNoteTest` check that retrying one unfinished block shows the completed transcript once and retrying a final save shows no intermediate drafts. Run `PrivateDataTest.automaticTextRetryDisclosesLostRecording` for text recovery when microphone permission expires after capture and the original recording could not be saved.

Run `./gradlew :app:testDebugUnitTest --tests "*ReviewTest"` for per-tool writing preferences, More, local recovery, Suggest Replies from More and the toolbar, explicit paste, the 200-unit boundary, relationship changes and reset, regeneration, stale choices and preview Undo when insertion is unavailable.

The JVM suite checks the short-window language menu, note editing and deletion, rotation, date filters and audio route loss on Android 8 and 15. It checks that unplugging headphones during preparation stops a long translation and that natural completion advances to the next section. The older test platform checks the app’s signature permission in the merged manifest before simulating its install-time grant for receiver tests.

Run `bash ci/smoke.sh recordings` on a disposable emulator to verify AAC encoding, seeking, muted playback and cleanup at 16 and 48 kHz using generated samples. Include Android 8 or 9 to exercise opening, saving and closing the notes database before the platform helper implemented AutoCloseable.

The `bash ci/smoke.sh reader` test grants MBoard microphone access on the disposable emulator. Run it to check keyboard dismissal on a vertical swipe in a long MSpeech draft, scrolling the page at both ends without moving the caret, mixed-script playback, immediate replay at another speed, Stop, cache invalidation on Clear, Undo, retaining the reader without its previous passage on Back, and continuous recording across an app switch, Pause and Resume. Run `bash ci/speech.sh /path/to/example.mp3` on a fresh disposable profile to check real offline speech recognition and recovery from a partially decoded note. With all four voice ZIPs available locally, run `bash ci/smoke.sh voices ../releases/voices-v1` to check offline samples, verified installation, synthesis, removal and fallback. Each run clears MBoard data on the emulator.

Run `PhotoTest` for EXIF removal, orientation, import failures and deletion of private photos including interrupted writes.

Run the `damaged*` tests in `KeyboardTest`, `ProSetupTest` and `PrivateDataTest` with the Android unit suite. They check that a malformed setting leaves other choices intact and does not block typing, rotation, voice management or translation. A damaged Pro session must stay off through model edits until explicit activation.

Opening MSpeech history upgrades the local note database from schema 1, 2 or 3 to 4 and preserves existing translations. Older builds cannot open the upgraded database. Use a disposable profile for downgrade tests.

Work from this directory in the repository or the top level of the standalone ZIP. Gradle reads the light and dark MBoard marks from `Shared/Brand.xcassets/MBoardMark.imageset` in the repository or `brand/` in a standalone export. Use an authorized SDK with Platform 36 (also install 35 for the pinned test environment), Build Tools 35.0.0 and Platform Tools, JDK 21, Bash and Python 3.11+. Set `JAVA_HOME` and `ANDROID_HOME` and add `$ANDROID_HOME/platform-tools` to PATH. Gradle 8.10.2, AGP 8.8.2 and Kotlin 2.1.10 and Compose Material 3 1.4.0 are pinned. The project disables automatic SDK installation and limits Gradle to four workers to bound memory use while packaging both offline speech models. The first host test run resolves the wrapper, Maven dependencies and the Robolectric Android 8 and 15 runtimes. Note storage, migration, recording recovery and editor privacy tests run at both API 26 and 35. The older editor tests exercise extracted text when surrounding text is unavailable. Add `--offline` to reuse a populated cache.

```sh
# Run from android/ or the extracted source root.
./gradlew :app:assembleDebug
./gradlew :app:testDebugUnitTest --tests '*SessionTest' --tests '*EditsTest'
# Pro setup, toolbar indicators, access loss, local paste, language detection, editor changes and speech
./gradlew :app:testDebugUnitTest --tests '*VisualTest.setupAndPalettes' --tests '*KeyboardTest.holdingTheMarkedMicUsesOfflineOnlyWhenReleasedInside' --tests '*KeyboardTest.proWorkspace*' --tests '*KeyboardTest.workspaceOpens*' --tests '*ReviewTest' --tests '*EditsTest' --tests '*SpeechTest'
# Burmese composition, Pa’O, Pali & Sanskrit, regional keyboards, Shift, Number Row and dictionaries
./gradlew :app:testDebugUnitTest --tests '*SessionTest' --tests '*TypingTest' --tests '*KeyboardTest' --tests '*LayoutsTest' --tests '*GestureTest' --tests '*LexiconTest'
```

For Rawang and Parauk Wa entry on the English keyboard, `LayoutsTest` covers both cases, `GestureTest` checks previous slide centers and new **ā ī ō ū** targets at narrow widths with and without Number Row, and `KeyboardTest` checks double taps and deletion between letters. Run `bash ci/smoke.sh` on a disposable emulator to verify holding V and O and deleting both letters in the practice field.

Run `KeyboardTest.offlineSpeechNeedsATapAndLateRepliesCannotInsertTwice` to check that an offline result reappears after expanding the toolbar, waits for a tap and ignores a late Pro reply.

Run `KeyboardTest.narrowSuggestionsKeepTheLiteralAndRestoreThreeAtFullWidth` for shared sizing, separation and the quoted spelling during resizing. Use `KeyboardTest.tabletSuggestionsShareTheToolbarAndSurviveNarrowing` for the shortcut layout and `KeyboardTest.newCopiesReplaceSuggestionsAndExpandedToolsWithoutChangingTheDraft` for stable menu and mic positions and dismissal across panel visits.

The dictionary tests replay [shared suggestion examples](app/src/test/resources/Suggestions.tsv) with empty history. In the full MBoard checkout, run `python3 Scripts/check-suggestions.py` from the repository root after building both test projects to compare ordered titles and insertions with iOS. The standalone Android tests work without Swift.

With Pali, Pa’O and Ta’ang enabled, the default emulator smoke test switches to Ta’ang, types ◌ဴ and ႎေႏ, deletes the tone, tries all three tone holds and types သ with Shift and a hold. It switches to Pa’O, types and deletes ႏ, then returns to Burmese to check သ and ◌ုံ. `KeyboardTest` checks double-taps, the previous tone slides and the separate Pa’O keys. `GestureTest` checks tapping ◌ဴ and holding it for ◌ုံ. `SessionTest` checks ◌ဴ ordering and deletion. `LayoutsTest` checks Burmese, Ta’ang and Pa’O coverage with Pali and Number Row on and off. `VisualTest.tabletLandscapeCentersKeysAndKeepsRowsStableDuringEmojiSearch` verifies that opening emoji search from Pa’O shows the standard Burmese keys and preserves the selected keyboard.

For routine work, run the affected classes alongside the editing checks above. For the MBoard home cards, run `PrivateDataTest.homeCardsOpenTheirManagementScreens`, `AppearanceTest` and the Pali, Pa’O and Ta’ang cases in `KeyboardTest`. For Read Aloud and translation boundaries, run `PassageTest` with the Mon stack and Ta’ang final at a section break. For Saved Audio, include `SavedAudioTest` and `PrivateDataTest` for storage, skipping damaged reading metadata, menu navigation and clearing date filters across pages. For feature changes, add the matching emulator flow below. Use an existing fixture or boundary case before adding a new test. Keep separate regressions for distinct risks to editor contents, privacy and saved data. Remove temporary visual checks when the layout settles.

For Eastern and Western Pwo, `LayoutsTest.pwoInventoryAndHolds` checks the shared [character inventory](app/src/test/resources/Pwo.tsv) with Number Row on and off. Run `SessionTest` and `KeyboardTest` for composition and switching. The session cases include ော + ၠ + က in Eastern Pwo and ႄ + ွ + ၵ in Shan. The default emulator smoke test types တႄႉတႄႉ in Shan and ပဲတြီ in S’gaw Karen. It starts ကြော with ေ after ၯာင်ႋ in Eastern Pwo, holds ထ for ၦ in Western Pwo, deletes a tone and pretypes ြ before က.

For Mon, `LayoutsTest.monDirectKeysAndStacks` checks holds with and without Number Row. `KeyboardTest.regionalTypingWithoutEnglishAndDisablingTheCurrentKeyboard` types မန် on the base layer and တ္ၚဲ and မၞိဟ် using Shift. `VisualTest.nativeKeyboardLabelsAndGeometry` checks both Mon layers at 320 dp. `GestureTest.monPunctuationOnNarrowBoards` checks holding ရ for ။ and sliding left for ၊. For Shan, `LayoutsTest.shanSlideChoicesPreserveShortHoldsAndDigits` checks both Number Row settings. `KeyboardTest.regionalCompletionsFollowTheActiveKeyboard` selects ꧦ, ၹ and ႟ through accessibility actions and checks vowel placement in the editor.

For keyboard switching, `KeyboardTest` checks transient navigation bar changes, matching screen sizes and immediate input after replacing an active keyboard view. See the device checklist for a switch between two keyboard apps.

Run `PrivateDataTest.learningDefaultsOnRespectsOptOutAndBothEraseActionsPersist` to check the default, opt-out and retrying failed deletions. Run `KeyboardTest.personalPredictionsChainAcrossTypedAndAcceptedWords` for the typed phrase, `bash ci/smoke.sh assist` on a disposable emulator for chained predictions trained by taps and `LexiconTest` for mixed-script ranking, spacing, decay and migration.

Run `KeyboardTest.finishingAPendingShanSignCannotReplaceANewSelection` for a language switch after a host changes a selection without notifying the keyboard. Check both the replacement editor and clipboard restrictions when input restarts during dismissal. For immediate selection callbacks and synchronous editor restarts during ordinary typing, Delete, automatic spacing, composition release and dictation, run `./gradlew :app:testDebugUnitTest --tests '*ConnectionStressTest' --tests '*KeyboardTest.ordinaryKeysCannot*' --tests '*KeyboardTest.automaticSpaceCannot*' --tests '*KeyboardTest.immediateSpace*' --tests '*KeyboardTest.finishing*' --tests '*KeyboardTest.dictationReadback*'`.

Check shortcut editing with `./gradlew :app:testDebugUnitTest --tests '*PrivateDataTest.*hortcut*'`. Rotate during an edit, then verify that Save updates the original pair once. If a second editor changed the dictionary, Save and Delete must leave its entries intact.

For Saved Text recovery and exact Unicode storage, run `./gradlew :app:testDebugUnitTest --tests '*PrivateDataTest.savedText*' --tests '*KeyboardTest.savedText*' --tests '*BoundaryTest.savedText*' --tests '*AppearanceTest.practiceText*'`. Rotate with an unsaved title, mixed Burmese and English body, a selection and Pin enabled. Check the draft and selection, then cancel and verify the library is unchanged. Repeat with Save and check the exact text and pin.

For key feedback, include `GestureTest` and `BoundaryTest`. Check both custom vibration modes and Reset with the [device checklist](DEVICE_CHECKLIST.md). The globe drag test checks that a continuous press reaches the first choice even when the list needs to scroll. Check overlapping taps, character-to-alternate transitions and no previews in passwords. With one keyboard enabled, a quick Space swipe should neither insert text nor switch languages. Compare System and MBoard with Touch sounds off, preview all three levels and check typing in silent and vibrate modes. The bundled `key_tap.wav` is the trimmed mono Mechanical sample from [Kenney’s UI Audio](https://kenney.nl/assets/ui-audio) (`click4.wav`, [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)).

The setup and palettes test follows the Offline Tools and guide links. Run `./gradlew :app:testDebugUnitTest --tests '*VisualTest.setupAndPalettes' --tests '*KeyboardTest.missingBaseModelOffersSetupWithoutSharingTheDraft' --tests '*KeyboardTest.workspaceCountsStacksRejectsExcessAndPicksTheVoiceLanguage'` to check those links and that setup actions leave drafts out of intents.

The release gate requires all standard tests to run without skips. From this directory, stage the two [translation-v1](https://github.com/eimg/mboard/releases/tag/translation-v1) files once, then run the check. The [inactive CI template](ci/android-ime.yml.template) stages both before the check. The install test verifies their sizes and hashes offline. Ordinary host runs skip that test when the directory is absent.

```sh
gh release download translation-v1 --repo eimg/mboard --pattern tokenizer.model --pattern model.q10 \
  --dir ../releases/translation-v1 --skip-existing
bash ci/check.sh
```

The full check enables PNG output for the review kit. Ordinary host runs still check layout and interaction. To regenerate just the preview images during design review, use `./gradlew :app:testDebugUnitTest --tests '*VisualTest' -PrenderPreviews=true`. Run the full check again before export so all host reports are present.

For the extended randomized replay, run the following before the final clean check. Failure messages identify the seed. Use that seed as the start and a count of one to isolate the run.

```sh
./gradlew --offline :app:testDebugUnitTest --tests '*StressTest' -PstressStart=4096 -PstressSeeds=8192
```

The full check cleans generated outputs, runs JVM and Robolectric tests and builds the debug, instrumentation, editor probe and unsigned release APKs plus the Play bundle. It runs lint and inspects manifests, assets, signers, native ABIs and 16 KiB alignment. It reports bundle DEX size and checks the embedded R8 mapping and native class names. Use `bash ci/check.sh --offline` for an offline replay. No native rebuild is needed.

| Output | Path |
| --- | --- |
| Installable review build | app/build/outputs/apk/debug/app-debug.apk |
| Smoke instrumentation | app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk |
| External editor, enabled by `-PwithProbe` | probe/build/outputs/apk/debug/probe-debug.apk |
| Unsigned release | app/build/outputs/apk/release/app-release-unsigned.apk |
| Unsigned Play bundle | app/build/outputs/bundle/release/app-release.aab |
| Release crash mapping | app/build/outputs/mapping/release/mapping.txt |
| Host tests, lint and rendered previews | app/build/reports/ |

Release builds enable R8 and resource shrinking. Keep the matching mapping file with each distributed APK for crash reports. The AAB includes its own mapping. Verify the uploaded bundle in Play Console’s App bundle explorer. Before rollout, smoke-test the optimized build with Burmese input, offline speech, Read Aloud, bidirectional translation and the ML Kit model checks. Debug instrumentation alone cannot detect release-only JNI failures.

A new environment generates its own debug certificate. Keep app and tests from the same build. No signing key is included in the export. For a quick check in a fresh emulator, install just the app with `adb install -r app/build/outputs/apk/debug/app-debug.apk`.

## Reproduce IME interactions

The scripts require an **unlocked, disposable emulator** with a named serial. They install APKs. Keyboard suites clear MBoard data, enable the software keyboard and select MBoard. Use synthetic data only. Do not target a physical device. The editor probe is a separate package and UID. The scripts check the emulator property in addition to the serial.

```sh
export ANDROID_SERIAL=emulator-5554   # replace with the disposable guest's serial
./gradlew -PwithProbe :app:assembleDebug :app:assembleDebugAndroidTest :probe:assembleDebug
bash ci/smoke.sh
bash ci/editors.sh
bash ci/smoke.sh assist
bash ci/smoke.sh editing
bash ci/upgrade.sh /absolute/path/to/previous-debug-build
```

On Android 12, the automation service can keep the old window list after the keyboard appears. The Practice checks on Android 11+ verify edge-to-edge coverage, tab visibility and a single inset for overlapping keyboard and system bars, then refresh the window subscription once if the keyboard is absent. Key presses still require accessible keyboard controls.

Run `KeyboardTest.workspaceShortcutsWaitForTheDraftAndIgnoreClosedPanels` for automatic Proofread, Translate and Voice Instruction edits, choosing a reply on the Suggest Replies shortcut, Undo, cancellation and a same-length host edit before the first frame. Run `KeyboardTest.translateShortcutReviewsLongUncertainAndReconstructedDrafts` for the 200-unit threshold on both texts and offline review safeguards. Run `BoundaryTest.toolbarRejectsMalformedAndOversizedLayouts` for saved phone and tablet defaults and custom rows. Run `VisualTest.workspaceFitsEveryStateOnNarrowKeyboards` to check both Refine pages, swiping across a button, and returning to the draft at phone and floating widths. Run `bash ci/smoke.sh assist` on a disposable emulator to replace the dimmed wand with Read Aloud, type through the empty-field hint and check playback controls. For toolbar changes, run `KeyboardTest` and `BoundaryTest.toolbar*` to check saved layouts, switching tablet widths, new copies over active suggestions, preview expiry and removal, and access to Undo after a delayed suggestion, customization or caret movement. Run `bash ci/editors.sh` on a disposable emulator for the long press, removal, reset and clipboard flow.

For clipboard changes, run `KeyboardTest` and `EditsTest` for mixed captions, standalone web links, unsupported clips, length limits, privacy and Undo. Run `bash ci/editors.sh` to paste a caption paired with a web URI into another app and undo it.

For suggestions, run `PolicyTest` and `KeyboardTest` for private fields, titles and Google Keep-style note flags. The same note flags exercise handwriting insertion with Word suggestions off in `KeyboardTest.handwritingSerializesRequestsAndCommitsOnlyTheCurrentChoice`. Run `KeyboardTest.handwritingNeverFollowsFocusAndDoesNotStartInRestrictedFields` for the pen shortcut in autocomplete fields and privacy checks after focus changes. `ci/editors.sh` also verifies a tap-only correction in a search box with both autocomplete and no-suggestions flags.

Look for `smoke=PASS` and instrumentation code `-1` for each suite. The first covers real IME keys, Myanmar ordering, Delete, switching through English and all regional layouts, holding ◌် for ◌္, tapping ၊, typing ပါရောဆေရေ without spaces and checking the pending second ေ in ဆေရေ before and after deleting its consonant, then replacing it with ရ in Mon, and replacing selected text in Burmese. The second verifies recent copy insertion, Undo, saving and deletion. It launches the editor after the instrumented IME restarts, checks that Space clears the Android 15+ navigation controls, then checks that accepting a completion leaves Undo hidden, then tests Done, numbers, email, password, private fields and microphone setup in private text, search and address fields. The third exercises Emoji Row with Number Row, increased keyboard height and larger Burmese labels, including repeated taps and a skin tone after composing a syllable. It checks that a calculator suggestion leaves Undo hidden, Delete removes one digit, emoji search stays isolated from the host and the grid Delete key removes the inserted emoji. The fourth checks multi-line navigation, selection, clipboard commands and undo/redo in the practice editor. The optional upgrade script needs a previous export with `MBoard-debug.apk` and `MBoard-smoke.apk` signed with the same key. It checks the installed versions through an upgrade, a debug-only rollback and another upgrade. CI remains inactive in `ci/android-ime.yml.template`.

## Verify speech

Run `./gradlew :app:testDebugUnitTest --tests '*CaptureLifecycleTest'` to check Stop, cancellation and failed setup while opening a recorder. This uses a simulated microphone for offline and Pro dictation.

`VisualTest.workspaceFitsEveryStateOnNarrowKeyboards` checks each Language Tools row at phone and minimum floating widths, including Stop and section progress during translation. It checks that a multiline Burmese paste shrinks and scrolls, then returns to larger text on resize or Undo. It also checks that the Japanese voice setup action opens the voice installer without sending any text. `ReviewTest.lateTranslationCannotReturnAfterStopOrClose` checks cancellation and late results in Offline and Pro modes.

`VisualTest.recordingAndReviewFitTheNarrowToolbar` checks that the Burmese notices for quiet, short and unrecognized speech fit on one line at floating width. `ReviewTest` checks that silence stays local and shows a different notice from an empty Pro transcript.

`ReviewTest` checks the More menu after Paste, dictation, translation and Pro edits. It also checks Hindi and Urdu in Pro, Undo after translation and Urdu availability in the offline catalog. Restoring the original draft must stay local, and Undo must recover the previous preview without granting pasted text permission to replace the field.

Build `:app:assembleDebug :app:assembleDebugAndroidTest` and set `ANDROID_SERIAL` to a disposable emulator. `bash ci/smoke.sh missingVoice` checks refusal and cancellation during initialization. `bash ci/smoke.sh systemVoice` requires a functioning offline English system voice for playback, pause, speed and resume. Both reset MBoard data and enable its keyboard.

Make sure `ffmpeg` is on PATH for `ci/speech.sh`. The smoke test exercises a 60-second Pro preview and full offline recovery locally using repeated speech. It checks the public MP3 before decoding and accepts the pinned PCM output from the original Linux run or FFmpeg 9.0 on arm64 macOS. Both use the same pause and transcript assertions.

The Python tools identify pinned public inputs in their opening comments and check SHA-256. For conversion and timing on Linux use Python 3.12 with onnxruntime 1.24.2, onnx 1.23.2, onnx-ir 1.2.0, numpy 2.5.5 and ffmpeg. A normal APK build uses the committed ORT graph. The evaluation compares the original with that graph. The last command runs the bundled Android decoder on the same public audio without enabling the microphone.

```sh
python tools/prepare_speech.py /path/to/freococo.onnx /tmp/test.ort
python tools/evaluate_speech.py /path/to/freococo.onnx /path/to/example.mp3
bash ci/speech.sh /path/to/example.mp3
```

## Verify translation

Run `./gradlew :app:testDebugUnitTest --tests '*KeyboardTest.translationReplace*' --tests '*ReviewTest' --tests '*EditsTest'` for the draft review and editing checks. Private note fields preserve selections on empty or malformed pastes and reject cutting through a surrogate pair. The keyboard tests simulate editors that delay selection until the batch ends, return stale text, ignore commands or truncate the result. They also cover cancellation, Copy after failure, a single commit and verified Undo. `ReviewTest` replaces the Pro microphone and network to check sending, late replies, retry and a rejected registration. `KeyboardTest` does the same for online dictation at the caret and the microphone’s hold and release.

On a disposable emulator, use the app to download English ↔ Burmese and Thai. Enable airplane mode and disable Wi-Fi. Run the following after installing the matching instrumentation APK. This checks the installed downloads, the English intermediate step and Thai source detection using synthetic text. It leaves the downloads in place.

```sh
adb shell am instrument -w -e suite downloaded org.eimg.mboard.test/org.eimg.mboard.Smoke
```

For automated tests only, prepare a local fixture from [the pinned Freococo release](https://huggingface.co/freococo/MyanmarTranslator-210M-Pro/tree/a54829110fb5e663fadd427c13270fde8636060c). Keep the [original BF16 notice](tools/translation-fixture.txt) in the test ZIP. The in-app download has separate 10-bit model credits. The packaging tool works offline by default and requires a fresh output path. Pass `--download` to fetch missing files. If the revision URL returns 404, it retries the publisher’s current URL. Both paths require the pinned file size and SHA-256. Use a folder that supports hard links so another writer’s file cannot be overwritten. The host check runs `python3 -B tools/test_make_model_pack.py` with synthetic responses. The optional emulator suites need about 1.1 GB of free guest storage and may be slow on software emulation.

```sh
python3 tools/make_model_pack.py /path/to/originals /tmp/MBoard-English-Myanmar.zip
bash ci/translation.sh /tmp/MBoard-English-Myanmar.zip
bash ci/translation.sh /tmp/MBoard-English-Myanmar.zip review
```

To check long Japanese drafts, run `bash ci/translation.sh /tmp/MBoard-English-Myanmar.zip japanese` on a fresh disposable SDK emulator with internet access. This explicitly requests the Japanese pack if missing. It tests a 32-line English intermediate and a 12-paragraph Burmese draft through both translation stages.

The first guest test imports the verified package, translates both ways and deletes its fixture. The second starts from a fresh profile and checks automatic toolbar translation, manual Add below and Replace in Language Tools, and Undo after each edit. With Japanese selected and its pack absent, it also checks Show English, the unchanged draft, Add below, Undo and the remembered Japanese target. These suites inject a verified test archive into private test storage. Only the test APK contains the fixture reader. The app always uses the in-app download workflow.

### Rebuild the native decoder on Linux

Use JDK 21, CMake 3.31.6, Ninja and `ANDROID_NDK_HOME` pointing to r28c (28.2.13676358). Download [SentencePiece 0.2.1 source](https://codeload.github.com/google/sentencepiece/tar.gz/refs/tags/v0.2.1) as /tmp/spm.tar.gz. The build verifies its SHA-256. Android mode replaces both JNI libraries in this source tree, so use a separate copy for comparison. Choose an empty build directory outside the tree.

```sh
python3 tools/tensor_layout.py /path/to/originals/model.safetensors | cmp native/layout.inc -
bash tools/build_translator.sh /tmp/spm.tar.gz /tmp/mb-native android
bash tools/build_translator.sh /tmp/spm.tar.gz /tmp/mb-native host
/tmp/mb-native/host/bridge/benchmark /path/to/originals
./gradlew :app:testDebugUnitTest --tests '*HostDecoderTest' \
  -PmodelPack="$(realpath ../releases/translation-v1)" -PnativeTestDir=/tmp/mb-native/host/bridge
```

The optional full-model test is enabled only when both absolute paths are supplied. It installs the published files through the production download code using local responses. To use the original test archive instead, pass `-PmodelPack=/tmp/MBoard-English-Myanmar.zip`. Rerun the complete check before exporting.

For ARM64 arithmetic and output checks on Linux, use qemu-aarch64 (tested with QEMU user mode 10.0.13) after the two native builds. The following runs the real model with a static Android ARM64 benchmark, redirects test-only protobuf diagnostics to stderr, then compares all 14 raw outputs with the Linux build. Neither the Android UI nor the Java bridge runs in that process. Ignore the software emulator timings.

```sh
bash tools/check_arm64.sh /tmp/mb-native /path/to/originals /tmp/mb-native/host/bridge/benchmark
```

## Verification and provenance

- To recreate the phone-sized visual guide after the full check, optionally run `python3 ci/review_pdf.py app/build/reports/previews /tmp/MBoard-visual-review.pdf` with ReportLab (tested with 4.4.9). Choose a new PDF path. The guide uses Android 15 Robolectric renders. Use the device checklist for interaction testing.
- To save a reproducible Android build, run `bash ci/export.sh 0.8.6-29 /existing/output/folder` on a clean `main` checkout after `bash ci/check.sh`. Change the label for each build. Keep the output outside the source tree. The Git bundle contains the full project history. The review kit takes Play files from the tracked source archive and PNGs from the preview directory. Use only ordinary files and directories for optional `EVIDENCE_DIR` reports. Symbolic links stop the export. Keep verification reports free of personal data and credentials.
- Use `bash ci/recheck_export.sh /absolute/path/to/export /tmp/fresh-mboard-check --offline` with a new scratch directory and the same debug key. This checks hashes, compares the standalone source ZIP to the Git bundle, rebuilds and compares the four APKs. To restore the repository, run `git clone -b main /path/to/mboard.bundle /new/path/mboard`.
- Layout and composition derive from MBoard at ddc30a8. The regression TSV is an exact copy of Tests/Fixtures/GboardBurmese.tsv. Gboard is a Google trademark. No Google keyboard artwork or proprietary keyboard dictionary ships in the APK. MBoard is MIT licensed. See LICENSE, gradle/LICENSE, gradle/NOTICE and app/src/main/assets/licenses. The launcher exposes the runtime notices in **Help & Info**.
