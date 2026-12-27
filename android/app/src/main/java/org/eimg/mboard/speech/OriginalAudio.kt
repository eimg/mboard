package org.eimg.mboard.speech

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

internal enum class RecordingRetention(val title: String, private val days: Int) {
    OFF("Off", 0), WEEK("7 days", 7), MONTH("30 days", 30), FOREVER("Until I delete them", 0);

    fun expiry(now: Long) = if (days == 0) 0L else now + days * 86_400_000L
    fun save(context: Context) = prefs(context).edit().putString("retention", name).apply()

    companion object {
        private fun prefs(context: Context) = context.getSharedPreferences("lite-audio", Context.MODE_PRIVATE)
        fun selected(context: Context): RecordingRetention {
            val saved = prefs(context).all["retention"] ?: return FOREVER
            return entries.firstOrNull { it.name == saved } ?: OFF
        }
    }
}

internal data class NoteAudio(val file: File, val expires: Long, val paragraphs: List<Int>) {
    fun expired(now: Long = System.currentTimeMillis()) = expires > 0 && expires <= now
    companion object {
        fun directory(context: Context) = File(context.noBackupFilesDir, "note-recordings")
        val validName = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.m4a")
    }
}

/** Only the notes recorder feeds this bounded queue. Never stall capture or save a partial recording. */
internal class OriginalAudio(context: Context, private val rate: Int, private val retention: RecordingRetention) : AutoCloseable {
    private val file = File(NoteAudio.directory(context), UUID.randomUUID().toString() + ".m4a")
    private val writer = AacWriter(file, rate, capacity = 160)
    private var saved = false

    fun append(data: ShortArray, count: Int) = writer.offer(data, count)

    fun finish(paragraphs: List<Int>): NoteAudio? =
        if (writer.finish()) NoteAudio(file, retention.expiry(System.currentTimeMillis()), paragraphs) else null

    // Transfer ownership only after the note and recording reference have committed.
    fun committed() { saved = true }
    override fun close() {
        writer.close()
        if (!saved) file.delete()
    }
}

/** A live microphone must never wait. Offline synthesis can wait for a small bounded queue. */
internal class AacWriter(private val file: File, private val rate: Int, capacity: Int) : AutoCloseable {
    private val blocks = ArrayBlockingQueue<ShortArray>(capacity)
    @Volatile private var ended = false
    @Volatile private var failed = false
    private val writer = FutureTask<Unit> {
        try { encode() } catch (_: Exception) { failed = true }
    }
    init { Thread(writer, "Lite audio encoder").start() }

    fun offer(data: ShortArray, count: Int) {
        if (!failed && !ended && !blocks.offer(data.copyOf(count))) failed = true
    }

    fun write(data: ShortArray, cancelled: java.util.concurrent.atomic.AtomicBoolean) {
        while (!failed && !ended && !writer.isDone && !cancelled.get()) {
            if (blocks.offer(data, 30, TimeUnit.MILLISECONDS)) return
        }
        error("Audio encoding interrupted")
    }

    fun finish(): Boolean {
        ended = true
        try { writer.get() } catch (_: Exception) { return false }
        return !failed && file.length() > 0
    }

    override fun close() {
        failed = true
        ended = true
        runCatching { writer.get() }
        while (true) (blocks.poll() ?: break).fill(0)
    }

    private fun encode() {
        check(file.parentFile!!.let { it.isDirectory || it.mkdirs() })
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, 1).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, 32000)
        }
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        try {
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val muxer = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            try {
                val info = MediaCodec.BufferInfo()
                var track = -1
                var frames = 0L
                var eos = false
                var stalls = 0
                var block: ShortArray? = null
                var offset = 0
                while (!failed) {
                    var advanced = false
                    if (!eos) {
                        if (block == null) block = blocks.poll(30, TimeUnit.MILLISECONDS)
                        val data = block
                        if (data != null || (ended && blocks.isEmpty())) {
                            val input = codec.dequeueInputBuffer(10_000)
                            if (input >= 0) {
                                advanced = true
                                val time = frames * 1_000_000L / rate
                                if (data == null) {
                                    check(frames > 0)
                                    codec.queueInputBuffer(input, 0, 0, time, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                    eos = true
                                } else {
                                    val buffer = codec.getInputBuffer(input)!!.order(ByteOrder.nativeOrder()).asShortBuffer()
                                    val count = minOf(data.size - offset, buffer.remaining())
                                    check(count > 0)
                                    buffer.put(data, offset, count)
                                    codec.queueInputBuffer(input, 0, count * 2, time, 0)
                                    offset += count
                                    frames += count
                                    if (offset == data.size) { data.fill(0); block = null; offset = 0 }
                                }
                            }
                        } else advanced = true
                    }
                    val output = codec.dequeueOutputBuffer(info, if (eos) 10_000L else 0L)
                    if (output == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        track = muxer.addTrack(codec.outputFormat)
                        muxer.start()
                        advanced = true
                    } else if (output >= 0) {
                        try {
                            if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0)
                                muxer.writeSampleData(track, codec.getOutputBuffer(output)!!, info)
                        } finally { codec.releaseOutputBuffer(output, false) }
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            muxer.stop()
                            return
                        }
                        advanced = true
                    }
                    stalls = if (advanced) 0 else stalls + 1
                    check(stalls < 300)
                }
            } finally { muxer.release() }
        } finally { codec.release() }
    }
}
