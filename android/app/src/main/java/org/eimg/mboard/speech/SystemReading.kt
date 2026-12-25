package org.eimg.mboard.speech

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import org.eimg.mboard.engine.isMyanmarWord
import java.util.Locale

/** Only constructed after Play. The selected Android engine receives no preview text. */
internal class SystemReading(private val text: String, private val language: String,
                            private val started: () -> Unit, private val finish: (String) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private var engine: TextToSpeech? = null
    private var ready = false
    private var paused = false
    private var speed = 1f
    private var generation = 0
    private var offset = 0
    private var base = 0
    private val timeout = Runnable { finish(UNAVAILABLE) }

    fun start(context: Context, rate: Float) {
        speed = rate
        main.postDelayed(timeout, 15000)
        engine = TextToSpeech(context) { status ->
            main.post {
                val tts = engine ?: return@post
                val voice = if (status == TextToSpeech.SUCCESS) offline(tts.voices.orEmpty(), language) else null
                if (voice == null || tts.setVoice(voice) != TextToSpeech.SUCCESS ||
                    tts.setOnUtteranceProgressListener(listener) != TextToSpeech.SUCCESS) {
                    finish(UNAVAILABLE)
                    return@post
                }
                main.removeCallbacks(timeout)
                ready = true
                if (!paused) speak()
            }
        }
    }

    // Some engines omit word ranges. In that case resume at the current chunk.
    private val listener = object : UtteranceProgressListener() {
        private fun current(id: String?, action: () -> Unit) {
            main.post { if (engine != null && id == generation.toString()) action() }
        }
        override fun onStart(id: String?) = current(id) { main.removeCallbacks(timeout); started() }
        override fun onRangeStart(id: String?, start: Int, end: Int, frame: Int) = current(id) {
            if (base + start in base until boundary) offset = base + start
        }
        override fun onDone(id: String?) = current(id) {
            offset = boundary
            if (offset == text.length) finish("") else speak()
        }
        override fun onError(id: String?) = current(id) { finish(UNAVAILABLE) }
        // Only onDone may advance a multi-section note. Local pauses and stops
        // invalidate the utterance ID before calling the engine.
        override fun onStop(id: String?, interrupted: Boolean) = current(id) { finish(INTERRUPTED) }
    }

    private var boundary = 0
    private fun speak() {
        val tts = engine ?: return
        base = offset
        val limit = minOf(text.length, base + TextToSpeech.getMaxSpeechInputLength())
        val end = text.indexOfAny(charArrayOf('.', '!', '?', '。', '！', '？', '\n'), base + 120)
        boundary = when {
            end in base until limit -> end + 1
            text[limit - 1].isHighSurrogate() -> limit - 1
            else -> limit
        }
        main.postDelayed(timeout, 15000)
        if (offline(listOfNotNull(tts.voice), language) == null || tts.setSpeechRate(speed) != TextToSpeech.SUCCESS ||
            tts.speak(text.substring(base, boundary), TextToSpeech.QUEUE_FLUSH, null, (++generation).toString()) != TextToSpeech.SUCCESS)
            finish(UNAVAILABLE)
    }

    fun update(pause: Boolean, rate: Float) {
        if (paused == pause && speed == rate) return
        paused = pause
        speed = rate
        if (!ready) return
        generation++
        main.removeCallbacks(timeout)
        engine?.stop()
        if (!paused) speak()
    }

    fun close() {
        main.removeCallbacks(timeout)
        val tts = engine ?: return
        engine = null
        tts.stop()
        tts.shutdown()
    }

    companion object {
        const val UNAVAILABLE = "No offline voice available."
        const val INTERRUPTED = "Playback interrupted."

        fun offline(voices: Collection<Voice>, language: String): Voice? {
            val locale = Locale.forLanguageTag(when (language) {
                "zh", "zh-Hans" -> "zh-CN"
                "zh-Hant" -> "zh-TW"
                else -> language
            })
            return voices.filter {
                it.locale.language == locale.language && (locale.country.isEmpty() || locale.country == it.locale.country) &&
                    !it.isNetworkConnectionRequired && TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features.orEmpty() &&
                    "legacySetLanguageVoice" !in it.features.orEmpty()
            }.maxWithOrNull(compareBy<Voice> { language == "en" && it.locale == Locale.US }.thenBy { it.quality })
        }

        fun detect(text: String): String? = when {
            text.any { it.isMyanmarWord() } -> null
            text.any { it in '\u0e01'..'\u0e5b' } -> "th"
            text.any { it in '\u3041'..'\u30ff' } -> "ja"
            text.any { it in '\uac00'..'\ud7a3' } -> "ko"
            text.any { it in '\u4e00'..'\u9fff' } -> "zh-CN"
            else -> null
        }
    }
}
