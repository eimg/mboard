package org.eimg.mboard.ui

import android.content.Context
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings
import android.view.HapticFeedbackConstants
import android.view.View

internal class KeyboardHaptics(context: Context, private val prefs: Prefs) {
    private val vibrator = context.getSystemService(Vibrator::class.java)
    val available by lazy { vibrator?.hasVibrator() == true }
    val amplitudeControl by lazy { vibrator?.hasAmplitudeControl() == true }

    fun play(view: View, alternate: Boolean = false) {
        if (prefs.hapticMode == 1 && !alternate) return
        preview(view)
    }

    @Suppress("DEPRECATION")
    fun preview(view: View) {
        if (prefs.hapticMode == 0) return
        val percent = prefs.hapticPercent
        if (percent == null || vibrator == null || !available) {
            view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            return
        }
        // Direct vibration bypasses View's global feedback check.
        if (Settings.System.getInt(view.context.contentResolver, Settings.System.HAPTIC_FEEDBACK_ENABLED, 1) == 0) return
        val effect = if (amplitudeControl) {
            VibrationEffect.createOneShot(12L, (percent * 255 + 50) / 100)
        } else {
            // Fixed-amplitude motors ignore amplitude. Vary the pulse from 2 to 20 ms.
            VibrationEffect.createOneShot(percent / 5L, VibrationEffect.DEFAULT_AMPLITUDE)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
        } else {
            vibrator.vibrate(effect, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
        }
    }
}
