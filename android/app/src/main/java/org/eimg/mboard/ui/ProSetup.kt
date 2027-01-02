package org.eimg.mboard.ui

import android.app.AlertDialog
import android.app.Dialog
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.os.Bundle
import android.os.Handler
import androidx.core.widget.doAfterTextChanged
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import org.eimg.mboard.R
import org.eimg.mboard.pro.PersonalKey
import org.eimg.mboard.pro.CompatibleAPI
import org.eimg.mboard.pro.ProCapture
import org.eimg.mboard.pro.BYOKStore
import org.json.JSONObject
import java.text.DateFormat
import java.util.Date
import org.eimg.mboard.pro.ProClient
import org.eimg.mboard.pro.ProError
import org.eimg.mboard.pro.ProProblem
import org.eimg.mboard.pro.request
import org.eimg.mboard.speech.canRecord

class ProSetup : MBoardActivity() {
    companion object {
        internal const val FROM_SETUP = "org.eimg.mboard.PRO_FROM_SETUP"
    }

    private val prefs by lazy { Prefs(this) }
    internal var makeClient: () -> ProClient = { ProClient(this) }
    private var client: ProClient? = null
    private var dialog: Dialog? = null
    private var modelDialog: Dialog? = null
    private var writingDialog: Dialog? = null
    private lateinit var toggle: Switch
    private lateinit var status: TextView
    private lateinit var progress: ProgressBar
    private lateinit var retry: Button
    private lateinit var quota: QuotaPanel
    private lateinit var byok: Button
    private var permissionResult: ((Boolean) -> Unit)? = null
    private var cancelSample: (() -> Unit)? = null
    private var microphoneHint: View? = null
    private var snapshot: QuotaDisplay? = null
    private var updated = ""
    private var stale = false
    internal lateinit var credential: BYOKStore
    private val awaitingPermission get() = permissionResult != null

    private fun discardStaleSetup() {
        snapshot = null
        dialog?.dismiss()
        update()
    }

    private lateinit var voiceModel: TextView
    private lateinit var textModel: TextView

    private fun LinearLayout.modelRow(icon: Int, title: String): TextView {
        val caption = label(title, 15f, colors.ink)
        val value = label("", 15f, colors.muted)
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
        if (!::credential.isInitialized) credential = PersonalKey(this)
        // The earlier picker could select BYOK before the first key had been saved.
        if (prefs.personal && !credential.exists()) prefs.personal = false
        page("MBoard Pro") {
            group {
                toggle = settingSwitch("MBoard Pro", prefs.proEnabled) { on ->
                    if (on != prefs.proEnabled) {
                        if (on) begin() else disable()
                    }
                }
                progress = speechProgress()
                item(row().apply {
                    addView(progress, LinearLayout.LayoutParams(dp(22), dp(22)).apply { marginStart = dp(16) })
                    weighted(toggle)
                }, 0)
                quota = QuotaPanel(this@ProSetup) { request(refresh = true) }
                item(quota, 0)
                byok = settingRow("BYOK", icon = R.drawable.ic_key, kind = RowKind.PAGE) { byokDialog() }
                item(byok, 0)
            }
            status = label("", 15f).apply {
                gravity = Gravity.CENTER
                setLineSpacing(dp(5).toFloat(), 1f)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }
            item(status)
            retry = action("Retry") { if (prefs.proEnabled) request(refresh = true) else begin() }
            item(retry)

            group {
                voiceModel = modelRow(R.drawable.ic_wave, "Voice Model")
                textModel = modelRow(R.drawable.ic_edit, "Text Model")
            }
            group {
                item(settingRow(WRITING_PREFERENCES, icon = R.drawable.ic_edit, kind = RowKind.PAGE) {
                    writingDialog = writingPreferences(prefs).also { it.show() }
                }, 0)
                guideRow(Help.PRO, R.drawable.ic_help)
            }
        }
        if (prefs.proEnabled) {
            if (!prefs.personal) prefs.managedEnrolled = true
            request(refresh = true)
        } else {
            update()
            if (state == null && intent.getBooleanExtra(FROM_SETUP, false) &&
                !prefs.personal && !prefs.managedEnrolled) invitation()
        }
    }

    private fun update(message: String = "", canRetry: Boolean = false) {
        val busy = client != null || awaitingPermission
        toggle.isChecked = prefs.proEnabled
        toggle.isEnabled = !busy || prefs.proEnabled
        progress.visibility = if (busy && dialog == null) View.VISIBLE else View.GONE
        status.text = if (busy && dialog == null) "ချိတ်ဆက်နေပါသည်…" else message
        status.visibility = if (status.text.isEmpty()) View.GONE else View.VISIBLE
        retry.visibility = if (canRetry && !busy) View.VISIBLE else View.GONE
        val personal = prefs.personal
        val enabled = prefs.proEnabled
        toggle.text = proCaption(personal)
        byok.text = settingText("BYOK", if (personal) prefs.text("personalProvider", ProClient.providers.first())
            else "Bring Your Own Key")
        byok.isEnabled = !busy || (enabled && !awaitingPermission)
        quota.visibility = if (enabled) View.VISIBLE else View.GONE
        if (enabled) quota.show(snapshot, updated, stale, busy)
        voiceModel.text = if (personal) modelName(prefs.text("personalVoice", "—").orEmpty())
            else prefs.text("proVoice", "Scribe v3")
        textModel.text = if (personal) modelName(prefs.text("personalText", "—").orEmpty())
            else prefs.text("proText", "DeepSeek V4.1 Flash")
    }

    private fun updateQuota(response: JSONObject, personal: Boolean) {
        stale = false
        snapshot = quotaDisplay(response.optJSONObject("quota"), personal)
        updated = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date())
    }

    private fun stopUsingKey(deleting: Boolean) {
        if (deleting) {
            prefs.profileChanged(null, null, null)
        }
        if (!prefs.personal) return update()
        val resume = !deleting && prefs.resumeInvitation && prefs.managedEnrolled
        prefs.personal = false
        snapshot = null
        if (resume) request() else update()
    }

    private fun modelName(id: String): String =
        id.substringAfterLast('/').split('-', '_', ':', ' ').filter { it.isNotEmpty() }.joinToString(" ") { word ->
            when (word.lowercase()) {
                "gpt", "asr", "stt", "glm" -> word.uppercase()
                "deepseek" -> "DeepSeek"
                "openai" -> "OpenAI"
                "qwen" -> "Qwen"
                "llama" -> "Llama"
                else -> if (word != word.lowercase() || (word.startsWith("o") && word.getOrNull(1)?.isDigit() == true))
                    word else word.replaceFirstChar { it.uppercase() }
            }
        }

    private fun chooseModel(title: String, values: List<String>, selected: String, choose: (String) -> Unit) {
        val window = modelPicker(title, values, selected, ::modelName, choose)
        modelDialog = window
        window.setOnDismissListener { if (modelDialog === window) modelDialog = null }
        window.show()
    }

    private fun byokDialog() {
        client?.cancel()
        client = null
        update()
        var revision = prefs.personalRevision
        var session = prefs.proSession
        var saved = runCatching { credential.read() }.getOrNull()
        val fields = pageColumn().apply {
            setPadding(dp(16), 0, dp(16), dp(32))
            isFocusableInTouchMode = true
        }
        val scroll = ScrollView(this).apply {
            addView(fields, FrameLayout.LayoutParams(-1, -2, Gravity.CENTER_HORIZONTAL))
        }
        val sheet = proPage("BYOK", scroll)
        dialog = sheet
        val errorColor = if (night) 0xFFFF8982.toInt() else 0xFFAE2020.toInt()
        val provider = ProviderRow(this, saved?.optString("provider"))
        fun custom() = provider.selected == CompatibleAPI.NAME
        val urlRow = column().apply { visibility = if (custom()) View.VISIBLE else View.GONE }
        fun identifier(title: String, limit: Int) = EditText(this).apply {
            hint = title
            setSingleLine()
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or EditorInfo.IME_FLAG_NO_EXTRACT_UI
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            isSaveEnabled = false
            requireWholeEdits(limit)
            setTextColor(colors.ink)
            setHintTextColor(colors.placeholder())
            textSize = 16f
            minimumHeight = dp(56)
            setPaddingRelative(dp(16), dp(12), dp(16), dp(12))
            background = null
            setOnEditorActionListener { _, _, _ -> dismissByokKeyboard(); true }
        }
        val url = identifier("Base URL", 1024).apply {
            if (custom()) {
                setText(saved?.optString("baseURL"))
                urlRow.item(this, 0)
            }
        }
        fun endpoint() = if (custom()) CompatibleAPI.endpoint(url.text.toString()) else null
        val field = EditText(this).apply {
            setSingleLine()
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD or
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or
                EditorInfo.IME_FLAG_NO_EXTRACT_UI
            isSaveEnabled = false
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            // A prefix could itself pass validation, especially in a masked field.
            requireWholeEdits(512)
            setOnEditorActionListener { _, _, _ -> dismissByokKeyboard(); true }
            setTextColor(colors.ink)
            setHintTextColor(colors.placeholder())
            textSize = 16f
            minimumHeight = dp(56)
            background = null
            setPaddingRelative(dp(16), dp(12), dp(16), dp(12))
            setCompoundDrawablesRelativeWithIntrinsicBounds(
                getDrawable(R.drawable.ic_key)?.mutate()?.apply { setTint(colors.muted) }, null, null, null)
            compoundDrawablePadding = dp(12)
        }
        val test = settingRow("Test Connection") {}.apply {
            minimumHeight = dp(52)
            setTextColor(android.content.res.ColorStateList(
                arrayOf(intArrayOf(android.R.attr.state_enabled), intArrayOf()),
                intArrayOf(colors.accent, colors.muted)))
        }
        val spinner = speechProgress()
        val notice = label("", 14f).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            setLineSpacing(dp(4).toFloat(), 1f)
            compoundDrawablePadding = dp(8)
        }
        val feedbackRow = row().apply {
            setPaddingRelative(dp(16), dp(12), dp(16), dp(12))
            minimumHeight = dp(52)
            addView(spinner, dp(20), dp(20))
            weighted(notice)
        }
        fun feedback(text: String = "", busy: Boolean = false, connected: Boolean = false) {
            val success = if (night) 0xFF81DEA8.toInt() else 0xFF137342.toInt()
            spinner.visibility = if (busy) View.VISIBLE else View.GONE
            notice.setPaddingRelative(if (busy) dp(10) else 0, 0, 0, 0)
            notice.setTextColor(if (busy) colors.muted else if (connected) success else errorColor)
            val check = if (connected) getDrawable(R.drawable.ic_check)?.mutate()?.apply { setTint(success) } else null
            notice.setCompoundDrawablesRelativeWithIntrinsicBounds(check, null, null, null)
            feedbackRow.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
            notice.text = text
        }
        val retryModels = settingRow("Retry") {}
        val manualSwitch = settingSwitch("Enter Model IDs Manually", false) {}
        fields.group {
            item(provider, 0)
            item(urlRow, 0)
            item(field, 0)
            item(manualSwitch, 0)
            item(feedbackRow, 0)
            item(test, 0)
            item(retryModels, 0)
        }
        val disclosure = byokFooter("")
        fields.item(disclosure)
        fun isCurrentSetup(): Boolean {
            if (dialog !== sheet || isFinishing || isDestroyed) return false
            if (prefs.personalRevision == revision && prefs.proSession == session) return true
            closeKeyDialog(sheet)
            snapshot = null
            update()
            return false
        }
        fun existing() = saved?.takeIf {
            it.optString("provider") == provider.selected && (!custom() || endpoint() != null && endpoint() == it.opt("baseURL"))
        }
        fun showingSaved() = field.text.isEmpty() && existing() != null
        fun candidate() = if (field.text.isEmpty()) existing()?.optString("key").orEmpty()
            else field.text.toString().trim()
        val manualRows = column()
        fields.item(manualRows, 0)
        val manualText = identifier("Text Model ID", 256)
        val manualVoice = identifier("Voice Model ID (optional)", 256)
        val idForm = column().apply {
            group {
                item(manualText, 0)
                item(manualVoice, 0)
            }
            item(byokFooter("Use exact IDs if your server has no model list. Leave Voice Model ID blank for offline dictation. Verify each remote model before saving."))
        }
        val modelRows = column()
        val controls = column()
        fields.item(modelRows, 0)
        val permission = column().apply {
            visibility = View.GONE
            item(byokFooter("မိုက်ခရိုဖုန်း အသုံးပြုခွင့် လိုအပ်ပါသည်။", errorColor).apply {
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            })
            item(action("Open Settings") {
                val settings = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                try {
                    startActivity(settings)
                } catch (_: android.content.ActivityNotFoundException) {
                    Toast.makeText(context, "Settings → MBoard → Permissions → Microphone", Toast.LENGTH_LONG).show()
                }
            })
        }
        microphoneHint = permission
        fields.item(permission, 0)
        fields.item(controls, 0)
        var voice = ""
        var writing = ""
        var reasoning = false
        var voices = emptyList<String>()
        var writings = emptyList<String>()
        var tested: JSONObject? = null
        var manual = false
        var updatingIDs = false
        fun reasoningMode() = tested?.optJSONObject("catalog")?.optJSONObject("reasoning")?.optString(writing)
        fun adjustable() = reasoningMode() == "optional" || reasoningMode() == "minimum"
        fun restoreModels() {
            voice = if (custom() && !showingSaved()) "" else existing()?.optString("voice").orEmpty()
            writing = if (custom() && !showingSaved()) "" else existing()?.optString("writing").orEmpty()
            reasoning = showingSaved() && existing()?.opt("reasoning") == true
            if (manual && voice.isEmpty()) voice = CompatibleAPI.OFFLINE
        }

        fun store(profile: JSONObject): Boolean {
            if (runCatching { credential.save(profile) }.isFailure) {
                feedback(getString(R.string.pro_key_save_failed))
                scroll.smoothScrollTo(0, 0)
                return false
            }
            saved = profile
            reasoning = profile.opt("reasoning") == true
            prefs.profileChanged(profile.getString("provider"), profile.getString("voice"), profile.getString("writing"))
            revision = prefs.personalRevision
            session = prefs.proSession
            return true
        }

        // optBoolean would also treat the string "true" as consent.
        fun savedPolicy() = existing()?.opt("providerPolicy") as? Boolean
        fun keepingZDR() = showingSaved() && provider.selected == "OpenRouter" && savedPolicy() != true
        fun needsPolicyConsent(): Boolean {
            if (!showingSaved() || savedPolicy() == true || (voice == saved?.opt("voice") && writing == saved?.opt("writing"))) return false
            val zdr = tested?.optJSONObject("catalog")?.optJSONObject("zdr") ?: return true
            fun supports(kind: String, id: String): Boolean {
                val models = zdr.optJSONArray(kind) ?: return false
                return (0 until models.length()).any { models.opt(it) == id }
            }
            return provider.selected != "OpenRouter" || !supports("voices", voice) || !supports("writings", writing)
        }

        fun profile() = JSONObject().put("provider", provider.selected).put("key", candidate())
            .put("providerPolicy", if (showingSaved()) savedPolicy() else true)
            .put("voice", voice).put("writing", writing)
            .put("reasoning", if (adjustable()) reasoning else null)
            .put("baseURL", endpoint())
            .put("manualModels", if (manual) true else null)

        fun valid(): Boolean {
            if (!manual) return voice in voices && writing in writings
            val api = CompatibleAPI(this, profile())
            return api.validCredentials() && api.validID(writing) &&
                (manualVoice.text.isEmpty() || api.validID(voice))
        }

        fun canSave() = valid() && (!manual || CompatibleAPI(this, profile()).verifiedModels())

        fun activate(response: JSONObject, toggle: Switch) {
            val choice = profile()
            fun commit() {
                if (!isCurrentSetup() || candidate() != choice.getString("key") ||
                    provider.selected != choice.getString("provider") || endpoint() != choice.opt("baseURL") ||
                    voice != choice.opt("voice") || writing != choice.opt("writing") ||
                    manual != choice.optBoolean("manualModels") || !canSave() || needsPolicyConsent()) return
                if (!store(choice)) {
                    toggle.isChecked = false
                    return
                }
                prefs.personal = true
                updateQuota(response, true)
                closeKeyDialog(sheet)
                enable()
            }
            withMicrophone(::commit) {
                if (isCurrentSetup()) {
                    toggle.isChecked = false
                    permission.visibility = View.VISIBLE
                    permission.post { scroll.smoothScrollTo(0, permission.bottom - scroll.height) }
                    update()
                }
            }
        }

        fun renderModels() {
            cancelSample?.invoke()
            cancelSample = null
            modelRows.removeAllViews()
            val name = provider.selected
            val policy = when {
                keepingZDR() -> "အသံနှင့် စာအတွက် Zero Data Retention လမ်းကြောင်းကိုသာ သုံးပါသည်။"
                name == "Google Gemini" -> "Google က အသံနှင့် စာကို သိမ်းထားနိုင်ပြီး အခမဲ့သုံးလျှင် AI လေ့ကျင့်ရန်ပါ သုံးနိုင်ပါသည်။"
                name == "Hugging Face" -> "Inference Providers ခွင့်ပါသော Token ကို သုံးပါ။ Hugging Face မှတစ်ဆင့် အသုံးပြုသော Provider များက အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
                else -> "$name ၏ မူဝါဒအရ အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
            }
            disclosure.text = if (custom()) getString(R.string.compatible_key_disclosure)
                else getString(R.string.pro_key_disclosure, name, policy)
            val returning = showingSaved()
            val selected = prefs.personal && returning
            if (!returning && tested == null && !manual) return
            fun changed() {
                if (!returning || !valid()) {
                    renderModels()
                    return
                }
                fun saveModels(acceptPolicy: Boolean = false) {
                    if (!isCurrentSetup() || !showingSaved() || !canSave()) return
                    val choice = profile()
                    if (needsPolicyConsent()) {
                        if (!acceptPolicy) return
                        choice.put("providerPolicy", true)
                    }
                    if (store(choice)) {
                        feedback()
                        update()
                    } else if (!manual) restoreModels()
                    renderModels()
                }
                if (!needsPolicyConsent()) saveModels()
                else AlertDialog.Builder(this@ProSetup).setTitle("Change BYOK Settings?")
                    .setMessage("ပြောင်းလဲမှုကို သိမ်းလျှင် Provider ၏ မူဝါဒအတိုင်း အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။ Zero Data Retention ကို အာမမခံပါ။")
                    .setNegativeButton("Cancel") { _, _ -> restoreModels(); renderModels() }
                    .setOnCancelListener { restoreModels(); renderModels() }
                    .setPositiveButton("Save Changes") { _, _ -> saveModels(acceptPolicy = true) }.show()
            }
            fun LinearLayout.choice(title: String, icon: Int, options: List<String>, current: String, select: (String) -> Unit) {
                item(settingRow(title, modelName(current), icon, RowKind.PAGE) {
                    if (!isCurrentSetup()) return@settingRow
                    cancelSample?.invoke()
                    field.dismissByokKeyboard()
                    chooseModel(title, options, current) { id ->
                        if (!isCurrentSetup()) return@chooseModel
                        select(id)
                        changed()
                    }
                }.apply { isEnabled = options.isNotEmpty() }, 0)
            }
            if (!manual) modelRows.group {
                choice("Voice Model", R.drawable.ic_wave, voices, voice) { voice = it }
                choice("Text Model", R.drawable.ic_edit, writings, writing) { writing = it }
                if (adjustable()) {
                    lateinit var toggleReasoning: Switch
                    toggleReasoning = settingSwitch("Reasoning", reasoning) { on ->
                        if (!toggleReasoning.isAttachedToWindow || !isCurrentSetup()) return@settingSwitch
                        reasoning = on
                        changed()
                    }
                    toggleReasoning.isEnabled = valid()
                    item(toggleReasoning, 0)
                }
            }
            if (tested != null && !valid()) {
                val missing = when {
                    voice !in voices && writing !in writings -> ProProblem.BOTH_MODELS
                    voice !in voices -> ProProblem.VOICE_MODEL
                    else -> ProProblem.TEXT_MODEL
                }
                modelRows.item(byokFooter(missing.explanation(provider.selected), errorColor))
            } else if (reasoningMode() == "required") {
                modelRows.item(byokFooter("ဤ Text Model တွင် Reasoning ကို ပိတ်၍ မရပါ။"))
            } else if (adjustable()) {
                val note = "Reasoning ဖွင့်လျှင် ရလဒ်ပိုကောင်းနိုင်ပါသည်။ အချိန်ပိုကြာပြီး ကုန်ကျစရိတ် ပိုများနိုင်ပါသည်။"
                val minimum = if (reasoningMode() == "minimum") " ပိတ်ထားလျှင် အနည်းဆုံးအဆင့်ဖြင့် သုံးပါမည်။" else ""
                modelRows.item(byokFooter(note + minimum))
            }
            lateinit var use: Switch
            use = settingSwitch("Use BYOK", selected) { on ->
                if (!use.isAttachedToWindow || !isCurrentSetup()) return@settingSwitch
                if (on && canSave()) {
                    if (manual) activate(JSONObject(), use) else tested?.let { activate(it, use) }
                }
                else if (!on && selected) {
                    closeKeyDialog(sheet)
                    stopUsingKey(false)
                }
            }
            val save = settingRow("Save Models") {
                if (it.isAttachedToWindow && isCurrentSetup() && showingSaved() && canSave()) changed()
            }
            fun enableActions(busy: Boolean) {
                val ready = !busy && canSave()
                use.isEnabled = selected || ready
                save.isEnabled = ready
            }
            if (custom()) {
                val config = profile()
                compatibleTests(modelRows, config, valid(), permission, ::enableActions) {
                    isCurrentSetup() && (manual || tested != null) && config.opt("baseURL") == endpoint() &&
                        config.opt("key") == candidate() && config.opt("voice") == voice && config.opt("writing") == writing
                }
            } else enableActions(false)
            modelRows.group {
                if (returning && custom() && (manual != (saved?.opt("manualModels") == true) ||
                    (manual && (voice != saved?.opt("voice") || writing != saved?.opt("writing"))))) item(save, 0)
                item(use, 0)
            }
            if (!selected) {
                val notice = if (keepingZDR()) {
                    "Use BYOK ပြန်ဖွင့်လျှင် သင့် Key မှ ကုန်ကျနိုင်ပါသည်။"
                } else {
                    "Use BYOK ဖွင့်လျှင် အသံနှင့် ရွေးချယ်ပို့သော စာကို " +
                        provider.selected + " သို့ ပို့ရန် သဘောတူပါသည်။ သင့် Key မှ ကုန်ကျနိုင်ပြီး Zero Data Retention ကို အာမမခံပါ။"
                }
                modelRows.item(byokFooter(notice))
            }
        }

        fun checkKey() {
            if (!isCurrentSetup() || manual) return
            val name = provider.selected
            val key = candidate()
            val returning = showingSaved()
            if (key.isEmpty() || client != null) return
            val call = makeClient()
            client = call
            test.isEnabled = false
            retryModels.visibility = View.GONE
            test.visibility = View.GONE
            feedback(if (returning) "Model များ ပြန်စစ်နေပါသည်…" else "ချိတ်ဆက်နေပါသည်…", busy = true)
            val config = if (custom()) profile() else null
            call.request(Handler(mainLooper), {
                if (config == null) testKey(name, key, returning) else compatibleCatalog(config)
            }) done@{ result ->
                if (client !== call || !isCurrentSetup()) return@done
                client = null
                if (provider.selected != name || candidate() != key) return@done
                val response = result.getOrNull()
                val options = response?.optJSONObject("catalog")
                fun choices(tag: String): List<String> {
                    val values = options?.optJSONArray(tag) ?: return emptyList()
                    return List(values.length()) { values.optString(it) }.filter { it.isNotBlank() }
                }
                val speech = choices("voices")
                val text = choices("writings")
                if (options?.optString("provider") != name || speech.isEmpty() || text.isEmpty()) {
                    val problem = when (val failure = result.exceptionOrNull()) {
                        is ProError -> failure.problem
                        is java.io.IOException -> ProProblem.UNAVAILABLE
                        else -> ProProblem.CATALOG
                    }
                    feedback(problem.explanation(name))
                    if (returning) retryModels.visibility = View.VISIBLE else {
                        test.visibility = View.VISIBLE
                        test.isEnabled = true
                    }
                    return@done
                }
                voices = speech
                writings = text
                if (voice.isEmpty()) voice = voices.first()
                if (writing.isEmpty()) writing = writings.first()
                tested = response
                if (returning) feedback() else feedback(
                    "Connected\nKey နှင့် Model စာရင်းကိုသာ စစ်ထားပါသည်။ အသံနှင့် စာ ပို့သုံးရာတွင် အသုံးပြုခွင့်နှင့် လက်ကျန်ငွေ လိုနိုင်ပါသည်။",
                    connected = true)
                renderModels()
            }
        }

        fun invalidate(useManual: Boolean = custom() && showingSaved() && existing()?.opt("manualModels") == true) {
            if (dialog !== sheet) return
            client?.cancel()
            client = null
            tested = null
            manual = useManual
            manualSwitch.visibility = if (custom()) View.VISIBLE else View.GONE
            manualSwitch.isChecked = manual
            manualSwitch.isEnabled = custom() && CompatibleAPI(this, profile()).validCredentials()
            voices = emptyList()
            writings = emptyList()
            restoreModels()
            manualRows.removeAllViews()
            if (manual) {
                updatingIDs = true
                manualText.setText(writing)
                manualVoice.setText(voice.takeUnless { it == CompatibleAPI.OFFLINE })
                updatingIDs = false
                manualRows.item(idForm, 0)
            }
            feedback()
            permission.visibility = View.GONE
            field.hint = existing()?.let { "API Key   ••••" + it.getString("key").takeLast(4) } ?: "API Key"
            test.isEnabled = candidate().isNotEmpty() && (!custom() || endpoint() != null)
            test.alpha = if (test.isEnabled) 1f else 0.55f
            test.visibility = if (showingSaved() || manual) View.GONE else View.VISIBLE
            retryModels.visibility = View.GONE
            controls.visibility = if (showingSaved() || saved == null) View.VISIBLE else View.GONE
            renderModels()
            if (showingSaved() && !manual) checkKey()
        }
        manualSwitch.setOnCheckedChangeListener { _, on ->
            if (manual != on && custom() && isCurrentSetup()) invalidate(on)
        }
        fun editIDs() {
            if (!manual || updatingIDs || !isCurrentSetup()) return
            writing = manualText.text.toString()
            voice = manualVoice.text.toString().ifEmpty { CompatibleAPI.OFFLINE }
            val api = CompatibleAPI(this, profile())
            if ((writing.isNotEmpty() && !api.validID(writing)) ||
                (manualVoice.text.isNotEmpty() && !api.validID(voice))) {
                feedback("Start each ID with a letter or number and use only letters, numbers or . _ / : + -")
            } else feedback()
            renderModels()
        }
        manualText.doAfterTextChanged { editIDs() }
        manualVoice.doAfterTextChanged { editIDs() }
        var switching = false
        field.doAfterTextChanged { if (!switching) invalidate() }
        url.doAfterTextChanged {
            if (!switching) {
                if (field.text.isEmpty()) invalidate() else field.text.clear()
            }
        }
        provider.onChange = {
            switching = true
            field.text.clear()
            urlRow.removeAllViews()
            urlRow.visibility = if (custom()) View.VISIBLE else View.GONE
            url.setText(if (custom()) saved?.optString("baseURL") else "")
            if (custom()) urlRow.item(url, 0)
            switching = false
            invalidate()
        }
        provider.setOnClickListener {
            if (isCurrentSetup()) {
                cancelSample?.invoke()
                field.dismissByokKeyboard()
                provider.showChoices()
            }
        }
        test.setOnClickListener {
            if (url.hasFocus()) url.dismissByokKeyboard() else field.dismissByokKeyboard()
            checkKey()
        }
        retryModels.setOnClickListener { checkKey() }
        if (saved != null || credential.exists()) controls.group {
            item(settingRow("Delete Key") {
                cancelSample?.invoke()
                AlertDialog.Builder(this@ProSetup).setTitle("Delete Key?")
                    .setMessage("ဤစက်မှသာ Key ကို ဖျက်ပါမည်။ Provider တွင် Key မပျက်ပါ။")
                    .setNegativeButton("Cancel", null).setPositiveButton("Delete Key") delete@{ _, _ ->
                        if (!isCurrentSetup()) return@delete
                        // The lookup can renew registration and send the key again during removal.
                        client?.cancel()
                        client = null
                        val removed = runCatching { credential.remove() }.isSuccess
                        // Either the encrypted file or its Keystore entry can be gone.
                        // Never let an in-memory copy revive an unreadable profile.
                        if (removed || runCatching { credential.read() }.isFailure) {
                            closeKeyDialog(sheet)
                            stopUsingKey(true)
                            if (!removed) update(getString(R.string.pro_key_delete_failed))
                        } else {
                            feedback(getString(R.string.pro_key_delete_failed))
                            scroll.smoothScrollTo(0, 0)
                            if (showingSaved() && tested == null) retryModels.visibility = View.VISIBLE
                            test.isEnabled = candidate().isNotEmpty()
                        }
                    }.show()
            }.apply {
                setTextColor(errorColor)
                setCompoundDrawablesRelativeWithIntrinsicBounds(
                    getDrawable(R.drawable.ic_trash)?.mutate()?.apply { setTint(errorColor) }, null, null, null)
            }, 0)
        }
        invalidate()
        if (saved == null && credential.exists()) feedback(ProProblem.SAVED_KEY.explanation())

        sheet.setOnDismissListener {
            modelDialog?.dismiss()
            if (microphoneHint === permission) microphoneHint = null
            if (dialog === sheet) closeKeyDialog(sheet)
            field.text.clear()
        }
        sheet.show()
    }

    // Capture one phrase in the app. Neither optional test changes activation or billing.
    private fun compatibleTests(modelRows: LinearLayout, candidate: JSONObject, ready: Boolean,
                                permission: View, enableActions: (Boolean) -> Unit, current: () -> Boolean) {
        val api = CompatibleAPI(this, candidate)
        val result = byokFooter("", colors.ink).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        val buttons = linkedMapOf<Boolean, Button>()
        var sample: ProClient? = null
        var capture: ProCapture? = null
        var testingVoice = false
        val cancel = settingRow("Cancel Test") { cancelSample?.invoke() }
        fun refresh() {
            enableActions(sample != null)
            cancel.visibility = if (sample != null) View.VISIBLE else View.GONE
            result.visibility = if (result.text.isEmpty()) View.GONE else View.VISIBLE
            buttons.forEach { (audio, button) ->
                val title = if (audio) "Test Voice" else "Test Text"
                val caption = when {
                    audio && capture != null -> "Stop and Send"
                    sample != null && testingVoice == audio -> "Testing…"
                    else -> title
                }
                val (label, color) = when (api.state(audio)) {
                    CompatibleAPI.Check.UNTESTED -> "○ Untested" to colors.muted
                    CompatibleAPI.Check.VERIFIED -> "✓ Verified" to if (night) 0xFF81DEA8.toInt() else 0xFF137342.toInt()
                    CompatibleAPI.Check.INCOMPATIBLE -> "⚠ Incompatible" to if (night) 0xFFFFBD79.toInt() else 0xFF994700.toInt()
                }
                button.text = settingText(caption, label, color)
                button.isEnabled = ready && (sample == null || (audio && capture != null))
            }
        }
        cancelSample = {
            sample?.cancel()
            sample = null
            capture?.cancel()
            capture = null
            result.text = ""
            refresh()
        }
        fun start(audio: Boolean) {
            if (!current() || !ready) return
            if (sample != null) { if (audio) capture?.stop(); return }
            val call = makeClient()
            sample = call
            testingVoice = audio
            result.text = ""
            refresh()
            fun live() = sample === call && current()
            fun upload(pcm: ByteArray?) {
                if (!live()) { pcm?.fill(0); return }
                capture = null
                result.text = ""
                refresh()
                call.request(Handler(mainLooper), {
                    try { compatibleTest(candidate, pcm) } finally { pcm?.fill(0) }
                }) done@{ response ->
                    if (!live()) return@done
                    sample = null
                    result.text = response.getOrNull()?.optString("text")?.ifEmpty { "No speech detected. Try again." }
                        ?: (response.exceptionOrNull() as? ProError)?.explanation(CompatibleAPI.NAME)
                        ?: "Test failed. Check the server and try again."
                    refresh()
                }
            }
            if (!audio) return upload(null)
            withMicrophone({
                if (live()) {
                    var sent = false
                    val mic = ProCapture(applicationContext, false, {}, { bytes ->
                        sent = true
                        upload(bytes)
                    }, { message ->
                        if (!sent && live()) {
                            capture = null
                            sample = null
                            result.text = message ?: "No speech detected. Try again."
                            refresh()
                        }
                    })
                    capture = mic
                    result.text = "Listening…"
                    refresh()
                    mic.start()
                }
            }, {
                if (live()) {
                    sample = null
                    permission.visibility = View.VISIBLE
                    refresh()
                }
            })
        }
        val title = if (candidate.opt("manualModels") == true) "Verify models" else "Optional tests"
        modelRows.group("$title · May use API credits") {
            for (audio in listOf(true, false)) {
                if (audio && candidate.optString("voice") == CompatibleAPI.OFFLINE) continue
                val button = settingRow("") { if (it.isAttachedToWindow) start(audio) }
                buttons[audio] = button
                item(button, 0)
            }
            item(cancel, 0)
        }
        modelRows.item(result)
        val voiceNote = if (candidate.optString("voice") == CompatibleAPI.OFFLINE)
            "Dictation stays on device. Voice Instruction sends the transcript and draft for writing. "
            else "Test Voice sends one recorded phrase. "
        modelRows.item(byokFooter(voiceNote + "Test Text sends a sample sentence. Successful tests and keyboard requests verify each model for that task."))
        refresh()
    }

    private fun closeKeyDialog(sheet: Dialog) {
        cancelSample?.invoke()
        cancelSample = null
        dialog = null
        client?.cancel()
        client = null
        permissionResult = null
        sheet.dismiss()
    }

    private fun disable() {
        client?.cancel()
        client = null
        prefs.proEnabled = false
        snapshot = null
        update()
    }

    private fun begin() {
        update()
        if (prefs.personal) {
            if (prefs.data.contains("personalVoice")) request() else byokDialog()
        } else if (prefs.managedEnrolled) request() else invitation()
    }

    private enum class InviteReason { REQUIRED, VERIFICATION_FAILED }

    private fun requestInvite(reason: InviteReason) {
        val subject = if (reason == InviteReason.VERIFICATION_FAILED)
            "MBoard Pro Invite Code request (Android verification failed)"
        else "MBoard Pro Invite Code request (Android)"
        val uri = Uri.parse("mailto:$SUPPORT_EMAIL?subject=" + Uri.encode(subject))
        runCatching { startActivity(Intent(Intent.ACTION_SENDTO, uri)) }.onFailure {
            AlertDialog.Builder(this).setTitle("Request Invite Code")
                .setMessage("Invite Code တောင်းရန် ဒီလိပ်စာကို အီးမေးလ် ပို့နိုင်ပါတယ်။\n\n$SUPPORT_EMAIL")
                .setPositiveButton("Copy Email") { _, _ -> copyPrivate(SUPPORT_EMAIL) }
                .setNegativeButton("Cancel", null).show()
        }
    }

    private fun invitation(message: String = "", reason: InviteReason? = null) {
        val needsCode = reason != null
        val field = privateInput(48).apply {
            hint = "Invite Code"
            setSingleLine()
            requireWholeEdits(48)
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
        var inviteReason = reason ?: InviteReason.REQUIRED
        val contact = action("Request Invite Code") { requestInvite(inviteReason) }
        val alternative = action("Use Your Own API Key") {
            dialog?.dismiss()
            byokDialog()
        }
        val notice = label(message, 15f).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        val spinner = speechProgress()
        val fields = column().apply {
            setPadding(dp(22), dp(8), dp(22), 0)
            isFocusableInTouchMode = true
            val intro = when (reason) {
                InviteReason.VERIFICATION_FAILED -> "Android မှတစ်ဆင့် ဤစက်ကို အတည်မပြုနိုင်ပါ။ Invite Code ထည့်ပါ သို့မဟုတ် Request Invite Code ဖြင့် အကူအညီ တောင်းပါ။"
                InviteReason.REQUIRED -> ProProblem.INVITE_REQUIRED.explanation()
                null -> "Pro သုံးနိုင်တဲ့ စက်တွေမှာ အခမဲ့ သုံးနိုင်ပါတယ်။"
            }
            item(label(intro, 15f))
            if (needsCode) item(field)
            item(row().apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(spinner, dp(22), dp(22))
                weighted(notice, gap = 8)
            })
            if (needsCode) {
                item(contact)
                item(alternative)
            }
            val details = if (needsCode) "Invite Code၊ စက်၏ Public Key နှင့် လိုအပ်ပါက အတည်ပြုချက်ကို "
                          else "စက်၏ Public Key နှင့် အတည်ပြုချက်ကို "
            item(label(details + "MBoard သို့ ပို့ပါမည်။ Pro သုံးချိန်တွင် အသံနှင့် သင်ရွေးချယ်ပို့သော Draft ကို MBoard မှတစ်ဆင့် ပြင်ပ AI ဝန်ဆောင်မှုများသို့ ပို့ပါမည်။", 14f, colors.muted))
        }
        val sheet = AlertDialog.Builder(this).setTitle("Enable MBoard Pro")
            .setView(ScrollView(this).apply { addView(fields) })
            .setNegativeButton("Cancel", null).setPositiveButton("Enable Pro", null).create()
        dialog = sheet
        sheet.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (needsCode) sheet.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        sheet.setOnDismissListener {
            field.text.clear()
            if (dialog === sheet) dialog = null
        }
        sheet.show()
        if (needsCode) field.requestFocus()
        val submit = sheet.getButton(AlertDialog.BUTTON_POSITIVE)
        fun showStatus(text: String, busy: Boolean) {
            notice.text = text
            notice.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
            spinner.visibility = if (busy) View.VISIBLE else View.GONE
            field.isEnabled = !busy
            contact.isEnabled = !busy
            alternative.isEnabled = !busy
            submit.isEnabled = !busy
            sheet.getButton(AlertDialog.BUTTON_NEGATIVE).isEnabled = !busy
            sheet.setCancelable(!busy)
        }
        showStatus(message, false)
        submit.setOnClickListener {
            val code = if (needsCode) field.text.toString().trim() else null
            if (code != null && code.length < 6) return@setOnClickListener showStatus("Invite Code ထည့်ပါ။", false)
            showStatus("ချိတ်ဆက်နေပါသည်…", true)
            request(enroll = { if (code == null) activatePublic() else activate(code) }) { error ->
                if (error.problem == ProProblem.UNSUPPORTED) inviteReason = InviteReason.VERIFICATION_FAILED
                if (!needsCode && (error.status == 428 || error.problem == ProProblem.UNSUPPORTED)) {
                    sheet.dismiss()
                    invitation(reason = inviteReason)
                } else {
                    showStatus(error.explanation(), false)
                }
            }
        }
    }

    private fun request(refresh: Boolean = false, enroll: (ProClient.() -> JSONObject)? = null,
                        failed: ((ProError) -> Unit)? = null) {
        val call = makeClient()
        client = call
        update()
        val started = prefs.proSession
        val personal = prefs.personal
        call.request(Handler(mainLooper), {
            when {
                personal -> personalStatus(credential.read(), activate = !refresh)
                enroll != null -> enroll()
                else -> checkRegistration(resume = !refresh)
            }
        }) done@{ result ->
            if (isFinishing || isDestroyed || client !== call) return@done
            client = null
            if (prefs.proSession != started || (refresh && !prefs.proEnabled)) return@done discardStaleSetup()
            val response = result.getOrElse {
                val error = it as? ProError ?: ProError(0)
                if (failed != null) {
                    update()
                    return@done failed(error)
                }
                stale = true
                if (error.status in listOf(401, 410, 423, 424)) prefs.proEnabled = false
                if (!personal && error.status == 410) {
                    prefs.managedEnrolled = false
                    update()
                    return@done invitation(error.explanation())
                }
                val provider = if (personal) prefs.text("personalProvider", "") else null
                return@done update(error.explanation(provider), canRetry = true)
            }
            if (!personal) prefs.managedEnrolled = true
            updateQuota(response, personal)
            val voice = response.optString("asr")
            val text = response.optString("model")
            if (personal) prefs.data.edit()
                .putString("personalVoice", voice).putString("personalText", text).apply()
            else prefs.data.edit()
                .putString("proVoice", if (voice == "elevenlabs/scribe-v3") "Scribe v3" else voice)
                .putString("proText", if (text == "deepseek/deepseek-v4.1-flash-1214") "DeepSeek V4.1 Flash" else text)
                .apply()
            if (refresh) return@done update()
            dialog?.dismiss()
            withMicrophone(::enable)
        }
    }

    private fun withMicrophone(commit: () -> Unit, denied: () -> Unit = {
        update("Settings တွင် MBoard → Permissions → Microphone ကို ဖွင့်ပါ။")
    }) {
        if (canRecord()) return commit()
        // A grant authorizes only the settings action that requested it.
        val started = prefs.proSession
        permissionResult = { allowed ->
            if (prefs.proSession != started) discardStaleSetup()
            else if (allowed) commit() else denied()
        }
        update()
        requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), 1)
    }

    private fun enable() {
        prefs.keyboardDictation = true
        prefs.proEnabled = true
        update("ချိတ်ဆက်ပြီးပါပြီ။")
    }

    override fun onResume() {
        super.onResume()
        // Returning from system settings never opts the user in automatically.
        if (microphoneHint != null && canRecord()) microphoneHint?.visibility = View.GONE
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, results)
        if (requestCode != 1) return
        val result = permissionResult ?: return
        permissionResult = null
        result(canRecord())
    }

    override fun onStop() {
        cancelSample?.invoke()
        super.onStop()
    }

    override fun onDestroy() {
        modelDialog?.dismiss()
        client?.cancel()
        permissionResult = null
        dialog?.dismiss()
        writingDialog?.dismiss()
        super.onDestroy()
    }
}
