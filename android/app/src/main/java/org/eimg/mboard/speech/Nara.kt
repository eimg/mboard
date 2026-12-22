package org.eimg.mboard.speech

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtLoggingLevel
import ai.onnxruntime.OrtSession
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.FloatBuffer
import java.nio.LongBuffer
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/** Nara Mini Mixed INT4/INT8 Windowed. Only used on the serial playback worker. */
internal class Nara(val fast: Boolean, val folder: File) : AutoCloseable {
    private val env = OrtEnvironment.getEnvironment(OrtLoggingLevel.ORT_LOGGING_LEVEL_FATAL, "MBoard")
    private val voice = File(folder, "voice.json").inputStream()
        .bufferedReader().use { JSONObject(it.readText()) }
    private val vocab = voice.getJSONObject("vocab")
    private val centers = voice.getJSONArray("centers")
    private val styles = voice.getJSONArray("styles")

    private fun session(name: String) = OrtSession.SessionOptions().use { opts ->
        opts.setIntraOpNumThreads(3)
        opts.setInterOpNumThreads(1)
        opts.setCPUArenaAllocator(fast)
        opts.setMemoryPatternOptimization(false)
        opts.setSessionLogLevel(OrtLoggingLevel.ORT_LOGGING_LEVEL_FATAL)
        opts.addConfigEntry("session.intra_op.allow_spinning", "0")
        // Open by path so ONNX Runtime resolves the two external weight files locally.
        env.createSession(File(folder, "$name.onnx").absolutePath, opts)
    }

    private class Phrase(val style: FloatArray, val frames: IntArray, val tokens: Int,
                         val prosody: FloatArray, val text: FloatArray) {
        var position = 0
        var overlap: FloatArray? = null
        var gain = 0f
    }

    private fun style(value: FloatArray) =
        OnnxTensor.createTensor(env, FloatBuffer.wrap(value), longArrayOf(1, value.size.toLong()))

    private fun encode(symbols: List<String>): Phrase {
        val ids = symbols.joinToString(" ").mapNotNull { vocab.optLong(it.toString(), -1).takeIf { id -> id >= 0 } }
        require(ids.size in 1..508)
        val index = (0 until centers.length()).minBy { abs(centers.getInt(it) - ids.size) }
        val values = styles.getJSONArray(index)
        val style = FloatArray(values.length()) { values.getDouble(it).toFloat() }
        val input = longArrayOf(0, *ids.toLongArray(), 0)
        OnnxTensor.createTensor(env, LongBuffer.wrap(input), longArrayOf(1, input.size.toLong())).use { tokens ->
            style(style).use { vector ->
                encoder.run(mapOf("tokens" to tokens, "style" to vector)).use { result ->
                    fun output(key: String) = result.get(key).get() as OnnxTensor
                    fun floats(key: String): FloatArray {
                        val data = output(key).floatBuffer
                        return FloatArray(data.remaining()).also { data.get(it) }
                    }
                    val durations = output("durations").longBuffer
                    val counts = IntArray(input.size) { durations.get().toInt().also { require(it in 1..6000) } }
                    require(counts.sum() <= 6000)
                    val frames = IntArray(counts.sum())
                    var pos = 0
                    counts.forEachIndexed { i, n ->
                        frames.fill(i, pos, pos+n)
                        pos += n
                    }
                    return Phrase(style, frames, input.size, floats("prosody"), floats("text"))
                }
            }
        }
    }

    private val encoder = session("encoder")
    private val decoder = try {
        session("decoder")
    } catch (error: Throwable) {
        encoder.close()
        throw error
    }

    override fun close() {
        decoder.close()
        encoder.close()
    }

    private fun decode(phrase: Phrase, cancelled: AtomicBoolean): ShortArray {
        val frames = phrase.frames.size
        val step = if (fast) 144 else 88
        val hop = 600
        val fade = 240
        val pos = phrase.position
        check(!cancelled.get())
        val end = minOf(pos + step, frames)
        val left = maxOf(0, pos-10)
        val right = minOf(frames, end+10)
        fun expand(features: FloatArray): OnnxTensor {
            val channels = features.size / phrase.tokens
            val width = right - left
            val data = FloatArray(channels * width)
            for (c in 0 until channels) for (i in 0 until width) {
                data[c*width+i] = features[c*phrase.tokens + phrase.frames[left+i]]
            }
            return OnnxTensor.createTensor(env, FloatBuffer.wrap(data),
                longArrayOf(1, channels.toLong(), width.toLong()))
        }
        val pcm = style(phrase.style).use { vector ->
            expand(phrase.prosody).use { prosody ->
                expand(phrase.text).use { text ->
                    decoder.run(mapOf("style" to vector, "prosody" to prosody, "text" to text)).use { result ->
                        val audio = (result[0] as OnnxTensor).floatBuffer
                        check(audio.remaining() == (right-left)*hop)
                        val from = (pos-left)*hop - if (pos > 0) fade else 0
                        val to = (end-left)*hop - if (end < frames) fade else 0
                        val samples = FloatArray(to-from)
                        audio.position(from)
                        audio.get(samples)
                        phrase.overlap?.let { tail ->
                            for (i in tail.indices) {
                                val t = i.toFloat() / (tail.size-1)
                                samples[i] = tail[i]*(1-t) + samples[i]*t
                            }
                        }
                        if (end < frames) phrase.overlap = FloatArray(2*fade).also { audio.get(it) }
                        samples
                    }
                }
            }
        }
        if (phrase.gain == 0f) {
            val peak = pcm.maxOf { abs(it) }
            check(peak.isFinite() && peak > 0.0001f)
            phrase.gain = 28000f / peak
        }
        check(!cancelled.get())
        val samples = ShortArray(pcm.size) { (pcm[it]*phrase.gain).toInt().coerceIn(-32768, 32767).toShort() }
        phrase.position = end
        return samples
    }

    class Window(val samples: ShortArray, val phraseEnd: Boolean, val sentenceEnd: Boolean)

    // Only plain arrays and offsets survive a wait. A different client may
    // use or unload the ONNX sessions between two windows of this stream.
    class Stream(private val phrases: JSONArray, private var index: Int = 0) {
        private var phrase: Phrase? = null

        init { require(phrases.length() > 0 && index in 0..phrases.length()) }

        val finished get() = index == phrases.length()

        fun next(model: Nara, cancelled: AtomicBoolean): Window {
            check(!cancelled.get())
            val item = phrases.getJSONObject(index)
            val current = phrase ?: run {
                val symbols = item.getJSONArray("symbols")
                model.encode(List(symbols.length()) { symbols.getString(it) }).also { phrase = it }
            }
            val samples = model.decode(current, cancelled)
            val end = current.position == current.frames.size
            if (end) {
                index++
                phrase = null
            }
            return Window(samples, end, end && item.getBoolean("sentenceEnd"))
        }
    }

    fun render(phrases: JSONArray, cancelled: AtomicBoolean, sink: (ShortArray, Boolean, Boolean) -> Unit) {
        val stream = Stream(phrases)
        while (!stream.finished) {
            val window = stream.next(this, cancelled)
            sink(window.samples, window.phraseEnd, window.sentenceEnd)
        }
    }
}
