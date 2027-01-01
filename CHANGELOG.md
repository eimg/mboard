# Changelog

## 0.9.1 · iOS build 47 · Android build 32 · In preparation

- Burmese recognizes 272 more words and expressions. After you type familiar words together a few times, the keyboard can suggest the combination or its next word without adding a space.
- English and Burmese suggestions use the previous words to offer completions sooner. For example, type `book a t` to see `table`. This works offline.
- Burmese suggestions respond faster with a large learned vocabulary.
- Search all saved MSpeech Lite notes by text, date, continuous mode or original recording. Open a long result to read matching paragraphs.
- On iPhone and iPad, history loads in pages and editing a note updates just that note. Existing notes migrate automatically.
- Saved Text shows new and edited cards right away and refreshes across the app and keyboard. On Android, open Clipboard to see recent copies above saved cards. On iOS, hold a card for Preview or use Edit to manage cards with Full Access.
- Language Tools keeps the preview available when a draft is too long or the keyboard runs low on memory. If the editor cannot confirm the draft, the shortcut stops without changing the field.
- Pro checks the server time to handle phone clock differences during setup and recovery. It never resends audio or drafts to correct a clock mismatch.

## 0.9.0 · iOS build 46 · Android build 31 · Released

- Tap a suggested emoji after a Burmese or English phrase. Emoji search recognizes more everyday expressions and returns to typing when you choose a result or skin tone.
- English suggestions can finish mistyped words and restore missing spaces, including `good mir` → `good morning` and `hellowrold` → `hello world`. Space keeps your spelling.
- Toolbar shortcuts stay visible after pasting or undoing in the host app. Word completions preserve the typed prefix. Android also handles editors that delay selection updates and reuses more keyboard controls while typing.
- With your own API key, choose **Reasoning** for supported writing models. It starts off. Gemini model lists recognize more compatible models.
- Short keyboard notices and more detailed Pro settings messages identify device verification, BYOK model access and balance problems.
- On iOS, retry temporary Apple verification failures or request an Invite Code by email. Pro now treats a blank transcript as no speech and skips the writing step. The service keeps aggregate usage, performance and cost statistics.

## 0.8.7 · iOS build 45 · Android build 30 · Released

- English and Burmese suggestions now learn the words and phrases you use together on this device. Existing learning opt-outs are preserved.
- Complete email addresses and websites with a tap. Manage saved addresses separately from learned words. Hold a saved address or hostname to forget it.
- **Translate** previews the result before changing the field. Pick a different language to translate the original again. Tap **✓** to apply a short edit or review options for a longer draft.
- **Quick Reply** is now **Suggest Replies**. Add it to the toolbar or use **Language Tools → More** to preview a reply before inserting it. **Pro → Writing Preferences** lets you set separate instructions for replies, Refine and Translate.
- Toolbar **Refine** and **Voice Instruction** can apply a verified edit directly when both texts fit within 200 written units. Open Language Tools first to preview every edit. Toolbar shortcuts stay available after insertion and Undo.
- Pro accepts drafts up to 10,000 Unicode code points and single phrases and voice instructions up to 60 seconds. Continuous dictation uses 30-second segments.
- Supported devices can activate free Pro without an Invite Code when registration is open. Both apps offer an invitation request if verification fails. Using your own API key no longer requires hardware verification.
- On Android, use handwriting in Google Keep and other text fields that manage their own suggestions.

## 0.8.6 · iOS build 44 · Android build 29 · Released

- In **Language Tools → More**, choose **Quick Reply** in Pro for three suggestions. Tap **Auto** to choose who you’re replying to. Review a suggestion before tapping it to insert it. More also contains View Transcript, Restore Original Draft and Clear Preview.
- **MBoard → Pro** shows your remaining allowance. With **BYOK**, you can use your own OpenRouter, Hugging Face, OpenAI or Google Gemini key and choose voice and writing models. Your provider’s billing and data policies apply.
- Pro translation adds **Urdu**. Voice Instruction can also write captions, lists and poems.
- On iPhone and iPad, Language Tools keeps verified long drafts open, dictation handles more microphone sample rates, and a slow Pro request gets five seconds before the offline suggestion appears.
- On Android, searching and editing long notes is faster. Playback stops when headphones disconnect, and controls fit better around system bars.
- Both keyboards check the field more carefully before applying edits or Undo. MSpeech Lite preserves more interrupted recordings for retry.

## 0.8.5 · iOS build 43 · Android build 28 · Released

- **Language Tools** brings translation, pasted text, dictation and playback into one preview. Tap the checkmark to review changes before applying them. Use **Undo** to step back or **Restore original draft** to start over.
- Hold a toolbar shortcut to add **Translate**, **Read Aloud** or **Voice Instruction**. In Pro, the new **Refine** wand offers 18 styles across two pages. Choose a style to send the draft. Back returns to the preview without sending it.
- Hold the marked microphone and release for one offline phrase. Tap **Pro Mode** inside Language Tools to switch that session to Offline. Turning Pro back on in the app checks your existing registration before asking for another invitation.
- Lighter text shows speech in progress. If Pro is slow or unreachable, tap the available Offline result to insert it. Language Tools recovers dictation in the draft when possible. On iOS, dictation adapts to quiet voices and keeps speech that arrives while the previous continuous phrase is being inserted.
- Pro translation adds **More Languages**, including Simplified and Traditional Chinese, Hindi, Indonesian, Vietnamese, Arabic, French, German, Spanish, Italian, Portuguese, Russian, Dutch, Polish, Turkish and Ukrainian.
- Open **MBoard → Offline Tools** to manage translation, reading voices and handwriting. Burmese voice typing is included.
- On iOS and Android, open **Resize Keyboard** to lift the keys or narrow them and move them to either side. Portrait and landscape remember their own positions.
- Choose all keyboards, including **ဗမာ (မြန်မာ)** and **English**, in **MBoard → ကီးဘုတ်ဘာသာစကားများ**. Keep one for a wider Space key. Turning off the last keyboard restores Burmese.
- **တအာင်း** now has its own keyboard on iOS and Android. Existing selections carry over. Hold the globe and choose **ဟံမ်းတအာင်း**. Tap **◌ဴ** on the top row or hold it for **◌ုံ**. Use Shift or a short hold on **ည**, **ယ** and **◌း** for **◌ႇ**, **◌ႈ** and **◌ႏ**.
- **ပအိုဝ်ႏ** now has its own keyboard. Existing Pa’O users can select it from the globe menu. Burmese keeps **ဋ** and **၏**.
- Find Pali & Sanskrit under **ကီးဘုတ်ဘာသာစကားများ → အပိုအက္ခရာများ**. It works with Burmese, Ta’ang and Pa’O.
- On Android, Language Tools menus use the same rounded keyboard card as the globe picker. More Languages, From and System Voices open in place with Back.
- On iOS and Android, arithmetic suggestions evaluate a full typed equation such as **1+2*3=**. Multiplication and division come before addition and subtraction.
- With **Key Alternatives** on, English letter labels stay aligned, including keys that have no hold alternate.

## 0.8.0 · iOS build 42 · Android build 27 · Released on the App Store and Google Play

- Turn on **Emoji တန်း (Emoji Row)** below Number Row in Keyboard Preferences for eight shortcuts above the toolbar. Hold an emoji for available variations.
- **MBoard Pro** adds optional online dictation, voice instructions and draft editing. It starts off and requires an invitation code. Android verifies supported installations automatically. Standard dictation and MSpeech Lite still work offline.
- On Android, Translate Draft waits for editors that report selections late and checks the replacement before offering Undo. On iOS, the Back and Delete controls in the emoji picker are easier to tap.
- On iOS and Android, a fresh copy brings up **Paste** beside the Saved Text bookmark, even while word suggestions are visible. Tap the left chevron to reveal your shortcuts. After pasting, the right chevron brings back **Undo paste** while the edit is still available.
- On Android, the Paste button can show a short preview for up to ten seconds when Clipboard history captures a copy while the keyboard is open.
- On iOS and Android, type adjacent syllables without Space in Shan, S’gaw Karen and both Pwo layouts. In Shan, type **ေ**, **ႄ** and **ြ** before the consonant they belong to. For **သေၵမ်း**, start with **ေ + သ**. In S’gaw Karen, **ပ + ဲ + ြ + တ + ီ** gives **ပဲတြီ**.
- In Mon on iOS and Android, type **ပ + ါ + ေ + ရ + ာ** to get **ပါရော** without pressing Space. The next **ေ** can also start a syllable after a stack or medial.

## 0.7.2 · iOS build 36 · Android build 22

- On iOS and Android, paste up to 5,000 written units into keyboard Read Aloud. MSpeech Lite Read Aloud and Saved Audio support up to 10,000. Automatic keyboard draft capture and translation still accept up to 2,000.
- Read Aloud and translation keep Mon stacks and Ta’ang finals together at section breaks. On iPhone and iPad, editing a reader draft cancels a pending paste even if you undo the edit.
- On iPhone and iPad, use **Enable MBoard** and **Try MBoard** above the practice field. Typing in the practice field finishes setup even when the keyboard cannot report its status. A Full Access tip can appear after you hide the keyboard. Find **ကီးဘုတ် ထည့်သွင်းနည်း** above **Help & Info**.
- Adjust **Haptic Strength** in Keyboard Preferences on iPhone and Android. Drag the slider to preview each change. Existing feedback settings carry over. Android uses the system tap until you enable custom strength.
- On the Mon keyboard, typing **ေ + ဆ + ေ + ရ** now produces **ဆေရေ** on iOS and Android. You can still type the consonants first.
- On iOS and Android, the MBoard tab groups the Pali & Sanskrit switch with **တိုင်းရင်းသားဘာသာစကားများ**. Saved Text has its own card just below. Find Pa’O and Ta’ang at the end of the language list. Pa’O still adds ꩻ and ႏ to the Burmese keyboard. Existing choices carry over.
- Enable **တအာင်း** on iOS or Android to type ႎ and ႏ on the Burmese keyboard. Hold ◌့ or ◌း and slide to ◌ႇ or ◌ႈ. Shift and a short hold on ႎ both give သ. Hold ႎ and slide to ဿ.

## 0.7.1 · iOS build 34 · Android builds 19 and 20

- On Android, changing playback speed preserves the voice pitch in Read Aloud and Saved Audio.
- On iOS and Android, hold a shortcut or choose **MBoard → Customize Toolbar** to add, remove or swap buttons. Quick Paste and Undo temporarily replace the first shortcut. Holding Translate Draft now opens customization. Choose **Read in Burmese** from the logo menu or add it to the toolbar.

- Scroll long drafts in MSpeech Lite while keeping playback controls in reach. Read Aloud prepares upcoming paragraphs during playback and can reuse audio for replay and saving. On supported iPhones and iPads, MBoard prepares the selected keyboard voice in a temporary cache of about 167 MB. The keyboard can still read aloud without this cache.
- Use Return in handwriting after clearing or inserting your strokes. On wide tablets, the controls sit beside the pad.
- In Eastern Pwo and Shan, a medial typed between a pretyped vowel and its consonant now stays with that consonant. For example, **ော** + **ၠ** + **က** gives **ကၠော**.

- On Android, Quick Paste and Clipboard history now accept web links and captions copied with a link or image. Quick Paste handles longer posts, up to 16,384 UTF-16 units. History and Saved Text keep their 4,096-unit limit.

- In Keyboard Preferences on iOS and Android, find Pali & Sanskrit above **တိုင်းရင်းသားဘာသာစကားများ** and Pa’O at the end of that group. Pa’O still adds ꩻ and ႏ to the Burmese keyboard. Existing choices carry over.
- Enable Eastern Pwo Karen and Western Pwo Karen independently in Keyboard Preferences on iOS and Android. Hold the globe to switch between enabled layouts. Both start off and support typing without dictionary suggestions.
- On Eastern Pwo and Mon, adding a medial or stacked consonant now keeps both vowel signs together. For example, typing **က** + **ော** + **ြ** gives **ကြော**.

- Type **ā ē ī ō ū** for Parauk Wa on the English keyboard. Hold a vowel and slide to the letter with a bar above it. Shift gives **Ā Ē Ī Ō Ū**. Short holds still give **ă é í ö ŭ**.
- Type Rawang letters on the English keyboard on iOS and Android. Hold **V** for **v̀** or slide right for **v́**. Hold **O** and slide to the two leftmost choices for **ø̀** and **ǿ**. Release in place for **ö** as before. Shift gives **V̀ V́ Ø̀ Ǿ**.
- Offline suggestions for Burmese, Shan, Mon and S’gaw Karen now give common words more space. After **ကျွန်**, look for **ကျွန်တော်** and **ကျွန်မ**. Finishing **ကျေးဇူးတင်ပါတယ်** stops unrelated suggestions from **တယ်**.
- iOS now offers the same 28 Burmese conversation prompts after Space as Android. Android avoids starting a word inside a consonant stack. With Word learning enabled, a single accepted Shan, Mon or S’gaw Karen suggestion can move up on that keyboard.

- Mon on iOS and Android now follows the three-row Anonta mobile layout. Hold **◌်** for **◌္** or use Shift. Find **ရ** to the right of Space and hold it for **။**. Hold **၊** before the globe for emoji. Hold **ြ** for **ဲ** in **တ္ၚဲ** or slide from **ၚ** to **ၚ်္** for Mon kinzi. Backspace can remove a stack in one tap or keep a pretyped **ေ** while you replace the consonant.
- Mon offline suggestions now include 900 more words from the Anonta list, bringing the total to 24,265.
- On the Shan keyboard for iOS and Android, hold **ၸ** and slide to **ၹ**, **ၺ** to **႟**, or **။** to **ꧦ**. Taps, Shift and short holds stay the same.

## 0.7.0 · Android on Google Play (17) and GitHub (18) · December 21, 2026 · iOS build 33

- Enable Shan, Mon or S’gaw Karen in Keyboard Preferences. Type with offline suggestions, use Shift or hold a letter for more choices. These layouts start off.
- Tap the globe or swipe left on Space for the next keyboard. Swipe right for the previous one. Hold the globe to choose a layout directly. Android also lists other enabled keyboard apps.
- Turn on Pa’O or Pali & Sanskrit for extra Burmese keys and holds. English holds now include ă, ŭ, ö and ṭ. Common Burmese spelling sequences are corrected as you type.
- Adjust the volume of the MBoard key sound. Key spacing and keyboard height are more consistent across layouts. Android adds character previews and dictionary suggestions in more notes and search fields.
- Preview all four Read Aloud voices offline and download one to read your own text. **If you used the included Htet Myat voice, download it once after updating.** Existing downloads and saved audio remain available. On iOS, the app and keyboard share one copy of the handwriting engine.

## 0.6.0 · Android APK released December 18, 2026 · iOS 0.6.0 available on the App Store

### Both platforms

- Listen to drafts and translations with installed system voices. Automatic keeps Burmese and English reader text on Nara. English translations prefer system speech. Choose a voice manually for ambiguous text. System voices are playback-only.
- Hold the symbols key or tap the **3×3 grid** key on the first symbols page to open the numpad. Tap **!?#** to return to symbols. Choose English or Myanmar digits, type amounts with **00** and **ကျပ်**, and enter calculations. Find `\` and `|` on the second symbols page.
- Try Burmese handwriting from **လက်ရေး** in the keyboard menu. Download the model in MBoard, then write offline with a finger or stylus and tap a suggestion to insert it. Feedback on letters and syllables the keyboard misses is welcome.
- On wide tablets, use the pen shortcut, browse Saved Text in two columns and compare a draft with its translation side by side. In MSpeech Lite, select a note on the left to read it on the right.
- Save a reading from Read Aloud, Read in Burmese or MSpeech Lite. A checkmark confirms the text, voice and speed are saved. Keep MBoard open to prepare the audio offline. Open **သိမ်းထားသောအသံများ** or **MSpeech → Menu → Saved Audio** to listen or share an M4A file.
- Find note actions under **…**. Long-note previews skip blank lines without changing the saved transcript.
- New English translation downloads use the smaller 266 MB pack. Existing installations keep working.

### Android

- The [GitHub APK](https://github.com/eimg/mboard/releases/tag/v0.6.0) (build 16) updates 0.5.1 in place. The MBoard menu stays at the far left, with Paste or Undo immediately beside it.
- Clipboard history is now on by default, including after an update if you never changed the setting. If you turned it off, it stays off. Tap the keyboard bookmark to see recent copies. Turn history off in Keyboard Preferences to clear them.
- Quick Paste and Clipboard history now accept formatted text from web pages and other apps. Pasting keeps line breaks and drops formatting. Clipboard history also catches copies made before you tap a text field in another app.

## 0.5.1 · Android APK released December 17, 2026 · superseded iOS candidate

### Both platforms

- Listen to Burmese, English or mixed text offline with **Read Aloud** on the keyboard and in MSpeech Lite. Try the included Htet Myat voice or preview and download Shoon, Thazin or Ko Banyar. Change speed, pause and replay without editing your draft.
- Tap **∞** in MSpeech Lite to keep one note running through silence, app switches and screen lock. Pause and resume, scroll back through the live transcript and tap the down arrow to follow new text. Quick dictation continues past 20 seconds while you speak.
- MSpeech Lite keeps original recordings by default. Change retention or turn it off in **Original Recordings**. Delete audio separately from text, replay while editing and tap a timed paragraph to jump to it.
- Stop returns to history with a save confirmation. Close inline translations with × or return to the original with the translate icon in long notes.
- Search a long note, hold a paragraph to copy or edit it, and read or translate the full transcript. Filter history to continuous notes from the menu.
- Reopen MSpeech Lite after an interruption to recover saved sections. Recognition clears its temporary queue as sections finish. The most recent speech may be missing.
- Open Read Aloud from the speaker above the microphone or to its left in history. Tap Back to return to your notes. The calendar appears after you save notes on seven different days.
- Tap the speaker on a text-only note or hear a Burmese result from **Read in Burmese**. Find Burmese guides for listening and translation in Help & Info.
- Use **Translate Draft** for your own text and **Read in Burmese** for a copied message. When an additional language is unavailable, **Show English** lets you review a draft without changing the preferred language.
- Hold Burmese keys for more stacked consonants, Pali combinations, medials and vowels. Double-tap ဝ for ွ when double-tap alternates are enabled.
- Adjust keyboard height with a live preview from the MBoard menu or Keyboard Preferences. Resize Burmese and English key labels separately. Each slider adapts to the available space and preserves your previous size choice.
- Save replies, addresses and links on your device with **Saved Text**. Tap the bookmark or open it from the logo menu. Hold a card to preview it or tap to insert it. Undo appears in the header when the keyboard can verify the edit.
- **Quick Paste** offers a temporary Paste button when the toolbar is idle. Tap to insert copied text and use Undo when available. Turn it off from the logo menu. Themes remains available there too.
- Search emoji with more Burmese expressions, choose mixed skin tones for 👯 and 🤼, and use Emoji 18 where supported.

### Android · Build 15

The [GitHub APK](https://github.com/eimg/mboard/releases/tag/v0.5.1) updates 0.4.3 (13) directly to 0.5.1 (15). Version 0.5.0 (14) was a local candidate. This update includes the changes from that candidate.

- Edit whole notes and individual paragraphs in a taller editor. Back returns to the reader or history and asks before discarding changes. Copy and Save stay above the text, with playback below.
- Float the keyboard over an app, move it by the bottom bar and resize it from a corner. Tap the dock icon to return to the full-width keyboard.
- Optionally enable **Clipboard history** in Keyboard Preferences to see up to ten recent copies in Saved Text. Copies stay in memory for up to an hour. Turning history off clears them.
- Use **Show English** on an MSpeech note when an additional language pack fails. Save that preview only if you choose to.
- Browse emoji in one scrolling grid, jump to any of nine categories and open all search matches. Saving your first recent emoji keeps the grid in place for repeated taps.
- Use offline dictation in private text fields that disable learning. The microphone stays disabled for passwords and non-text input.
- Keep suggestions steady during rapid or held Delete and refresh them when deletion pauses. Restore double-tap alternates for မ (၎င်း), ပ (၌) and င (၍).
- Use regular-weight key labels and a smaller globe to leave more room for Space. Translation panels now put Close on the right, next to Copy when a result is ready.

### iOS and iPadOS · Build 31

- Use **Dictate with MBoard** and **Translate with MBoard** directly from MBoard. If you used the MSpeech actions, [update your saved shortcuts](README.md#update-an-existing-shortcut) and check Back Tap. Help & Info includes Burmese instructions.
- Edit a saved MSpeech Lite transcript. MBoard keeps its date and removes obsolete translations while preserving results still used by another version.
- Open the native logo menu for keyboard tools. Hide Keyboard stays available beside Quick Paste.
- Retry stalled Apple translations, or use the English preview when available.
- Use the microphone in search boxes, browser address bars and email fields.
- Quick Paste requires Full Access and respects the switch across apps. With Full Access off, manage Saved Text in the app and insert entries from the keyboard.
- Hide Undo when pasting or inserting saved text would join a neighboring character, even if the editor shows only the inserted text.
- Read in Burmese, Read Aloud and Saved Text ignore delayed Paste results if the clipboard has changed. Tap Paste again to read the new text.

## 0.4.3 · Android direct APK (13) · December 15, 2026

- On Android 15 and later, keep the bottom row above the system keyboard switcher and hide button, even when the keyboard first opens.
- Dictate in search boxes, browser address bars and email fields. The microphone stays visible but disabled in private, password and non-text fields.
- Keyboard taps now use Android’s system vibration strength. Your choice of Every tap, Alternates or Off stays the same.

## 0.4.2 · Submitted December 14, 2026

### Android · Build 11

- First Google Play submission with Burmese and English typing, offline Burmese dictation, MSpeech Lite voice notes and downloadable translation models.
- English suggestions adapt to context and capitalization in mixed-language text. Long translations preserve paragraph breaks across languages.

### iOS and iPadOS · Build 28

- Choose Read in Burmese from the MBoard logo menu to translate copied text without editing your draft. The reader detects the source language and lets you correct it. Requires Full Access and the translation model.
- Shift and Delete are wider.
- Keyboard vibrations now default to Gentle. Choose Normal in Keyboard Preferences → Haptic Strength for the previous feel. Your existing feedback mode stays the same.

## 0.4.1 (build 27, released on the App Store)

- Reopening the keyboard releases the previous key layout to reduce memory use. Switching apps no longer lets the previous app disable translation or dictation in the new field.
- Tap **Translate** beside Copy on a saved MSpeech Lite note or in its expanded reader. Reuse the keyboard’s English model, choose other supported languages on iOS 18 or later and copy the translation separately. Translations stay with the note on your device.
- Translate up to 2,000 written units from the toolbar or with an updated MSpeech shortcut. Both preserve line breaks and blank lines. Place the cursor at the end without selecting text.
- Copy a preview without editing the draft, or use Add Below to keep both versions. Replace requires a fully visible original. Add Below warns when the editor cannot confirm the insertion.
- Pause and resume the English model download. MBoard verifies the files before making the model available offline.
- Open **MBoard → Translation** or **Help & Info** for a Burmese guide to toolbar translation. The separate Back Tap guide covers the MSpeech shortcut.
- Tap **Translate** beside the microphone to review and replace Burmese text directly in the keyboard. Download the offline English model in **MBoard → Translation**, or open updated MSpeech once to reuse an existing download.
- On iOS 18 or later, choose another language in the preview and confirm any required Apple language downloads. The keyboard remembers the last language that produced a translation.

## 0.4.0 (build 25, withdrawn · December 10, 2026)

- Use **Translate with MBoard** from standalone MSpeech 0.4.0 to translate selected Burmese text or a verified short field. Review the result in the keyboard, replace the original, then use Undo if needed. The shortcut follows your MSpeech language preference.
- Browse MSpeech Lite notes in cards that scroll behind the floating microphone. Tap **Expand** to read a long note and copy its full text.
- Record Burmese voice notes offline on the MSpeech tab, browse saved transcripts by date, and copy, share or delete notes. The recorder uses the keyboard’s bundled quantized Freococo model.
- Open Themes or hide the keyboard with one tap on the idle toolbar. Suggestions, calculations and speech use the center when needed. The logo menu still offers both actions.
- The MBoard logo follows the toolbar background in the keyboard and theme preview, including when a light theme is used in Dark Mode.
- The MBoard tab comes first, followed by MSpeech. Find Help & Info below Themes on the MBoard tab or in the MSpeech Lite menu. The MBoard gear opens preferences.
- Open About MSpeech in the MSpeech Lite menu to find the full app. Standalone MSpeech provides optional models and the **Dictate with MBoard** shortcut. See Help & Info for Back Tap setup.
- Keep Undo between continuous Back Tap phrases and after stopping during silence. A new draft replaces Undo. MSpeech Lite checks for active companion sessions and shortcut reservations before opening the microphone.
- Deleting the latest voice note no longer causes VoiceOver to read the preceding transcript aloud.
- Holding Space now moves the cursor only when you drag left or right. Dragging up or down no longer makes the cursor jump between lines.

## 0.3.0 (build 23, released on the App Store)

- After dictation inserts, tap the blue **Undo** action in the suggestion area to remove the latest phrase. It works with built-in and MSpeech dictation, including with Word Suggestions off. Typing, moving the cursor or starting another phrase dismisses it. Undo appears only when the host confirms the inserted text and unchanged cursor.
- Dictate Burmese directly from MBoard's keyboard. The feature starts disabled; choose to enable it in the MBoard app and grant Microphone permission and Full Access to use it. You can leave it off and type normally. Recording starts only when you tap the microphone icon and stops automatically, closing the microphone after the end of your speech. Capture and recognition work fully offline with the embedded model. No audio recording is saved or uploaded. Typing and caret changes preserve a completed phrase’s text for explicit insertion for two minutes, including after hiding and reopening the keyboard. Selected text is protected.
- Declare the containing app’s compiled preference-migration UserDefaults access in its privacy manifest. Shared app/keyboard preferences continue to use local files.
- Source builds now document preparation of the required dictation assets. The minimal runtime supports both ARM64 and x86_64 simulators, including Release builds.
- Swipe left or right on Space to switch English and Burmese without inserting text, including in emoji search. Holding Space before dragging still moves the cursor.
- The setup screen puts built-in dictation first and offers MSpeech separately for continuous dictation. Setup and recording errors appear as quiet messages above the typing keys. Support and Credits identifies the embedded model, conversion and runtime. The Back Tap guide is available in MSpeech’s App Information.

## 0.2.2 (build 22, released on the App Store)

- Turn on **ခလုတ်နှိပ်သံ** in Keyboard Preferences for a system click when typing in English or Burmese. It starts off. The Burmese setup guide shows where to enable Full Access and keyboard sound on iPhone or iPad.
- Hold Space and drag up or down to move between lines separated by Return. The cursor keeps its column where possible and stops at the end of a shorter line.
- In **Keyboard Preferences → မြန်မာကီးစာလုံးအရွယ်အစား**, choose **သေးမည်** for smaller Burmese-script key labels on the Burmese keyboard or **ကြီးမည်** for the default size. The choice applies the next time the keyboard opens.
- With a compatible version of MSpeech, **Dictate with MBoard** checks that the typing keyboard was open in a field where you could insert text when you triggered the shortcut. If the check fails, the microphone stays off. On iPhones running iOS 18 or later, the new Burmese Back Tap guide in MBoard shows how to set up the shortcut.
- The full keyboard stays available while you dictate. The larger toolbar microphone changes to a waveform showing recent audio levels. Tap the waveform to finish the current phrase. If a new phrase starts before you lift your finger, it keeps recording. On supported iPhones with **Every Keypress** enabled, starting, stopping and explicitly inserting a phrase each give one tick. Automatic insertion is silent.

## 0.2.1 (build 21, released on the App Store)

- With a compatible version of MSpeech, use **Dictate with MBoard** to dictate one phrase. Pause or trigger the shortcut again to finish. The words appear at the original cursor even after MSpeech releases the microphone. If you moved the cursor, reopened the keyboard or started the shortcut in the emoji picker, tap **စာထည့်ရန်** to insert the phrase where you choose.

## 0.2.0 (build 20, released on the App Store)

- Start a session in a compatible MSpeech build and tap MBoard’s microphone to dictate Burmese offline. The microphone replaces the toolbar’s Hide Keyboard button and shows setup instructions before a session starts. Hide Keyboard is available in the MBoard logo menu. The suggestion strip previews speech as you talk. The mic becomes a waveform while listening. Pause or tap it to finish. If the caret moves, tap the pending result to insert it. This optional feature requires Full Access.
- Double Tap for Alternates can now be enabled for Burmese only.
- Photo themes keep only the visible crop in the keyboard and load it off the typing thread.
- With **Word Suggestions** on, tap Space after an English word to see likely next words, or tap suggestions in sequence. Burmese offers continuations for a few familiar phrases after Space. Both work offline.
- Type a calculation such as `၁၂+၇=` in a regular text field. Tap `၁၉` to replace the expression, tap `၁၂+၇=၁၉` to complete it, or press Space to keep what you typed. Long previews fit the suggestion bar and insert the full answer when tapped.
- Borderless color and photo themes now keep only a lightly shaded Space key. Choose Auto, Light or Dark for the other key labels and icons. The System theme uses a continuous background across the toolbar and keys.
- Burmese word suggestions include reviewed dictionary spelling corrections and removals. Keyboard startup, dictionary lookups and emoji catalog loading do less repeated work.

## 0.1.5 (build 18, released on the App Store)

- Choose a color or photo background in **Themes**. Drag a photo to position it behind the keys. Choose light or dark keys, or turn **Show keycaps** off for borderless typing. Saved themes appear in the keyboard’s logo menu. **Use Theme Behind Toolbar** extends the background behind suggestions and toolbar controls when enabled.
- Choose System, Light, Dark, Jade, Rosewood, Dusk or Harbor in **Themes** on the app’s main screen or from the keyboard’s MBoard menu.
- Emoji stay in their familiar places across sessions. Recently Used shows the latest emoji on the left. Its eight slots stay steady while you tap the row and show the updated order when you return. Tap a category icon to jump through the catalog. Tap Delete in the grid to remove one character, or hold it to keep deleting.
- Optional Burmese vowel correction chooses ာ or ါ as you type. It starts off, including when updating from 0.1.4. Turn it on in Keyboard Preferences. You can still choose either vowel after ပ္ပ and ဏ္ဍ.
- Turn off **English Keyboard** in the logo menu for Burmese typing with a wider Space key. Emoji search keeps its language switch and remembers your choice the next time you search.
- Tap a quoted English word to remember its exact spelling and capitalization for future suggestions. When there are no other suggestions, the word appears in quotes in the center. Keeping an iOS text replacement shortcut still skips that expansion for the current occurrence.
- With **Every Keypress** and Full Access enabled on a supported iPhone, accepting a suggestion gives the same light tick as a typing key.

## 0.1.4 (build 17, released on the App Store)

- Type ံ and ု in either order after a Burmese consonant. Both orders now give ကုံ after က and ပုံ after ပ, including in ဓာတ်ပုံ.
- Tap the same spot in the emoji grid to insert the same emoji repeatedly. Your choices still update Recents, and the new order appears when you reopen the picker or return from search.
- Turn on **Double Tap for Alternates** in the app’s Keyboard Preferences to choose a key’s default alternate with two quick taps. Double-tap က for ဥ or e for é, including in emoji search. The first tap appears immediately. The setting starts off, and holding a key still opens its alternates.
- Use the gear in the MBoard app to change Auto-Capitalization, Key Alternatives, Number Row, Keyboard Height, Haptic Feedback or Long-Press Delay. Open the keyboard once after upgrading to see your earlier choices in the app. These settings work with Full Access off. Haptic output still needs Full Access on a supported iPhone.
- Switching back to MBoard with the globe restores the chosen height and number row as soon as the keyboard appears.
- The keyboard’s logo menu now contains Word Suggestions, Auto Text Replacement and Clear Learned Words. Character hold menus highlight the selected alternate in blue in both light and dark mode.
- The practice app puts setup instructions first. **Typing Tips** explains stacking, cursor movement and double-Space punctuation in Burmese, with examples. **Support** shows the email address offline and links to GitHub Issues.

## 0.1.3 (build 16)

- The practice screen's setup guide now measures all wrapped Burmese, English and emoji text, preserving the end of the language-switch instruction and supporting larger text sizes.

- Keyboard settings, typing tips and the keyboard privacy policy now use a centered column on wide iPad windows, matching the practice screen’s 760-point width limit.

- Choose **Default** or **Taller** under **Keyboard Height** in the keyboard menu. The saved choice applies to both languages. Taller adds up to 20% more vertical room to typing keys while preserving letter sizes, with extra height limited in short windows and disabled in compact landscape. Default preserves the existing sizing.

- Backspace deletes the trailing space immediately when a web field refuses the caret check needed to undo an automatic text replacement.

- Accepting a text replacement that already ends in whitespace no longer adds another space before the next English letter.

- Saved replacement spelling is preserved when the next Space or punctuation would otherwise capitalize a final lowercase `i`.

- Burmese key labels are larger: 24 points on phones and up to 31 points on spacious iPads. English labels keep their existing size. Narrow keys fit the full Burmese glyph, including wide Shift characters, without clipping.

- The practice text area adds more space between lines for tall Burmese letters and stacked marks.

- Choose **Short** (default), **Normal** or **Long** under **Long-Press Delay** in the keyboard menu. A brief hold shows the default alternate; keep holding for the full list and slide to choose. The setting also adjusts the emoji shortcut, Space cursor dragging, Delete repeat start and emoji variations. Normal preserves the original initial hold timings; Delete’s repeat rate stays unchanged.

- Enable **Auto Text Replacement** to expand a complete, unambiguous iOS shortcut on Space in either language, independently of Word Suggestions. It starts off. Immediate Backspace restores a verifiable expansion to its original shortcut, with the next Space keeping it literal. Quoted spellings and accepted suggestions are respected, and double-Space uses the expanded text. Punctuation and Return do not trigger expansion.

- Use existing iOS Text Replacement shortcuts through the suggestion bar in either language. Complete shortcut matches appear before dictionary suggestions; tap to insert the saved expansion or choose the quoted shortcut to keep it. With automatic expansion off, Space preserves your typing. Replacements work offline without Full Access, follow Word Suggestions and sensitive-field restrictions, and do not train learned-word history.

- Type `= % < > [ ] { } \ |` directly on the first symbols page in both languages. Both the English language-switch and symbol-to-letters keys read **abc**. **÷×** opens the remaining symbols, including `≤ ≥ ≠ ± … —`, with `= % [ ]` still available alongside them. **?123** and **?၁၂၃** open numbers and symbols from letters and return to the first symbols page from the second.

- With **Number Row** enabled, Burmese Shift shows symbols on the digit row and default hold alternatives on the top character row. Typing returns to base letters and Myanmar digits. With Number Row off, the familiar Shift layout is preserved.

- Tall Burmese Shift characters and compounds now fit within short landscape keys while preserving a shared natural baseline.

## 0.1.2 (build 15)

- Enable **Key Alternatives** to display each key’s default hold result in a small corner hint. The optional setting starts off, works in both languages and preserves existing tap and hold behavior.

- Key letters and text commands no longer gain underlines when iOS Button Shapes is enabled. Rounded keycaps and VoiceOver support are preserved.

- Hold Burmese `။` and release for English period `.`. Slide left for comma `,`, then `?`, `!`, `:` or `;`. Tapping still enters `။`, and holding `၊` still opens emoji.

- Burmese typing, including words that start with ေ, now stays free of the composition underline in ordinary iOS fields and Safari. Fields that expose too little text to safely reorder a syllable can still underline it temporarily.
- Burmese vowel edits preserve the previous spelling at a web field’s character limit. Whole-letter conversions such as စ + ျ → ဈ also work when a field shows the keyboard only one character at a time.
- Dragging Space in Safari moves the cursor one visible character per step, including across Burmese syllables.
- On supported iPhones, feel one light tap when MBoard accepts a key. **Every Keypress** is selected by default. Choose **Alternates Only** or **Off** in the logo menu under **Haptic Feedback**. Haptics require the optional iOS **Allow Full Access** setting. The keyboard stays offline and typing works with access off.
- The practice guide separates keyboard setup, optional haptics and language switching. Burmese character labels are larger on the keys.
- English shows field-specific punctuation for email, URLs and social text. Numeric fields open on symbols, and the decimal key uses your locale’s separator. Action keys show the app’s requested label and respect automatic disabling in empty fields.
- Numbers-and-punctuation fields skip personal suggestions and learning in both languages.
- Returning from emoji search immediately shows newly selected emoji in recents. Clearing or forgetting learned words takes effect across keyboard instances. Returning to a previously used keyboard also picks up the saved Word Suggestions setting.
- Taps between adjacent keys now register on the nearest key.
- Burmese syllables that start with ေ compose in Safari search boxes and multiline web fields. Both vowel orders for ကို preserve the Unicode spelling. Confirming a repeated syllable in a field with limited surrounding text preserves the number of syllables typed.
- The Search key submits the current query and closes the keyboard so you can see the results.
- Hold English letters for accents such as `ñ`, `ç` and `ü`. Holding E gives é in either Number Row setting.
- Switch English and Burmese with the blue key beside Space. Tap the comma for punctuation. Hold to preview the smiley, then lift to open emoji.
- Enable **Number Row** in the MBoard menu for one-tap digits in both languages. Tap for Myanmar digits in Burmese or ASCII digits in English. Hold a Burmese number-row key for the corresponding ASCII digit. Letter holds are reserved for character alternatives.

## 0.1.1 (build 12)

- Choose when English capitals appear in mixed Burmese text. The Auto-Capitalization panel shows examples and saves each choice as you tap. The blue `abc` or `ကခ` key switches languages.
- The keyboard now follows the system appearance. The logo and hide button have more clearance from the rounded top corners. Tap the logo for typing settings and Typing Tips. Tips follow the active language: Burmese explains hold-and-release alternatives and stacking with ္; English explains cursor dragging and double-Space punctuation. Back and Hide Keyboard stay above the scrolling tips. The typing toolbar also includes Hide Keyboard.
- Emoji search returns to typing when you tap the app’s input, including its existing cursor position, or change its selection. The search bar replaces the typing toolbar. Its left arrow returns to the emoji list, and Done resumes typing.
- The full emoji list now puts saved recents and 144 everyday emoji first. Updated Unicode data and English/Burmese keywords make common searches such as “happy”, “thanks”, “love” and “lol” useful, with newer emoji shown on supported iOS versions.
- Choose the quoted spelling to keep exactly what you typed. English capitalization respects manual Shift, and immediate Backspace lets you retry an automatic capital in lowercase.
- Starting an English word after Burmese, or a Burmese word after English, now adds a space automatically.
- Hold a Burmese key and slide to type a stacked consonant, such as က္က on က or န္ဒ on န. Lifting in place selects the familiar Gboard shortcut.
- English suggestions now put the top choice in the center and offer spelling corrections while typing or editing a word. Tap to correct a typo, add a missing space or restore an apostrophe, such as `Im` → `I'm`. Pressing Space keeps your spelling.
- English learns frequently typed words and uses the preceding word to rank matches locally. Sensitive fields skip suggestions and learning. Forget individual words or clear the history in keyboard settings.
- After accepting an English suggestion, keep typing to start the next word or tap punctuation to attach it directly.
- Hold Space and drag to move the caret. Double-tap English Shift for Caps Lock.

## 0.1 (build 11)

The first public release (build 11) includes offline English and Burmese typing and a practice app for iPhone and iPad running iOS or iPadOS 16 or later. [Download MBoard](https://apps.apple.com/app/id6839504034)

- Switch languages in the keyboard. Type Burmese Unicode using the Gboard-style layout, familiar vowel ordering and long-press alternates.
- Complete words using the on-device English dictionary and a bundled Burmese word list. Selected suggestions can move up in future matches.
- Use automatic English capitalization, including English words in Burmese sentences, or turn it off in keyboard settings.
- Browse emoji in one grid, search in either language and hold an emoji for skin-tone choices.
- Choose System, Light or Dark appearance. Core typing works with Full Access off.
