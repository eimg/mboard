package org.eimg.mboard

import android.view.inputmethod.*
import org.eimg.mboard.editor.AndroidEditor
import org.eimg.mboard.engine.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.util.Random

@RunWith(RobolectricTestRunner::class)
@org.robolectric.annotation.Config(sdk = [26, 35])
class ConnectionStressTest {
    private class Host : InputConnectionWrapper(null, false) {
        var reads = 0
        var writes = 0
        var marked = 0
        var finishes = 0
        var release = true
        var selected = 0
        var onSelect = {}
        var onRead = {}
        var onBatch = {}
        var onWrite = {}
        override fun beginBatchEdit(): Boolean { onBatch(); return true }
        override fun endBatchEdit() = true
        override fun setSelection(start: Int, end: Int): Boolean {
            selected++
            onSelect()
            return true
        }
        override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText {
            reads++
            onRead()
            return SurroundingText("A😀က", if (selected == 0) 4 else 3, 4, 0)
        }
        override fun getExtractedText(request: ExtractedTextRequest?, flags: Int): ExtractedText? {
            reads++
            onRead()
            return ExtractedText().apply {
                text = "A😀က"
                selectionStart = if (selected == 0) 4 else 3
                selectionEnd = 4
                partialStartOffset = -1
            }
        }
        override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
            writes++
            onWrite()
            return true
        }
        override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean {
            marked++
            return true
        }
        override fun finishComposingText(): Boolean { finishes++; return release }
        override fun performEditorAction(editorAction: Int): Boolean = error("Unexpected submit")
    }

    @Test fun reentrantPrivateRestartDiscardsOldText() {
        val first = Host()
        var active = first
        val port = AndroidEditor({ active }) {}
        port.restart(true)
        first.onRead = { active = Host(); port.restart(false) }
        check(port.read(64) == null)
        check(port.read(64) == null)
        check(active.reads == 0)
    }

    @Test fun unreleasedCompositionRemainsQuarantinedWhenConnectionReturns() {
        val first = Host()
        var active = first
        val port = AndroidEditor({ active }) {}
        port.restart(true)
        check(port.mark("က"))
        first.release = false
        port.finish()
        port.disconnect()
        active = Host()
        port.restart(true)
        check(port.write("B"))
        active = first
        port.restart(true)
        check(!port.write("A"))
        check(first.writes == 0)
        first.release = true
        port.finish()
        check(port.write("A"))
    }

    @Test fun adversarialConnectionSwitchesAndPrivateRestarts() {
        val count = (System.getProperty("stressSeeds") ?: "160").toInt()
        val start = (System.getProperty("stressStart") ?: "0").toLong()
        repeat(count) { i ->
            val seed = start + i
            val rng = Random(seed)
            var active = Host()
            val editor = AndroidEditor({ active }) { error("Unexpected Delete") }
            val edits = VerifiedEdits(editor)
            repeat(24) { step ->
                val old = Host()
                val next = Host()
                active = old
                editor.restart(true)
                val at = editor.read(32)!!
                val swap = { active = next }
                val action = rng.nextInt(7)
                when (action) {
                    0 -> swap()
                    1 -> old.onRead = swap
                    2 -> old.onSelect = swap
                    3 -> old.onBatch = swap
                    4 -> old.onWrite = swap
                    5 -> { editor.disconnect(); swap() }
                    6 -> { swap(); editor.restart(false) }
                }
                val result = edits.apply(at, 1, "ချ")
                check(result != VerifiedEdits.Result.VERIFIED && !edits.canUndo)
                check(old.writes == if (action == 4) 1 else 0) { "seed=$seed step=$step mode=$action" }
                check(next.reads + next.writes + next.marked + next.selected + next.finishes == 0)
                editor.restart(false)
                check(editor.read(32) == null && editor.draft() == null)
                val ime = Session(editor)
                ime.begin(0, true)
                repeat(3) { ime.type(if (rng.nextBoolean()) "ေ" else "x") }
                check(next.reads == 0 && next.marked == 0 && next.writes == 3)
                editor.disconnect()
                editor.commit("late")
                check(next.writes == 3)
            }
        }
        println("PASS $count connection seeds from $start with 24 field transitions each")
    }
}
