package org.eimg.mboard.ui

import android.graphics.Rect
import android.os.Bundle
import android.text.InputFilter
import android.text.InputType
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import org.eimg.mboard.R
import org.eimg.mboard.pro.ProClient
import org.eimg.mboard.pro.ProError
import org.eimg.mboard.speech.canRecord
import kotlin.concurrent.thread

class ProSetup : MBoardActivity() {
    private val prefs by lazy { Prefs(this) }
    private var client: ProClient? = null
    private lateinit var code: EditText
    private lateinit var connect: Button
    private lateinit var status: TextView
    private lateinit var statusRow: LinearLayout
    private lateinit var progress: ProgressBar
    private lateinit var check: ImageView
    private lateinit var voiceModel: TextView
    private lateinit var textModel: TextView

    private fun LinearLayout.modelRow(icon: Int, title: String): TextView {
        val caption = label(title, 14f, colors.muted)
        val value = label("", 15f, colors.ink, true)
        val labels = object : LinearLayout(context) {
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                // Keep both rows in the same layout when large type or a long model name needs more room.
                val nameWidth = maxOf(voiceModel.paint.measureText(voiceModel.text.toString()),
                    textModel.paint.measureText(textModel.text.toString()))
                val required = caption.paint.measureText("Voice Model") + dp(12) + nameWidth
                val stack = required > MeasureSpec.getSize(widthMeasureSpec)
                orientation = if (stack) VERTICAL else HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                value.gravity = if (stack) Gravity.START else Gravity.END
                super.onMeasure(widthMeasureSpec, heightMeasureSpec)
            }
        }
        labels.addView(caption, -2, -2)
        labels.addView(value, -1, -2)
        item(row().apply {
            minimumHeight = dp(52)
            setPaddingRelative(dp(16), dp(10), dp(16), dp(10))
            addView(ImageView(context).apply {
                setImageResource(icon)
                setColorFilter(colors.accent)
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, dp(21), dp(21))
            weighted(labels, gap = 10)
        }, 0)
        return value
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val content = page("MBoard Pro") {
            item(column().apply {
                background = tile(colors.card, 18)
                listOf(
                    "Pro ဖွင့်လျှင် Invitation Code၊ စက်၏ Public Key နှင့် အက်ပ်အတည်ပြုချက်ကို အင်တာနက်မှတစ်ဆင့် MBoard သို့ ပို့ပါမည်။",
                    "Pro တွင် ဖမ်းယူသော အသံကို စာပြောင်းရန် OpenRouter မှတစ်ဆင့် ElevenLabs သို့ ပို့ပါမည်။",
                    "စာရေးရန်၊ ပြင်ရန်၊ ဘာသာပြန်ရန် ညွှန်ကြားချက်နှင့် Pro မူကြမ်းကို OpenRouter မှတစ်ဆင့် အောက်ပါ Text Model သို့ ပို့ပါမည်။",
                    "MBoard ဆာဗာတွင် အသံနှင့် စာသားကို မသိမ်းပါ။ Zero Data Retention လမ်းကြောင်းကိုသာ သုံးပါသည်။"
                ).forEachIndexed { index, text ->
                    if (index > 0) item(View(context).apply { setBackgroundColor(colors.line) }, 0, height = 1)
                    item(label(text, 15f).apply { setPadding(dp(16), dp(12), dp(16), dp(12)) }, 0)
                }
            })
            item(column().apply {
                background = tile(colors.card, 18)
                voiceModel = modelRow(R.drawable.ic_wave, "Voice Model")
                item(View(context).apply { setBackgroundColor(colors.line) }, 0, height = 1)
                textModel = modelRow(R.drawable.ic_edit, "Text Model")
            }, 16)
            code = EditText(context).apply {
                hint = "Invitation Code"
                setSingleLine()
                filters = arrayOf(InputFilter.LengthFilter(48))
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or
                    InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
                imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
                isSaveEnabled = false
                importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
                setTextColor(colors.ink)
                setHintTextColor(colors.muted)
                background = tile(colors.card, 16)
                setPadding(dp(16), dp(12), dp(16), dp(12))
                setOnEditorActionListener { _, _, _ -> dismissInput(); true }
            }
            item(code, 16)
            status = label("", 15f).apply {
                gravity = Gravity.CENTER
                setLineSpacing(dp(5).toFloat(), 1f)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }
            progress = speechProgress()
            check = ImageView(context).apply {
                setImageResource(R.drawable.ic_check)
                setColorFilter(colors.onAccent)
                background = tile(colors.accent, 12)
                setPadding(dp(3), dp(3), dp(3), dp(3))
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }
            statusRow = row().apply {
                gravity = Gravity.CENTER
                minimumHeight = dp(50)
                for (icon in listOf(progress, check)) {
                    addView(icon, LinearLayout.LayoutParams(dp(22), dp(22)).apply { marginEnd = dp(10) })
                }
                addView(status, -2, -2)
            }
            item(statusRow, 16)
            connect = action("", true) { toggle() }
            item(connect, 16)
        }
        (content.parent as ScrollView).setOnScrollChangeListener { _, _, _, _, _ ->
            if (dragging) dismissInput()
        }
        update()
        if (prefs.proEnabled) request(null)
    }

    private var dragging = false
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        dragging = event.actionMasked == MotionEvent.ACTION_MOVE
        if (event.actionMasked == MotionEvent.ACTION_DOWN && code.hasFocus()) {
            val rect = Rect()
            if (code.getGlobalVisibleRect(rect) && !rect.contains(event.rawX.toInt(), event.rawY.toInt())) dismissInput()
        }
        return super.dispatchTouchEvent(event)
    }

    private fun dismissInput() {
        if (!code.hasFocus()) return
        code.clearFocus()
        getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(code.windowToken, 0)
    }

    private fun update(message: String = "", connecting: Boolean = false, connected: Boolean = false) {
        val enabled = prefs.proEnabled
        voiceModel.text = prefs.data.getString("proVoice", "Scribe v3")
        textModel.text = prefs.data.getString("proText", "DeepSeek V4.1 Flash")
        code.visibility = if (enabled) View.GONE else View.VISIBLE
        code.isEnabled = !connecting
        connect.isEnabled = !connecting
        connect.visibility = if (connecting) View.GONE else View.VISIBLE
        connect.text = if (enabled) "Disable Pro" else "Enable Pro"
        connect.background = ripple(if (enabled) colors.soft else colors.accent, 28)
        connect.setTextColor(if (enabled) colors.accent else colors.onAccent)

        progress.visibility = if (connecting) View.VISIBLE else View.GONE
        val confirmed = enabled && (message.isEmpty() || connected)
        check.visibility = if (confirmed) View.VISIBLE else View.GONE
        statusRow.visibility = if (message.isEmpty() && !enabled) View.GONE else View.VISIBLE
        status.setTextColor(if (connecting || confirmed) colors.accent else colors.ink)
        status.text = message.ifEmpty { if (enabled) "MBoard Pro ဖွင့်ထားပါသည်။" else "" }
        if (message.isNotEmpty()) statusRow.post {
            statusRow.requestRectangleOnScreen(Rect(0, 0, statusRow.width, statusRow.height + dp(12)))
        }
    }

    private fun toggle() {
        if (!connect.isEnabled) return
        dismissInput()
        if (prefs.proEnabled) {
            client?.cancel()
            client = null
            prefs.proEnabled = false
            return update()
        }
        val value = code.text.toString().trim()
        if (value.isEmpty()) return update("Invitation Code ထည့်ပါ။")
        if (!canRecord()) {
            requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), 1)
            return
        }
        update("ချိတ်ဆက်နေပါသည်…", connecting = true)
        request(value)
    }

    // Revalidate an existing grant without audio or text. A late status
    // response must never turn Pro back on after the user disables it.
    private fun request(value: String?) {
        val call = ProClient()
        client = call
        thread {
            val result = runCatching { if (value == null) call.status() else call.activate(value) }
            runOnUiThread {
                if (isFinishing || isDestroyed || client !== call) return@runOnUiThread
                client = null
                if (value == null && !prefs.proEnabled) return@runOnUiThread update()
                val response = result.getOrNull()
                if (response == null) {
                    val error = result.exceptionOrNull() as? ProError ?: ProError(0)
                    if (value == null && error.status == 401) prefs.proEnabled = false
                    update(error.explanation)
                    return@runOnUiThread
                }
                val voice = response.optString("asr")
                val text = response.optString("model")
                prefs.data.edit()
                    .putString("proVoice", if (voice == "elevenlabs/scribe-v3") "Scribe v3" else voice)
                    .putString("proText", if (text == "deepseek/deepseek-v4.1-flash-1214") "DeepSeek V4.1 Flash" else text)
                    .apply()
                if (value == null) return@runOnUiThread update()
                code.text.clear()
                prefs.keyboardDictation = true
                prefs.proEnabled = true
                update("ချိတ်ဆက်ပြီးပါပြီ။", connected = true)
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, results)
        if (requestCode == 1) {
            if (canRecord()) toggle() else update("Settings တွင် MBoard → Permissions → Microphone ကို ဖွင့်ပါ။")
        }
    }

    override fun onDestroy() {
        client?.cancel()
        super.onDestroy()
    }
}
