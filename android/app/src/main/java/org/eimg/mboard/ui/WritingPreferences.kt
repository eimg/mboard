package org.eimg.mboard.ui

import android.app.AlertDialog
import android.app.Dialog
import android.view.Gravity
import android.view.inputmethod.EditorInfo
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.translation.Passage

internal enum class WritingTool(val title: String, val example: String) {
    REPLY("Suggest Replies", "အမြဲ ယဉ်ယဉ်ကျေးကျေး ပြန်ရေးပါ။"),
    REFINE("Refine", "မူရင်းစာနဲ့ သိပ်မကွာအောင် ပြင်ပါ။"),
    TRANSLATE("Translate", "စကားပြောဟန်နဲ့ပဲ ဘာသာပြန်ပါ။");

    private val key = "pro.writing.$name"

    fun read(prefs: Prefs) = prefs.text(key, null)?.takeIf { valid(it) && it.isNotBlank() }

    fun save(prefs: Prefs, text: String) {
        require(valid(text))
        prefs.data.edit().putString(key, text.takeUnless { it.isBlank() }).apply()
    }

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

        fun reset(prefs: Prefs) {
            val changes = prefs.data.edit()
            entries.forEach { changes.remove(it.key) }
            changes.apply()
        }
    }
}

internal const val WRITING_PREFERENCES = "Writing Preferences"

private fun ProSetup.writingPage(title: String, body: LinearLayout): Dialog {
    body.setPadding(dp(16), 0, dp(16), dp(32))
    return proPage(title, ScrollView(this).apply {
        addView(body, FrameLayout.LayoutParams(-1, -2, Gravity.CENTER_HORIZONTAL))
    })
}

internal fun ProSetup.writingPreferences(prefs: Prefs): Dialog {
    val body = pageColumn()
    val page = writingPage(WRITING_PREFERENCES, body)
    var child: Dialog? = null
    page.setOnDismissListener {
        child?.dismiss()
        child = null
    }
    fun present(dialog: Dialog) {
        child = dialog
        dialog.setOnDismissListener { if (child === dialog) child = null }
        dialog.show()
    }
    fun refresh() {
        body.removeAllViews()
        body.item(label("ရေးဟန်သတ်မှတ်ထားရန်").apply {
            setPaddingRelative(dp(12), dp(12), dp(12), dp(6))
            setLineSpacing(dp(6).toFloat(), 1f)
        })
        body.group {
            for (tool in WritingTool.entries) {
                val status = if (tool.read(prefs) == null) "Default" else "Custom"
                item(settingRow(tool.title, status, kind = RowKind.PAGE) {
                    present(editPreference(tool, prefs, ::refresh))
                }, 0)
            }
        }
        if (WritingTool.entries.any { it.read(prefs) != null }) {
            body.group {
                item(settingRow("Reset All Preferences") {
                    present(AlertDialog.Builder(this@writingPreferences)
                        .setTitle("Reset all writing preferences?")
                        .setNegativeButton("Cancel", null)
                        .setPositiveButton("Reset All") { _, _ ->
                            WritingTool.reset(prefs)
                            refresh()
                        }.create())
                }, 0)
            }
        }
    }
    refresh()
    return page
}

private fun ProSetup.editPreference(tool: WritingTool, prefs: Prefs, refresh: () -> Unit): Dialog {
    val body = pageColumn()
    val page = writingPage(tool.title, body)
    val field = reviewField("ဥပမာ - ${tool.example}", WritingTool.MAX_CODE_POINTS * 2).apply {
        // Let the user correct over-limit text. Never save a truncated emoji or Myanmar stack.
        filters = emptyArray()
        contentDescription = tool.title + " instructions"
        imeOptions = imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        gravity = Gravity.TOP or Gravity.START
        minLines = 5
        setLineSpacing(dp(6).toFloat(), 1f)
        setText(tool.read(prefs))
    }
    val count = byokFooter("")
    val save = action("Save", true) {
        tool.save(prefs, field.text.toString())
        refresh()
        page.dismiss()
    }
    val clear = action("Clear") { field.text.clear() }
    fun update() {
        val text = field.text.toString()
        val length = WritingTool.count(text)
        save.isEnabled = length != null && length <= WritingTool.LIMIT
        count.text = when {
            length != null -> "$length / ${WritingTool.LIMIT}"
            text.codePointCount(0, text.length) > WritingTool.MAX_CODE_POINTS -> "Text too long."
            else -> "Remove invalid characters."
        }
        count.setTextColor(if (save.isEnabled) colors.muted else if (night) 0xFFFF8982.toInt() else 0xFFAE2020.toInt())
        save.alpha = if (save.isEnabled) 1f else 0.5f
        clear.visibility = if (text.isEmpty()) android.view.View.GONE else android.view.View.VISIBLE
    }
    field.doAfterTextChanged { update() }
    update()
    body.item(field)
    body.item(count)
    body.item(save)
    body.item(clear)
    return page
}
