package org.eimg.mboard.speech

import android.content.Context
import android.media.MediaMetadataRetriever
import org.eimg.mboard.translation.Passage
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal data class SavedReading(
    val text: String, val voice: ReadingVoice, val speed: Float,
    val id: UUID = UUID.randomUUID(), val created: Long = System.currentTimeMillis()
) {
    init {
        Passage.validate(text)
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
    fun encode(app: Context, cancelled: AtomicBoolean, render: ((ShortArray) -> Unit) -> Unit): Long {
        val temp = File(app.noBackupFilesDir, "preparing.m4a")
        val output = audio(app)
        val folder = output.parentFile!!
        check(folder.isDirectory || folder.mkdirs())
        try {
            val rate = ReadingRate(speed)
            AacWriter(temp, 24000, capacity = 2).use { writer ->
                render { pcm ->
                    check(!cancelled.get())
                    writer.write(rate.convert(pcm), cancelled)
                }
                check(!cancelled.get() && writer.finish())
            }
            val length = duration(temp)
            check(length > 0)
            synchronized(publication) {
                check(!cancelled.get() && metadata(app).isFile && temp.renameTo(output))
            }
            return length
        } finally { temp.delete() }
    }

    companion object {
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
                    val json = JSONObject(file.readText())
                    val voice = ReadingVoice.entries.first { it.id == json.getString("voice") }
                    SavedReading(json.getString("text"), voice, json.getDouble("speed").toFloat(),
                        id, json.getLong("created"))
                } catch (_: java.io.FileNotFoundException) { null }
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

/** Match the reader's AudioTrack playbackRate at a standard AAC sample rate.
 * Carry the fractional source position across model windows. */
internal class ReadingRate(speed: Float) {
    private val step = (speed * 10).toInt()
    private var position = 0
    private var previous: Short = 0
    fun convert(samples: ShortArray): ShortArray {
        if (step == 10 || samples.isEmpty()) return samples
        val end = (samples.size - 1) * 10
        val result = ShortArray((end - position + step).coerceAtLeast(0) / step) {
            val i = Math.floorDiv(position, 10)
            val fraction = position - i * 10
            val a = if (i < 0) previous else samples[i]
            val b = if (fraction == 0) a else samples[i + 1]
            position += step
            ((a * (10 - fraction) + b * fraction) / 10).toShort()
        }
        position -= samples.size * 10
        previous = samples.last()
        return result
    }
}
