package org.eimg.mboard.ui

import android.content.Context
import android.os.Build
import org.eimg.mboard.engine.Caps

internal class Prefs(context: Context) {
    companion object {
        const val HISTORY = "clipboardHistory"
        const val PERSONAL = "proPersonal"
        const val PRO_ENABLED = "proEnabled"
        private const val OFFER_PRO = "keyboardSetupOfferPro"
        private const val RESUME_INVITATION = "proResumeInvitation"
        private const val PRO_SESSION = "proSession"
        private const val PERSONAL_REVISION = "personalRevision"
        private const val INVALID_REVISION = Long.MIN_VALUE
    }
    private val app = context.applicationContext
    val data = app.getSharedPreferences("keyboard", Context.MODE_PRIVATE)

    // A single wrong type must not block the keyboard or reset unrelated preferences.
    private inline fun <T> read(invalid: T, value: () -> T): T =
        try { value() } catch (_: ClassCastException) { invalid }

    // Missing switches keep their default. Malformed ones never grant consent.
    fun flag(key: String, fallback: Boolean = false) = read(false) { data.getBoolean(key, fallback) }
    fun number(key: String, fallback: Int) = read(fallback) { data.getInt(key, fallback) }
    fun text(key: String, fallback: String?) = read(fallback) { data.getString(key, fallback) }
    fun fraction(key: String, fallback: Float) =
        read(fallback) { data.getFloat(key, fallback) }.takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: fallback
    private fun revision(key: String) = read(INVALID_REVISION) { data.getLong(key, 0L) }

    fun choice(key: String, fallback: Int, count: Int) =
        number(key, fallback).coerceIn(0, count - 1)
    fun set(key: String, value: Boolean) = data.edit().putBoolean(key, value).apply()
    fun set(key: String, value: Int) = data.edit().putInt(key, value).apply()

    // Earlier versions only saved the managed model labels after registration.
    // This is a UI hint. Only the server can confirm a current grant.
    var managedEnrolled: Boolean
        get() = flag("proEnrolled", (!personal && proEnabled) || data.contains("proVoice"))
        set(value) = set("proEnrolled", value)

    fun dismissProOffer() = set(OFFER_PRO, false)

    fun shouldOfferPro(): Boolean {
        // Missing means no response yet, including upgrades with a selected keyboard.
        if (!flag(OFFER_PRO, true)) return false
        // Model choices survive switching off or losing a grant. A failed
        // registration by itself leaves no model choice and remains eligible.
        if (personal || proEnabled || managedEnrolled || data.contains("proVoice") ||
            data.contains("personalVoice")) {
            dismissProOffer()
            return false
        }
        return true
    }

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
        return DockPosition(number(key + "Lift", 0).coerceIn(0, 80),
            number(key + "Width", 100).coerceIn(50, 100),
            number(key + "Alignment", 50).coerceIn(0, 100))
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
        val code = text("regionalKeyboard", null)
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
        text("recents", "").orEmpty().split(' ').filter(String::isNotEmpty) else emptyList()

    fun recordEmoji(glyph: String) {
        if (!flag("rememberEmoji", true)) return
        val items = (listOf(glyph) + recentEmoji).distinct().take(8)
        data.edit().putString("recents", items.joinToString(" ")).apply()
    }

    val hints get() = flag("hints")
    var heightPercent: Int
        get() = number("heightPercent", if (flag("taller")) 120 else 100).coerceIn(75, 150)
        set(value) = set("heightPercent", value.coerceIn(75, 150))
    // The old Smaller preset changed 21 to 18 on phones. The nearest step is 85%.
    // Once set, even an explicit reset to 100% wins over the legacy flag.
    fun labelPercent(my: Boolean): Int =
        number(if (my) "burmeseLabelPercent" else "englishLabelPercent",
            if (my && flag("small")) 85 else 100).coerceIn(75, 150)

    fun setLabelPercent(my: Boolean, value: Int) =
        set(if (my) "burmeseLabelPercent" else "englishLabelPercent", value.coerceIn(75, 150))
    val holdIndex get() = choice("hold", 0, 3)
    val hold get() = listOf(210L, 335L, 500L)[holdIndex]
    val hapticMode get() = choice("haptic", 2, 3)
    // The obsolete hapticStrength key selected system effects, not amplitudes.
    var hapticPercent: Int?
        get() = number("hapticPercent", 0).takeIf { it in 10..100 && it % 5 == 0 }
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
    val proSession get() = revision(PRO_SESSION)
    // Deleting or replacing an inactive profile also invalidates any open
    // key picker, without interrupting an unrelated invitation session.
    val personalRevision get() = revision(PERSONAL_REVISION)
    fun profileChanged(provider: String?, voice: String?, writing: String?) {
        data.edit().putString("personalProvider", provider).putString("personalVoice", voice)
            .putString("personalText", writing).putLong(PERSONAL_REVISION, personalRevision + 1).apply {
                if (personal) {
                    val session = proSession
                    // Repairing a broken session must not re-enable the saved key.
                    if (session == INVALID_REVISION) putBoolean(PERSONAL, false)
                    putLong(PRO_SESSION, session + 1)
                }
            }.apply()
    }
    var proEnabled: Boolean
        get() = flag(if (personal) PERSONAL else PRO_ENABLED) && proSession != INVALID_REVISION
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
    val addressSuggestions get() = flag("addressSuggestions", true)
    val rememberAddresses get() = flag("rememberAddresses", true)
    val emojiSuggestions get() = flag("emojiSuggestions", true)
    val suggest get() = flag("suggest", true)
    val autoReplace get() = flag("autoReplace")
    val learn get() = suggest && flag("learn", true)
}
