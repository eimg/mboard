package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.drawable.RotateDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.TextView
import android.widget.PopupMenu
import android.widget.ProgressBar
import org.eimg.mboard.speech.BurmeseVoice
import org.eimg.mboard.speech.ReadingLimit
import org.eimg.mboard.speech.ReadingVoice
import org.eimg.mboard.speech.ReadingVoices
import org.eimg.mboard.speech.SystemReading
import org.eimg.mboard.translation.Languages
import org.eimg.mboard.R

internal fun Context.speechProgress() = ProgressBar(this, null, android.R.attr.progressBarStyleSmall).apply {
    // ProgressBar drives the rotation. Keep a full-size arc visible from the first frame.
    indeterminateDrawable = RotateDrawable().apply {
        drawable = context.getDrawable(R.drawable.ic_speech_progress)
    }
    indeterminateTintList = android.content.res.ColorStateList.valueOf(colors.accent)
    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    visibility = View.GONE
}

/** A reading surface with fixed transport controls. Only the passage scrolls. */
@SuppressLint("ViewConstructor")
internal class SpeechPanel(context: Context, close: () -> Unit) : Tray(context, "Read Aloud", close) {
    override val actionWidth = 480
    private val voices = ReadingVoices(context)
    private val palette = context.colors
    private val prefs = Prefs(context)
    private val count = context.label("", 12f, palette.muted)
    private val passage = context.label("", 17f)
    private val notice = SpeechStatus(context)
    private val speeds = context.row()
    private val rates = listOf(0.8f, 1f, 1.2f)
    private val play = context.iconButton(R.drawable.ic_speech_play, "Play", palette.onAccent) {}
    private val stop = context.iconButton(R.drawable.ic_speech_stop, "Stop") {}
    private val paste = context.iconButton(R.drawable.ic_clipboard, "Paste") {}
    private val progress = context.speechProgress()
    private val save = SaveAudioButton(context, ::tapFeedback) {
        notice.show(it)
        scroll.scrollTo(0, 0)
    }
    private var currentText = ""
    private var rate = 1f

    private fun updateSave() = save.update(currentText, voices.selected, rate, currentText.isNotBlank())

    init {
        heading.apply {
            maxLines = 1
            gravity = Gravity.CENTER_VERTICAL or Gravity.START
            setPadding(0, context.dp(6), 0, context.dp(6))
            setAutoSizeTextTypeUniformWithConfiguration(12, 17, 1, TypedValue.COMPLEX_UNIT_SP)
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        }
        header.addView(progress, 0, LayoutParams(context.dp(20), context.dp(20)).apply {
            marginEnd = context.dp(8)
        })
        count.setPadding(context.dp(8), 0, context.dp(4), 0)
        header.addView(count, header.indexOfChild(closeButton))
        header.addView(paste, header.indexOfChild(closeButton), LayoutParams(context.dp(48), -1))
        scroll.isFillViewport = true
        scroll.isVerticalFadingEdgeEnabled = true
        scroll.setFadingEdgeLength(context.dp(12))
        body.setPadding(context.dp(6), context.dp(8), context.dp(6), context.dp(10))
        body.item(notice, 0)
        body.item(passage, 0)
        buttons.setPadding(0, context.dp(4), 0, context.dp(4))
        speeds.background = context.tile(palette.card, 24)
        speeds.setPadding(context.dp(2), 0, context.dp(2), 0)
        for (label in listOf("0.8×", "1×", "1.2×")) {
            speeds.weighted(context.label(label, 14f, bold = true).apply {
                gravity = Gravity.CENTER
                contentDescription = "Playback speed $label"
                maxLines = 1
                setAutoSizeTextTypeUniformWithConfiguration(11, 14, 1, TypedValue.COMPLEX_UNIT_SP)
            }, height = context.dp(40))
        }
        buttons.addView(speeds, context.dp(166), context.dp(48))
        buttons.weighted(View(context), height = 1)
        stop.background = context.ripple(palette.soft, 24)
        buttons.addView(stop, context.dp(48), context.dp(48))
        buttons.addView(play, LayoutParams(context.dp(48), context.dp(48)).apply {
            marginStart = context.dp(8)
        })
        buttons.addView(save.button, LayoutParams(context.dp(48), context.dp(48)).apply {
            marginStart = context.dp(8)
        })
        selectSpeed(1f)
        show("", 0)
        playback("", false, false)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Reserve Stop even while idle. Compress gaps before the speed labels.
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val gap = ((width - context.dp(248)) / 10).coerceIn(context.dp(4), context.dp(10))
        (stop.layoutParams as LayoutParams).marginStart = gap
        (play.layoutParams as LayoutParams).marginStart = gap
        (save.button.layoutParams as LayoutParams).marginStart = gap
        val room = width - 2 * context.dp(12) - buttons.paddingLeft - buttons.paddingRight -
            3 * context.dp(48) - 3 * gap
        speeds.layoutParams.width = room.coerceIn(0, context.dp(166))
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    override fun tapFeedback() {
        prefs.haptics.play(this)
    }

    fun bind(onPaste: () -> Unit, onPlayPause: () -> Unit, onStop: () -> Unit, onSpeed: (Float) -> Unit) {
        fun View.listen(action: () -> Unit) {
            setOnClickListener { if (live) { tapFeedback(); action() } }
        }
        paste.listen(onPaste)
        play.listen(onPlayPause)
        stop.listen(onStop)
        rates.forEachIndexed { i, rate ->
            speeds.getChildAt(i).listen { selectSpeed(rate); onSpeed(rate) }
        }
    }

    private var selection: String? = null
    val language get() = (selection ?: SystemReading.detect(currentText)).takeUnless { it == "my" }

    fun bindVoices(choose: (ReadingVoice?) -> Unit) {
        heading.setOnClickListener {
            if (!live) return@setOnClickListener
            tapFeedback()
            val choices = voices.installed()
            PopupMenu(context, heading).apply {
                menu.add(1, 0, 0, "Automatic")
                choices.forEachIndexed { index, voice ->
                    menu.add(0, index, index + 1, voice.title).isChecked = language == null && voice == voices.selected
                }
                menu.setGroupCheckable(0, true, true)
                val system = menu.addSubMenu("System Voices")
                Languages.choices.forEachIndexed { index, code -> system.add(2, index, index, Languages.title(code)) }
                setOnMenuItemClickListener { item ->
                    if (!live || item.hasSubMenu()) return@setOnMenuItemClickListener false
                    selection = when (item.groupId) {
                        0 -> "my"
                        1 -> null
                        else -> Languages.choices[item.itemId]
                    }
                    choose(if (item.groupId == 0) choices[item.itemId] else null)
                    updateSave()
                    playback("", false, false)
                    true
                }
                show()
            }
        }
    }

    private fun selectSpeed(rate: Float) {
        this.rate = rate
        updateSave()
        rates.forEachIndexed { i, value ->
            val selected = value == rate
            (speeds.getChildAt(i) as TextView).apply {
                isSelected = selected
                setTextColor(if (selected) palette.onAccent else palette.muted)
                background = context.ripple(if (selected) palette.accent else 0)
            }
        }
    }

    fun show(text: String, units: Int, limit: Int = ReadingLimit.DRAFT.units) {
        count.text = String.format(java.util.Locale.US, "%,d / %,d", units, limit)
        val compact = units > 48 || text.count { it == '\n' } >= 2
        currentText = text
        playback("", false, false)
        updateSave()
        val empty = text.isBlank()
        passage.text = if (empty) "အသံထွက်ဖတ်ရန် စာကူးထည့်ပါ။" else text
        passage.setTextColor(if (empty) palette.muted else palette.ink)
        passage.textSize = if (empty || compact) 14f else 17f
        passage.setLineSpacing(context.dp(if (compact) 2 else 4).toFloat(), 1f)
        passage.gravity = if (empty) Gravity.CENTER else Gravity.START
        body.gravity = if (empty) Gravity.CENTER else Gravity.TOP
        play.isEnabled = !empty
        play.alpha = if (empty) 0.4f else 1f
        play.background = context.ripple(palette.accent, 24)
        scroll.scrollTo(0, 0)
    }

    fun playback(status: String, active: Boolean, paused: Boolean) {
        val preparing = active && !paused && status == BurmeseVoice.PREPARING
        progress.visibility = if (preparing) VISIBLE else GONE
        heading.setTextColor(if (preparing) palette.accent else palette.ink)
        val title = if (active) status else language?.let(Languages::name) ?: voices.selected?.title ?: "Choose voice"
        heading.text = context.getString(R.string.speech_voice_menu, title)
        val needsVoice = language == null && voices.selected == null
        save.button.visibility = if (language == null && !needsVoice) VISIBLE else GONE
        val error = !active && status.isNotEmpty()
        notice.show(if (error) status else if (needsVoice) BurmeseVoice.VOICE_SETUP else "", language)
        if (error) scroll.scrollTo(0, 0)
        passage.visibility = if (error && !play.isEnabled) GONE else VISIBLE
        stop.visibility = if (active) VISIBLE else GONE
        play.contentDescription = if (!active) "Play" else if (paused) "Resume" else "Pause"
        play.setImageResource(if (active && !paused) R.drawable.ic_speech_pause else R.drawable.ic_speech_play)
    }
}
