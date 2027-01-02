package org.eimg.mboard.pro

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.SpeechPasses
import org.eimg.mboard.speech.SpeechStop
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.ui.Prefs
import org.json.JSONObject
import kotlin.concurrent.thread

/** The microphone and network ends of Pro. Tests replace both. */
internal class ProService(
    val capture: (Context, Boolean, (Int) -> Unit, (ByteArray) -> Unit, (String?) -> Unit) -> ProCapture = ::ProCapture,
    val client: () -> ProClient = ::ProClient,
    val decode: (Context, ByteArray, SpeechStop) -> String = { app, pcm, stop -> SpeechPasses.recover(app, pcm, stop) }
) {
    // Takes ownership of the buffers. Never mutate the upload thread's copy.
    fun recover(context: Context, clips: List<ByteArray>, stop: SpeechStop, done: (String, Boolean) -> Unit) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        SpeechPasses.offlineWork {
            val words = mutableListOf<String>()
            for (audio in clips) {
                try {
                    if (!stop.cancelled) decode(app, audio, stop).trim().takeIf { it.isNotEmpty() }?.let(words::add)
                } catch (_: Exception) {
                    // Preserve any other clips that decoded successfully.
                } catch (_: LinkageError) {
                    // A missing native runtime must not strand the rest of the queue.
                } finally { audio.fill(0) }
            }
            main.post { if (!stop.cancelled) done(words.joinToString(" "), words.size < clips.size) }
        }
    }
}

internal val ProError.recoverable get() = problem == ProProblem.INCOMPATIBLE_VOICE || status == 0 || status == 408 || status == 429 || status in 500..599

/** Run one request off the main thread. The caller checks that its client is still wanted. */
internal fun ProClient.request(main: Handler, work: ProClient.() -> JSONObject, done: (Result<JSONObject>) -> Unit) {
    thread(name = "Pro request") {
        val response = runCatching { work() }
        main.post { done(response) }
    }
}

/** A rejected registration turns Pro off. The next tap uses the offline microphone. */
internal fun Context.proError(failure: Throwable): ProError {
    val error = failure as? ProError ?: ProError(0)
    if (error.status == 401) Prefs(this).proEnabled = false
    return error
}

internal fun String.fitsPro() = codePointCount(0, length) <= 10_000

/** One online phrase with the same contract as offline dictation. Only audio leaves the device. */
internal class ProPhrase(
    context: Context, private val service: ProService, private val current: () -> Boolean,
    private val report: (VoiceUpdate) -> Unit
) : Recording {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val client = service.client()
    private var live = true
    private var heard = false
    private var began = 0L
    private val stop = SpeechStop()
    private var retained: ByteArray? = null
    private var offline: String? = null
    private var failure: String? = null
    private val offer = Runnable { recover() }
    private val capture = service.capture(app, false, { level ->
        if (live) report(VoiceUpdate.Meter(((SystemClock.elapsedRealtime() - began) / 1000).toInt(), level))
    }, ::send, { problem ->
        if (problem != null) fail(problem)
        else if (!heard) fail(VoiceUpdate.Problem.INSUFFICIENT_SPEECH)
    })

    override fun start() {
        began = SystemClock.elapsedRealtime()
        capture.preview = { text ->
            if (live && !heard && current()) report(VoiceUpdate.Draft(text))
        }
        capture.start()
    }

    override fun stop() = capture.stop()

    override fun cancel() {
        if (!live) return
        live = false
        main.removeCallbacks(offer)
        stop.cancel()
        retained?.fill(0)
        retained = null
        capture.cancel()
        client.cancel()
    }

    private fun fail(message: String) {
        if (!live) return
        cancel()
        report(VoiceUpdate.Problem(message))
    }

    private fun recover() {
        if (!live || !current()) return fail(CHANGED)
        main.removeCallbacks(offer)
        retained?.let { audio ->
            retained = null
            service.recover(app, listOf(audio), stop) { words, _ ->
                offline = words
                recover()
            }
            return
        }
        val text = offline ?: return // A pass is already running.
        val error = failure
        if (error != null) {
            if (text.isBlank()) return fail(error)
            cancel()
            report(VoiceUpdate.Result(text, recoveredOffline = true))
        } else if (text.isNotBlank()) {
            report(VoiceUpdate.Draft(text) {
                if (!live || !current()) fail(CHANGED)
                else {
                    cancel()
                    report(VoiceUpdate.Result(text))
                }
            })
        }
    }

    private fun send(audio: ByteArray) {
        heard = true
        // Never upload a phrase after its caret or permission has changed.
        if (!live || !current()) {
            audio.fill(0)
            return fail(CHANGED)
        }
        retained = audio.copyOf()
        main.postDelayed(offer, 2000)
        report(VoiceUpdate.Reading)
        client.request(main, { try { voice(audio, false, "") } finally { audio.fill(0) } }) { response ->
            if (!live) return@request
            // Even an old 401 must not switch off a new activation.
            if (!current()) return@request fail(CHANGED)
            response.fold({ reply ->
                val text = (reply.opt("text") as? String).orEmpty().trim()
                when {
                    text.isEmpty() -> fail(VoiceUpdate.Problem.NO_TRANSCRIPT)
                    else -> {
                        cancel()
                        report(VoiceUpdate.Result(text))
                    }
                }
            }, {
                val error = app.proError(it)
                if (!error.recoverable) fail(error.compact)
                else {
                    failure = error.compact
                    recover()
                }
            })
        }
    }

    companion object {
        const val CHANGED = "စာပြောင်းသွား၍ မထည့်ပါ။"
    }
}
