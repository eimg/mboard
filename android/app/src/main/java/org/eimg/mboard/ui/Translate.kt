package org.eimg.mboard.ui

import android.content.ClipboardManager
import android.content.Context
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import android.widget.*
import androidx.core.view.doOnLayout
import org.eimg.mboard.R
import org.eimg.mboard.engine.isWellFormedUtf16
import org.eimg.mboard.speech.Note
import org.eimg.mboard.speech.Notebook
import org.eimg.mboard.translation.*

/** Only call in response to a dedicated Paste action. Never resolve URIs or rich content. */
internal fun Context.explicitPaste(privateLimit: Int? = null,
                                   tooLong: () -> Unit = {}): String? = runCatching {
    val clip = getSystemService(ClipboardManager::class.java).primaryClip ?: return@runCatching null
    if (clip.itemCount != 1) return@runCatching null
    val item = clip.getItemAt(0)
    if (item.uri != null || item.intent != null) return@runCatching null
    val text = item.text ?: return@runCatching null
    if (text.length > (privateLimit ?: Passage.MAX_BYTES)) {
        tooLong()
        return@runCatching null
    }
    text.toString().also {
        if (privateLimit == null) Passage.validate(it)
        else require(it.isNotEmpty() && '\u0000' !in it && it.isWellFormedUtf16())
    }
}.onFailure { if (it is Passage.Problem && it.oversized) tooLong() }.getOrNull()

internal fun Translation.explanation() = when {
    uncertain -> "စာအချို့ကို ဘာသာမပြန်ဘဲ မူရင်းအတိုင်း ထားနိုင်ပါသည်။ စစ်ဆေးပြီးမှ အသုံးပြုပါ။"
    retried -> "ပုဒ်ဖြတ်ပုံပြောင်း၍ ထပ်မံဘာသာပြန်ထားပါသည်။ အဓိပ္ပာယ်ကို စစ်ဆေးပါ။"
    else -> "ဘာသာပြန်ချက် မှားနိုင်သဖြင့် ပြန်စစ်ပါ။"
}

class Translate : MBoardActivity() {
    private var review: NoteReview? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val id = intent.getLongExtra("note", -1)
        if (id <= 0) return finish()
        @Suppress("DEPRECATION")
        val saved = lastCustomNonConfigurationInstance as? NoteReview.Draft
        page("Translate note") {
            review = NoteReview(this@Translate, id, this, saved = saved)
        }
    }

    @Deprecated("Retain the review in RAM across configuration changes")
    override fun onRetainCustomNonConfigurationInstance(): Any? = review?.snapshot()

    override fun onStart() {
        super.onStart()
        review?.start()
    }

    override fun onPause() {
        review?.stopPlayback()
        super.onPause()
    }

    override fun onStop() {
        review?.stop()
        super.onStop()
    }
}

/** The history card and full reader share routing, model setup and save behavior. */
internal class NoteReview(
    private val host: MBoardActivity,
    private val id: Long,
    container: LinearLayout,
    private val translator: Translator = reviewTranslator(),
    private val saved: Draft? = null,
    private val inlineSource: String? = null,
    private val playback: NotePlayback = NotePlayback(host),
    private val bottomClearance: Int = 0,
    private val closeInline: (() -> Unit)? = null,
    private val onDisplay: ((Translation?, Direction) -> Unit)? = null,
    private val onSaved: () -> Unit = {}
) {
    private val audio = host.column()
    private var active = false
    private val inline get() = inlineSource != null
    private lateinit var field: TextView
    private var switch: Button? = null
    private lateinit var language: Button
    private val resultActions = if (inline) host.row() else null
    private var card: ModelCard? = null
    private val modelListener: (ModelStatus) -> Unit = { state ->
        card?.show(state)
        if (state.ready && state.busy == null && card != null) translate()
    }
    private lateinit var output: LinearLayout
    private lateinit var submit: Button
    private var sourceNote: Note? = null
    private var direction = Direction(false)
    private var request: TranslationJob? = null
    private var last: Translation? = null
    private var lastSaved = false
    private var generation = 0
    private var waitingForPack = false
    data class Draft(val note: Note, val direction: Direction, val review: Translation?, val saved: Boolean, val setup: Boolean)

    init {
        with(container) {
            language = host.settingRow("Choose language", kind = RowKind.CHOICE) {
                host.chooseLanguage(direction, sourceNote?.translations.orEmpty().keys,
                    switchDirection = if (inline) ::switchDirection else null,
                    translateAgain = if (inline && last != null) ::translate else null) {
                    selectRoute(it, runIfMissing = true)
                }
            }.apply { isEnabled = false }
            if (resultActions != null) {
                item(View(host).apply { setBackgroundColor(host.colors.line) }, 12, height = host.dp(1))
                item(host.row().apply {
                    weighted(language.apply {
                        setPaddingRelative(0, host.dp(4), 0, host.dp(4))
                        minimumHeight = host.dp(48)
                        compoundDrawablePadding = 0
                        setTextColor(host.colors.accent)
                        textSize = 15f
                    })
                    addView(resultActions)
                    if (closeInline != null) addView(host.iconButton(R.drawable.ic_close, "Close translation",
                        host.colors.muted, closeInline), host.dp(48), host.dp(48))
                }, 4)
            } else {
                item(language)
                switch = host.action("Switch direction", tap = ::switchDirection).also {
                    it.isEnabled = false
                    item(it)
                }
            }
            field = host.privateLabel("", 18f).apply {
                background = host.tile(host.colors.card)
                setPadding(host.dp(16), host.dp(12), host.dp(16), host.dp(12))
                setTextIsSelectable(true)
                isSaveEnabled = false
            }
            if (!inline) item(field)
            submit = host.action(host.getString(org.eimg.mboard.R.string.translate), true) {
                if (request != null) resetOutput() else translate()
            }.apply { isEnabled = false }
            item(submit, 12)
            output = host.column()
            item(output, if (inline) 0 else 8)
        }
    }

    fun start() {
        active = true
        if (sourceNote != null) {
            if (card != null) Offline.observe(host, modelListener)
            if (waitingForPack) translate()
            return
        }
        val token = generation
        if (saved != null && saved.note.id == id) {
            bind(saved.note, saved.direction)
            if (saved.setup) setupModel()
            saved.review?.let { show(it, saved.saved) }
        } else Notebook.run(host, { find(id) }) { result ->
            if (token != generation || !active || host.isDestroyed || host.isFinishing) return@run
            val note = result.getOrNull()
            if (note == null || inlineSource != null && note.body != inlineSource) message("Note is no longer available.")
            else {
                bind(note, note.language?.let { Direction.saved(it) } ?:
                    if (Passage.toBurmese(note.body)) Direction(true) else Languages.preferred(host, note = true))
                note.translation?.let { show(Translation(it, false, false), true) } ?: translate()
            }
        }
    }

    private fun bind(note: Note, route: Direction) {
        sourceNote = note
        if (!inline) field.text = note.body
        select(route)
        language.isEnabled = true
        switch?.isEnabled = true
        submit.isEnabled = true
    }

    fun snapshot(): Draft? = sourceNote?.let { Draft(it, direction, last, lastSaved, card != null) }

    fun stopPlayback() = playback.stop(audio)

    fun stop() {
        stopPlayback()
        active = false
        Offline.forget(modelListener)
        if (sourceNote == null) generation++
        if (request != null) resetOutput()
    }

    private fun switchDirection() {
        selectRoute(Direction(!direction.incoming), runIfMissing = false)
    }

    private fun selectRoute(route: Direction, runIfMissing: Boolean) {
        if (!active) return
        resetOutput()
        select(route)
        val saved = sourceNote?.translations?.get(route.savedCode)
        if (saved != null) show(Translation(saved, false, false), saved = true)
        else if (runIfMissing) translate()
    }

    private fun select(route: Direction) {
        direction = route
        language.text = route.label
        language.contentDescription = route.label + ". Choose language"
        submit.text = if (route.extra) "Translate with Google" else host.getString(org.eimg.mboard.R.string.translate)
    }

    private fun setupModel() {
        output.removeAllViews()
        submit.visibility = View.GONE
        card = ModelCard(host).also { output.item(it.view) }
        Offline.observe(host, modelListener)
        output.post { revealOutput(output.height) }
    }

    // Scroll the result above the floating microphone without clipping the list behind it.
    private fun revealOutput(height: Int) {
        output.requestRectangleOnScreen(android.graphics.Rect(0, 0, output.width, height + bottomClearance))
    }

    private fun installPack(route: Direction) {
        val token = generation
        message(packPrompt(route))
        offerEnglish(route)
        output.item(host.action("Download ${route.name}", true) {
            if (token != generation) return@action
            waitingForPack = true
            message("Downloading ${route.name}…")
            Languages.change(host, route.language, false) { success ->
                if (token != generation || host.isFinishing || host.isDestroyed) return@change
                if (!active || !host.lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) return@change
                waitingForPack = false
                if (success) translate() else {
                    message("Could not download ${route.name}. Check your connection and storage.")
                    offerEnglish(route)
                    output.item(host.action("Try again", true) { if (token == generation) installPack(route) })
                }
            }
        })
    }

    private fun offerEnglish(route: Direction) {
        if (route.incoming || !route.extra) return
        val token = generation
        output.item(host.action(host.getString(R.string.show_english)) {
            if (!active || token != generation || waitingForPack) return@action
            val english = Direction(false)
            selectRoute(english, runIfMissing = false)
            if (last == null) requestTranslation(previewOnly = true)
        })
    }

    private fun resetOutput() {
        playback.stop(audio)
        saveButton = null
        Offline.forget(modelListener)
        card = null
        waitingForPack = false
        submit.visibility = View.VISIBLE
        resultActions?.removeAllViews()
        generation++
        request?.cancel()
        request = null
        onDisplay?.invoke(null, direction)
        last = null
        lastSaved = false
        select(direction)
        output.removeAllViews()
    }

    private fun message(value: String) {
        output.removeAllViews()
        output.item(host.label(value, 16f, host.colors.muted).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        })
    }

    private fun translate() = requestTranslation(previewOnly = false)

    private fun requestTranslation(previewOnly: Boolean) {
        resetOutput()
        val note = sourceNote ?: return
        val input = note.body
        val version = generation
        if (!active) return
        if (!inline) host.getSystemService(android.view.inputmethod.InputMethodManager::class.java)
            .hideSoftInputFromWindow(field.windowToken, 0)
        submit.text = host.getString(org.eimg.mboard.R.string.cancel)
        request = translator.savedNote(host, input, direction) receive@{ status ->
            if (version != generation || !active || host.isDestroyed || host.isFinishing) return@receive
            if (status !is Status.Reading) {
                request = null
                select(direction)
            }
            when (status) {
                is Status.Reading -> message(status.message)
                is Status.Failure -> {
                    message(status.message)
                    if (status.setup) setupModel()
                    if (status.missing != null) installPack(status.missing)
                    else status.failedPack?.let(::offerEnglish)
                }
                is Status.Result -> {
                    show(status.review)
                    if (previewOnly) return@receive
                    Languages.remember(host, direction, note = true)
                    if (direction.savedCode !in note.translations &&
                        status.review.text != input && !status.review.uncertain) {
                        save(status.review, automatic = true)
                    }
                }
            }
        }
    }

    private fun show(review: Translation, saved: Boolean = false) {
        onDisplay?.invoke(review, direction)
        last = review
        lastSaved = saved
        val note = sourceNote
        val version = generation
        with(output) {
            removeAllViews()
            val heading = if (saved) "Saved translation" else "Review translation"
            val speaker = playback.speaker(audio, review.text, "Read translation aloud", direction.systemVoice) { active && last === review }
            if (onDisplay != null) {
                submit.visibility = View.GONE
            } else if (resultActions != null) {
                submit.visibility = View.GONE
                resultActions.removeAllViews()
                resultActions.addView(speaker, host.dp(48), host.dp(48))
                resultActions.addView(host.noteCopyButton(host.getString(R.string.copy_translation), review.text),
                    host.dp(48), host.dp(48))
            } else {
                item(host.row().apply {
                    weighted(host.label(heading, 20f, host.colors.ink, true).apply {
                        if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
                    })
                    addView(speaker, host.dp(48), host.dp(48))
                })
            }
            if (onDisplay == null) item(host.privateLabel(review.text, if (inline) 18f else 19f).apply {
                isSaveEnabled = false
                if (inline) {
                    setLineSpacing(host.dp(7).toFloat(), 1f)
                    setPaddingRelative(0, host.dp(4), host.dp(10), host.dp(4))
                } else {
                    background = host.tile(host.colors.card)
                    setPadding(host.dp(16), host.dp(12), host.dp(16), host.dp(12))
                }
                setTextIsSelectable(true)
            }, if (inline) 0 else 8)
            item(audio, 0)
            if (inline && saved) item(host.label(heading, 13f, host.colors.muted), 4)
            if (direction.extra) item(ImageView(context).apply {
                setImageDrawable(context.translationBadge())
                contentDescription = "Translated by Google"
                scaleType = ImageView.ScaleType.FIT_CENTER
            }, 6, host.dp(122), host.dp(16))
            item(host.label(review.explanation(), 12f, host.colors.muted).apply {
                setPaddingRelative(0, 0, host.dp(10), 0)
            }, 4)
            if (!inline) item(host.action(host.getString(R.string.copy_translation)) {}.apply {
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
                val restore = Runnable { setText(R.string.copy_translation) }
                setOnClickListener {
                    removeCallbacks(restore)
                    if (host.copyPrivate(review.text)) {
                        setText(R.string.copied_check)
                        postDelayed(restore, COPY_CONFIRMATION_MS)
                    } else restore.run()
                }
            })
            if (note != null && !saved) {
                val button = host.action("Save translation with note", true) {
                    if (active && generation == version && last === review && !lastSaved) save(review)
                }
                saveButton = button
                item(button)
            }
        }
        if (!saved || inline) output.doOnLayout {
            output.post {
                if (active && generation == version && last === review) {
                    revealOutput(minOf(output.height, host.dp(240)))
                }
            }
        }
    }

    private var saveButton: Button? = null

    private fun save(review: Translation, automatic: Boolean = false) {
        val note = sourceNote ?: return
        val button = saveButton ?: return
        if (!button.isEnabled) return
        button.isEnabled = false
        button.setText(R.string.saving_translation)
        val version = generation
        val language = direction.savedCode
        Notebook.run(host, { attach(note, language, review.text, overwrite = !automatic) }) { result ->
            if (host.isFinishing || host.isDestroyed) return@run
            val ok = result.getOrNull() == true
            if (ok) {
                val current = sourceNote ?: return@run
                sourceNote = current.copy(language = language,
                    translations = current.translations + (language to review.text))
                onSaved()
            }
            if (generation != version || last !== review) return@run
            if (ok) show(review, true) else {
                button.isEnabled = true
                button.setText(R.string.retry_save_translation)
                if (output.indexOfChild(button) == output.childCount - 1)
                    output.note("Could not save. Check that the original note has not changed.")
            }
        }
    }
}

/** Serialize sections through one language route and only save a complete result. */
internal fun Translator.savedNote(host: Context, text: String, route: Direction,
                                  report: (Status) -> Unit): TranslationJob {
    val pieces = try { Passage.sections(text) } catch (problem: Passage.Problem) {
        report(Status.Failure(problem.explanation))
        return TranslationJob()
    }
    if (pieces.size <= 1) return request(host, text, route, report)
    val job = TranslationJob()
    val output = StringBuilder()
    var uncertain = false
    var retried = false
    val main = android.os.Handler(android.os.Looper.getMainLooper())
    fun next(index: Int) {
        if (job.stopped.get()) return
        if (index == pieces.size) {
            report(Status.Result(Translation(output.toString(), uncertain, retried), route))
            return
        }
        val part = pieces[index]
        if (part.isBlank()) {
            output.append(part)
            main.post { next(index + 1) }
            return
        }
        job.section = request(host, part.trim(), route) { result ->
            if (!job.stopped.get()) when (result) {
                is Status.Reading -> report(Status.Reading("${index + 1}/${pieces.size} · ${result.message}"))
                is Status.Failure -> report(result)
                is Status.Result -> {
                    uncertain = uncertain || result.review.uncertain
                    retried = retried || result.review.retried
                    output.append(part.takeWhile { it.isWhitespace() }).append(result.review.text)
                        .append(part.takeLastWhile { it.isWhitespace() })
                    main.post { next(index + 1) }
                }
            }
        }
    }
    next(0)
    return job
}
