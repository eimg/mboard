package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.app.AlertDialog
import android.content.Context
import android.view.Gravity
import android.view.MotionEvent
import android.widget.LinearLayout
import android.widget.SeekBar
import org.eimg.mboard.R
import org.eimg.mboard.engine.Dimensions
import kotlin.math.abs
import kotlin.math.roundToInt

// Horizontal alignment is a percentage of the space left after sizing, so it
// survives changes to cutouts and window bounds. Lift is in dp.
internal data class DockPosition(val lift: Int = 0, val width: Int = 100, val alignment: Int = 50) {
    companion object {
        fun minimumPercent(available: Int, minimum: Int) =
            ((minimum * 20 + available - 1) / available.coerceAtLeast(1) * 5).coerceIn(50, 100)
    }

    fun pixels(available: Int, minimum: Int) =
        (available * maxOf(width, minimumPercent(available, minimum)) / 100f).roundToInt()
}

internal enum class Adjustment(val title: String, val caption: String, val my: Boolean?) {
    HEIGHT("Keyboard height", "Height", null),
    BURMESE("Burmese key label size", "မြန်မာ", true),
    ENGLISH("English key label size", "English", false);

    fun read(prefs: Prefs) = if (my == null) prefs.heightPercent else prefs.labelPercent(my)

    // Settings may be in a dialog or in landscape. Model a normal portrait
    // layout here. The IME supplies its measured key dimensions instead.
    fun portraitLimit(context: Context, prefs: Prefs): Int = with(context) {
        val language = my ?: return 150
        val cfg = resources.configuration
        val width = minOf(cfg.screenWidthDp, cfg.screenHeightDp)
        val height = maxOf(cfg.screenWidthDp, cfg.screenHeightDp)
        val rows = if (prefs.numbers) 6 else 5
        val size = Dimensions.forWindow(width, height, rows, prefs.heightPercent)
        val available = dp(width.coerceAtMost(Dimensions.MAX_TABLET_WIDTH))
        val keyWidth = (prefs.position(false).pixels(available, dp(300)) - 2 * dp(2)) / 10
        val content = if (Dimensions.tablet(width, height)) dp(size.row * rows) else dp(size.row) * rows
        val letters = LetterRows(this, language, prefs.numbers)
        val keyHeight = (content - letters.bottomHeight(content)) / letters.count
        labelLimit(language, size, keyWidth, keyHeight, prefs.hints, letters.spacing.vertical)
    }

    fun save(prefs: Prefs, value: Int) {
        if (my == null) prefs.heightPercent = value else prefs.setLabelPercent(my, value)
    }

    companion object {
        fun labels(my: Boolean) = if (my) BURMESE else ENGLISH
    }
}

@SuppressLint("ViewConstructor")
internal class Resize(context: Context, val setting: Adjustment, initial: Int, limit: Int,
    private val preview: (Int) -> Unit,
    placement: DockPosition? = null,
    finish: (Int?) -> Unit) : LinearLayout(context) {
    var position = placement
        private set
    private enum class Axis(val title: String) {
        HEIGHT("Height"), LIFT("Lift"), WIDTH("Width"), ALIGN("Align")
    }
    private var axis = Axis.HEIGHT
    private val tabs = mutableListOf<android.widget.Button>()
    private var selectedTab: Axis? = null
    private var minWidthPercent = 50
    private var maxLift = 80
    private var travel = 0
    private var origin: DockPosition? = null
    private var xStart = 0f
    private var yStart = 0f
    private var draft = initial
    private val slider = SeekBar(context)
    private val value = context.label("", 15f, context.colors.ink, true)

    private fun control(name: String, tap: () -> Unit) = context.action(name, false, tap).apply {
        setPadding(0, 0, 0, 0)
        minHeight = 0
        minimumHeight = 0
        // Single-line scrolling can center the caption outside a newly
        // measured button. Keep it within the actual track width instead.
        maxLines = 1
        ellipsize = android.text.TextUtils.TruncateAt.END
        textSize = 14f
    }

    init {
        orientation = VERTICAL
        setBackgroundColor(context.colors.base)
        setPadding(context.dp(8), if (placement == null) 0 else context.dp(6), context.dp(8), context.dp(8))
        if (placement != null) item(context.row().apply {
            for (mode in Axis.entries) {
                val tab = control(mode.title) { axis = mode; display() }
                tabs.add(tab)
                weighted(tab, gap = if (tabs.size == 1) 0 else 3, height = -1)
            }
        }, 0, height = context.dp(36))
        item(context.row().apply {
            gravity = Gravity.CENTER_VERTICAL
            if (placement == null) addView(context.label(setting.caption, 15f, context.colors.ink, true).apply {
                setPaddingRelative(context.dp(8), 0, 0, 0)
            })
            weighted(slider, height = -1)
            addView(value, context.dp(56), -2)
        }, 0, height = context.dp(36))
        item(context.row().apply {
            weighted(control("Cancel") { finish(null) }, height = -1)
            weighted(control("Reset") {
                draft = 100
                if (position != null) position = DockPosition()
                refresh()
            }, gap = 4, height = -1)
            weighted(control("Done") { finish(draft) }.apply {
                background = context.ripple(context.colors.accent, 24)
                setTextColor(context.colors.onAccent)
            }, gap = 4, height = -1)
        }, 0, height = context.dp(40))
        updateLimit(limit)
        slider.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onStartTrackingTouch(bar: SeekBar) = Unit
            override fun onStopTrackingTouch(bar: SeekBar) = Unit
            override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                if (!fromUser) return
                val next = minimum() + progress * 5
                when (axis) {
                    Axis.HEIGHT -> draft = next
                    Axis.LIFT -> position = position?.copy(lift = next)
                    Axis.WIDTH -> position = position?.copy(width = next)
                    Axis.ALIGN -> position = position?.copy(alignment = next)
                }
                refresh()
            }
        })
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (context.tabletWindow) {
            val inset = maxOf(context.dp(8), (MeasureSpec.getSize(widthMeasureSpec) - context.dp(720)) / 2)
            setPadding(inset, paddingTop, inset, paddingBottom)
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    fun updateLimit(limit: Int) {
        slider.max = (limit - 75) / 5
        slider.isEnabled = slider.max > 0
        display()
    }

    fun setSpace(available: Int, horizontal: Int, vertical: Int) {
        if (position == null || available <= 0) return
        val minimum = DockPosition.minimumPercent(available, context.dp(300))
        if (minimum == minWidthPercent && travel == horizontal && maxLift == vertical) return
        minWidthPercent = minimum
        travel = horizontal
        maxLift = vertical
        display()
    }

    fun drag(event: MotionEvent) {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                origin = position
                xStart = event.rawX
                yStart = event.rawY
            }
            MotionEvent.ACTION_MOVE -> {
                val start = origin ?: return
                val dx = event.rawX - xStart
                val dy = (yStart - event.rawY) / resources.displayMetrics.density
                val align = if (travel == 0 || dx == 0f) start.alignment else
                    (start.alignment / 5f + dx * 20 / travel).roundToInt().coerceIn(0, 20) * 5
                val lift = if (abs(dy) < 2.5f) start.lift else
                    ((minOf(start.lift, maxLift) + dy) / 5).roundToInt().coerceIn(0, maxLift / 5) * 5
                val next = start.copy(lift = lift, alignment = align)
                if (position != next) {
                    axis = if (travel > 0 && abs(dx) > abs(yStart - event.rawY))
                        Axis.ALIGN else Axis.LIFT
                    position = next
                    refresh()
                }
            }
            MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> {
                origin?.let { position = it; refresh() }
                origin = null
            }
            MotionEvent.ACTION_UP -> origin = null
        }
    }

    private fun minimum() = when (axis) {
        Axis.HEIGHT -> 75
        Axis.WIDTH -> minWidthPercent
        else -> 0
    }

    private fun display() {
        position?.let { p ->
            val (current, maximum) = when (axis) {
                Axis.HEIGHT -> draft to 150
                Axis.LIFT -> p.lift to maxLift
                Axis.WIDTH -> p.width to 100
                Axis.ALIGN -> p.alignment to 100
            }
            val minimum = minimum()
            slider.max = (maximum - minimum) / 5
            slider.isEnabled = slider.max > 0 && (axis != Axis.ALIGN || travel > 0)
            slider.progress = (current.coerceIn(minimum, maximum) - minimum) / 5
            val shown = minimum + slider.progress * 5
            value.text = when {
                axis == Axis.LIFT -> "$shown dp"
                axis == Axis.ALIGN && shown == 0 -> "Left"
                axis == Axis.ALIGN && shown == 100 -> "Right"
                else -> context.getString(R.string.size_percent, shown)
            }
            slider.contentDescription = "Keyboard ${axis.title.lowercase()} " + value.text
            if (axis != selectedTab) {
                selectedTab = axis
                val colors = context.colors
                tabs.forEachIndexed { index, tab ->
                    val selected = index == axis.ordinal
                    tab.isSelected = selected
                    tab.background = context.ripple(if (selected) colors.accent else colors.card, 18)
                    tab.setTextColor(if (selected) colors.onAccent else colors.ink)
                }
            }
            return
        }
        // Opening a short keyboard and tapping Done must preserve a larger preference.
        slider.progress = (draft - 75) / 5
        value.text = context.getString(R.string.size_percent, 75 + slider.progress * 5)
        slider.contentDescription = setting.title + " " + value.text
    }

    fun refresh() {
        display()
        preview(if (position == null) minOf(draft, 75 + slider.max * 5) else draft)
    }
}

internal fun Context.resizeDialog(prefs: Prefs, setting: Adjustment, saved: () -> Unit) {
    val panel = column().apply {
        setBackgroundColor(colors.base)
        setPadding(0, dp(6), 0, 0)
    }
    val samples = row()
    val dialog = AlertDialog.Builder(this).setView(panel).create()
    panel.item(Resize(this, setting, setting.read(prefs), setting.portraitLimit(this, prefs), preview = { draft ->
        val height = if (setting == Adjustment.HEIGHT) draft else prefs.heightPercent
        samples.removeAllViews()
        val keys = when (setting) {
            Adjustment.HEIGHT -> listOf("က", "ဋ္ဌ", "A", "b")
            Adjustment.BURMESE -> listOf("က", "မ", "ဋ္ဌ", "၂")
            Adjustment.ENGLISH -> listOf("A", "b", "g", "2")
        }
        for (key in keys) {
            val my = key.first() in 'က'..'႟'
            val percent = if (setting.my == my) draft else prefs.labelPercent(my)
            samples.weighted(label(key).apply {
                setSingleLine()
                includeFontPadding = false
                setAutoSizeTextTypeUniformWithConfiguration(10, (21 * percent + 50) / 100, 1,
                    android.util.TypedValue.COMPLEX_UNIT_DIP)
                gravity = Gravity.CENTER
                background = tile(colors.card, 9)
            }, gap = 5, height = dp(56 * height / 100))
        }
    }) { draft ->
        if (draft != null) {
            setting.save(prefs, draft)
            saved()
        }
        dialog.dismiss()
    }.apply { refresh() }, 0)
    samples.setPadding(dp(10), dp(6), dp(14), dp(12))
    panel.item(samples, 0)
    dialog.show()
}
