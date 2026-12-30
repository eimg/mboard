package org.eimg.mboard.ui

import android.content.Context
import android.text.TextPaint
import android.util.TypedValue
import android.widget.Button
import android.widget.LinearLayout
import kotlin.math.ceil

/** Three buttons arrive in display order (second, best, third, emoji or literal). */
internal class SuggestionRow @JvmOverloads constructor(context: Context, private val keepLast: Boolean = false) : LinearLayout(context) {
    private val gap = context.dp(6)
    private val start = context.dp(2)
    private var fittedWidth = -1

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = MeasureSpec.getSize(widthMeasureSpec)
        if (width > 0 && width != fittedWidth && childCount > 0) {
            fittedWidth = width
            fit(width)
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun fit(width: Int) {
        val buttons = List(childCount) { getChildAt(it) as Button }
        val visible = buttons.toMutableList()
        val paint = TextPaint(buttons.first().paint)
        var size = 17
        while (true) {
            paint.textSize = context.dp(size).toFloat()
            val minimum = minOf(width / visible.size, maxOf(context.dp(44), width * 7 / (10 * visible.size)))
            val needs = visible.mapIndexed { i, button ->
                val left = if (i == 0) start else gap
                val right = if (i == visible.lastIndex) 0 else gap
                button.setPadding(left, 0, right, 0)
                maxOf(minimum, ceil(paint.measureText(button.text.toString())).toInt() + left + right + 1)
            }
            if (needs.sum() <= width || (size == 14 && visible.size < 3)) {
                // Start with equal shares. Only borrow unused width from shorter neighbors.
                var remaining = width
                for ((n, i) in needs.indices.sortedByDescending { needs[it] }.withIndex()) {
                    val count = visible.size - n
                    val share = remaining / count
                    val limit = if (count == 2) remaining - minOf(share, needs.min()) else remaining
                    val slot = needs[i].coerceIn(share, limit)
                    visible[i].layoutParams.width = slot
                    visible[i].setTextSize(TypedValue.COMPLEX_UNIT_PX, paint.textSize)
                    remaining -= slot
                }
                for (button in buttons) button.visibility = if (button in visible) VISIBLE else GONE
                return
            }
            if (size > 14) size-- else {
                visible.removeAt(if (keepLast) 0 else 2)
                size = 17
            }
        }
    }
}
