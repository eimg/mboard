package org.eimg.mboard.translation

import android.app.ActivityManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.storage.StorageManager
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** One review, accessed on the translation worker only. Never cache incoming translations. */
internal class EnglishPass {
    private var last: Pair<String, Translation>? = null

    fun decode(input: String, incoming: Boolean, work: () -> Translation): Translation {
        if (incoming) return work()
        last?.let { if (it.first == input) return it.second }
        return work().also { if (it.text.isNotBlank()) last = input to it }
    }
}

internal sealed interface Status {
    data class Reading(val message: String, val section: Int = 0, val total: Int = 0) : Status
    data class Result(val review: Translation, val direction: Direction? = null) : Status
    data class Failure(val message: String, val setup: Boolean = false, val missing: Direction? = null,
                       val failedPack: Direction? = null) : Status
}

internal class TranslationJob {
    var section: TranslationJob? = null
    val stopped = AtomicBoolean()
    @Volatile private var checking: ModelPack.Work? = null
    fun cancel() {
        stopped.set(true)
        section?.cancel()
        checking?.cancelled = true
    }
    fun check(work: ModelPack.Work) {
        checking = work
        if (stopped.get()) work.cancelled = true
    }
}

internal data class ModelStatus(
    val ready: Boolean = false, val busy: String? = null,
    val percent: Int = 0, val bytes: Long = 0, val message: String? = null, val hasFiles: Boolean = false,
    val saved: Long = 0, val failed: Boolean = false
)

/** The shared queue ensures installation/removal never races an active read-only mapping. */
internal object Offline {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var invalid = false
    private var verified: List<Long>? = null
    private fun pack(app: Context) = ModelPack(app.noBackupFilesDir.resolve("translator"))
    private fun stamp(files: ModelPack) = files.parts.flatMap { part ->
        val file = files.folder.resolve(part.name)
        listOf(file.length(), file.lastModified())
    }

    fun translate(context: Context, source: String, selection: Direction?,
                  english: EnglishPass = EnglishPass(), update: (Status) -> Unit): TranslationJob {
        val job = TranslationJob()
        val app = context.applicationContext
        fun notify(value: Status) {
            if (!job.stopped.get()) main.post { if (!job.stopped.get()) update(value) }
        }
        if (operation != null) {
            notify(Status.Failure("Model setup is in progress.", setup = true))
            return job
        }
        notify(Status.Reading("Preparing translation…"))
        worker.execute {
            if (job.stopped.get()) return@execute
            var packStage: Direction? = null
            try {
                Passage.validate(source)
                val direction = selection?.resolveSource { Languages.detect(app, source).language }
                    ?: Languages.detect(app, source)
                if (job.stopped.get()) return@execute
                if (direction.language == "my" || direction.from == direction.language) {
                    notify(Status.Result(Translation(source, false, false), direction))
                    return@execute
                }
                val files = pack(app)
                if (direction.usesModel) {
                    files.recover()
                    if (!files.present()) {
                        notify(Status.Failure("Download the English ↔ Burmese model (266 MB) once in MBoard to translate offline.", true))
                        return@execute
                    }
                    if (verified != stamp(files)) {
                        val checking = ModelPack.Work(files.size) { percent, _ ->
                            if (percent % 5 == 0) notify(Status.Reading("Verifying model  ·  $percent%"))
                        }
                        job.check(checking)
                        try {
                            files.verify(checking)
                        } catch (cancel: CancellationException) {
                            throw cancel
                        } catch (_: Exception) {
                            verified = null
                            invalid = true
                            notify(Status.Failure("Model verification failed. Download a fresh copy.", true))
                            return@execute
                        }
                        invalid = false
                        verified = stamp(files)
                    }
                }
                if (job.stopped.get()) return@execute
                val info = ActivityManager.MemoryInfo()
                app.getSystemService(ActivityManager::class.java).getMemoryInfo(info)
                if (info.lowMemory || info.availMem < info.threshold + 32L * 1024 * 1024) {
                    notify(Status.Failure("Not enough memory. Close other apps and try again."))
                    return@execute
                }
                // Only failures in pack lookup or the ML Kit pass can fall back to local English.
                if (direction.extra) {
                    packStage = direction
                    direction.packs.firstOrNull { !Languages.installed(app, it) }?.let { code ->
                        val missing = if (code == direction.language) direction else Direction(true, code)
                        notify(Status.Failure("Download the ${missing.name} pack to translate offline.",
                            missing = missing))
                        return@execute
                    }
                }
                val result = direction.translate(source, { input, my ->
                    packStage = null
                    if (job.stopped.get()) throw CancellationException()
                    english.decode(input, my) {
                        val decoded = Decoder(files.folder, job.stopped).use { decoder ->
                            Passage.translate(input, my, decoder, job.stopped) { n, total ->
                                notify(Status.Reading("Translating offline  ·  $n / $total", n, total))
                            }
                        }
                        if (job.stopped.get()) throw CancellationException()
                        decoded
                    }
                }, { text, from, to ->
                    if (job.stopped.get()) throw CancellationException()
                    packStage = direction
                    Languages.translate(app, text, from, to) { n, total ->
                        if (job.stopped.get()) throw CancellationException()
                        notify(Status.Reading("Translating with ${direction.name}  ·  $n / $total", n, total))
                    }
                })
                notify(Status.Result(result, direction))
            } catch (error: Throwable) {
                if (job.stopped.get()) return@execute
                val failedPack = packStage
                val message = when {
                    error is Passage.Problem -> error.explanation
                    failedPack != null -> "Could not translate with ${failedPack.name}. Try again or choose another language."
                    error is LinkageError -> "Translation is unavailable for this Android runtime."
                    else -> "Could not translate. Try a shorter passage or verify the model."
                }
                notify(Status.Failure(message, failedPack = failedPack))
            }
        }
        return job
    }

    private var state = ModelStatus()
    private var operation: ModelPack.Work? = null
    private val listeners = mutableSetOf<(ModelStatus) -> Unit>()
    private fun publish(new: ModelStatus) {
        state = new
        listeners.toList().forEach { it(state) }
    }

    private fun snapshot(files: ModelPack) = ModelStatus(
        files.present() && !invalid, hasFiles = files.hasFiles(), saved = files.savedBytes())

    fun observe(context: Context, listener: (ModelStatus) -> Unit) {
        listeners.add(listener)
        if (operation != null) {
            listener(state)
            return
        }
        val app = context.applicationContext
        worker.execute {
            val files = pack(app)
            val status = runCatching {
                files.recover()
                snapshot(files)
            }.getOrElse { ModelStatus(message = "Cannot open model storage") }
            main.post {
                if (operation == null && listener in listeners)
                    publish(status.copy(message = status.message ?: state.message, failed = state.failed))
            }
        }
    }

    fun forget(listener: (ModelStatus) -> Unit) { listeners.remove(listener) }
    fun cancel() { operation?.cancelled = true }

    fun download(context: Context) {
        val app = context.applicationContext
        act(app, "Downloading") { files, work ->
            files.recover()
            if (files.present() && !invalid) return@act "Ready for offline translation."
            val storage = app.getSystemService(StorageManager::class.java)
            val bytes = files.downloadSize - files.savedBytes() + files.size
            val available = runCatching {
                storage.getAllocatableBytes(storage.getUuidForPath(app.noBackupFilesDir))
            }.getOrNull()
            if (available != null && bytes > available) throw ModelTransfer.Storage()
            files.download(work)
            verified = stamp(files)
            "Ready for offline translation."
        }
    }

    fun discard(context: Context) {
        act(context.applicationContext, "Discarding") { files, _ ->
            files.discardDownload()
            "Download cancelled."
        }
    }

    fun verify(context: Context) {
        act(context.applicationContext, "Verifying") { files, work ->
            verified = null
            files.verify(work)
            verified = stamp(files)
            "Both SHA-256 checks passed."
        }
    }

    fun remove(context: Context) {
        act(context.applicationContext, "Removing") { files, _ ->
            verified = null
            files.remove()
            "Translation model removed."
        }
    }

    private fun act(app: Context, action: String, run: (ModelPack, ModelPack.Work) -> String) {
        if (operation != null) return
        val files = pack(app)
        val initial = if (action == "Downloading") state.saved else 0L
        val total = if (action == "Downloading") files.downloadSize else files.size
        val work = ModelPack.Work(total) { percent, bytes ->
            // Rechecking a completed tokenizer should not reset the visible resume position.
            if (bytes >= initial || bytes > ModelPack.RELEASE.first().bytes) {
                main.post { publish(state.copy(percent = percent, bytes = bytes)) }
            }
        }
        operation = work
        publish(state.copy(busy = action, percent = (initial * 100 / total).toInt(), bytes = initial,
            message = null, failed = false))
        worker.execute {
            var failed = false
            val message = try {
                work.check()
                run(files, work).also { if (action != "Discarding") invalid = false }
            } catch (_: CancellationException) {
                if (action == "Downloading") "Download paused." else "Cancelled. The installed model was left in place."
            } catch (error: Exception) {
                failed = true
                if (action == "Verifying") invalid = true
                when (action) {
                    "Downloading" -> when {
                        work.cancelled -> "Download paused."
                        error is java.net.UnknownHostException || error is java.net.ConnectException ->
                            "Could not connect to GitHub. Check your connection and try again."
                        error is ModelTransfer.InvalidModel -> "Download failed verification. Try again for a fresh copy."
                        error is ModelTransfer.Storage -> "Not enough space. Free up storage and resume the download."
                        else -> "Download interrupted. Check your connection and available storage, then try again."
                    }
                    "Discarding" -> "Could not discard the download. Try again."
                    "Removing" -> "Could not remove the translation model. Try again."
                    "Verifying" -> "Verification failed. Download a fresh copy."
                    else -> "Could not update the translation model."
                }
            }
            val status = snapshot(files).copy(message = message, failed = failed)
            main.post {
                operation = null
                publish(status)
            }
        }
    }
}
