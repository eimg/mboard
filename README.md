# MBoard

<img src="Shared/Brand.xcassets/MBoardMark.imageset/Light.png" alt="MBoard icon" width="80" height="80">

MBoard is an offline English and Burmese (မြန်မာ) keyboard for iPhone and iPad. You can switch languages without leaving the keyboard, complete a Burmese word in the middle of an unspaced sentence, and search emoji in either language.

**[Download MBoard on the App Store](https://apps.apple.com/app/id6839504034)** · Requires iOS or iPadOS 16 or later.

**0.1.5 (build 18)** is live on the App Store. This source tree builds **0.2.0 (build 20)**. See the [changelog](CHANGELOG.md) for features by version.

<p>
  <a href="docs/images/iphone/01-burmese-light.png"><img src="docs/images/iphone/01-burmese-light.png" width="30%" alt="Burmese keyboard in system light mode"></a>
  <a href="docs/images/iphone/02-burmese-dark.png"><img src="docs/images/iphone/02-burmese-dark.png" width="30%" alt="Burmese keyboard in system dark mode"></a>
  <a href="docs/images/iphone/03-emoji.png"><img src="docs/images/iphone/03-emoji.png" width="30%" alt="MBoard emoji picker"></a>
</p>

<details>
<summary>iPad screenshots</summary>
<p>
  <a href="docs/images/ipad/01-burmese-light.png"><img src="docs/images/ipad/01-burmese-light.png" width="31%" alt="Burmese keyboard in system light mode on iPad"></a>
  <a href="docs/images/ipad/02-burmese-dark.png"><img src="docs/images/ipad/02-burmese-dark.png" width="31%" alt="Burmese keyboard in system dark mode on iPad"></a>
  <a href="docs/images/ipad/03-emoji.png"><img src="docs/images/ipad/03-emoji.png" width="31%" alt="MBoard emoji picker on iPad"></a>
</p>
</details>

## Enable MBoard

1. Once MBoard is installed, open **Settings → General → Keyboard → Keyboards → Add New Keyboard**.
2. Choose **MBoard**.
3. In a text field, touch and hold the globe 🌐 and choose **MBoard**.

The practice app’s **Keyboard ထည့်ရန်** guide shows keyboard setup, optional Full Access for MSpeech (and haptics on supported hardware), then the language-switch tip. **Settings ဖွင့်ရန်** opens the app’s Settings page. Tap outside the practice field or drag the list to hide the keyboard. The installed version appears below Support.

## Typing with MBoard

- Tap the **abc** or **ကခ** key immediately left of Space to switch languages. Hold a Burmese key for an alternate or slide to choose a compound. Hold an English letter for its accents. To use two quick taps for the default alternate, choose **Double-tap နဲ့ အစားထိုးအက္ခရာရွေး → အသုံးပြုမည်** in Keyboard Preferences, or choose **မြန်မာအတွက်သာအသုံးပြုမည်** to enable it only on the Burmese layout. For example, double-tap **က** for **ဥ**. Pause between taps to repeat the letter, or hold to see more choices. Choose **၁၂၃ ဂဏန်းတန်း → ပင်မကီးဘုတ်တွင်ပြပါ** (Show Number Row) in the MBoard app’s **Keyboard Preferences** for digits in either language. Holding a Myanmar digit enters its ASCII equivalent.
- To have MBoard choose ာ or ါ while typing, open **Keyboard Preferences → ရေးချ (ာ) နှင့် မောက်ချ (ါ) ကို အလိုအလျောက်** and choose **ပြင်ပါ**. The setting starts off. Both vowel keys keep their own forms after ပ္ပ and ဏ္ဍ.
- Choose **ပုံမှန်အတိုင်းထားမည်** (Default) or **ပိုမြှင့်ထားမည်** (Taller) under **ကီးဘုတ်အမြင့်** (Keyboard Height) in the same preferences. Taller adds up to 20% more vertical tapping room without changing letter sizes. Both layout choices apply the next time the keyboard opens. Short windows limit the extra height, and compact landscape keeps the default size. App settings, tips and privacy text use a centered, readable column on wide iPads.
- With **Number Row** on, Burmese **Shift** shows symbols above the top letters’ hold alternatives. English automatic capitals and Caps Lock keep digits; manual one-shot Shift shows symbols.
- Tap **?123** or **?၁၂၃** for numbers and common symbols, including `= % < > [ ] { } \ |`. **÷×** opens more symbols such as `≤ ≥ ≠ ± … —`. Tap the digit-labeled key to return, or **abc** / **ကခ** for letters.
- In 0.2.0, with **Word Suggestions** on, type a calculation such as `12+7=` or `၁၂+၇=`. Tap the answer to replace the expression, tap the full equation to append the answer, or press Space to keep typing.
- In 0.2.0, after an English word, tap Space to see likely next words. You can also tap consecutive suggestions, as in **thank → you → for**. Predictions work offline from first use. Burmese offers a few familiar continuations after a typed space, such as **မနက်ဖြန် → ပြန်တွေ့မယ်**.
- Tap a suggestion to complete a word, correct a spelling, or restore a missing apostrophe. The top suggestion appears in the center. Tap a quoted English word to remember its spelling and capitalization on this device. One tap makes it eligible for future suggestions. **Word Suggestions** controls suggestions and new learning. Hold a learned suggestion to forget it, or use **Clear Learned Words → Clear for Both Languages** in the keyboard menu.
- Hold Space and drag to move the caret. Double-tap Space after a word in ordinary text to end the sentence. English adapts punctuation and action keys to the field. Email and URL fields use literal spaces. Numeric fields start on symbols when iOS allows the extension.
- Hold the punctuation key with the smiley and lift to open emoji. Tap a category icon to browse, or search by name in English or Burmese. Recently Used has eight slots above the fixed categories. Hold an emoji for skin tones. Tap **Done** in search to return to typing.
- In Burmese, hold `။` and release for English period `.`. Slide left for comma `,`, then `? ! : ;`. Tap still enters `။`.
- Tap the gear in the MBoard app’s header to open **Keyboard Preferences**. The checkmarks show the selected settings for **အင်္ဂလိပ်စာများစာလုံးကြီးနှင့်စခြင်း** (Auto-Capitalization) and **အစားထိုးအက္ခရာများ** (Key Alternatives). The keyboard applies changes when it opens. Choose **ပင်မကီးဘုတ်တွင်ပြပါ** under **အစားထိုးအက္ခရာများ** for a small hint showing the default hold result, such as `ဥ` on `က` or `é` on `e`. Hints start off and apply to both languages.
- Choose **ဖိထားရန်လိုအပ်ချိန် (Long-press Delay) → တို** (Short, the default), **ပုံမှန်** (Normal) or **ရှည်** (Long) in the app’s **Keyboard Preferences**. A brief hold shows the default alternate. Keep holding to open all choices. The same preference adjusts the emoji shortcut, Space cursor dragging, Delete repeat start and emoji variations.
- Tap **Themes** on the app’s main screen to preview the seven built-in palettes. Tap **+** to create a theme. Pick a background color or tap **Choose Photo** and drag to frame the part you want behind the keys. In 0.2.0, turn **Show keycaps** off to keep only the space bar capped. Under **Key label color**, choose **Auto** for automatic contrast, **Light** for white labels, or **Dark** for black labels, then save. The info button beside a saved theme opens its editor. System follows the active field’s appearance. Turn on **Use Theme Behind Toolbar** in Themes to extend the background behind suggestions and toolbar controls for all your themes. You can also switch themes while typing from the MBoard logo menu.
- Tap the MBoard logo for Themes, English Keyboard, Word Suggestions, Auto Text Replacement and Clear Learned Words. Turning off **English Keyboard** selects Burmese and widens Space for typing. Emoji search still offers both languages and remembers its own selection while English Keyboard is off. Open **Typing Tips** below the setup section in the MBoard app for Burmese and English examples.
- On supported iPhones, tap **Full Access Setting ဖွင့်ရန်** in Keyboard Preferences to open Settings, then open MBoard in the **Keyboards** list and turn on **Allow Full Access**. You can choose a feedback mode with permission on or off. In the app’s **Keyboard Preferences**, **ခလုတ်နှိပ်ချိန်တုန်ခါမှု (Haptic Feedback)** defaults to **နှိပ်လိုက်တိုင်း** (Every Keypress), including one light tick when you accept a suggestion. Choose **ဖိ၍ရွေးချိန်တွင်သာ** (Alternates Only) for a tick when the default alternate is ready, or **ပိတ်ထားပါ** (Off) for silence. Typing, suggestions and emoji work with Full Access off. [Full Access and privacy](PRIVACY.md#optional-full-access-for-haptic-feedback)

iOS uses its system keyboard in secure fields and in apps that require it.

MBoard also offers complete iOS **Text Replacement** shortcuts as suggestions in either language. Tap the expansion to insert it. Enable the separate **Auto Text Replacement** setting to expand complete, unambiguous shortcuts on Space; it starts off. Immediate Backspace can restore the shortcut, and the next Space keeps that occurrence literal. **Word Suggestions** controls the suggestion bar separately. Both features work without Full Access. Manage shortcuts in iOS Settings; changes are requested when the keyboard reopens, subject to the lexicon iOS supplies. Host fields can truncate expansions to their own length limits.

## Build from source

1. On a Mac with Xcode and an iOS simulator runtime installed, open `MBoard.xcodeproj`.
2. Select the **MBoard** scheme and an iPhone or iPad simulator, then choose **Product → Run**. Xcode installs the practice app and its keyboard extension together.
3. For your own iPhone or iPad, select your development team under **Signing & Capabilities** for both the **MBoard** and **Keyboard** targets. Use a unique app bundle identifier and give the extension the same prefix, for example `org.example.mboard` and `org.example.mboard.keyboard`. Register an App Group for both targets and update the group identifier in `Shared/MBoard.entitlements` and `Core/KeyboardPreferences.swift`. Select your paired device and run the app.

## Project information

### Companion app · MSpeech

MSpeech recognizes dictation support in MBoard 0.2.0 and later. If MSpeech shows **MBoard ရယူရန်** below the recorder, use that link to get or update MBoard, then return to MSpeech.

With compatible builds of both apps, enable **Allow Full Access** for MBoard and tap **MBoard တွင် အသံဖြင့် စာရိုက်ရန်** below the MSpeech recorder. Grant MSpeech microphone access, return to your text field and tap the mic at the right end of MBoard’s toolbar. Before setup, tapping the marked mic shows the MSpeech action and where to find **MSpeech ရယူရန်** on the MBoard home screen, directly below Themes. The download row currently previews the store link. After successful use, tapping it after timeout offers a short reminder with access to the full steps. To dismiss the keyboard, choose **Hide Keyboard** in the MBoard logo menu. The suggestion strip previews Burmese as you speak. The mic becomes a voice-responsive waveform while listening. Pause or tap the waveform to finish. If you moved the cursor, tap **စာထည့်ရန်** to accept it at the new location. The session ends after two minutes without a new phrase or when you choose **ပိတ်ရန်** in MSpeech. Older versions can still exchange text using Copy and Paste.

On iOS 18 or later, MSpeech also supplies a **Dictate with MBoard** shortcut for Shortcuts, the Action button or a Run Shortcut control. Grant microphone access in MSpeech first and allow Live Activities. The shortcut requests recording from the system. If the system cannot start recording, use the in-app session button.

Device builds need a dedicated App Group shared by the signed MSpeech app, MBoard and its keyboard extension. The default is `group.com.eimg.mboard.dictation`. Keep this separate from MBoard’s preferences and themes group.

### MBoard resources

- [Release notes](CHANGELOG.md)
- [Contributing, running tests, and reporting typing issues](CONTRIBUTING.md)
- [Privacy and on-device storage](PRIVACY.md)
- [Support and contact](SUPPORT.md)
- [Product specification](PROJECT_SPEC.md)
- [Security reporting](SECURITY.md)
- [MIT license for MBoard’s original code](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md)
