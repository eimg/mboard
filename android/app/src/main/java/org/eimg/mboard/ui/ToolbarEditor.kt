package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import org.eimg.mboard.R

internal enum class ToolbarAction(val title: String, val icon: Int) {
    SAVED("Saved Text", R.drawable.ic_saved_text),
    HIDE("Hide keyboard", R.drawable.ic_hide_keyboard),
    ALOUD("Read Aloud", R.drawable.ic_read_aloud),
    TRANSLATE("Translate Draft", R.drawable.ic_translate),
    INK("လက်ရေး", R.drawable.ic_handwriting),
    READER("Read in Burmese", R.drawable.ic_copy),
    EMOJI("Emoji", R.drawable.ic_smile),
    EDIT("Text editing", R.drawable.ic_edit),
    THEMES("Keyboard themes", R.drawable.ic_brush),
    RESIZE("Resize keyboard", R.drawable.ic_keyboard),
    LABELS("Key label size", R.drawable.ic_label_size);

    companion object {
        fun defaults(wide: Boolean) = listOf(SAVED, if (wide) INK else HIDE, ALOUD, TRANSLATE)
        private fun key(wide: Boolean) = if (wide) "wideToolbar" else "toolbar"

        fun load(prefs: Prefs, wide: Boolean): List<ToolbarAction> {
            val value = prefs.data.getString(key(wide), null) ?: return defaults(wide)
            if (value.isEmpty()) return emptyList()
            val actions = value.split(',').map { id ->
                entries.firstOrNull { it.name == id } ?: return defaults(wide)
            }
            return if (actions.size <= defaults(wide).size && actions.distinct() == actions) actions else defaults(wide)
        }

        fun save(prefs: Prefs, wide: Boolean, actions: List<ToolbarAction>) {
            prefs.data.edit().putString(key(wide), actions.joinToString(",") { it.name }).apply()
        }
    }
}

@SuppressLint("ViewConstructor")
internal class ToolbarEditor(
    context: Context, wide: Boolean, actions: List<ToolbarAction>, initial: ToolbarAction?,
    private val change: (List<ToolbarAction>) -> Unit, close: () -> Unit
) : Tray(context, "Customize Toolbar", close) {
    private val defaults = ToolbarAction.defaults(wide)
    private val slots = MutableList(defaults.size) { actions.getOrNull(it) }
    private var selected = slots.indexOf(initial).coerceAtLeast(0)
    private val strip = context.row()
    private val remove = context.iconButton(R.drawable.ic_trash, "Remove button") { if (live) assign(null) }

    init {
        addView(strip, 1, LayoutParams(-1, context.dp(48)))
        heading.maxLines = 2
        heading.setAutoSizeTextTypeUniformWithConfiguration(12, 17, 1, TypedValue.COMPLEX_UNIT_SP)
        header.addView(remove, 1, LayoutParams(context.dp(48), -1))
        val reset = context.action("Reset") {
            if (live) {
                defaults.forEachIndexed { i, action -> slots[i] = action }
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

    private fun refresh() {
        strip.removeAllViews()
        body.removeAllViews()
        remove.isEnabled = slots[selected] != null
        remove.alpha = if (remove.isEnabled) 1f else .4f
        val colors = context.colors
        fun fixed(icon: Int) {
            strip.weighted(ImageView(context).apply {
                setImageResource(icon)
                setColorFilter(colors.muted)
                importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            }, height = context.dp(28))
        }
        fixed(R.drawable.mboard_mask)
        slots.forEachIndexed { index, action ->
            val name = "Slot ${index + 1}, ${action?.title ?: "Add button"}"
            val button = context.iconButton(action?.icon ?: R.drawable.ic_add, name,
                if (index == selected) colors.onAccent else colors.ink) {
                if (live) {
                    selected = index
                    refresh()
                }
            }
            button.isSelected = index == selected
            button.background = context.ripple(if (index == selected) colors.accent else colors.soft, 16)
            strip.weighted(button, gap = 3, height = context.dp(44))
        }
        fixed(R.drawable.ic_toolbar_mic)
        body.item(context.label("Paste and Undo temporarily replace the first button.", 13f, colors.muted), 4)
        for (row in ToolbarAction.entries.chunked(3)) {
            val line = context.row()
            for (action in row) {
                val current = action == slots[selected]
                val color = if (current) colors.accent else colors.ink
                val cell = context.column().apply {
                    gravity = Gravity.CENTER
                    background = context.ripple(if (current) colors.soft else colors.card, 14)
                    minimumHeight = context.dp(62)
                    setPadding(0, context.dp(6), 0, context.dp(6))
                    contentDescription = action.title
                    isSelected = current
                    addView(ImageView(context).apply {
                        setImageResource(action.icon)
                        setColorFilter(color)
                    }, context.dp(24), context.dp(24))
                    item(context.label(action.title, 13f, color).apply { gravity = Gravity.CENTER }, 2)
                    setOnClickListener { if (live) assign(action) }
                }
                line.weighted(cell, gap = if (line.childCount == 0) 0 else 4)
            }
            repeat(3 - row.size) { line.weighted(View(context), gap = 4) }
            body.item(line, 4)
        }
    }
}
