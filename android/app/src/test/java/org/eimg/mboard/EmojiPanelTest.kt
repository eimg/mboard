package org.eimg.mboard

import android.app.Activity
import android.os.Looper
import android.view.View
import android.widget.GridView
import android.widget.TextView
import org.eimg.mboard.engine.Emoji
import org.eimg.mboard.ui.EmojiPanel
import org.eimg.mboard.ui.Prefs
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.GraphicsMode
import org.robolectric.annotation.LooperMode
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@LooperMode(LooperMode.Mode.PAUSED)
class EmojiPanelTest {
    private val app by lazy { Robolectric.buildActivity(Activity::class.java).setup().get() }
    private var closed = 0
    private var deletes = 0
    private val ticks = mutableListOf<Boolean>()
    private val inserted = mutableListOf<String>()
    private val prefs by lazy { Prefs(app) }

    private fun open(): EmojiPanel {
        val panel = EmojiPanel(app, prefs, false, 620, { inserted.add(it) }, { closed++ }, { ticks.add(it) }, { deletes++; true })
        app.setContentView(panel)
        return panel
    }

    private fun EmojiPanel.awaitButton(key: String): View {
        val timeout = System.nanoTime() + TimeUnit.SECONDS.toNanos(30)
        do {
            shadowOf(Looper.getMainLooper()).idle()
            descendants().firstOrNull { it.contentDescription == key && it.isShown && it.isClickable }?.let { return it }
            Thread.sleep(10)
        } while (System.nanoTime() < timeout)
        error("Button $key unavailable")
    }

    @Test fun gridDeletesFromEditorButSearchAndRetiredKeysNeverDo() {
        val panel = open()
        val gridDelete = panel.awaitButton("Delete")
        gridDelete.performClick()
        assertEquals(1, deletes)
        panel.awaitButton("Search emoji").performClick()
        gridDelete.performClick()
        panel.awaitButton("a").performClick()
        val queryDelete = panel.awaitButton("Delete")
        queryDelete.performClick()
        panel.awaitButton("Clear emoji search")
        panel.awaitButton("Back to emoji").performClick()
        queryDelete.performClick()
        val newDelete = panel.awaitButton("Delete")
        panel.dispose()
        newDelete.performClick()
        assertEquals(1, deletes)
    }

    @Test fun numpadSearchKeepsInputAndDeleteInsideTheQuery() {
        val panel = open()
        panel.awaitButton("Search emoji").performClick()
        for (key in listOf("Symbols", "More symbols", "First symbols", "Show numpad",
                "1", "00", "Delete", "Use Myanmar digits", "၂", "ကျပ်", "Symbols", "Letters")) {
            panel.awaitButton(key).performClick()
        }
        panel.awaitButton("Clear emoji search, 10၂ကျပ်")
        assertTrue(prefs.myanmarDigits)
        assertTrue(inserted.isEmpty())
        assertEquals(0, deletes)
        panel.dispose()
    }

    @Test fun nativeSearchDoesNotLeakIntoTheEditorAndHonorsRecents() {
        val panel = open()
        panel.awaitButton("Search emoji").performClick()
        for (c in "heart") panel.awaitButton(c.toString()).performClick()
        val heart = panel.awaitButton("red heart") as TextView
        assertTrue(inserted.isEmpty())
        assertEquals("❤️", heart.text.toString())
        heart.performClick()
        assertEquals(1, closed)
        assertEquals(listOf("❤️"), inserted)
        assertEquals("❤️", prefs.data.getString("recents", null))
        panel.dispose()
        prefs.set("rememberEmoji", false)
        val second = open()
        second.awaitButton("Search emoji").performClick()
        for (c in "thanks") second.awaitButton(c.toString()).performClick()
        second.awaitButton("folded hands").performLongClick()
        assertEquals(1, closed)
        val variants = second.descendants().filterIsInstance<GridView>().single()
        val tone = (0 until variants.count).first { (variants.getItemAtPosition(it) as Emoji).glyph == "🙏🏽" }
        val cell = variants.adapter.getView(tone, null, variants)
        variants.performItemClick(cell, tone, variants.getItemIdAtPosition(tone))
        assertEquals(2, closed)
        assertEquals("❤️", prefs.data.getString("recents", null))
        assertEquals(listOf("❤️", "🙏🏽"), inserted)
        second.dispose()
    }
}
