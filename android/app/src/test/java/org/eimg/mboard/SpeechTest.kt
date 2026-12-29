package org.eimg.mboard

import org.eimg.mboard.engine.*
import org.junit.Assert.*
import org.junit.Test
import java.nio.FloatBuffer
import java.nio.LongBuffer

class SpeechTest {
    @Test fun ctcRepeatsUnknownAndBadIds() {
        val dictionary = listOf("blank", "unknown", "က", "ကျော်")
        fun read(vararg frames: Long) = Transcript.decode(LongBuffer.wrap(frames), dictionary)
        assertEquals("ကကကျော်\uFFFD", read(0, 2, 2, 0, 2, 3, 3, 1, 1, 0))
        assertEquals("", read(0, 0))
        assertThrows(IllegalArgumentException::class.java) { read(2, Long.MAX_VALUE) }
        assertThrows(IllegalArgumentException::class.java) { read(-1) }
    }

    @Test fun audioLimitPauseAndWipe() {
        val p = Phrase(16000)
        val quiet = ShortArray(1600)
        val loud = ShortArray(1600) { Short.MIN_VALUE }
        repeat(5) { p.push(quiet, 1600) }
        assertFalse(p.ready)
        repeat(4) { p.push(loud, 1600) }
        assertTrue(p.ready)
        repeat(16) { p.push(quiet, 1600) }
        assertFalse(p.finished)
        p.push(quiet, 1600)
        assertTrue(p.finished)
        p.close()
        assertFalse(p.ready)
        assertEquals(0, p.level)
        repeat(205) { p.push(loud, 1600) }
        assertEquals(20, p.elapsed)
        assertTrue(p.finished)
        val result = FloatBuffer.allocate(320000)
        p.export(result)
        assertEquals(320000, result.remaining())
        assertEquals(-1f, result.get(), 0f)
        p.close()
    }

    @Test fun previewNeedsFreshVoiceAndSilenceTimesOutOnBothRoutes() {
        for (rate in listOf(16000, 48000)) {
            val chunk = rate / 100
            val voice = ShortArray(chunk) { 1500 }
            val quiet = ShortArray(chunk) { 150 }
            Phrase(rate).use { p ->
                repeat(599) { p.push(quiet, chunk) }
                assertFalse(p.finished)
                p.push(quiet, chunk)
                assertTrue(p.finished)
                assertFalse(p.ready)
            }
            for (seconds in listOf(Phrase.PRO_SECONDS, Phrase.SEGMENT_SECONDS)) {
                Phrase(rate, seconds).use { p ->
                    repeat(seconds * 100 - 1) { p.push(voice, chunk) }
                    assertFalse(p.finished)
                    p.push(voice, chunk)
                    assertTrue(p.finished)
                    assertEquals(seconds * 32_000, p.pcm16().size)
                }
            }
            Phrase(rate, Phrase.PRO_SECONDS).use { p ->
                repeat(595) {
                    p.push(quiet, chunk)
                    p.trimLeadingSilence()
                }
                repeat(20) {
                    p.push(voice, chunk)
                    p.trimLeadingSilence()
                    assertFalse(p.finished)
                }
                assertTrue(p.ready)
                assertTrue(p.samples < rate * 2)
                assertEquals(rate * 60 - p.samples, p.remainingSamples)
                repeat(169) { p.push(quiet, chunk) }
                assertFalse(p.finished)
                p.push(quiet, chunk)
                assertTrue(p.finished)
            }
            Phrase(rate, Phrase.KEYBOARD_SECONDS).use { p ->
                repeat(12) { p.push(voice, chunk) }
                repeat(57) { p.push(quiet, chunk) }
                assertFalse(p.takePreview())
                p.push(quiet, chunk)
                assertTrue(p.takePreview())
                repeat(70) { p.push(quiet, chunk) }
                assertFalse(p.takePreview())
                p.push(voice, chunk)
                assertFalse(p.takePreview()) // Ignore an isolated 10 ms click.
                repeat(3) { p.push(voice, chunk) }
                assertTrue(p.takePreview())
                repeat(169) { p.push(quiet, chunk) }
                assertFalse(p.finished)
                p.push(quiet, chunk)
                assertTrue(p.finished)
            }
            Phrase(rate, Phrase.KEYBOARD_SECONDS).use { p ->
                repeat(1499) { p.push(voice, chunk) }
                assertFalse(p.finished)
                p.push(voice, chunk)
                assertTrue(p.finished)
            }
        }
    }

    @Test fun detectorUsesCompleteFramesAndIgnoresAnIsolatedSpikeDuringThePause() {
        for (rate in listOf(16000, 48000)) {
            val frame = Phrase.VAD_SAMPLES * (rate / 16000)
            var frames = 0
            val detector = VoiceDetector { _, offset, stride ->
                assertEquals(rate / 16000, stride)
                assertEquals(frames * frame, offset)
                when (frames++) {
                    0, 24 -> 0.8f
                    1, 2, 3 -> 0.4f // A lower score sustains an ongoing word.
                    else -> 0.1f
                }
            }
            val input = ShortArray(frame) { 500 } // Same level for speech and background.
            Phrase(rate, detector = detector).use { phrase ->
                phrase.push(input, frame - 1)
                assertEquals(0, frames)
                phrase.push(input, 1)
                repeat(56) { phrase.push(input, frame) }
                assertTrue(phrase.ready)
                assertFalse(phrase.finished)
                phrase.push(input, frame)
                assertTrue(phrase.finished)
                assertEquals(58, frames)
            }
        }
    }

    @Test fun failedDetectorFallsBackOnceWithoutLosingAudioOrResettingThePause() {
        var calls = 0
        Phrase(16000, detector = VoiceDetector { _, _, _ ->
            when (++calls) {
                in 1..16 -> 0.95f
                in 17..24 -> 0f
                else -> error("Unavailable")
            }
        }).use { phrase ->
            val frame = ShortArray(512) { 230 }
            repeat(69) { phrase.push(frame, frame.size) }
            assertTrue(phrase.ready)
            assertFalse(phrase.finished)
            phrase.push(frame, frame.size)
            assertTrue(phrase.finished)
            assertEquals(25, calls)
            val audio = FloatBuffer.allocate(70 * 512)
            phrase.export(audio)
            assertEquals(70 * 512, audio.remaining())
            assertEquals(230f / 32768f, audio.get(24 * 512), 0f)
        }
    }

    @Test fun fallbackAdaptsToSteadyHumAndStopsAfterSpeech() {
        val hum = ShortArray(160) { 260 }
        val voice = ShortArray(160) { 1900 }
        Phrase(16000).use { phrase ->
            repeat(600) { phrase.push(hum, hum.size) }
            assertTrue(phrase.finished)
            assertFalse(phrase.ready)
        }
        Phrase(16000).use { phrase ->
            repeat(100) { phrase.push(hum, hum.size) }
            repeat(50) { phrase.push(voice, voice.size) }
            repeat(170) { phrase.push(hum, hum.size) }
            assertTrue(phrase.ready && phrase.finished)
        }
    }

    @Test fun decimationAndSpacing() {
        Phrase(48000).use { p ->
            p.push(ShortArray(24000) { if (it % 3 == 0) 3072 else 0 }, 24000)
            val result = FloatBuffer.allocate(8000)
            p.export(result)
            assertEquals(8000, result.remaining())
            val pcm = p.pcm16()
            assertEquals(16000, pcm.size)
            assertArrayEquals(byteArrayOf(0, 4), pcm.copyOf(2))
            assertEquals(0.03125f, result.get(), 0f)
        }
        val at = Window(1, 2, "Hi", "bye")
        assertEquals(" က ", Transcript.insertion(at, "က", true))
        assertEquals("က", Transcript.insertion(at, "က", false))
        assertThrows(IllegalArgumentException::class.java) {
            Transcript.insertion(Window(1, 1, "x", "", "y"), "က", true)
        }
    }
}
