package org.eimg.mboard.ui

import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.inputmethodservice.InputMethodService
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.widget.BaseAdapter
import android.widget.ListPopupWindow
import android.widget.ListView
import android.widget.TextView
import androidx.core.view.ancestors
import org.eimg.mboard.R
import org.eimg.mboard.engine.RegionalLanguage

internal data class TypingLanguage(val my: Boolean, val regional: RegionalLanguage? = null) {
    val title get() = regional?.title ?: if (my) "မြန်မာ" else "English"
    val label get() = regional?.label ?: if (my) "Burmese" else "English"

    val supportsPali get() = my && (regional == null || regional.usesBurmeseComposition)
    val preference get() = regional?.preference ?: if (my) "ဗမာ (မြန်မာ)" else "English"
    val preferenceKey get() = regional?.code ?: if (my) "burmeseEnabled" else "englishEnabled"

    companion object {
        val Burmese = TypingLanguage(true)
        val English = TypingLanguage(false)
        val primary = listOf(Burmese, English)
        val all = primary + RegionalLanguage.entries.map { TypingLanguage(true, it) }
    }
}

/** The globe owns the initial touch. A stationary lift leaves the list open for a tap. */
internal class LanguageMenu(private val anchor: View, private val target: TouchTarget, private val palette: Palette) {
    private val context = anchor.context
    private val manager = context.getSystemService(InputMethodManager::class.java)
    private val popup = ListPopupWindow(context)
    private class Choice(val title: String, val icon: Drawable?, val selected: Boolean = false, val pick: () -> Unit)
    private val rows = mutableListOf<Choice>()
    private var highlighted: View? = null
    private var dragged = false
    private val location = IntArray(2)

    fun show(onDismiss: () -> Unit) {
        // Build upward from the globe in cycle order, starting with the first enabled layout.
        addOtherKeyboards()
        val firstLayout = rows.size
        for (language in target.languages.asReversed()) {
            val current = language == target.currentLanguage
            val check = if (current) context.getDrawable(R.drawable.ic_check)?.mutate()?.apply {
                setTint(palette.accent)
            } else null
            rows += Choice(language.title, check, current) { target.switchLanguage(language) }
        }
        popup.anchorView = anchor
        popup.isModal = true
        popup.inputMethodMode = ListPopupWindow.INPUT_METHOD_NOT_NEEDED
        popup.width = minOf(context.dp(236), anchor.rootView.width)
        // SoftInputWindow can clamp the original gesture at the IME boundary,
        // even though a new tap can reach a popup outside that window.
        anchor.getLocationInWindow(location)
        val above = location[1]
        val below = anchor.rootView.height - above - anchor.height
        val room = (maxOf(above, below) - context.dp(4)).coerceAtLeast(1)
        // Fit whole rows at rest, including the divider, without squeezing larger text.
        val minimum = (context.dp(33) * maxOf(1f, context.resources.configuration.fontScale)).toInt()
        val visible = (room / minimum).coerceIn(1, rows.size)
        val rowHeight = minOf(room / visible, maxOf(context.dp(48), minimum))
        popup.height = rowHeight * visible
        anchor.getLocationOnScreen(location)
        popup.horizontalOffset = maxOf((anchor.width - popup.width) / 2, context.dp(8) - location[0])
        val card = context.tile(palette.card, 16)
        popup.setBackgroundDrawable(card)
        popup.setAdapter(object : BaseAdapter() {
            override fun getCount() = rows.size
            override fun getItem(position: Int) = rows[position]
            override fun getItemId(position: Int) = position.toLong()
            override fun getView(position: Int, convertView: View?, parent: ViewGroup): View {
                val choice = rows[position]
                val line = context.column().apply {
                    contentDescription = choice.title
                    isSelected = choice.selected
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
                }
                val separator = if (firstLayout > 0 && position == firstLayout) context.dp(1) else 0
                if (separator > 0) {
                    line.addView(View(context).apply { setBackgroundColor(palette.line) }, -1, separator)
                }
                val size = context.dp(22)
                line.addView(TextView(context).apply {
                    text = choice.title
                    textSize = 17f
                    setTextColor(if (choice.selected) palette.accent else palette.ink)
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                    gravity = Gravity.CENTER_VERTICAL
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.END
                    includeFontPadding = false
                    val pad = context.dp(16)
                    setPadding(if (choice.icon == null) pad + size + pad else pad, 0, pad, 0)
                    choice.icon?.setBounds(0, 0, size, size)
                    setCompoundDrawables(choice.icon, null, null, null)
                    compoundDrawablePadding = pad
                }, -1, rowHeight - separator)
                return line
            }
        })
        popup.setOnItemClickListener { _, _, position, _ -> pick(position) }
        // Emoji search nests another Keys. Dim the whole keyboard, leaving the
        // host app, floating margins and system navigation alone.
        val board = anchor.ancestors.filterIsInstance<Keys>().lastOrNull()
        val surface = board?.floating?.card ?: board
        val shade = ColorDrawable(0x40000000)
        popup.setOnDismissListener {
            stopScrolling()
            surface?.overlay?.remove(shade)
            onDismiss()
        }
        try {
            popup.show()
            popup.listView?.apply {
                divider = null
                // Clip the list once so only the outside corners are rounded.
                background = card.constantState?.newDrawable()
                clipToOutline = true
                selector = ColorDrawable(palette.soft)
                // When the window is short, open at the layouts nearest the globe.
                isStackFromBottom = true
            }
            if (surface != null && popup.isShowing) {
                shade.setBounds(0, 0, surface.width, surface.height - surface.paddingBottom)
                surface.overlay.add(shade)
            }
        } catch (_: WindowManager.BadTokenException) {
            onDismiss()
        }
    }

    private fun addOtherKeyboards() {
        val service = context as? InputMethodService ?: return
        val others = try {
            // Omit voice-only services. A keyboard can manage languages without subtypes.
            manager.enabledInputMethodList.filter { ime ->
                ime.packageName != context.packageName && (ime.subtypeCount == 0 ||
                    (0 until ime.subtypeCount).any { !ime.getSubtypeAt(it).isAuxiliary })
            }
        } catch (_: RuntimeException) {
            rows += Choice("Select keyboard", context.getDrawable(R.drawable.ic_keyboard)) {
                manager.showInputMethodPicker()
            }
            return
        }
        val pm = context.packageManager
        for (ime in others) {
            val label = runCatching { ime.loadLabel(pm).toString() }.getOrDefault(ime.packageName)
            val icon = runCatching { ime.loadIcon(pm) }.getOrNull()
            rows += Choice(label, icon) {
                try {
                    service.switchInputMethod(ime.id)
                } catch (_: RuntimeException) {
                    // A keyboard can be disabled or disappear while the menu is open.
                    manager.showInputMethodPicker()
                }
            }
        }
    }

    private fun pick(index: Int) {
        if (!popup.isShowing) return
        dismiss()
        rows[index].pick()
    }

    private var pointerX = 0
    private var pointerY = 0
    private var direction = 0

    // Larger text, extra keyboards and short windows can still require scrolling.
    // Continue while stationary at the edge, even if Android stops sending moves.
    private val scroll = object : Runnable {
        override fun run() {
            val list = popup.listView ?: return
            if (direction == 0 || !popup.isShowing) return
            list.scrollListBy(direction * context.dp(4))
            highlight(list, position(list))
            if (list.canScrollVertically(direction)) anchor.postOnAnimation(this)
            else direction = 0
        }
    }

    private fun stopScrolling() {
        anchor.removeCallbacks(scroll)
        direction = 0
    }

    private fun position(list: ListView): Int {
        if (pointerX !in 0 until list.width || list.childCount == 0) return ListView.INVALID_POSITION
        val top = list.getChildAt(0).top.coerceAtLeast(0)
        if (pointerY in (top - context.dp(16)) until top) return list.firstVisiblePosition
        return list.pointToPosition(pointerX, pointerY)
    }

    private fun locate(list: ListView, event: MotionEvent): Int {
        // During the entrance animation a row can briefly overlap the held globe.
        if (event.y >= 0 && event.y < anchor.height) return ListView.INVALID_POSITION
        list.getLocationOnScreen(location)
        pointerX = (event.rawX - location[0]).toInt()
        pointerY = (event.rawY - location[1]).toInt()
        return position(list)
    }

    private fun highlight(list: ListView, index: Int) {
        val row = list.getChildAt(index - list.firstVisiblePosition)
        if (highlighted === row) return
        highlighted?.background = null
        highlighted = row
        if (row != null) {
            dragged = true
            row.setBackgroundColor(palette.soft)
        }
    }

    fun track(event: MotionEvent) {
        val list = popup.listView ?: return
        val index = locate(list, event)
        highlight(list, index)
        val edge = context.dp(14)
        val next = when {
            index < 0 -> 0
            pointerY < edge && list.canScrollVertically(-1) -> -1
            pointerY >= list.height - edge && list.canScrollVertically(1) -> 1
            else -> 0
        }
        if (next != direction) {
            stopScrolling()
            direction = next
            if (next != 0) anchor.postDelayed(scroll, 180)
        }
    }

    fun release(event: MotionEvent) {
        stopScrolling()
        val list = popup.listView ?: return
        val index = locate(list, event)
        if (index >= 0) pick(index) else if (dragged) dismiss()
    }

    fun dismiss() = popup.dismiss()
}
