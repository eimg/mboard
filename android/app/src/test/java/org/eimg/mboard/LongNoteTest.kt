package org.eimg.mboard

import org.eimg.mboard.engine.Transcript
import org.eimg.mboard.speech.*
import org.eimg.mboard.translation.*
import org.eimg.mboard.ui.Translator
import org.eimg.mboard.ui.savedNote
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.nio.LongBuffer

@RunWith(RobolectricTestRunner::class)
@org.robolectric.annotation.Config(sdk = [26, 35])
class LongNoteTest {
    private val app get() = RuntimeEnvironment.getApplication()

    @Test fun rollingQuickNoteKeepsAllSamplesThroughForcedCutsAndStopsOnSilence() {
        for (rate in listOf(16000, 48000)) {
            val data = ShortArray(rate / 40) { 2500 }
            val blocks = mutableListOf<NoteBlock>()
            NoteWindows(rate, false, null, blocks::add).use { stream ->
                repeat(40 * 63) { assertFalse(stream.push(data, data.size)) }
                data.fill(0)
                var quiet = 0
                do { quiet++ } while (!stream.push(data, data.size) && quiet < 100)
                assertTrue(quiet in 68..69)
                stream.flush()
                assertTrue(blocks.size >= 4)
                assertEquals(0, blocks.first().startMs)
                assertEquals(15600, blocks[1].startMs)
                assertEquals(16000 * 63 + 400 * quiet, blocks.sumOf { it.pcm.size / 2 - it.leading - it.trailing })
            }
        }
        assertEquals("b", Transcript.decode(LongBuffer.wrap(longArrayOf(1, 2, 2, 0, 3, 2)),
            listOf("", "?", "a", "b"), 2, 1))
    }

    @Test fun continuousSilenceHasNoTimeoutOrEmptyBlocks() {
        val data = ShortArray(400)
        val blocks = mutableListOf<NoteBlock>()
        NoteWindows(16000, true, null, blocks::add).use { stream ->
            repeat(40 * 64) { assertFalse(stream.push(data, data.size)) }
            assertEquals(64, stream.seconds)
            assertTrue(blocks.isEmpty())
            repeat(2) {
                data.fill(3000)
                repeat(40) { assertFalse(stream.push(data, data.size)) }
                data.fill(0)
                repeat(120) { assertFalse(stream.push(data, data.size)) }
            }
            stream.flush()
            assertEquals(2, blocks.size)
            assertTrue(blocks.last().paragraph)
            assertTrue(blocks.first().startMs in 63000..64000)
            assertTrue(blocks.last().startMs in 67000..68000)
        }
    }

    private fun checkpoint(text: String, count: Int) {
        Notebook(app).use { db ->
            db.writableDatabase.beginTransaction()
            try {
                repeat(count) {
                    val seq = db.enqueue(NoteBlock(ByteArray(4), it + 1, it > 0, 0, 0), 1234L, true)
                    db.decodeBlock(seq) { text }
                }
                db.writableDatabase.setTransactionSuccessful()
            } finally { db.writableDatabase.endTransaction() }
        }
    }

    private fun recover(observer: (VoiceUpdate) -> Unit) {
        val session = NoteRecording(app, continuous = false, recovering = true)
        session.observer = observer
        session.start()
        val main = org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper())
        val until = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(15)
        while (NoteRecording.current === session && System.nanoTime() < until) {
            main.idle()
            Thread.sleep(5)
        }
        assertNull(NoteRecording.current)
    }

    @Test fun partialRecoveryShowsTheCheckpointOnceBeforeRetryingTheUnfinishedBlock() {
        val text = "က္က".repeat(200)
        val count = 300
        checkpoint(text, count)
        val last = Notebook(app).use { db ->
            // Incomplete PCM fails before model loading. The entire queue remains retryable.
            db.enqueue(NoteBlock(byteArrayOf(1), count + 1, true, 0, 0), 1234L, true)
        }
        var draftUnits = 0L
        var draft: String? = null
        var problem: VoiceUpdate.Problem? = null
        recover {
            if (it is VoiceUpdate.Draft) {
                draftUnits += it.text.length
                draft = it.text
            }
            if (it is VoiceUpdate.Problem) problem = it
        }
        val expected = List(count) { text }.joinToString("\n\n")
        assertEquals(1234L, problem?.pendingStamp)
        assertTrue(draft == expected)
        assertEquals(expected.length.toLong(), draftUnits)
        Notebook(app).use { db ->
            assertEquals(count + 1, db.pendingBlocks().size)
            db.decodeBlock(last) { "End" }
            assertTrue(db.commitRecording()!!.body == expected + "\n\nEnd")
        }
    }

    @Test fun fullyDecodedRecoveryCommitsOnceWithoutPostingEveryHistoricalDraft() {
        val text = "က္က".repeat(200)
        val count = 300
        checkpoint(text, count)
        var draftUnits = 0L
        var result: VoiceUpdate.Result? = null
        recover {
            if (it is VoiceUpdate.Draft) draftUnits += it.text.length
            if (it is VoiceUpdate.Result) result = it
        }
        val recovered = checkNotNull(result)
        assertTrue(recovered.interrupted)
        assertEquals(List(count) { text }.joinToString("\n\n"), recovered.text)
        val note = checkNotNull(recovered.saved)
        assertEquals(count, note.seconds)
        assertTrue(note.continuous)
        assertEquals(0L, draftUnits)
    }

    @Test fun recordingAtExactlyTheStoredLimitRemainsOneNote() {
        val body = "က".repeat(Notebook.LIMIT)
        Notebook(app).use { db ->
            repeat(2) {
                val seq = db.enqueue(NoteBlock(ByteArray(4), 10, false, 1, 0), 1234L, true)
                db.decodeBlock(seq) { body.take(Notebook.LIMIT / 2) }
            }
            assertEquals(body, db.commitRecording()!!.body)
            assertTrue(db.pendingBlocks().isEmpty())
            assertEquals(body, db.list().single().body)
        }
    }

    @Test fun replaySkipsCompletedBlocksAndCommitIsAtomic() {
        Notebook(app).use { db ->
            db.save(null, "short")
            repeat(2) { db.enqueue(NoteBlock(byteArrayOf(0, 1), 12, it > 0, 0, 0), 12345L, true) }
            db.decodeBlock(1) { "First" }
            assertThrows(IllegalArgumentException::class.java) { db.decodeBlock(2) { "malformed\uD83D" } }
            assertTrue(runCatching { db.commitRecording() }.isFailure)
        }
        Notebook(app).use { db ->
            assertEquals(2, db.pendingBlocks().size)
            assertEquals(" First", db.decodeBlock(1) { error("Already decoded") })
            db.decodeBlock(2) {
                assertArrayEquals(byteArrayOf(0, 1), it.pcm)
                "Second"
            }
            val note = db.commitRecording(42)!!
            assertEquals("First\n\nSecond", note.body)
            assertEquals(42, note.seconds)
            assertEquals(note, db.list(continuousOnly = true).single())
            assertTrue(db.pendingBlocks().isEmpty())
            assertNull(db.commitRecording())
            assertEquals(2, db.list().size)
            db.save(note, "Edited")
            assertTrue(db.find(note.id)!!.continuous)
        }
    }

    @Test fun longTranslationKeepsStacksAndNewlinesAndReportsOnlyOneResult() {
        val stack = "က္က"
        val text = (stack.repeat(1090) + "။\n\n").repeat(4)
        val sections = Passage.sections(text)
        assertTrue(sections.size > 4)
        assertEquals(text, sections.joinToString(""))
        sections.forEach { part ->
            Passage.validate(part)
            assertFalse(part.endsWith("္"))
        }
        val results = mutableListOf<Status>()
        val translator = Translator { _, value, _, report ->
            report(Status.Result(Translation(value, false, false)))
            TranslationJob()
        }
        translator.savedNote(app, text, Direction(false), results::add)
        org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(text, (results.single() as Status.Result).review.text)
    }
}
