package org.eimg.mboard.pro

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.ui.Prefs
import org.json.JSONObject
import kotlin.concurrent.thread

/** The microphone and network ends of Pro. Tests replace both. */
internal class ProService(
    val capture: (Context, Boolean, (Int) -> Unit, (ByteArray) -> Unit, (String?) -> Unit) -> ProCapture = ::ProCapture,
    val client: () -> ProClient = ::ProClient
)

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

internal fun String.fitsPro() = codePointCount(0, length) <= 5000

/** One online phrase with the same contract as offline dictation. Only audio leaves the device. */
internal class ProPhrase(
    context: Context, service: ProService, private val current: () -> Boolean,
    private val report: (VoiceUpdate) -> Unit
) : Recording {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val client = service.client()
    private var live = true
    private var heard = false
    private var began = 0L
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
        live = false
        capture.cancel()
        client.cancel()
    }

    private fun fail(message: String) {
        if (!live) return
        cancel()
        report(VoiceUpdate.Problem(message))
    }

    private fun send(audio: ByteArray) {
        heard = true
        // Never upload a phrase after its caret or permission has changed.
        if (!live || !current()) {
            audio.fill(0)
            return fail(CHANGED)
        }
        report(VoiceUpdate.Reading)
        client.request(main, { try { voice(audio, false, "") } finally { audio.fill(0) } }) { response ->
            if (!live) return@request
            response.fold({ reply ->
                val text = (reply.opt("text") as? String).orEmpty().trim()
                when {
                    text.isEmpty() -> fail(VoiceUpdate.Problem.NO_TRANSCRIPT)
                    !current() -> fail(CHANGED)
                    else -> {
                        live = false
                        report(VoiceUpdate.Result(text))
                    }
                }
            }, { fail(app.proError(it).explanation) })
        }
    }

    companion object {
        const val CHANGED = "စာပြောင်းသွား၍ မထည့်ပါ။"
    }
}
