package org.eimg.mboard.ui

import android.app.AlertDialog
import android.widget.Toast
import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.AudioManager
import android.provider.Settings
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.SeekBar
import androidx.core.view.children
import org.eimg.mboard.R

private fun TextView.preferenceTypography(horizontal: Int = context.dp(16)) {
    textSize = 14.5f
    setLineSpacing(context.dp(6).toFloat(), 1f)
    val vertical = context.dp(14)
    setPaddingRelative(horizontal, vertical, horizontal, vertical)
}

// The home page and keyboard reuse these controls with their own typography.
private fun LinearLayout.preferenceGroup(heading: String? = null, content: LinearLayout.() -> Unit) {
    group(heading, headingSize = 14f) {
        content()
        children.filterIsInstance<TextView>().forEach { it.preferenceTypography() }
    }
}

class RegionalLanguages : MBoardActivity() {
    companion object { const val TITLE = "ကီးဘုတ်ဘာသာစကားများ" }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val prefs = Prefs(this)
        page(TITLE, titleAppearance = android.R.style.TextAppearance_Material_Title) {
            val pali = settingSwitch(settingText("ပါဠိနှင့် သက္ကတ အက္ခရာများ",
                "မြန်မာ၊ တအာင်းနှင့် ပအိုဝ်ႏ ကီးဘုတ်များတွင် အသုံးပြုနိုင်သည်။"),
                prefs.flag("paliSanskrit")) { prefs.set("paliSanskrit", it) }
            fun updatePali() {
                pali.isEnabled = prefs.supportsPali
                pali.alpha = if (pali.isEnabled) 1f else 0.45f
            }
            updatePali()
            preferenceGroup {
                val enabled = prefs.enabledLayouts()
                lateinit var burmese: android.widget.Switch
                for (layout in TypingLanguage.all) {
                    val caption = if (layout == TypingLanguage.English) {
                        settingText(layout.preference, "တိုင်းရင်းသားဘာသာစကားများအတွက် ă၊ ṭ၊ ā၊ ø စသည့် အက္ခရာများကို ဖိထားပြီး ရိုက်နိုင်သည်။")
                    } else layout.preference
                    val toggle = settingSwitch(caption, layout in enabled) { checked ->
                        if (prefs.setLayout(layout, checked)) {
                            burmese.isChecked = true
                            Toast.makeText(this@RegionalLanguages,
                                "အနည်းဆုံး ဘာသာစကားတစ်ခု ဖွင့်ထားရန် လိုအပ်ပါတယ်။", Toast.LENGTH_SHORT).show()
                        }
                        updatePali()
                    }
                    if (layout == TypingLanguage.Burmese) burmese = toggle
                    item(toggle, 0)
                }
            }
            preferenceGroup("အပိုအက္ခရာများ") {
                item(pali, 0)
            }
        }
    }
}

class Preferences : MBoardActivity() {
    private val prefs by lazy { Prefs(this) }
    private lateinit var soundSettings: Button
    private lateinit var soundVolume: Button
    private val tapSounds by lazy { TapSounds(this) }
    private val sizing = mutableMapOf<Adjustment, Button>()

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        page("Keyboard Preferences", titleAppearance = android.R.style.TextAppearance_Material_Title) {
            preferenceGroup("စာရိုက်ရန်") {
                choose("caps", "အင်္ဂလိပ်စာလုံးကြီးနှင့်စခြင်း", prefs.caps.ordinal,
                    "ပိတ်ထားမည်", "စာကြောင်းအစတွင်သာ", "မြန်မာစာနောက် ပထမဆုံးအင်္ဂလိပ်စာလုံး",
                    "မြန်မာစာလုံးနောက် အင်္ဂလိပ်စာလုံးတိုင်း",
                    examples = listOf("hello. see you soon.", "The team meets today.",
                        "ဒီနေ့ Team meeting", "ဒီနေ့ Team Meeting"))
                toggle("correctAA", "◌ာ / ◌ါ ကို အလိုအလျောက်ပြင်ရန်")
                toggle("spacing", "နှစ်ဘာသာကြား Space ခြားရန်", true)
                toggle("doubleSpace", "Space နှစ်ချက်ဖြင့် ပုဒ်မထည့်ရန်", true)
            }
            preferenceGroup("ကီးဘုတ်ပုံစံ") {
                toggle("numbers", "၁၂၃ ဂဏန်းတန်း")
                toggle("emojiRow", "Emoji တန်း")
                toggle("hints", "အစားထိုးအက္ခရာများ ပြရန်")
                choose("alternates", "Double-tap နဲ့ အစားထိုးအက္ခရာရွေး", prefs.alternates,
                    "အသုံးမပြုပါ", "မြန်မာအတွက်သာ အသုံးပြုမည်", "နှစ်ဘာသာလုံး အသုံးပြုမည်")
                for (setting in Adjustment.entries) {
                    val button = settingRow(setting.preferenceTitle, kind = RowKind.CHOICE) {
                        resizeDialog(prefs, setting, ::updateSizing)
                    }
                    sizing[setting] = button
                    item(button, 0)
                }
            }
            preferenceGroup("အသံနှင့် တုန်ခါမှု") {
                choice("ခလုတ်နှိပ်သံ", TapSound.entries.map { it.label }, prefs.tapSound.ordinal) {
                    prefs.tapSound = TapSound.entries[it]
                    updateSoundStatus()
                }
                soundVolume = choice("ခလုတ်နှိပ်သံ အတိုးအကျယ် (Tap Sound Volume)",
                    TapVolume.entries.map { it.label }, prefs.tapVolume.ordinal, preview = true) {
                    prefs.tapVolume = TapVolume.entries[it]
                    tapSounds.play(prefs.tapVolume)
                }
                soundSettings = settingRow("Android အသံဆက်တင်", kind = RowKind.PAGE) {
                    try {
                        startActivity(Intent(Settings.ACTION_SOUND_SETTINGS))
                    } catch (_: ActivityNotFoundException) {
                        startActivity(Intent(Settings.ACTION_SETTINGS))
                    }
                }
                item(soundSettings, 0)
                choice("ခလုတ်နှိပ်ချိန်တုန်ခါမှု (Haptic Feedback)",
                    listOf("ပိတ်ထားမည်", "ဖိ၍ရွေးချိန်တွင်သာ", "နှိပ်လိုက်တိုင်း"), prefs.hapticMode) {
                    prefs.set("haptic", it)
                    strengthControls?.invoke()
                }
                if (prefs.haptics.available) strengthSlider()
                choose("hold", "ဖိထားရန်လိုအပ်ချိန် (Long-press Delay)", prefs.holdIndex, "တို", "ပုံမှန်", "ရှည်")
            }
            preferenceGroup("စာရိုက်အကူအညီ") {
                toggle("quickPaste", "Quick Paste အကြံပြုရန်", true)
                item(settingSwitch("Clipboard history", prefs.clipboardHistory) {
                    prefs.set(Prefs.HISTORY, it)
                }.apply {
                    text = settingText("Clipboard history", "ကီးဘုတ်ပိတ်ထားလည်း ကူးထားသောစာ ၁၀ ခုအထိ " +
                        "တစ်နာရီကြာ မှတ်ထားမည်။ ကြည့်ရန် ကီးဘုတ်ပေါ်ရှိ စာညှပ်ပုံကို နှိပ်ပါ။ " +
                        "လျှို့ဝှက်စာများ ပါနိုင်သည်။ ပိတ်လျှင် မှတ်တမ်းပျက်မည်။")
                }, 0)
                val emoji = settingSwitch("Emoji အကြံပြုရန်", prefs.emojiSuggestions) {
                    prefs.set("emojiSuggestions", it)
                }.apply { isEnabled = prefs.suggest }
                item(settingSwitch("စာလုံးအကြံပြုရန်", prefs.suggest) {
                    prefs.set("suggest", it)
                    emoji.isEnabled = it
                }, 0)
                item(emoji, 0)
                toggle("autoReplace", "အတိုကောက် အစားထိုးရန် (Space)")
                item(settingRow("ကိုယ်ပိုင်အဘိဓာန်", kind = RowKind.PAGE) {
                    startActivity(Intent(this@Preferences, PersonalWords::class.java))
                }, 0)
                item(settingRow("စာလုံးမှတ်သားမှုနှင့် မှတ်တမ်း", kind = RowKind.PAGE) {
                    startActivity(Intent(this@Preferences, Learning::class.java))
                }, 0)
            }
        }
    }

    private var strengthControls: (() -> Unit)? = null

    private fun LinearLayout.strengthSlider() {
        val title = "တုန်ခါမှုအား (Haptic Strength)"
        val slider = SeekBar(context).apply {
            max = 18
            isHapticFeedbackEnabled = false
        }
        val value = label("", 15f, colors.ink, true)
        val custom = settingSwitch(title, prefs.hapticPercent != null) { enabled ->
            prefs.hapticPercent = if (enabled) 50 else null
            strengthControls?.invoke()
            prefs.haptics.preview(this)
        }
        item(custom, 0)
        val controls = row().apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            weighted(slider, height = dp(48))
            addView(value, dp(54), -2)
            addView(action("Reset") { custom.isChecked = false })
        }
        item(controls, 0)
        fun showPercent(percent: Int) {
            value.text = getString(R.string.size_percent, percent)
            slider.contentDescription = "Haptic Strength " + value.text
        }
        fun refresh() {
            val percent = prefs.hapticPercent
            val enabled = prefs.hapticMode != 0
            custom.isEnabled = enabled
            custom.alpha = if (enabled) 1f else 0.5f
            custom.text = settingText(title, when {
                percent == null -> "စနစ်အတိုင်း (System)"
                prefs.haptics.amplitudeControl -> "စိတ်ကြိုက် (Custom)"
                else -> "တုန်ခါချိန် (Pulse duration)"
            })
            controls.visibility = if (percent == null) View.GONE else View.VISIBLE
            controls.children.forEach { it.isEnabled = enabled }
            if (percent != null) {
                slider.progress = (percent - 10) / 5
                showPercent(percent)
            }
        }
        strengthControls = ::refresh
        refresh()
        slider.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onStartTrackingTouch(bar: SeekBar) = Unit
            override fun onStopTrackingTouch(bar: SeekBar) = Unit
            override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                if (!fromUser || !bar.isEnabled) return
                val percent = 10 + progress * 5
                prefs.hapticPercent = percent
                showPercent(percent)
                prefs.haptics.preview(bar)
            }
        })
    }

    override fun onResume() {
        super.onResume()
        updateSizing()
        updateSoundStatus()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && ::soundSettings.isInitialized) updateSoundStatus()
    }

    override fun onDestroy() {
        tapSounds.release()
        super.onDestroy()
    }

    private fun updateSoundStatus() {
        val mode = prefs.tapSound
        soundVolume.visibility = if (mode == TapSound.MBOARD) View.VISIBLE else View.GONE
        if (mode == TapSound.MBOARD) tapSounds.prepare() else tapSounds.release()
        if (mode == TapSound.OFF) {
            soundSettings.visibility = View.GONE
            return
        }
        val audio = getSystemService(AudioManager::class.java)
        val reasons = buildList {
            when (audio.ringerMode) {
                AudioManager.RINGER_MODE_SILENT -> add("Silent mode")
                AudioManager.RINGER_MODE_VIBRATE -> add("Vibrate mode")
                else -> if (audio.isStreamMute(AudioManager.STREAM_SYSTEM) ||
                    audio.getStreamVolume(AudioManager.STREAM_SYSTEM) == 0) add("System အသံပိတ်ထားသည်")
            }
            if (mode == TapSound.SYSTEM &&
                Settings.System.getInt(contentResolver, Settings.System.SOUND_EFFECTS_ENABLED, 1) == 0)
                add("Touch sounds ပိတ်ထားသည်")
        }
        soundSettings.visibility = if (reasons.isEmpty()) View.GONE else View.VISIBLE
        soundSettings.text = settingText("Android အသံဆက်တင်", reasons.joinToString(" · "))
    }

    private fun LinearLayout.toggle(key: String, caption: CharSequence, default: Boolean = false) {
        item(settingSwitch(caption, prefs.flag(key, default)) {
            prefs.set(key, it)
            if (key == "numbers" || key == "hints") updateSizing()
        }, 0)
    }

    private val Adjustment.preferenceTitle get() = when (this) {
        Adjustment.HEIGHT -> "ကီးဘုတ်အမြင့်"
        Adjustment.BURMESE -> "မြန်မာကီးစာလုံးအရွယ်အစား"
        Adjustment.ENGLISH -> "အင်္ဂလိပ်ကီးစာလုံးအရွယ်အစား"
    }

    private fun updateSizing() {
        for ((setting, button) in sizing) {
            val value = minOf(setting.read(prefs), setting.portraitLimit(this, prefs))
            button.text = settingText(setting.preferenceTitle, getString(R.string.size_percent, value), colors.accent)
        }
    }

    private fun LinearLayout.choose(key: String, caption: String, initial: Int, vararg choices: String,
        examples: List<String>? = null) {
        choice(caption, choices.toList(), initial, examples) { index -> prefs.set(key, index) }
    }

    private fun LinearLayout.choice(caption: String, values: List<String>, initial: Int,
        examples: List<String>? = null, preview: Boolean = false, save: (Int) -> Unit): Button {
        var selected = initial
        val button = settingRow(caption, values[selected], kind = RowKind.CHOICE) { view ->
            val rows = object : ArrayAdapter<String>(context, android.R.layout.simple_list_item_single_choice, values) {
                override fun getView(position: Int, recycled: View?, parent: ViewGroup): View {
                    val row = super.getView(position, recycled, parent) as TextView
                    row.setSingleLine(false)
                    row.setTextColor(colors.ink)
                    (row as? android.widget.CheckedTextView)?.checkMarkTintList =
                        android.content.res.ColorStateList.valueOf(colors.accent)
                    row.layoutParams.height = ViewGroup.LayoutParams.WRAP_CONTENT
                    row.minimumHeight = dp(52)
                    row.preferenceTypography(dp(18))
                    row.text = settingText(values[position], examples?.get(position))
                    return row
                }
            }
            val picker = AlertDialog.Builder(this@Preferences).setTitle(caption)
                .setSingleChoiceItems(rows, selected) { dialog, which ->
                    selected = which
                    save(which)
                    (view as Button).text = settingText(caption, values[which], colors.accent)
                    if (!preview) dialog.dismiss()
                }.setNegativeButton("ပိတ်ရန်", null).show()
            if (preview) picker.listView.isSoundEffectsEnabled = false
        }
        item(button, 0)
        return button
    }
}

class Learning : MBoardActivity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val prefs = Prefs(this)
        page("စာလုံးမှတ်သားမှုနှင့် မှတ်တမ်း", titleAppearance = android.R.style.TextAppearance_Material_Title) {
            preferenceGroup("စာလုံးမှတ်သားမှု") {
                item(settingSwitch("ဤစက်တွင် စာလုံးများ မှတ်သားရန်", prefs.flag("learn", true)) {
                    prefs.set("learn", it)
                }, 0)
                item(settingRow("မှတ်သားထားသော စာလုံးများ", kind = RowKind.PAGE) {
                    startActivity(Intent(this@Learning, PersonalWords::class.java)
                        .putExtra(PersonalWords.LEARNED, true))
                }, 0)
            }
            item(label("စာလုံးအကြံပြုမှုကို ဖွင့်ထားမှသာ မှတ်သားပေးပါမည်။ ရွေးထားသော စာလုံးများ၊ ရိုက်ထားသော အင်္ဂလိပ်စာလုံးများနှင့် အဘိဓာန်တွင်ပါသော မြန်မာစာလုံးများကို ရှေ့စာလုံး နှစ်လုံးအထိ တွဲ၍ ဤစက်တွင်သာ မှတ်သားပါမည်။ ပိတ်လိုက်လျှင် မှတ်သားထားသော စာလုံးများကို မသုံးတော့ပါ။",
                14f, colors.muted).apply { setLineSpacing(dp(6).toFloat(), 1f) })
            preferenceGroup("Email & Websites") {
                item(settingSwitch("Email & URL Suggestions", prefs.addressSuggestions) {
                    prefs.set("addressSuggestions", it)
                }, 0)
                item(settingSwitch("Remember Emails & Websites", prefs.rememberAddresses) {
                    prefs.set("rememberAddresses", it)
                }, 0)
                item(settingRow("Clear Saved Addresses & Websites", icon = R.drawable.ic_trash) {
                    AlertDialog.Builder(this@Learning).setTitle("Clear remembered emails and websites?")
                        .setNegativeButton("Cancel", null)
                        .setPositiveButton("Clear") { _, _ ->
                            prefs.data.edit().remove(org.eimg.mboard.editor.Addresses.KEY).apply()
                        }.show()
                }, 0)
            }
            preferenceGroup("Emoji") {
                item(settingSwitch("နောက်ဆုံးသုံးထားသော Emoji များကို မှတ်ထားရန်",
                    prefs.flag("rememberEmoji", true)) { prefs.set("rememberEmoji", it) }, 0)
                item(settingRow("Emoji မှတ်တမ်း ဖျက်ရန်", icon = R.drawable.ic_trash) {
                    AlertDialog.Builder(this@Learning).setTitle("Emoji မှတ်တမ်းကို ဖျက်မလား။")
                        .setNegativeButton("မဖျက်ပါ", null)
                        .setPositiveButton("ဖျက်မည်") { _, _ ->
                            prefs.data.edit().remove("recents").apply()
                            android.widget.Toast.makeText(context, "Emoji မှတ်တမ်းကို ဖျက်ပြီးပါပြီ။",
                                android.widget.Toast.LENGTH_SHORT).show()
                        }.show()
                }, 0)
            }
        }
    }
}
