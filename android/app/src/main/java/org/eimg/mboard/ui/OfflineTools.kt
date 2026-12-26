package org.eimg.mboard.ui

import android.content.Intent
import android.os.Bundle
import android.widget.Button
import org.eimg.mboard.R
import org.eimg.mboard.handwriting.BurmeseInk
import org.eimg.mboard.handwriting.InkModel
import org.eimg.mboard.handwriting.InkState
import org.eimg.mboard.speech.ReadingVoices
import org.eimg.mboard.translation.ModelStatus
import org.eimg.mboard.translation.Offline

class OfflineTools : MBoardActivity() {
    companion object { const val TITLE = "Offline Tools" }

    internal var handwritingModel: InkModel = BurmeseInk
    private lateinit var translation: Button
    private lateinit var voices: Button
    private lateinit var handwriting: Button

    private val onModel: (ModelStatus) -> Unit = { model ->
        val status = when {
            model.busy != null -> model.busy + "…"
            model.ready -> "Ready offline"
            model.failed -> "Check model"
            model.saved > 0 -> "Paused"
            model.hasFiles -> "Check model"
            else -> "266 MB"
        }
        translation.text = settingText("Translation", "Burmese ↔ English · $status")
    }

    private val onInk: (InkState) -> Unit = { state ->
        val status = when (state) {
            InkState.CHECKING -> "Checking…"
            InkState.READY -> "Ready offline"
            InkState.DOWNLOADING -> "Downloading…"
            InkState.REMOVING -> "Removing…"
            InkState.FAILED -> "Check model"
            InkState.MISSING, InkState.OFFLINE -> "~12 MB"
        }
        handwriting.text = settingText(getString(R.string.handwriting_title), status)
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        page(TITLE) {
            group {
                item(label("Burmese Voice Typing · Included", 16f, colors.ink, true).apply {
                    setPadding(dp(16), dp(16), dp(16), dp(16))
                }, 0)
            }
            group("Downloads") {
                translation = settingRow("Translation", icon = R.drawable.ic_translate, kind = RowKind.PAGE) {
                    startActivity(Intent(context, Models::class.java))
                }
                voices = settingRow(ReadingVoicesActivity.TITLE, icon = R.drawable.ic_read_aloud, kind = RowKind.PAGE) {
                    startActivity(Intent(context, ReadingVoicesActivity::class.java))
                }
                handwriting = settingRow(getString(R.string.handwriting_title),
                    icon = R.drawable.ic_handwriting, kind = RowKind.PAGE) {
                    startActivity(Intent(context, HandwritingSettings::class.java))
                }
                item(translation, 0)
                item(voices, 0)
                item(handwriting, 0)
            }
            item(label("Pro Mode ဖြင့် ဘာသာပြန်ရန် မော်ဒယ် ဒေါင်းလုဒ်လုပ်စရာ မလိုပါ။ အသံထွက်ဖတ်ပြခြင်းနှင့် လက်ရေးကို စက်ထဲတွင်သာ လုပ်ဆောင်ပါသည်။",
                14f, colors.muted).apply {
                setPadding(dp(12), 0, dp(12), 0)
                setLineSpacing(dp(6).toFloat(), 1f)
            })
            group { guideRow(Help.DOWNLOADS, R.drawable.ic_help) }
        }
    }

    override fun onStart() {
        super.onStart()
        Offline.observe(this, onModel)
        handwritingModel.observe(this, onInk)
        val voice = ReadingVoices(this).selected
        voices.text = settingText(ReadingVoicesActivity.TITLE,
            voice?.let { it.title + " · " + it.gender } ?: "Choose a voice")
    }

    override fun onStop() {
        Offline.forget(onModel)
        handwritingModel.forget(onInk)
        super.onStop()
    }
}
