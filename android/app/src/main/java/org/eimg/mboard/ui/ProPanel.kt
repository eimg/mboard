package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.Menu
import android.widget.LinearLayout
import android.widget.PopupMenu
import org.eimg.mboard.R
import org.eimg.mboard.engine.Window
import org.eimg.mboard.pro.*
import org.json.JSONObject
import kotlin.concurrent.thread

@SuppressLint("ViewConstructor")
internal class ProPanel(
    context: Context, close: () -> Unit, private val edit: ProEdit,
    private val readDraft: () -> Window?, private val allowed: () -> Boolean
) : Tray(context, "Pro Mode", close) {
    private enum class Mode(val icon: Int, val title: String) {
        CONTINUOUS(R.drawable.ic_infinity, "Continuous dictation"),
        MIC(R.drawable.ic_toolbar_mic, "Pro dictation"),
        INTENT(R.drawable.ic_speaking, "Voice to intent")
    }

    private val main = Handler(Looper.getMainLooper())
    private val palette = context.colors
    private val preview = context.label("")
    private val notice = context.label("", 14f, palette.muted)
    private var retryStyle: String? = null
    private val retry = context.action("Retry") {
        if (idle && !inspecting && draft.isNotEmpty()) retryStyle?.let { send(style = it) }
    }
    private val wave = SpeechWaveform(context, panel = true).apply {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val activity = context.row().apply {
        gravity = Gravity.CENTER
        addView(wave, LayoutParams(context.dp(108), context.dp(36)).apply { marginEnd = context.dp(10) })
        addView(retry, -2, -2)
        addView(notice, LayoutParams(-2, -2).apply { marginStart = context.dp(5) })
    }
    private var draft = ""
    private var inserted = ""
    private var imported = false
    private var transcript = ""
    private var inspecting = false
    private val history = ArrayDeque<String>()
    private val paste = context.iconButton(R.drawable.ic_clipboard, "Paste") { pasteText() }
    private val copy = context.noteCopyButton("Copy") { if (inspecting) transcript else draft }
    private val clear = context.iconButton(R.drawable.ic_trash, "Clear") { clearDraft() }
    private val insert = context.iconButton(R.drawable.ic_check, "Insert draft") {
        if (idle && draft != inserted && !inspecting) commit()
    }
    private val controls = Mode.entries.associateWith { mode ->
        context.iconButton(mode.icon, mode.title) { record(mode) }
    }
    private var popup: PopupMenu? = null
    private var recording: ProCapture? = null
    private var mode: Mode? = null
    private var request: ProClient? = null
    private val queue = ArrayDeque<ByteArray>()
    private val idle get() = live && recording == null && request == null
    private val valid get() = live && edit.available && allowed()

    // A host read can synchronously dismiss the panel or restart the field.
    private fun verified() = live && edit.verified() && valid

    fun selectionChanged(start: Int, end: Int) {
        if (edit.moved(start, end)) changed()
    }

    init {
        heading.maxLines = 1
        heading.setOnClickListener { menu() }
        for (button in listOf(copy, clear, paste)) {
            header.addView(button, header.indexOfChild(closeButton), LayoutParams(context.dp(48), -1))
        }
        body.gravity = Gravity.CENTER
        scroll.isFillViewport = true
        body.setPadding(context.dp(8), context.dp(6), context.dp(8), context.dp(8))
        preview.gravity = Gravity.CENTER
        preview.setLineSpacing(context.dp(5).toFloat(), 1f)
        notice.gravity = Gravity.CENTER
        notice.accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        body.item(preview, 0)
        body.item(activity, 4)
        buttons.gravity = Gravity.CENTER
        for (button in controls.values + insert) {
            val size = context.dp(if (button === controls[Mode.MIC]) 56 else 48)
            buttons.addView(button, LayoutParams(size, size).apply {
                marginStart = context.dp(5)
                marginEnd = context.dp(5)
            })
        }
        render()
    }

    private fun render(error: String? = null, retryStyle: String? = null) {
        this.retryStyle = retryStyle
        retry.visibility = if (retryStyle == null) GONE else VISIBLE
        val empty = draft.isEmpty()
        val options = idle && valid && (!empty || edit.hasDraft || history.isNotEmpty() || transcript.isNotEmpty())
        heading.text = when {
            inspecting -> "Transcript"
            empty -> "Pro Mode"
            else -> "Refine"
        }.plus(if (options) " ▾" else "")
        heading.isClickable = options
        heading.isEnabled = options
        copy.visibility = if (idle && (!empty || inspecting)) VISIBLE else GONE
        clear.visibility = copy.visibility
        clear.setImageResource(if (inspecting) R.drawable.ic_back else R.drawable.ic_trash)
        clear.contentDescription = if (inspecting) "Back to draft" else "Clear"
        paste.visibility = if (idle && valid && !inspecting) VISIBLE else GONE
        insert.visibility = if (idle && !inspecting && !empty && draft != inserted && valid) VISIBLE else GONE
        insert.contentDescription = if (inserted.isEmpty()) "Insert draft" else "Replace draft"
        wave.visibility = if (recording != null) VISIBLE else GONE
        // Center an empty recording. Keep the wave visible below a scrolling draft.
        val footer = (recording != null || retryStyle != null) && !empty
        if (footer != (activity.parent === this)) {
            (activity.parent as LinearLayout).removeView(activity)
            if (footer) addView(activity, indexOfChild(buttons), LayoutParams(-1, -2))
            else body.item(activity, 4)
        }
        val hint = empty && !inspecting
        val text = when {
            inspecting -> transcript
            !empty -> draft
            idle && error == null -> "မိုက်ကိုနှိပ်ပြီး ပြောပါ သို့မဟုတ် စာကူးထည့်ပါ။"
            else -> ""
        }
        if (preview.text != text) scroll.scrollTo(0, 0)
        preview.text = text
        preview.visibility = if (text.isEmpty()) GONE else VISIBLE
        preview.setTextColor(if (hint) palette.muted else palette.ink)
        preview.textSize = if (hint) 14f else 18f
        notice.text = error ?: when {
            request != null -> "ခဏစောင့်ပါ..."
            recording != null -> "နားထောင်နေပါသည်..."
            else -> ""
        }
        activity.visibility = if (notice.text.isEmpty()) GONE else VISIBLE
        for ((key, button) in controls) {
            val active = recording != null && mode == key
            val prominent = active || key == Mode.MIC
            button.setImageResource(if (active) R.drawable.ic_speech_stop else key.icon)
            button.contentDescription = if (active) "Stop recording" else key.title
            button.setColorFilter(if (prominent) palette.onAccent else palette.accent)
            button.background = context.ripple(if (prominent) palette.accent else palette.soft, 28)
            button.isEnabled = active || (idle && !inspecting && valid)
            button.alpha = if (button.isEnabled) 1f else 0.4f
        }
    }

    private fun setDraft(text: String) {
        if (draft.isNotEmpty() && draft != text) {
            history.addLast(draft)
            if (history.size > 10) history.removeFirst()
        }
        draft = text
    }

    private fun pasteText() {
        if (!idle || inspecting || !valid) return
        val value = context.explicitPaste(10000)
        if (value.isNullOrBlank()) return render("စာလုံး ၅၀၀၀ အထိ ကူးထည့်ပါ။")
        val combined = if (draft.isEmpty()) value else draft + "\n" + value
        if (!combined.fitsPro()) return render("စာလုံး ၅၀၀၀ အထိ ကူးထည့်ပါ။")
        setDraft(combined)
        render()
    }

    private fun clearDraft() {
        if (!idle) return
        if (inspecting) {
            inspecting = false
            return render()
        }
        if (!imported && inserted.isNotEmpty() && !edit.apply("")) return changed()
        history.clear()
        if (!imported && inserted.isNotEmpty()) history.addLast(inserted)
        if (imported) edit.releaseDraft()
        draft = ""
        inserted = ""
        transcript = ""
        imported = false
        render()
    }

    private fun changed() = abort("စာပြောင်းသွားပါသည်။ မူကြမ်းကို စစ်ဆေးပါ။")

    private fun commit() {
        if (!edit.apply(draft)) return changed()
        inserted = draft
        render()
    }

    private fun menu() {
        if (!idle) return
        val popup = PopupMenu(context, heading).also { popup = it }
        fun Menu.option(name: String, run: () -> Unit) {
            add(name).setOnMenuItemClickListener { if (idle) run(); true }
        }
        with(popup.menu) {
            if (inspecting) option("Back to draft") { inspecting = false; render() }
            else {
                if (draft.isEmpty() && edit.hasDraft) option("Use current draft") {
                    val source = edit.importDraft(readDraft())
                    if (source == null) changed() else {
                        imported = true
                        draft = source
                        inserted = source
                        history.clear()
                        render()
                    }
                }
                if (draft.isNotEmpty()) {
                    for (style in listOf("Natural", "Polite", "Professional", "Friendly", "Shorter"))
                        option(style) { send(style = style) }
                    val languages = addSubMenu("Translate")
                    for (language in listOf("English", "Thai", "Japanese", "Korean", "မြန်မာ"))
                        languages.option(language) { send(style = language) }
                }
                if (history.isNotEmpty()) option("Undo") {
                    val replace = draft == inserted && !imported
                    val last = history.last()
                    if (replace && !edit.apply(last)) changed() else {
                        if (replace) inserted = last
                        draft = history.removeLast()
                        render()
                    }
                }
                if (transcript.isNotEmpty()) option("Transcript") { inspecting = true; render() }
            }
        }
        popup.show()
    }

    private fun record(key: Mode) {
        recording?.let { it.stop(); return }
        if (!idle || inspecting) return
        if (!verified()) return changed()
        mode = key
        wave.reset()
        var received = false
        val capture = ProCapture(context.applicationContext, key == Mode.CONTINUOUS,
            level = { if (valid) wave.push(it) else changed() },
            segment = { bytes ->
                received = true
                if (!valid || queue.size >= 3) {
                    bytes.fill(0)
                    abort("အသံဖမ်းခြင်း ရပ်ထားပါသည်။ စာကို စစ်ဆေးပါ။")
                } else {
                    queue.addLast(bytes)
                    drain()
                }
            },
            done = { problem ->
                recording = null
                if (problem != null) abort(problem)
                else render(if (!received) "စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။" else null)
            })
        recording = capture
        render()
        capture.start()
    }

    private fun drain() {
        if (request != null) return
        if (queue.isEmpty()) return render()
        send(audio = queue.removeFirst())
    }

    private fun send(audio: ByteArray? = null, style: String? = null) {
        if (!verified()) {
            audio?.fill(0)
            return changed()
        }
        val before = draft
        val instruction = mode == Mode.INTENT
        val client = ProClient()
        request = client
        render()
        thread(name = "Pro request") {
            val response = try {
                runCatching {
                    if (audio == null) client.refine(before, checkNotNull(style))
                    else client.voice(audio, instruction, before)
                }
            } finally { audio?.fill(0) }
            main.post {
                if (!live || request !== client) return@post
                request = null
                if (!verified()) return@post changed()
                response.fold({ result -> receive(result, style != null, instruction) }, { failure ->
                    val error = failure as? ProError ?: ProError(0)
                    if (error.status == 401) Prefs(context).proEnabled = false
                    abort(error.explanation, style?.takeIf { error.status == 429 || error.status == 503 })
                })
            }
        }
    }

    private fun receive(result: JSONObject, style: Boolean, instruction: Boolean) {
        if (!style && mode == Mode.CONTINUOUS && result.opt("raw") == "" &&
            (recording != null || queue.isNotEmpty())) return drain()
        val text = (result.opt("text") as? String).orEmpty().trim()
        if (text.isEmpty()) return abort("စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။")
        val value = if (!style && !instruction && draft.isNotEmpty()) "$draft $text" else text
        if (!value.fitsPro()) return abort("စာလုံး ၅၀၀၀ ကျော်နေပါသည်။")
        if (!style) transcript = (result.opt("raw") as? String).orEmpty()
        val auto = !style && !imported && draft == inserted
        setDraft(value)
        if (auto) {
            if (!edit.apply(value)) return abort("မူကြမ်းကို စစ်ဆေးပြီး ကူးယူပါ။")
            inserted = value
        }
        drain()
    }

    private fun abort(message: String, retryStyle: String? = null) {
        cancel()
        if (live) render(message, retryStyle)
    }

    fun cancel() {
        popup?.dismiss()
        recording?.cancel()
        recording = null
        request?.cancel()
        request = null
        queue.forEach { it.fill(0) }
        queue.clear()
    }
}
