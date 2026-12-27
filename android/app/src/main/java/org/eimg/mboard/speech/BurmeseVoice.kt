package org.eimg.mboard.speech

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.PlaybackParams
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import kotlinx.coroutines.channels.Channel
import org.json.JSONArray
import org.json.JSONObject
import org.eimg.mboard.translation.Passage
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** Each panel owns its pronunciation page, draft, player and replay audio. */
internal class BurmeseVoice(context: Context, private val fast: Boolean = hasRoom(context),
                            private val reader: Boolean = false, private val report: (String, Boolean) -> Unit) {
    private val app = context.applicationContext
    private val voices = ReadingVoices(app)
    private var selected = voices.selected
    private var export: SavedReading? = null
    private val exportPhrases = Channel<String>(capacity = 1)
    var exportDuration = 0L
        private set
    private val main = Handler(Looper.getMainLooper())
    private var frontend: WebView? = null
    private var ready = false
    private var pending: String? = null
    private val pronunciationTimeout = Runnable {
        frontend?.destroy()
        frontend = null
        ready = false
        stop("Couldn’t prepare voice. Try again.")
    }
    private var request: SpeechQueue? = null
    private var cachedText: String? = null
    private var replay: SpeechQueue.Replay? = null
    val idleMillis get() = if (fast) 120_000L else 30_000L
    private var player: AudioTrack? = null
    private var system: SystemReading? = null
    private var routeReceiver: BroadcastReceiver? = null
    private val closed = AtomicBoolean()
    // An opaque token lets a late Stop release only its own session, without
    // retaining a panel, keyboard field, activity or text on the shared worker.
    private val client = Any()

    private fun session(choice: ReadingVoice): Nara {
        val folder = voices.pack(choice).folder
        val current = model
        val voice = if (current != null && current.folder == folder && current.fast == fast) current else {
            releaseIdle()
            Nara(fast, folder).also { model = it }
        }
        owner = client
        // Also bound silent previews and an empty keyboard waiting for Paste.
        expireAfter(idleMillis)
        return voice
    }

    // Listen from Play, including the preparation interval. Each receiver
    // belongs to one request so a delayed broadcast cannot stop a newer read.
    private fun observeRoute(job: SpeechQueue) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY && request === job) {
                    // NotePlayback treats an empty completion as permission to read the next section.
                    stopForReplay()
                    report(SystemReading.INTERRUPTED, false)
                }
            }
        }
        ContextCompat.registerReceiver(app, receiver, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            ContextCompat.RECEIVER_NOT_EXPORTED)
        routeReceiver = receiver
    }

    val playing get() = request?.started == true
    var paused = false
        private set
    var speed = 1f
        set(value) {
            if (field == value) return
            field = value
            system?.update(paused, value)
            try {
                player?.applySpeed()
            } catch (_: RuntimeException) {
                stop("Couldn’t change playback speed. Try again.")
            }
        }

    // The page contains only packaged scripts. No text is in a URL, no JS
    // interface is exposed and web requests and general file access are blocked.
    @SuppressLint("SetJavaScriptEnabled")
    fun prepare() {
        if (closed.get() || frontend != null) return
        val choice = export?.voice ?: selected ?: return
        try {
            val page = WebView(app)
            frontend = page
            page.settings.apply {
                blockNetworkLoads = true
                allowFileAccess = false
                allowContentAccess = false
                javaScriptEnabled = true
            }
            page.webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, url: String) {
                    if (view !== frontend || url != PAGE) return
                    ready = true
                    pronounce()
                }

                override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                    if (view === frontend) {
                        ready = false
                        frontend = null
                        view.destroy()
                        // A retained, idle page or a complete replay no longer needs JS.
                        if (request?.finished == false && system == null) stop("Couldn’t prepare voice.")
                    }
                    return true
                }
            }
            page.loadUrl(PAGE)
            worker.execute {
                if (!closed.get()) {
                    try { session(choice) }
                    catch (_: Exception) { /* Retry on Play. */ }
                    catch (_: LinkageError) { /* Report on Play. */ }
                }
            }
        } catch (_: Exception) {
            frontend?.destroy()
            frontend = null
            stop("Couldn’t prepare voice.")
        }
    }

    // Preparing a preview must never create an AudioTrack. A new preview
    // invalidates both the previous worker and its in-memory replay.
    fun preview(text: String) {
        stopPlayback()
        discardReplay()
        selected = voices.selected
        prepare()
        if (!fast || closed.get() || selected == null) return
        val parts = try { ReadingLimit.KEYBOARD.sections(text) } catch (_: Passage.Problem) { return }
        request = SpeechQueue(text, fast, following = parts.drop(1))
        pending = parts.first()
        main.postDelayed(pronunciationTimeout, 15000)
        pronounce()
    }

    // Dedicated low-memory instance. No preview, player, audio focus or replay cache.
    fun save(item: SavedReading, cached: List<Sentence>? = null) {
        check(!fast && frontend == null && request == null)
        export = item
        val job = SpeechQueue(item.text, false)
        request = job
        if (cached == null) prepare()
        renders.launch {
            try {
                exportDuration = item.encode(app, job.cancelled) { write ->
                    if (cached != null) {
                        cached.forEach { sentence -> sentence.forEach(write) }
                    } else {
                        // Keep one AAC writer and one speed processor. Yield the
                        // shared worker while the page pronounces each section.
                        var wroteAudio = false
                        for (part in ReadingLimit.READER.sections(item.text)) {
                            main.post { requestSection(job, part) }
                            val result = exportPhrases.receive()
                            if (result == "[]") continue
                            session(item.voice).render(JSONArray(result), job.cancelled) { pcm, _, _ ->
                                write(pcm)
                                wroteAudio = true
                            }
                        }
                        check(wroteAudio)
                    }
                }
                main.post { if (request === job) stop() }
            } catch (_: Exception) { failed(job) }
            catch (_: LinkageError) { failed(job) }
        }
    }

    fun changeVoice(choice: ReadingVoice?) {
        if (closed.get()) return
        choice?.let(voices::select)
        selected = voices.selected
        stopPlayback()
        replay = null
        cachedText = null
        report("", false)
        releaseWarmVoice()
    }

    fun play(text: String, language: String? = null, translation: Boolean = false,
             following: List<String> = emptyList(), limit: ReadingLimit = ReadingLimit.DRAFT) {
        if (closed.get() || request?.started == true) return
        // A pack can change between preview and Play. Invalidate silently:
        // reporting a spurious completion would release the new player's focus.
        val choice = voices.selected
        if (selected != choice) {
            stopPlayback()
            discardReplay()
            selected = choice
        }
        val parts = try { limit.sections(text) } catch (e: Passage.Problem) {
            stop(if (e.oversized) limit.message else e.explanation)
            return
        }
        if (language != null) {
            stopPlayback()
            val job = SpeechQueue(text, false)
            request = job
            job.start()
            report(PREPARING, true)
            var started = false
            fun finish(message: String) {
                if (request !== job) return
                if (translation && language == "en" && !started && message == SystemReading.UNAVAILABLE) {
                    val wasPaused = paused
                    stopPlayback()
                    play(text, limit = limit)
                    if (wasPaused && playing) toggle()
                } else stop(message)
            }
            try {
                observeRoute(job)
                val reader = SystemReading(text, language, { started = true; report(READING, true) }, ::finish)
                system = reader
                reader.start(app, speed)
            } catch (_: RuntimeException) { finish(SystemReading.UNAVAILABLE) }
            return
        }
        if (choice == null) {
            stop(VOICE_SETUP)
            return
        }
        if (request?.text != text || following.isNotEmpty()) stopPlayback()
        if (cachedText != text || following.isNotEmpty() || parts.size > 1) {
            replay = null
            cachedText = null
        }
        val job = request ?: SpeechQueue(text, fast, replay, parts.drop(1) + following, reader).also {
            request = it
            replay = null
            cachedText = null
            if (!it.finished) {
                pending = parts.first()
                main.postDelayed(pronunciationTimeout, 15000)
            }
        }
        try { observeRoute(job) } catch (_: RuntimeException) {
            stop("Couldn’t start playback. Try again.")
            return
        }
        report(PREPARING, true)
        job.start()
        if (!job.finished) {
            prepare()
            pronounce()
        }
        pump(job)
    }

    private fun requestSection(job: SpeechQueue, text: String) {
        if (request !== job) return
        try { Passage.validate(text) } catch (_: Passage.Problem) {
            return stop(ReadingLimit.DRAFT.message)
        }
        pending = text
        main.postDelayed(pronunciationTimeout, 15000)
        pronounce()
    }

    private fun pronounce() {
        val job = request ?: return
        val text = pending ?: return
        if (!ready) return
        pending = null
        val more = job.remaining.hasNext()
        val choice = export?.voice ?: selected ?: return stop(VOICE_SETUP)
        val page = frontend ?: return
        page.evaluateJavascript("readingPhrases(" + JSONObject.quote(text) + ", phonemize)") { result ->
            if (request !== job) return@evaluateJavascript
            main.removeCallbacks(pronunciationTimeout)
            if (export != null) {
                exportPhrases.trySend(result)
                return@evaluateJavascript
            }
            if (result == "[]") {
                // Punctuation or unsupported script can occupy an entire section.
                if (more) requestSection(job, job.remaining.next())
                else if (job.hasAudio) job.finish()
                else stop("Enter Burmese or English text.")
                return@evaluateJavascript
            }
            renders.launch {
                if (job.cancelled.get()) return@launch
                try {
                    val stream = Nara.Stream(JSONArray(result), job.resumeAt)
                    val start = SystemClock.elapsedRealtime()
                    while (!stream.finished) {
                        // append may suspend for Play or space. Reacquire this
                        // passage's voice on the serial worker after either wait.
                        val window = stream.next(session(choice), job.cancelled)
                        job.append(window.samples, window.phraseEnd, window.sentenceEnd, SystemClock.elapsedRealtime() - start)
                    }
                    // The audio track keeps consuming the same queue across note
                    // sections. Hold at most one section's pronunciation at a time.
                    if (!more) job.finish()
                    else main.post {
                        if (request !== job) return@post
                        requestSection(job, job.remaining.next())
                    }
                } catch (_: Exception) { failed(job) }
                catch (_: LinkageError) { failed(job) }
                finally {
                    // A long section can occupy the serial worker beyond the
                    // original deadline. Rendering time is never idle time.
                    if (owner === client) expireAfter(idleMillis)
                }
            }
        }
    }

    private fun failed(job: SpeechQueue) {
        if (job.cancelled.get()) return
        main.post { if (request === job) stop("Couldn’t generate speech. Try again.") }
    }

    private fun AudioTrack.applySpeed() {
        playbackParams = PlaybackParams().setSpeed(speed).setPitch(1f)
            .setAudioFallbackMode(PlaybackParams.AUDIO_FALLBACK_MODE_FAIL)
    }

    private fun startTrack(): AudioTrack {
        val track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            .setAudioFormat(AudioFormat.Builder().setSampleRate(24000)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(maxOf(12000, 2 * AudioTrack.getMinBufferSize(24000,
                AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT))).build()
        player = track
        if (speed != 1f) track.applySpeed()
        return track
    }

    // Short nonblocking writes let Stop, Pause and switching fields take effect
    // immediately. The model worker runs ahead only until the bounded queue fills.
    private fun pump(job: SpeechQueue) {
        if (request !== job || paused) return
        try {
            // Count work on the next sentence toward the initial head start.
            // Only completed sentences can reach the audio device.
            if (player == null && !job.ready(speed)) {
                main.postAtTime({ pump(job) }, job, SystemClock.uptimeMillis() + 25)
                return
            }
            while (true) {
                val sentence = job.peek() ?: break
                val window = sentence[job.windowIndex]
                val track = player ?: startTrack()
                val n = track.write(window, job.offset, window.size-job.offset, AudioTrack.WRITE_NON_BLOCKING)
                check(n >= 0)
                if (n == 0) break
                if (job.written == 0L) {
                    // Prime the hardware buffer before starting its playback clock.
                    track.play()
                    report(READING, true)
                }
                job.written += n
                job.offset += n
                if (job.offset == window.size) {
                    if (++job.windowIndex == sentence.size) {
                        job.consumed()
                        job.windowIndex = 0
                    }
                    job.offset = 0
                }
            }
            if (job.finished && job.peek() == null && (player?.playbackHeadPosition ?: 0) >= job.written) {
                stop()
                return
            }
            main.postAtTime({ pump(job) }, job, SystemClock.uptimeMillis() + 25)
        } catch (_: RuntimeException) { stop("Couldn’t play speech. Try again.") }
    }

    fun toggle() {
        val job = request?.takeIf { it.started } ?: return
        paused = !paused
        system?.let {
            report(if (paused) "Paused" else PREPARING, true)
            it.update(paused, speed)
            return
        }
        main.removeCallbacksAndMessages(job)
        try {
            if (paused) player?.pause() else player?.play()
        } catch (_: IllegalStateException) {
            stop("Couldn’t play speech. Try again.")
            return
        }
        report(if (paused) "Paused" else if (player == null) PREPARING else READING, true)
        if (!paused) pump(job)
    }

    private fun stopPlayback() {
        if (request != null && system == null && export == null) {
            worker.execute { if (owner === client) expireAfter(idleMillis) }
        }
        if (export != null) exportPhrases.cancel()
        system?.close()
        system = null
        main.removeCallbacks(pronunciationTimeout)
        routeReceiver?.let { app.unregisterReceiver(it) }
        routeReceiver = null
        request?.let {
            it.cancel()
            main.removeCallbacksAndMessages(it)
        }
        pending = null
        request = null
        paused = false
        val track = player ?: return
        player = null
        try {
            track.pause()
            track.flush()
        } catch (_: IllegalStateException) {
            // An invalid track can also reject pause during cleanup.
        } finally {
            track.release()
        }
    }

    fun cachedAudio(item: SavedReading): List<Sentence>? =
        replay?.takeIf { it.complete && selected == item.voice && cachedText == item.text }?.sentences

    // Keep the reader usable after another operation needs the model's memory.
    fun releaseReaderResources() {
        if (request != null) stop()
        discardReplay()
        frontend?.destroy()
        frontend = null
        ready = false
        releaseWarmVoice()
    }

    fun discardReplay() {
        cachedText = null
        replay = null
    }

    fun stopForReplay() {
        val job = request
        if (job != null) {
            job.recorded()?.let {
                replay = it
                cachedText = job.text
            }
        }
        stopPlayback()
    }

    fun stop(message: String = "") {
        if (message.isEmpty()) stopForReplay() else stopPlayback()
        report(message, false)
    }

    fun cancel() {
        if (closed.getAndSet(true)) return
        stopPlayback()
        frontend?.destroy()
        frontend = null
        replay = null
        cachedText = null
        if (!fast || export != null) {
            worker.execute { if (owner === client) releaseIdle() }
        }
    }

    companion object {
        const val VOICE_SETUP = "မြန်မာစာ ဖတ်ပြရန် အသံတစ်မျိုး ရယူပါ။"
        private const val READING = "အသံထွက်ဖတ်နေသည်"
        const val PREPARING = "ခဏစောင့်ပါ..."
        private const val PAGE = "file:///android_asset/nara/android.html"
        private val pool = lazy {
            // Windows renew the idle deadline. Drop cancelled timers immediately.
            ScheduledThreadPoolExecutor(1).apply { removeOnCancelPolicy = true }
        }
        private val worker by pool
        private val renders by lazy { CoroutineScope(SupervisorJob() + worker.asCoroutineDispatcher()) }
        // All clients already render serially. Keep a single pair of ONNX
        // sessions across the app and IME. Nara holds no per-passage state.
        private var model: Nara? = null
        private var owner: Any? = null
        private var expiry: ScheduledFuture<*>? = null

        private fun expireAfter(milliseconds: Long) {
            expiry?.cancel(false)
            expiry = worker.schedule({ releaseIdle() }, milliseconds, TimeUnit.MILLISECONDS)
        }

        private fun releaseIdle() {
            expiry?.cancel(false)
            expiry = null
            owner = null
            model?.close()
            model = null
        }

        fun releaseWarmVoice() {
            if (pool.isInitialized()) worker.execute { releaseIdle() }
        }

        private fun hasRoom(context: Context): Boolean {
            val manager = context.getSystemService(ActivityManager::class.java) ?: return false
            val memory = ActivityManager.MemoryInfo().also { manager.getMemoryInfo(it) }
            val mib = 1024L * 1024
            return !manager.isLowRamDevice && !memory.lowMemory &&
                memory.totalMem >= 5120 * mib && memory.availMem > memory.threshold + 512 * mib
        }
    }
}
