package org.eimg.mboard.ui

import android.app.AlertDialog
import android.os.Bundle
import android.widget.LinearLayout
import org.eimg.mboard.editor.WordStore
import org.eimg.mboard.engine.Shortcut

class PersonalWords : MBoardActivity() {
    companion object { internal const val LEARNED = "learned" }
    private val prefs by lazy { Prefs(this) }
    private var saved = emptyList<Shortcut>()
    private class Draft(val before: List<Shortcut>, val pair: Shortcut?, val key: FieldDraft, val value: FieldDraft)
    private var editor: AlertDialog? = null
    private var snapshot: (() -> Draft)? = null
    private lateinit var entries: LinearLayout
    private lateinit var history: LinearLayout

    @Deprecated("Keep unsaved shortcuts in memory only")
    override fun onRetainCustomNonConfigurationInstance(): Any? =
        if (editor?.isShowing == true) snapshot?.invoke() else null

    override fun onDestroy() {
        editor?.dismiss()
        super.onDestroy()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        if (!intent.getBooleanExtra(LEARNED, false)) {
            shortcuts()
            @Suppress("DEPRECATION")
            (lastCustomNonConfigurationInstance as? Draft)?.let { edit(it.pair, it) }
            return
        }
        page("မှတ်သားထားသော စာလုံးများ") {
            note("မမှတ်ထားလိုသော စာလုံးကို နှိပ်ပြီး ဖျက်နိုင်ပါသည်။")
            item(action("စာလုံးအားလုံး ဖျက်ရန်") {
                AlertDialog.Builder(this@PersonalWords).setTitle("မှတ်သားထားသော စာလုံးအားလုံးကို ဖျက်မလား။")
                    .setMessage("မှတ်ထားသော အီးမေးလ်နှင့် ဝက်ဘ်ဆိုက်များပါ ဖျက်ပါမည်။ အတိုကောက်များကို မဖျက်ပါ။")
                    .setPositiveButton("ဖျက်မည်") { _, _ -> load(clear = true) }
                    .setNegativeButton("မဖျက်ပါ", null).show()
            })
            history = column()
            item(history)
        }
        load()
    }

    private fun shortcuts() {
        page("ကိုယ်ပိုင်အဘိဓာန်") {
            title("အတိုကောက်များ")
            note("အတိုကောက်ကို Space မခြားဘဲ ရေးပါ။ အစားထိုးစာတစ်ခုတည်း ရှိလျှင် Space နှိပ်ရုံဖြင့် အစားထိုးနိုင်ရန် Keyboard Preferences တွင် ဖွင့်ထားပါ။")
            item(action("Add shortcut", true) { edit(null) })
            entries = column()
            item(entries)
        }
        display()
    }

    private fun display() {
        entries.removeAllViews()
        saved = WordStore.shortcuts(prefs)
        saved.forEach { pair ->
            entries.item(action(pair.key + "   →   " + pair.value.previewPrefix(90)) { edit(pair) })
        }
    }

    private fun edit(pair: Shortcut?, draft: Draft? = null) {
        if (editor?.isShowing == true) return
        val before = draft?.before ?: saved
        if (pair != null && pair !in before) return
        val fields = column().apply { setPadding(dp(22), dp(8), dp(22), 0) }
        fun input(hintText: String, value: String?, single: Boolean) = privateInput(if (single) 256 else 4096).apply {
            hint = hintText
            isSingleLine = single
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or
                (if (single) 0 else android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE)
            imeOptions = android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or
                android.view.inputmethod.EditorInfo.IME_FLAG_NO_EXTRACT_UI
            maxLines = if (single) 1 else 6
            setText(value)
            isSaveEnabled = false
            importantForAutofill = android.view.View.IMPORTANT_FOR_AUTOFILL_NO
            fields.item(this)
        }
        val key = input("အတိုကောက်", pair?.key, true)
        val value = input("အစားထိုးမည့်စာ", pair?.value, false)
        val builder = AlertDialog.Builder(this).setTitle("Text replacement").setView(fields)
            .setNegativeButton("Cancel", null).setPositiveButton("Save", null)
        if (pair != null) builder.setNeutralButton("Delete", null)
        val dialog = builder.create().apply {
            window?.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
            show()
        }
        editor = dialog
        snapshot = { Draft(before, pair, FieldDraft(key), FieldDraft(value)) }
        dialog.setOnDismissListener {
            if (editor === dialog) {
                editor = null
                snapshot = null
            }
        }
        draft?.key?.restore(key)
        draft?.value?.restore(value)
        fun save(item: Shortcut?) {
            if (!dialog.isShowing || isFinishing || isDestroyed) return
            val next = before.filterNot { it === pair } + listOfNotNull(item)
            if (!WordStore.saveShortcuts(prefs, next, before)) {
                value.error = "Couldn’t save. Reopen the personal dictionary and try again."
                return
            }
            display()
            dialog.dismiss()
        }
        if (pair != null) dialog.getButton(AlertDialog.BUTTON_NEUTRAL).setOnClickListener { save(null) }
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
            val item = Shortcut(key.text.toString(), value.text.toString())
            when {
                !item.valid() -> value.error = "Space မပါသော အတိုကောက် ၁ လုံးမှ ၆၄ လုံးအထိ ရေးပါ။ အစားထိုးစာသည် မူရင်းနှင့် မတူရပါ။ စာလုံးရေ ၄၀၉၆ အထိ ရေးနိုင်ပါသည်။"
                pair == null && before.size >= 128 -> key.error = "Remove a shortcut first (128 limit)."
                before.any { it !== pair && it.key == item.key && it.value == item.value } ->
                    key.error = "Already saved"
                else -> save(item)
            }
        }
    }

    private fun load(name: String? = null, clear: Boolean = false) {
        WordStore.edit(this, name, clear) { words, ok ->
            if (isFinishing || isDestroyed) return@edit
            history.removeAllViews()
            if (!ok) history.note("Storage unavailable. Please retry.")
            if (words.isEmpty()) history.note("မှတ်သားထားသော စာလုံး မရှိသေးပါ။")
            // Keep view creation bounded even with a full personal vocabulary.
            fun showFrom(start: Int) {
                val end = minOf(start + 64, words.size)
                words.subList(start, end).forEach { word -> history.item(action(word) {
                    AlertDialog.Builder(this).setTitle("Forget this word?")
                        .setPositiveButton("Forget") { _, _ -> load(word) }
                        .setNegativeButton("Cancel", null).show()
                }) }
                if (end < words.size) history.item(action("နောက်ထပ် ကြည့်ရန်") {
                    history.removeViewAt(history.childCount - 1)
                    showFrom(end)
                })
            }
            showFrom(0)
        }
    }
}
