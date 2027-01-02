package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.accessibility.AccessibilityEvent
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat.AccessibilityActionCompat
import org.eimg.mboard.R
import org.eimg.mboard.engine.Dimensions
import org.eimg.mboard.engine.isMyanmarWord
import org.eimg.mboard.pro.ProCapture
import org.eimg.mboard.pro.ProClient
import org.eimg.mboard.pro.ProError
import org.eimg.mboard.pro.ProService
import org.eimg.mboard.pro.fitsPro
import org.eimg.mboard.pro.proError
import org.eimg.mboard.pro.request
import org.eimg.mboard.pro.recoverable
import org.eimg.mboard.speech.SpeechStop
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import org.eimg.mboard.speech.BurmeseVoice
import org.eimg.mboard.speech.ReadingLimit
import org.eimg.mboard.speech.ReadingVoices
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.SystemReading
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.translation.*
import org.json.JSONObject
import java.util.Locale
import kotlin.math.roundToInt

/** Text read from the field, with only the edits that its verified window supports. */
internal class WorkspaceDraft(val text: String, val canReplace: Boolean, val canAppend: Boolean)

/** What the keyboard allows in one session. The panel never reads or edits the field itself. */
internal class WorkspaceHost(
    val microphone: () -> Boolean, val proAllowed: () -> Boolean,
    val current: () -> Boolean,
    /** Reads the field again. Require it before anything leaves the device. */
    val verified: () -> Boolean,
    val insert: (String) -> Unit,
    val apply: (text: String, replace: Boolean) -> Unit,
    val freeMemory: () -> Unit, val setup: () -> Unit,
    val translator: Translator,
    val record: (Context, (VoiceUpdate) -> Unit) -> Recording,
    val pro: ProService
)

/** One place to translate, refine, dictate and listen. With [pro] on, a session can switch to Offline and back. */
@SuppressLint("ViewConstructor")
internal class WorkspacePanel(
    context: Context, private var pro: Boolean, private val leave: () -> Unit, private val host: WorkspaceHost,
    onlineDotColor: Int = context.colors.onlineDotColor
) : Tray(context, "Language Tools", leave) {
    enum class Opening { PREVIEW, TRANSLATE, READ_ALOUD, REFINE, INSTRUCTION, SUGGEST_REPLIES }
    private var choicePage: View? = null
    private val hiddenViews = mutableListOf<View>()
    private var pendingStyle: String? = null
    private var loadingDraft = true
    private var pendingPaste: (() -> Unit)? = null
    private var captured: WorkspaceDraft? = null
    private var canInsert = false
    private var openedEmpty = false
    private var directPlayback = false
    private var fieldReadable = true
    private data class TranslationPreview(val original: String, val language: String)

    private data class Preview(
        val text: String = "", val source: WorkspaceDraft? = null, val transcript: String = "",
        val input: String = "my", val target: String = "en",
        /** The script alone cannot name the language. Offline translation identifies it. */
        val guessed: Boolean = false,
        val translation: TranslationPreview? = null, val credit: Boolean = false, val caution: String? = null
    )
    private enum class Row { EDIT, APPLY, WORK, LISTEN }
    private enum class Actions { EMPTY, DRAFT, PENDING }
    private enum class Voice(val icon: Int, val title: String) {
        CONTINUOUS(R.drawable.ic_infinity, "Continuous dictation"),
        MIC(R.drawable.ic_toolbar_mic, "Dictate"),
        INSTRUCTION(R.drawable.ic_speaking, "Voice Instruction")
    }
    private class Capture(val voice: Voice, val stop: () -> Unit, val cancel: () -> Unit) {
        var starting = true
        var finishing = false
    }

    override val actionWidth = 480
    private val main = Handler(Looper.getMainLooper())
    private val prefs = Prefs(context)
    private val palette = context.colors
    private val warning = if (Color.luminance(palette.card) > .4f) 0xffba1a1a.toInt() else 0xffffb4ab.toInt()

    private var online = pro
    private var replyRelationship = AUTO_REPLY
    private var state = Preview()
        set(value) {
            if (field.text != value.text) replyRelationship = AUTO_REPLY
            field = value
        }
    private val history = ArrayDeque<Preview>()
    private var inspecting = false
    private var locked = false
    private var applying = false
    private val translationText get() = state.translation?.original ?: state.text
    private var row = Row.EDIT
    private var actions = Actions.EMPTY
    private var progress: String? = null
    private var partial: String? = null
    private var retryStyle: String? = null
    private var revision = 0
    private var stage = 0
    private var popup: ToolMenu? = null

    private var capture: Capture? = null
    private var client: ProClient? = null
    private val queue = ArrayDeque<ByteArray>()
    private var inFlight: ByteArray? = null
    private var recovery: SpeechStop? = null
    private val pendingPreviews = ArrayDeque<String>()
    private var liveWords = ""
    private var job: TranslationJob? = null

    private val voices = ReadingVoices(context)
    private var voice: BurmeseVoice? = null
    private var sounding = false
    private var chosenVoice: String? = null
    private var rate = 1f

    private val idle get() = live && !loadingDraft && !locked && capture == null && client == null && recovery == null && (row == Row.EDIT || row == Row.APPLY)
    private val editable get() = idle && !inspecting && host.current()
    // Restore also reconnects an identical paste to the captured field.
    private val canRestore get() = captured != null && (state.source == null || state.text != captured?.text)
    private val shown get() = if (inspecting) state.transcript else state.text
    private val pending get() = state.text.isNotBlank() && state.text != state.source?.text &&
        (state.source?.let { it.canReplace || it.canAppend } ?: canInsert)

    private var previewHint = true
    private var fittedViewport: Pair<Int, Int>? = null
    private val preview = context.label("", 18f).apply {
        setOnClickListener { editPreview() }
        gravity = Gravity.CENTER
        setLineSpacing(context.dp(2).toFloat(), 1f)
    }
    private val credit = ImageView(context).apply {
        setImageDrawable(context.translationBadge())
        contentDescription = "Translated by Google"
        scaleType = ImageView.ScaleType.FIT_CENTER
    }
    private val caution = context.label("", 12f, palette.muted).apply { gravity = Gravity.CENTER }
    private val count = context.label("", 11f, palette.muted).apply { maxLines = 1 }
    private val modeDot = View(context).apply { background = context.tile(onlineDotColor, 3) }
    private val modeName = context.label("", 11f, palette.muted, true)
    private val modeArrows = ImageView(context).apply {
        setImageResource(R.drawable.ic_switch_mode)
        setColorFilter(palette.muted)
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val mode = context.row().apply {
        gravity = Gravity.CENTER
        addView(modeDot, LayoutParams(context.dp(5), context.dp(5)).apply { marginEnd = context.dp(5) })
        addView(modeName)
        if (pro) {
            addView(modeArrows, LayoutParams(context.dp(12), context.dp(12)).apply { marginStart = context.dp(4) })
            setPadding(context.dp(20), 0, context.dp(20), 0)
            background = context.ripple(0, 16)
            isFocusable = true
            setOnClickListener { switchMode() }
        }
    }

    private val paste = context.iconButton(R.drawable.ic_clipboard, "Paste", palette.ink) { pasteText() }
    private val undo = context.iconButton(R.drawable.ic_undo, "Undo", palette.ink) { undo() }
    private val copy = context.noteCopyButton("Copy") { shown }.apply { setColorFilter(palette.ink) }
    private val speaker = context.iconButton(R.drawable.ic_read_aloud, "Read Aloud", palette.ink) {
        if (row == Row.LISTEN) stopListening() else listen(autoplay = true)
    }
    private val wand = context.iconButton(R.drawable.ic_wand, "Refine", palette.ink) {
        if (online && editable && state.text.isNotBlank()) showStyles()
    }
    private val more = context.iconButton(R.drawable.ic_overflow, "More", palette.ink) { openMore() }

    private val wave = SpeechWaveform(context, panel = true).apply {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val spinner = context.speechProgress()
    private val sections = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal).apply {
        progressTintList = android.content.res.ColorStateList.valueOf(palette.accent)
    }
    private val status = context.label("", 14f, palette.muted).apply {
        gravity = Gravity.CENTER
        accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val retry = context.action("Retry") { retryStyle?.let { if (editable) refine(it) } }
    private val activity = context.row().apply {
        gravity = Gravity.CENTER
        addView(wave, LayoutParams(context.dp(108), context.dp(36)).apply { marginEnd = context.dp(10) })
        addView(spinner, LayoutParams(context.dp(20), context.dp(20)).apply { marginEnd = context.dp(8) })
        addView(sections, LayoutParams(context.dp(76), context.dp(8)).apply { marginEnd = context.dp(8) })
        addView(retry, LayoutParams(-2, -2).apply { marginEnd = context.dp(8) })
        addView(status, -2, -2)
    }
    private val voiceNotice = SpeechStatus(context).apply {
        gravity = Gravity.CENTER
        show("")
    }

    private val languageTag = context.label("", 16f, palette.ink, true).apply {
        maxLines = 1
        gravity = Gravity.CENTER
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        setAutoSizeTextTypeUniformWithConfiguration(10, 16, 1, TypedValue.COMPLEX_UNIT_SP)
    }
    private val language = context.row().apply {
        isFocusable = true
        gravity = Gravity.CENTER
        background = context.ripple(0, 24)
        setPadding(context.dp(4), 0, context.dp(2), 0)
        addView(languageTag, LayoutParams(0, -1, 1f))
        addView(ImageView(context).apply {
            setImageResource(R.drawable.ic_down)
            setColorFilter(palette.muted)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, context.dp(14), context.dp(14))
        setOnClickListener { languageMenu() }
    }
    private val translate = context.iconButton(R.drawable.ic_translate, "Translate") {
        if (translating) {
            tapFeedback()
            abort()
        } else translate()
    }
    private val capsule = context.row().apply {
        background = context.tile(palette.soft, 24)
        addView(language, LayoutParams(0, -1, 1f))
        addView(View(context).apply { setBackgroundColor(palette.line) }, context.dp(1), context.dp(24))
        addView(translate, context.dp(46), -1)
    }
    private val voiceButtons = Voice.entries.filter { host.microphone() && (pro || it == Voice.MIC) }.associateWith { key ->
        context.iconButton(key.icon, key.title) { record(key) }
    }
    private val commit = context.iconButton(R.drawable.ic_check, "Insert") { commit() }.apply {
        setColorFilter(if (Color.luminance(palette.card) > .4f) 0xff1b7f3b.toInt() else 0xff7fd99a.toInt())
        background = context.ripple(palette.soft, 28)
    }

    private val voiceName = context.action("") { voiceMenu() }.compact()
    private val speed = context.action("1×") { speedMenu() }.compact()
    private val play = context.iconButton(R.drawable.ic_speech_play, "Play", palette.onAccent) { playPause() }.apply {
        background = context.ripple(palette.accent, 24)
    }
    private val save = SaveAudioButton(context, ::tapFeedback) { voiceNotice.show(it) }

    init {
        header.removeAllViews()
        for (button in listOf(closeButton, paste, undo, copy, speaker, wand, more)) header.weighted(button, height = -1)
        closeButton.setColorFilter(palette.ink)
        addView(FrameLayout(context).apply {
            addView(mode, FrameLayout.LayoutParams(-2, -1, Gravity.CENTER))
            addView(count, FrameLayout.LayoutParams(-2, -2, Gravity.END or Gravity.CENTER_VERTICAL))
        }, 1, LayoutParams(-1, context.dp(if (pro) 32 else 20)))
        body.gravity = Gravity.CENTER
        body.setPadding(context.dp(8), context.dp(2), context.dp(8), context.dp(4))
        scroll.isFillViewport = true
        body.item(preview, 0)
        body.item(credit, 6, context.dp(122), context.dp(16))
        body.item(caution, 4)
        body.item(activity, 4)
        addView(voiceNotice, indexOfChild(buttons), LayoutParams(-1, -2))
        buttons.gravity = Gravity.CENTER
        buttons.minimumHeight = context.dp(56)
        speaker.setOnLongClickListener {
            if (idle) listen(autoplay = false)
            true
        }
        ViewCompat.replaceAccessibilityAction(speaker, AccessibilityActionCompat.ACTION_LONG_CLICK,
            "Playback controls") { _, _ -> speaker.performLongClick() }
    }

    override fun tapFeedback() {
        prefs.haptics.play(this)
    }

    fun prepareForDraft(opening: Opening) {
        render()
        if (opening == Opening.REFINE && online) showStyles(shortcut = true)
    }

    fun begin(draft: WorkspaceDraft?, canInsert: Boolean, notice: String? = null,
              opening: Opening = Opening.PREVIEW, readable: Boolean = true,
              empty: Boolean = draft == null && canInsert && notice == null) {
        if (!loadingDraft || !live || !host.current()) return
        loadingDraft = false
        captured = draft
        fieldReadable = readable
        if (!readable) {
            if (pro) disablePro()
            arranged = null
        }
        this.canInsert = canInsert
        openedEmpty = empty
        state = Preview(draft?.text.orEmpty(), draft).directed()
        pendingPaste?.let { paste ->
            pendingPaste = null
            return paste()
        }
        // A visible picker stays in place until the user makes a choice.
        if (choicePage != null && draft != null) return
        render(notice)
        val chosen = pendingStyle
        pendingStyle = null
        if (!readable) return
        when {
            opening == Opening.PREVIEW -> Unit
            opening == Opening.INSTRUCTION -> if (canInsert && (draft != null || empty))
                record(Voice.INSTRUCTION, shortcut = true)
            draft == null -> if (empty || opening == Opening.SUGGEST_REPLIES) showPaste(opening)
            opening == Opening.REFINE && chosen != null -> refine(chosen, shortcut = true)
            else -> startShortcut(opening)
        }
    }

    private fun startShortcut(opening: Opening) {
        when (opening) {
            Opening.TRANSLATE -> translate()
            Opening.READ_ALOUD -> listen(autoplay = true, shortcut = true)
            Opening.REFINE -> if (online) showStyles(shortcut = true)
            Opening.SUGGEST_REPLIES -> if (online) refine(QUICK_REPLY, shortcut = true)
            Opening.PREVIEW, Opening.INSTRUCTION -> Unit
        }
    }

    override fun dispose() {
        super.dispose()
        hideChoices()
        pendingStyle = null
        cancelWork()
        endPlayback()
        popup?.dismiss()
        main.removeCallbacks(expire)
        history.clear()
        captured = null
        pendingPaste = null
        state = Preview()
        preview.text = ""
    }

    private val expire = Runnable { if (live) leave() }

    /** Only active work holds the session open. A waiting question or finished playback still expires. */
    private fun restartIdle() {
        main.removeCallbacks(expire)
        val working = capture != null || client != null || recovery != null || sounding || translating
        if (live && !working) main.postDelayed(expire, IDLE_MS)
    }

    /** The model memory is needed elsewhere. Keep the visible text. */
    fun releaseMemory() {
        if (row == Row.LISTEN) stopListening(lowMemory = true)
    }

    /** The keyboard tried the edit once and could not confirm it. Never offer it again. */
    fun rejected(message: String) {
        applying = false
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_AUTO
        if (live) lock(message)
    }

    /** Switch modes for this session only. */
    private fun switchMode() {
        if (!pro || !editable) return
        if (!host.proAllowed()) return endPro()
        tapFeedback()
        online = !online
        state = state.supported()
        row = Row.EDIT
        render()
        mode.announceForAccessibility(modeName.text)
    }

    /** A rejected registration ends online work for the rest of this session. */
    private fun endPro(message: String = ProError(410).compact) {
        disablePro()
        state = state.supported()
        abort(message)
    }

    private fun disablePro() {
        pro = false
        online = false
        ViewCompat.removeAccessibilityAction(mode, AccessibilityActionCompat.ACTION_CLICK.id)
        mode.setOnClickListener(null)
        mode.isEnabled = true
        mode.isClickable = false
        mode.isFocusable = false
        mode.contentDescription = null
        modeArrows.visibility = GONE
    }

    /** A target chosen in one mode, or restored by Undo, may not exist in the other. */
    private fun Preview.supported(): Preview {
        val mapped = when {
            online && target == "zh" -> copy(target = "zh-Hans")
            online && input == "zh" -> copy(input = "zh-Hans")
            !online && target in CHINESE_SCRIPTS -> copy(target = "zh")
            !online && input in CHINESE_SCRIPTS -> copy(input = "zh")
            else -> this
        }
        return when {
            if (online) mapped.target in PRO_STYLES else mapped.guessed || mapped.target != mapped.input -> mapped
            else -> mapped.copy(target = if (mapped.input == "my") "en" else "my")
        }
    }

    private fun lock(message: String) {
        cancelWork()
        endPlayback()
        locked = true
        row = Row.EDIT
        render(message)
    }

    private fun changed() = lock("စာပြောင်းသွားပါသည်။ စာကို Copy ကူးနိုင်ပါသည်။")

    // ---- Preview ----

    private fun Preview.edited(): Preview {
        val language = translation?.language ?: return directed()
        return copy(input = language, target = input, translation = null).supported()
    }

    private fun Preview.directed(): Preview {
        val burmese = text.none { it.isLetter() } || (text.any { it.isMyanmarWord() } && !Passage.toBurmese(text))
        val script = SystemReading.detect(text)?.let { if (online && it.startsWith("zh")) "zh-Hans" else it.substringBefore('-') }
        val preferred = Languages.preferred(context).language
        val outgoing = when {
            online && preferred == "zh" -> "zh-Hans"
            !online || preferred in PRO_STYLES -> preferred
            else -> "en"
        }
        return copy(input = if (burmese) "my" else script ?: "en", target = if (burmese) outgoing else "my",
            guessed = !burmese && script == null, translation = null)
    }

    private fun replace(next: Preview) {
        if (next != state) {
            history.addLast(state.translation?.let { state.copy(target = it.language) } ?: state)
            if (history.size > 10) history.removeFirst()
        }
        state = next
        row = Row.EDIT
    }

    val previewLimit get() = if (online) ReadingLimit.PRO else ReadingLimit.KEYBOARD

    private fun fits(text: String) = try {
        previewLimit.validate(text)
        true
    } catch (_: Passage.Problem) { false }

    private fun joined(text: String) = if (state.text.isEmpty()) text else state.text + " " + text

    private fun pasteText(opening: Opening = Opening.PREVIEW) {
        if (!editable && !(loadingDraft && live && host.current())) return
        var oversized = false
        val value = context.explicitPaste(previewLimit.bytes) { oversized = true }
        // Use the clipboard item from the tap. Load the original first for Undo.
        if (loadingDraft) pendingPaste = { acceptPaste(value, oversized) }
        else acceptPaste(value, oversized, opening)
    }

    private fun acceptPaste(value: String?, oversized: Boolean, opening: Opening = Opening.PREVIEW) {
        if (!editable) return
        when {
            oversized -> render(previewLimit.message)
            value.isNullOrBlank() && opening != Opening.PREVIEW -> {
                hideChoices()
                showPaste(opening, "No readable text. Copy text and try again.")
            }
            value.isNullOrBlank() -> render("ကူးထားသောစာ မရှိပါ။")
            !fits(value) -> render(previewLimit.message)
            else -> {
                // Copied text never carries permission to edit the reply underneath.
                // Identical pasted text can come from a different sender.
                replyRelationship = AUTO_REPLY
                replace(Preview(value).directed())
                render()
                startShortcut(opening)
            }
        }
    }

    private fun restoreDraft() {
        val draft = captured ?: return
        if (!editable || !canRestore) return
        replace(Preview(draft.text, draft).directed())
        render()
    }

    private fun clearDraft() {
        if (!idle) return
        if (inspecting) inspecting = false
        else if (editable) replace(Preview().directed())
        render()
    }

    private fun undo() {
        if (!editable) return
        state = history.removeLastOrNull()?.supported() ?: return
        row = Row.EDIT
        render()
    }

    // ---- Applying ----

    // Only a shortcut or an explicit checkmark can commit a short edit.
    // Follow-up edits, setup, retries and fallback languages stay in preview.
    private fun applyShortEdit(): Boolean {
        val source = state.source
        if (!pending || locked || !live || !host.current() || state.caution != null ||
            source !== captured || (source == null && !openedEmpty) || source?.canReplace == false) return false
        try {
            if (source != null) Passage.validate(source.text, SHORT_DRAFT)
            Passage.validate(state.text, SHORT_DRAFT)
        } catch (_: Passage.Problem) { return false }
        if (!host.verified()) {
            changed()
        } else if (source == null) {
            locked = true
            host.insert(state.text)
        } else {
            submitDraft(replace = true)
        }
        return true
    }

    private fun commit() {
        if (!editable || !pending) return
        tapFeedback()
        if (state.source != null) {
            if (applyShortEdit()) return
            row = Row.APPLY
            return render()
        }
        val text = state.text
        locked = true
        host.insert(text)
    }

    private fun apply(replace: Boolean) {
        val source = state.source ?: return
        if (!editable || !pending || row != Row.APPLY || !(if (replace) source.canReplace else source.canAppend)) return
        submitDraft(replace)
    }

    private fun submitDraft(replace: Boolean) {
        // Keep progress or review visible until the editor confirms this single edit.
        locked = true
        applying = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        host.apply(state.text, replace)
    }

    override fun dispatchTouchEvent(event: android.view.MotionEvent): Boolean =
        applying || super.dispatchTouchEvent(event)

    // ---- Languages and refinement ----

    private fun menu(anchor: View, items: List<ToolMenu.Item>) {
        tapFeedback()
        popup?.dismiss()
        // A card menu can outlive the preview that opened it.
        val opened = revision
        popup = ToolMenu(anchor, palette).also { card ->
            card.show(items, live = { live && popup === card && opened == revision }) { it.run?.invoke() }
        }
    }

    private fun languageMenu() {
        if (!editable || state.text.isBlank()) return
        val others = if (online) PRO_MORE.keys else Languages.choices.filterNot { it in PRO_MAIN }
        fun language(code: String, source: Boolean) = ToolMenu.Item(
            Languages.name(code),
            selected = code == if (source) state.input.takeUnless { state.guessed } else state.target,
            enabled = source || online || state.guessed || code != state.input,
            run = { choose(code, source) },
        )
        val extras = others.map { language(it, source = false) }
        val items = PRO_MAIN.keys.map { language(it, source = false) } + ToolMenu.Item(
            "More Languages", selected = extras.any { it.selected }, children = extras
        ) + if (online) emptyList() else {
            val sources = (PRO_MAIN.keys + others).map { language(it, source = true) }
            listOf(ToolMenu.Item(
                if (state.guessed) "From (automatic)" else "From ${Languages.name(state.input)}",
                selected = sources.any { it.selected },
                children = sources,
            ))
        }
        menu(language, items)
    }

    private fun choose(code: String, source: Boolean) {
        if (!editable) return
        state = when {
            !source -> state.copy(target = code)
            else -> state.copy(input = code, guessed = false,
                target = if (state.target != code) state.target else if (code == "my") "en" else "my")
        }
        render()
        if (!source) translate()
    }

    var editText: ((String, (String?) -> Unit) -> Unit)? = null

    fun editError(value: String): String? =
        when {
            value.isEmpty() || fits(value) -> null
            value.isBlank() -> "Enter text or clear the preview."
            else -> previewLimit.message
        }

    private fun editPreview() {
        val edit = editText ?: return
        if (!editable || translating || choicePage != null) return
        editError(state.text)?.let { return render(it) }
        endPlayback()
        main.removeCallbacks(expire)
        edit(state.text) { value ->
            if (editable) {
                if (value != null && value != state.text) {
                    replace(state.copy(text = value, credit = false, caution = null).edited())
                    render()
                }
                restartIdle()
            }
        }
    }

    private fun openMore() {
        if (inspecting) return clearDraft()
        if (!editable) return
        menu(more, buildList {
            if (editText != null) add(ToolMenu.Item("Edit preview", icon = R.drawable.ic_edit, run = ::editPreview))
            if (online && state.text.isNotBlank()) add(ToolMenu.Item(ToolbarAction.SUGGEST_REPLIES.title, icon = R.drawable.ic_chat) {
                refine(QUICK_REPLY)
            })
            val hasTranscript = online && state.transcript.isNotEmpty()
            if (hasTranscript) add(ToolMenu.Item("View Transcript", icon = R.drawable.ic_document, divider = isNotEmpty()) {
                inspecting = true
                render()
            })
            if (captured != null) add(ToolMenu.Item("Restore Original Draft", enabled = canRestore,
                icon = R.drawable.ic_draft_history, divider = !hasTranscript && isNotEmpty(), run = ::restoreDraft))
            add(ToolMenu.Item("Clear Preview", enabled = state.text.isNotEmpty(), icon = R.drawable.ic_trash,
                tint = warning, divider = isNotEmpty(), run = ::clearDraft))
        })
    }

    private fun showStyles(shortcut: Boolean = false) {
        if (choicePage != null) return
        val picker = RefinePicker(context, shortcut)
        presentChoices(picker)
        picker.choose = choice@{ style ->
            if (choicePage !== picker || !live || !host.current()) return@choice
            tapFeedback()
            if (style == null && shortcut) return@choice leave()
            hideChoices()
            if (loadingDraft) {
                pendingStyle = style
            } else {
                render()
                if (style != null) refine(style, shortcut)
            }
        }
    }

    private fun showChoicePage(title: String, shortcut: Boolean, body: View) {
        val page = context.column()
        val bar = context.row()
        bar.addView(context.choiceExit(shortcut) {
            if (choicePage === page && live) {
                if (shortcut) leave() else render()
            }
        }, context.dp(48), -1)
        bar.weighted(context.label(title, 17f, palette.ink, true).apply {
            gravity = Gravity.CENTER
            maxLines = 1
            setAutoSizeTextTypeUniformWithConfiguration(11, 17, 1, TypedValue.COMPLEX_UNIT_SP)
        }, height = -1)
        bar.addView(View(context), context.dp(48), -1)
        page.addView(bar, -1, context.dp(48))
        page.addView(android.widget.ScrollView(context).apply {
            isFillViewport = true
            addView(body)
        }, LayoutParams(-1, 0, 1f))
        presentChoices(page)
    }

    private fun showPaste(opening: Opening, notice: String? = null) {
        val (title, hint, action) = when (opening) {
            Opening.READ_ALOUD -> Triple("Read Aloud", "Paste the text you want to hear.", "Paste & Listen")
            Opening.SUGGEST_REPLIES -> Triple(ToolbarAction.SUGGEST_REPLIES.title,
                "Paste a message to get three reply suggestions online.", "Paste & Suggest")
            else -> return
        }
        val content = context.column().apply {
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(context.dp(20), context.dp(8), context.dp(20), context.dp(14))
            addView(context.label(notice ?: hint, 15f, palette.muted).apply {
                gravity = Gravity.CENTER
            }, LayoutParams(-1, -2, 1f))
        }
        showChoicePage(title, true, content)
        val opened = revision
        content.item(context.action(action, primary = true) {
            if (opened == revision && editable && (!online || host.proAllowed())) pasteText(opening)
        }.apply { setPadding(context.dp(22), context.dp(8), context.dp(22), context.dp(8)) }, 12, width = -2)
    }

    private fun showReplies(reply: JSONObject, shortcut: Boolean) {
        val values = reply.optJSONArray("replies")
        if (values == null || values.length() != 3) return abort("ခဏနေမှ ပြန်ကြိုးစားပါ။")
        val options = List(3) { values.opt(it) as? String ?: "" }
        if (options.distinct().size != 3 || options.any {
                it.isBlank() || '\u0000' in it || it.codePointCount(0, it.length) > 500 || !fits(it)
            }) return abort("ခဏနေမှ ပြန်ကြိုးစားပါ။")
        render()
        val page = context.column()
        fun choose(reply: String? = null, relationship: String? = null) {
            if (choicePage !== page || !editable || !online) return
            tapFeedback()
            hideChoices()
            if (relationship != null) {
                replyRelationship = relationship
                return refine(QUICK_REPLY, shortcut)
            }
            if (reply == null) return if (shortcut) leave() else render()
            if (!host.verified()) return changed()
            if (!host.proAllowed()) return endPro()
            val next = state.copy(text = reply, credit = false, caution = null)
            replace(next.edited())
            if (shortcut) {
                if (state.source == null && canInsert) return commit()
                if (applyShortEdit()) return
            }
            render()
        }
        val bar = context.row()
        bar.addView(context.choiceExit(shortcut) { choose() }, context.dp(48), -1)
        bar.weighted(context.label(ToolbarAction.SUGGEST_REPLIES.title, 17f, palette.ink, true).apply {
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            maxLines = 1
            setAutoSizeTextTypeUniformWithConfiguration(10, 17, 1, TypedValue.COMPLEX_UNIT_SP)
        }, height = -1)
        val recipient = android.widget.Button(context).apply {
            text = replyRelationship
            isAllCaps = false
            minWidth = 0
            letterSpacing = 0f
            stateListAnimator = null
            contentDescription = "Replying to, $replyRelationship"
            setPadding(context.dp(4), 0, context.dp(4), 0)
            background = context.ripple(Color.TRANSPARENT, 16)
            setTextColor(palette.accent)
            maxLines = 1
            maxWidth = context.dp(126)
            setAutoSizeTextTypeUniformWithConfiguration(10, 16, 1, TypedValue.COMPLEX_UNIT_SP)
            fun icon(id: Int) = context.getDrawable(id)?.mutate()?.apply {
                setTint(palette.accent)
                setBounds(0, 0, context.dp(18), context.dp(18))
            }
            compoundDrawablePadding = context.dp(3)
            setCompoundDrawablesRelative(icon(R.drawable.ic_person), null, icon(R.drawable.ic_down), null)
            setOnClickListener {
                if (choicePage !== page || !editable || !online) return@setOnClickListener
                menu(this, REPLY_RELATIONSHIPS.map { option ->
                    ToolMenu.Item(option, selected = option == replyRelationship) {
                        if (option != replyRelationship) choose(relationship = option)
                    }
                })
            }
        }
        bar.addView(recipient, -2, -1)
        bar.addView(context.iconButton(R.drawable.ic_refresh, "Regenerate replies") {
            choose(relationship = replyRelationship)
        }, context.dp(48), -1)
        page.addView(bar, -1, context.dp(52))
        val replies = context.column()
        for (value in options) {
            replies.item(context.action(value) { choose(value) }.apply {
                background = context.ripple(palette.card, 12)
                setTextColor(palette.ink)
                textSize = 16f
                gravity = Gravity.START or Gravity.CENTER_VERTICAL
                setLineSpacing(textSize * .4f, 1f)
                setSingleLine(false)
                maxLines = Int.MAX_VALUE
                ellipsize = null
            }, 6)
        }
        page.addView(android.widget.ScrollView(context).apply { addView(replies) }, LayoutParams(-1, 0, 1f))
        presentChoices(page)
    }

    private fun presentChoices(picker: View) {
        revision++
        popup?.dismiss()
        choicePage = picker
        for (index in 0 until childCount) {
            val child = getChildAt(index)
            if (child.visibility == VISIBLE) {
                hiddenViews += child
                child.visibility = GONE
            }
        }
        addView(picker, LayoutParams(-1, -1))
    }

    private fun hideChoices() {
        val picker = choicePage ?: return
        choicePage = null
        revision++
        popup?.dismiss()
        removeView(picker)
        hiddenViews.forEach { it.visibility = VISIBLE }
        hiddenViews.clear()
    }

    private fun translate() {
        if (!editable || state.text.isBlank()) return
        tapFeedback()
        if (online) return refine(PRO_STYLES.getValue(state.target))
        try { ReadingLimit.DRAFT.validate(translationText) } catch (e: Passage.Problem) {
            return render(if (e.oversized) ReadingLimit.DRAFT.message else e.explanation)
        }
        translateOffline(when {
            state.target == "my" -> if (state.guessed) null else Direction(true, state.input)
            state.input == "my" -> Direction(false, state.target)
            state.guessed -> Direction(false, state.target, from = Direction.AUTOMATIC)
            else -> Direction(false, state.target, from = state.input)
        })
    }

    private fun translateOffline(route: Direction?, remember: Boolean = true) {
        host.freeMemory()
        work(TRANSLATING)
        val token = stage
        val request = host.translator.request(context, translationText, route) { update ->
            if (!live || token != stage) return@request
            when (update) {
                is Status.Reading -> {
                    val message = if (update.section > 0 || update.message == "Preparing translation…") TRANSLATING else update.message
                    render(message, reading = update)
                }
                is Status.Failure -> translationFailed(update, route, remember)
                is Status.Result -> {
                    // A result can fit the translator's byte limit and still
                    // exceed the keyboard's written-unit limit.
                    val result = update.review.text
                    if (result.isNotBlank() && !fits(result)) return@request abort(previewLimit.message)
                    val from = when {
                        route == null -> update.direction?.language ?: "en"
                        route.from == Direction.AUTOMATIC -> update.direction?.from ?: "my"
                        else -> state.input
                    }
                    val to = if (route == null || route.incoming) "my" else route.language
                    val credit = (update.direction ?: route)?.extra == true
                    if (remember && from == "my" && to != "my") Languages.remember(context, Direction(false, to))
                    translated(result, from, to, credit,
                        if (update.review.uncertain || update.review.retried) update.review.explanation() else null)
                }
            }
        }
        if (token == stage) job = request
    }

    private fun translated(text: String, from: String, to: String, credit: Boolean = false,
                           caution: String? = null) {
        if (text.isBlank()) return abort("ဘာသာပြန်၍ မရပါ။ ပြန်စမ်းပါ။")
        stage++
        job = null
        progress = null
        row = Row.EDIT
        // Offline detection can resolve to the requested language. Pro infers
        // its own source, so even a matching local guess is still a translation.
        if (from == to && (!online || text == state.text)) return render(UNCHANGED)
        replace(state.copy(text = text, input = from, target = to, guessed = false,
            translation = TranslationPreview(translationText, to), credit = credit, caution = caution))
        render()
        preview.sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_FOCUSED)
    }

    private fun translationFailed(failure: Status.Failure, route: Direction?, remember: Boolean) {
        val missing = failure.missing
        if (missing?.incoming == true && state.guessed) state = state.copy(input = missing.language, guessed = false)
        val english = if (state.input == "my" && (missing ?: failure.failedPack) != null)
            listOf(Step(context.getString(R.string.show_english)) { translateOffline(Direction(false), remember = false) })
            else emptyList()
        val next = when {
            failure.setup -> Step("Set up in MBoard") { host.setup() }
            missing != null -> Step("Download") { install(missing, route ?: missing, remember) }
            else -> Step("Try again") { translateOffline(route, remember) }
        }
        work(if (missing != null) packPrompt(missing) else failure.message, english + next)
    }

    private fun install(missing: Direction, route: Direction, remember: Boolean) {
        work("Downloading ${missing.name}…")
        val token = stage
        Languages.change(context, missing.language, false) { ok ->
            if (!live || token != stage) return@change
            if (ok) translateOffline(route, remember)
            else work("Could not install ${missing.name}. Check the connection and available storage.",
                listOf(Step("Try again") { install(missing, route, remember) }))
        }
    }

    private class Step(val title: String, val run: () -> Unit)
    private var steps = emptyList<Step>()
    private val translating get() = row == Row.WORK && steps.isEmpty()

    /** An empty step list keeps the editing row visible with Stop in the capsule. */
    private fun work(message: String, steps: List<Step> = emptyList()) {
        stage++
        job?.cancel()
        job = null
        this.steps = steps
        progress = message
        row = Row.WORK
        render()
    }

    private fun backToEditing() {
        if (row == Row.APPLY || (row == Row.WORK && steps.isNotEmpty())) abort()
    }

    // ---- Voice ----

    private fun record(key: Voice, shortcut: Boolean = false) {
        capture?.let {
            if (it.finishing) return
            if (it.starting && !online) return abort()
            it.finishing = true
            it.stop()
            return render()
        }
        if (!editable || (!online && key != Voice.MIC)) return
        if (online && !host.proAllowed()) return endPro()
        if (!host.microphone()) return abort(context.getString(R.string.mic_setup))
        if (online && key == Voice.INSTRUCTION && !state.text.fitsPro()) return render(PRO_LIMIT)
        if (!host.verified()) return changed()
        tapFeedback()
        host.freeMemory()
        row = Row.EDIT
        wave.reset()
        if (online) recordOnline(key, shortcut) else recordOffline()
    }

    private fun recordOffline() {
        lateinit var active: Capture
        val recorder = host.record(context) { event ->
            if (!live || capture !== active) return@record
            when (event) {
                is VoiceUpdate.Meter -> {
                    wave.push(event.level)
                    if (active.starting) {
                        active.starting = false
                        progress = context.getString(R.string.mic_recording)
                        render()
                    }
                }
                is VoiceUpdate.Draft -> if (event.text.isNotBlank()) {
                    active.starting = false
                    partial = joined(event.text)
                    render()
                    scroll.post { scroll.fullScroll(View.FOCUS_DOWN) }
                }
                VoiceUpdate.Reading -> {
                    active.finishing = true
                    progress = context.getString(R.string.mic_reading)
                    render()
                }
                is VoiceUpdate.Problem -> abort(event.description)
                is VoiceUpdate.Result -> {
                    endCapture()
                    dictated(event.text.trim(), null)
                }
            }
        }
        active = Capture(Voice.MIC, recorder::stop, recorder::cancel)
        capture = active
        progress = context.getString(R.string.mic_start)
        render()
        recorder.start()
    }

    private fun recordOnline(key: Voice, shortcut: Boolean) {
        lateinit var active: Capture
        lateinit var recorder: ProCapture
        var heard = false
        recorder = host.pro.capture(context.applicationContext, key == Voice.CONTINUOUS, { level ->
            if (live && capture === active) wave.push(level)
        }, { audio ->
            heard = true
            when {
                !live || capture !== active -> audio.fill(0)
                recovery != null -> queue.addLast(audio) // Last microphone buffer after stop.
                queue.size >= 3 -> {
                    queue.addLast(audio)
                    active.cancel()
                    capture = null
                    recoverSpeech()
                }
                else -> {
                    pendingPreviews.addLast(liveWords)
                    liveWords = ""
                    queue.addLast(audio)
                    drain(key, shortcut)
                }
            }
        }, { problem ->
            if (live && capture === active) {
                capture = null
                if (recovery != null) finishRecovery()
                else if (problem != null) abort(problem)
                else if (!heard) abort(VoiceUpdate.Problem.INSUFFICIENT_SPEECH)
                else render()
            }
        })
        recorder.preview = { text ->
            if (live && capture === active && !active.finishing && online && host.proAllowed() && host.verified()) {
                liveWords = text
                updateLivePreview(key)
                render()
                scroll.post { if (live && partial != null) scroll.fullScroll(View.FOCUS_DOWN) }
            }
        }
        active = Capture(key, { recorder.stop() }, { recorder.cancel() })
        capture = active
        render()
        recorder.start()
    }

    private fun dictated(text: String, transcript: String?) {
        if (text.isEmpty()) return render(VoiceUpdate.Problem.NO_TRANSCRIPT)
        val value = joined(text)
        if (!fits(value)) return abort(previewLimit.message)
        replace(state.copy(text = value, transcript = transcript ?: state.transcript).directed())
        render()
    }

    private fun updateLivePreview(key: Voice) {
        val words = (pendingPreviews + liveWords).filter { it.isNotEmpty() }.joinToString(" ")
        partial = when {
            words.isEmpty() -> null
            key == Voice.INSTRUCTION && state.text.isNotEmpty() -> state.text + "\n\n" + words
            else -> joined(words)
        }
    }

    private fun drain(key: Voice, shortcut: Boolean = false) {
        if (client != null) return
        val audio = queue.removeFirstOrNull() ?: return render()
        val instruction = key == Voice.INSTRUCTION
        if (!instruction) inFlight = audio.copyOf()
        val draft = state.text
        send(if (instruction) REFINING else WAITING, audio, null, {
            voice(audio, instruction, if (instruction) draft else "")
        }) { reply ->
            inFlight?.fill(0)
            inFlight = null
            pendingPreviews.removeFirst()
            partial = null
            val text = (reply.opt("text") as? String).orEmpty().trim()
            val raw = (reply.opt("raw") as? String).orEmpty()
            when {
                text.isEmpty() && key == Voice.CONTINUOUS && (capture != null || queue.isNotEmpty()) -> Unit
                text.isEmpty() && instruction && raw.isNotBlank() -> return@send abort("ခဏနေမှ ပြန်ကြိုးစားပါ။")
                text.isEmpty() -> return@send abort(VoiceUpdate.Problem.NO_TRANSCRIPT)
                instruction -> {
                    refined(text, raw, shortcut)
                    return@send
                }
                else -> {
                    val value = joined(text)
                    if (!fits(value)) return@send abort(previewLimit.message)
                    replace(state.copy(text = value, transcript = raw).directed())
                }
            }
            updateLivePreview(key)
            drain(key)
        }
    }

    private fun refine(style: String, shortcut: Boolean = false) {
        if (!online || !editable || state.text.isBlank()) return
        val target = PRO_STYLES.entries.firstOrNull { it.value == style }?.key
        val draft = if (target == null) state.text else translationText
        if (!draft.fitsPro()) return render(PRO_LIMIT)
        steps = emptyList()
        row = if (target == null) Row.EDIT else Row.WORK
        val message = when {
            style == QUICK_REPLY -> "ပြန်စာရေးနေသည်…"
            target != null -> TRANSLATING
            else -> REFINING
        }
        val requestStyle = if (style == QUICK_REPLY && replyRelationship != AUTO_REPLY)
            "$QUICK_REPLY: $replyRelationship" else style
        val tool = when {
            style == QUICK_REPLY -> WritingTool.REPLY
            target != null -> WritingTool.TRANSLATE
            else -> WritingTool.REFINE
        }
        val preference = tool.read(prefs)
        send(message, null, style, { refine(draft, requestStyle, preference) }) { reply ->
            row = Row.EDIT
            if (style == QUICK_REPLY) return@send showReplies(reply, shortcut)
            val text = (reply.opt("text") as? String).orEmpty().trim()
            when {
                text.isEmpty() -> abort("ခဏနေမှ ပြန်ကြိုးစားပါ။")
                !text.fitsPro() -> abort(PRO_LIMIT)
                !fits(text) -> abort(previewLimit.message)
                target != null -> {
                    if (state.input == "my" && target != "my")
                        Languages.remember(context, Direction(false, if (target in CHINESE_SCRIPTS) "zh" else target))
                    translated(text, state.input, target)
                }
                else -> refined(text, state.transcript, shortcut)
            }
        }
    }

    private fun refined(text: String, transcript: String, shortcut: Boolean) {
        if (!fits(text)) return abort(previewLimit.message)
        if (text == state.text) {
            state = state.copy(transcript = transcript)
            return render(UNCHANGED)
        }
        val next = state.copy(text = text, transcript = transcript)
        replace(next.edited())
        if (shortcut && applyShortEdit()) return
        render()
    }

    /** The only path that uses the network. Recheck the field on both sides of it. */
    private fun send(message: String, audio: ByteArray?, style: String?, work: ProClient.() -> JSONObject,
                     receive: (JSONObject) -> Unit) {
        if (!host.verified()) {
            audio?.fill(0)
            return changed()
        }
        if (!online || !host.proAllowed()) {
            audio?.fill(0)
            return endPro()
        }
        val active = host.pro.client()
        client = active
        progress = message
        render()
        active.request(main, { try { work() } finally { audio?.fill(0) } }) { response ->
            if (!live || client !== active) return@request
            client = null
            progress = null
            if (!host.verified()) return@request changed()
            if (!host.proAllowed()) return@request endPro()
            response.fold(receive) { failure ->
                val error = context.proError(failure)
                if (error.status == 401) return@request endPro(error.compact)
                if (inFlight != null && error.recoverable) return@request recoverSpeech()
                // Never append spoken instructions to the draft.
                val hint = if (error.status == 0 && style in PRO_STYLES.values)
                    "အင်တာနက် စစ်ပါ။ Offline ပြောင်းရန် Pro Mode ကို တို့ပါ။" else error.compact
                abort(hint, style.takeIf { error.status == 429 || error.status == 503 })
            }
        }
    }

    private fun recoverSpeech() {
        if (!host.verified()) return changed()
        if (!host.proAllowed()) return endPro()
        client?.cancel()
        client = null
        recovery = SpeechStop()
        progress = "Offline…"
        // Let continuous capture flush the current phrase before decoding.
        val active = capture
        if (active == null) finishRecovery()
        else if (!active.finishing) {
            active.finishing = true
            active.stop()
        }
        render()
    }

    private fun finishRecovery() {
        val stop = recovery ?: return
        val clips = listOfNotNull(inFlight) + queue
        inFlight = null
        queue.clear()
        host.pro.recover(context, clips, stop) { text, missing ->
            if (!live || stop !== recovery) return@recover
            if (!host.verified()) return@recover changed()
            if (!host.proAllowed()) return@recover endPro()
            if (text.isBlank()) return@recover abort(VoiceUpdate.Problem.NO_TRANSCRIPT)
            val result = joined(text)
            if (!fits(result)) return@recover abort(previewLimit.message)
            cancelWork()
            replace(state.copy(text = result, transcript = text).directed())
            render(if (missing) "Offline · စာအချို့သာ ရရှိပါသည်။" else "Offline")
            if (!missing) {
                val notice = revision
                main.postDelayed({ if (live && revision == notice) render() }, 3000)
            }
        }
    }

    private fun endCapture() {
        capture = null
        partial = null
        progress = null
    }

    private fun cancelWork() {
        stage++
        steps = emptyList()
        capture?.cancel?.invoke()
        endCapture()
        client?.cancel()
        client = null
        recovery?.cancel()
        recovery = null
        inFlight?.fill(0)
        inFlight = null
        queue.forEach { it.fill(0) }
        queue.clear()
        pendingPreviews.clear()
        liveWords = ""
        job?.cancel()
        job = null
    }

    private fun abort(message: String? = null, retryStyle: String? = null) {
        cancelWork()
        row = Row.EDIT
        if (live) render(message, retryStyle)
    }

    // ---- Listening ----

    private val spokenLanguage: String? get() = when {
        chosenVoice != null -> chosenVoice.takeUnless { it == "my" }
        state.translation != null && !inspecting -> state.translation?.language?.takeUnless { it == "my" }
        else -> SystemReading.detect(shown)
    }

    private fun listen(autoplay: Boolean, shortcut: Boolean = false) {
        if (!idle || shown.isBlank()) return
        tapFeedback()
        row = Row.LISTEN
        directPlayback = shortcut
        chosenVoice = null
        lateinit var player: BurmeseVoice
        player = BurmeseVoice(context) { message, playing ->
            if (live && voice === player) playback(message, playing)
        }
        voice = player
        player.speed = rate
        render()
        playback("", false)
        if (autoplay) playPause() else if (spokenLanguage == null) player.preview(shown)
    }

    private fun playPause() {
        val player = voice ?: return
        if (player.playing) player.toggle()
        else player.play(shown, spokenLanguage, translation = state.translation != null && !inspecting, limit = previewLimit)
    }

    private fun playback(message: String, playing: Boolean) {
        val spoken = spokenLanguage
        val paused = voice?.paused == true
        sounding = playing && !paused
        restartIdle()
        val needsVoice = spoken == null && voices.selected == null
        voiceNotice.show(when {
            !playing && message.isNotEmpty() -> message
            playing && !paused && message == BurmeseVoice.PREPARING -> message
            needsVoice -> BurmeseVoice.VOICE_SETUP
            else -> ""
        }, spoken)
        play.setImageResource(if (playing && !paused) R.drawable.ic_speech_pause else R.drawable.ic_speech_play)
        play.contentDescription = if (!playing) "Play" else if (paused) "Resume" else "Pause"
        voiceName.text = context.getString(R.string.speech_voice_menu,
            spoken?.let { Languages.name(it) } ?: voices.selected?.title ?: "Choose voice")
        voiceName.contentDescription = "Voice, ${voiceName.text}"
        save.update(shown, voices.selected, rate, spoken == null)
        save.button.visibility = if (spoken == null && !needsVoice) VISIBLE else GONE
    }

    private fun voiceMenu() {
        if (row != Row.LISTEN) return
        menu(voiceName, buildList {
            fun choose(language: String?, voice: () -> Unit) {
                chosenVoice = language
                voice()
                playback("", false)
                if (spokenLanguage == null) this@WorkspacePanel.voice?.preview(shown)
            }
            add(ToolMenu.Item("Automatic", selected = spokenLanguage == null && voices.selected == null) {
                choose(null) { voice?.stop() }
            })
            for (choice in voices.installed()) add(ToolMenu.Item(
                choice.title, selected = spokenLanguage == null && choice == voices.selected
            ) { choose("my") { voice?.changeVoice(choice) } })
            add(ToolMenu.Item("System Voices", selected = spokenLanguage != null, children = Languages.choices.map { code ->
                ToolMenu.Item(Languages.title(code), selected = spokenLanguage == code) {
                    choose(code) { voice?.stop() }
                }
            }))
        })
    }

    private fun speedMenu() {
        if (row != Row.LISTEN) return
        menu(speed, listOf(0.8f, 1f, 1.2f).map { value ->
            ToolMenu.Item(rateLabel(value), selected = value == rate) {
                rate = value
                voice?.speed = value
                speed.text = rateLabel(value)
                save.update(shown, voices.selected, value, spokenLanguage == null)
            }
        })
    }

    private fun rateLabel(value: Float) = if (value == 1f) "1×" else "$value×"

    private fun endPlayback() {
        voice?.cancel()
        voice = null
        sounding = false
        voiceNotice.show("")
    }

    private fun stopListening(lowMemory: Boolean = false) {
        if (directPlayback && !lowMemory) return leave()
        endPlayback()
        row = Row.EDIT
        render(if (lowMemory) "Low memory. Playback stopped." else null)
    }

    // ---- Presentation ----

    private fun View.available(on: Boolean) {
        isEnabled = on
        alpha = if (on) 1f else .38f
    }

    private fun android.widget.Button.compact() = apply {
        setPadding(context.dp(6), context.dp(2), context.dp(6), context.dp(2))
        minimumHeight = context.dp(44)
        maxLines = 1
        setAutoSizeTextTypeUniformWithConfiguration(11, 15, 1, TypedValue.COMPLEX_UNIT_SP)
    }

    private fun render(message: String? = null, retryStyle: String? = null, reading: Status.Reading? = null) {
        if (!live) return
        hideChoices()
        revision++
        popup?.dismiss()
        popup = null
        this.retryStyle = retryStyle
        restartIdle()

        val listening = row == Row.LISTEN
        val canEdit = editable
        val empty = state.text.isEmpty()
        paste.available(loadingDraft || canEdit)
        undo.available(canEdit && history.isNotEmpty())
        val readable = shown.isNotBlank() && partial == null
        copy.available(readable && (idle || listening || locked))
        speaker.available(readable && (idle || listening))
        speaker.setColorFilter(if (listening) palette.accent else palette.ink)
        speaker.contentDescription = if (listening) "Stop playback" else "Read Aloud"
        modeName.text = if (online) "Pro Mode" else "Offline Mode"
        modeDot.visibility = if (online) VISIBLE else GONE
        if (pro) {
            mode.contentDescription = modeName.text
            ViewCompat.replaceAccessibilityAction(mode, AccessibilityActionCompat.ACTION_CLICK,
                if (online) "Switch to Offline" else "Switch to Pro", null)
            mode.isEnabled = canEdit
            modeArrows.alpha = if (canEdit) 1f else .38f
        }
        wand.available(canEdit && online && !empty)
        more.available(idle && (inspecting || (canEdit && (editText != null || !empty || canRestore || (online && state.transcript.isNotEmpty())))))
        more.setImageResource(if (inspecting) R.drawable.ic_back else R.drawable.ic_overflow)
        more.contentDescription = if (inspecting) "Back to draft" else "More"

        val text = message ?: progress ?: if (capture != null) context.getString(R.string.mic_recording) else ""
        val hint = shown.isEmpty() && partial == null
        val content = partial ?: shown.ifEmpty {
            if (loadingDraft || text.isNotEmpty()) "" else if (fieldReadable && host.microphone()) "မိုက်ကိုနှိပ်ပြီး ပြောပါ သို့မဟုတ် စာကူးထည့်ပါ။" else "စာကူးထည့်ပါ။"
        }
        val changed = preview.text.toString() != content
        if (changed || previewHint != hint) {
            fittedViewport = null
            previewHint = hint
        }
        if (partial != null) {
            val color = androidx.core.graphics.ColorUtils.setAlphaComponent(palette.ink,
                (255 * palette.speechDraftOpacity(online)).roundToInt())
            val start = state.text.length.coerceAtMost(content.length)
            preview.text = SpannableString(content).apply {
                setSpan(ForegroundColorSpan(color), start, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        } else if (changed || preview.text is Spanned) {
            if (changed) scroll.scrollTo(0, 0)
            preview.text = content
        }
        preview.visibility = if (content.isEmpty()) GONE else VISIBLE
        preview.setTextColor(if (hint) palette.placeholder(palette.base) else palette.ink)
        if (hint) preview.textSize = 14f
        credit.visibility = if (state.credit && !inspecting && partial == null) VISIBLE else GONE
        caution.text = state.caution.orEmpty()
        caution.visibility = if (state.caution != null && !inspecting && partial == null) VISIBLE else GONE

        // Keep progress below the scrolling text. A question with choices can be long, so it scrolls above the source.
        val asking = row == Row.WORK && steps.isNotEmpty()
        val slot = if (content.isEmpty() || asking) body else this
        if (activity.parent !== slot || asking != (body.getChildAt(0) === activity)) {
            (activity.parent as LinearLayout).removeView(activity)
            if (slot === this) addView(activity, indexOfChild(voiceNotice), LayoutParams(-1, -2))
            else body.addView(activity, if (asking) 0 else body.childCount, LayoutParams(-1, -2).apply {
                bottomMargin = context.dp(if (asking) 8 else 0)
            })
            if (asking) scroll.scrollTo(0, 0)
        }
        status.text = text
        status.visibility = if (text.isEmpty()) GONE else VISIBLE
        wave.visibility = if (capture?.finishing == false) VISIBLE else GONE
        if (reading != null && reading.total > 1) {
            sections.max = reading.total
            sections.progress = reading.section - 1 // The reported section is just starting.
            sections.visibility = VISIBLE
        } else sections.visibility = GONE
        spinner.visibility = if (sections.visibility == GONE && (client != null || recovery != null || capture?.finishing == true || translating)) VISIBLE else GONE
        retry.visibility = if (retryStyle == null) GONE else VISIBLE
        activity.visibility = if (text.isEmpty()) GONE else VISIBLE

        val units = try { previewLimit.validate(shown) } catch (_: Passage.Problem) { 0 }
        val limit = previewLimit.units
        count.text = if (units >= limit * 9 / 10) String.format(Locale.US, "%,d / %,d", units, limit) else ""

        for ((key, button) in voiceButtons) {
            val recording = capture?.voice == key
            button.setImageResource(if (recording) R.drawable.ic_speech_stop else key.icon)
            button.contentDescription = when {
                recording -> "Stop recording"
                else -> key.title
            } + if (online && !recording) ", Pro online" else ""
            button.setColorFilter(if (recording) palette.onAccent else palette.accent)
            button.background = context.ripple(if (recording) palette.accent else palette.soft, 32)
            button.available(if (recording) capture?.finishing == false else canEdit)
        }
        languageTag.text = when (state.target) {
            "zh-Hans" -> "ZH 简"
            "zh-Hant" -> "ZH 繁"
            else -> state.target.uppercase(Locale.US)
        }
        language.contentDescription = "Translate to ${Languages.name(state.target)}, choose language"
        translate.contentDescription = if (translating) "Stop translation"
            else "Translate to ${Languages.name(state.target)}" + if (online) ", Pro online" else ""
        translate.setImageResource(if (translating) R.drawable.ic_speech_stop else R.drawable.ic_translate)
        translate.setColorFilter(if (translating) warning else palette.accent)
        language.available(canEdit && !empty)
        translate.available(translating || (canEdit && !empty))
        commit.contentDescription = if (state.source != null) "Apply changes" else "Insert"
        commit.available(canEdit && pending)
        // Stop must stay under the finger while text arrives. Rearrange only when editing resumes.
        if (canEdit) actions = if (empty) Actions.EMPTY else if (pending) Actions.PENDING else Actions.DRAFT
        arrange()
    }

    private var arranged: Any? = null

    private fun arrange() {
        // Keep the same views and hit targets until a decision needs its own buttons.
        val visibleRow = if (translating) Row.EDIT else row
        val key: Any = when (visibleRow) {
            Row.EDIT -> actions to online
            Row.WORK -> steps
            else -> row
        }
        if (arranged == visibleRow to key) return
        arranged = visibleRow to key
        buttons.removeAllViews()
        fun back(name: String, tap: () -> Unit) = buttons.addView(
            context.iconButton(R.drawable.ic_back, name) { if (live) tap() }.apply {
                background = context.ripple(palette.soft, 24)
            }, context.dp(48), context.dp(48))
        fun choice(title: String, name: String = title, color: Int = palette.accent, enabled: Boolean = true,
                   share: Float = 1f, tap: () -> Unit) =
            buttons.weighted(context.action(title) { if (live) tap() }.compact().apply {
                contentDescription = name
                setTextColor(color)
                available(enabled)
            }, share, gap = 8, height = context.dp(48))
        when (visibleRow) {
            Row.EDIT -> {
                if (actions != Actions.EMPTY) {
                    buttons.addView(capsule, context.dp(116), context.dp(48))
                    buttons.addView(View(context), LayoutParams(0, 1, 1f))
                }
                for ((key, button) in voiceButtons) if (fieldReadable && (online || key == Voice.MIC)) buttons.addView(button, circle())
                if (actions == Actions.PENDING) buttons.addView(commit, circle())
            }
            Row.APPLY -> {
                back("Back to editing", ::backToEditing)
                if (state.source?.canAppend == true)
                    choice("အောက်မှာထည့်ပါ", "Add below", share = 1.3f) { apply(replace = false) }
                val replaceable = state.source?.canReplace == true
                choice("အစားထိုးပါ", "Replace", warning, replaceable) { apply(replace = true) }
            }
            Row.WORK -> {
                back("Back to editing", ::backToEditing)
                val token = stage
                for (step in steps) choice(step.title) { if (token == stage) step.run() }
            }
            Row.LISTEN -> {
                if (!directPlayback) back("Back to editing", ::stopListening)
                buttons.weighted(voiceName, gap = 6, height = context.dp(48))
                speed.text = rateLabel(rate)
                speed.contentDescription = "Playback speed"
                buttons.addView(speed, LayoutParams(context.dp(48), context.dp(48)).apply { marginStart = context.dp(6) })
                buttons.addView(play, LayoutParams(context.dp(48), context.dp(48)).apply { marginStart = context.dp(6) })
                buttons.addView(save.button, LayoutParams(context.dp(48), context.dp(48)).apply { marginStart = context.dp(6) })
            }
        }
    }

    private fun circle() = LayoutParams(context.dp(48), context.dp(48)).apply { marginStart = context.dp(8) }

    // Keep a readable capsule on the narrowest floating keyboard, then enlarge the circles.
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (choicePage != null) return super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        if (row == Row.EDIT) {
            val width = MeasureSpec.getSize(widthMeasureSpec)
            val room = if (context.tabletWindow && width >= context.dp(Dimensions.WIDE_PANEL_WIDTH)) context.dp(actionWidth)
                else width - 2 * context.dp(12)
            val circles = (0 until buttons.childCount).map { buttons.getChildAt(it) }.filterIsInstance<ImageButton>()
            val empty = actions == Actions.EMPTY
            val gap = context.dp(if (room < context.dp(320)) 4 else 8)
            val size = if (empty || circles.isEmpty()) context.dp(48)
                else ((room - context.dp(84)) / circles.size - gap).coerceIn(context.dp(40), context.dp(48))
            circles.forEachIndexed { index, button ->
                val diameter = if (empty && button === voiceButtons[Voice.MIC]) size + context.dp(8) else size
                (button.layoutParams as LayoutParams).apply {
                    this.width = diameter
                    height = diameter
                    marginStart = if (empty && index == 0) 0 else gap
                    // An attached row may have resolved the previous width's margins already.
                    resolveLayoutDirection(buttons.layoutDirection)
                }
            }
            if (!empty) {
                val pair = (room - circles.size * (size + gap)).coerceAtMost(context.dp(116))
                capsule.layoutParams.width = pair
                translate.layoutParams.width = minOf(context.dp(46), pair / 2)
            }
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        // The scrolling child has unlimited height. Fit its wrapped lines to
        // the viewport instead, leaving the full passage scrollable at 14 sp.
        val width = preview.measuredWidth
        val height = scroll.measuredHeight - body.paddingTop - body.paddingBottom
        if (previewHint || width <= 0 || height <= 0 || fittedViewport == (width to height)) return
        fittedViewport = width to height
        val originalSize = preview.textSize
        for (size in floatArrayOf(18f, 16f, 14f)) {
            preview.textSize = size
            preview.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
            if (preview.measuredHeight <= height) break
        }
        if (preview.textSize != originalSize) super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private companion object {
        const val SHORT_DRAFT = 200
        const val IDLE_MS = 15 * 60_000L
        const val TRANSLATING = "ဘာသာပြန်နေသည်…"
        const val WAITING = "ခဏစောင့်ပါ..."
        // The deployed service still uses this style name.
        const val QUICK_REPLY = "Quick Reply"
        const val AUTO_REPLY = "Auto"
        val REPLY_RELATIONSHIPS = listOf(AUTO_REPLY, "Friend", "Partner", "Family", "Colleague", "Customer")
        const val REFINING = "စာပြင်နေသည်…"
        const val UNCHANGED = "စာအပြောင်းအလဲ မရှိပါ။"
        const val PRO_LIMIT = "Pro တွင် စာလုံး ၁၀၀၀၀ အထိ အသုံးပြုနိုင်ပါသည်။"
        /** The main languages, in menu order, with the service's name for each. */
        val PRO_MAIN = linkedMapOf("my" to "မြန်မာ", "en" to "English", "th" to "Thai", "ja" to "Japanese", "ko" to "Korean")
        val PRO_MORE = linkedMapOf(
            "ar" to "Arabic", "nl" to "Dutch", "fr" to "French", "de" to "German", "hi" to "Hindi",
            "id" to "Indonesian", "it" to "Italian", "pl" to "Polish", "pt" to "Portuguese", "ru" to "Russian",
            "zh-Hans" to "Simplified Chinese", "es" to "Spanish", "zh-Hant" to "Traditional Chinese",
            "tr" to "Turkish", "uk" to "Ukrainian", "ur" to "Urdu", "vi" to "Vietnamese",
        )
        val PRO_STYLES = PRO_MAIN + PRO_MORE
        val CHINESE_SCRIPTS = setOf("zh-Hans", "zh-Hant")
    }
}
