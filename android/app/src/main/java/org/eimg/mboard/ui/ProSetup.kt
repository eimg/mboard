package org.eimg.mboard.ui

import android.app.AlertDialog
import android.os.Bundle
import android.os.Handler
import android.text.InputFilter
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import org.eimg.mboard.R
import org.eimg.mboard.pro.ProClient
import org.eimg.mboard.pro.ProError
import org.eimg.mboard.pro.request
import org.eimg.mboard.speech.canRecord

class ProSetup : MBoardActivity() {
    private val prefs by lazy { Prefs(this) }
    internal var makeClient: () -> ProClient = ::ProClient
    private var client: ProClient? = null
    private var dialog: AlertDialog? = null
    private lateinit var toggle: Switch
    private lateinit var status: TextView
    private lateinit var progress: ProgressBar
    private lateinit var retry: Button
    private var awaitingPermission = false

    // Earlier versions only saved these model labels after a successful registration.
    // This hint chooses the next screen. Only a signed server response enables Pro.
    private var enrolled: Boolean
        get() = prefs.flag("proEnrolled", prefs.proEnabled || prefs.data.contains("proVoice"))
        set(value) = prefs.set("proEnrolled", value)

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
        page("MBoard Pro") {
            toggle = settingSwitch("MBoard Pro", prefs.proEnabled) { on ->
                if (on != prefs.proEnabled) {
                    if (on) begin() else disable()
                }
            }
            progress = speechProgress()
            item(row().apply {
                background = tile(colors.card, 18)
                gravity = Gravity.CENTER_VERTICAL
                addView(progress, LinearLayout.LayoutParams(dp(22), dp(22)).apply { marginStart = dp(16) })
                weighted(toggle)
            })
            status = label("", 15f).apply {
                gravity = Gravity.CENTER
                setLineSpacing(dp(5).toFloat(), 1f)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }
            item(status)
            retry = action("Retry") { if (prefs.proEnabled) request(refresh = true) else begin() }
            item(retry)

            item(column().apply {
                background = tile(colors.card, 18)
                listOf(
                    "Pro ကို ပထမဆုံးဖွင့်လျှင် Invitation Code၊ စက်၏ Public Key နှင့် အက်ပ်အတည်ပြုချက်ကို အင်တာနက်မှတစ်ဆင့် MBoard သို့ ပို့ပါမည်။",
                    "Pro တွင် ဖမ်းယူသော အသံကို စာပြောင်းရန် OpenRouter မှတစ်ဆင့် ElevenLabs သို့ ပို့ပါမည်။",
                    "စာရေးရန်၊ ပြင်ရန်၊ ဘာသာပြန်ရန် ညွှန်ကြားချက်နှင့် Pro မူကြမ်းကို OpenRouter မှတစ်ဆင့် အောက်ပါ Text Model သို့ ပို့ပါမည်။",
                    "MBoard ဆာဗာတွင် အသံနှင့် စာသားကို မသိမ်းပါ။ Zero Data Retention လမ်းကြောင်းကိုသာ သုံးပါသည်။"
                ).forEachIndexed { index, text ->
                    if (index > 0) item(View(context).apply { setBackgroundColor(colors.line) }, 0, height = 1)
                    item(label(text, 15f).apply { setPadding(dp(16), dp(12), dp(16), dp(12)) }, 0)
                }
            })
            group {
                guideRow(Help.MODES, R.drawable.ic_language)
                guideRow(Help.TRANSLATION, R.drawable.ic_translate)
            }
            item(column().apply {
                background = tile(colors.card, 18)
                voiceModel = modelRow(R.drawable.ic_wave, "Voice Model")
                item(View(context).apply { setBackgroundColor(colors.line) }, 0, height = 1)
                textModel = modelRow(R.drawable.ic_edit, "Text Model")
            }, 16)
        }
        if (prefs.proEnabled) {
            enrolled = true
            request(refresh = true)
        } else update()
    }

    private fun update(message: String = "", canRetry: Boolean = false) {
        val busy = client != null || awaitingPermission
        toggle.isChecked = prefs.proEnabled
        toggle.isEnabled = !busy || prefs.proEnabled
        progress.visibility = if (busy && dialog == null) View.VISIBLE else View.GONE
        status.text = if (busy && dialog == null) "ချိတ်ဆက်နေပါသည်…" else message
        status.visibility = if (status.text.isEmpty()) View.GONE else View.VISIBLE
        retry.visibility = if (canRetry && !busy) View.VISIBLE else View.GONE
        voiceModel.text = prefs.data.getString("proVoice", "Scribe v3")
        textModel.text = prefs.data.getString("proText", "DeepSeek V4.1 Flash")
    }

    private fun disable() {
        client?.cancel()
        client = null
        prefs.proEnabled = false
        update()
    }

    private fun begin() {
        update()
        if (enrolled) request() else invitation()
    }

    private fun invitation(message: String = "") {
        val field = privateInput(48).apply {
            hint = "Invitation Code"
            setSingleLine()
            filters = arrayOf(InputFilter.LengthFilter(48))
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or
                InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
            imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            isSaveEnabled = false
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            setOnEditorActionListener { _, _, _ ->
                clearFocus()
                getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(windowToken, 0)
                true
            }
        }
        val notice = label(message, 15f).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        val spinner = speechProgress()
        val fields = column().apply {
            setPadding(dp(22), dp(8), dp(22), 0)
            isFocusableInTouchMode = true
            item(field)
            item(row().apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(spinner, dp(22), dp(22))
                weighted(notice, gap = 8)
            })
        }
        val sheet = AlertDialog.Builder(this).setTitle("Enable MBoard Pro").setView(fields)
            .setNegativeButton("Cancel", null).setPositiveButton("Enable Pro", null).create()
        dialog = sheet
        sheet.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        sheet.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        sheet.setOnDismissListener {
            field.text.clear()
            if (dialog === sheet) dialog = null
        }
        sheet.show()
        field.requestFocus()
        val submit = sheet.getButton(AlertDialog.BUTTON_POSITIVE)
        fun showStatus(text: String, busy: Boolean) {
            notice.text = text
            notice.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
            spinner.visibility = if (busy) View.VISIBLE else View.GONE
            field.isEnabled = !busy
            submit.isEnabled = !busy
            sheet.getButton(AlertDialog.BUTTON_NEGATIVE).isEnabled = !busy
            sheet.setCancelable(!busy)
        }
        showStatus(message, false)
        submit.setOnClickListener {
            val code = field.text.toString().trim()
            if (code.length < 6) return@setOnClickListener showStatus("Invitation Code ထည့်ပါ။", false)
            showStatus("ချိတ်ဆက်နေပါသည်…", true)
            request(code = code) { showStatus(it, false) }
        }
    }

    private fun request(refresh: Boolean = false, code: String? = null, failed: ((String) -> Unit)? = null) {
        val call = makeClient()
        client = call
        update()
        call.request(Handler(mainLooper), {
            if (code != null) activate(code) else checkRegistration(resume = !refresh)
        }) done@{ result ->
            if (isFinishing || isDestroyed || client !== call) return@done
            client = null
            if (refresh && !prefs.proEnabled) return@done update()
            val response = result.getOrElse {
                val error = it as? ProError ?: ProError(0)
                if (failed != null) {
                    update()
                    return@done failed(error.explanation)
                }
                if (error.status in listOf(401, 410, 423)) prefs.proEnabled = false
                if (error.status == 410) {
                    enrolled = false
                    update()
                    return@done invitation(error.explanation)
                }
                return@done update(error.explanation, canRetry = true)
            }
            enrolled = true
            val voice = response.optString("asr")
            val text = response.optString("model")
            prefs.data.edit()
                .putString("proVoice", if (voice == "elevenlabs/scribe-v3") "Scribe v3" else voice)
                .putString("proText", if (text == "deepseek/deepseek-v4.1-flash-1214") "DeepSeek V4.1 Flash" else text)
                .apply()
            if (refresh) return@done update()
            dialog?.dismiss()
            if (canRecord()) enable() else {
                awaitingPermission = true
                update()
                requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), 1)
            }
        }
    }

    private fun enable() {
        prefs.keyboardDictation = true
        prefs.proEnabled = true
        update("ချိတ်ဆက်ပြီးပါပြီ။")
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, results)
        if (requestCode == 1 && awaitingPermission) {
            awaitingPermission = false
            if (canRecord()) enable() else update("Settings တွင် MBoard → Permissions → Microphone ကို ဖွင့်ပါ။")
        }
    }

    override fun onDestroy() {
        client?.cancel()
        dialog?.dismiss()
        super.onDestroy()
    }
}
