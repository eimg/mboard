package org.eimg.mboard.ui

import android.content.*
import android.os.PersistableBundle
import android.graphics.Canvas
import android.graphics.Paint
import android.text.InputFilter
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewTreeObserver
import android.view.inputmethod.EditorInfo
import android.widget.*
import android.view.View.GONE
import android.view.View.VISIBLE
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat.AccessibilityActionCompat
import org.eimg.mboard.R
import org.eimg.mboard.engine.isWellFormedUtf16
import org.eimg.mboard.speech.Listening
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.VoiceUpdate

internal fun Context.copyPrivate(text: String): Boolean {
    if (!text.isWellFormedUtf16()) return false
    val clip = ClipData.newPlainText("MBoard", text)
    clip.description.extras = PersistableBundle().apply {
        putBoolean("android.content.extra.IS_SENSITIVE", true)
    }
    val success = runCatching { getSystemService(ClipboardManager::class.java).setPrimaryClip(clip) }.isSuccess
    if (!success || android.os.Build.VERSION.SDK_INT < 33) {
        Toast.makeText(this, if (success) "Copied" else "Clipboard unavailable", Toast.LENGTH_SHORT).show()
    }
    return success
}

internal fun Context.noteCopyButton(label: String, value: String) = noteCopyButton(label) { value }

internal fun Context.noteCopyButton(label: String, value: () -> String) =
    iconButton(R.drawable.ic_copy, label) {}.apply {
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        val restore = Runnable {
            setImageResource(R.drawable.ic_copy)
            contentDescription = label
        }
        setOnClickListener {
            removeCallbacks(restore)
            if (copyPrivate(value())) {
                setImageResource(R.drawable.ic_check)
                contentDescription = "Copied"
                postDelayed(restore, COPY_CONFIRMATION_MS)
            } else restore.run()
        }
    }

internal fun Context.privateLabel(value: String, size: Float) = object : TextView(this) {
    override fun onTextContextMenuItem(id: Int): Boolean {
        if (id != android.R.id.copy) return super.onTextContextMenuItem(id)
        val a = minOf(selectionStart, selectionEnd)
        val b = maxOf(selectionStart, selectionEnd)
        if (a >= 0 && b > a) context.copyPrivate(text.subSequence(a, b).toString())
        return true
    }
}.apply {
    text = value
    textSize = size
    setTextColor(colors.ink)
    setLineSpacing(dp(3).toFloat(), 1f)
}

// Retain plain text and the directional selection across configuration changes.
// Never retain the old View, its spans, or a saved-state Bundle.
internal class FieldDraft(field: EditText) {
    private val text = field.text.toString()
    private val start = field.selectionStart
    private val end = field.selectionEnd
    private val focused = field.hasFocus()

    fun restore(field: EditText) {
        field.setText(text)
        if (focused) field.requestFocus()
        if (start !in 0..field.length() || end !in 0..field.length()) return
        field.setSelection(start, end)
        // Android can sort a backward selection when creating drag handles on
        // first window focus. Preserve the active end only for that same range.
        if (start <= end || field.hasWindowFocus()) return
        field.viewTreeObserver.addOnWindowFocusChangeListener(object : ViewTreeObserver.OnWindowFocusChangeListener {
            override fun onWindowFocusChanged(hasFocus: Boolean) {
                if (!hasFocus) return
                field.viewTreeObserver.removeOnWindowFocusChangeListener(this)
                if (field.selectionStart == end && field.selectionEnd == start && field.text.toString() == text)
                    field.setSelection(start, end)
            }
        })
    }
}

internal fun Context.privateInput(limit: Int, allowPaste: ((String) -> Boolean)? = null,
    followCaretWhenUnfocused: Boolean = true, pasteError: (() -> Unit)? = null): EditText = object : EditText(this) {
    init {
        setTextColor(colors.ink)
        setHintTextColor(colors.placeholder())
    }

    // Resizing for the keyboard otherwise scrolls the reader back to the old caret.
    override fun bringPointIntoView(offset: Int): Boolean {
        if (followCaretWhenUnfocused || isFocused) return super.bringPointIntoView(offset)
        val bottom = maxOf(0, (layout?.height ?: 0) + totalPaddingTop + totalPaddingBottom - height)
        if (scrollY <= bottom) return false
        scrollTo(0, bottom)
        return true
    }

    override fun onTextContextMenuItem(id: Int): Boolean {
        val start = minOf(selectionStart, selectionEnd)
        val end = maxOf(selectionStart, selectionEnd)
        when (id) {
            android.R.id.copy, android.R.id.cut -> {
                if (start < 0 || end <= start) return false
                if (context.copyPrivate(text.subSequence(start, end).toString()) &&
                    id == android.R.id.cut && keyListener != null) text.delete(start, end)
                return true
            }
            android.R.id.paste, android.R.id.pasteAsPlainText -> {
                if (keyListener == null || start < 0) return false
                // A host selection can point between the two halves of an emoji.
                fun splitsPair(offset: Int) = offset in 1 until text.length &&
                    text[offset - 1].isHighSurrogate() && text[offset].isLowSurrogate()
                if (splitsPair(start) || splitsPair(end)) return true
                val plain = context.explicitPaste(limit)
                if (plain == null || text.length - (end - start) + plain.length > limit) {
                    pasteError?.invoke() ?: Toast.makeText(context, "စာသားတစ်ခုတည်းကို အတိုချုံ့၍ ကူးပြီး ပြန်စမ်းပါ။", Toast.LENGTH_SHORT).show()
                } else if (allowPaste == null || allowPaste(text.toString().replaceRange(start, end, plain))) {
                    text.replace(start, end, plain)
                }
                return true
            }
        }
        return super.onTextContextMenuItem(id)
    }
}

// IME replacements bypass the paste menu. LengthFilter would keep only a prefix.
internal fun EditText.requireWholeEdits(limit: Int) {
    filters = arrayOf(InputFilter { _, start, end, dest, from, to ->
        val remaining = limit - (dest.length - (to - from))
        if (start == end || end - start <= remaining) null else {
            Toast.makeText(context, "Too long. Limit is $limit characters.", Toast.LENGTH_SHORT).show()
            dest.subSequence(from, to)
        }
    })
}

internal fun Context.reviewField(prompt: String, limit: Int, allowPaste: ((String) -> Boolean)? = null,
    followCaretWhenUnfocused: Boolean = true, pasteError: (() -> Unit)? = null) =
    privateInput(limit, allowPaste, followCaretWhenUnfocused, pasteError).apply {
    hint = prompt
    contentDescription = prompt
    textSize = 18f
    minLines = 3
    maxLines = 8
    setPadding(dp(16), dp(14), dp(16), dp(14))
    gravity = Gravity.TOP or Gravity.START
    background = tile(colors.card, 14)
    inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or
        InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
    imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI
    filters = arrayOf(InputFilter.LengthFilter(limit))
    isSaveEnabled = false
    importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
}

/** A short history of input levels only. No microphone samples leave the recorder. */
internal class Levels(context: Context, tint: Int) : View(context) {
    constructor(context: Context) : this(context, context.colors.accent)
    override fun getAccessibilityClassName(): CharSequence = Button::class.java.name
    private val levels = IntArray(11)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = tint
        strokeCap = Paint.Cap.ROUND
    }
    fun push(level: Int) {
        levels.copyInto(levels, endIndex = levels.size, startIndex = 1)
        levels[levels.lastIndex] = level
        invalidate()
    }
    fun reset() {
        levels.fill(0)
        invalidate()
    }
    override fun onDraw(canvas: Canvas) {
        val space = (width - paddingLeft - paddingRight).toFloat() / levels.size
        paint.strokeWidth = minOf(space * 0.55f, height / 3f)
        val mid = height / 2f
        for (i in levels.indices) {
            val x = paddingLeft + (i + 0.5f) * space
            val h = 0.5f + levels[i] * (mid - paddingTop - paint.strokeWidth).coerceAtLeast(0f) / 100f
            canvas.drawLine(x, mid - h, x, mid + h, paint)
        }
    }
}

/** Keep active recording and processing distinct from the idle toolbar. */
private val Palette.voiceTint: Int
    get() = if (android.graphics.Color.luminance(base) > .4f) 0xff074caa.toInt() else 0xffadd8ff.toInt()

/** The two views live in the normal suggestion and microphone slots, never over the keys. */
internal class VoiceControls(
    private val context: Context, private val cancel: () -> Unit,
    private val create: (Context, (VoiceUpdate) -> Unit) -> Recording = ::Listening,
    palette: Palette = context.colors,
    online: Boolean = false,
    private val feedback: () -> Unit = {},
    private val showOfflineOffer: () -> Unit = {},
    private val recovered: (String) -> Unit = {},
    private val problem: (String) -> Unit,
    private val ready: (String) -> Unit
) {
    private enum class Phase { IDLE, STARTING, LISTENING, READING }
    private var phase = Phase.IDLE
    private var session: Recording? = null
    private var generation = 0L
    private var draft = false
    private val draftOpacity = palette.speechDraftOpacity(online)
    val preview = context.label("", 16f, palette.ink).apply {
        setPadding(context.dp(5), 0, 0, 0)
        gravity = Gravity.CENTER
        maxLines = 1
        ellipsize = android.text.TextUtils.TruncateAt.START
        isSaveEnabled = false
        setAutoSizeTextTypeUniformWithConfiguration(15, 17, 1, android.util.TypedValue.COMPLEX_UNIT_DIP)
    }
    private val spinner = ProgressBar(context, null, android.R.attr.progressBarStyleSmall).apply {
        indeterminateTintList = android.content.res.ColorStateList.valueOf(palette.voiceTint)
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val wave = SpeechWaveform(context, palette.voiceTint).apply {
        contentDescription = "Finish dictation"
        isFocusable = true
        isSoundEffectsEnabled = false
        background = context.ripple(0)
        setOnClickListener {
            if (phase != Phase.LISTENING) return@setOnClickListener
            feedback()
            reading()
            session?.stop()
        }
        setOnLongClickListener {
            if (phase == Phase.LISTENING) cancelPhrase()
            true
        }
        ViewCompat.replaceAccessibilityAction(this, AccessibilityActionCompat.ACTION_LONG_CLICK,
            "Cancel dictation") { _, _ -> performLongClick() }
    }
    val microphone = object : FrameLayout(context) {
        override fun onDetachedFromWindow() {
            dispose()
            super.onDetachedFromWindow()
        }
    }.apply {
        isSoundEffectsEnabled = false
        addView(wave, -1, -1)
        addView(spinner, FrameLayout.LayoutParams(context.dp(20), context.dp(20), Gravity.CENTER))
    }

    private fun cancelPhrase() {
        feedback()
        dispose()
        cancel()
    }

    fun listen() {
        dispose()
        phase = Phase.STARTING
        draft = false
        preview.setText(R.string.mic_start)
        wave.visibility = GONE
        wave.reset()
        spinner.visibility = VISIBLE
        microphone.contentDescription = "Starting dictation, cancel"
        microphone.setOnClickListener { if (phase == Phase.STARTING) cancelPhrase() }
        val token = generation
        val recording = create(context) { event ->
            if (token == generation) status(event)
        }
        session = recording
        recording.start()
    }

    private fun recording() {
        if (phase != Phase.STARTING) return
        phase = Phase.LISTENING
        microphone.setOnClickListener(null)
        microphone.isClickable = false
        microphone.contentDescription = null
        spinner.visibility = GONE
        wave.visibility = VISIBLE
        preview.setText(R.string.mic_recording)
    }

    private fun reading() {
        phase = Phase.READING
        if (!draft) preview.setText(R.string.mic_reading)
        wave.visibility = GONE
        spinner.visibility = VISIBLE
        microphone.setOnClickListener(null)
        microphone.isClickable = false
        microphone.contentDescription = "Transcribing"
    }

    private fun status(event: VoiceUpdate) {
        when (event) {
            is VoiceUpdate.Meter -> if (phase != Phase.READING) {
                recording()
                wave.push(event.level)
            }
            is VoiceUpdate.Draft -> if (event.text.isNotBlank()) {
                val accept = event.insertOffline
                if (phase == Phase.READING && accept != null) {
                    preview.text = preview.context.getString(R.string.mic_offline_result, event.text)
                    preview.contentDescription = "Insert offline dictation"
                    ViewCompat.setStateDescription(preview, event.text)
                    preview.setOnClickListener { accept() }
                    showOfflineOffer()
                } else if (phase != Phase.READING) {
                    recording()
                    draft = true
                    preview.text = event.text
                } else return
                preview.alpha = draftOpacity
            }
            VoiceUpdate.Reading -> reading()
            is VoiceUpdate.Problem -> {
                dispose()
                problem(event.description)
            }
            is VoiceUpdate.Result -> {
                dispose()
                if (event.recoveredOffline) recovered(event.text) else ready(event.text)
            }
        }
    }

    fun dispose() {
        generation++
        preview.alpha = 1f
        preview.setOnClickListener(null)
        preview.isClickable = false
        preview.contentDescription = null
        ViewCompat.setStateDescription(preview, null)
        phase = Phase.IDLE
        session?.cancel()
        session = null
    }
}

/** A rolling trace sampled by elapsed time so redraws never speed it up. */
internal class SpeechWaveform @JvmOverloads constructor(
    context: Context, tint: Int = context.colors.voiceTint, private val panel: Boolean = false
) : View(context) {
    override fun getAccessibilityClassName(): CharSequence =
        if (isClickable) Button::class.java.name else super.getAccessibilityClassName()
    private val interval = if (panel) 90 else 150
    private val scale = resources.displayMetrics.density * (if (panel) 2f else 1f)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = tint
        strokeCap = Paint.Cap.ROUND
        strokeWidth = .9f
    }
    private val levels = FloatArray(if (panel) 27 else 13)
    private val taper = FloatArray(levels.size) { (.45 + .55 * kotlin.math.sin(Math.PI * it / levels.lastIndex)).toFloat() }
    private var sampledAt = -1L
    private var motion = true

    fun reset() {
        sampledAt = if (panel) android.os.SystemClock.uptimeMillis() else -1L
        motion = android.animation.ValueAnimator.areAnimatorsEnabled()
        // Pro has its own stop button. Keep a static waveform with motion off.
        levels.fill(if (panel && !motion) 4f else 0f)
        invalidate()
    }

    fun push(level: Int) {
        if (!motion) return
        val now = android.os.SystemClock.uptimeMillis()
        val sample = level.coerceIn(0, 100) * .08f
        if (sampledAt < 0) {
            levels.fill(sample)
            sampledAt = now
        } else {
            val steps = ((now - sampledAt) / interval).coerceAtMost(levels.size.toLong()).toInt()
            if (steps > 0) {
                val last = levels.last()
                levels.copyInto(levels, 0, steps)
                levels.fill(last, levels.size - steps)
                sampledAt = now
            }
            levels[levels.lastIndex] = sample
        }
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        canvas.save()
        canvas.translate(width / 2f, height / 2f)
        canvas.scale(scale, scale)
        if (!motion && !panel) canvas.drawRoundRect(-7f, -7f, 7f, 7f, 2f, 2f, paint)
        else for (i in levels.indices) {
            val half = .25f + levels[i] * taper[i]
            val x = 2f * i - levels.lastIndex
            canvas.drawLine(x, -half, x, half, paint)
        }
        canvas.restore()
    }
}
