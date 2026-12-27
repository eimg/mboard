package org.eimg.mboard.ui

import android.app.AlertDialog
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
import org.eimg.mboard.pro.request
import org.eimg.mboard.speech.canRecord

class ProSetup : MBoardActivity() {
    private val prefs by lazy { Prefs(this) }
    internal var makeClient: () -> ProClient = { ProClient(this) }
    private var client: ProClient? = null
    private var dialog: AlertDialog? = null
    private var modelDialog: AlertDialog? = null
    private lateinit var toggle: Switch
    private lateinit var status: TextView
    private lateinit var progress: ProgressBar
    private lateinit var retry: Button
    private lateinit var quota: TextView
    private lateinit var refreshButton: Button
    private lateinit var byok: Button
    private lateinit var budget: ProgressBar
    private var commitAfterPermission: (() -> Unit)? = null
    private var fraction: Int? = null
    private var snapshot = ""
    private var stale = false
    internal lateinit var credential: BYOKStore
    private val awaitingPermission get() = commitAfterPermission != null

    private fun discardStaleSetup() {
        snapshot = ""
        dialog?.dismiss()
        update()
    }

    // Earlier versions only saved these model labels after a successful registration.
    // This hint chooses the next screen. Only a signed server response enables Pro.
    private var enrolled: Boolean
        get() = prefs.flag("proEnrolled", (!prefs.personal && prefs.proEnabled) || prefs.data.contains("proVoice"))
        set(value) = prefs.set("proEnrolled", value)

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
                quota = label("", 14f).apply {
                    setLineSpacing(dp(5).toFloat(), 1f)
                    accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
                    setPaddingRelative(dp(16), dp(8), dp(4), dp(8))
                }
                budget = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal).apply {
                    max = 100
                    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
                    setPaddingRelative(dp(16), 0, dp(16), 0)
                }
                refreshButton = action("↻") { request(refresh = true) }.apply {
                    contentDescription = "လက်ကျန် ပြန်စစ်ရန်"
                    background = ripple(0)
                    textSize = 22f
                }
                item(row().apply {
                    weighted(quota)
                    addView(refreshButton, dp(52), dp(52))
                }, 0)
                item(budget, 0)
                byok = settingRow("BYOK", kind = RowKind.PAGE) { byokDialog() }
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
            group { guideRow(Help.PRO, R.drawable.ic_help) }
        }
        if (prefs.proEnabled) {
            if (!prefs.personal) enrolled = true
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
        val personal = prefs.personal
        val enabled = prefs.proEnabled
        toggle.text = if (personal) "MBoard Pro  ·  BYOK" else "MBoard Pro"
        byok.text = settingText("BYOK", if (personal) prefs.text("personalProvider", ProClient.providers.first())
            else "Bring Your Own Key")
        byok.isEnabled = !busy || (enabled && !awaitingPermission)
        budget.visibility = if (enabled && snapshot.isNotEmpty() && fraction != null) View.VISIBLE else View.GONE
        budget.progress = fraction ?: 0
        refreshButton.visibility = if (enabled) View.VISIBLE else View.GONE
        refreshButton.isEnabled = !busy
        quota.visibility = if (enabled && snapshot.isNotEmpty()) View.VISIBLE else View.GONE
        quota.text = if (stale) getString(R.string.pro_quota_stale, snapshot) else snapshot
        voiceModel.text = if (personal) modelName(prefs.text("personalVoice", "—").orEmpty())
            else prefs.text("proVoice", "Scribe v3")
        textModel.text = if (personal) modelName(prefs.text("personalText", "—").orEmpty())
            else prefs.text("proText", "DeepSeek V4.1 Flash")
    }

    private fun updateQuota(response: JSONObject, personal: Boolean) {
        stale = false
        val data = response.optJSONObject("quota")
        fraction = when {
            data == null -> null
            !personal -> data.optInt("percent", -1).takeIf { it in 0..100 }
            data.optDouble("limit") > 0 && data.optDouble("limit_remaining") >= 0 ->
                (100 * data.getDouble("limit_remaining") / data.getDouble("limit")).toInt().coerceIn(0, 100)
            else -> null
        }
        snapshot = quotaText(data, personal) + "\n" +
            DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date())
    }

    private fun stopUsingKey(deleting: Boolean) {
        if (deleting) {
            prefs.profileChanged(null, null, null)
        }
        if (!prefs.personal) return update()
        val resume = !deleting && prefs.resumeInvitation && enrolled
        prefs.personal = false
        snapshot = ""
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
        val search = EditText(this).apply {
            hint = "Search models"
            setSingleLine()
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            isSaveEnabled = false
        }
        val list = ListView(this)
        val empty = label("No matching models", 14f, colors.muted)
        val content = column().apply {
            setPadding(dp(20), dp(8), dp(20), 0)
            item(search, 0)
            item(empty)
            item(list, height = dp(360))
        }
        list.emptyView = empty
        val window = AlertDialog.Builder(this).setTitle(title).setView(content)
            .setNegativeButton("Close", null).create()
        window.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val names = values.associateWith { modelName(it) }
        fun filter(query: String) {
            val matches = values.filter {
                it.contains(query, ignoreCase = true) || names.getValue(it).contains(query, ignoreCase = true)
            }
            list.adapter = object : ArrayAdapter<String>(this, android.R.layout.simple_list_item_1, matches) {
                override fun getView(position: Int, convertView: View?, parent: android.view.ViewGroup): View {
                    val id = matches[position]
                    val row = convertView as? TextView ?: label("", 16f).apply {
                        minimumHeight = dp(56)
                        setPadding(dp(8), dp(10), dp(8), dp(10))
                    }
                    row.text = settingText(names.getValue(id), id)
                    row.isSelected = id == selected
                    val check = if (row.isSelected) getDrawable(R.drawable.ic_check)
                        ?.mutate()?.apply { setTint(colors.accent) } else null
                    row.setCompoundDrawablesRelativeWithIntrinsicBounds(null, null, check, null)
                    return row
                }
            }
        }
        filter("")
        search.doAfterTextChanged { filter(it.toString().trim()) }
        list.setOnItemClickListener { _, _, index, _ ->
            val id = list.getItemAtPosition(index) as String
            window.dismiss()
            if (id != selected) choose(id)
        }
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
        val fields = column().apply { setPadding(dp(20), dp(8), dp(20), dp(12)) }
        val providers = ProClient.providers
        fields.item(label("Provider", 14f, colors.muted))
        val provider = Spinner(this).apply {
            contentDescription = "Provider"
            minimumHeight = dp(48)
            isSaveEnabled = false
            adapter = ArrayAdapter(context, android.R.layout.simple_spinner_dropdown_item, providers)
            setSelection(providers.indexOf(saved?.optString("provider").orEmpty()).coerceAtLeast(0))
        }
        fields.item(provider, 0)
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
            setOnEditorActionListener { _, _, _ ->
                clearFocus()
                getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(windowToken, 0)
                true
            }
        }
        fields.item(field)
        val test = action("Test Connection") {}
        fields.item(test)
        val disclosure = label("", 13f, colors.muted)
        fields.item(disclosure)
        val notice = label("", 14f).apply { accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE }
        fields.item(notice)
        val retryModels = action("Retry") {}
        fields.item(retryModels)
        val sheet = AlertDialog.Builder(this).setTitle("BYOK")
            .setView(ScrollView(this).apply { addView(fields) })
            .setNegativeButton("Close", null).create()
        dialog = sheet
        sheet.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        // Spinner exposes the new selection before onItemSelected clears the previous
        // provider's key, disclosure and models. Ignore queued actions during that gap.
        var displayedProvider = provider.selectedItem
        fun isCurrentSetup(): Boolean {
            if (dialog !== sheet || isFinishing || isDestroyed) return false
            if (prefs.personalRevision == revision && prefs.proSession == session)
                return provider.selectedItem == displayedProvider
            closeKeyDialog(sheet)
            snapshot = ""
            update()
            return false
        }
        fun existing() = saved?.takeIf { it.optString("provider") == provider.selectedItem }
        fun showingSaved() = field.text.isEmpty() && existing() != null
        fun candidate() = if (field.text.isEmpty()) existing()?.optString("key").orEmpty()
            else field.text.toString().trim()
        val modelRows = column()
        val controls = column()
        fields.item(modelRows, 0)
        fields.item(controls, 0)
        var voice = ""
        var writing = ""
        var voices = emptyList<String>()
        var writings = emptyList<String>()
        var tested: JSONObject? = null
        fun valid() = voice in voices && writing in writings
        fun restoreModels() {
            voice = existing()?.optString("voice").orEmpty()
            writing = existing()?.optString("writing").orEmpty()
        }

        fun store(profile: JSONObject): Boolean {
            if (runCatching { credential.save(profile) }.isFailure) {
                notice.setText(R.string.pro_key_save_failed)
                return false
            }
            saved = profile
            prefs.profileChanged(profile.getString("provider"), profile.getString("voice"), profile.getString("writing"))
            revision = prefs.personalRevision
            session = prefs.proSession
            return true
        }

        fun profile() = JSONObject().put("provider", provider.selectedItem).put("key", candidate())
            .put("providerPolicy", true).put("voice", voice).put("writing", writing)

        fun activate(response: JSONObject, toggle: Switch) {
            val choice = profile()
            fun commit() {
                if (!isCurrentSetup() || candidate() != choice.getString("key") ||
                    provider.selectedItem != choice.getString("provider")) return
                if (!store(choice)) {
                    toggle.isChecked = false
                    return
                }
                prefs.personal = true
                updateQuota(response, true)
                closeKeyDialog(sheet)
                enable()
            }
            withMicrophone(::commit)
        }

        fun renderModels() {
            modelRows.removeAllViews()
            val returning = showingSaved()
            val selected = prefs.personal && returning
            if (!returning && tested == null) return
            fun row(title: String, options: List<String>, current: String, select: (String) -> Unit) {
                modelRows.item(settingRow(title, modelName(current), kind = RowKind.PAGE) {
                    chooseModel(title, options, current) { id ->
                        if (!isCurrentSetup()) return@chooseModel
                        select(id)
                        if (!returning || !valid()) {
                            renderModels()
                            return@chooseModel
                        }
                        fun saveModels() {
                            if (!isCurrentSetup() || !showingSaved()) return
                            if (store(profile())) {
                                notice.text = ""
                                update()
                            } else restoreModels()
                            renderModels()
                        }
                        // optBoolean also treats the string "true" as consent.
                        if (saved?.opt("providerPolicy") == true) saveModels()
                        else AlertDialog.Builder(this).setTitle("Change BYOK Models?")
                            .setMessage("မော်ဒယ်ပြောင်းလျှင် Provider ၏ မူဝါဒအတိုင်း အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။ Zero Data Retention ကို အာမမခံပါ။")
                            .setNegativeButton("Cancel") { _, _ -> restoreModels(); renderModels() }
                            .setOnCancelListener { restoreModels(); renderModels() }
                            .setPositiveButton("Save Changes") { _, _ -> saveModels() }.show()
                    }
                }.apply { isEnabled = options.isNotEmpty() }, 0)
            }
            row("Voice Model", voices, voice) { voice = it }
            row("Text Model", writings, writing) { writing = it }
            if (tested != null && !valid()) {
                modelRows.item(label("ရွေးထားသော Model မရနိုင်တော့ပါ။ အသစ်ပြန်ရွေးပါ။", 13f, colors.muted))
            }
            lateinit var use: Switch
            use = settingSwitch("Use BYOK", selected) { on ->
                if (!isCurrentSetup()) return@settingSwitch
                if (on && valid()) tested?.let { activate(it, use) }
                else if (!on && selected) {
                    closeKeyDialog(sheet)
                    stopUsingKey(false)
                }
            }
            use.isEnabled = selected || valid()
            modelRows.item(use)
            if (!selected) modelRows.item(label("Use BYOK ဖွင့်လျှင် အသံနှင့် ရွေးချယ်ပို့သော စာကို " +
                provider.selectedItem + " သို့ ပို့ရန် သဘောတူပါသည်။ သင့် Key မှ ကုန်ကျနိုင်ပြီး Zero Data Retention ကို အာမမခံပါ။", 13f, colors.muted))
        }

        fun checkKey() {
            if (!isCurrentSetup()) return
            val name = provider.selectedItem.toString()
            val key = candidate()
            val returning = showingSaved()
            if (key.isEmpty() || client != null) return
            val call = makeClient()
            client = call
            test.isEnabled = false
            retryModels.visibility = View.GONE
            notice.text = if (returning) "Model များ ပြန်စစ်နေပါသည်…" else "ချိတ်ဆက်နေပါသည်…"
            call.request(Handler(mainLooper), { testKey(name, key, returning) }) done@{ result ->
                if (client !== call || !isCurrentSetup()) return@done
                client = null
                if (provider.selectedItem != name || candidate() != key) return@done
                val response = result.getOrNull()
                val options = response?.optJSONObject("catalog")
                fun choices(tag: String): List<String> {
                    val values = options?.optJSONArray(tag) ?: return emptyList()
                    return List(values.length()) { values.optString(it) }.filter { it.isNotBlank() }
                }
                val speech = choices("voices")
                val text = choices("writings")
                if (options?.optString("provider") != name || speech.isEmpty() || text.isEmpty()) {
                    notice.text = (result.exceptionOrNull() as? ProError ?: ProError(503)).explanation
                    if (returning) retryModels.visibility = View.VISIBLE else test.isEnabled = true
                    return@done
                }
                voices = speech
                writings = text
                if (voice.isEmpty()) voice = voices.first()
                if (writing.isEmpty()) writing = writings.first()
                tested = response
                test.visibility = View.GONE
                notice.text = if (returning) "" else "✓ Connected"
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
            notice.text = ""
            val name = provider.selectedItem.toString()
            val policy = when (name) {
                "Google Gemini" -> "Google က အသံနှင့် စာကို သိမ်းထားနိုင်ပြီး အခမဲ့သုံးလျှင် AI လေ့ကျင့်ရန်ပါ သုံးနိုင်ပါသည်။"
                "Hugging Face" -> "Inference Providers ခွင့်ပါသော Token ကို သုံးပါ။ Hugging Face မှတစ်ဆင့် အသုံးပြုသော Provider များက အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
                else -> "$name ၏ မူဝါဒအရ အသံနှင့် စာကို သိမ်းထားနိုင်ပါသည်။"
            }
            disclosure.text = getString(R.string.pro_key_disclosure, name, policy)
            field.hint = existing()?.let { "API Key   ••••" + it.getString("key").takeLast(4) } ?: "API Key"
            test.isEnabled = candidate().isNotEmpty()
            test.visibility = if (showingSaved()) View.GONE else View.VISIBLE
            retryModels.visibility = View.GONE
            controls.visibility = if (showingSaved() || saved == null) View.VISIBLE else View.GONE
            renderModels()
            if (showingSaved()) checkKey()
        }
        field.doAfterTextChanged { invalidate() }
        provider.onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
            override fun onNothingSelected(parent: AdapterView<*>) {}
            override fun onItemSelected(parent: AdapterView<*>, view: View?, position: Int, id: Long) {
                if (displayedProvider != provider.selectedItem) {
                    displayedProvider = provider.selectedItem
                    if (field.text.isEmpty()) invalidate() else field.text.clear()
                }
            }
        }
        test.setOnClickListener {
            getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(field.windowToken, 0)
            checkKey()
        }
        retryModels.setOnClickListener { checkKey() }
        if (saved != null || credential.exists()) controls.item(action("Delete Key") {
            AlertDialog.Builder(this).setTitle("Delete Key?")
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
                        notice.setText(R.string.pro_key_delete_failed)
                        if (showingSaved() && tested == null) retryModels.visibility = View.VISIBLE
                        test.isEnabled = candidate().isNotEmpty()
                    }
                }.show()
        }.apply {
            setTextColor(if (android.graphics.Color.luminance(colors.base) < 0.5) 0xFFFF8982.toInt() else 0xFFBB2424.toInt())
            background = ripple(0, 0)
        }, 18)
        invalidate()

        sheet.setOnDismissListener {
            modelDialog?.dismiss()
            if (dialog === sheet) closeKeyDialog(sheet)
            field.text.clear()
        }
        sheet.show()
    }

    private fun closeKeyDialog(sheet: AlertDialog) {
        dialog = null
        client?.cancel()
        client = null
        commitAfterPermission = null
        sheet.dismiss()
    }


    private fun disable() {
        client?.cancel()
        client = null
        prefs.proEnabled = false
        snapshot = ""
        update()
    }

    private fun begin() {
        update()
        if (prefs.personal) {
            if (prefs.data.contains("personalVoice")) request() else byokDialog()
        } else if (enrolled) request() else invitation()
    }

    private fun invitation(message: String = "") {
        val field = privateInput(48).apply {
            hint = "Invitation Code"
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
        val notice = label(message, 15f).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        val spinner = speechProgress()
        val fields = column().apply {
            setPadding(dp(22), dp(8), dp(22), 0)
            isFocusableInTouchMode = true
            item(label("Code၊ စက်၏ Public Key နှင့် အတည်ပြုချက်ကို MBoard သို့ ပို့ပါမည်။ Pro သုံးချိန်တွင် အသံနှင့် ရွေးချယ်ပို့သော စာကို MBoard မှတစ်ဆင့် ပြင်ပ AI ဝန်ဆောင်မှုများသို့ ပို့ပါမည်။", 14f, colors.muted))
            item(field)
            item(row().apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(spinner, dp(22), dp(22))
                weighted(notice, gap = 8)
            })
        }
        val sheet = AlertDialog.Builder(this).setTitle("Enable MBoard Pro")
            .setView(ScrollView(this).apply { addView(fields) })
            .setNegativeButton("Cancel", null).setPositiveButton("Enable Pro", null).create()
        dialog = sheet
        sheet.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        sheet.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        sheet.setOnDismissListener {
            modelDialog?.dismiss()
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

    private fun request(refresh: Boolean = false, code: String? = null,
                        failed: ((String) -> Unit)? = null) {
        val call = makeClient()
        client = call
        update()
        val started = prefs.proSession
        val personal = prefs.personal
        call.request(Handler(mainLooper), {
            if (personal) {
                personalStatus(credential.read(), activate = !refresh)
            } else if (code != null) activate(code) else checkRegistration(resume = !refresh)
        }) done@{ result ->
            if (isFinishing || isDestroyed || client !== call) return@done
            client = null
            if (prefs.proSession != started || (refresh && !prefs.proEnabled)) return@done discardStaleSetup()
            val response = result.getOrElse {
                val error = it as? ProError ?: ProError(0)
                if (failed != null) {
                    update()
                    return@done failed(error.explanation)
                }
                stale = true
                if (error.status in listOf(401, 410, 423, 424)) prefs.proEnabled = false
                if (!personal && error.status == 410) {
                    enrolled = false
                    update()
                    return@done invitation(error.explanation)
                }
                return@done update(error.explanation, canRetry = true)
            }
            if (!personal) enrolled = true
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

    private fun withMicrophone(commit: () -> Unit) {
        if (canRecord()) return commit()
        // A grant authorizes only the settings action that requested it.
        val started = prefs.proSession
        commitAfterPermission = {
            if (prefs.proSession == started) commit() else discardStaleSetup()
        }
        update()
        requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), 1)
    }

    private fun enable() {
        prefs.keyboardDictation = true
        prefs.proEnabled = true
        update("ချိတ်ဆက်ပြီးပါပြီ။")
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, results)
        if (requestCode != 1) return
        val commit = commitAfterPermission ?: return
        commitAfterPermission = null
        if (canRecord()) commit() else {
            dialog?.dismiss()
            update("Settings တွင် MBoard → Permissions → Microphone ကို ဖွင့်ပါ။")
        }
    }

    override fun onDestroy() {
        modelDialog?.dismiss()
        client?.cancel()
        commitAfterPermission = null
        dialog?.dismiss()
        super.onDestroy()
    }
}
