package org.eimg.mboard.speech

import android.content.Context
import android.media.MediaMetadataRetriever
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.eimg.mboard.readStoredJson
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal data class SavedReading(
    val text: String, val voice: ReadingVoice, val speed: Float,
    val id: UUID = UUID.randomUUID(), val created: Long = System.currentTimeMillis()
) {
    init {
        ReadingLimit.READER.validate(text)
        require(speed == 0.8f || speed == 1f || speed == 1.2f)
    }

    fun metadata(app: Context) = File(app.noBackupFilesDir, "readings/$id.json")
    fun audio(app: Context) = File(app.filesDir, "saved-audio/$id.m4a")

    // Publish a complete immutable request before acknowledging a save. Never read
    // the rest of the library on the keyboard's critical path.
    fun save(app: Context) {
        val target = metadata(app)
        val folder = target.parentFile!!
        check(folder.isDirectory || folder.mkdirs())
        val temp = File(folder, "$id.tmp")
        try {
            val bytes = JSONObject().put("text", text).put("voice", voice.id)
                .put("speed", speed.toDouble()).put("created", created).toString().toByteArray()
            temp.outputStream().use { it.write(bytes); it.fd.sync() }
            check(!target.exists() && temp.renameTo(target))
        } finally { temp.delete() }
    }

    fun delete(app: Context) = synchronized(publication) {
        val file = audio(app)
        check(!file.exists() || file.delete())
        check(metadata(app).delete())
    }

    // The serial Nara worker owns this staging file. It is outside the directory
    // exposed to FileProvider and can be overwritten safely after process death.
    suspend fun encode(app: Context, cancelled: AtomicBoolean, render: suspend ((ShortArray) -> Unit) -> Unit): Long = encoding.withLock {
        check(!cancelled.get())
        val temp = File(app.noBackupFilesDir, "preparing.m4a")
        val output = audio(app)
        val folder = output.parentFile!!
        check(folder.isDirectory || folder.mkdirs())
        try {
            val rate = ReadingRate(speed)
            AacWriter(temp, 24000, capacity = 2).use { writer ->
                render { pcm ->
                    check(!cancelled.get())
                    rate.convert(pcm)?.let { writer.write(it, cancelled) }
                }
                rate.finish()?.let { writer.write(it, cancelled) }
                check(!cancelled.get() && writer.finish())
            }
            val length = duration(temp)
            check(length > 0)
            synchronized(publication) {
                check(!cancelled.get() && metadata(app).isFile && temp.renameTo(output))
            }
            length
        } finally { temp.delete() }
    }

    companion object {
        // Pronouncing the next section yields the worker while the writer is open.
        private val encoding = Mutex()
        private val publication = Any()

        fun load(app: Context, current: () -> Boolean = { true }): List<SavedReading> {
            val root = File(app.noBackupFilesDir, "readings")
            if (!root.exists()) return emptyList()
            return checkNotNull(root.listFiles()).mapNotNull { file ->
                if (!current()) return emptyList()
                if (file.extension != "json") return@mapNotNull null
                try {
                    val id = UUID.fromString(file.nameWithoutExtension)
                    require(file.name == "$id.json")
                    // Allow six bytes per escaped character plus the fixed metadata.
                    require(file.length() <= 6L * ReadingLimit.READER.bytes + 1024)
                    val json = readStoredJson<JSONObject>(file.readBytes().decodeToString(throwOnInvalidSequence = true))
                    // Coercing a damaged field could synthesize text the user never saved.
                    val text = json.get("text") as? String ?: return@mapNotNull null
                    val voice = ReadingVoice.entries.first { it.id == json.get("voice") }
                    val speed = json.get("speed") as? Number ?: return@mapNotNull null
                    val created = json.get("created")
                    require(created is Int || created is Long)
                    SavedReading(text, voice, speed.toFloat(), id, (created as Number).toLong())
                } catch (_: java.io.FileNotFoundException) { null }
                catch (_: java.nio.charset.CharacterCodingException) { null }
                catch (_: org.json.JSONException) { null }
                catch (_: IllegalArgumentException) { null }
                catch (_: NoSuchElementException) { null }
            }.sortedWith(compareByDescending<SavedReading> { it.created }.thenBy { it.id })
        }

        fun duration(file: File): Long {
            if (file.length() == 0L) return 0
            return try {
                val media = MediaMetadataRetriever()
                try {
                    media.setDataSource(file.path)
                    if (media.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) != "yes") 0
                    else media.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
                } finally { media.release() }
            } catch (_: Exception) { 0 }
        }
    }
}

/** Keep one time stretcher across phrase boundaries and drain its tail once per file. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal class ReadingRate(speed: Float) {
    private val sonic = if (speed == 1f) null else SonicAudioProcessor().apply {
        setSpeed(speed)
        setPitch(1f)
        configure(AudioProcessor.AudioFormat(24000, 1, C.ENCODING_PCM_16BIT))
        flush()
    }
    private var input = ByteBuffer.allocateDirect(0)

    fun convert(samples: ShortArray): ShortArray? {
        if (samples.isEmpty()) return null
        // AacWriter clears each consumed block. Never hand it the replay cache.
        val processor = sonic ?: return samples.copyOf()
        val bytes = samples.size * 2
        if (input.capacity() < bytes) input = ByteBuffer.allocateDirect(bytes).order(ByteOrder.nativeOrder())
        input.clear()
        input.limit(bytes)
        input.asShortBuffer().put(samples)
        processor.queueInput(input)
        return drain(processor)
    }

    fun finish(): ShortArray? {
        val processor = sonic ?: return null
        processor.queueEndOfStream()
        return drain(processor).also { check(processor.isEnded) }
    }

    private fun drain(processor: SonicAudioProcessor): ShortArray? {
        val pcm = processor.output.asShortBuffer()
        if (!pcm.hasRemaining()) return null
        return ShortArray(pcm.remaining()).also { pcm.get(it) }
    }
}
