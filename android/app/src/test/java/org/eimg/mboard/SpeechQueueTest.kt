package org.eimg.mboard

import org.eimg.mboard.speech.SpeechQueue
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

class SpeechQueueTest {
    @Test fun previewWaitsForPlayAndRetainsWholeSentencesForReplay() {
        val job = SpeechQueue("draft", true)
        val first = ShortArray(30000)
        job.append(first, true, false, 300)
        assertNull(job.peek())
        val finish = FutureTask {
            job.append(ShortArray(30000), true, true, 600)
            job.finish()
        }
        val worker = Thread(finish).apply { isDaemon = true; start() }
        try {
            val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(3)
            while (job.peek() == null && System.nanoTime() < deadline) Thread.sleep(1)
            assertSame(first, job.peek()?.first())
            assertFalse(job.ready(1f))
            assertFalse(finish.isDone)
            job.start()
            finish.get(3, TimeUnit.SECONDS)
            assertTrue(job.ready(1f))
            job.consumed()
            val replay = SpeechQueue("draft", true, job.recorded())
            replay.start()
            assertTrue(replay.ready(1f))
            assertSame(first, replay.peek()?.first())
            assertEquals(2, replay.peek()?.size)
        } finally {
            job.cancel()
            worker.join(3000)
        }
    }

    @Test fun cancelReleasesPreviewAndDoesNotPublishIncompleteReplay() {
        val job = SpeechQueue("draft", true)
        val work = FutureTask {
            runCatching { job.append(ShortArray(100), true, true, 10) }.isFailure
        }
        Thread(work).apply { isDaemon = true; start() }
        job.cancel()
        assertTrue(work.get(3, TimeUnit.SECONDS))
        assertNull(job.recorded())
    }

    @Test fun readerResumesOnlyAtACompletePhraseAndCanReplayAtANewSpeed() {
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

    @Test fun startupRespondsToRenderSpeedAndMemoryProfile() {
        fun queue(fast: Boolean, milliseconds: Long) = SpeechQueue("sample", fast).apply {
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

    @Test fun lowMemoryLookAheadCountsAudioTimeAndStillAdmitsLongSentences() {
        val job = SpeechQueue("short sentences", false)
        job.start()
        val shortReady = java.util.concurrent.CountDownLatch(1)
        val work = FutureTask {
            repeat(6) { job.append(ShortArray(24_000), true, true, 500) }
            shortReady.countDown()
            repeat(10) { job.append(ShortArray(48_000), false, false, 500) }
            job.finish()
        }
        Thread(work).apply { isDaemon = true; start() }
        try {
            assertTrue(shortReady.await(3, TimeUnit.SECONDS))
            assertTrue(job.ready(1f))
            assertFalse(job.finished)
            repeat(5) { job.consumed() }
            assertFalse(job.finished)
            job.consumed()
            work.get(3, TimeUnit.SECONDS)
            assertEquals(10, job.peek()?.size)
        } finally { job.cancel() }
    }

    @Test fun sectionsShareTheStartupBufferWithoutCachingUnderTheFirstSection() {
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

    @Test fun largePassagesDiscardReplayAndKeepProducing() {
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
