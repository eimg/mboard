package org.eimg.mboard.speech

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import org.eimg.mboard.engine.Phrase
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

internal val occupied = AtomicBoolean()

@SuppressLint("MissingPermission")
internal fun Context.microphone(): AudioRecord {
    check(canRecord())
    val channel = AudioFormat.CHANNEL_IN_MONO
    val encoding = AudioFormat.ENCODING_PCM_16BIT
    for (rate in listOf(Phrase.HZ, 3 * Phrase.HZ)) {
        val minimum = AudioRecord.getMinBufferSize(rate, channel, encoding)
        if (minimum <= 0) continue
        val recorder = try {
            AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, rate, channel,
                encoding, maxOf(minimum * 2, rate / 4))
        } catch (_: IllegalArgumentException) { continue }
        if (recorder.state == AudioRecord.STATE_INITIALIZED) return recorder
        recorder.release()
    }
    error("No supported input")
}

internal fun Context.canRecord() =
    checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

internal sealed interface VoiceUpdate {
    class Meter(val seconds: Int, val level: Int) : VoiceUpdate
    class Draft(val text: String, val insertOffline: (() -> Unit)? = null) : VoiceUpdate
    data object Reading : VoiceUpdate
    class Result(val text: String, val saved: Note? = null, val interrupted: Boolean = false,
                 val audioFailed: Boolean = false, val recoveredOffline: Boolean = false) : VoiceUpdate
    class Problem(val description: String, val pendingStamp: Long? = null, val tooLong: Boolean = false) : VoiceUpdate {
        companion object {
            const val INSUFFICIENT_SPEECH = "မိုက်နားကပ်ပြောပါ။"
            const val TOO_SHORT = "နည်းနည်းကြာကြာ ပြောပါ။"
            const val NO_TRANSCRIPT = "စာမပြောင်းနိုင်ပါ။"
        }
    }
}

/** One foreground owner across the launcher and IME. Never queue a future recording. */
internal interface Recording {
    fun start()
    fun cancel()
    fun stop()
}

internal class Listening(context: Context, private val limit: Int, private val report: (VoiceUpdate) -> Unit) : Recording {
    constructor(context: Context, report: (VoiceUpdate) -> Unit) : this(context, Phrase.SECONDS, report)

    private val app = context.applicationContext
    private val stop = SpeechStop()
    @Volatile private var finish = false

    override fun start() {
        if (!app.canRecord()) return report(VoiceUpdate.Problem("မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။"))
        if (!occupied.compareAndSet(false, true)) {
            return report(VoiceUpdate.Problem("မိုက်ခရိုဖုန်း အသုံးပြုနေပါသည်။ ခဏနေ ပြန်စမ်းပါ။"))
        }
        worker.execute {
            val result = try {
                capture()
            } catch (_: SecurityException) {
                VoiceUpdate.Problem("မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။")
            } catch (_: Throwable) {
                VoiceUpdate.Problem("အသံကို စာအဖြစ် ပြောင်း၍ မရပါ။ မိုက်ခရိုဖုန်းကို စစ်ပြီး ပြန်စမ်းပါ။")
            } finally {
                occupied.set(false)
            }
            update(result)
        }
    }
    override fun stop() { finish = true }
    override fun cancel() { stop.cancel() }

    private fun update(value: VoiceUpdate) {
        if (!stop.cancelled) main.post { if (!stop.cancelled) report(value) }
    }

    private fun capture(): VoiceUpdate = SpeechPasses(app, stop).use { passes ->
        stop.checkActive()
        var owned: Phrase? = null
        try {
            val phrase = Silero.open(app).use { vad ->
                stop.checkActive()
                if (finish) return VoiceUpdate.Problem(VoiceUpdate.Problem.INSUFFICIENT_SPEECH)
                val mic = app.microphone()
                var scratch: ShortArray? = null
                val phrase: Phrase
                try {
                    val rate = mic.sampleRate
                    val data = ShortArray(rate / 40).also { scratch = it }
                    phrase = Phrase(rate, limit, vad).also { owned = it }
                    stop.checkActive()
                    if (finish) return VoiceUpdate.Problem(VoiceUpdate.Problem.INSUFFICIENT_SPEECH)
                    mic.startRecording()
                    check(mic.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                    val start = SystemClock.elapsedRealtime()
                    var last = start - 100L
                    while (!finish && !stop.cancelled && !phrase.finished) {
                        val now = SystemClock.elapsedRealtime()
                        if (now - start > limit * 1000L) break
                        val read = mic.read(data, 0, data.size, AudioRecord.READ_NON_BLOCKING)
                        check(read >= 0)
                        if (read == 0) {
                            SystemClock.sleep(10)
                            continue
                        }
                        phrase.push(data, read)
                        if (!passes.busy && phrase.takePreview() && !app.lowSpeechMemory()) {
                            passes.preview(phrase) { text -> if (!finish) update(VoiceUpdate.Draft(text)) }
                        }
                        if (now - last >= 80) {
                            last = now
                            update(VoiceUpdate.Meter(phrase.elapsed, phrase.level))
                        }
                    }
                } finally {
                    runCatching { mic.stop() }
                    try { mic.release() } finally { scratch?.fill(0) }
                }
                phrase
            }
            stop.checkActive()
            if (!phrase.hasSpeech) return VoiceUpdate.Problem(VoiceUpdate.Problem.INSUFFICIENT_SPEECH)
            if (!phrase.ready) return VoiceUpdate.Problem(VoiceUpdate.Problem.TOO_SHORT)
            if (app.lowSpeechMemory()) return VoiceUpdate.Problem("မှတ်ဉာဏ် မလုံလောက်ပါ။ အခြား app များ ပိတ်ပြီး ပြန်စမ်းပါ။")
            update(VoiceUpdate.Reading)
            val text = passes.finalText(phrase)
            return if (text.isBlank()) VoiceUpdate.Problem(VoiceUpdate.Problem.NO_TRANSCRIPT)
                else VoiceUpdate.Result(text)
        } finally {
            owned?.close()
        }
    }

    companion object {
        private val main = Handler(Looper.getMainLooper())
        private val worker = Executors.newSingleThreadExecutor()
    }
}

internal fun Context.lowSpeechMemory(): Boolean {
    val memory = android.app.ActivityManager.MemoryInfo()
    getSystemService(android.app.ActivityManager::class.java).getMemoryInfo(memory)
    return memory.lowMemory
}

/** The capture worker snapshots PCM while one decoder processes drafts.
 * It waits for any in-flight preview only after releasing the microphone. */
internal class SpeechPasses(
    private val app: Context, private val stop: SpeechStop, seconds: Int = Phrase.SECONDS
) : AutoCloseable {
    private val model = lazy { Freococo(app) }
    private val buffer = ByteBuffer.allocateDirect(Phrase.HZ * seconds * 4)
        .order(ByteOrder.nativeOrder()).asFloatBuffer()
    private var current: java.util.concurrent.Future<*>? = null
    val busy get() = current?.isDone == false
    @Volatile private var ending = false

    // Only the preview executor reads this cache. The capture thread can
    // advance to a new segment while an old preview is finishing.
    private var prefixSegment = -1L
    private val prefix = Prefix()

    // Freeze 15 seconds at a time with one second of context on each
    // side. Only the unfinished tail changes between previews.
    private class Prefix {
        private var offset = 0
        private var text = ""

        fun clear() {
            offset = 0
            text = ""
        }

        fun decode(samples: FloatBuffer, decoder: Freococo, stop: SpeechStop): String {
            val rate = Phrase.HZ
            while (samples.limit() - offset > 16 * rate) {
                val start = maxOf(0, offset - rate)
                val end = offset + 15 * rate
                val part = samples.duplicate().apply { position(start); limit(end + rate) }.slice()
                text += decoder.decode(part, stop, leading = offset - start, trailing = rate)
                offset = end
            }
            val start = maxOf(0, offset - rate)
            val tail = samples.duplicate().apply { position(start) }.slice()
            return text + decoder.decode(tail, stop, leading = offset - start)
        }
    }

    fun preview(phrase: Phrase, segment: Long = 0, show: (String) -> Unit) {
        check(!busy && !ending)
        phrase.export(buffer)
        current = previews.submit {
            // A preview is optional. Give the complete recording its own attempt.
            try {
                if (ending || stop.cancelled) return@submit
                val text = if (phrase.limit <= Phrase.SECONDS) model.value.decode(buffer, stop)
                else {
                    if (prefixSegment != segment) {
                        prefix.clear()
                        prefixSegment = segment
                    }
                    prefix.decode(buffer, model.value, stop)
                }
                if (!ending && !stop.cancelled && text.isNotBlank()) show(text)
            } catch (_: Exception) {
                // The final pass reports recognition errors to the user.
            } catch (_: LinkageError) {
                // A missing preview library must not fail the final pass or close().
            }
        }
    }

    fun finalText(phrase: Phrase): String {
        ending = true
        current?.get()
        stop.checkActive()
        phrase.export(buffer)
        phrase.close()
        return model.value.decode(buffer, stop)
    }

    override fun close() {
        ending = true
        try {
            current?.get()
        } finally {
            buffer.clear()
            while (buffer.hasRemaining()) buffer.put(0f)
            if (model.isInitialized()) model.value.close()
        }
    }

    companion object {
        private val previews = Executors.newSingleThreadExecutor()

        // Use the same serial worker as previews and keep both sides of a
        // long recording within the decoder limit, with overlapping context.
        fun recover(app: Context, pcm: ByteArray, stop: SpeechStop): String {
            val count = pcm.size / 2
            if (count < 7200 || app.lowSpeechMemory()) return ""
            val raw = ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            val samples = ByteBuffer.allocateDirect(count * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
            try {
                while (raw.hasRemaining()) samples.put(raw.get() / 32768f)
                samples.flip()
                return Freococo(app).use { decoder ->
                    if (count <= Phrase.HZ * Phrase.SECONDS) decoder.decode(samples, stop)
                    else Prefix().decode(samples, decoder, stop)
                }
            } finally {
                samples.clear()
                while (samples.hasRemaining()) samples.put(0f)
            }
        }

        fun offlineWork(work: () -> Unit) = previews.execute(work)
    }
}
