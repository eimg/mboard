package org.eimg.mboard.ui

import android.graphics.drawable.ColorDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.BaseAdapter
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ListPopupWindow
import android.widget.ListView
import android.widget.TextView
import androidx.core.view.ancestors
import java.lang.ref.WeakReference
import org.eimg.mboard.R

/** Keyboard-themed card menu for Language Tools. Submenus open in place with Back. */
internal class ToolMenu(private val anchor: View, private val palette: Palette) {
    class Item(
        val title: String,
        val selected: Boolean = false,
        val enabled: Boolean = true,
        val children: List<Item> = emptyList(),
        val icon: Int? = null,
        val tint: Int? = null,
        val divider: Boolean = false,
        val run: (() -> Unit)? = null,
    )

    private val context = anchor.context
    private val popup = ListPopupWindow(context)
    private val pages = ArrayDeque<Pair<String?, List<Item>>>()
    private var rows = emptyList<Item>()
    private var alive: () -> Boolean = { true }
    private var selected = false
    private var choose: (Item) -> Unit = {}
    private val location = IntArray(2)
    private val shade = ColorDrawable(0x40000000)
    private val board = anchor.ancestors.filterIsInstance<Keys>().lastOrNull()
    private val surface = board?.floating?.card ?: board

    val showing get() = popup.isShowing
    val list: ListView? get() = popup.listView

    fun show(items: List<Item>, live: () -> Boolean = { true }, cancel: () -> Unit = {}, pick: (Item) -> Unit) {
        alive = live
        selected = false
        choose = pick
        pages.clear()
        pages.addLast(null to items)
        popup.anchorView = anchor
        popup.isModal = true
        popup.inputMethodMode = ListPopupWindow.INPUT_METHOD_NOT_NEEDED
        popup.setBackgroundDrawable(card())
        popup.setOnItemClickListener { _, _, position, _ -> tap(position) }
        popup.setOnDismissListener {
            surface?.overlay?.remove(shade)
            if (latest === this) lastShown.clear()
            if (!selected && alive()) cancel()
        }
        render()
        try {
            popup.show()
            lastShown = WeakReference(this)
            decorate()
            if (surface != null && popup.isShowing) {
                shade.setBounds(0, 0, surface.width, surface.height - surface.paddingBottom)
                surface.overlay.add(shade)
            }
        } catch (_: WindowManager.BadTokenException) {
            dismiss()
        }
    }

    fun dismiss() = popup.dismiss()

    /** Used by unit tests to open a row or submenu by its visible title. */
    fun choose(title: String): Boolean {
        val index = rows.indexOfFirst { it.title == title }
        if (index < 0) return false
        tap(index)
        return true
    }

    private fun tap(position: Int) {
        val item = rows.getOrNull(position) ?: return
        if (!item.enabled) return
        when {
            item.title == BACK && pages.size > 1 -> {
                pages.removeLast()
                render()
                if (popup.isShowing) popup.show()
                decorate()
            }
            item.children.isNotEmpty() -> {
                pages.addLast(item.title to item.children)
                render()
                if (popup.isShowing) popup.show()
                decorate()
            }
            else -> {
                selected = true
                dismiss()
                if (alive()) choose(item)
            }
        }
    }

    private fun render() {
        val (title, items) = pages.last()
        rows = if (title == null) items else listOf(Item(BACK)) + items
        popup.width = width()
        popup.height = height()
        popup.setAdapter(object : BaseAdapter() {
            override fun getCount() = rows.size
            override fun getItem(position: Int) = rows[position]
            override fun getItemId(position: Int) = position.toLong()
            override fun getView(position: Int, convertView: View?, parent: ViewGroup) = row(rows[position])
            override fun areAllItemsEnabled() = rows.all { it.enabled }
            override fun isEnabled(position: Int) = rows[position].enabled
        })
        anchor.getLocationOnScreen(location)
        popup.horizontalOffset = maxOf((anchor.width - popup.width) / 2, context.dp(8) - location[0])
    }

    private fun decorate() {
        popup.listView?.apply {
            divider = null
            background = card()
            clipToOutline = true
            selector = ColorDrawable(palette.soft)
        }
    }

    private fun row(item: Item): View {
        val line = context.row().apply {
            contentDescription = item.title
            isEnabled = item.enabled
            isSelected = item.selected
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
            minimumHeight = rowHeight()
            setPadding(context.dp(16), 0, context.dp(12), 0)
            alpha = if (item.enabled) 1f else .38f
        }
        val mark = context.dp(22)
        line.addView(ImageView(context).apply {
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            if (item.icon != null) {
                setImageResource(item.icon)
                setColorFilter(item.tint ?: palette.ink)
            } else if (item.title == BACK) {
                setImageResource(R.drawable.ic_back)
                setColorFilter(palette.ink)
            } else if (item.selected) {
                setImageResource(R.drawable.ic_check)
                setColorFilter(palette.accent)
            }
        }, mark, mark)
        line.addView(TextView(context).apply {
            text = item.title
            textSize = 17f
            setTextColor(item.tint ?: if (item.selected) palette.accent else palette.ink)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            gravity = Gravity.CENTER_VERTICAL
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
            setPadding(context.dp(16), 0, context.dp(8), 0)
        }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
        if (item.children.isNotEmpty()) {
            line.addView(ImageView(context).apply {
                setImageResource(R.drawable.ic_chevron)
                setColorFilter(palette.muted)
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, mark, mark)
        }
        if (!item.divider) return line
        return context.column().apply {
            addView(View(context).apply { setBackgroundColor(palette.soft) }, -1, context.dp(1))
            line.minimumHeight = rowHeight() - context.dp(1)
            addView(line, -1, line.minimumHeight)
        }
    }

    private fun card() = context.tile(palette.card, 16)

    private fun rowHeight() =
        maxOf(context.dp(48), (context.dp(33) * maxOf(1f, context.resources.configuration.fontScale)).toInt())

    private fun height(): Int {
        anchor.getLocationInWindow(location)
        val above = location[1]
        val below = anchor.rootView.height - above - anchor.height
        val room = (maxOf(above, below) - context.dp(4)).coerceAtLeast(1)
        val visible = (room / rowHeight()).coerceIn(1, rows.size)
        return rowHeight() * visible
    }

    private fun width(): Int {
        val paint = TextView(context).paint.apply {
            textSize = 17f * context.resources.configuration.fontScale * context.resources.displayMetrics.density
        }
        val longest = rows.maxOf { paint.measureText(it.title) }.toInt()
        val needed = longest + context.dp(16 + 22 + 16 + 8 + 22 + 12)
        val limit = (anchor.rootView.width - context.dp(16)).coerceAtLeast(context.dp(236))
        return needed.coerceIn(context.dp(236), limit)
    }

    companion object {
        const val BACK = "Back"
        private var lastShown = WeakReference<ToolMenu>(null)
        val latest: ToolMenu? get() = lastShown.get()
    }
}
