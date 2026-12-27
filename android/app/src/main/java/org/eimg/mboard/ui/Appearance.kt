package org.eimg.mboard.ui

import android.content.Context
import android.content.res.Configuration
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import org.eimg.mboard.speech.savedAudio
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.ComposeView
import androidx.core.view.WindowCompat

/** Only the app's windows override night mode. The IME follows the device in every host. */
abstract class MBoardActivity : ComponentActivity() {
    private var appearance = 0
    private var systemColors = false
    internal val palette by lazy { resolvePalette() }

    override fun attachBaseContext(base: Context) {
        val prefs = Prefs(base)
        appearance = prefs.appearance
        systemColors = prefs.systemColors
        val mode = when (appearance) {
            1 -> Configuration.UI_MODE_NIGHT_NO
            2 -> Configuration.UI_MODE_NIGHT_YES
            else -> return super.attachBaseContext(base)
        }
        super.attachBaseContext(base.createConfigurationContext(Configuration().apply { uiMode = mode }))
    }

    override fun onCreate(state: Bundle?) {
        if (Build.VERSION.SDK_INT >= 31 && systemColors) {
            theme.applyStyle(org.eimg.mboard.R.style.SystemColors, true)
        }
        super.onCreate(state)
        // On Android 12, setting only the navigation flag can drop the
        // theme's status bar flag. Match both sets of icons to the app.
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = !night
            isAppearanceLightNavigationBars = !night
        }
        window.setBackgroundDrawable(ColorDrawable(palette.base))
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT < 35) {
            window.statusBarColor = palette.base
            window.navigationBarColor = if (Build.VERSION.SDK_INT >= 27) palette.base else android.graphics.Color.BLACK
        } else {
            window.isNavigationBarContrastEnforced = false
        }
    }

    override fun onResume() {
        super.onResume()
        if (this is org.eimg.mboard.Practice || this is VoiceNotes || this is SavedAudioActivity)
            savedAudio.resume(this)
    }

    override fun onPause() {
        savedAudio.pause(this)
        super.onPause()
    }

    override fun onStart() {
        super.onStart()
        val prefs = Prefs(this)
        if (appearance != prefs.appearance || systemColors != prefs.systemColors) recreate()
    }
}

// Resolve a small set of Material tones directly. Opening the keyboard never starts Compose.
internal fun Context.resolvePalette(): Palette {
    val fallback = if (night) dark else light
    if (Build.VERSION.SDK_INT < 31 || !Prefs(this).systemColors) return fallback
    val p = if (night) Palette(
        getColor(android.R.color.system_neutral1_900), getColor(android.R.color.system_neutral1_800),
        getColor(android.R.color.system_neutral1_50), getColor(android.R.color.system_neutral2_200),
        getColor(android.R.color.system_accent1_200), getColor(android.R.color.system_accent1_800),
        getColor(android.R.color.system_accent2_700), getColor(android.R.color.system_neutral2_700)
    ) else Palette(
        getColor(android.R.color.system_neutral1_50), getColor(android.R.color.system_neutral1_0),
        getColor(android.R.color.system_neutral1_900), getColor(android.R.color.system_neutral2_700),
        getColor(android.R.color.system_accent1_600), getColor(android.R.color.system_accent1_0),
        getColor(android.R.color.system_accent2_100), getColor(android.R.color.system_neutral2_200)
    )
    // Some system images expose unpopulated theme resources.
    return if (p.ink == p.card || p.onAccent == p.accent) fallback else p
}

internal fun MBoardActivity.material(content: @Composable () -> Unit) = ComposeView(this).apply {
    // The parent owns IME, cutout and system bar padding for both toolkits.
    consumeWindowInsets = false
    val p = palette
    val scheme = (if (night) darkColorScheme() else lightColorScheme()).copy(
        surface = Color(p.base), onSurface = Color(p.ink), surfaceContainer = Color(p.card),
        surfaceContainerHigh = Color(p.card), onSurfaceVariant = Color(p.muted),
        primary = Color(p.accent), onPrimary = Color(p.onAccent), secondary = Color(p.accent),
        primaryContainer = Color(p.soft), onPrimaryContainer = Color(p.ink),
        secondaryContainer = Color(p.soft), onSecondaryContainer = Color(p.ink),
        outline = Color(p.muted), outlineVariant = Color(p.line)
    )
    setContent { MaterialTheme(colorScheme = scheme, content = content) }
}
