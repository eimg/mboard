package org.eimg.mboard.ui

import android.content.Context
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.viewpager.widget.PagerAdapter
import androidx.viewpager.widget.ViewPager
import org.eimg.mboard.R

/** The draft stays mounted, with its scroll position intact, behind this temporary page. */
internal class RefinePicker(context: Context) : LinearLayout(context) {
    var choose: (String?) -> Unit = {}
    val hidden = mutableListOf<View>()
    val tools = context.iconButton(R.drawable.ic_draft_history, "Draft tools") {}
    private val pager = ViewPager(context)
    private val title = context.column()
    private val dots = List(2) { View(context) }

    init {
        orientation = VERTICAL
        val header = context.row()
        header.addView(context.iconButton(R.drawable.ic_back, "Back to Language Tools") { choose(null) }, context.dp(48), -1)
        title.gravity = Gravity.CENTER
        title.addView(context.label("Refine", 17f, context.colors.ink, true).apply {
            includeFontPadding = false
            maxLines = 1
            setAutoSizeTextTypeUniformWithConfiguration(13, 17, 1, TypedValue.COMPLEX_UNIT_SP)
        }, -2, context.dp(22))
        val indicators = context.row()
        for (dot in dots) indicators.addView(dot, LayoutParams(context.dp(7), context.dp(7)).apply {
            setMargins(context.dp(4), 0, context.dp(4), 0)
        })
        title.addView(indicators, LayoutParams(-2, -2).apply { topMargin = context.dp(4) })
        title.setOnClickListener { pager.currentItem = 1 - pager.currentItem }
        header.weighted(title, height = -1)
        header.addView(tools, context.dp(48), -1)
        addView(header, -1, context.dp(52))

        val pages = listOf(
            page(listOf(
                "Proofread" to R.drawable.ic_proofread, "Natural" to R.drawable.ic_leaf, "Polite" to R.drawable.ic_flower,
                "Professional" to R.drawable.ic_briefcase, "Casual" to R.drawable.ic_chat, "Friendly" to R.drawable.ic_smile,
                "Shorter" to R.drawable.ic_shorter, "Confident" to R.drawable.ic_shield, "Funny" to R.drawable.ic_laugh
            )),
            page(listOf(
                "Simpler" to R.drawable.ic_simple, "Longer" to R.drawable.ic_longer, "Formal" to R.drawable.ic_document,
                "Playful" to R.drawable.ic_sparkles, "Dramatic" to R.drawable.ic_bolt, "Romantic" to R.drawable.ic_heart,
                "Poetic" to R.drawable.ic_edit, "Sarcastic" to R.drawable.ic_quote, "Add Emojis" to R.drawable.ic_emoji_plus
            ))
        )
        pager.adapter = object : PagerAdapter() {
            override fun getCount() = pages.size
            override fun isViewFromObject(view: View, item: Any) = view === item
            override fun instantiateItem(container: ViewGroup, position: Int) = pages[position].also { container.addView(it) }
            override fun destroyItem(container: ViewGroup, position: Int, item: Any) = container.removeView(item as View)
        }
        pager.addOnPageChangeListener(object : ViewPager.SimpleOnPageChangeListener() {
            override fun onPageSelected(position: Int) = showPage(position)
        })
        showPage(0)
        addView(pager, LayoutParams(-1, 0, 1f))
    }

    private fun showPage(position: Int) {
        title.contentDescription = "Refine, page ${position + 1} of 2"
        dots.forEachIndexed { index, dot ->
            dot.background = context.tile(context.colors.ink)
            dot.alpha = if (index == position) 1f else 0.25f
        }
    }

    private fun page(styles: List<Pair<String, Int>>): ScrollView {
        val grid = context.column()
        for (row in styles.chunked(3)) {
            val line = context.row()
            for ((name, icon) in row) {
                val button = context.action(name) { choose(name) }.apply {
                    contentDescription = name
                    setPadding(context.dp(2), context.dp(4), context.dp(2), context.dp(4))
                    background = context.ripple(context.colors.card, 12)
                    setTextColor(context.colors.ink)
                    maxLines = 1
                    setAutoSizeTextTypeUniformWithConfiguration(10, 15, 1, TypedValue.COMPLEX_UNIT_SP)
                    val glyph = context.getDrawable(icon)!!.mutate()
                    glyph.setTint(context.colors.accent)
                    glyph.setBounds(0, 0, context.dp(20), context.dp(20))
                    setCompoundDrawables(null, glyph, null, null)
                    compoundDrawablePadding = context.dp(2)
                }
                line.weighted(button, gap = if (line.childCount == 0) 0 else 6, height = -1)
            }
            grid.addView(line, LayoutParams(-1, context.dp(50), 1f).apply {
                topMargin = if (grid.childCount == 0) 0 else context.dp(6)
            })
        }
        return ScrollView(context).apply {
            isFillViewport = true
            addView(grid)
        }
    }
}
