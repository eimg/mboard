package org.eimg.mboard.ui

import android.content.Context
import android.view.Gravity
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.annotation.SuppressLint
import org.eimg.mboard.R

/** An IME-owned editor. Never ask Android to show a second IME or use the host as scratch space. */
@SuppressLint("ViewConstructor")
internal class InlineDraft(context: Context, val original: Snippet, val saved: Boolean,
    caption: String, limit: Int, private val focus: (EditText) -> Unit,
    private val toggle: () -> Unit, close: () -> Unit, apply: () -> Unit) : LinearLayout(context) {
    private fun field(prompt: String, value: String, max: Int) = context.reviewField(prompt, max).apply {
        showSoftInputOnFocus = false
        imeOptions = imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        minLines = 1
        maxLines = Int.MAX_VALUE
        setPadding(context.dp(10), 0, context.dp(10), 0)
        setLineSpacing(context.dp(4).toFloat(), 1f)
        requireWholeEdits(max)
        setText(value)
        setSelection(value.length)
        setOnClickListener { focus(this) }
        onFocusChangeListener = OnFocusChangeListener { _, gained -> if (gained) focus(this) }
    }

    val title = field("Title (optional)", original.title, 80).apply {
        isSingleLine = true
        requireWholeEdits(80)
        visibility = if (saved) VISIBLE else GONE
    }
    val body = field("Text", original.text, limit)
    var target = body
    val result get() = original.copy(title = title.text.toString(), text = body.text.toString())
    private val fields = context.column()
    private val keyboard = context.iconButton(R.drawable.ic_hide_keyboard, "Hide typing keys", tap = toggle)
    var typing = true
        private set

    init {
        orientation = VERTICAL
        setBackgroundColor(context.colors.base)
        setPadding(context.dp(6), 0, context.dp(6), context.dp(4))
        addView(context.row().apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(context.iconButton(R.drawable.ic_close, "Cancel", tap = close))
            weighted(context.label(caption, 15f, context.colors.ink, true).apply { maxLines = 1 })
            addView(keyboard)
            addView(context.iconButton(R.drawable.ic_check, if (saved) "Save" else "Apply", tap = apply))
        }, -1, context.dp(44))
        fields.addView(title, -1, context.dp(40))
        fields.addView(body, LayoutParams(-1, 0, 1f).apply { topMargin = context.dp(3) })
        addView(fields, LayoutParams(-1, 0, 1f))
    }

    fun compactFields(compact: Boolean) {
        if (!saved || compact == (fields.orientation == HORIZONTAL)) return
        fields.orientation = if (compact) HORIZONTAL else VERTICAL
        title.layoutParams = if (compact) LayoutParams(0, -1, 1f) else LayoutParams(-1, context.dp(40))
        body.layoutParams = if (compact) LayoutParams(0, -1, 1.6f).apply { marginStart = context.dp(4) }
            else LayoutParams(-1, 0, 1f).apply { topMargin = context.dp(3) }
    }

    fun showKeys(show: Boolean) {
        typing = show
        keyboard.contentDescription = if (show) "Hide typing keys" else "Show typing keys"
        keyboard.setImageResource(if (show) R.drawable.ic_hide_keyboard else R.drawable.ic_keyboard)
        target.isCursorVisible = show
    }
}
