package org.eimg.mboard.ui

import android.app.AlertDialog
import android.app.Dialog
import android.view.Gravity
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.FrameLayout
import android.widget.EditText
import android.widget.TextView
import android.widget.ScrollView
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.translation.Passage

internal enum class WritingTool(val title: String, val example: String) {
    REPLY("Suggest Replies", "အမြဲ ယဉ်ယဉ်ကျေးကျေး ပြန်ရေးပါ။"),
    REFINE("Refine", "မူရင်းစာနဲ့ သိပ်မကွာအောင် ပြင်ပါ။"),
    TRANSLATE("Translate", "စကားပြောဟန်နဲ့ပဲ ဘာသာပြန်ပါ။");

    private val key = "pro.writing.$name"

    fun read(prefs: Prefs) = prefs.text(key, null)?.takeIf { valid(it) && it.isNotBlank() }

    companion object {
        const val LIMIT = 300
        // Separate the request bound from the written units shown in the editor.
        const val MAX_CODE_POINTS = 3000
        fun count(text: String): Int? {
            if (text.length > MAX_CODE_POINTS * 2 || text.codePointCount(0, text.length) > MAX_CODE_POINTS ||
                '\u0000' in text || !Charsets.UTF_8.newEncoder().canEncode(text)) return null
            return Passage.boundaries(text, text.length).lastIndex
        }

        fun valid(text: String) = (count(text) ?: Int.MAX_VALUE) <= LIMIT

        fun save(prefs: Prefs, drafts: Map<WritingTool, String>) {
            require(drafts.values.all(::valid))
            val changes = prefs.data.edit()
            entries.forEach { tool -> changes.putString(tool.key, drafts[tool]?.takeUnless { it.isBlank() }) }
            changes.apply()
        }

        fun reset(prefs: Prefs) = save(prefs, emptyMap())
    }
}

internal const val WRITING_PREFERENCES = "Writing Preferences"

internal fun ProSetup.writingPreferences(prefs: Prefs): Dialog {
    val body = pageColumn().apply {
        setPadding(dp(16), dp(12), dp(16), dp(32))
        isFocusableInTouchMode = true
        item(label("ရေးဟန်သတ်မှတ်ထားရန်").apply {
            setPaddingRelative(dp(8), 0, dp(8), 0)
            setLineSpacing(dp(6).toFloat(), 1f)
        })
    }
    val scroll = ScrollView(this).apply {
        addView(body, FrameLayout.LayoutParams(-1, -2, Gravity.CENTER_HORIZONTAL))
    }
    val saved = WritingTool.entries.associateWith { it.read(prefs).orEmpty() }.toMutableMap()
    val fields = mutableMapOf<WritingTool, EditText>()
    val counters = mutableMapOf<WritingTool, TextView>()
    val save = action("Save") {}.apply {
        setTextColor(colors.accent)
        background = ripple(0, 16)
    }
    val page = proPage(WRITING_PREFERENCES, scroll, trailing = save)
    fun update() {
        var changed = false
        var valid = true
        for ((tool, field) in fields) {
            val text = field.text.toString()
            val length = WritingTool.count(text)
            val fits = length != null && length <= WritingTool.LIMIT
            if (!fits) valid = false
            if (text.ifBlank { "" } != saved[tool]) changed = true
            counters.getValue(tool).apply {
                visibility = if (field.hasFocus() || !fits) View.VISIBLE else View.GONE
                this.text = when {
                    length == null -> if (text.codePointCount(0, text.length) > WritingTool.MAX_CODE_POINTS)
                        "Text too long." else "Invalid text."
                    field.hasFocus() -> "$length / ${WritingTool.LIMIT}"
                    else -> "Text too long."
                }
                setTextColor(if (fits) colors.muted else if (night) 0xFFFF8982.toInt() else 0xFFAE2020.toInt())
            }
        }
        save.isEnabled = valid && changed
        save.alpha = if (save.isEnabled) 1f else 0.45f
    }
    for (tool in WritingTool.entries) {
        val counter = label("", 13f, colors.muted)
        counters[tool] = counter
        body.item(row().apply {
            setPaddingRelative(dp(8), 0, dp(8), 0)
            weighted(label(tool.title, 16f, colors.ink, true))
            addView(counter, -2, -2)
        }, 20)
        val field = reviewField("ဥပမာ - ${tool.example}", WritingTool.MAX_CODE_POINTS * 2).apply {
            // Validate whole edits without truncating a Myanmar stack.
            filters = emptyArray()
            contentDescription = tool.title + " instructions"
            imeOptions = imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            textSize = 16f
            setLineSpacing(dp(6).toFloat(), 1f)
            setText(saved[tool])
            doAfterTextChanged { update() }
            setOnFocusChangeListener { _, _ -> update() }
        }
        fields[tool] = field
        body.item(field)
    }
    save.setOnClickListener {
        WritingTool.save(prefs, fields.mapValues { it.value.text.toString() })
        page.dismiss()
    }
    if (saved.values.any { it.isNotEmpty() }) {
        var confirmation: AlertDialog? = null
        page.setOnDismissListener { confirmation?.dismiss() }
        val reset = settingRow("Reset All Preferences") { button ->
            confirmation = AlertDialog.Builder(this)
                .setTitle("Reset all writing preferences?")
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Reset All") { _, _ ->
                    WritingTool.reset(prefs)
                    saved.replaceAll { _, _ -> "" }
                    body.requestFocus()
                    fields.values.forEach { it.text.clear() }
                    update()
                    button.visibility = View.GONE
                }.show()
        }
        reset.gravity = Gravity.CENTER
        reset.setTextColor(if (night) 0xFFFF8982.toInt() else 0xFFAE2020.toInt())
        body.item(reset, 20)
    }
    update()
    return page
}
