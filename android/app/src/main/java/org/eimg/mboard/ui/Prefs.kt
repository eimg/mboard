package org.eimg.mboard.ui

import android.content.Context
import android.os.Build
import org.eimg.mboard.engine.Caps

internal class Prefs(context: Context) {
    companion object {
        const val HISTORY = "clipboardHistory"
        const val PRO_ENABLED = "proEnabled"
    }
    private val app = context.applicationContext
    val data = app.getSharedPreferences("keyboard", Context.MODE_PRIVATE)
    fun flag(key: String, fallback: Boolean = false) = data.getBoolean(key, fallback)
    fun choice(key: String, fallback: Int, count: Int) =
        data.getInt(key, fallback).coerceIn(0, count - 1)
    fun set(key: String, value: Boolean) = data.edit().putBoolean(key, value).apply()
    fun set(key: String, value: Int) = data.edit().putInt(key, value).apply()

    var myanmar: Boolean
        get() = flag("my", true)
        set(value) = set("my", value)
    var myanmarDigits: Boolean
        get() = flag("numpadMyanmarDigits")
        set(value) = set("numpadMyanmarDigits", value)
    var floating: Boolean
        get() = flag("floating")
        set(value) = set("floating", value)
    val appearance get() = choice("appearance", 0, 3)
    val systemColors get() = Build.VERSION.SDK_INT >= 31 && flag("systemColors", true)
    val theme get() = choice("theme", 0, BoardStyle.names.size)
    val focus get() = choice("focus", 50, 101)
    val caps get() = Caps.entries[choice("caps", Caps.MIXED.ordinal, Caps.entries.size)]
    var englishEnabled: Boolean
        get() = flag("englishEnabled", true)
        set(value) {
            data.edit().apply {
                putBoolean("englishEnabled", value)
                if (!value) putBoolean("my", true)
            }.apply()
        }
    val correctAA get() = flag("correctAA")
    val spacing get() = flag("spacing", true)
    val doubleSpace get() = flag("doubleSpace", true)
    val alternates get() = choice("alternates", 0, 3)
    val paliSanskrit get() = flag("paliSanskrit")
    val taAng get() = flag("taAng")
    val paO get() = flag("paO")
    val numbers get() = flag("numbers")
    val emojiRow get() = flag("emojiRow")
    val recentEmoji get() = if (flag("rememberEmoji", true))
        data.getString("recents", "").orEmpty().split(' ').filter(String::isNotEmpty) else emptyList()

    fun recordEmoji(glyph: String) {
        if (!flag("rememberEmoji", true)) return
        val items = (listOf(glyph) + recentEmoji).distinct().take(8)
        data.edit().putString("recents", items.joinToString(" ")).apply()
    }

    val hints get() = flag("hints")
    var heightPercent: Int
        get() = data.getInt("heightPercent", if (flag("taller")) 120 else 100).coerceIn(75, 150)
        set(value) = set("heightPercent", value.coerceIn(75, 150))
    // The old Smaller preset changed 21 to 18 on phones. The nearest step is 85%.
    // Once set, even an explicit reset to 100% wins over the legacy flag.
    fun labelPercent(my: Boolean): Int =
        data.getInt(if (my) "burmeseLabelPercent" else "englishLabelPercent",
            if (my && flag("small")) 85 else 100).coerceIn(75, 150)

    fun setLabelPercent(my: Boolean, value: Int) =
        set(if (my) "burmeseLabelPercent" else "englishLabelPercent", value.coerceIn(75, 150))
    val holdIndex get() = choice("hold", 0, 3)
    val hold get() = listOf(210L, 335L, 500L)[holdIndex]
    val hapticMode get() = choice("haptic", 2, 3)
    // The obsolete hapticStrength key selected system effects, not amplitudes.
    var hapticPercent: Int?
        get() = data.getInt("hapticPercent", 0).takeIf { it in 10..100 && it % 5 == 0 }
        set(value) {
            if (value == null) data.edit().remove("hapticPercent").apply()
            else set("hapticPercent", value)
        }
    val haptics by lazy { KeyboardHaptics(app, this) }
    var proEnabled: Boolean
        get() = flag(PRO_ENABLED)
        set(value) = set(PRO_ENABLED, value)
    var keyboardDictation: Boolean
        get() = flag("voice", true)
        set(value) {
            if (!value) proEnabled = false
            set("voice", value)
        }
    var tapSound: TapSound
        get() = TapSound.entries[choice("tapSound", if (flag("sound")) TapSound.SYSTEM.ordinal else 0,
            TapSound.entries.size)]
        set(value) = set("tapSound", value.ordinal)
    var tapVolume: TapVolume
        get() = TapVolume.entries[choice("tapVolume", TapVolume.NORMAL.ordinal, TapVolume.entries.size)]
        set(value) = set("tapVolume", value.ordinal)
    val quickPaste get() = flag("quickPaste", true)
    val clipboardHistory get() = flag(HISTORY, true)
    val suggest get() = flag("suggest", true)
    val autoReplace get() = flag("autoReplace")
    val learn get() = suggest && flag("learn")
}
