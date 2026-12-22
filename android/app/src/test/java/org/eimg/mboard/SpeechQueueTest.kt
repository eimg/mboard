package org.eimg.mboard

import org.eimg.mboard.speech.SpeechQueue
import org.junit.Assert.*
import org.junit.Test
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout

class SpeechQueueTest {
    @Test fun previewYieldsWorkerUntilPlayAndRetainsWholeSentencesForReplay() = runBlocking {
        val job = SpeechQueue("draft", true)
        val first = ShortArray(30000)
        job.append(first, true, false, 300)
        assertNull(job.peek())
        val finish = async(start = CoroutineStart.UNDISPATCHED) {
            job.append(ShortArray(30000), true, true, 600)
            job.finish()
        }
        assertSame(first, job.peek()?.first())
        assertFalse(job.ready(1f))
        assertFalse(finish.isCompleted)
        job.start()
        withTimeout(3000) { finish.await() }
        assertTrue(job.ready(1f))
        job.consumed()
        val replay = SpeechQueue("draft", true, job.recorded())
        replay.start()
        assertTrue(replay.ready(1f))
        assertSame(first, replay.peek()?.first())
        assertEquals(2, replay.peek()?.size)
    }

    @Test fun cancelReleasesPreviewAndDoesNotPublishIncompleteReplay() = runBlocking {
        val job = SpeechQueue("draft", true)
        val work = async(start = CoroutineStart.UNDISPATCHED) {
            runCatching { job.append(ShortArray(100), true, true, 10) }.isFailure
        }
        job.cancel()
        assertTrue(withTimeout(3000) { work.await() })
        assertNull(job.recorded())
    }

    @Test fun readerResumesOnlyAtACompletePhraseAndCanReplayAtANewSpeed() = runBlocking {
        val job = SpeechQueue("draft", false, reader = true)
        job.start()
        val first = ShortArray(24000)
        job.append(first, true, false, 100)
        job.append(first, true, true, 200)
        // Forced queue boundary inside the next phrase. Regenerate that phrase in full.
        job.consumed()
        job.append(ShortArray(480000), false, false, 300)
        job.cancel()
        val prefix = requireNotNull(job.recorded())
        assertFalse(prefix.complete)
        val resumed = SpeechQueue("draft", false, prefix, reader = true)
        assertEquals(2, resumed.resumeAt)
        resumed.start()
        assertTrue(resumed.ready(1.2f))
        assertSame(first, resumed.peek()?.first())
        resumed.consumed()
        assertNull(resumed.peek())
        val last = ShortArray(24000)
        resumed.append(last, true, true, 100)
        resumed.finish()
        val cached = requireNotNull(resumed.recorded())
        assertTrue(cached.complete)
        assertEquals(2, cached.sentences.size)
        assertSame(last, cached.sentences.last().single())
        assertTrue(SpeechQueue("draft", false, cached, reader = true).finished)
    }

    @Test fun startupRespondsToRenderSpeedAndMemoryProfile() = runBlocking {
        suspend fun queue(fast: Boolean, milliseconds: Long) = SpeechQueue("sample", fast).apply {
            start()
            append(ShortArray(60000), true, true, milliseconds)
        }
        assertTrue(queue(true, 800).ready(1f))
        assertFalse(queue(true, 2000).ready(1f))
        assertFalse(queue(true, 800).ready(1.2f))
        val low = queue(false, 800)
        assertFalse(low.ready(1f))
        low.finish()
        assertTrue(low.ready(1f))
        assertNull(low.recorded())
    }

    @Test fun lowMemoryLookAheadCountsAudioTimeAndStillAdmitsLongSentences() = runBlocking {
        val job = SpeechQueue("short sentences", false)
        job.start()
        val work = async(start = CoroutineStart.UNDISPATCHED) {
            repeat(6) { job.append(ShortArray(24_000), true, true, 500) }
            repeat(10) { job.append(ShortArray(48_000), false, false, 500) }
            job.finish()
        }
        assertTrue(job.ready(1f))
        assertFalse(job.finished)
        repeat(5) { job.consumed() }
        assertFalse(job.finished)
        job.consumed()
        withTimeout(3000) { work.await() }
        assertEquals(10, job.peek()?.size)
    }

    @Test fun sectionsShareTheStartupBufferWithoutCachingUnderTheFirstSection() = runBlocking {
        val job = SpeechQueue("first", true, following = listOf("second"))
        job.start()
        val first = ShortArray(24_000)
        job.append(first, true, true, 300)
        assertFalse(job.ready(1f))
        assertEquals("second", job.remaining.next())
        val second = ShortArray(48_000)
        job.append(second, true, true, 600)
        assertTrue(job.ready(1f))
        job.finish()
        assertSame(first, job.peek()?.single())
        job.consumed()
        assertSame(second, job.peek()?.single())
        assertNull(job.recorded())
    }

    @Test fun largePassagesDiscardReplayAndKeepProducing() = runBlocking {
        val job = SpeechQueue("long", true)
        job.start()
        repeat(13) {
            repeat(10) { job.append(ShortArray(48000), false, false, 100) }
            assertEquals(10, job.peek()?.size)
            job.consumed()
        }
        job.finish()
        assertNull(job.recorded())
    }
}
