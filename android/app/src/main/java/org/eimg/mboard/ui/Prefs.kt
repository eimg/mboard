package org.eimg.mboard.ui

import android.content.Context
import android.os.Build
import org.eimg.mboard.engine.Caps

internal class Prefs(context: Context) {
    companion object {
        const val HISTORY = "clipboardHistory"
        const val PERSONAL = "proPersonal"
        const val PRO_ENABLED = "proEnabled"
        private const val RESUME_INVITATION = "proResumeInvitation"
        private const val PRO_SESSION = "proSession"
        private const val PERSONAL_REVISION = "personalRevision"
    }
    private val app = context.applicationContext
    val data = app.getSharedPreferences("keyboard", Context.MODE_PRIVATE)
    // Use the ordinary default only when the key is absent. Never treat a
    // malformed privacy or billing switch as consent or crash the IME.
    fun flag(key: String, fallback: Boolean = false) = try {
        data.getBoolean(key, fallback)
    } catch (_: ClassCastException) { false }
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
    fun position(landscape: Boolean): DockPosition {
        val key = if (landscape) "landscape" else "portrait"
        return DockPosition(data.getInt(key + "Lift", 0).coerceIn(0, 80),
            data.getInt(key + "Width", 100).coerceIn(50, 100),
            data.getInt(key + "Alignment", 50).coerceIn(0, 100))
    }

    fun saveSize(landscape: Boolean, height: Int, position: DockPosition) {
        val key = if (landscape) "landscape" else "portrait"
        data.edit().putInt("heightPercent", height).putInt(key + "Lift", position.lift)
            .putInt(key + "Width", position.width).putInt(key + "Alignment", position.alignment).apply()
    }

    val appearance get() = choice("appearance", 0, 3)
    val systemColors get() = Build.VERSION.SDK_INT >= 31 && flag("systemColors", true)
    val theme get() = choice("theme", 0, BoardStyle.names.size)
    val focus get() = choice("focus", 50, 101)
    val caps get() = Caps.entries[choice("caps", Caps.MIXED.ordinal, Caps.entries.size)]
    fun enabledLayouts(restricted: Boolean = false): List<TypingLanguage> =
        TypingLanguage.all.filter { layout ->
            (restricted && layout.regional == null) || flag(layout.preferenceKey, layout.regional == null)
        }.ifEmpty { listOf(TypingLanguage.Burmese) }

    fun setLayout(layout: TypingLanguage, enabled: Boolean): Boolean {
        val restoreBurmese = !enabled && enabledLayouts() == listOf(layout)
        data.edit().apply {
            putBoolean(layout.preferenceKey, enabled)
            if (restoreBurmese) putBoolean(TypingLanguage.Burmese.preferenceKey, true)
        }.apply()
        return restoreBurmese
    }

    fun savedLayout(enabled: List<TypingLanguage>): TypingLanguage {
        val code = data.getString("regionalKeyboard", null)
        val my = myanmar
        return enabled.firstOrNull { it.my == my && it.regional?.code == code }
            ?: enabled.first().also { saveLayout(it) }
    }

    fun saveLayout(layout: TypingLanguage) {
        data.edit().putBoolean("my", layout.my).putString("regionalKeyboard", layout.regional?.code).apply()
    }
    val correctAA get() = flag("correctAA")
    val spacing get() = flag("spacing", true)
    val doubleSpace get() = flag("doubleSpace", true)
    val alternates get() = choice("alternates", 0, 3)
    val supportsPali get() = enabledLayouts().any { it.supportsPali }
    val paliSanskrit get() = flag("paliSanskrit") && supportsPali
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
    // Enrollment survives switching Pro off. Remember the actual switch separately,
    // including across app restarts and replacement of the active key.
    val resumeInvitation get() = personal && proEnabled && flag(RESUME_INVITATION)
    var personal: Boolean
        get() = data.contains(PERSONAL)
        set(value) {
            data.edit().putBoolean(PRO_ENABLED, false).apply {
                putLong(PRO_SESSION, proSession + 1)
                if (value) {
                    if (!personal) putBoolean(RESUME_INVITATION, proEnabled)
                    putBoolean(PERSONAL, false)
                } else {
                    remove(RESUME_INVITATION)
                    remove(PERSONAL)
                }
            }.apply()
        }
    val proSession get() = data.getLong(PRO_SESSION, 0)
    // Deleting or replacing an inactive profile also invalidates any open
    // key picker, without interrupting an unrelated invitation session.
    val personalRevision get() = data.getLong(PERSONAL_REVISION, 0)
    fun profileChanged(provider: String?, voice: String?, writing: String?) {
        data.edit().putString("personalProvider", provider).putString("personalVoice", voice)
            .putString("personalText", writing).putLong(PERSONAL_REVISION, personalRevision + 1).apply {
                if (personal) putLong(PRO_SESSION, proSession + 1)
            }.apply()
    }
    var proEnabled: Boolean
        get() = flag(if (personal) PERSONAL else PRO_ENABLED)
        set(value) {
            // Even an opt-out while Pro is still off cancels a pending activation.
            data.edit().putBoolean(if (personal) PERSONAL else PRO_ENABLED, value)
                .putLong(PRO_SESSION, proSession + 1).apply()
        }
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
