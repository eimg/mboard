package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.TextView
import org.eimg.mboard.R

internal enum class ToolbarAction(val title: String, val icon: Int) {
    SAVED("Saved Text", R.drawable.ic_saved_text),
    HIDE("Hide keyboard", R.drawable.ic_hide_keyboard),
    // TRANSLATE is the persisted name of Language Tools on existing keyboards.
    TRANSLATE("Language Tools", R.drawable.ic_language),
    REFINE("Refine", R.drawable.ic_wand),
    TRANSLATE_NOW("Translate", R.drawable.ic_translate),
    READ_ALOUD("Read Aloud", R.drawable.ic_read_aloud),
    INSTRUCTION("Voice Instruction", R.drawable.ic_speaking),
    INK("လက်ရေး", R.drawable.ic_handwriting),
    EMOJI("Emoji", R.drawable.ic_smile),
    EDIT("Text editing", R.drawable.ic_edit),
    THEMES("Keyboard themes", R.drawable.ic_brush),
    RESIZE("Resize keyboard", R.drawable.ic_keyboard),
    LABELS("Key label size", R.drawable.ic_label_size);

    val requiresPro get() = this == REFINE || this == INSTRUCTION

    companion object {
        // One workspace replaced three shortcuts. Keep the position of the first one saved.
        private val merged = setOf("ALOUD", "READER")
        fun capacity(wide: Boolean) = if (wide) 5 else 4
        fun defaults(wide: Boolean) = if (wide) listOf(SAVED, INK, HIDE, REFINE, TRANSLATE) else listOf(SAVED, HIDE, REFINE, TRANSLATE)
        private fun key(wide: Boolean) = if (wide) "wideToolbar" else "toolbar"

        fun load(prefs: Prefs, wide: Boolean): List<ToolbarAction> {
            val value = try {
                prefs.data.getString(key(wide), null)
            } catch (_: ClassCastException) {
                null
            } ?: return defaults(wide)
            if (value.isEmpty()) return emptyList()
            val name = key(wide)
            val oldDefault = defaults(wide).filterNot { it == REFINE }.joinToString(",") { it.name }
            // The 0.8.0 tablet row had a pen instead of Hide and only four slots.
            val released = if (wide) "SAVED,INK,ALOUD,TRANSLATE" else "SAVED,HIDE,ALOUD,TRANSLATE"
            if ((value == released || value == oldDefault) && !prefs.data.contains("$name.custom")) {
                prefs.data.edit().remove(name).apply()
                return defaults(wide)
            }
            val saved = value.split(',')
            if (saved.size > capacity(wide) || saved.distinct() != saved) return defaults(wide)
            return saved.map { id ->
                if (id in merged) TRANSLATE else entries.firstOrNull { it.name == id } ?: return defaults(wide)
            }.distinct()
        }

        fun save(prefs: Prefs, wide: Boolean, actions: List<ToolbarAction>) {
            val name = key(wide)
            prefs.data.edit().putBoolean("$name.custom", true).putString(name, actions.joinToString(",") { it.name }).apply()
        }
    }
}

@SuppressLint("ViewConstructor")
internal class ToolbarEditor(
    context: Context, wide: Boolean, actions: List<ToolbarAction>, initial: ToolbarAction?,
    private val change: (List<ToolbarAction>) -> Unit, close: () -> Unit
) : Tray(context, "Customize Toolbar", close) {
    private val defaults = ToolbarAction.defaults(wide)
    private val slots = MutableList(ToolbarAction.capacity(wide)) { actions.getOrNull(it) }
    private var selected = slots.indexOf(initial).coerceAtLeast(0)
    private class Choice(val cell: View, val icon: ImageView, val label: TextView)
    private val positions = mutableListOf<ImageButton>()
    private val choices = mutableMapOf<ToolbarAction, Choice>()
    private val remove = context.iconButton(R.drawable.ic_trash, "Remove button") { if (live) assign(null) }

    init {
        val strip = context.row()
        addView(strip, 1, LayoutParams(-1, context.dp(48)))
        heading.maxLines = 2
        heading.setAutoSizeTextTypeUniformWithConfiguration(12, 17, 1, TypedValue.COMPLEX_UNIT_SP)
        header.addView(remove, 1, LayoutParams(context.dp(48), -1))
        val reset = context.action("Reset") {
            if (live) {
                slots.indices.forEach { slots[it] = defaults.getOrNull(it) }
                selected = 0
                save()
            }
        }.apply {
            contentDescription = "Reset to Default"
            background = context.ripple(0)
            setPadding(0, 0, 0, 0)
            setAutoSizeTextTypeUniformWithConfiguration(12, 15, 1, TypedValue.COMPLEX_UNIT_SP)
        }
        header.addView(reset, 1, LayoutParams(context.dp(56), -1))
        val colors = context.colors
        fun fixed(icon: Int) {
            strip.weighted(ImageView(context).apply {
                setImageResource(icon)
                setColorFilter(colors.muted)
                importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            }, height = context.dp(28))
        }
        fixed(R.drawable.mboard_mask)
        for (index in slots.indices) {
            val button = context.iconButton(R.drawable.ic_add, "") {
                if (live && selected != index) {
                    selected = index
                    refresh()
                }
            }
            positions += button
            strip.weighted(button, gap = 3, height = context.dp(44))
        }
        fixed(R.drawable.ic_toolbar_mic)
        body.item(context.label("Tap the left chevron to show your toolbar.", 13f, colors.muted), 4)
        for (row in ToolbarAction.entries.chunked(3)) {
            val line = context.row()
            for (action in row) {
                val icon = ImageView(context).apply { setImageResource(action.icon) }
                val title = if (action.requiresPro) "${action.title} · Pro" else action.title
                val label = context.label(title, 13f, colors.ink).apply {
                    gravity = Gravity.CENTER
                    importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                }
                val cell = context.column().apply {
                    gravity = Gravity.CENTER
                    minimumHeight = context.dp(62)
                    setPadding(0, context.dp(6), 0, context.dp(6))
                    contentDescription = title
                    isFocusable = true
                    addView(icon, context.dp(24), context.dp(24))
                    item(label, 2)
                    setOnClickListener { if (live) assign(action) }
                }
                choices[action] = Choice(cell, icon, label)
                line.weighted(cell, gap = if (line.childCount == 0) 0 else 4)
            }
            repeat(3 - row.size) { line.weighted(View(context), gap = 4) }
            body.item(line, 4)
        }
        refresh()
    }

    private fun assign(action: ToolbarAction?) {
        val old = slots[selected]
        if (action == old) return
        val other = if (action == null) -1 else slots.indexOf(action)
        if (other >= 0) slots[other] = old
        slots[selected] = action
        save()
    }

    private fun save() {
        change(slots.filterNotNull())
        refresh()
    }

    // Keep the same accessibility nodes and scroll position as the user edits.
    private fun refresh() {
        remove.isEnabled = slots[selected] != null
        remove.alpha = if (remove.isEnabled) 1f else .4f
        val colors = context.colors
        positions.forEachIndexed { index, button ->
            val action = slots[index]
            button.contentDescription = "Slot ${index + 1}, ${action?.title ?: "Add button"}"
            button.setImageResource(action?.icon ?: R.drawable.ic_add)
            button.isSelected = index == selected
            button.setColorFilter(if (button.isSelected) colors.onAccent else colors.ink)
            button.background = context.ripple(if (button.isSelected) colors.accent else colors.soft, 16)
        }
        for ((action, choice) in choices) {
            val current = action == slots[selected]
            if (choice.cell.background != null && choice.cell.isSelected == current) continue
            val color = if (current) colors.accent else colors.ink
            choice.cell.isSelected = current
            choice.cell.background = context.ripple(if (current) colors.soft else colors.card, 14)
            choice.icon.setColorFilter(color)
            choice.label.setTextColor(color)
        }
    }
}
