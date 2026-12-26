package org.eimg.mboard.engine

import java.nio.FloatBuffer
import java.nio.LongBuffer
import kotlin.math.sqrt

/** Score a complete 32 ms frame at the capture rate. Owned by the capture worker. */
internal fun interface VoiceDetector {
    fun probability(samples: ShortArray, offset: Int, stride: Int): Float
}

internal fun ShortArray.mono16k(i: Int, stride: Int): Float {
    val value = if (stride == 1) this[i].toFloat() else
        (this[i].toInt() + this[i + 1] + this[i + 2]) / 3f
    return value / 32768f
}

/** No platform dependencies. Bound live audio and cap silence after speech. */
internal class Phrase(
    private val rate: Int, val limit: Int = SECONDS, private var detector: VoiceDetector? = null
) : AutoCloseable {
    init {
        require(rate == HZ || rate == HZ * 3)
        require(limit == KEYBOARD_SECONDS || limit == SECONDS || limit == PRO_SECONDS)
    }
    private val pcm = ShortArray(rate * limit)
    private var count = 0
    private var voiced = 0
    private var analyzed = 0
    private var lastVoice = 0
    private var run = 0
    private var noise = -1.0
    var level = 0
        private set
    val elapsed get() = count / rate
    private var previewVoice = 0
    private var previewAt = 0
    val hasSpeech get() = voiced >= rate * 12 / 100
    val finished get() = finished(quick = false)
    fun finished(quick: Boolean): Boolean {
        val pause = if (quick) 11 else 17
        return count == pcm.size || if (hasSpeech) silence >= rate * pause / 10 else count >= rate * 6
    }
    val samples get() = count
    val remainingSamples get() = pcm.size - count
    val silence get() = if (run > 0) 0 else analyzed - lastVoice
    fun tail(length: Int) = pcm.copyOfRange(count - length, count)
    fun trimSilence(keep: Int) {
        check(!hasSpeech && keep <= silence)
        val removed = analyzed - keep
        pcm.copyInto(pcm, 0, removed, count)
        pcm.fill(0, count - removed, count)
        count -= removed
        analyzed = keep
        lastVoice = 0
        voiced = 0
    }

    // A continuous recording can outlast the six-second no-speech timeout.
    // Keep a short lead-in so a word starting just before it isn't split.
    fun trimLeadingSilence() {
        if (!hasSpeech && samples >= rate && silence >= rate / 2) trimSilence(rate * 3 / 10)
    }

    // These frames have already advanced the recurrent voice detector.
    fun seedContext(samples: ShortArray) {
        check(count == 0)
        samples.copyInto(pcm)
        count = samples.size
        analyzed = count
    }
    val ready get() = count >= rate * 45 / 100 && hasSpeech

    // Only snapshot new speech. A slow decoder skips frames instead of queuing them.
    fun takePreview(): Boolean {
        if (finished || !ready || voiced == previewVoice || count - previewAt < rate * 7 / 10) return false
        previewAt = count
        previewVoice = voiced
        return true
    }

    fun push(chunk: ShortArray, size: Int) {
        require(size in 0..chunk.size)
        val n = minOf(size, pcm.size - count)
        if (n == 0) return
        chunk.copyInto(pcm, count, 0, n)
        count += n
        var power = 0.0
        for (i in 0 until n) power += (chunk[i].toInt() * chunk[i].toInt()).toDouble()
        val rms = sqrt(power / n)
        level = (sqrt(rms / 5000) * 100).toInt().coerceIn(0, 100)
        // Non-blocking mic reads can split any frame, even a 48 kHz sample triple.
        while (true) {
            val model = detector
            val frame = if (model == null) rate / 100 else VAD_SAMPLES * (rate / HZ)
            if (count - analyzed < frame) break
            val active = if (model == null) aboveBackground(frame) else {
                val score = try {
                    model.probability(pcm, analyzed, rate / HZ).also { check(it in 0f..1f) }
                } catch (_: Exception) {
                    // Resume at this exact sample if the runtime rejects a frame.
                    detector = null
                    run = 0
                    continue
                }
                score >= if (run == 0) 0.5f else 0.35f
            }
            analyzed += frame
            run = if (active) run + frame else 0
            // A single transient cannot restart the pause. Credit the whole confirmed run.
            val confirm = if (model == null) rate / 25 else 2 * frame
            if (run >= confirm) {
                voiced += if (run == confirm) run else frame
                lastVoice = analyzed
            }
        }
    }

    // A bounded, adaptive energy fallback for devices that cannot run the VAD graph.
    private fun aboveBackground(frame: Int): Boolean {
        var power = 0.0
        for (i in analyzed until analyzed + frame) power += pcm[i].toDouble() * pcm[i]
        val rms = sqrt(power / frame)
        val floor = minOf(rms, 600.0)
        // The first fallback frame can occur mid-phrase, after a model failure.
        noise = if (noise < 0) floor else noise + (floor - noise) * 0.18
        return rms > maxOf(0.006 * 32768, noise * 2)
    }

    /** Android normally converts to 16 kHz. Average triples on 48 kHz-only routes. */
    fun export(out: FloatBuffer) {
        check(ready)
        out.clear()
        val stride = rate / HZ
        for (i in 0 until count - stride + 1 step stride) {
            out.put(pcm.mono16k(i, stride))
        }
        out.flip()
    }

    /** The Pro endpoint expects raw 16 kHz signed little-endian samples, without a WAV header. */
    fun pcm16(): ByteArray {
        check(ready)
        val stride = rate / HZ
        val out = java.nio.ByteBuffer.allocate(count / stride * 2).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until count - stride + 1 step stride) {
            out.putShort((pcm.mono16k(i, stride) * 32768f).toInt().toShort())
        }
        return out.array()
    }

    override fun close() {
        detector = null
        pcm.fill(0)
        count = 0
        voiced = 0
        previewVoice = 0
        previewAt = 0
        level = 0
        analyzed = 0
        lastVoice = 0
        run = 0
        noise = -1.0
    }
    companion object {
        const val VAD_SAMPLES = 512
        const val HZ = 16000
        const val PRO_SECONDS = 30
        const val KEYBOARD_SECONDS = 15
        const val SECONDS = 20
    }
}

/** CTC greedy collapse. Blank resets the repeat gate. */
internal object Transcript {
    fun decode(frames: LongBuffer, vocabulary: List<String>, leading: Int = 0, trailing: Int = 0): String {
        var previous = -1
        var skip = leading
        return buildString {
            while (frames.remaining() > trailing) {
                val id = frames.get()
                require(id in 0L until vocabulary.size.toLong())
                val token = id.toInt()
                if (skip-- <= 0 && token != previous && token != 0) {
                    append(if (token == 1) "\uFFFD" else vocabulary[token])
                }
                previous = token
            }
        }.trim()
    }

    fun insertion(at: Window, text: String, spacing: Boolean): String {
        require(at.collapsed && text.isNotBlank())
        val prefix = if (spacing && at.left.lastOrNull()?.isLatinLetter() == true) " " else ""
        val suffix = if (spacing && at.right.firstOrNull()?.isLatinLetter() == true) " " else ""
        return prefix + text + suffix
    }
}
