package org.eimg.mboard

import android.Manifest
import android.app.AlertDialog
import android.content.ComponentName
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.inputmethod.InputMethodManager
import android.widget.*
import androidx.compose.runtime.mutableIntStateOf
import androidx.core.view.ViewCompat
import org.eimg.mboard.speech.canRecord
import org.eimg.mboard.speech.savedAudio
import org.eimg.mboard.ui.*

class Practice : MBoardActivity() {
    lateinit var field: EditText
        private set
    companion object {
        internal const val MICROPHONE = "org.eimg.mboard.KEYBOARD_MICROPHONE"
        private const val REQUEST_AUDIO = 31
        private const val OFFER_PRO = "keyboardSetupOfferPro"
    }

    private val prefs by lazy { Prefs(this) }
    private val setup = mutableIntStateOf(0)
    private lateinit var pro: Button
    private lateinit var proOffer: View
    private lateinit var microphone: Switch
    private lateinit var allowMicrophone: Button
    private lateinit var theme: Button
    private val themeListener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == Prefs.PRO_ENABLED || key == Prefs.PERSONAL) updateProButton()
        if (key == "theme") updateThemeLabel()
    }
    private var syncing = false
    private val imm by lazy { getSystemService(InputMethodManager::class.java) }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        tabPage(false, ::openSpeechTab) {
            item(brandHeading(false).apply {
                pro = action("Pro") { open(ProSetup::class.java) }.apply {
                    contentDescription = "MBoard Pro"
                    setPadding(0, 0, 0, 0)
                }
                addView(pro, LinearLayout.LayoutParams(dp(56), dp(48)).apply { marginEnd = dp(6) })
                addView(iconButton(R.drawable.ic_gear, "Keyboard preferences") {
                    open(Preferences::class.java)
                }.apply { background = ripple(colors.card, 24) }, dp(48), dp(48))
            }, 0)
            item(material {
                KeyboardSetup(setup.intValue, enable = {
                    runCatching { startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS)) }.onFailure {
                        Toast.makeText(this@Practice, "Android Settings တွင် On-screen keyboard ကို ရှာပါ။",
                            Toast.LENGTH_LONG).show()
                    }
                }, choose = { imm.showInputMethodPicker() })
            }, 18)
            field = EditText(context).apply {
                setHint(R.string.hint)
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
                isSaveEnabled = false
                importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
                gravity = Gravity.TOP or Gravity.START
                minLines = if (resources.configuration.screenHeightDp >= 740) 4 else 3
                setTextColor(colors.ink)
                setHintTextColor(colors.muted)
                textSize = 16f
                setLineSpacing(dp(4).toFloat(), 1f)
                setPadding(dp(16), dp(12), dp(16), dp(12))
                fun border(focus: Boolean) = tile(colors.card, 18).apply {
                    setStroke(dp(if (focus) 2 else 1), if (focus) this@Practice.colors.accent else this@Practice.colors.line)
                }
                background = border(false)
                setOnFocusChangeListener { _, focus -> background = border(focus) }
            }
            item(row().apply {
                weighted(groupHeading("စာရိုက်စမ်းရန်", 16f, colors.ink))
                addView(action("Clear") { field.text.clear() }.apply {
                    textSize = 14f
                    background = ripple(0, 24)
                    contentDescription = "Clear practice text"
                    minimumHeight = dp(48)
                    setPadding(dp(10), 0, dp(10), 0)
                })
            }, 8)
            item(field, 0)
            proOffer = material {
                SetupProOffer { accepted ->
                    prefs.set(OFFER_PRO, false)
                    proOffer.visibility = View.GONE
                    if (accepted) startActivity(Intent(this@Practice, ProSetup::class.java)
                        .putExtra(ProSetup.FROM_SETUP, true))
                }
            }.apply { visibility = View.GONE }
            item(proOffer, 16)
            microphone = settingSwitch(getString(R.string.mic_toggle), prefs.keyboardDictation) { enabled ->
                if (!syncing) {
                    prefs.keyboardDictation = enabled
                    syncMicrophone()
                    if (enabled && !canRecord()) requestMicrophone()
                }
            }
            allowMicrophone = settingRow(getString(R.string.mic_allow), icon = R.drawable.ic_mic) {
                requestMicrophone()
            }
            group {
                item(microphone, 0)
                item(allowMicrophone, 0)
            }
            group {
                item(settingRow(RegionalLanguages.TITLE, kind = RowKind.PAGE) {
                    open(RegionalLanguages::class.java)
                }, 0)
            }
            group {
                item(settingRow("သိမ်းထားသောစာများ", icon = R.drawable.ic_saved_text, kind = RowKind.PAGE) {
                    open(SavedTextActivity::class.java)
                }, 0)
                item(settingRow(SavedAudioActivity.TITLE, icon = R.drawable.ic_wave, kind = RowKind.PAGE) {
                    open(SavedAudioActivity::class.java)
                }, 0)
            }
            group {
                item(settingRow(OfflineTools.TITLE, "Translation · Read Aloud · လက်ရေး",
                    icon = R.drawable.ic_offline_tools, kind = RowKind.PAGE) {
                    open(OfflineTools::class.java)
                }, 0)
                theme = settingRow("Themes", icon = R.drawable.ic_brush, kind = RowKind.PAGE) {
                    open(Themes::class.java)
                }
                item(theme, 0)
                item(settingRow("Help & Info", icon = R.drawable.ic_help, kind = RowKind.PAGE) {
                    open(Help::class.java)
                }, 0)
            }
        }
        @Suppress("DEPRECATION")
        (lastCustomNonConfigurationInstance as? FieldDraft)?.restore(field)
        if (intent.action == MICROPHONE) showMicrophone()
        if (state == null && intent.action == Intent.ACTION_MAIN && prefs.flag(SPEECH_TAB)) {
            openSpeechTab()
        }
    }

    @Deprecated("Keep practice text in memory only")
    override fun onRetainCustomNonConfigurationInstance(): Any = FieldDraft(field)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == MICROPHONE) showMicrophone()
    }

    private fun showMicrophone() {
        field.clearFocus()
        microphone.post {
            val group = microphone.parent as View
            group.requestRectangleOnScreen(Rect(0, 0, group.width, group.height), true)
        }
    }

    private fun syncMicrophone() {
        syncing = true
        microphone.isChecked = prefs.keyboardDictation
        syncing = false
        allowMicrophone.visibility = if (microphone.isChecked && !canRecord()) View.VISIBLE else View.GONE
    }

    private fun requestMicrophone() {
        if (!prefs.keyboardDictation || canRecord()) return
        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_AUDIO)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != REQUEST_AUDIO) return
        syncMicrophone()
        if (prefs.keyboardDictation && !canRecord() && results.isNotEmpty()) {
            AlertDialog.Builder(this)
                .setTitle("မိုက်ခရိုဖုန်း အသုံးပြုခွင့် လိုအပ်ပါသည်")
                .setMessage("Settings တွင် MBoard → Permissions → Microphone ကို ဖွင့်ပါ။")
                .setPositiveButton("Settings") { _, _ ->
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                }.setNegativeButton("ပိတ်ရန်", null).show()
        }
    }

    override fun onResume() {
        super.onResume()
        savedAudio.resume(this)
        updateProButton()
        syncMicrophone()
        prefs.data.registerOnSharedPreferenceChangeListener(themeListener)
        updateThemeLabel()
        refresh()
    }

    override fun onPause() {
        prefs.data.unregisterOnSharedPreferenceChangeListener(themeListener)
        savedAudio.pause(this)
        super.onPause()
    }

    private fun updateProButton() {
        val enabled = prefs.proEnabled
        if (enabled || prefs.personal) updateProOffer()
        pro.background = ripple(if (enabled) colors.accent else colors.card, 24)
        pro.setTextColor(if (enabled) colors.onAccent else colors.ink)
        ViewCompat.setStateDescription(pro, if (enabled) "On" else "Off")
    }

    private fun updateThemeLabel() {
        theme.text = settingText("Themes", BoardStyle.names[prefs.theme])
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) refresh()
    }

    private fun refresh() {
        val component = ComponentName(this, Keyboard::class.java)
        val selected = if (Build.VERSION.SDK_INT >= 34) imm.currentInputMethodInfo?.component == component
            else Settings.Secure.getString(contentResolver, Settings.Secure.DEFAULT_INPUT_METHOD) ==
                component.flattenToShortString()
        val enabled = imm.enabledInputMethodList.any { it.component == component }
        setup.intValue = if (selected) 2 else if (enabled) 1 else 0
        // Only queue the offer for users starting setup. An already enabled
        // keyboard on upgrade may temporarily have another IME selected.
        if (!prefs.data.contains(OFFER_PRO)) prefs.set(OFFER_PRO, !enabled && !selected)
        updateProOffer()
    }

    private fun updateProOffer() {
        if (prefs.flag(OFFER_PRO) && (prefs.personal || prefs.proEnabled || prefs.managedEnrolled)) {
            prefs.set(OFFER_PRO, false)
        }
        proOffer.visibility = if (setup.intValue == 2 && prefs.flag(OFFER_PRO)) View.VISIBLE else View.GONE
    }

    private fun open(type: Class<out MBoardActivity>) = startActivity(Intent(this, type))
}
