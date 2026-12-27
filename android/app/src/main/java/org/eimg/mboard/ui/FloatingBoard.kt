package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.inputmethodservice.InputMethodService
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewOutlineProvider
import android.view.accessibility.AccessibilityManager
import android.widget.FrameLayout
import org.eimg.mboard.R
import kotlin.math.roundToInt

/** Transparent space within the IME window. Only the rounded keyboard accepts input. */
@SuppressLint("ViewConstructor")
internal class FloatingBoard(context: Context, private val prefs: Prefs, private val dock: () -> Unit) :
    FrameLayout(context) {
    private val footer = context.dp(38)
    private val grip = context.dp(32)
    private val radius = context.dp(16).toFloat()
    private val edge = context.dp(8)
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private val bounds = Rect()
    private val origin = Rect()
    private val location = IntArray(2)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val outline = Path()
    private var corners = false
    private var downX = 0
    private var downY = 0
    private var gesture = false
    private var moving = false
    private var resizing = false
    private var touched = false
    private var busy = false
    // Hiding the grips is not user activity. Leave the original idle deadline intact.
    private val hideCorners = Runnable {
        corners = false
        requestLayout()
        invalidate()
    }
    private val fade = Runnable {
        if (isShown && !touched && !busy &&
            !context.getSystemService(AccessibilityManager::class.java).isTouchExplorationEnabled) {
            card.animate().alpha(.45f).setDuration(180).start()
        }
    }

    val content = FrameLayout(context)
    private val handle = View(context).apply {
        contentDescription = "Move or resize keyboard"
        isFocusable = true
        setOnClickListener { handles(!corners) }
    }
    private val dockButton = context.iconButton(R.drawable.ic_keyboard, "Dock keyboard") { dock() }
    val card = FrameLayout(context).apply {
        clipToOutline = true
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, result: Outline) {
                result.setRoundRect(0, 0, view.width, view.height, radius)
            }
        }
        elevation = context.dp(6).toFloat()
        addView(content, LayoutParams(-1, -1).apply { bottomMargin = footer })
        addView(handle, LayoutParams(context.dp(134), footer, Gravity.CENTER_HORIZONTAL or Gravity.BOTTOM))
        addView(dockButton, LayoutParams(context.dp(48), footer, Gravity.START or Gravity.BOTTOM).apply {
            marginStart = context.dp(6)
        })
    }
    private var ink = 0
    private var accent = 0

    init {
        clipChildren = false
        addView(card)
    }

    fun palette(colors: Palette) {
        card.setBackgroundColor(colors.base)
        dockButton.setColorFilter(colors.ink)
        ink = colors.ink
        accent = colors.accent
        invalidate()
    }

    fun keepOpaque(value: Boolean, recording: Boolean = false) {
        // Reparenting the keyboard detaches the microphone and ends its recording.
        dockButton.isEnabled = !recording
        dockButton.alpha = if (recording) .4f else 1f
        if (busy == value) return
        busy = value
        if (busy) handles(false)
        wake()
    }

    fun wake() {
        removeCallbacks(fade)
        card.animate().cancel()
        card.alpha = if (moving && !busy) .85f else 1f
        if (!busy && !touched) postDelayed(fade, 3000)
    }

    fun handles(show: Boolean) {
        removeCallbacks(hideCorners)
        corners = show && !busy
        if (corners) postDelayed(hideCorners, 2400)
        requestLayout()
        wake()
        invalidate()
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility == VISIBLE) wake() else cancel()
    }

    fun cancel() {
        if (gesture) bounds.set(origin)
        gesture = false
        touched = false
        moving = false
        corners = false
        removeCallbacks(hideCorners)
        removeCallbacks(fade)
        card.animate().cancel()
        card.alpha = 1f
        requestLayout()
    }

    override fun onDetachedFromWindow() {
        cancel()
        super.onDetachedFromWindow()
    }

    // Store dimensions in dp and position as a fraction of the available travel.
    // Recompute against the measured IME area after rotation or a navigation bar change.
    private fun restore(w: Int, h: Int) {
        val initial = minOf(context.dp(360), (w * .9f).roundToInt())
        val width = (if (prefs.data.contains("floatWidth")) context.dp(prefs.number("floatWidth", 360)) else initial)
            .coerceIn(minWidth(w), maxWidth(w))
        val height = context.dp(prefs.number("floatHeight", 238)) + footer
        val clamped = height.coerceIn(minHeight(h), maxHeight(h))
        val x = ((w - width) * prefs.fraction("floatX", .82f)).roundToInt()
        val y = ((h - clamped) * prefs.fraction("floatY", .88f)).roundToInt()
        bounds.set(x, y, x + width, y + clamped)
        bounds.offsetTo(x.coerceIn(0, w - width), y.coerceIn(0, h - clamped))
    }

    private fun maxWidth(w: Int) = minOf(w, context.dp(520))
    private fun minWidth(w: Int) = minOf(w, context.dp(280))
    private fun maxHeight(h: Int) = minOf(h, context.dp(360) + footer)
    private fun minHeight(h: Int) = minOf(h, context.dp(212) + footer)

    private fun save() {
        val density = resources.displayMetrics.density
        prefs.data.edit().apply {
            if (resizing) {
                putInt("floatWidth", (bounds.width() / density).roundToInt())
                putInt("floatHeight", ((bounds.height() - footer) / density).roundToInt())
            }
            if (width > bounds.width()) putFloat("floatX", bounds.left.toFloat() / (width - bounds.width()))
            if (height > bounds.height()) putFloat("floatY", bounds.top.toFloat() / (height - bounds.height()))
        }.apply()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        // Android can measure twice with different insets or reuse a cached measurement.
        // The card depends only on the final viewport, never on a provisional measurement.
        if (changed || bounds.isEmpty) {
            if (gesture) cancel()
            restore(width, height)
        }
        card.measure(MeasureSpec.makeMeasureSpec(bounds.width(), MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(bounds.height(), MeasureSpec.EXACTLY))
        card.layout(bounds.left, bounds.top, bounds.right, bounds.bottom)
        // Keep Android's Back swipe available everywhere except the visible grips.
        if (android.os.Build.VERSION.SDK_INT >= 29 && !gesture) {
            systemGestureExclusionRects = if (corners) gripRects() else emptyList()
        }
    }

    private fun gripRects() = with(bounds) {
        listOf(Rect(left, top, left + grip, top + grip),
            Rect(right - grip, top, right, top + grip),
            Rect(left, bottom - grip, left + grip, bottom),
            Rect(right - grip, bottom - grip, right, bottom))
    }

    fun computeInsets(out: InputMethodService.Insets) {
        getLocationInWindow(location)
        out.contentTopInsets = location[1] + height
        out.visibleTopInsets = out.contentTopInsets
        out.touchableInsets = InputMethodService.Insets.TOUCHABLE_INSETS_REGION
        out.touchableRegion.set(location[0] + card.left, location[1] + card.top,
            location[0] + card.right, location[1] + card.bottom)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val x = event.x.roundToInt()
        val y = event.y.roundToInt()
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (!bounds.contains(x, y)) return false
                touched = true
                wake()
                // Follow the L-shaped grips without stealing taps on the toolbar icons.
                val side = minOf(x - card.left, card.right - x)
                val end = minOf(y - card.top, card.bottom - y)
                resizing = corners && maxOf(side, end) <= grip && minOf(side, end) <= context.dp(15)
                gesture = resizing || (y >= card.top + handle.top &&
                    x in card.left + handle.left until card.left + handle.right)
                if (gesture) {
                    downX = x
                    downY = y
                    origin.set(bounds)
                    removeCallbacks(hideCorners)
                } else if (corners) handles(false)
            }
            MotionEvent.ACTION_POINTER_DOWN -> if (gesture) {
                // An extra finger must not take over the handle or land on a key.
                cancel()
                return true
            }
            MotionEvent.ACTION_MOVE, MotionEvent.ACTION_UP -> if (gesture) {
                val dx = x - downX
                val dy = y - downY
                if (moving || dx * dx + dy * dy > slop * slop) {
                    moving = true
                    card.alpha = if (busy) 1f else .85f
                    if (resizing) resize(dx, dy) else {
                        bounds.offsetTo((origin.left + dx).coerceIn(0, width - origin.width()),
                            (origin.top + dy).coerceIn(0, height - origin.height()))
                    }
                    requestLayout()
                }
            }
        }
        if (event.actionMasked == MotionEvent.ACTION_CANCEL || event.actionMasked == MotionEvent.ACTION_UP) {
            touched = false
            if (gesture) {
                gesture = false
                val drag = moving
                moving = false
                when {
                    event.actionMasked == MotionEvent.ACTION_CANCEL -> {
                        bounds.set(origin)
                        requestLayout()
                        handles(false)
                    }
                    !drag -> handle.performClick()
                    !resizing && dockButton.isEnabled && y >= height - edge && y > downY -> dock()
                    else -> {
                        save()
                        handles(true)
                    }
                }
                return true
            }
            wake()
        }
        // Also track the release after a press on blank space so the idle timer resumes.
        if (!gesture) super.dispatchTouchEvent(event)
        return true
    }

    private fun resize(dx: Int, dy: Int) {
        if (downX < origin.centerX()) {
            bounds.left = (origin.left + dx).coerceIn(maxOf(0, origin.right - maxWidth(width)),
                origin.right - minWidth(width))
        } else {
            bounds.right = (origin.right + dx).coerceIn(origin.left + minWidth(width),
                minOf(width, origin.left + maxWidth(width)))
        }
        if (downY < origin.centerY()) {
            bounds.top = (origin.top + dy).coerceIn(maxOf(0, origin.bottom - maxHeight(height)),
                origin.bottom - minHeight(height))
        } else {
            bounds.bottom = (origin.bottom + dy).coerceIn(origin.top + minHeight(height),
                minOf(height, origin.top + maxHeight(height)))
        }
    }

    override fun dispatchDraw(canvas: Canvas) {
        super.dispatchDraw(canvas)
        val cx = card.left + handle.left + handle.width / 2f
        val cy = card.top + handle.top + handle.height / 2f
        paint.color = ink
        paint.alpha = (card.alpha * 120).roundToInt()
        paint.style = Paint.Style.FILL
        val half = context.dp(36)
        canvas.drawRoundRect(cx - half, cy - context.dp(2), cx + half, cy + context.dp(2), radius, radius, paint)
        if (!corners) return
        paint.color = accent
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = context.dp(3).toFloat()
        paint.strokeCap = Paint.Cap.ROUND
        val inset = paint.strokeWidth / 2
        val size = grip.toFloat()
        for (i in 0..3) {
            val left = i % 2 == 0
            val top = i < 2
            canvas.save()
            canvas.translate(if (left) card.left + inset else card.right - inset,
                if (top) card.top + inset else card.bottom - inset)
            canvas.scale(if (left) 1f else -1f, if (top) 1f else -1f)
            outline.reset()
            outline.moveTo(0f, size)
            outline.lineTo(0f, radius)
            outline.quadTo(0f, 0f, radius, 0f)
            outline.lineTo(size, 0f)
            canvas.drawPath(outline, paint)
            canvas.restore()
        }
    }
}
