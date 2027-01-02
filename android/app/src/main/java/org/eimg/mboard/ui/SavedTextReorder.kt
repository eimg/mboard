package org.eimg.mboard.ui

import android.content.Context
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.ScrollView
import org.eimg.mboard.R
import kotlin.math.abs

internal fun Context.reorderHandle(scroll: ScrollView, entries: LinearLayout, index: Int,
    group: IntRange, caption: String, move: (Int) -> Unit): View {
    val handle = iconButton(R.drawable.ic_drag_handle, "Reorder $caption", colors.muted) {}
    handle.setOnClickListener {
        val menu = PopupMenu(this, handle)
        if (index > group.first) menu.menu.add("Move up").setOnMenuItemClickListener { move(index - 1); true }
        if (index < group.last) menu.menu.add("Move down").setOnMenuItemClickListener { move(index + 1); true }
        menu.show()
    }
    handle.setOnTouchListener(SavedTextDrag(scroll, entries, index, group, move))
    return handle
}

// Preview a reorder with translations so the handle keeps its touch stream.
// Commit once on release. A cancelled gesture or library refresh never writes.
private class SavedTextDrag(private val scroll: ScrollView, private val entries: LinearLayout,
    private val from: Int, private val group: IntRange, private val move: (Int) -> Unit)
    : View.OnTouchListener, Runnable {
    private val slop = ViewConfiguration.get(scroll.context).scaledTouchSlop
    private val location = IntArray(2)
    private var startY = 0f
    private var fingerY = 0f
    private var startScroll = 0
    private var dragging = false
    private var target = from
    private var row: View? = null

    override fun onTouch(handle: View, event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                row = entries.getChildAt(from)
                startY = event.rawY
                startScroll = scroll.scrollY
                handle.parent.requestDisallowInterceptTouchEvent(true)
            }
            MotionEvent.ACTION_MOVE -> {
                fingerY = event.rawY
                if (!dragging && abs(fingerY - startY) > slop) {
                    dragging = true
                    row?.translationZ = scroll.context.dp(6).toFloat()
                    run()
                }
            }
            MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_UP -> {
                scroll.removeCallbacks(this)
                val current = row != null && row === entries.getChildAt(from)
                val drop = current && event.actionMasked == MotionEvent.ACTION_UP
                if (dragging && current) {
                    preview(event.rawY)
                    for (i in group) entries.getChildAt(i).translationY = 0f
                    row?.translationZ = 0f
                }
                row = null
                if (drop && !dragging) handle.performClick()
                if (drop && dragging && from != target) move(target)
                dragging = false
            }
        }
        return true
    }

    override fun run() {
        if (!dragging || row?.parent !== entries || !entries.isAttachedToWindow) return
        scroll.getLocationOnScreen(location)
        val y = fingerY - location[1]
        val edge = scroll.context.dp(52)
        val speed = when {
            y < edge && target > group.first -> y - edge
            y > scroll.height - edge && target < group.last -> y - scroll.height + edge
            else -> 0f
        }
        scroll.scrollBy(0, (speed.coerceIn(-edge.toFloat(), edge.toFloat()) / 5).toInt())
        preview(fingerY)
        scroll.postOnAnimation(this)
    }

    private fun preview(y: Float) {
        val card = row ?: return
        val delta = (y - startY + scroll.scrollY - startScroll).coerceIn(
            (entries.getChildAt(group.first).top - card.top).toFloat(),
            (entries.getChildAt(group.last).bottom - card.bottom).toFloat())
        card.translationY = delta
        val space = (card.height + (card.layoutParams as LinearLayout.LayoutParams).topMargin).toFloat()
        target = from
        for (i in group) {
            if (i == from) continue
            val other = entries.getChildAt(i)
            val middle = (other.top + other.bottom) / 2f
            other.translationY = when {
                i < from && card.top + delta < middle -> { target = minOf(i, target); space }
                i > from && card.bottom + delta > middle -> { target = i; -space }
                else -> 0f
            }
        }
    }
}
