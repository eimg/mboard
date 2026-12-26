package org.eimg.mboard.ui

import android.app.AlertDialog
import android.content.Context
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.ProgressBar
import org.eimg.mboard.R
import org.eimg.mboard.handwriting.BurmeseInk
import org.eimg.mboard.handwriting.InkModel
import org.eimg.mboard.handwriting.InkState

internal fun Context.inkSetup(state: InkState, model: InkModel, active: () -> Boolean): LinearLayout = column().apply {
    gravity = Gravity.CENTER
    val message = when (state) {
        InkState.MISSING -> "လက်ရေးကို စက်ထဲတွင်သာ ဖတ်သည်။ Google ML Kit သို့ အသုံးပြုမှုနှင့် ချို့ယွင်းမှု အချက်အလက်များ ပို့သည်။"
        InkState.OFFLINE -> "ဒေါင်းလုဒ်လုပ်ရန် အင်တာနက် ချိတ်ဆက်ပါ။"
        InkState.CHECKING -> "မော်ဒယ် စစ်နေသည်…"
        InkState.DOWNLOADING -> "ဒေါင်းလုဒ်လုပ်နေသည်…"
        InkState.REMOVING -> "မော်ဒယ် ဖျက်နေသည်…"
        InkState.FAILED -> "အင်တာနက်နှင့် သိုလှောင်ရန် နေရာလွတ်ကို စစ်ပါ။"
        InkState.READY -> "အင်တာနက်မရှိဘဲ သုံးနိုင်ပါပြီ"
    }
    item(label(message, 14f, colors.muted).apply {
        gravity = Gravity.CENTER
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }, 0)
    when (state) {
        InkState.MISSING -> item(action("ဒေါင်းလုဒ်လုပ်ရန် · ~12 MB", true) { if (active()) model.download(context) })
        InkState.OFFLINE -> item(action("ထပ်မံဒေါင်းလုဒ်လုပ်ရန်", true) { if (active()) model.download(context) })
        InkState.FAILED -> item(action("ထပ်စမ်းရန်", true) { if (active()) model.check(context) })
        InkState.READY -> Unit
        else -> item(ProgressBar(context), width = dp(32), height = dp(32))
    }
}

class HandwritingSettings : MBoardActivity() {
    private lateinit var pack: LinearLayout
    private var confirmation: AlertDialog? = null
    private var screen = 0L
    private val listener: (InkState) -> Unit = { state ->
        confirmation?.dismiss()
        confirmation = null
        val token = ++screen
        fun live() = token == screen && !isFinishing
        pack.removeAllViews()
        pack.item(inkSetup(state, BurmeseInk, ::live), 0)
        if (state == InkState.READY) {
            pack.item(action("မော်ဒယ် ဖျက်ရန်") {
                if (!live()) return@action
                confirmation = AlertDialog.Builder(this).setTitle("မြန်မာလက်ရေးမော်ဒယ်ကို ဖျက်မလား။")
                    .setMessage("လက်ရေးဖြင့် ပြန်ရေးလိုပါက မော်ဒယ်ကို ပြန်ဒေါင်းလုဒ်လုပ်ရပါမည်။")
                    .setNegativeButton("မဖျက်ပါ", null)
                    .setPositiveButton("ဖျက်မည်") { _, _ -> if (live()) BurmeseInk.remove() }.show()
            })
        }
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        page(getString(R.string.handwriting_title)) {
            item(column().apply {
                background = tile(colors.card)
                setPadding(dp(16), dp(18), dp(16), dp(16))
                item(label(getString(R.string.burmese_handwriting), 19f, colors.ink, true).apply { gravity = Gravity.CENTER }, 0)
                pack = column()
                item(pack)
            }, 18)
            group { guideRow(Help.HANDWRITING, R.drawable.ic_help) }
        }
    }

    override fun onStart() {
        super.onStart()
        BurmeseInk.observe(this, listener)
    }

    override fun onStop() {
        screen++
        confirmation?.dismiss()
        confirmation = null
        BurmeseInk.forget(listener)
        super.onStop()
    }
}
