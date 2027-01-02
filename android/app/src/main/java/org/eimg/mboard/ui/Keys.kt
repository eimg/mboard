package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.graphics.Canvas
import android.graphics.Paint
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ImageView
import org.eimg.mboard.R
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat.AccessibilityActionCompat
import org.eimg.mboard.engine.Dimensions
import org.eimg.mboard.engine.Calculator
import org.eimg.mboard.engine.Offer
import org.eimg.mboard.engine.Layout
import org.eimg.mboard.engine.Layer
import kotlin.math.roundToInt

// Android 13/14 can briefly replace the IME navigation bar with a shorter
// gesture strip. Reserve the difference underneath the keys during handoff.
internal class OpeningBarSpace {
    private data class Size(var displayId: Int = 0, var width: Int = 0, var heightDp: Int = 0, var density: Int = 0)

    private companion object {
        // Process-local dimensions only. Never retain the service or any views.
        var last: Pair<Size, Int>? = null
    }

    private val size = Size()
    var measured = false
        private set
    private var tallest = 0
    var extra = 0
        private set

    // Width is unknown until the first measure. Bind once per opening, then
    // reject geometry changes without allocating a new key on each pass.
    fun bind(displayId: Int, width: Int, heightDp: Int, density: Int): Boolean {
        if (measured) return size.displayId == displayId && size.width == width &&
            size.heightDp == heightDp && size.density == density
        size.displayId = displayId
        size.width = width
        size.heightDp = heightDp
        size.density = density
        tallest = last?.takeIf { it.first == size }?.second ?: 0
        measured = true
        return true
    }

    fun update(bottom: Int) {
        tallest = maxOf(tallest, bottom)
        extra = tallest - bottom
    }

    fun settle(bottom: Int) {
        last = size to bottom
    }
}

/** Lay out every page against the active letter keyboard, including emoji search. */
internal class LetterRows(private val context: Context, private val my: Boolean, numbers: Boolean) {
    val count = (if (my) 4 else 3) + (if (numbers) 1 else 0)

    fun bottomHeight(content: Int): Int {
        val bonus = if (my) context.dp(2) else 0
        return (content / (count + 1) + bonus).coerceAtMost(content)
    }

    val spacing = KeySpacing(context.dp(5), context.dp(if (count == 3) 9 else 6))

    // Match the top inset of Space, so the gap above it is the same as every
    // other symbol gap and its face stays in place when switching pages.
    fun spacingFor(layer: Layer) = if (layer == Layer.LETTERS || count != 3) spacing
        else KeySpacing(spacing.horizontal, context.dp(6), spacing.top)
}

internal class Tool(val caption: String, val name: String = caption, val weight: Float = 1f,
    val accent: Boolean = false, val icon: Int = 0, val content: View? = null,
    val enabled: Boolean = true, val hold: Hold? = null, val offer: Offer? = null,
    val copyTime: Long? = null, val online: Boolean = false, val holdOnly: Boolean = false,
    val placeholder: String? = null,
    val tap: () -> Unit = {}) {
    val word get() = offer != null && offer != Offer.CALC
    val description get() = if (online) "$name, Pro online" else name

    /** With [release] set, show the name while held and act only when the finger lifts inside the button. */
    class Hold(val name: String, val release: String? = null, val action: () -> Unit)
}

/** A tap on the marked mic starts online dictation immediately. */
private class OnlineDot(palette: Palette, private val radius: Float, private val dx: Float, private val dy: Float) :
    android.graphics.drawable.Drawable() {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.onlineDotColor
    }
    override fun draw(canvas: Canvas) =
        canvas.drawCircle(bounds.exactCenterX() + dx, bounds.exactCenterY() - dy, radius, paint)
    override fun setAlpha(alpha: Int) { paint.alpha = alpha }
    override fun setColorFilter(filter: android.graphics.ColorFilter?) { paint.colorFilter = filter }
    @Deprecated("Required by Drawable")
    override fun getOpacity() = android.graphics.PixelFormat.TRANSLUCENT
}

@SuppressLint("ViewConstructor")
internal class Keys(context: Context, private val prefs: Prefs, private val target: TouchTarget) :
    FrameLayout(context) {
    // The nested emoji search keyboard shares the horizontal adjustment. Only the
    // outer IME adds space below the keys, independently of navigation bar insets.
    val landscape = resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE
    private var position = prefs.position(landscape)
    private var previewControls: Resize? = null
    private var widthLimit = 0
    private var liftLimit = 0
    private val dockedLimit: Int
        get() {
            val height = resources.configuration.screenHeightDp
            val percent = if (tablet) 55 else if (height < 500) 62 else 58
            return context.dp(height * percent / 100)
        }
    private val docked get() = floating == null && !(budget > 0 && prefs.floating)

    fun positionPreview(value: DockPosition) {
        if (position == value) return
        position = value
        // The parent still offers exactly the same width while dragging. Invalidate
        // the child's measurement cache so its internal width constraint runs.
        body.requestLayout()
    }

    // Move the whole typing surface, including the toolbar and popup coordinates.
    // Measure after the outer IME has applied its navigation and cutout insets.
    private val body = object : FrameLayout(context) {
        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val available = MeasureSpec.getSize(widthMeasureSpec)
            widthLimit = if (tablet) minOf(available, context.dp(Dimensions.MAX_TABLET_WIDTH)) else available
            val width = when {
                !docked -> available
                inputPanel != null -> widthLimit
                else -> position.pixels(widthLimit, context.dp(300))
            }
            // Resolve before measuring the toolbar so a narrower IME never
            // draws a frame with the wide set of actions.
            val wide = tablet && width >= context.dp(Dimensions.WIDE_PANEL_WIDTH) && floating == null
            if (wideToolbar != wide) {
                wideToolbar = wide
                toolbarWidthChanged?.invoke()
            }
            // Preserve the full minimum floating width for Burmese voice notices.
            val inset = ((width - context.dp(280)) / 2).coerceIn(0, context.dp(8))
            if (bar.paddingLeft != inset) bar.setPadding(inset, 0, inset, 0)
            val spec = MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY)
            // The floating frame is user-sized. Protect the typing targets as it shrinks.
            if (floating != null && emojiRow != null) {
                val count = if (current?.numberRow == true) 6 else 5
                val fits = MeasureSpec.getSize(heightMeasureSpec) >= context.dp(44 + count * 36) + stripHeight
                emojiRow?.visibility = if (fits && inputPanel == null) VISIBLE else GONE
            }
            super.onMeasure(spec, heightMeasureSpec)
        }
    }
    private val tablet = context.tabletWindow
    var wideToolbar = false
        private set
    var toolbarWidthChanged: (() -> Unit)? = null
    private val bar = context.row()
    private var emojiRow: EmojiRow? = null
    private val stripHeight = context.dp(44)
    var emojiRowHeight = 0
        private set

    fun setEmojiRow(row: EmojiRow?) {
        emojiRow?.let {
            it.retire()
            stack.removeView(it)
        }
        emojiRow = row
        if (row != null) {
            // Keep word suggestions next to the first row of keys.
            stack.addView(row, 0, LinearLayout.LayoutParams(-1, stripHeight))
            row.refresh()
        }
    }

    fun refreshEmojiRow() = emojiRow?.refresh()

    private val popup = KeyPopup(context)
    private var letterRows: LetterRows? = null
    private val rows = object : LinearLayout(context) {
        init { orientation = VERTICAL }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            // Floating keyboards can resize without rebuilding their keys. Use the actual
            // remaining height and keep Space anchored across layers of the same language.
            val available = (MeasureSpec.getSize(heightMeasureSpec) - paddingBottom).coerceAtLeast(0)
            // Dedicated numeric fields split the entire height evenly.
            val bottom = if (childCount > 1) letterRows?.bottomHeight(available) else null
            val count = if (bottom == null) childCount else childCount - 1
            val upper = available - (bottom ?: 0)
            for (index in 0 until count) {
                getChildAt(index).layoutParams.height = upper * (index + 1) / count - upper * index / count
            }
            if (bottom != null) getChildAt(count).layoutParams.height = bottom
            super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        }
    }
    private val stack = context.column()
    private var inputPanel: View? = null
    private val caps = mutableListOf<KeyCap>()
    private var tools: List<Tool> = emptyList()
    private var toolbarVersion = 0L
    private var toolColors: Palette? = null
    private var budget = 0
    private var style = -1
    private var current: Layout? = null
    private lateinit var dimensions: Dimensions
    var palette = context.colors
        private set
    private var normalHeight = 0
    var floating: FloatingBoard? = null
        private set
    private val container: FrameLayout get() = floating?.content ?: this
    val boardHeight get() = floating?.content?.height?.takeIf { it > 0 } ?: normalHeight

    // The IME can show the same view again. Only the service starts a handoff,
    // so nested emoji search rows and theme previews never reserve space.
    private var barSpace: OpeningBarSpace? = null
    private val settleBar = Runnable {
        if (Build.VERSION.SDK_INT >= 33 && isAttachedToWindow && isShown && floating == null) {
            rootWindowInsets?.getInsets(WindowInsets.Type.systemBars())?.let { barSpace?.settle(it.bottom) }
        }
        endOpening()
    }

    fun beginOpening() {
        if (Build.VERSION.SDK_INT !in 33..34 || barSpace != null || floating != null) return
        barSpace = OpeningBarSpace()
        requestLayout()
    }

    fun endOpening() {
        val space = barSpace ?: return
        removeCallbacks(settleBar)
        if (space.extra > 0) requestLayout()
        barSpace = null
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Include the gap in the requested size before the IME measures its
        // wrap-content window. A second pass can offer only the requested height,
        // so its remaining space cannot tell us how far the keys can travel.
        if (floating == null && budget == 0) {
            val content = if (body.visibility == VISIBLE) body else getChildAt(1)
            val params = content.layoutParams as LayoutParams
            val spare = dockedLimit - params.height
            liftLimit = (spare / resources.displayMetrics.density).toInt().coerceIn(0, 80) / 5 * 5
            params.bottomMargin = context.dp(minOf(position.lift, liftLimit))
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        val space = barSpace ?: return
        if (floating != null || Build.VERSION.SDK_INT < 33 ||
            MeasureSpec.getMode(heightMeasureSpec) != MeasureSpec.AT_MOST) return
        val bar = rootWindowInsets?.getInsets(WindowInsets.Type.systemBars())?.bottom ?: return
        val cfg = resources.configuration
        val first = !space.measured
        if (!space.bind(display?.displayId ?: return, measuredWidth, cfg.screenHeightDp, cfg.densityDpi)) {
            endOpening()
            return
        }
        // Stop compensating once the navigation mode has had time to settle.
        if (first) postDelayed(settleBar, 600)
        space.update(bar)
        if (space.extra > 0) {
            val limit = MeasureSpec.getSize(heightMeasureSpec)
            setMeasuredDimension(measuredWidthAndState, minOf(measuredHeight + space.extra, limit))
        }
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        if (!docked || body.visibility == GONE || inputPanel != null) return
        val travel = (width - paddingLeft - paddingRight - body.width).coerceAtLeast(0)
        if (position.alignment != 50) {
            val x = paddingLeft + (travel * position.alignment / 100f).roundToInt()
            body.offsetLeftAndRight(x - body.left)
        }
        previewControls?.setSpace(widthLimit, travel, liftLimit)
    }

    // Only the top-level IME can float. Emoji search also uses Keys.
    fun setFloating(enabled: Boolean, dock: () -> Unit) {
        if (enabled == (floating != null)) return
        endOpening()
        cancelTouch()
        container.removeView(body)
        floating?.let { removeView(it) }
        background = null
        floating = if (enabled) FloatingBoard(context, prefs, dock).also { addView(it, -1, -1) } else null
        container.addView(body)
        style = -1
        requestLayout()
    }

    fun keepOpaque(value: Boolean, recording: Boolean = false) {
        floating?.keepOpaque(value || showingPanel || inputPanel != null, recording)
    }

    init {
        layoutDirection = LAYOUT_DIRECTION_LTR
        body.addView(stack.apply {
            addView(bar)
            addView(rows, -1, -1)
        })
        body.addView(popup, -1, -1)
        addView(body)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        updateNavigationContrast()
        // A theme change can replace the input view inside an already-inset IME window.
        if (android.os.Build.VERSION.SDK_INT >= 35 && context is android.inputmethodservice.InputMethodService) {
            requestApplyInsets()
        }
    }

    private fun updateNavigationContrast() {
        if (android.os.Build.VERSION.SDK_INT < 35 || !isAttachedToWindow ||
            context !is android.inputmethodservice.InputMethodService) return
        val flag = android.view.WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
        val light = android.graphics.Color.luminance(palette.base) > .5f
        windowInsetsController?.setSystemBarsAppearance(if (light) flag else 0, flag)
    }

    fun cancelTouch() = caps.forEach { it.cancelTouch() }

    fun retire() {
        endOpening()
        toolbarWidthChanged = null
        setEmojiRow(null)
        caps.forEach { it.retire() }
        toolbar(emptyList())
    }

    val showingPanel get() = container.childCount > 1

    // Keep the regular toolbar, keyboard geometry and tablet width for handwriting.
    fun inputPanel(view: View?) {
        if (view === inputPanel) return
        cancelTouch()
        inputPanel?.let(stack::removeView)
        inputPanel = view
        stack.isMotionEventSplittingEnabled = view == null
        rows.visibility = if (view == null) VISIBLE else GONE
        emojiRow?.visibility = if (view == null && emojiRowHeight > 0) VISIBLE else GONE
        if (view != null) stack.addView(view, LinearLayout.LayoutParams(-1, 0, 1f))
        keepOpaque(false)
    }

    private var draft: InlineDraft? = null

    fun draft(view: InlineDraft?) {
        cancelTouch()
        val opening = view != null && draft == null
        if (view !== draft) {
            draft?.let(stack::removeView)
            draft = view
            if (view != null) stack.addView(view, 0)
        }
        sizeDraft()
        if (opening && android.animation.ValueAnimator.areAnimatorsEnabled()) {
            view.translationY = context.dp(12).toFloat()
            view.alpha = 0f
            view.animate().translationY(0f).alpha(1f).setDuration(220)
                .setInterpolator(android.view.animation.DecelerateInterpolator()).start()
        }
    }

    private fun sizeDraft() {
        val view = draft
        val keys = view?.typing != false
        bar.visibility = if (keys) VISIBLE else GONE
        rows.visibility = if (keys && inputPanel == null) VISIBLE else GONE
        val compact = floating != null || resources.configuration.screenHeightDp < 500
        val minimum = context.dp(if (view?.saved == true && !compact) 140 else 98)
        val preferred = context.dp(if (view?.saved == true) 188 else 154)
        val height = when {
            floating != null -> boardHeight
            view == null -> normalHeight
            else -> minOf(normalHeight + preferred, maxOf(dockedLimit,
                normalHeight, minimum + context.dp(if (compact) 144 else 208)))
        }
        if (view != null) {
            view.compactFields(compact && keys)
            val extra = (height - normalHeight).coerceIn(minimum, preferred)
            view.layoutParams = LinearLayout.LayoutParams(-1, if (keys) extra else -1)
        }
        body.layoutParams = LayoutParams(-1, if (floating == null) height else -1, Gravity.CENTER_HORIZONTAL)
    }

    fun panel(view: View?, height: Int = boardHeight) {
        if (showingPanel || view != null) cancelTouch()
        if (showingPanel) container.removeViewAt(1)
        body.visibility = if (view == null) VISIBLE else GONE
        if (view != null) container.addView(view, -1, if (floating == null) height else -1)
        keepOpaque(false)
    }

    fun limit(setting: Adjustment): Int {
        val language = setting.my ?: return 150
        val layout = current ?: return setting.portraitLimit(context, prefs)
        val cap = caps.firstOrNull() ?: return setting.portraitLimit(context, prefs)
        if (cap.width == 0 || cap.height == 0) return setting.portraitLimit(context, prefs)
        return context.labelLimit(language, dimensions, cap.width, cap.height,
            prefs.hints && !layout.field.sensitive, cap.spacing.vertical)
    }

    fun preview(controls: Resize?) {
        previewControls = controls
        if (controls == null) positionPreview(prefs.position(landscape))
        body.importantForAccessibility = if (controls == null) IMPORTANT_FOR_ACCESSIBILITY_AUTO
            else IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        if (controls != null) {
            cancelTouch()
            floating?.keepOpaque(true)
            bar.alpha = 0f
            emojiRow?.alpha = 0f
            container.addView(object : FrameLayout(context) {
                init {
                    isClickable = true
                    addView(controls, -1, -2)
                }

                // The preview only handles dragging. The sliders expose the same adjustments to TalkBack.
                @SuppressLint("ClickableViewAccessibility")
                override fun onTouchEvent(event: MotionEvent): Boolean {
                    if (controls.position != null) controls.drag(event)
                    return super.onTouchEvent(event)
                }

                override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
                    super.onLayout(changed, left, top, right, bottom)
                    if (changed && controls.setting.my != null) controls.updateLimit(limit(controls.setting))
                    // Keep rows in their real positions, hiding any cut through by the slider.
                    for (index in 0 until rows.childCount) {
                        val row = rows.getChildAt(index)
                        row.alpha = if (rows.top + row.top >= controls.bottom) 1f else 0f
                    }
                }
            }, -1, -1)
        } else {
            bar.alpha = 1f
            emojiRow?.alpha = 1f
            for (index in 0 until rows.childCount) rows.getChildAt(index).alpha = 1f
            panel(null)
        }
    }

    fun render(layout: Layout, force: Boolean = false, heightLimit: Int = 0, draft: Int? = null,
               labelPercent: Int? = null) {
        if (draft == null && labelPercent == null && !force && layout == current && budget == heightLimit) return
        val previous = current
        // Shift changes legends, not key geometry. Only an overlapping English
        // letter can safely keep its pointer when the active layer changes.
        if (draft == null && labelPercent == null && !force && previous != null && !layout.numeric &&
            layout.layer == Layer.LETTERS &&
            layout == previous.copy(shift = layout.shift) && budget == heightLimit) {
            val next = layout.rows().flatten()
            if (next.size == caps.size && caps.indices.all { i -> !caps[i].isPressed ||
                    !layout.my && next[i].label.singleOrNull()?.lowercaseChar()?.let { it in 'a'..'z' } == true }) {
                caps.indices.forEach { i -> caps[i].updateLetter(next[i]) }
                current = layout
                return
            }
        }
        budget = heightLimit
        if (previewControls == null) position = prefs.position(landscape)
        cancelTouch()
        current = layout
        caps.forEach { it.retire() }
        caps.clear()
        rows.removeAllViews()
        val lines = layout.rows()
        val cfg = resources.configuration
        // Reserve the same total space across languages and punctuation pages.
        // Distribute rounding pixels instead of clipping the last row of emoji search.
        val targetRows = if (layout.numeric) lines.size else if (layout.numberRow) 6 else 5
        val size = if (floating != null) Dimensions(40, 40, 21)
            else Dimensions.forWindow(cfg.screenWidthDp, cfg.screenHeightDp, targetRows, draft ?: prefs.heightPercent)
        dimensions = size
        val fixed = context.dp(size.toolbar) + context.dp(4)
        val content = if (heightLimit > 0) (heightLimit - fixed).coerceAtLeast(lines.size)
            else if (tablet) context.dp(size.row * targetRows)
            else context.dp(size.row) * targetRows
        val id = prefs.theme
        if (force || style != id) {
            style = id
            palette = BoardStyle.palette(style, context)
            container.setBackgroundColor(palette.base)
            floating?.palette(palette)
            updateNavigationContrast()
            if (tools.isNotEmpty()) toolbar(tools)
            if (style == BoardStyle.PHOTO) Photos.load(context) {
                if (it != null && style == BoardStyle.PHOTO) container.background = PhotoBackground(it, prefs.focus)
            }
        }
        bar.layoutParams = LinearLayout.LayoutParams(-1, context.dp(size.toolbar))
        rows.setPadding(context.dp(2), 0, context.dp(2), context.dp(4))
        val percent = labelPercent ?: prefs.labelPercent(layout.my)
        val font = (size.font * percent / 100f).roundToInt()
        val metrics = KeyMetrics(context, font)
        letterRows = if (layout.numeric) null else LetterRows(context, layout.my && layout.regional?.fourRows != false, layout.numberRow)
        val upperSpacing = letterRows?.spacingFor(layout.layer) ?: KeySpacing(context.dp(4), context.dp(4))
        val bottomSpacing = letterRows?.spacing ?: upperSpacing
        for ((index, line) in lines.withIndex()) {
            val spacing = when {
                index == lines.lastIndex -> bottomSpacing
                line.size == 11 -> KeySpacing(context.dp(2), upperSpacing.vertical, upperSpacing.top)
                else -> upperSpacing
            }
            val strip = context.row()
            rows.addView(strip, -1, 0)
            for (key in line) {
                val cap = KeyCap(context, key, target, prefs, layout.field.sensitive, palette, font, popup, metrics,
                    size.keyScale, size.font, spacing)
                caps += cap
                strip.weighted(cap, key.weight, height = -1)
            }
        }
        // Add to the existing height only if the host still has its reserved space.
        // Tablet search reuses this strip for results, never adding both heights.
        val fits = fixed + content + stripHeight <= dockedLimit
        emojiRowHeight = if (emojiRow != null && heightLimit == 0 && floating == null && fits) stripHeight else 0
        emojiRow?.visibility = if (emojiRowHeight > 0 && inputPanel == null) VISIBLE else GONE
        normalHeight = fixed + content + emojiRowHeight
        sizeDraft()
    }

    private var hint: View? = null
    private var touching = false

    private fun showHint(text: String) {
        hideHint()
        val view = context.label(text, 13f, palette.ink, true).apply {
            gravity = Gravity.CENTER
            background = context.tile(palette.soft, 14)
            setPadding(context.dp(16), context.dp(4), context.dp(16), context.dp(4))
        }
        view.measure(MeasureSpec.UNSPECIFIED, MeasureSpec.UNSPECIFIED)
        val left = (bar.width - view.measuredWidth) / 2
        val top = (bar.height - view.measuredHeight) / 2
        view.layout(left, top, left + view.measuredWidth, top + view.measuredHeight)
        bar.overlay.add(view)
        hint = view
    }

    private fun hideHint() {
        hint?.let(bar.overlay::remove)
        hint = null
    }

    // The view still handles taps and long presses. This only decides what a release means.
    @SuppressLint("ClickableViewAccessibility")
    private fun View.releaseHold(action: () -> Unit) {
        setOnTouchListener { view, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> touching = true
                MotionEvent.ACTION_MOVE -> if (hint != null &&
                    (event.x < 0 || event.y < 0 || event.x >= view.width || event.y >= view.height)) hideHint()
                MotionEvent.ACTION_UP -> {
                    touching = false
                    if (hint != null) {
                        hideHint()
                        // Finish this touch before the action replaces the button.
                        view.post(action)
                    }
                }
                MotionEvent.ACTION_CANCEL -> {
                    touching = false
                    hideHint()
                }
            }
            false
        }
    }

    fun toolbar(tools: List<Tool>) {
        // Keep accessibility focus and avoid reinflating the idle strip for each keystroke.
        // Both recycled and fresh buttons look up the latest action by index.
        var wordsChanged = false
        val sameControls = toolColors == palette && this.tools.size == tools.size && tools.indices.all { i ->
            val a = this.tools[i]
            val b = tools[i]
            val same = a.caption == b.caption && a.name == b.name && a.icon == b.icon &&
                a.weight == b.weight && a.accent == b.accent && a.copyTime == b.copyTime && a.content === b.content &&
                a.enabled == b.enabled && a.hold?.name == b.hold?.name && a.offer == b.offer &&
                a.online == b.online && a.holdOnly == b.holdOnly && a.placeholder == b.placeholder
            if (same) return@all true
            if (!a.word || !b.word || a.weight != b.weight) return@all false
            wordsChanged = true
            true
        }
        this.tools = tools
        if (sameControls && !wordsChanged) return
        toolColors = palette
        val words = tools.filter { it.word }
        val suggestions = if (words.isEmpty()) null else SuggestionRow(context, words.last().offer?.keepInPair == true)
        val microphone = tools.lastOrNull()?.takeIf { it.weight == 0f }?.content
            ?.takeIf { it.parent === bar && it === bar.getChildAt(bar.childCount - 1) }
        if (sameControls) {
            // Each control before the word row occupies one child. Replace
            // just that row so stale taps keep their detached targets.
            val index = tools.indexOfFirst { it.word }
            val params = bar.getChildAt(index).layoutParams
            bar.removeViewAt(index)
            bar.addView(suggestions, index, params)
        } else {
            hideHint()
            toolbarVersion++
            // Detaching the live microphone disposes its recording.
            if (microphone != null) bar.removeViews(0, bar.childCount - 1) else bar.removeAllViews()
        }
        val token = toolbarVersion
        for ((index, tool) in tools.withIndex()) {
            if (sameControls && !tool.word) continue
            if (tool.content != null) {
                if (tool.content === microphone) bar.bringChildToFront(tool.content)
                else if (tool.weight == 0f) bar.addView(tool.content, context.dp(46), -1)
                else bar.weighted(tool.content, tool.weight, height = -1)
                continue
            }
            val wordRow = if (tool.word) suggestions else null
            fun currentTool(): Tool? {
                if (showingPanel || token != toolbarVersion || wordRow != null && wordRow.parent !== bar) return null
                return this.tools.getOrNull(index)?.takeIf { it.enabled }
            }
            val invoke: () -> Unit = { currentTool()?.takeUnless { it.holdOnly }?.tap?.invoke() }
            fun View.bindHold() {
                val hold = tool.hold ?: return
                fun act() { currentTool()?.hold?.action?.invoke() }
                setOnLongClickListener {
                    // Consume stale holds without opening a context menu on a detached view.
                    if (hold.release == null || !touching) act()
                    else if (currentTool() != null) {
                        target.feedback(true)
                        showHint(hold.release)
                    }
                    true
                }
                if (hold.release != null) releaseHold(::act)
                ViewCompat.replaceAccessibilityAction(this, AccessibilityActionCompat.ACTION_LONG_CLICK,
                    hold.name) { _, _ -> act(); true }
            }
            if (tool.icon != 0) {
                val button = if (tool.caption.isNotEmpty()) context.row().apply {
                    gravity = Gravity.CENTER
                    contentDescription = tool.name
                    isFocusable = true
                    isSoundEffectsEnabled = false
                    background = context.ripple(0, 20)
                    addView(ImageView(context).apply {
                        setImageResource(tool.icon)
                        setColorFilter(palette.accent)
                        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    }, context.dp(24), context.dp(24))
                    addView(context.label(tool.caption, 16f, palette.accent).apply {
                        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                        setPadding(context.dp(5), 0, 0, 0)
                        maxLines = 1
                        ellipsize = android.text.TextUtils.TruncateAt.END
                        gravity = Gravity.CENTER_VERTICAL
                        if (tool.copyTime == null) setAutoSizeTextTypeUniformWithConfiguration(12, 16, 1, TypedValue.COMPLEX_UNIT_DIP)
                    }, LinearLayout.LayoutParams(-2, -1))
                    setOnClickListener { invoke() }
                } else if (tool.icon == R.drawable.mboard_mask) context.row().apply {
                    gravity = Gravity.CENTER
                    contentDescription = tool.name
                    isFocusable = true
                    isSoundEffectsEnabled = false
                    background = context.ripple(0, 16)
                    addView(ImageView(context).apply {
                        setImageResource(tool.icon)
                        setColorFilter(palette.ink)
                        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    }, context.dp(36), context.dp(36))
                    addView(ImageView(context).apply {
                        setImageResource(R.drawable.ic_down)
                        setColorFilter(palette.ink)
                        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
                    }, LinearLayout.LayoutParams(context.dp(14), context.dp(14)).apply {
                        // The launcher mask includes transparent padding on both sides.
                        marginStart = -context.dp(5)
                    })
                    setOnClickListener { invoke() }
                } else context.iconButton(tool.icon, tool.name,
                    if (tool.accent) palette.accent else palette.ink, invoke).apply {
                    contentDescription = tool.description
                    if (tool.online && tool.icon == R.drawable.ic_toolbar_mic) {
                        foreground = OnlineDot(palette, context.dp(4) / 2f, context.dp(11).toFloat(), context.dp(9).toFloat())
                    }
                    if (tablet) {
                        scaleType = ImageView.ScaleType.FIT_CENTER
                        val inset = context.dp(if (floating == null) 8 else 9)
                        setPadding(inset, inset, inset, inset)
                    }
                    if (tool.icon == R.drawable.ic_show_toolbar) {
                        // Offset the glyph 10 dp toward the mic inside its own hit area.
                        setPadding(context.dp(20), paddingTop, 0, paddingBottom)
                    }
                }
                button.isEnabled = tool.enabled
                button.bindHold()
                if (tool.holdOnly) {
                    // Offline Refine can still be held to customize this slot.
                    button.isClickable = false
                    ViewCompat.setStateDescription(button, "Requires Pro")
                }
                if (!tool.enabled || tool.holdOnly) button.alpha = .38f
                if (tool.weight == 0f) {
                    val width = if (tool.icon == R.drawable.ic_show_toolbar) 44 else 46
                    bar.addView(button, context.dp(width), -1)
                } else bar.weighted(button, tool.weight, height = -1)
                continue
            }
            val button = Button(context).apply {
                isAllCaps = false
                contentDescription = tool.name
                text = tool.caption
                if (tool.placeholder != null) {
                    hint = tool.placeholder
                    setHintTextColor(palette.placeholder(palette.base))
                }
                if (tool.offer == Offer.CALC) {
                    addOnLayoutChangeListener { _, left, _, right, _, oldLeft, _, oldRight, _ ->
                        if (right - left == oldRight - oldLeft) return@addOnLayoutChangeListener
                        val available = right - left - compoundPaddingLeft - compoundPaddingRight
                        val measure = android.text.TextPaint(paint).apply { textSize = context.dp(12).toFloat() }
                        text = Calculator.preview(tool.name) { measure.measureText(it) <= available }
                    }
                }
                setTextColor(palette.ink)
                if (!tool.word) setAutoSizeTextTypeUniformWithConfiguration(12, 18, 1, TypedValue.COMPLEX_UNIT_DIP)
                minWidth = 0
                minHeight = 0
                maxLines = 1
                ellipsize = if (tool.word) android.text.TextUtils.TruncateAt.MIDDLE else android.text.TextUtils.TruncateAt.END
                val beforeChevron = tools.getOrNull(index + 1)?.icon == R.drawable.ic_show_toolbar
                setPadding(context.dp(3), 0, if (beforeChevron) 0 else context.dp(3), 0)
                gravity = Gravity.CENTER
                background = context.ripple(0, 24)
                stateListAnimator = null
                isSoundEffectsEnabled = false
                isEnabled = tool.enabled
                if (!tool.enabled) alpha = .45f
                setOnClickListener { invoke() }
                bindHold()
            }
            if (tool.word && suggestions != null) {
                if (suggestions.parent == null) bar.weighted(suggestions, words.size * tool.weight, height = -1)
                suggestions.addView(button, 0, -1)
            } else bar.weighted(button, tool.weight, height = -1)
        }
    }
}
