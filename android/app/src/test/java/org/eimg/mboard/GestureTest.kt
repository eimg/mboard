package org.eimg.mboard

import android.app.Activity
import android.app.Instrumentation
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.MotionEvent.*
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inspector.WindowInspector
import android.widget.FrameLayout
import android.widget.ListView
import org.eimg.mboard.engine.*
import org.eimg.mboard.ui.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@LooperMode(LooperMode.Mode.PAUSED)
@Config(qualifiers = "w360dp-h760dp-mdpi")
class GestureTest {
    private val activity by lazy { Robolectric.buildActivity(Activity::class.java).setup().get() }
    private val text = mutableListOf<String>()
    private var language = TypingLanguage.Burmese
    private var cursor = 0
    private lateinit var popup: KeyPopup
    private val visible get() = popup.choices
    private val index get() = popup.selected
    private var emoji = 0
    private var ticks = 0
    private val listener = object : TouchTarget {
        override fun accept(key: Key, alternate: String?, repeating: Boolean) { text.add(alternate ?: key.label) }
        override val languages = listOf(TypingLanguage.Burmese, TypingLanguage.English, TypingLanguage(true, RegionalLanguage.SHAN))
        override val currentLanguage get() = language
        override fun switchLanguage(destination: TypingLanguage) { language = destination }
        override fun moveCursor(steps: Int) { cursor += steps }
        override fun openEmoji() { emoji++ }
        override fun feedback(alternate: Boolean) { ticks++ }
    }

    private val choice = Key("က", listOf("၌", "က္က", "က္ခ"))
    private val space = Key("မြန်မာ", command = Command.SPACE)
    private fun key(value: Key, secret: Boolean = false, target: TouchTarget = listener,
                    boardWidth: Int = 360, left: Int = 0, top: Int = 150): KeyCap {
        popup = KeyPopup(activity)
        val cap = KeyCap(activity, value, target, Prefs(activity), secret, light, 20, popup,
            KeyMetrics(activity, 20))
        val root = FrameLayout(activity)
        root.addView(cap, FrameLayout.LayoutParams(boardWidth / 10, 44).apply { leftMargin = left; topMargin = top })
        root.addView(popup, -1, -1)
        activity.setContentView(root, FrameLayout.LayoutParams(boardWidth, 264))
        root.measure(View.MeasureSpec.makeMeasureSpec(boardWidth, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(264, View.MeasureSpec.EXACTLY))
        root.layout(0, 0, boardWidth, 264)
        return cap
    }
    private fun waitFor(ms: Long) = shadowOf(Looper.getMainLooper()).idleFor(ms, TimeUnit.MILLISECONDS)
    private fun KeyCap.touch(action: Int, x: Int = 28, y: Int = 24) {
        val now = SystemClock.uptimeMillis()
        val event = MotionEvent.obtain(now, now, action, x.toFloat(), y.toFloat(), 0)
        try { assertTrue(dispatchTouchEvent(event)) } finally { event.recycle() }
    }

    @Test fun globeHoldAndCancellationNeverTriggerALanguageTap() {
        val globe = key(Key("Switch to English", command = Command.LANGUAGE))
        val timeout = android.view.ViewConfiguration.getLongPressTimeout().toLong() + 10
        val node = globe.createAccessibilityNodeInfo()
        assertTrue(node.actionList.any { it.id == AccessibilityNodeInfo.ACTION_LONG_CLICK &&
            it.label == "Select keyboard" })
        var opens = 0
        globe.setOnLongClickListener { opens++; true }
        globe.touch(ACTION_DOWN)
        globe.touch(ACTION_CANCEL)
        waitFor(timeout)
        assertEquals(0, opens)
        globe.touch(ACTION_DOWN)
        waitFor(timeout)
        globe.touch(ACTION_UP)
        assertEquals(1, opens)
        assertTrue(text.isEmpty())
        globe.touch(ACTION_DOWN)
        globe.touch(ACTION_UP)
        waitFor(timeout)
        assertEquals(listOf("Switch to English"), text)
        assertEquals(1, opens)
    }

    @Test
    @Config(qualifiers = "w360dp-h260dp-mdpi", fontScale = 1.5f)
    fun heldGlobeCanDragToTheFirstRowInsideAShortWindow() {
        // Directly dispatched events bypass the system transition into touch mode.
        Instrumentation().setInTouchMode(true)
        val target = object : TouchTarget by listener {
            override val languages = listOf(TypingLanguage.Burmese, TypingLanguage.English) +
                RegionalLanguage.entries.map { TypingLanguage(true, it) }
        }
        val globe = key(Key("Switch to English", command = Command.LANGUAGE), target = target)
        val windows = WindowInspector.getGlobalWindowViews().toSet()
        val origin = IntArray(2)
        globe.getLocationOnScreen(origin)
        val down = SystemClock.uptimeMillis()
        fun send(action: Int, x: Int, y: Int) {
            val event = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, x.toFloat(), y.toFloat(), 0)
            event.offsetLocation(-origin[0].toFloat(), -origin[1].toFloat())
            try { assertTrue(globe.dispatchTouchEvent(event)) } finally { event.recycle() }
        }
        send(ACTION_DOWN, origin[0] + 18, origin[1] + 22)
        waitFor(android.view.ViewConfiguration.getLongPressTimeout().toLong() + 100)
        val window = WindowInspector.getGlobalWindowViews().single { it !in windows }
        val list = window.descendants().filterIsInstance<ListView>().single()
        val location = IntArray(2)
        list.getLocationOnScreen(location)
        val start = IntArray(2)
        globe.rootView.getLocationOnScreen(start)
        assertTrue(location[1] >= start[1])
        assertTrue("Menu must fit above the globe", list.height <= origin[1] - start[1])
        assertTrue("The first choice should require edge scrolling", list.firstVisiblePosition > 0)
        val x = location[0] + list.width / 2
        val y = location[1] + 5
        send(ACTION_MOVE, x, y)
        waitFor(1_000)
        assertEquals(target.languages.last().title, list.getChildAt(0).contentDescription)
        send(ACTION_UP, x, y)
        assertEquals(target.languages.last(), language)
        assertTrue(text.isEmpty())
    }

    @Test fun expandedBurmeseMenusSelectStacksAndHiddenDigits() {
        val layout = Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), false, "Next",
            paliSanskrit = true, regional = RegionalLanguage.TA_ANG)
        val taAng = key(layout.rows()[1][8])
        taAng.touch(ACTION_DOWN)
        waitFor(210)
        assertEquals(listOf("သ"), visible)
        taAng.touch(ACTION_UP)
        assertEquals("သ", text.last())
        val vowel = key(layout.rows()[0][3])
        vowel.touch(ACTION_DOWN)
        vowel.touch(ACTION_UP)
        assertEquals("ဴ", text.last())
        vowel.touch(ACTION_DOWN)
        waitFor(210)
        vowel.touch(ACTION_UP)
        assertEquals("ုံ", text.last())
        for ((label, expected, x) in listOf(Triple("မ", "မ္ဖ", 125), Triple("ဝ", "၂", 125),
                Triple("တ", "တွ", 175), Triple("န", "န္ထ", 175), Triple("ႎ", "ဿ", 75))) {
            val letter = layout.rows().flatten().single { it.label == label }
            val cap = key(letter)
            cap.touch(ACTION_DOWN)
            waitFor(210)
            assertEquals(listOf(letter.choices.first()), visible)
            waitFor(210)
            assertEquals(letter.choices, visible)
            cap.touch(ACTION_MOVE, x)
            cap.touch(ACTION_UP, x)
            assertEquals(expected, text.last())
        }
    }

    @Test fun monPunctuationOnNarrowBoards() {
        val layout = Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), false, "Next", regional = RegionalLanguage.MON)
        val ra = key(layout.rows().last().single { it.label == "ရ" }, boardWidth = 320, left = 228)
        ra.touch(ACTION_DOWN)
        waitFor(690)
        ra.touch(ACTION_UP)
        assertEquals("။", text.last())
        ra.touch(ACTION_DOWN)
        waitFor(690)
        ra.touch(ACTION_MOVE, 20 - ra.left, -18)
        ra.touch(ACTION_UP, 20 - ra.left, -18)
        assertEquals("၊", text.last())
    }

    @Test fun quickTapHoldSlideAndCancellation() {
        val cap = key(choice)
        cap.touch(ACTION_DOWN)
        assertEquals(listOf("က"), visible)
        cap.touch(ACTION_UP)
        assertEquals(listOf("က"), text)
        cap.touch(ACTION_DOWN)
        waitFor(209)
        assertEquals(listOf("က"), visible)
        waitFor(1)
        assertEquals(listOf("၌"), visible)
        cap.touch(ACTION_UP)
        assertEquals("၌", text.last())
        cap.touch(ACTION_DOWN)
        waitFor(690)
        assertEquals(choice.choices, visible)
        cap.touch(ACTION_MOVE, 125)
        assertEquals(2, index)
        cap.touch(ACTION_UP, 125)
        assertEquals("က္ခ", text.last())
        assertTrue(visible.isEmpty())
        cap.touch(ACTION_DOWN)
        waitFor(700)
        cap.touch(ACTION_CANCEL)
        assertTrue(visible.isEmpty())
        cap.touch(ACTION_UP)
        cap.touch(ACTION_DOWN)
        cap.touch(ACTION_MOVE, 10, 180)
        cap.touch(ACTION_UP)
        assertEquals(3, text.size)
        assertEquals(3, ticks)
    }

    @Test fun overlappingTapsShareOnePreviewWithoutDroppingEitherLetter() {
        val first = key(Key("A"))
        val second = KeyCap(activity, Key("B"), listener, Prefs(activity), false, light, 20,
            popup, KeyMetrics(activity, 20))
        (first.parent as FrameLayout).addView(second, 36, 44)
        second.layout(36, 150, 72, 194)
        first.touch(ACTION_DOWN)
        second.touch(ACTION_DOWN)
        first.touch(ACTION_UP)
        assertEquals(listOf("B"), visible)
        second.updateLetter(Key("b"))
        assertEquals(listOf("b"), visible)
        second.touch(ACTION_UP)
        assertEquals(listOf("A", "b"), text)
        first.touch(ACTION_DOWN)
        waitFor(150)
        assertEquals(listOf("A"), visible)
        first.touch(ACTION_CANCEL)
        assertTrue(visible.isEmpty())
    }

    @Test fun englishToneSlidesKeepPreviousTargetsAndShortHolds() {
        val strips = mapOf(
            "a" to listOf("ă", "à", "á", "ā", "ä", "â", "ã"),
            "i" to listOf("ī", "í", "ì", "ï", "î"),
            "o" to listOf("ø̀", "ǿ", "ö", "ò", "ō", "ó", "ô", "ø", "õ"),
            "u" to listOf("ū", "ŭ", "ù", "ú", "ü", "û")
        )
        for (width in listOf(320, 360, 390, 430)) for (numbers in listOf(false, true)) {
            val shift = if (numbers) Shift.ONCE else Shift.OFF
            val layout = Layout(false, Layer.LETTERS, shift, FieldRules(), numbers, "Next")
            val keys = layout.rows().flatten().associateBy { it.label.lowercase() }
            for ((label, targets) in strips) {
                val value = keys.getValue(label)
                val left = if (label == "a") width / 20 else width * "qwertyuiop".indexOf(label) / 10
                val cap = key(value, boardWidth = width, left = left, top = if (numbers) 84 else 40)
                cap.touch(ACTION_DOWN, cap.width / 2)
                waitFor(690)
                cap.touch(ACTION_UP, cap.width / 2)
                assertEquals(value.choices.first(), text.last())

                // Reuse the centers of the old strip, including both Rawang targets.
                val old = targets.filterNot { it in "āīōū" }
                val unit = minOf((width - 4) / old.size, (cap.width + 14).coerceAtLeast(50))
                val origin = (cap.width / 2 - unit * old.indexOf(value.choices.first().lowercase()) - unit / 2 + left)
                    .coerceIn(2, width - 2 - old.size * unit)
                val extendsLeft = label == "u" || label == "i"
                val cell = if (extendsLeft) unit.toFloat() else unit * old.size.toFloat() / targets.size
                assertTrue(cell >= cap.width)
                val start = origin - left - if (extendsLeft) unit else 0
                for ((values, x0, step) in listOf(Triple(old, origin - left, unit.toFloat()), Triple(targets, start, cell))) {
                    for ((i, target) in values.withIndex()) {
                        val expected = if (shift == Shift.OFF) target else target.uppercase()
                        val x = x0 + ((i + 0.5f) * step).toInt()
                        cap.touch(ACTION_DOWN, cap.width / 2)
                        waitFor(690)
                        cap.touch(ACTION_MOVE, x, -18)
                        assertEquals("$label at $width dp", expected, visible[index])
                        cap.touch(ACTION_UP, x, -18)
                        assertEquals(expected, text.last())
                    }
                }
            }
        }
    }

    @Test fun topRowSlidesKeepDigitsOnTheRight() {
        val rows = Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), false, "Next", paliSanskrit = true).rows()
        for (col in listOf(6, 7)) {
            val value = rows[0][col]
            val cap = key(value)
            cap.offsetLeftAndRight(col * 36)
            cap.offsetTopAndBottom(40 - cap.top)
            cap.touch(ACTION_DOWN)
            waitFor(690)
            assertEquals(0, index)
            if (value.label == "ရ") assertEquals("ရ်္", keyFace(visible[4]))
            cap.touch(ACTION_MOVE, 356 - cap.left, -18)
            assertEquals(value.choices.lastIndex, index)
            cap.touch(ACTION_UP, 356 - cap.left, -18)
        }
        assertEquals(listOf("၇", "၈"), text)
    }

    @Test fun paOTopRowSlidesAndCommaEmojiShortcut() {
        val rows = Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), false, "Next",
            paliSanskrit = true, regional = RegionalLanguage.PA_O).rows()
        for ((col, expected) in listOf(6 to "့ႏ", 7 to "ုဲ")) {
            val cap = key(rows.first()[col])
            cap.offsetLeftAndRight(col * 36)
            cap.offsetTopAndBottom(40 - cap.top)
            cap.touch(ACTION_DOWN)
            waitFor(460)
            val width = minOf(50, 356 / visible.size)
            val x = 358 - width * 3 / 2 - cap.left
            cap.touch(ACTION_MOVE, x, -18)
            assertEquals(expected, visible[index])
            cap.touch(ACTION_UP, x, -18)
            assertEquals(expected, text.last())
        }
        val comma = key(rows.last().single { it.label == "၊" })
        comma.touch(ACTION_DOWN)
        waitFor(460)
        comma.touch(ACTION_UP)
        assertEquals(1, emoji)
        assertEquals(listOf("့ႏ", "ုဲ"), text)
    }

    @Test fun slideUpToSecondRowAndCancelOnResize() {
        val layout = Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), false, "Next")
        val cap = key(layout.rows().flatten().single { it.label == "န" })
        cap.touch(ACTION_DOWN)
        waitFor(350)
        cap.touch(ACTION_MOVE, 75, -74)
        waitFor(340)
        assertEquals(4, index)
        cap.touch(ACTION_UP, 75, -74)
        assertEquals(listOf("န္ဓ"), text)
        cap.touch(ACTION_DOWN)
        waitFor(690)
        popup.layout(0, 0, 320, 248)
        assertTrue(visible.isEmpty())
        cap.touch(ACTION_UP)
        assertEquals(1, text.size)
    }

    @Test fun quickSwipeHeldMovementAndVerticalDriftAreDistinct() {
        val cap = key(space)
        cap.touch(ACTION_DOWN)
        assertTrue(visible.isEmpty())
        cap.touch(ACTION_MOVE, 70)
        cap.touch(ACTION_UP, 70)
        assertEquals(RegionalLanguage.SHAN, language.regional)
        // A fast reverse flick may only reach the threshold at lift.
        cap.touch(ACTION_DOWN)
        cap.touch(ACTION_MOVE, 9)
        cap.touch(ACTION_UP, -20)
        assertEquals(TypingLanguage.Burmese, language)
        cap.touch(ACTION_DOWN)
        waitFor(350)
        cap.touch(ACTION_MOVE, 68)
        cap.touch(ACTION_MOVE, 55)
        cap.touch(ACTION_UP)
        assertEquals(3, cursor)
        assertTrue(text.isEmpty())
        cap.touch(ACTION_DOWN)
        cap.touch(ACTION_MOVE, 32, -30)
        cap.touch(ACTION_UP)
        assertEquals(TypingLanguage.Burmese, language)
        assertTrue(text.isEmpty())

        val single = key(space, target = object : TouchTarget by listener {
            override val languages = listOf(TypingLanguage.Burmese)
            override fun switchLanguage(destination: TypingLanguage) = error("No other layout is enabled")
        })
        single.touch(ACTION_DOWN)
        single.touch(ACTION_UP, 70)
        assertTrue(text.isEmpty())
    }

    @Test fun repeatStopsWhenDetachedAndCancelLeavesNoRunnable() {
        val cap = key(Key("⌫", command = Command.DELETE))
        cap.touch(ACTION_DOWN)
        assertEquals(1, text.size)
        waitFor(600)
        assertTrue(text.size >= 3)
        activity.setContentView(View(activity))
        val n = text.size
        waitFor(500)
        assertEquals(n, text.size)
        val key = key(choice)
        key.touch(ACTION_DOWN)
        key.cancelTouch()
        waitFor(900)
        assertTrue(visible.isEmpty())
        assertEquals(n, text.size)
    }

    @Test fun accessibleChoicesRemainAvailableWithoutVisualPasswordPreview() {
        val cap = key(choice, secret = true)
        cap.touch(ACTION_DOWN)
        assertTrue(visible.isEmpty())
        waitFor(800)
        assertTrue(visible.isEmpty())
        cap.touch(ACTION_CANCEL)
        val node = cap.createAccessibilityNodeInfo()
        val action = node.actionList.first { it.label == "က္ခ" }
        assertTrue(cap.performAccessibilityAction(action.id, null))
        assertEquals(listOf("က္ခ"), text)
        assertTrue(cap.performAccessibilityAction(AccessibilityNodeInfo.ACTION_CLICK, null))
        assertEquals("က", text.last())
    }
}
