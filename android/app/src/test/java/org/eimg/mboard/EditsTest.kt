package org.eimg.mboard

import org.eimg.mboard.engine.*
import org.eimg.mboard.engine.VerifiedEdits.Result.*
import org.junit.Assert.*
import org.junit.Test

internal class Buffer(var value: String, var start: Int = value.length) : EditPort {
    var end = start
    var epoch = 1L
    var rejectSelection = false
    var clip = Int.MAX_VALUE
    var accept = true
    var writes = 0
    var batches = 0
    override fun read(radius: Int) = Window(epoch, start, value.take(start).takeLast(radius),
        value.drop(end).take(radius), value.substring(start, end), value.length <= radius)
    override fun select(start: Int, end: Int): Boolean {
        if (!rejectSelection) {
            this.start = start
            this.end = end
        }
        return true
    }
    override fun write(value: String): Boolean {
        writes++
        val inserted = value.take(clip)
        this.value = this.value.replaceRange(start, end, inserted)
        start += inserted.length
        end = start
        return accept
    }
    override fun beginBatch() { batches++ }
    override fun endBatch() { batches-- }
}

class EditsTest {
    @Test fun replaceUndoAndRestoreMiddleCursor() = with(Buffer("one teh three", 6)) {
        val edits = VerifiedEdits(this)
        assertEquals(VERIFIED, edits.apply(read(99), 2, "the", 1))
        assertEquals("one the three", value)
        assertEquals(VERIFIED, edits.undo())
        assertEquals("one teh three", value)
        assertEquals(6, start)
        assertEquals(STALE, edits.undo())
        assertEquals(0, batches)
        assertEquals(2, writes)
    }

    @Test fun changedFieldsAndExternalEdits() = with(Buffer("abcde", 3)) {
        val edits = VerifiedEdits(this)
        val old = read(30)
        epoch++
        assertEquals(STALE, edits.apply(old, 1, "x"))
        val now = read(30)
        value = "abcxx"
        assertEquals(STALE, edits.apply(now, 1, "x"))
        assertEquals(VERIFIED, edits.apply(read(30), 0, "hi"))
        value = value.dropLast(1) + "!"
        assertEquals(STALE, edits.undo())
        assertEquals(1, writes)
        assertEquals("abchix!", value)
    }

    @Test fun failedOrClippedEditIsNeverRetried() = with(Buffer("Hello")) {
        val edits = VerifiedEdits(this)
        rejectSelection = true
        assertEquals(STALE, edits.apply(read(20), 2, "X"))
        assertEquals(0, writes)
        rejectSelection = false
        clip = 1
        assertEquals(UNCONFIRMED, edits.apply(read(20), 0, " World"))
        assertFalse(edits.canUndo)
        accept = false
        assertEquals(UNCONFIRMED, edits.apply(read(20), 0, "x"))
        assertEquals("Hello x", value)
        assertEquals(2, writes)
        assertEquals(0, batches)
        accept = true
        assertTrue(edits.insertExplicitText("article".repeat(1000)) { true })
        assertEquals("Hello xa", value)
        assertEquals(3, writes)
        assertFalse(edits.canUndo)
    }

    @Test fun correctionCannotFollowADelayedSelectionIntoARestartedField() {
        val field = Buffer("Draft. teh")
        val port = object : EditPort by field {
            override fun select(start: Int, end: Int): Boolean {
                assertEquals(1, field.batches)
                return true
            }
            override fun endBatch() {
                field.endBatch()
                field.epoch++
                field.select(7, 10) // Same text and range in a different input session.
            }
        }
        assertEquals(STALE, VerifiedEdits(port).apply(field.read(99), 3, "the",
            remember = false, wordSuggestion = true))
        assertEquals(0, field.writes)
        assertEquals("teh", field.read(99).selected)
    }

    @Test fun failedCorrectionReleasesOnlyItsOwnSelection() {
        for (failure in listOf("rejected", "ignored", "other range", "restarted")) {
            val field = Buffer("Draft. teh")
            val port = object : EditPort by field {
                override fun write(value: String): Boolean {
                    field.writes++
                    when (failure) {
                        "other range" -> field.select(0, 5)
                        "restarted" -> field.epoch++
                    }
                    return failure != "rejected"
                }
            }
            val edits = VerifiedEdits(port)
            assertEquals(UNCONFIRMED, edits.apply(field.read(99), 3, "the",
                remember = false, wordSuggestion = true))
            assertEquals(1, field.writes)
            assertEquals(0, field.batches)
            assertEquals("Draft. teh", field.value)
            when (failure) {
                "other range" -> assertEquals("Draft", field.read(99).selected)
                "restarted" -> assertEquals("teh", field.read(99).selected)
                else -> {
                    field.write(" ")
                    assertEquals("Draft. teh ", field.value)
                }
            }
        }
    }

    @Test fun refuseSelectionOrPartialSurrogate() = with(Buffer("က😀")) {
        val edits = VerifiedEdits(this)
        assertEquals(STALE, edits.apply(read(30), 1, "X"))
        select(1, 3)
        assertEquals(STALE, edits.apply(read(30), 0, "X"))
        assertEquals(0, writes)
    }

    @Test fun rejectPartialClustersAndMalformedOutput() {
        for (sequence in listOf("e\u0301", "✈️", "👍🏽", "🇲🇲", "👩‍💻", "က္က", "ကေ", "\r\n")) {
            for (cut in 1 until sequence.length) {
                val field = Buffer(sequence, cut)
                assertEquals(STALE, VerifiedEdits(field).apply(field.read(64), cut, "x"))
                assertEquals(0, field.writes)
            }
        }
        val field = Buffer("intact")
        assertEquals(STALE, VerifiedEdits(field).apply(field.read(64), 0, "\u0301"))
        assertEquals(STALE, VerifiedEdits(field).apply(field.read(64), 3, "\uD83D"))
        assertEquals(0, field.writes)
    }

    @Test fun explicitTextNeverSplitsASurrogatePair() {
        for ((start, end) in listOf(2 to 2, 1 to 2, 2 to 3)) {
            val field = Buffer("a😀b", start).apply { this.end = end }
            val edits = VerifiedEdits(field)
            assertFalse(edits.insertExplicitText("X") { true })
            assertEquals(0, field.writes)
            assertEquals("a😀b", field.value)
            assertFalse(edits.canUndo)
        }
    }

    @Test fun explicitTextOnlyOffersUndoForRestorableSelections() {
        for (text in listOf("e\u0301", "ကေ", "က္က", "👍🏽")) {
            val cut = text.offsetByCodePoints(0, 1)
            for ((start, end) in listOf(0 to cut, cut to text.length)) {
                val field = Buffer(text, start).apply { this.end = end }
                val edits = VerifiedEdits(field)
                assertTrue(edits.insertExplicitText("X") { true })
                assertEquals(text.replaceRange(start, end, "X"), field.value)
                assertFalse(edits.canUndo)
            }
            val field = Buffer(text, 0).apply { end = text.length }
            val edits = VerifiedEdits(field)
            assertTrue(edits.insertExplicitText("X") { true })
            assertEquals(VERIFIED, edits.undo())
            assertEquals(text, field.value)
        }
    }

    @Test fun exactFullLengthTransaction() = with(Buffer("က".repeat(4096))) {
        val edits = VerifiedEdits(this)
        assertEquals(VERIFIED, edits.apply(read(8192), 4096, "transcript"))
        assertEquals(VERIFIED, edits.undo())
        assertEquals("က".repeat(4096), value)
    }
}
