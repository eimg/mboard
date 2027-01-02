package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.ImageView
import org.eimg.mboard.R
import org.eimg.mboard.engine.Dimensions

// A section owns its rows. Changing the viewport only remeasures the same
// controls, preserving focus, click handlers and the order seen by TalkBack.
@SuppressLint("ViewConstructor") // Programmatic only, like the parent tray.
private class PanelGrid(context: Context, private val spacing: Int, private val minCellHeight: Int,
                        private val pairedWidth: Int, private val firstSpacing: Int?) : ViewGroup(context) {
    private var columns = 1
    private val gutter = context.dp(10)
    private var gap = 0
    private var firstGap = 0

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        val threshold = context.dp(pairedWidth) - 2 * context.dp(12)
        columns = if (width >= threshold && resources.configuration.fontScale < 1.5f) 2 else 1
        gap = context.dp(if (columns == 2) 8 else spacing)
        firstGap = firstSpacing?.let { context.dp(it) } ?: gap
        val cellWidth = (width - gutter * (columns - 1)) / columns
        val exactWidth = MeasureSpec.makeMeasureSpec(cellWidth, MeasureSpec.EXACTLY)
        var height = 0
        for (start in 0 until childCount step columns) {
            val end = minOf(start + columns, childCount)
            var tallest = if (columns == 2) context.dp(minCellHeight) else 0
            for (i in start until end) {
                val cell = getChildAt(i)
                cell.measure(exactWidth, MeasureSpec.UNSPECIFIED)
                tallest = maxOf(tallest, cell.measuredHeight)
            }
            for (i in start until end) {
                val cell = getChildAt(i)
                if (cell.measuredHeight != tallest)
                    cell.measure(exactWidth, MeasureSpec.makeMeasureSpec(tallest, MeasureSpec.EXACTLY))
            }
            height += (if (start == 0) firstGap else gap) + tallest
        }
        setMeasuredDimension(width, height)
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        var y = firstGap
        for (i in 0 until childCount) {
            val cell = getChildAt(i)
            val x = (i % columns) * (cell.measuredWidth + gutter)
            cell.layout(x, y, x + cell.measuredWidth, y + cell.measuredHeight)
            if (i % columns == columns - 1) y += cell.measuredHeight + gap
        }
    }
}

/** Keep the exit and actions reachable while long previews scroll independently. */
@SuppressLint("ViewConstructor")
internal open class Tray(context: Context, title: String, private val close: () -> Unit) : LinearLayout(context) {
    protected var live = true
        private set
    open fun dispose() { live = false }
    val header = context.row()
    val body = context.column()
    val scroll = ScrollView(context).apply { addView(body) }
    val buttons = context.row()
    open fun tapFeedback() = Unit
    protected val closeButton = context.iconButton(R.drawable.ic_close, "Close panel") {
        if (live) {
            tapFeedback()
            close()
        }
    }
    val heading = context.label(title, 17f, context.colors.ink, true)
    init {
        orientation = VERTICAL
        setBackgroundColor(context.colors.base)
        setPadding(context.dp(12), 0, context.dp(12), context.dp(6))
        item(header.apply {
            if (title == "MBoard") {
                addView(ImageView(context).apply {
                    setImageResource(R.drawable.mboard_mask)
                    setColorFilter(context.colors.ink)
                    importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                }, context.dp(36), context.dp(36))
            }
            weighted(heading, gap = if (title == "MBoard") 4 else 0)
            addView(closeButton, context.dp(48), -1)
        }, 0, height = context.dp(48))
        addView(scroll, LayoutParams(-1, 0, 1f))
        item(buttons, 4)
    }

    protected open val actionWidth: Int
        get() = when (buttons.childCount) {
            1 -> 220
            2 -> 480
            else -> 640
        }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (context.tabletWindow) {
            val width = MeasureSpec.getSize(widthMeasureSpec)
            val grid = (0 until body.childCount).any { body.getChildAt(it) is PanelGrid }
            val inset = maxOf(context.dp(12), (width - context.dp(if (grid) 920 else 720)) / 2)
            setPadding(inset, paddingTop, inset, paddingBottom)
            val params = buttons.layoutParams as LayoutParams
            params.gravity = Gravity.CENTER_HORIZONTAL
            params.width = if (width >= context.dp(Dimensions.WIDE_PANEL_WIDTH))
                minOf(width - 2 * inset, context.dp(actionWidth)) else -1
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    fun gridItem(view: View, spacing: Int, minCellHeight: Int = 0, pairedWidth: Int? = null, firstSpacing: Int? = null) {
        if (!context.tabletWindow && pairedWidth == null) return body.item(view, spacing)
        val last = body.getChildAt(body.childCount - 1) as? PanelGrid
        val grid = last ?: PanelGrid(context, spacing, minCellHeight, pairedWidth ?: Dimensions.WIDE_PANEL_WIDTH, firstSpacing)
            .also { body.item(it, 0) }
        grid.addView(view)
    }

    fun message(text: String) {
        body.removeAllViews()
        body.item(context.label(text, 18f).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }, 2)
    }

    fun option(icon: Int, title: String, subtitle: String? = null, action: () -> Unit) {
        val button = context.row().apply {
            background = context.ripple(context.colors.card, 16)
            minimumHeight = context.dp(48)
            contentDescription = title
            addView(context.iconButton(icon, title, context.colors.accent) {}.apply {
                isClickable = false
                isFocusable = false
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, context.dp(44), context.dp(44))
            if (subtitle == null) weighted(context.label(title, 16f))
            else weighted(context.column().apply {
                setPadding(0, context.dp(6), context.dp(12), context.dp(6))
                item(context.label(title, 16f), 0)
                item(context.label(subtitle, 13f, context.colors.muted), 0)
            })
            setOnClickListener { if (live) action() }
        }
        gridItem(button, 3)
    }

    fun paletteOption(id: Int, selected: Boolean, choose: () -> Unit) {
        val palette = BoardStyle.palette(id, context)
        gridItem(context.row().apply {
            background = context.ripple(if (selected) context.colors.soft else 0)
            minimumHeight = context.dp(48)
            setPadding(context.dp(12), 0, context.dp(12), 0)
            isSelected = selected
            contentDescription = BoardStyle.names[id]
            addView(View(context).apply {
                background = context.tile(palette.base, 16).apply { setStroke(context.dp(5), palette.accent) }
            }, context.dp(28), context.dp(28))
            weighted(context.label(BoardStyle.names[id], 16f, context.colors.ink, selected), gap = 12)
            if (selected) addView(context.label("✓", 18f, context.colors.accent))
            setOnClickListener { if (live) choose() }
        }, 0)
    }

    fun toggle(title: String, checked: Boolean, update: (Boolean) -> Unit) =
        context.settingSwitch(title, checked) { if (live) update(it) }.also {
            it.minimumHeight = context.dp(48)
            gridItem(it, 0)
        }

    fun button(value: String, primary: Boolean = false, tap: () -> Unit) {
        buttons.weighted(context.action(value, primary) {
            if (live) {
                tapFeedback()
                tap()
            }
        }, gap = if (buttons.childCount == 0) 0 else 8)
    }
}
