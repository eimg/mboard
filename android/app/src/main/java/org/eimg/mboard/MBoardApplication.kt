package org.eimg.mboard

import android.app.Application
import androidx.work.Configuration

// Digital Ink can request WorkManager on demand. Ordinary typing shouldn't start it.
class MBoardApplication : Application(), Configuration.Provider {
    internal val savedAudio by lazy { org.eimg.mboard.speech.SavedAudioLibrary(this) }

    override fun onCreate() {
        super.onCreate()
        org.eimg.mboard.speech.ReadingVoices.recordUpgrade(this)
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= TRIM_MEMORY_RUNNING_LOW && level != TRIM_MEMORY_UI_HIDDEN)
            org.eimg.mboard.speech.BurmeseVoice.releaseWarmVoice()
    }

    override fun getWorkManagerConfiguration(): Configuration = Configuration.Builder().build()
}
