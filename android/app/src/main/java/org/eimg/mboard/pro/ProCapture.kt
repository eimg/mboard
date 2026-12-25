package org.eimg.mboard.pro

import android.content.Context
import android.media.AudioRecord
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import org.eimg.mboard.engine.Phrase
import org.eimg.mboard.speech.Silero
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.speech.microphone
import org.eimg.mboard.speech.occupied
import kotlin.concurrent.thread

/** One microphone lease, including across pauses in continuous mode. */
internal open class ProCapture(
    private val app: Context,
    private val continuous: Boolean,
    private val level: (Int) -> Unit,
    private val segment: (ByteArray) -> Unit,
    private val done: (String?) -> Unit
) {
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var stopping = false
    @Volatile private var cancelled = false

    open fun stop() { stopping = true }
    open fun cancel() { cancelled = true }

    open fun start() {
        if (!occupied.compareAndSet(false, true)) return done("မိုက်ကို အသုံးပြုနေပါသည်။")
        thread(name = "Pro capture") {
            val error = try {
                Silero.open(app).use { vad ->
                    if (!cancelled && !stopping) record(vad) else null
                }
            } catch (_: Exception) {
                "အသံဖမ်း၍ မရပါ။ ပြန်စမ်းပါ။"
            } finally {
                occupied.set(false)
            }
            main.post { if (!cancelled) done(error) }
        }
    }

    private fun record(vad: Silero?): String? {
        val mic = app.microphone()
        val rate = mic.sampleRate
        val data = ShortArray(rate / 40)
        try {
            mic.startRecording()
            check(mic.recordingState == AudioRecord.RECORDSTATE_RECORDING)
            var lastMeter = 0L
            var lastRead = SystemClock.elapsedRealtime()
            while (!cancelled && !stopping) {
                Phrase(rate, Phrase.PRO_SECONDS, vad).use { phrase ->
                    while (!cancelled && !stopping && !phrase.finished) {
                        // Leave samples past the segment limit in AudioRecord for the next phrase.
                        val count = mic.read(data, 0, minOf(data.size, phrase.remainingSamples), AudioRecord.READ_NON_BLOCKING)
                        val now = SystemClock.elapsedRealtime()
                        check(count >= 0 && now - lastRead < 3000)
                        if (count == 0) {
                            SystemClock.sleep(10)
                            continue
                        }
                        lastRead = now
                        phrase.push(data, count)
                        if (continuous) phrase.trimLeadingSilence()
                        if (now - lastMeter >= 90) {
                            lastMeter = now
                            val value = phrase.level
                            main.post { if (!cancelled) level(value) }
                        }
                    }
                    if (!continuous && phrase.hasSpeech && !phrase.ready) return VoiceUpdate.Problem.TOO_SHORT
                    if (!cancelled && phrase.ready) {
                        val bytes = phrase.pcm16()
                        main.post { if (cancelled) bytes.fill(0) else segment(bytes) }
                    }
                }
                if (!continuous) break
            }
            return null
        } finally {
            data.fill(0)
            runCatching { mic.stop() }
            mic.release()
        }
    }
}
