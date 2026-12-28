package org.eimg.mboard

import android.Manifest
import android.content.Context
import android.media.AudioRecord
import android.os.Looper
import org.eimg.mboard.pro.ProCapture
import org.eimg.mboard.speech.Listening
import org.eimg.mboard.speech.Silero
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.speech.occupied
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@Config(instrumentedPackages = ["org.eimg.mboard.speech"],
    shadows = [CaptureLifecycleTest.Detector::class, CaptureLifecycleTest.Microphone::class])
class CaptureLifecycleTest {
    // Use the energy fallback so the real capture workers run without native libraries.
    @Implements(value = Silero.Companion::class, isInAndroidSdk = false)
    internal class Detector {
        @Implementation fun open(context: Context): Silero? = null
    }

    @Implements(AudioRecord::class)
    class Microphone {
        companion object {
            lateinit var setup: () -> Unit
            var starts = 0
            var releases = 0
            @JvmStatic @Implementation fun getMinBufferSize(rate: Int, channels: Int, format: Int) = 1024
        }
        @Implementation fun getState() = AudioRecord.STATE_INITIALIZED
        @Implementation fun getSampleRate(): Int { setup(); return 16000 }
        @Implementation fun startRecording() { starts++ }
        @Implementation fun getRecordingState() = AudioRecord.RECORDSTATE_RECORDING
        @Implementation fun stop() = Unit
        @Implementation fun release() { releases++ }
        // AudioRecord.finalize() calls release(), potentially during a later test.
        // Only explicit releases by the capture worker should satisfy this check.
        @Implementation protected fun finalize() = Unit
    }

    private val app = RuntimeEnvironment.getApplication()
    private val main = shadowOf(Looper.getMainLooper())

    private fun exercise(launch: () -> Unit, interrupt: () -> Unit) {
        shadowOf(app).grantPermissions(Manifest.permission.RECORD_AUDIO)
        Microphone.starts = 0
        Microphone.releases = 0
        Microphone.setup = interrupt
        launch()
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (occupied.get() && System.nanoTime() < deadline) Thread.sleep(5)
        assertFalse(occupied.get())
        main.idle()
        assertEquals(1, Microphone.releases)
        assertEquals(0, Microphone.starts)
    }

    @Test fun stoppedOfflinePhraseNeverStartsRecording() {
        val input = Listening(app) { assertTrue(it is VoiceUpdate.Problem) }
        exercise(input::start, input::stop)
    }

    @Test fun cancelledProPhraseNeverStartsRecording() {
        val input = ProCapture(app, false, { fail() }, { fail() }) { fail() }
        exercise(input::start, input::cancel)
    }

    @Test fun stoppedProPhraseNeverStartsRecording() {
        val input = ProCapture(app, true, { fail() }, { fail() }) { assertNull(it) }
        exercise(input::start, input::stop)
    }

    @Test fun setupFailureReleasesTheProRecorder() {
        val input = ProCapture(app, true, { fail() }, { fail() }) { assertNotNull(it) }
        exercise(input::start) { throw IllegalStateException("Audio route lost") }
    }
}
