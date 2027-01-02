package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.os.Build
import android.view.MotionEvent
import android.view.View
import com.google.mlkit.vision.digitalink.common.Point
import com.google.mlkit.vision.digitalink.recognition.Ink

/** Keep both axes in dp so wide keyboards don't stretch a handwritten word. */
@SuppressLint("ViewConstructor")
internal class InkPad(context: Context, private val changed: () -> Unit) : View(context) {
    private val density = resources.displayMetrics.density
    // Do not rewrite samples that are in use by a recognizer. Keep new points
    // and the writing area in the same coordinates when the pad shrinks.
    private var inkScale = 1f
    private var inkRight = 0f
    private var inkBottom = 0f
    val areaWidth get() = width / density / inkScale
    val areaHeight get() = height / density / inkScale
    private val lines = mutableListOf<Ink.Stroke>()
    val strokes: List<Ink.Stroke> get() = lines
    private var pointer = -1
    val drawing get() = pointer != -1
    private val current = mutableListOf<Ink.Point>()
    private val path = Path()
    private val pen = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = context.colors.ink
        strokeWidth = 3f
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        style = Paint.Style.STROKE
    }
    private val guide = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = context.colors.line
        strokeWidth = 1f
        pathEffect = DashPathEffect(floatArrayOf(5f, 5f), 0f)
    }
    private val hint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = context.colors.placeholder()
        textAlign = Paint.Align.CENTER
        textSize = 16f
    }

    init {
        background = context.tile(context.colors.card, 16)
        clipToOutline = true
        contentDescription = "Write here with a finger or stylus"
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && h > 0) {
            inkScale = minOf(1f, w / density / maxOf(1f, inkRight), h / density / maxOf(1f, inkBottom))
        }
    }

    override fun onDraw(canvas: Canvas) {
        canvas.scale(density, density)
        val baseline = height / density * .72f
        canvas.drawLine(12f, baseline, width / density - 12f, baseline, guide)
        canvas.scale(inkScale, inkScale)
        if (lines.isEmpty() && !drawing)
            canvas.drawText("ဒီမှာ ရေးပါ", areaWidth / 2, areaHeight / 2 + 3f, hint)
        fun draw(points: List<Point>) {
            if (points.isEmpty()) return
            canvas.drawPoint(points.first().x, points.first().y, pen)
            path.rewind()
            path.moveTo(points.first().x, points.first().y)
            for (point in points) path.lineTo(point.x, point.y)
            canvas.drawPath(path, pen)
        }
        for (stroke in lines) draw(stroke.pointsInGlobalCoordinates)
        draw(current)
    }

    @SuppressLint("ClickableViewAccessibility") // Stroke capture, no click action.
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            if (lines.size >= MAX_STROKES) return true
            parent?.requestDisallowInterceptTouchEvent(true)
            pointer = event.getPointerId(0)
            current.clear()
            changed()
        }
        if (!drawing) return true
        val index = event.findPointerIndex(pointer)
        if (index < 0 || event.actionMasked == MotionEvent.ACTION_CANCEL) {
            end(false)
            return true
        }
        fun point(x: Float, y: Float, time: Long) {
            if (current.size >= 1536) return
            val px = x.coerceIn(0f, width.toFloat()) / density / inkScale
            val py = y.coerceIn(0f, height.toFloat()) / density / inkScale
            inkRight = maxOf(inkRight, px)
            inkBottom = maxOf(inkBottom, py)
            current.add(Ink.Point.create(px, py, time))
        }
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                for (i in 0 until event.historySize)
                    point(event.getHistoricalX(index, i), event.getHistoricalY(index, i), event.getHistoricalEventTime(i))
                point(event.getX(index), event.getY(index), event.eventTime)
                invalidate()
            }
            MotionEvent.ACTION_POINTER_UP, MotionEvent.ACTION_UP -> if (event.actionIndex == index) {
                point(event.getX(index), event.getY(index), event.eventTime)
                end(Build.VERSION.SDK_INT < 33 || event.flags and MotionEvent.FLAG_CANCELED == 0)
            }
        }
        return true
    }

    private fun end(commit: Boolean) {
        pointer = -1
        parent?.requestDisallowInterceptTouchEvent(false)
        if (commit && current.isNotEmpty())
            lines.add(Ink.Stroke.builder().apply { current.forEach(::addPoint) }.build())
        current.clear()
        if (lines.isEmpty()) {
            inkScale = 1f
            inkRight = 0f
            inkBottom = 0f
        }
        path.rewind()
        invalidate()
        changed()
    }

    fun undo() {
        if (!drawing) lines.removeLastOrNull()
        end(false)
    }

    fun clear() {
        lines.clear()
        end(false)
    }

    companion object { const val MAX_STROKES = 64 }
}
