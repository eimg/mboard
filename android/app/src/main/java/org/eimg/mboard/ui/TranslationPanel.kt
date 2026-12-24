package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import org.eimg.mboard.R
import org.eimg.mboard.engine.Dimensions
import org.eimg.mboard.translation.Translation
import org.eimg.mboard.speech.BurmeseVoice

/** The header and draft actions stay in place while the passage scrolls. */
@SuppressLint("ViewConstructor")
internal class TranslationPanel(context: Context, title: String, close: () -> Unit) : Tray(context, title, close) {
    private val prefs = Prefs(context)
    private var voice: BurmeseVoice? = null
    private val speaker = context.iconButton(R.drawable.ic_read_aloud, "Read translation aloud") {}
    private val copy = context.iconButton(R.drawable.ic_copy, context.getString(R.string.copy_translation)) {}
    private val restoreCopy = Runnable {
        copy.setImageResource(R.drawable.ic_copy)
        copy.contentDescription = context.getString(R.string.copy_translation)
    }
    private var progress: TextView? = null
    private var expanded = false
    private var newPassage: TextView? = null
    private var originalHeading: TextView? = null
    private var originalColumn: ScrollView? = null
    private var separator: View? = null
    private var draft: String? = null
    override val comparisonVisible get() = originalColumn?.visibility == VISIBLE

    init {
        // TextView centers its bottom drawable. Wrap the language label so
        // the translation credit stays under it even on a tablet.
        val slot = context.row()
        header.removeView(heading)
        header.addView(slot, 0, LayoutParams(0, -1, 1f))
        slot.addView(heading, -2, -1)
        speaker.visibility = GONE
        header.addView(speaker, header.indexOfChild(closeButton), LayoutParams(context.dp(48), -1))
        header.addView(copy, header.indexOfChild(closeButton), LayoutParams(context.dp(48), -1))
        copy.accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        copy.visibility = INVISIBLE
        heading.apply {
            gravity = Gravity.START or Gravity.CENTER_VERTICAL
            includeFontPadding = false
            compoundDrawablePadding = context.dp(1)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setAutoSizeTextTypeUniformWithConfiguration(13, 17, 1, TypedValue.COMPLEX_UNIT_SP)
            minimumWidth = context.dp(48)
        }
        if (context.tabletWindow) {
            originalHeading = context.label("Original", 16f, context.colors.muted, true).apply {
                visibility = GONE
                gravity = Gravity.START or Gravity.CENTER_VERTICAL
                header.addView(this, 0, LayoutParams(0, -1))
            }
            val row = context.row()
            val index = indexOfChild(scroll)
            val params = scroll.layoutParams
            removeView(scroll)
            originalColumn = ScrollView(context).apply {
                isFillViewport = true
                visibility = GONE
                row.addView(this, LayoutParams(0, -1, 1f))
            }
            separator = View(context).apply {
                setBackgroundColor(context.colors.line)
                visibility = GONE
                row.addView(this, LayoutParams(context.dp(1), -1).apply {
                    marginStart = context.dp(8)
                    marginEnd = context.dp(8)
                })
            }
            row.addView(scroll, LayoutParams(0, -1, 1f))
            addView(row, index, params)
        }
        scroll.isFillViewport = true
        body.gravity = Gravity.CENTER
        body.setPadding(context.dp(6), context.dp(8), context.dp(6), context.dp(8))
        setPadding(context.dp(12), 0, context.dp(12), context.dp(8))
    }

    override fun tapFeedback() {
        prefs.haptics.play(this)
    }

    private fun clearConfirmation() {
        copy.removeCallbacks(restoreCopy)
        restoreCopy.run()
    }

    override fun onDetachedFromWindow() {
        stopSpeech()
        clearConfirmation()
        super.onDetachedFromWindow()
    }

    fun reset() {
        stopSpeech()
        newPassage = null
        draft = null
        originalColumn?.removeAllViews()
        copy.visibility = INVISIBLE
        clearConfirmation()
        copy.setOnClickListener(null)
        heading.setOnClickListener(null)
        heading.setCompoundDrawables(null, null, null, null)
        heading.background = null
        heading.isClickable = false
        heading.contentDescription = null
        buttons.removeAllViews()
        body.removeAllViews()
        scroll.scrollTo(0, 0)
        progress = null
    }

    private fun original(source: String) {
        body.item(View(context).apply { setBackgroundColor(context.colors.line) }, 14, height = 1)
        body.item(context.label(source, 15f, context.colors.muted).apply {
            textAlignment = TEXT_ALIGNMENT_TEXT_START
        }, 10)
    }

    fun pending(message: String, source: String?) {
        progress?.let { it.text = message; return }
        body.removeAllViews()
        val spinner = ProgressBar(context, null, android.R.attr.progressBarStyleSmall)
        val label = context.label(message, 16f).apply {
            gravity = Gravity.CENTER
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        }
        progress = label
        if (source == null) {
            body.item(spinner, 0, context.dp(24), context.dp(24))
            body.item(label)
        } else {
            body.item(context.row().apply {
                gravity = Gravity.CENTER
                addView(spinner, context.dp(22), context.dp(22))
                addView(label, LayoutParams(-2, -2).apply { marginStart = context.dp(8) })
            }, 0)
            original(source)
        }
    }

    fun notice(text: String, source: String? = null) {
        progress = null
        body.removeAllViews()
        body.item(context.label(text, 16f).apply {
            gravity = Gravity.CENTER
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        }, 0)
        if (source != null) original(source)
    }

    fun stopSpeech() {
        voice?.cancel()
        voice = null
        speaker.visibility = GONE
        speaker.setOnClickListener(null)
    }

    fun offerSpeech(text: String, language: String?) {
        stopSpeech()
        val error = SpeechStatus(context).apply { visibility = GONE }
        body.addView(error, 0, LayoutParams(-1, -2))
        fun update(active: Boolean) {
            speaker.setImageResource(if (active) R.drawable.ic_speech_stop else R.drawable.ic_read_aloud)
            speaker.contentDescription = if (active) "Stop" else "Read translation aloud"
        }
        update(false)
        speaker.visibility = VISIBLE
        speaker.setOnClickListener {
            if (!live) return@setOnClickListener
            tapFeedback()
            val player = voice ?: BurmeseVoice(context) { status, active ->
                update(active)
                error.show(if (active) "" else status, language)
                if (error.visibility == VISIBLE) scroll.scrollTo(0, 0)
            }.also { voice = it }
            if (player.playing) player.stop() else player.play(text, language, translation = true)
        }
    }

    fun result(review: Translation, reader: Boolean, source: String?, attribution: Boolean, onCopy: () -> Boolean) {
        progress = null
        body.removeAllViews()
        scroll.scrollTo(0, 0)
        val passage = context.label(review.text, 17f).apply {
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
            textAlignment = if (reader || '\n' in review.text) TEXT_ALIGNMENT_TEXT_START else TEXT_ALIGNMENT_CENTER
            setLineSpacing(context.dp(5).toFloat(), 1f)
        }
        body.item(passage, 0)
        // Keep the credit adjacent to the result without splitting the two passages.
        heading.setCompoundDrawables(null, null, null, if (attribution) context.translationBadge() else null)
        if (attribution) heading.contentDescription = "${heading.contentDescription}, translated by Google"
        if (review.uncertain || review.retried) body.note(review.explanation())
        if (reader && source != null) original(source)
        draft = source?.takeIf { !reader && originalColumn != null }
        originalColumn?.removeAllViews()
        allowCopy(onCopy)
        newPassage = passage
    }

    private fun allowCopy(onCopy: () -> Boolean) {
        clearConfirmation()
        copy.visibility = VISIBLE
        copy.setOnClickListener {
            copy.removeCallbacks(restoreCopy)
            if (onCopy()) {
                tapFeedback()
                copy.setImageResource(R.drawable.ic_check)
                copy.contentDescription = context.getString(R.string.translation_copied)
                copy.postDelayed(restoreCopy, COPY_CONFIRMATION_MS)
            } else restoreCopy.run()
        }
    }

    fun replacing(language: String, onCopy: () -> Boolean) {
        buttons.removeAllViews()
        heading.setOnClickListener(null)
        heading.isClickable = false
        heading.text = language
        allowCopy(onCopy)
        progress = context.label("Replacing text…", 15f, context.colors.muted).apply {
            gravity = Gravity.CENTER
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
            setPadding(0, 0, 0, context.dp(6))
            body.addView(this, 0, LayoutParams(-1, -2))
        }
        scroll.scrollTo(0, 0)
    }

    fun replacementFailed(sent: Boolean) {
        progress?.text = if (sent) "Could not confirm the replacement. Check your text before pasting."
            else "No text was sent. Copy the translation and paste it in the app."
        scroll.scrollTo(0, 0)
    }

    // Measure the compact text in the same pass. The scroll viewport may keep the
    // same bounds when its content shrinks, so a second layout callback can be missed.
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        originalColumn?.let { column ->
            val text = draft
            val show = text != null && MeasureSpec.getSize(widthMeasureSpec) >= context.dp(Dimensions.WIDE_PANEL_WIDTH)
                && resources.configuration.fontScale < 1.5f
            if (show && column.childCount == 0) {
                column.addView(context.label(text, 17f, context.colors.muted).apply {
                    setPadding(context.dp(6), context.dp(8), context.dp(6), context.dp(8))
                    setLineSpacing(context.dp(5).toFloat(), 1f)
                    gravity = Gravity.CENTER_VERTICAL or Gravity.START
                }, -1, -2)
                column.scrollTo(0, 0)
            }
            column.visibility = if (show) VISIBLE else GONE
            separator?.visibility = column.visibility
            originalHeading?.apply {
                visibility = column.visibility
                val width = minOf(MeasureSpec.getSize(widthMeasureSpec) - context.dp(24), context.dp(920))
                layoutParams.width = width / 2 + context.dp(8)
            }
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        val passage = newPassage ?: return
        if (scroll.measuredWidth == 0 || scroll.measuredHeight == 0) return
        newPassage = null
        val overflow = body.measuredHeight > scroll.measuredHeight
        val alignStart = passage.lineCount > 2 && passage.textAlignment == TEXT_ALIGNMENT_CENTER
        if (alignStart) passage.textAlignment = TEXT_ALIGNMENT_TEXT_START
        if (overflow) passage.textSize = 15f
        if (alignStart || overflow) super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        if (expanded || body.measuredHeight - scroll.measuredHeight <= passage.lineHeight) return
        val cfg = resources.configuration
        if (prefs.heightPercent > 100 || prefs.numbers || cfg.screenWidthDp >= cfg.screenHeightDp ||
            Dimensions.tablet(cfg.screenWidthDp, cfg.screenHeightDp)) return
        val targetHeight = minOf(measuredHeight + context.dp(60), context.dp(cfg.screenHeightDp / 2))
        if (targetHeight < measuredHeight + context.dp(30)) return
        post {
            if (parent is Keys && passage.parent === body && !expanded) {
                expanded = true
                layoutParams = layoutParams.apply { height = targetHeight }
            }
        }
    }

    fun draftActions(canReplace: Boolean, replace: () -> Unit, append: () -> Unit) {
        fun action(label: String, name: String, color: Int, enabled: Boolean, tap: () -> Unit) =
            context.action(label, tap = tap).apply {
                contentDescription = name
                isEnabled = enabled
                if (!enabled) alpha = .45f
                setTextColor(color)
                background = context.ripple(context.colors.card, 28)
                setPadding(context.dp(4), context.dp(4), context.dp(4), context.dp(4))
                maxLines = 1
                setAutoSizeTextTypeUniformWithConfiguration(11, 15, 1, TypedValue.COMPLEX_UNIT_SP)
            }
        val red = if (Color.luminance(context.colors.card) > .4) 0xffba1a1a.toInt() else 0xffffb4ab.toInt()
        buttons.weighted(action("အစားထိုးပါ", "Replace", red, canReplace, replace))
        buttons.weighted(action("အောက်မှာထည့်ပါ", "Add below", context.colors.accent, true, append), gap = 12)
    }
}
