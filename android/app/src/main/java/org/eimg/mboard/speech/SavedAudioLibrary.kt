package org.eimg.mboard.speech

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.eimg.mboard.MBoardApplication
import java.util.UUID
import java.util.concurrent.Executors

internal val Context.savedAudio get() = (applicationContext as MBoardApplication).savedAudio

internal enum class AudioState { WAITING, PREPARING, READY, MISSING_VOICE, FAILED }
internal data class LibraryItem(val reading: SavedReading, val state: AudioState, val duration: Long = 0)

/** All scheduling decisions are made on the main thread. Disk access is serialized
 * independently of synthesis so Save never waits for the current passage. */
internal class SavedAudioLibrary(private val app: Context) {
    private val disk = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    // More than one window can be resumed on a tablet. Each one owns its callbacks.
    private class Observer(val changed: () -> Unit, val interrupted: () -> Unit)
    private val foreground = mutableMapOf<Any, Observer>()
    private val busy = mutableSetOf<Any>()
    private var renderer: BurmeseVoice? = null
    var reader: BurmeseVoice? = null
    private var rendering: UUID? = null
    private var priority: UUID? = null
    @Volatile private var revision = 0
    private var loading = false
    private val start = Runnable { prepareNext() }
    var items = emptyList<LibraryItem>()
        private set
    var problem: String? = null
    private val releaseText = Runnable { if (foreground.isEmpty()) items = emptyList() }

    private fun changed() = foreground.values.toList().forEach { it.changed() }

    fun resume(owner: Any, changed: () -> Unit = {}, interrupted: () -> Unit = {}) {
        main.removeCallbacks(releaseText)
        foreground[owner] = Observer(changed, interrupted)
        refresh()
    }

    fun pause(owner: Any) {
        if (foreground.remove(owner) == null) return
        if (foreground.isEmpty()) {
            priority = null
            revision++
            loading = false
            interrupt()
            // Keep quick tab switches cheap, but do not retain a private library
            // for the rest of a keyboard-only process's lifetime.
            main.postDelayed(releaseText, 12000)
        }
    }

    fun busy(owner: Any, value: Boolean) {
        if (value) {
            busy.add(owner)
            foreground.values.toList().forEach { it.interrupted() }
            interrupt()
        } else if (busy.remove(owner)) schedule()
    }

    fun save(reading: SavedReading, result: (Boolean) -> Unit) {
        disk.execute {
            val saved = try { reading.save(app); true } catch (_: Exception) { false }
            main.post {
                if (saved && foreground.isNotEmpty()) {
                    items = listOf(LibraryItem(reading, AudioState.WAITING)) + items.filterNot { it.reading.id == reading.id }
                    changed()
                    schedule()
                }
                result(saved)
            }
        }
    }

    fun delete(entries: List<LibraryItem>) {
        val ids = entries.mapTo(mutableSetOf()) { it.reading.id }
        if (rendering in ids) interrupt()
        if (priority in ids) priority = null
        disk.execute {
            var failed = false
            for (entry in entries) try { entry.reading.delete(app) } catch (_: Exception) { failed = true }
            main.post { if (failed) { problem = "Couldn’t delete saved audio."; changed() } }
        }
        refresh()
    }

    // Only inspected on the disk executor. Recheck missing and changed files on
    // foreground entry without reopening a media decoder on every scroll.
    private data class Stamp(val size: Long, val modified: Long, val duration: Long)
    private val cache = mutableMapOf<UUID, Stamp>()
    private var recovered = false

    fun refresh() {
        if (foreground.isEmpty()) return
        loading = true
        val version = ++revision
        val failures = items.filter { it.state == AudioState.FAILED }.map { it.reading.id }.toSet()
        disk.execute {
            val result = try {
                if (!recovered) {
                    // No renderer runs before the first foreground scan.
                    app.noBackupFilesDir.resolve("preparing.m4a").delete()
                    app.noBackupFilesDir.resolve("readings").listFiles()?.filter { it.extension == "tmp" }
                        ?.forEach { it.delete() }
                    recovered = true
                }
                val readings = SavedReading.load(app) { version == revision }
                cache.keys.retainAll(readings.map { it.id }.toSet())
                val voices by lazy { ReadingVoices(app).installed() }
                readings.map { item ->
                    if (version != revision) return@execute
                    val file = item.audio(app)
                    val size = file.length()
                    val modified = file.lastModified()
                    val stamp = cache[item.id]?.takeIf { it.size == size && it.modified == modified }
                        ?: Stamp(size, modified, SavedReading.duration(file)).also { cache[item.id] = it }
                    val state = when {
                        stamp.duration > 0 -> AudioState.READY
                        item.voice !in voices -> AudioState.MISSING_VOICE
                        item.id in failures -> AudioState.FAILED
                        else -> AudioState.WAITING
                    }
                    LibraryItem(item, state, stamp.duration)
                }
            } catch (_: Exception) { null }
            main.post {
                if (revision != version) return@post
                loading = false
                if (result == null) problem = "Couldn’t load saved audio."
                else items = result.map {
                    if (it.reading.id == rendering) it.copy(state = AudioState.PREPARING) else it
                }
                changed()
                schedule()
            }
        }
    }

    fun prioritize(id: UUID) {
        priority = id
        // Interrupt publishes a change synchronously. Observers would cancel
        // a queued Play or Share if they still saw the previous failure.
        update(id, AudioState.WAITING, onlyFailed = true)
        if (rendering != id) interrupt()
        schedule()
    }

    fun cancelRequest() { priority = null }

    private fun update(id: UUID, state: AudioState, duration: Long = 0, onlyFailed: Boolean = false) {
        items = items.map {
            if (it.reading.id == id && (!onlyFailed || it.state == AudioState.FAILED))
                LibraryItem(it.reading, state, duration) else it
        }
        changed()
    }

    private fun interrupt() {
        main.removeCallbacks(start)
        renderer?.cancel()
        renderer = null
        val id = rendering ?: return
        rendering = null
        update(id, AudioState.WAITING)
    }

    private fun available() = foreground.isNotEmpty() && busy.isEmpty() && renderer == null && !loading

    private fun schedule() {
        main.removeCallbacks(start)
        if (available() && items.any { it.state == AudioState.WAITING })
            main.postDelayed(start, if (priority == null) 1000L else 0L)
    }

    private fun prepareNext() {
        if (!available()) return
        if (occupied.get()) { main.postDelayed(start, 1000L); return }
        val entry = items.firstOrNull { it.reading.id == priority && it.state == AudioState.WAITING }
            ?: items.firstOrNull { it.state == AudioState.WAITING } ?: return
        val item = entry.reading
        val id = item.id
        lateinit var voice: BurmeseVoice
        voice = BurmeseVoice(app, fast = false) { error, _ ->
            if (renderer !== voice) return@BurmeseVoice
            voice.cancel()
            renderer = null
            rendering = null
            if (priority == id) priority = null
            if (error.isEmpty()) {
                update(id, AudioState.READY, voice.exportDuration)
            } else {
                update(id, if (item.voice in ReadingVoices(app).installed()) AudioState.FAILED else AudioState.MISSING_VOICE)
            }
            if (loading) refresh() else schedule()
        }
        renderer = voice
        rendering = id
        update(id, AudioState.PREPARING)
        val cached = reader?.cachedAudio(item)
        if (cached == null) reader?.releaseReaderResources() ?: BurmeseVoice.releaseWarmVoice()
        voice.save(item, cached)
    }
}
