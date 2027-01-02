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
        fields.group {
            item(provider, 0)
            item(field, 0)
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
        fun existing() = saved?.takeIf { it.optString("provider") == provider.selected }
        fun showingSaved() = field.text.isEmpty() && existing() != null
        fun candidate() = if (field.text.isEmpty()) existing()?.optString("key").orEmpty()
            else field.text.toString().trim()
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
        fun reasoningMode() = tested?.optJSONObject("catalog")?.optJSONObject("reasoning")?.optString(writing)
        fun adjustable() = reasoningMode() == "optional" || reasoningMode() == "minimum"
        fun valid() = voice in voices && writing in writings
        fun restoreModels() {
            voice = existing()?.optString("voice").orEmpty()
            writing = existing()?.optString("writing").orEmpty()
            reasoning = showingSaved() && existing()?.opt("reasoning") == true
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

        fun profile() = JSONObject().put("provider", provider.selected).put("key", candidate())
            .put("providerPolicy", true).put("voice", voice).put("writing", writing)
            .put("reasoning", if (adjustable()) reasoning else null)

        fun activate(response: JSONObject, toggle: Switch) {
            val choice = profile()
            fun commit() {
                if (!isCurrentSetup() || candidate() != choice.getString("key") ||
                    provider.selected != choice.getString("provider")) return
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
            modelRows.removeAllViews()
            val returning = showingSaved()
            val selected = prefs.personal && returning
            if (!returning && tested == null) return
            fun changed() {
                if (!returning || !valid()) {
                    renderModels()
                    return
                }
                fun saveModels() {
                    if (!isCurrentSetup() || !showingSaved()) return
                    if (store(profile())) {
                        feedback()
                        update()
                    } else restoreModels()
                    renderModels()
                }
                // optBoolean also treats the string "true" as consent.
                if (saved?.opt("providerPolicy") == true) saveModels()
                else AlertDialog.Builder(this@ProSetup).setTitle("Change BYOK Settings?")
                    .setMessage("ပြောင်းလဲမှုကို သိမ်းလျှင် Provider ၏ မူဝါဒအတိုင်း အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။ Zero Data Retention ကို အာမမခံပါ။")
                    .setNegativeButton("Cancel") { _, _ -> restoreModels(); renderModels() }
                    .setOnCancelListener { restoreModels(); renderModels() }
                    .setPositiveButton("Save Changes") { _, _ -> saveModels() }.show()
            }
            fun LinearLayout.choice(title: String, icon: Int, options: List<String>, current: String, select: (String) -> Unit) {
                item(settingRow(title, modelName(current), icon, RowKind.PAGE) {
                    if (!isCurrentSetup()) return@settingRow
                    field.dismissByokKeyboard()
                    chooseModel(title, options, current) { id ->
                        if (!isCurrentSetup()) return@chooseModel
                        select(id)
                        changed()
                    }
                }.apply { isEnabled = options.isNotEmpty() }, 0)
            }
            modelRows.group {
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
                if (on && valid()) tested?.let { activate(it, use) }
                else if (!on && selected) {
                    closeKeyDialog(sheet)
                    stopUsingKey(false)
                }
            }
            use.isEnabled = selected || valid()
            modelRows.group { item(use, 0) }
            if (!selected) modelRows.item(byokFooter("Use BYOK ဖွင့်လျှင် အသံနှင့် ရွေးချယ်ပို့သော စာကို " +
                provider.selected + " သို့ ပို့ရန် သဘောတူပါသည်။ သင့် Key မှ ကုန်ကျနိုင်ပြီး Zero Data Retention ကို အာမမခံပါ။"))
        }

        fun checkKey() {
            if (!isCurrentSetup()) return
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
            call.request(Handler(mainLooper), { testKey(name, key, returning) }) done@{ result ->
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

        fun invalidate() {
            if (dialog !== sheet) return
            client?.cancel()
            client = null
            tested = null
            voices = emptyList()
            writings = emptyList()
            restoreModels()
            feedback()
            permission.visibility = View.GONE
            val name = provider.selected
            val policy = when (name) {
                "Google Gemini" -> "Google က အသံနှင့် စာကို သိမ်းထားနိုင်ပြီး အခမဲ့သုံးလျှင် AI လေ့ကျင့်ရန်ပါ သုံးနိုင်ပါသည်။"
                "Hugging Face" -> "Inference Providers ခွင့်ပါသော Token ကို သုံးပါ။ Hugging Face မှတစ်ဆင့် အသုံးပြုသော Provider များက အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
                else -> "$name ၏ မူဝါဒအရ အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
            }
            disclosure.text = getString(R.string.pro_key_disclosure, name, policy)
            field.hint = existing()?.let { "API Key   ••••" + it.getString("key").takeLast(4) } ?: "API Key"
            test.isEnabled = candidate().isNotEmpty()
            test.alpha = if (test.isEnabled) 1f else 0.55f
            test.visibility = if (showingSaved()) View.GONE else View.VISIBLE
            retryModels.visibility = View.GONE
            controls.visibility = if (showingSaved() || saved == null) View.VISIBLE else View.GONE
            renderModels()
            if (showingSaved()) checkKey()
        }
        field.doAfterTextChanged { invalidate() }
        provider.onChange = {
            if (field.text.isEmpty()) invalidate() else field.text.clear()
        }
        provider.setOnClickListener {
            if (isCurrentSetup()) {
                field.dismissByokKeyboard()
                provider.showChoices()
            }
        }
        test.setOnClickListener {
            field.dismissByokKeyboard()
            checkKey()
        }
        retryModels.setOnClickListener { checkKey() }
        if (saved != null || credential.exists()) controls.group {
            item(settingRow("Delete Key") {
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

    private fun closeKeyDialog(sheet: Dialog) {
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

    override fun onDestroy() {
        modelDialog?.dismiss()
        client?.cancel()
        permissionResult = null
        dialog?.dismiss()
        writingDialog?.dismiss()
        super.onDestroy()
    }
}
