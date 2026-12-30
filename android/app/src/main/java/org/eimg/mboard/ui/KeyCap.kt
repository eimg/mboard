package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.drawable.InsetDrawable
import android.os.Bundle
import android.graphics.Rect
import android.graphics.Typeface
import android.view.Gravity
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import androidx.core.graphics.ColorUtils
import org.eimg.mboard.R
import org.eimg.mboard.engine.Command
import org.eimg.mboard.engine.Dimensions
import org.eimg.mboard.engine.Key
import org.eimg.mboard.engine.Layouts
import kotlin.math.abs
import kotlin.math.roundToInt

internal interface TouchTarget {
    fun accept(key: Key, alternate: String? = null, repeating: Boolean = false)
    fun feedback(alternate: Boolean)
    fun moveCursor(steps: Int)
    val languages: List<TypingLanguage>
    val currentLanguage: TypingLanguage
    fun adjacentLanguage(previous: Boolean = false): TypingLanguage {
        val choices = languages
        val index = choices.indexOf(currentLanguage)
        return choices[Math.floorMod(index + if (previous) -1 else 1, choices.size)]
    }
    fun switchLanguage(destination: TypingLanguage = adjacentLanguage())
    fun openEmoji()
}

/** Visual aid for combining marks. Never commit the reference circle. */
internal fun keyFace(value: String): String {
    // Android shapes standalone repha with its own dotted circle, like kinzi.
    val type = value.firstOrNull()?.let { Character.getType(it) }
    return if (type == Character.NON_SPACING_MARK.toInt() ||
        type == Character.COMBINING_SPACING_MARK.toInt()) "◌" + value else value
}

/** Measure shared vertical bounds once per keyboard, including Myanmar fallback marks. */
internal class KeyMetrics(private val context: Context, private val font: Int) {
    private val letters by lazy { measure(Layouts.burmeseLegends) }
    private val numbers by lazy { measure(listOf("၁၂၃၄၅၆၇၈၉၀")) }
    val english by lazy { measure(listOf("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")) }

    private fun measure(values: List<String>): Rect {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = context.dp(font).toFloat() }
        val bounds = Rect()
        return Rect().apply {
            for (value in values) {
                val label = keyFace(value)
                paint.getTextBounds(label, 0, label.length, bounds)
                union(bounds)
            }
        }
    }

    fun myanmar(label: String) = if (label.all { it in '၀'..'၉' }) numbers else letters
}

/** Adjacent faces share the gap, including the odd pixel on fractional densities.
 * Insets only affect the paint. The entire button still receives touches. */
internal class KeySpacing(val horizontal: Int, val vertical: Int, val top: Int = vertical / 2) {
    val right = horizontal - horizontal / 2
    val bottom = vertical - top
    val centerOffset = (top - bottom) / 2f
}

private fun Context.hintSpace(height: Int, scale: Float, enabled: Boolean, english: Boolean, gap: Int): Int {
    if (!enabled || height < dp(38)) return 0
    val limit = dp((9 * scale).roundToInt())
    return if (english) minOf(limit, (height - gap) / 5) else limit
}

private fun Context.heightScale(h: Int, top: Int, reference: Rect, gap: Int) =
    minOf(1f, (h - maxOf(dp(9), gap + dp(4)) - top).coerceAtLeast(1).toFloat() / reference.height().coerceAtLeast(1))

// Keep the natural font center fixed. Reserve the hint above the tallest
// English letter, using the same baseline even if width fitting shrinks a W.
private fun Context.englishScale(h: Int, top: Int, reference: Rect, gap: Int, fontCenter: Float): Float {
    val above = (h - gap) * .5f - top - dp(3)
    return minOf(1f, above.coerceAtLeast(1f) / (fontCenter - reference.top).coerceAtLeast(1f))
}

private fun Context.widthScale(w: Int, box: Rect) =
    (w - dp(9)).coerceAtLeast(1).toFloat() / box.width().coerceAtLeast(1)

/** At the largest step, the renderer's fit factor gives the available size.
 * Use the middle pair of capacities so a wide outlier cannot cap the row. */
internal fun Context.labelLimit(my: Boolean, size: Dimensions, w: Int, h: Int, hints: Boolean, gap: Int): Int {
    val font = (size.font * 1.5f).roundToInt()
    val metrics = KeyMetrics(this, font)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = dp(font).toFloat() }
    val box = Rect()
    val top = hintSpace(h, size.keyScale, hints, !my, gap)
    val center = (paint.ascent() + paint.descent()) * .5f
    val capacities = Layouts.sizingRow(my).map { key ->
        paint.getTextBounds(key.label, 0, key.label.length, box)
        val height = when {
            my -> heightScale(h, top, metrics.myanmar(key.label), gap)
            top > 0 -> englishScale(h, top, metrics.english, gap, center)
            else -> heightScale(h, top, box, gap)
        }
        minOf(height, widthScale(w, box)) * paint.textSize
    }.sorted()
    val mid = capacities.size / 2
    val typical = (capacities[mid - 1] + capacities[mid]) / 2
    // Match the renderer's whole-dp font steps, including density rounding.
    return (75..150 step 5).minBy { abs(dp((size.font * it / 100f).roundToInt()) - typical) }
}

/** Per-key native accessibility node. Painted gaps stay inside its touch area. */
@SuppressLint("ViewConstructor")
internal class KeyCap(
    context: Context, private var key: Key, private val target: TouchTarget,
    private val prefs: Prefs, private val privateField: Boolean,
    private val palette: Palette, private val font: Int, private val popup: KeyPopup,
    private val metrics: KeyMetrics, private val keyScale: Float = 1f, private val baseFont: Int = font,
    val spacing: KeySpacing = KeySpacing(context.dp(4), context.dp(4))
) : Button(context) {
    val singleRowHold get() = key.singleRowHold
    val leadingHoldChoices get() = key.leadingHoldChoices
    val holdWidthInCells get() = key.holdWidthInCells
    private fun scaled(dp: Int) = (dp * keyScale).roundToInt()

    private var legend = keyFace(key.label)
    private fun symbol(value: Key) = when (value.command) {
        Command.NUMPAD -> R.drawable.ic_numpad
        Command.LANGUAGE -> R.drawable.ic_globe
        Command.DELETE -> R.drawable.ic_delete
        Command.ENTER -> if (value.label == "↵") R.drawable.ic_return else null
        Command.SHIFT -> when {
            value.locked -> R.drawable.ic_caps_lock
            value.active -> R.drawable.ic_shift_on
            else -> R.drawable.ic_shift
        }
        else -> null
    }?.let { context.getDrawable(it)?.mutate() }
    private var icon = symbol(key)
    private val smile = if (key.emojiShortcut && !privateField)
        context.getDrawable(R.drawable.ic_smile)?.mutate()?.apply { setTint(palette.ink) } else null
    private var hint = if (prefs.hints && !privateField) key.choices.firstOrNull()?.let(::keyFace) else null
    private val Key.emphasized get() = active || command == Command.ENTER
    private fun faceBackground(color: Int): InsetDrawable {
        val radius = when (key.command) {
            Command.ENTER, Command.SPACE -> 26
            Command.TYPE -> 10
            else -> 14
        }
        val pressed = ColorUtils.blendARGB(color, currentTextColor, .12f)
        val face = context.tile(color, radius).apply {
            setColor(ColorStateList(
                arrayOf(intArrayOf(android.R.attr.state_pressed), intArrayOf()),
                intArrayOf(pressed, color)
            ))
        }
        return InsetDrawable(face, spacing.horizontal / 2, spacing.top, spacing.right, spacing.bottom)
    }

    fun updateLetter(next: Key) {
        if (key == next) return
        if (held) cancelTouch()
        if (key.emphasized != next.emphasized) {
            setTextColor(if (next.emphasized) palette.onAccent else palette.ink)
            background = faceBackground(if (next.emphasized) palette.accent else palette.soft)
        }
        if (key.command == Command.SHIFT) icon = symbol(next)
        val holdsChanged = key.choices.isEmpty() != next.choices.isEmpty()
        key = next
        if (holdsChanged) bindAlternates()
        if (isPressed) popup.updatePreview(this, next.label)
        legend = keyFace(next.label)
        hint = if (prefs.hints && !privateField) next.choices.firstOrNull()?.let(::keyFace) else null
        contentDescription = next.name
        if (width > 0) onSizeChanged(width, height, width, height)
        invalidate()
    }
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.muted
    }
    private var hintX = 0f
    private var hintY = 0f
    private val delay = prefs.hold
    private val space = key.command == Command.SPACE
    private val language = key.command == Command.LANGUAGE
    private val repeatOnHold = key.command == Command.DELETE
    private var downX = 0f
    private var downY = 0f
    private var origin = 0f
    private var retired = false
    fun retire() {
        retired = true
        cancelTouch()
        setOnClickListener(null)
        setOnLongClickListener(null)
    }
    private var held = false
    private var languageMenu: LanguageMenu? = null
    private var swipeDirection = 0
    private var expanded = false
    private var touchX = 0f
    private var touchY = 0f

    init {
        val special = key.command != Command.TYPE
        val face = when {
            key.emphasized -> palette.accent
            special -> palette.soft
            else -> palette.card
        }
        isAllCaps = false
        typeface = Typeface.DEFAULT
        isSoundEffectsEnabled = false
        isHapticFeedbackEnabled = false
        contentDescription = key.name
        setTextColor(if (key.emphasized) palette.onAccent else palette.ink)
        gravity = Gravity.CENTER
        minWidth = 0
        minHeight = 0
        // Native auto-size uses the advance, which misses overhanging Myanmar marks.
        // Keep the Button for TalkBack and fit the actual ink inside the key face.
        background = faceBackground(face)
        stateListAnimator = null
        setOnClickListener { target.accept(key) }
        if (key.numpadShortcut) setOnLongClickListener {
            target.accept(Layouts.numpadKey)
            true
        }
        if (language) setOnLongClickListener {
            target.feedback(true)
            languageMenu?.dismiss()
            val menu = LanguageMenu(this, target, palette)
            languageMenu = menu
            menu.show { if (languageMenu === menu) languageMenu = null }
            true
        }
        if (smile != null) setOnLongClickListener {
            target.feedback(true)
            target.openEmoji()
            true
        }
        if (key.choices.isNotEmpty()) bindAlternates()
    }

    // Shift can remove all alternates from a Burmese key, then restore them.
    private fun bindAlternates() {
        if (key.choices.isEmpty()) {
            setOnLongClickListener(null)
            isLongClickable = false
        } else setOnLongClickListener {
            target.feedback(true)
            target.accept(key, key.choices.first())
            true
        }
    }

    private val box = Rect()
    private var centerX = 0f
    private var baseline = 0f
    override fun getBaseline() = baseline.toInt()

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        if (changed && isPressed) cancelTouch()
    }

    override fun onSizeChanged(w: Int, h: Int, oldWidth: Int, oldHeight: Int) {
        super.onSizeChanged(w, h, oldWidth, oldHeight)
        icon?.let {
            val iconSize = scaled(if (language) 20 else 24)
            val size = minOf(context.dp(iconSize), (w - context.dp(9)).coerceAtLeast(1),
                (h - spacing.vertical - context.dp(4)).coerceAtLeast(1))
            val x = (w - size) / 2
            val y = spacing.top + (h - spacing.vertical - size) / 2
            it.setBounds(x, y, x + size, y + size)
            it.setTint(currentTextColor)
            return
        }
        val special = key.command != Command.TYPE
        val size = when {
            !special -> font
            key.label.length > 1 -> minOf(scaled(17), baseFont)
            else -> baseFont
        }
        val myanmar = key.label.any { it in 'က'..'႟' || it in '\uA9E0'..'\uA9FF' || it in '\uAA60'..'\uAA7F' }
        val burmese = !special && smile == null && myanmar
        val english = !special && !myanmar && key.label.singleOrNull()?.isLetter() == true
        val top = when {
            smile != null -> {
                val side = minOf(context.dp(scaled(15)), w / 2, h * 32 / 100)
                val y = maxOf(spacing.top, (h - side) * 22 / 100)
                smile.setBounds((w - side) / 2, y, (w + side) / 2, y + side)
                y + side
            }
            else -> context.hintSpace(h, keyScale, hint != null || prefs.hints && !privateField && (burmese || english),
                english, spacing.vertical)
        }
        if (top > 0) hint?.let {
            // Even a short hint can contain a stack or kinzi above the nominal font ascent.
            ink.textSize = context.dp(scaled(10)).toFloat()
            ink.getTextBounds(it, 0, it.length, box)
            ink.textSize *= minOf(1f, w * 0.52f / box.width().coerceAtLeast(1),
                top.toFloat() / box.height().coerceAtLeast(1))
            ink.getTextBounds(it, 0, it.length, box)
            // Keep the top-right of the glyph inside the rounded corner.
            hintX = (w - spacing.right - context.dp(5) - box.right).toFloat()
            hintY = (spacing.top + context.dp(2) - box.top).toFloat()
        }
        paint.textSize = context.dp(size).toFloat()
        paint.getTextBounds(legend, 0, legend.length, box)
        val reference = when {
            burmese -> metrics.myanmar(key.label)
            english && top > 0 -> metrics.english
            else -> box
        }
        val fontCenter = (paint.ascent() + paint.descent()) * .5f
        val centered = english && top > 0
        val scale = if (centered) context.englishScale(h, top, reference, spacing.vertical, fontCenter)
            else context.heightScale(h, top, reference, spacing.vertical)
        val centerY = (if (centered) h else h + top) * .5f + spacing.centerOffset
        paint.textSize *= minOf(scale, context.widthScale(w, box))
        paint.getTextBounds(legend, 0, legend.length, box)
        centerX = w * .5f - box.exactCenterX()
        val fm = paint.fontMetrics
        baseline = when {
            smile != null && (key.label == "," || key.label == "၊") -> {
                // Center the pair using the comma's ink, leaving room below the descender.
                val gap = minOf((resources.displayMetrics.density * 4.5f * keyScale).roundToInt(), h * 115 / 1000)
                val pairHeight = smile.bounds.height() + gap + box.height()
                val y = spacing.top + (h - spacing.vertical - pairHeight) / 2
                smile.setBounds(smile.bounds.left, y, smile.bounds.right, y + smile.bounds.height())
                (smile.bounds.bottom + gap - box.top).toFloat()
            }
            centered -> centerY - fontCenter * scale
            burmese -> centerY - reference.exactCenterY() * scale
            smile != null || myanmar -> centerY - box.exactCenterY()
            else -> (centerY - (fm.ascent + fm.descent) * .5f)
                .coerceAtMost(h - spacing.bottom - context.dp(1) - box.bottom.toFloat())
        }
    }

    override fun onDraw(canvas: Canvas) {
        icon?.let {
            it.draw(canvas)
            return
        }
        smile?.draw(canvas)
        paint.color = currentTextColor
        canvas.drawText(legend, centerX, baseline, paint)
        if (height >= context.dp(38)) hint?.let { canvas.drawText(it, hintX, hintY, ink) }
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (smile != null && !retired) {
            info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                AccessibilityNodeInfo.ACTION_LONG_CLICK, "Emoji"))
        }
        if (key.numpadShortcut && !retired) {
            info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                AccessibilityNodeInfo.ACTION_LONG_CLICK, Layouts.numpadKey.name))
        }
        if (language && !retired) {
            info.addAction(AccessibilityNodeInfo.AccessibilityAction(
                AccessibilityNodeInfo.ACTION_LONG_CLICK, "Select keyboard"))
        }
        if (key.command == Command.SHIFT || space) {
            val state = when {
                space -> key.label
                key.locked -> "Locked"
                key.active -> "On"
                else -> "Off"
            }
            if (android.os.Build.VERSION.SDK_INT >= 30) info.stateDescription = state
            else info.contentDescription = key.name + ", " + state
        }
        key.choices.forEachIndexed { i, label ->
            info.addAction(AccessibilityNodeInfo.AccessibilityAction(ALTERNATE + i, if (label == "ရ်္") "ရေဖ" else label))
        }
    }

    override fun performAccessibilityAction(action: Int, args: Bundle?): Boolean {
        if (retired) return false
        key.choices.getOrNull(action - ALTERNATE)?.let { alternate ->
            target.feedback(true)
            target.accept(key, alternate)
            return true
        }
        return super.performAccessibilityAction(action, args)
    }

    private val repeat = object : Runnable {
        override fun run() {
            if (isPressed && isShown) {
                target.accept(key, repeating = true)
                if (isPressed && isShown) postDelayed(this, 68)
            }
        }
    }
    private val expand = Runnable {
        if (isPressed && isShown && held && !privateField && key.choices.size > 1) {
            expanded = true
            popup.show(this, key.choices, false, palette)
            popup.track(touchX, touchY, touchX - downX, touchY - downY)
        }
    }
    private val hold = Runnable {
        if (isPressed && isShown && swipeDirection == 0) {
            if (language) {
                held = true
                performLongClick()
                return@Runnable
            }
            if (key.numpadShortcut) {
                // Consume the press before replacing the keys.
                cancelTouch()
                performLongClick()
                return@Runnable
            }
            held = true
            target.feedback(true)
            if (!space && !privateField) {
                popup.show(this, key.choices.take(1), smile != null, palette)
                if (key.choices.size > 1) postDelayed(expand, delay)
            }
        }
    }

    fun cancelTouch() {
        languageMenu?.dismiss()
        clearTouch(fade = false)
    }

    private fun clearTouch(fade: Boolean) {
        removeCallbacks(hold)
        removeCallbacks(expand)
        removeCallbacks(repeat)
        isPressed = false
        if (fade) popup.release(this) else popup.dismiss(this)
        held = false
        swipeDirection = 0
        expanded = false
    }

    override fun onDetachedFromWindow() {
        cancelTouch()
        super.onDetachedFromWindow()
    }

    override fun performClick() = super.performClick()

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (retired) return false
        // A quick flick can cross the threshold only in the final event.
        if (space && isPressed && (event.actionMasked == MotionEvent.ACTION_MOVE ||
                event.actionMasked == MotionEvent.ACTION_UP)) {
            val dx = event.x - downX
            if (abs(event.y - downY) > maxOf(context.dp(22).toFloat(), abs(dx))) {
                cancelTouch()
                return true
            }
            if (!held && abs(dx) >= context.dp(34)) swipeDirection = if (dx > 0) 1 else -1
        }
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                cancelTouch()
                isPressed = true
                if (!privateField && key.command == Command.TYPE) {
                    popup.show(this, listOf(key.label), false, palette, tap = true)
                }
                downX = event.x
                downY = event.y
                touchX = downX
                touchY = downY
                origin = downX
                if (repeatOnHold) {
                    performClick()
                    if (isPressed) postDelayed(repeat, delay + 120)
                } else if (language) postDelayed(hold, ViewConfiguration.getLongPressTimeout().toLong())
                else if (space || key.numpadShortcut || smile != null || key.choices.isNotEmpty()) postDelayed(hold, delay)
            }
            MotionEvent.ACTION_MOVE -> {
                if (!isPressed) return true
                touchX = event.x
                touchY = event.y
                val dx = touchX - downX
                val dy = touchY - downY
                when {
                    language && held -> languageMenu?.track(event)
                    space && held -> {
                        val steps = ((touchX - origin) / context.dp(13)).toInt()
                        if (steps != 0) {
                            target.moveCursor(steps.coerceIn(-8, 8))
                            origin += steps * context.dp(13)
                        }
                    }
                    space -> return true
                    held && !space && !privateField -> {
                        if (event.y > height + context.dp(32) || event.y < -context.dp(184)) cancelTouch()
                        else if (expanded) popup.track(touchX, touchY, dx, dy)
                    }
                    abs(dy) > height * 1.4f -> cancelTouch()
                    !held && (event.x < -width / 2f || event.x > width * 1.5f ||
                        abs(dy) > height * 0.8f) -> cancelTouch()
                }
            }
            MotionEvent.ACTION_UP -> {
                if (!isPressed) return true
                val swipe = swipeDirection
                val long = held
                if (expanded) popup.track(event.x, event.y, event.x - downX, event.y - downY)
                val choice = if (expanded) popup.selected else 0
                clearTouch(fade = !long)
                when {
                    repeatOnHold -> Unit
                    long && language -> languageMenu?.release(event)
                    swipe != 0 -> if (target.languages.size > 1) target.switchLanguage(target.adjacentLanguage(previous = swipe > 0))
                    long && smile != null -> target.openEmoji()
                    long && !space -> target.accept(key, key.choices[choice])
                    !long -> performClick()
                }
            }
            MotionEvent.ACTION_CANCEL -> cancelTouch()
        }
        return true
    }

    companion object { private const val ALTERNATE = 0x01090000 }
}
