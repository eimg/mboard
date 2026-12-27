package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.widget.LinearLayout
import android.widget.ScrollView
import org.eimg.mboard.R
import org.eimg.mboard.handwriting.InkModel
import org.eimg.mboard.handwriting.InkReader
import org.eimg.mboard.handwriting.InkState

@SuppressLint("ViewConstructor")
internal class InkPanel(
    context: Context, private val model: InkModel, statusColor: Int, private val current: () -> Boolean,
    private val wide: () -> Boolean, private val insert: (String) -> Boolean, private val delete: (repeating: Boolean) -> Boolean,
    private val returnLabel: String, private val enter: () -> Unit,
    private val close: () -> Unit, private val refresh: () -> Unit
) : LinearLayout(context) {
    private val main = Handler(Looper.getMainLooper())
    private val actions = context.row()
    private val pad = InkPad(context, ::changed)
    private var enterButton: View? = null
    private val canEnter get() = !pad.drawing && pad.strokes.isEmpty()
    // Leave each icon at least 48 dp even on a 280 dp floating keyboard.
    private val spaceWeight = 1.5f
    private val listener: (InkState) -> Unit = { display(it) }
    private var reader: InkReader? = null
    private var screen = 0L
    private var revision = 0L
    private var running = false
    private var queued = false
    private var disposed = false
    private val read = Runnable { recognize() }
    private var repeatDelete: Runnable? = null

    private val status = context.label("", 15f, statusColor).apply {
        gravity = Gravity.CENTER
        accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val back = Tool("", "Back to keyboard", 0f, icon = R.drawable.ic_back) {
        if (!disposed) close()
    }
    var tools = listOf(back)
        private set

    init {
        orientation = VERTICAL
        // Keep a second pointer on the drawing surface, away from editing controls.
        isMotionEventSplittingEnabled = false
        setBackgroundColor(context.colors.base)
        setPadding(context.dp(6), 0, context.dp(6), context.dp(4))
    }

    fun begin() = model.observe(context, listener)

    private fun stopDeleting() {
        repeatDelete?.let { main.removeCallbacks(it) }
        repeatDelete = null
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        // Cancel before the button can defer clearing its pressed state on release.
        if (event.actionMasked != MotionEvent.ACTION_MOVE) stopDeleting()
        return super.dispatchTouchEvent(event)
    }

    fun dispose() {
        disposed = true
        model.forget(listener)
        reset()
    }

    private fun reset() {
        stopDeleting()
        running = false
        reader?.close()
        reader = null
        enterButton = null
        pad.clear()
    }

    private fun display(state: InkState) {
        if (disposed || !current()) return
        // The app can remove the model while this panel is still open.
        val token = ++screen
        fun live() = !disposed && current() && screen == token
        reset()
        removeAllViews()
        actions.removeAllViews()
        actions.orientation = HORIZONTAL
        orientation = VERTICAL
        if (state != InkState.READY) {
            message(context.getString(R.string.burmese_handwriting))
            addView(ScrollView(context).apply {
                isFillViewport = true
                addView(context.inkSetup(state, model, ::live).apply {
                    setPadding(context.dp(12), 0, context.dp(12), context.dp(6))
                })
            }, LayoutParams(-1, -1).apply { gravity = Gravity.CENTER_HORIZONTAL })
            return
        }
        reader = model.reader()
        addView(pad, LayoutParams(-1, 0, 1f))
        item(actions.apply {
            fun icon(id: Int, name: String, tap: () -> Unit) {
                weighted(context.iconButton(id, name, context.colors.ink) {
                    if (live()) tap()
                }, height = -1)
            }
            icon(R.drawable.ic_undo, "Undo stroke") { pad.undo() }
            icon(R.drawable.ic_trash, "Clear handwriting") { pad.clear() }
            weighted(context.action("Space") {
                if (live()) insert(" ")
            }.apply {
                contentDescription = "Space"
                setPadding(0, 0, 0, 0)
                minimumHeight = 0
                isSoundEffectsEnabled = false
                background = context.ripple(context.colors.card, 12)
                setTextColor(context.colors.ink)
            }, spaceWeight, height = -1)
            fun submit() {
                if (live() && canEnter) enter()
            }
            val key = if (returnLabel == "↵") {
                context.iconButton(R.drawable.ic_return, "Return", tap = ::submit)
            } else context.action(returnLabel, tap = ::submit).apply {
                contentDescription = returnLabel
                setPadding(0, 0, 0, 0)
                isSoundEffectsEnabled = false
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                setAutoSizeTextTypeUniformWithConfiguration(10, 15, 1, android.util.TypedValue.COMPLEX_UNIT_DIP)
            }
            key.background = context.ripple(context.colors.soft, 12)
            enterButton = key
            weighted(key, height = -1)
            fun backspace(repeating: Boolean = false) {
                if (pad.drawing || pad.strokes.isNotEmpty()) pad.undo()
                else if (!delete(repeating)) stopDeleting()
            }
            val button = context.iconButton(R.drawable.ic_delete, "Backspace", context.colors.ink) {
                if (live()) backspace()
            }
            val repeat = object : Runnable {
                override fun run() {
                    if (repeatDelete !== this || !button.isPressed || !live()) return
                    backspace(repeating = true)
                    if (repeatDelete === this) main.postDelayed(this, 68)
                }
            }
            button.setOnLongClickListener {
                if (!live()) return@setOnLongClickListener false
                stopDeleting()
                if (button.isPressed) {
                    repeatDelete = repeat
                    repeat.run()
                } else backspace()
                true
            }
            weighted(button, height = -1)
        }, 2, height = context.dp(48))
        changed()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // Reflow without replacing the pad, its reader, or any active candidates.
        val side = reader != null && wide() &&
            MeasureSpec.getSize(heightMeasureSpec) - paddingBottom >= context.dp(48) * actions.childCount
        if (reader != null && side != (orientation == HORIZONTAL)) {
            orientation = if (side) HORIZONTAL else VERTICAL
            actions.orientation = if (side) VERTICAL else HORIZONTAL
            (pad.layoutParams as LayoutParams).apply {
                width = if (side) 0 else -1
                height = if (side) -1 else 0
            }
            (actions.layoutParams as LayoutParams).apply {
                width = if (side) context.dp(100) else -1
                height = if (side) -1 else context.dp(48)
                marginStart = if (side) context.dp(8) else 0
                topMargin = if (side) 0 else context.dp(2)
                resolveLayoutDirection(layoutDirection)
            }
            for (i in 0 until actions.childCount) {
                val button = actions.getChildAt(i)
                val space = button is android.widget.Button && button !== enterButton
                (button.layoutParams as LayoutParams).apply {
                    width = if (side) -1 else 0
                    height = if (side) 0 else -1
                    weight = if (!side && space) spaceWeight else 1f
                }
            }
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun message(text: String) {
        if (status.text != text) status.text = text
        if (tools.lastOrNull()?.content === status) return
        tools = listOf(back, Tool("", content = status))
        refresh()
    }

    private fun changed() {
        revision++
        main.removeCallbacks(read)
        queued = false
        if (disposed || reader == null) return
        enterButton?.apply {
            isEnabled = canEnter
            alpha = if (isEnabled) 1f else .45f
        }
        message(context.getString(R.string.burmese_handwriting))
        if (!pad.drawing && pad.strokes.isNotEmpty()) main.postDelayed(read, 350)
    }

    private fun recognize() {
        val engine = reader ?: return
        if (!current() || disposed || pad.drawing || pad.strokes.isEmpty()) return
        if (running) {
            queued = true
            return
        }
        running = true
        val token = revision
        engine.read(pad.strokes.toList(), pad.areaWidth, pad.areaHeight) { words ->
            if (disposed || reader !== engine || !current()) return@read
            running = false
            if (queued) {
                queued = false
                recognize()
                return@read
            }
            if (revision != token) return@read
            if (words.isNullOrEmpty()) {
                message(if (words == null) "ဖတ်မရပါ။ ပြန်ရေးကြည့်ပါ။" else "စာမတွေ့ပါ။ ပြန်ရေးကြည့်ပါ။")
                return@read
            }
            val order = if (words.size == 3) listOf(words[1], words[0], words[2]) else words
            tools = listOf(back) + order.map { word ->
                Tool(word) {
                    if (current() && revision == token && !disposed) {
                        val ok = insert(word)
                        pad.clear()
                        if (!ok && current()) message("စာဝင်မဝင် စစ်ကြည့်ပါ။")
                    }
                }
            }
            refresh()
        }
    }
}
