package org.eimg.mboard.ui

import android.content.Context
import android.view.View
import org.eimg.mboard.R
import org.eimg.mboard.speech.ReadingLimit
import org.eimg.mboard.speech.ReadingVoice
import org.eimg.mboard.speech.SavedReading
import org.eimg.mboard.speech.savedAudio
import org.eimg.mboard.translation.Passage

/** A check is acknowledgement of the on-disk request, independent of playback. */
internal class SaveAudioButton(context: Context, private val feedback: () -> Unit = {},
                               private val changed: () -> Unit = {}, private val error: (String) -> Unit) {
    private data class Input(val text: String, val voice: ReadingVoice, val speed: Float)
    private var input: Input? = null
    var saved: SavedReading? = null
        private set
    private var writing = false
    val button = context.iconButton(R.drawable.ic_save_audio, "Save Audio") { save(context) }.apply {
        background = context.ripple(context.colors.soft, 26)
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }

    fun update(text: String, voice: ReadingVoice?, speed: Float, valid: Boolean) {
        val next = if (valid && voice != null) Input(text, voice, speed) else null
        if (next != null && next == input && saved?.metadata(button.context)?.isFile != false) return
        input = next
        saved = null
        writing = false
        paint()
    }

    private fun paint() {
        button.isEnabled = input != null && !writing && saved == null
        button.alpha = if (input == null) 0.4f else 1f
        button.setImageResource(if (saved != null) R.drawable.ic_check else R.drawable.ic_save_audio)
        button.contentDescription = if (saved != null) "Saved" else "Save Audio"
        changed()
    }

    private fun save(context: Context) {
        val source = input ?: return
        if (writing || saved != null) return
        val item = try {
            SavedReading(source.text, source.voice, source.speed)
        } catch (problem: Passage.Problem) {
            return error(if (problem.oversized) ReadingLimit.READER.message else problem.explanation)
        }
        feedback()
        writing = true
        paint()
        context.savedAudio.save(item) { success ->
            if (input === source) {
                writing = false
                saved = item.takeIf { success }
                paint()
                if (!success) error("Couldn’t save audio. Try again.")
            }
        }
    }
}
