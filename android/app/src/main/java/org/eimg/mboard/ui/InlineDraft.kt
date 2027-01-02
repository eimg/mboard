package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.InsetDrawable
import android.text.InputFilter
import android.text.Layout
import android.view.Gravity
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import androidx.core.graphics.ColorUtils
import org.eimg.mboard.R
import org.eimg.mboard.engine.isWellFormedUtf16
import org.eimg.mboard.speech.ReadingLimit
import org.eimg.mboard.translation.Passage

internal fun Palette.draftSurface() = if (Color.luminance(base) < .4f)
    ColorUtils.blendARGB(card, ink, .09f) else card

/** An IME-owned editor. Never ask Android to show a second IME or use the host as scratch space. */
@SuppressLint("ViewConstructor")
internal class InlineDraft(context: Context, private val original: Snippet,
    private val caption: String, private val preview: ReadingLimit?, private val focus: (EditText) -> Unit,
    close: () -> Unit, apply: () -> Unit) : LinearLayout(context) {
    val saved = preview == null
    private val palette = context.colors
    private val surface = palette.draftSurface()
    private val heading = context.label(caption, 17f, palette.ink, true).apply {
        maxLines = 2
        setLineSpacing(0f, 1f)
    }
    private var rejected: String? = null

    fun warn(message: String) {
        rejected = message
        heading.accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        heading.textSize = 13f
        heading.text = message
        heading.setTextColor(if (Color.luminance(palette.base) < .4f) 0xffffb4ab.toInt() else 0xffa82020.toInt())
    }

    private fun display(counter: String?) {
        if (heading.text == (counter ?: caption)) return
        heading.accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_NONE
        heading.textSize = if (counter == null) 17f else 15f
        heading.setTextColor(if (counter == null) palette.ink else palette.accent)
        heading.text = counter ?: caption
    }

    // Validate the replacement with both neighbors. A mark may join a full
    // Burmese stack, and pasting over selected text can free up capacity.
    private fun check(value: String, max: Int, limit: ReadingLimit?): Boolean {
        if (limit == null) {
            if ('\u0000' in value || !value.isWellFormedUtf16()) return reject("Unsupported text")
            display(if (value.length * 10 >= max * 9) "%,d / %,d".format(value.length, max) else null)
        } else {
            val size = try { Passage.measureEdit(value, limit.units, limit.bytes) }
            catch (e: Passage.Problem) {
                return reject(when {
                    !e.oversized -> "Unsupported text"
                    value.toByteArray().size > limit.bytes -> "Shorten text · ${limit.bytes / 1024} KiB limit"
                    else -> "Shorten text · %,d unit limit".format(limit.units)
                })
            }
            display(when {
                size.bytes * 10 >= limit.bytes * 9 && size.bytes * limit.units > size.units * limit.bytes ->
                    "${size.bytes / 1024} / ${limit.bytes / 1024} KiB"
                size.units * 10 >= limit.units * 9 -> "%,d / %,d".format(size.units, limit.units)
                else -> null
            })
        }
        return true
    }

    private fun reject(message: String): Boolean {
        warn(message)
        return false
    }

    private fun field(prompt: String, value: String, max: Int, limit: ReadingLimit? = null, single: Boolean = false) =
        context.reviewField(prompt, max, allowPaste = { check(it, max, limit) },
            pasteError = { warn("Paste one shorter text item") }).apply {
            showSoftInputOnFocus = false
            imeOptions = imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            textSize = 16f
            minLines = 1
            maxLines = Int.MAX_VALUE
            if (single) {
                isSingleLine = true
                gravity = Gravity.CENTER_VERTICAL or Gravity.START
            }
            breakStrategy = Layout.BREAK_STRATEGY_SIMPLE
            hyphenationFrequency = Layout.HYPHENATION_FREQUENCY_NONE
            setHintTextColor(palette.placeholder(surface))
            val vertical = context.dp(if (saved) 6 else 12)
            setPadding(context.dp(14), vertical, context.dp(14), vertical)
            setLineSpacing(textSize * .32f, 1f)
            // Never use LengthFilter here. It accepts a prefix of an oversized edit.
            filters = arrayOf(InputFilter { source, start, end, dest, from, to ->
                val length = dest.length - (to - from) + (end - start)
                val accepted = if (length > max) reject(if (limit == null) "%,d unit limit · Shorten text".format(max)
                    else "Shorten text · ${limit.bytes / 1024} KiB limit")
                else check(buildString(length) {
                    append(dest, 0, from)
                    append(source, start, end)
                    append(dest, to, dest.length)
                }, max, limit)
                if (accepted) null else dest.subSequence(from, to)
            })
            setText(value)
            setSelection(length())
            setOnClickListener { focus(this) }
            onFocusChangeListener = OnFocusChangeListener { _, gained -> if (gained) focus(this) }
        }

    val title = field("Title (optional)", original.title, 80, single = true).apply {
        visibility = if (saved) VISIBLE else GONE
    }
    val body = field(if (saved) "Text" else "Write a preview", original.text, preview?.bytes ?: 4096, preview)
    var target = body
    val result get() = original.copy(title = title.text.toString(), text = body.text.toString())
    private val fields = context.column()
    private val titleHeight = maxOf(context.dp(48), title.lineHeight + title.paddingTop + title.paddingBottom)

    fun minimumHeight(compact: Boolean): Int {
        val bodyHeight = maxOf(context.dp(if (compact) 52 else 88), body.lineHeight + body.paddingTop + body.paddingBottom)
        return context.dp(64) + bodyHeight + if (saved && !compact) titleHeight + context.dp(8) else 0
    }

    var typing = true
        private set

    init {
        orientation = VERTICAL
        setBackgroundColor(palette.base)
        setPadding(context.dp(8), context.dp(2), context.dp(8), context.dp(6))
        addView(context.row().apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(context.iconButton(R.drawable.ic_close, "Cancel", palette.ink, close), context.dp(48), -1)
            weighted(heading, gap = 4)
            val label = if (saved) "Save" else "Apply"
            addView(context.action(label, primary = true, tap = apply).apply {
                contentDescription = label
                background = InsetDrawable(context.ripple(palette.accent, 24), 0, context.dp(6), 0, context.dp(6))
                setPadding(context.dp(18), 0, context.dp(18), 0)
            }, -2, context.dp(48))
        }, -1, context.dp(52))
        fields.addView(title, -1, titleHeight)
        fields.addView(body, bodyParams())
        addView(fields, LayoutParams(-1, 0, 1f).apply { topMargin = context.dp(4) })
    }

    private fun bodyParams() = LayoutParams(-1, 0, 1f).apply { if (saved) topMargin = context.dp(8) }

    fun compactFields(compact: Boolean) {
        if (!saved || compact == (fields.orientation == HORIZONTAL)) return
        fields.orientation = if (compact) HORIZONTAL else VERTICAL
        title.layoutParams = if (compact) LayoutParams(0, -1, 1f) else LayoutParams(-1, titleHeight)
        body.layoutParams = if (compact) LayoutParams(0, -1, 1.6f).apply { marginStart = context.dp(8) }
            else bodyParams()
    }

    fun showKeys(show: Boolean) {
        typing = show
        for (field in listOf(title, body)) {
            val active = show && target === field
            field.isCursorVisible = active
            field.background = context.tile(surface, 14).apply {
                if (active) setStroke(context.dp(2), palette.accent)
            }
        }
        if (target === title) check(title.text.toString(), 80, null)
        else check(body.text.toString(), preview?.bytes ?: 4096, preview)
    }

    // A key may insert an automatic space before composing the actual letter.
    // Roll the whole key back, including any selection change made by Android.
    inline fun editKey(edit: () -> Unit): Boolean {
        val field = target
        val start = field.selectionStart
        val end = field.selectionEnd
        val before = field.text.toString()
        rejected = null
        edit()
        val message = rejected ?: return true
        if (!field.text.contentEquals(before)) field.text.replace(0, field.length(), before)
        if (start >= 0 && end >= 0) field.setSelection(start, end)
        warn(message)
        return false
    }
}
