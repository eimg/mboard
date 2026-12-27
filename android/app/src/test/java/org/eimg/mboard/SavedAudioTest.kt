package org.eimg.mboard

import android.media.AudioTrack
import android.os.Looper
import androidx.core.content.FileProvider
import org.eimg.mboard.speech.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowAudioTrack

@RunWith(RobolectricTestRunner::class)
class SavedAudioTest {
    private val app get() = RuntimeEnvironment.getApplication()

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun failedPauseOrResumeReleasesTheTrackAndAllowsRetry() {
        grantLocalReceiverPermission()
        stageVoice(app, ReadingVoice.HTET_MYAT)
        val reports = mutableListOf<Pair<String, Boolean>>()
        val voice = BurmeseVoice(app, fast = false) { status, active -> reports.add(status to active) }
        try {
            for (resume in listOf(true, false)) {
                voice.play("Read again.")
                assertTrue(voice.playing)
                // Supply the stream at the playback boundary without a model or real audio.
                val track = AudioTrack.Builder().setBufferSizeInBytes(12000).build()
                org.robolectric.util.ReflectionHelpers.setField(voice, "player", track)
                if (resume) {
                    voice.toggle()
                    assertTrue(voice.paused)
                    ShadowAudioTrack.enableIllegalStateOnPlay(true)
                } else {
                    track.release() // Lost device, including during cleanup.
                }
                voice.toggle()
                assertFalse(voice.playing || voice.paused)
                assertFalse(reports.last().second)
                assertTrue(reports.last().first.isNotEmpty())
                assertEquals(AudioTrack.STATE_UNINITIALIZED, track.state)
                ShadowAudioTrack.enableIllegalStateOnPlay(false)
            }
        } finally {
            ShadowAudioTrack.enableIllegalStateOnPlay(false)
            voice.cancel()
        }
    }

    @Test fun rateIsContinuousAcrossModelWindows() {
        // A 200 Hz tone should change duration without shifting to 160 or 240 Hz.
        val source = ShortArray(24000) { (12000 * kotlin.math.sin(2 * Math.PI * it / 120)).toInt().toShort() }
        for (speed in listOf(0.8f, 1f, 1.2f)) {
            fun stretch(size: Int): ShortArray {
                val rate = ReadingRate(speed)
                val output = mutableListOf<Short>()
                for (start in source.indices step size) {
                    val window = source.copyOfRange(start, minOf(start + size, source.size))
                    rate.convert(window)?.let {
                        assertNotSame(window, it)
                        output.addAll(it.asList())
                    }
                }
                rate.finish()?.let { output.addAll(it.asList()) }
                return output.toShortArray()
            }
            val pcm = stretch(137)
            assertEquals(24000.0 / speed, pcm.size.toDouble(), 240.0)
            assertArrayEquals(stretch(source.size), pcm)
            if (speed == 1f) assertArrayEquals(source, pcm)
            val crossings = (1 until pcm.size).count { pcm[it - 1] <= 0 && pcm[it] > 0 }
            assertEquals(200.0, crossings * 24000.0 / pcm.size, 2.0)
        }
    }

    @Test fun storageValidatesRequestsAndOnlyAudioIsShareable() {
        val first = SavedReading("မင်္ဂလာပါ။ Hello!", ReadingVoice.SHOON, 1.2f, created = 1)
        val next = SavedReading("ကျောင်း".repeat(10000), ReadingVoice.HTET_MYAT, 0.8f, created = 2)
        first.save(app)
        next.save(app)
        assertThrows(IllegalStateException::class.java) { first.save(app) }
        assertThrows(IllegalArgumentException::class.java) { first.copy(text = " ") }
        assertThrows(IllegalArgumentException::class.java) { first.copy(text = "x".repeat(10001)) }
        assertThrows(IllegalArgumentException::class.java) { first.copy(speed = 0f) }
        first.metadata(app).parentFile!!.resolve("partial.tmp").writeText("unfinished")
        assertEquals(listOf(next, first), SavedReading.load(app))
        val authority = app.packageName + ".readings"
        assertThrows(IllegalArgumentException::class.java) {
            FileProvider.getUriForFile(app, authority, first.metadata(app))
        }
        val file = first.audio(app)
        file.parentFile!!.mkdirs()
        file.writeBytes(byteArrayOf(1, 2, 3))
        assertEquals("content", FileProvider.getUriForFile(app, authority, file).scheme)
        first.delete(app)
        assertFalse(file.exists())
        assertEquals(listOf(next), SavedReading.load(app))
    }

    @Test fun damagedReadingCannotBecomeDifferentSpeechOrHideOtherReadings() {
        val intact = SavedReading("ကေ 😀 e\u0301", ReadingVoice.SHOON, 1.2f)
        val damaged = SavedReading("Original", ReadingVoice.HTET_MYAT, 1f, created = 2)
        intact.save(app)
        damaged.save(app)
        val file = damaged.metadata(app)
        val source = file.readText()
        fun withField(name: String, value: Any) =
            org.json.JSONObject(source).put(name, value).toString().toByteArray()
        val invalid = listOf(
            withField("text", org.json.JSONObject.NULL),
            withField("text", 42),
            withField("text", org.json.JSONObject()),
            withField("speed", "1"),
            withField("created", 2.5),
            (source + "\n{}").toByteArray(),
            source.toByteArray().also { it[source.indexOf("Original")] = 0xff.toByte() }
        )
        for ((index, bytes) in invalid.withIndex()) {
            file.writeBytes(bytes)
            assertEquals("corrupt metadata $index", listOf(intact), SavedReading.load(app))
            assertArrayEquals(bytes, file.readBytes())
        }
        file.writeText(source)
        assertEquals(listOf(intact, damaged), SavedReading.load(app))
    }

    @Test fun invalidReaderInputDoesNotCrashTheSaveAction() {
        val errors = mutableListOf<String>()
        val control = org.eimg.mboard.ui.SaveAudioButton(app) { errors.add(it) }
        control.update("sample\u0000text", ReadingVoice.HTET_MYAT, 1f, valid = true)
        control.button.performClick()
        assertTrue(errors.single().isNotBlank())
        assertNull(control.saved)
        assertTrue(SavedReading.load(app).isEmpty())
    }

    @Test fun firstDownloadSelectsOnceAndRemovalOnlyFallsBackToInstalledVoices() {
        val voices = ReadingVoices(app)
        assertNull(voices.selected)
        assertFalse(voices.showUpgradeNotice)
        val info = app.packageManager.getPackageInfo(app.packageName, 0)
        info.firstInstallTime = 1L
        info.lastUpdateTime = 2L
        shadowOf(app.packageManager).installPackage(info)
        ReadingVoices.recordUpgrade(app)
        assertFalse(voices.showUpgradeNotice)
        // Simulate an update from a version without a migration marker.
        app.getSharedPreferences("keyboard", 0).edit().clear().commit()
        ReadingVoices.recordUpgrade(app)
        assertTrue(voices.showUpgradeNotice)
        stageVoice(app, ReadingVoice.SHOON)
        assertFalse(voices.showUpgradeNotice)
        // An upgrade from a build with Htet Myat bundled can leave a stale ID
        // alongside a downloaded voice. A new download must not steal selection.
        app.getSharedPreferences("keyboard", 0).edit().clear()
            .putString(ReadingVoices.KEY, ReadingVoice.HTET_MYAT.id).commit()
        ReadingVoices.recordUpgrade(app)
        assertFalse(voices.showUpgradeNotice)
        assertEquals(ReadingVoice.SHOON, voices.selected)
        stageVoice(app, ReadingVoice.HTET_MYAT)
        assertEquals(ReadingVoice.SHOON, voices.selected)
        voices.remove(ReadingVoice.SHOON)
        assertEquals(ReadingVoice.HTET_MYAT, voices.selected)
        voices.remove(ReadingVoice.HTET_MYAT)
        assertNull(voices.selected)
        assertFalse(voices.showUpgradeNotice)
    }

    @Test fun missingVoiceDoesNotFallBackAndTypingDefersSynthesis() {
        stageVoice(app, ReadingVoice.HTET_MYAT)
        val item = SavedReading("Hello", ReadingVoice.SHOON, 1f)
        item.save(app)
        SavedReading("Waiting", ReadingVoice.HTET_MYAT, 1f).save(app)
        val library = app.savedAudio
        library.busy(this, true)
        library.resume(this)
        fun awaitState(expected: AudioState) {
            repeat(200) {
                shadowOf(Looper.getMainLooper()).idle()
                if (library.items.singleOrNull { it.reading == item }?.state == expected) return
                Thread.sleep(10)
            }
            assertEquals(expected, library.items.singleOrNull { it.reading == item }?.state)
        }
        awaitState(AudioState.MISSING_VOICE)
        stageVoice(app, ReadingVoice.SHOON)
        awaitState(AudioState.WAITING)
        ReadingVoices(app).remove(ReadingVoice.SHOON)
        awaitState(AudioState.MISSING_VOICE)
        assertEquals(AudioState.WAITING, library.items.single { it.reading != item }.state)
        assertFalse(item.audio(app).exists())
        library.pause(this)
        library.busy(this, false)
    }
}

// Sparse files exercise availability and selection only. Smoke.voices uses real weights.
internal fun stageVoice(context: android.content.Context, voice: ReadingVoice) {
    val library = ReadingVoices(context)
    val pack = library.pack(voice)
    pack.folder.mkdirs()
    pack.sizes.forEach { (name, size) ->
        java.io.RandomAccessFile(pack.folder.resolve(name), "rw").use { it.setLength(size) }
    }
    library.didInstall(voice)
}
