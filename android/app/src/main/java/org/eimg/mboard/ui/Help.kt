package org.eimg.mboard.ui

import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import android.widget.Toast
import java.util.concurrent.Executors
import org.eimg.mboard.R
import org.eimg.mboard.speech.ReadingVoices

internal const val SUPPORT_EMAIL = "eimg@fairwayweb.com"

internal fun LinearLayout.guideRow(name: String, icon: Int = 0) {
    item(context.settingRow(name, icon = icon, kind = RowKind.PAGE) {
        context.startActivity(Intent(context, Help::class.java).putExtra(Help.GUIDE, name))
    }.apply { setLineSpacing(textSize * 0.35f, 1f) }, 0)
}

class Help : MBoardActivity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        when (intent.getStringExtra(GUIDE)) {
            ABOUT_MSPEECH -> page(ABOUT_MSPEECH) {
                step("MSpeech Lite",
                    "MSpeech မြန်မာအသံစာပြောင်းစနစ်မှ အခြေခံလုပ်ဆောင်ချက်များကို MBoard တွင် ပူးတွဲထည့်သွင်းပေးထားခြင်း ဖြစ်ပါသည်။ " +
                        "အင်တာနက်မလိုဘဲ မြန်မာစကားကို စာအဖြစ် ပြောင်းနိုင်ပါသည်။ အသံတစ်မျိုးကို ဒေါင်းလုဒ်လုပ်ပြီးလျှင် မြန်မာစာနှင့် အင်္ဂလိပ်စာကို အင်တာနက်မလိုဘဲ အသံထွက်ဖတ်ခိုင်းနိုင်ပါသည်။")
            }
            PRO -> page(PRO) {
                group {
                    guideRow(MODES, R.drawable.ic_language)
                    guideRow(TRANSLATION, R.drawable.ic_translate)
                }
                step("MBoard Pro", "အင်တာနက်ဖြင့် အသံမှ စာပြောင်းခြင်း၊ ဘာသာပြန်ခြင်းနှင့် စာပြင်ခြင်းတို့ကို သုံးနိုင်ပါသည်။ Pro ကို ဖွင့်ပြီး Enable Pro ကို နှိပ်ပါ။ မိုက်ခရိုဖုန်းခွင့် လိုပါသည်။")
                step("Invite Code", "Pro ကို အလိုအလျောက် ဖွင့်မရရင် Invite Code ထည့်ပြီး Enable Pro ကို နှိပ်ပါ။ Invite Code မရှိသေးရင် Request Invite Code ကို နှိပ်ပြီး အီးမေးလ် ပို့တောင်းနိုင်ပါတယ်။ ကိုယ်ပိုင် API Key ရှိရင် Invite Code မလိုဘဲ BYOK သုံးနိုင်ပါတယ်။")
                step("BYOK · Bring Your Own Key", "ကိုယ်ပိုင် API Key သုံးရန် BYOK ကို တို့ပါ။ Provider ရွေး၍ Key ထည့်ပြီး Test Connection ကို နှိပ်ပါ။ ချိတ်ဆက်ပြီးလျှင် Voice Model နှင့် Text Model ရွေးပြီး Use BYOK ကို ဖွင့်ပါ။ စာရင်းမှ Model ပြောင်းရွေးလျှင် အလိုအလျောက် သိမ်းပါမည်။ ကုန်ကျငွေကို သင့် Provider က ကောက်ခံပါမည်။")
                step("OpenAI Compatible", "ယုံကြည်ရသော HTTPS Base URL နှင့် Key ထည့်ပါ။ ဤဆာဗာသို့ တိုက်ရိုက်ပို့ပါသည်။ Model စာရင်း မရလျှင် Enter Model IDs Manually ကို ဖွင့်ပါ။ အသံမှ စာပြောင်းရန် ဖုန်းကိုသာ သုံးလိုလျှင် Voice Model ID ကို ကွက်လပ်ထားပါ။ ကိုယ်တိုင်ထည့်ထားသော Model များကို စမ်းသပ်ပြီးမှ သိမ်းပါ။ စမ်းသပ်ခ ကုန်ကျနိုင်ပါသည်။")
                step(WRITING_PREFERENCES, "Suggest Replies၊ Refine နှင့် Translate အတွက် ညွှန်ကြားချက် သီးခြားစီ ရေးထားနိုင်ပါသည်။ သက်ဆိုင်ရာ ညွှန်ကြားချက်ကိုသာ Draft နှင့်အတူ ပို့ပါသည်။ မူလအတိုင်း ပြန်သုံးရန် စာဖျက်ပြီး Save နှိပ်ပါ။")
                step("လက်ကျန်", "Pro အောက်တွင် ယနေ့ လက်ကျန်ရာခိုင်နှုန်းကို ကြည့်ပါ။ BYOK သုံးလျှင် OpenRouter အတွက်သာ Key လက်ကျန်ကို သိနိုင်ပါသည်။ အကောင့်လက်ကျန်နှင့် ကွာနိုင်ပါသည်။")
                step("ကိုယ်ရေးအချက်အလက်", "အသံကို Voice Model သို့ ပို့ပါသည်။ ဘာသာပြန်ရန်၊ စာပြင်ရန်၊ Suggest Replies သုံးရန် သို့မဟုတ် အသံဖြင့် ညွှန်ကြားရန် ရွေးမှသာ Draft ကို Text Model သို့ ပို့ပါသည်။ အခမဲ့ Pro သုံးလျှင် Zero Data Retention လမ်းကြောင်းကိုသာ သုံးပါသည်။ BYOK ဖြင့် သုံးလျှင် ရွေးထားသော Provider ၏ မူဝါဒအရ အချက်အလက်များကို သိမ်းထားနိုင်ပါသည်။ MBoard ဆာဗာတွင် Key၊ အသံနှင့် စာကို မသိမ်းပါ။")
            }
            MODES -> page(MODES) { modesTips() }
            DICTATION -> page(DICTATION) { dictationTips() }
            HANDWRITING -> page(HANDWRITING) { handwritingTips() }
            DOWNLOADS -> page(DOWNLOADS) { downloadsTips() }
            TYPING -> page(TYPING) { typingTips() }
            READ_ALOUD -> page(READ_ALOUD, titleAppearance = android.R.style.TextAppearance_Material_Title) { readAloudTips() }
            TRANSLATION -> page(TRANSLATION, titleAppearance = android.R.style.TextAppearance_Material_Title) { translationTips() }
            PRIVACY -> page(PRIVACY) { privacy() }
            CREDITS -> page(CREDITS) { credits() }
            else -> page("Help & Info") { contents() }
        }
    }

    private fun LinearLayout.contents() {
        val mark = brandBadge(radius = 22)
        item(mark, 12, dp(68), dp(68))
        (mark.layoutParams as LinearLayout.LayoutParams).gravity = Gravity.CENTER_HORIZONTAL
        item(label("MBoard", 22f, colors.ink, true).apply { gravity = Gravity.CENTER })
        val version = packageManager.getPackageInfo(packageName, 0).versionName
        item(label("Version $version", 14f, colors.muted).apply { gravity = Gravity.CENTER }, 2)
        group("Typing & Language") {
            guideRow(TYPING, R.drawable.ic_keyboard)
            guideRow(DICTATION, R.drawable.ic_mic)
            guideRow(TRANSLATION, R.drawable.ic_translate)
            guideRow(READ_ALOUD, R.drawable.ic_read_aloud)
            guideRow(HANDWRITING, R.drawable.ic_handwriting)
        }
        group("Modes & Downloads") {
            guideRow(MODES, R.drawable.ic_language)
            guideRow(DOWNLOADS, R.drawable.ic_help)
        }
        group("Support") {
            val email = SUPPORT_EMAIL
            item(row().apply {
                weighted(settingRow(email) { external(Intent.ACTION_SENDTO, "mailto:$email") })
                addView(action("Copy") { copyPrivate(email) }.apply {
                    contentDescription = "Copy email address"
                    background = ripple(0)
                })
            }, 0)
            item(settingRow("GitHub Issues  ↗") {
                external(Intent.ACTION_VIEW, "https://github.com/eimg/mboard/issues")
            }, 0)
        }
        item(label("GitHub တွင် လူတိုင်းမြင်နိုင်၍ ကိုယ်ရေးအချက်အလက် မထည့်ပါနှင့်။",
            13f, colors.muted).apply {
            setPaddingRelative(dp(12), 0, dp(12), 0)
        })
        group {
            guideRow(PRIVACY)
            guideRow(CREDITS)
        }
    }

    private fun external(action: String, uri: String) {
        runCatching { startActivity(Intent(action, Uri.parse(uri))) }.onFailure {
            Toast.makeText(this, "ဖွင့်နိုင်သော app မရှိပါ။", Toast.LENGTH_SHORT).show()
        }
    }

    private fun LinearLayout.step(heading: String, detail: String, vararg examples: String) {
        item(column().apply {
            setPadding(dp(16), dp(14), dp(16), dp(14))
            background = tile(colors.card, 16)
            item(label(heading, 17f, colors.ink, true).apply {
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
                setLineSpacing(textSize * 0.4f, 1f)
            }, 0)
            item(label(detail, 16f).apply { setLineSpacing(textSize * 0.5f, 1f) }, 10)
            for (example in examples) item(label(example, 16f, colors.accent))
        }, 12)
    }

    private fun LinearLayout.typingTips() {
        step("အစားထိုးအက္ခရာ",
            "ခလုတ်ကို ခဏဖိထားပြီး လွှတ်ရင် အစားထိုးအက္ခရာ ရပါမယ်။ ကြာကြာဖိထားရင် ရွေးချယ်စရာတွေ ပေါ်လာပါမယ်။ လိုချင်တဲ့ အက္ခရာပေါ်ကို ဆွဲပြီး လွှတ်ပါ။",
            "က → ဥ")
        step("ပါဌ်ဆင့် ရိုက်ရန်",
            "အသတ် ( ် ) ၏ အစားထိုးအက္ခရာဖြစ်သော ( ္ ) ကိုသုံးပါ။ Shift + ် ကို နှိပ်ပါ။ ဒါမှမဟုတ် ် ကို ခဏဖိပြီး လွှတ်ပါ။",
            "က + ◌္ + က → က္က", "ေ + က + ျ + ာ + ့ → ကျော့", "င ကို ဖိပြီး င်္ သို့ ဆွဲပါ။")
        step("ပါဠိနှင့် သက္ကတ အက္ခရာများ",
            "ကီးဘုတ်ဘာသာစကားများထဲက အပိုအက္ခရာများမှာ “ပါဠိနှင့် သက္ကတ အက္ခရာများ” ကို ဖွင့်ပါ။ မြန်မာ၊ တအာင်းနဲ့ ပအိုဝ်ႏ ကီးဘုတ်တွေမှာ ခလုတ်ကို ကြာကြာဖိပြီး လိုချင်တဲ့ အက္ခရာ ဒါမှမဟုတ် ပါဌ်ဆင့်ဆီ ဆွဲပြီး လွှတ်ပါ။ ရေဖကို ရွေးပြီးမှ ဗျည်းကို ရိုက်ပါ။",
            "ရ → ၒ ၓ ◌ၖ ◌ၗ ရေဖ ၑ", "လ → ၔ ၕ ◌ၘ ◌ၙ", "ယ → ၐ     မ → မ္ဖ")
        step("တအာင်း အက္ခရာများ",
            "MBoard ပင်မစာမျက်နှာမှာ ကီးဘုတ်ဘာသာစကားများထဲက တအာင်းကို ဖွင့်ပါ။ ကမ္ဘာလုံးပုံကို ဖိထားပြီး “ဟံမ်းတအာင်း” ကို ရွေးပါ။ အပေါ်ဆုံး စာလုံးတန်းမှာ ◌ဴ ကို တိုက်ရိုက်နှိပ်နိုင်ပါတယ်။ အောက်က အစားထိုးအက္ခရာတွေကို ရိုက်ဖို့ Shift ကို သုံးပါ ဒါမှမဟုတ် ခလုတ်ကို ခဏဖိပြီး လွှတ်ပါ။",
            "ည → ◌ႇ     ယ → ◌ႈ     ◌း → ◌ႏ     ႎ → သ",
            "◌ဴ ကို ခဏဖိပြီး လွှတ်ရင် ◌ုံ ရပါတယ်။ ႎ ကို ဖိပြီး ဿ သို့ ဆွဲပါ။",
            "ဉ၊ ဧ နဲ့ ဏ္ဌ ရဖို့ ည၊ ယ နဲ့ ◌း ကို အသီးသီး ဖိထားပြီး ဆွဲရွေးပါ။")
        step("ပအိုဝ်ႏ အက္ခရာများ",
            "MBoard ပင်မစာမျက်နှာမှာ ကီးဘုတ်ဘာသာစကားများထဲက ပအိုဝ်ႏ ကို ဖွင့်ပါ။ ပအိုဝ်ႏ ကီးဘုတ်ရဲ့ အပေါ်ဆုံး စာလုံးတန်းမှာ ႏ နဲ့ ꩻ ကို တိုက်ရိုက်ရိုက်နိုင်ပါတယ်။ ဋ နဲ့ ၏ ရိုက်ဖို့ အဲဒီခလုတ်တွေကို ဖိပြီးလွှတ်ပါ။ Emoji ဖွင့်ဖို့ ၊ ကို ဖိပါ။",
            "နီခွိုꩻပအိုဝ်ႏ", "ရ ကို ဖိပြီး ◌့ႏ သို့ ဆွဲပါ။ ဂ ကို ဖိပြီး ◌ုဲ သို့ ဆွဲပါ။")
        step("ရှမ်း၊ မွန်နှင့် စကောကရင်",
            "MBoard ပင်မစာမျက်နှာမှာ ကီးဘုတ်ဘာသာစကားများထဲက သုံးချင်တဲ့ ဘာသာစကားကို ဖွင့်ပါ။ Space ဘေးက ဘာသာစကားခလုတ်ကို နှိပ်ပြီး ကီးဘုတ်ပြောင်းပါ။ စာရိုက်နေချိန်မှာ ပေါ်လာတဲ့ စကားလုံးကို နှိပ်ရွေးနိုင်ပါတယ်။",
            "တႆး     မ → မႂ်ႇသုင်", "မန်     တ → တ္ၚဲ", "ကညီ     တ → တၢ်ဘျုး")
        step("ကချင်နှင့် ချင်း အက္ခရာများ",
            "အင်္ဂလိပ်ကီးဘုတ်မှာ a၊ u၊ o နဲ့ t ကို ခဏဖိပြီး လွှတ်ရင် ă၊ ŭ၊ ö နဲ့ ṭ ရပါမယ်။ è နဲ့ ē ရဖို့ e ကို ကြာကြာဖိပြီး ဆွဲရွေးပါ။ စာလုံးကြီးအတွက် Shift ကို အရင်နှိပ်ပါ။",
            "Jinghpaw     a → ă     u → ŭ     o → ö", "Hakha Chin     t → ṭ")
        step("Cursor ရွှေ့ရန်", "Space ကို ဖိထားပြီး ဘယ်ညာ ရွှေ့ပါ။", "← Space →")
        step("စာရွေးရန်",
            "MBoard လိုဂိုမှ Text editing ကို ဖွင့်ပါ။ Select ကို နှိပ်ပြီး မြားခလုတ်များဖြင့် စာရွေးပါ။ မြားနှစ်ထပ်ကို နှိပ်လျှင် စကားလုံးတစ်လုံးစီ ရွှေ့နိုင်ပါသည်။")
        step("Double-tap Space",
            "စာလုံးတစ်လုံးရိုက်ပြီး Space ကို နှစ်ချက်နှိပ်လျှင် အင်္ဂလိပ်စာအတွက် Full Stop နှင့် Space၊ မြန်မာစာအတွက် ပုဒ်မနှင့် Space ကို ရရှိပါမည်။",
            "Hello → Hello. ␣", "ဟုတ်ကဲ့ → ဟုတ်ကဲ့။ ␣")
        step("အသံဖြင့် စာရေးရန်",
            "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် လိုပါက MBoard တွင် “မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးရန်” ကို နှိပ်ပါ။ ကီးဘုတ်၏ မိုက်ခရိုဖုန်းခလုတ်ကို နှိပ်၍ ပြောပါ။ အစက်ပါလျှင် အွန်လိုင်းပို့ပါမည်။ Offline သုံးရန် ဖိထားပြီး လွှတ်မှ ပြောပါ။ ခဏနားလျှင် စာကို အလိုအလျောက် ထည့်ပေးပါမည်။ စောစောရပ်လိုလျှင် အသံလှိုင်းကို နှိပ်ပါ။ ပယ်ဖျက်ရန် ဖိထားပါ။ ထည့်လိုက်သည့်စာကို ပြန်ဖျက်ရန် Undo ကို နှိပ်ပါ။ စာရိုက်ထားလျှင် သို့မဟုတ် စာရိုက်မည့်နေရာ ပြောင်းထားလျှင် ထည့်လိုသည့်နေရာကို တို့ပြီး “စာထည့်ရန်” ကို နှိပ်ပါ။ စာအပြည့်အစုံကို ကြည့်ရန် “စာထည့်ရန်” ကို ဖိထားပါ။")
        step("Language Tools",
            "Offline ဖြင့် မြန်မာ ↔ အင်္ဂလိပ် ဘာသာပြန်ရန်သာ Offline Tools မှ မော်ဒယ် ရယူပါ။ စာမရွေးဘဲ စာအဆုံးတွင် တစ်ချက်တို့ပြီး မိုက်ခရိုဖုန်းဘေးမှ Language Tools ကို ဖွင့်ပါ။ ဘာသာစကားကို စစ်ပြီး အပြာရောင် ဘာသာပြန်ပုံကို နှိပ်ပါ။ ဘာသာပြန်ချက်ကို စစ်ဆေးပြီး အမှန်ခြစ်ပုံကို နှိပ်ပါ။ စာရှည်လျှင် “အစားထိုးပါ” သို့မဟုတ် “အောက်မှာထည့်ပါ” ကို ရွေးပါ။")
        step("ကူးထားသောစာကို ဘာသာပြန်ရန်",
            "Language Tools တွင် Paste ကို နှိပ်ပါ။ အပြာရောင် ဘာသာပြန်ပုံကို နှိပ်ပါ။ ဘာသာပြန်ချက်ကို နားထောင်ရန် စပီကာပုံကို နှိပ်ပါ။")
        step("Read Aloud",
            "MBoard → Offline Tools → အသံထွက်ဖတ်ပြခြင်း တွင် အသံနမူနာ ၄ မျိုးကို နားထောင်ပြီး နှစ်သက်ရာအသံကို တစ်ကြိမ် ဒေါင်းလုဒ်လုပ်ပါ။ ရေးထားသောစာကို ဖတ်ပြရန် Language Tools မှ စပီကာပုံကို နှိပ်ပါ။ ကူးထားသောစာကို ဖတ်ပြရန် ကလစ်ဘုတ်ပုံကို အရင်နှိပ်ပါ။ ဖတ်နှုန်းကို ရွေးနိုင်ပါသည်။ ဘာသာပြန်မော်ဒယ် မလိုပါ။")
        group {
            guideRow(READ_ALOUD, R.drawable.ic_read_aloud)
            guideRow(TRANSLATION, R.drawable.ic_translate)
        }
        step("လက်ရေးဖြင့် စာရေးနည်း",
            "ကီးဘုတ်ရှိ MBoard လိုဂိုကို နှိပ်ပြီး “လက်ရေး” ကို ရွေးပါ။ တက်ဘလက်တွင် ဘောပင်ပုံကိုလည်း နှိပ်နိုင်ပါသည်။ ပထမဆုံးအကြိမ်တွင် မြန်မာလက်ရေးမော်ဒယ်ကို ဒေါင်းလုဒ်လုပ်ပါ။ တစ်လုံးချင်းရေးပြီး အပေါ်တန်းမှ လိုချင်သောစာကို ရွေးပါ။ စာကြောင်းအသစ်စရန် ရေးထားသောစာကို ရွေးပြီးမှ ↵ ကို နှိပ်ပါ။ ဘယ်ဘက်အပေါ်ထောင့်ရှိ နောက်ပြန်မြားကို နှိပ်၍ စာပြန်ရိုက်နိုင်ပါသည်။")
        step("ဘာသာစကားပြောင်းရန်",
            "Space ဘေးက ကမ္ဘာလုံးပုံကို ဖိထားပြီး သုံးချင်တဲ့ ကီးဘုတ်ကို ရွေးပါ။ နောက်တစ်ခုကို ပြောင်းဖို့ ကမ္ဘာလုံးပုံကို နှိပ်ပါ ဒါမှမဟုတ် Space ပေါ်မှာ ဘယ်ဘက်ကို အမြန်ဆွဲပါ။ အရင်တစ်ခုကို ပြန်သွားဖို့ ညာဘက်ကို အမြန်ဆွဲပါ။ အပေါ်ပိုင်းမှာ တခြားကီးဘုတ်တွေကို ရွေးနိုင်ပါတယ်။ အင်္ဂလိပ်စာလုံးကြီး ဆက်တိုက်ရိုက်ရန် Shift ကို နှစ်ချက်နှိပ်ပါ။")
        step("ကီးဘုတ်တစ်ခုတည်း သုံးရန်",
            "MBoard → ကီးဘုတ်ဘာသာစကားများ မှာ သုံးချင်တဲ့ ဘာသာစကားတစ်ခုတည်းကို ဖွင့်ထားပါ။ Space ခလုတ် ပိုကျယ်လာပါမယ်။ အခြားကီးဘုတ်သို့ ပြောင်းရန် Select keyboard ကို နှိပ်ပါ။")
        step("သိမ်းထားသောစာများ",
            "MBoard → သိမ်းထားသောစာများ တွင် စာများကို သိမ်းထားနိုင်ပါသည်။ ကီးဘုတ်ပေါ်ရှိ စာညှပ်ပုံကို နှိပ်ပြီး ထည့်လိုသောစာကို တို့ပါ။ စာအပြည့်အစုံကို ကြည့်ရန် ဖိထားပါ။")
        step("Quick Paste",
            "စာ သို့မဟုတ် ဝဘ်လင့်ခ်ကို ကူးပြီး တစ်မိနစ်အတွင်း စာညှပ်ပုံဘေးရှိ ကလစ်ဘုတ်ပုံကို နှိပ်ပါ။ ပုံနှင့်အတူ စာပါလျှင် စာကိုသာ ထည့်ပေးပါသည်။ Quick Paste မရလျှင် စာရေးသည့်နေရာကို ဖိထားပြီး Paste ကို ရွေးပါ။")
        step("မကြာသေးမီက ကူးထားသောစာများ",
            "Clipboard history ကို မူလအတိုင်း ဖွင့်ထားပါသည်။ စာကူးပြီး ကီးဘုတ်ပေါ်ရှိ စာညှပ်ပုံကို နှိပ်လျှင် Recently copied တွင် တွေ့ရပါမည်။ ကူးထားသောစာ ၁၀ ခုအထိ တစ်နာရီကြာ မှတ်ထားပေးပါမည်။ ဆက်သိမ်းထားလိုသည့်စာကို ဖိထားပြီး Save ကို နှိပ်ပါ။ Keyboard Preferences တွင် Clipboard history ကို ပိတ်လျှင် ယာယီမှတ်ထားသောစာများ ပျက်သွားပါမည်။")
        step("ကီးဘုတ်နေရာ ချိန်ရန်",
            "MBoard လိုဂိုမှ Resize keyboard ကို ရွေးပါ။ ကီးဘုတ်ကို အပေါ်တင်ရန် Lift ကို သုံးပါ။ ဘယ်ညာရွှေ့ရန် Width ဖြင့် အကျယ်ကို လျှော့ပြီး Align ဖြင့် နေရာချပါ။ နမူနာကီးဘုတ်ကိုလည်း ဆွဲရွှေ့နိုင်ပါသည်။ သိမ်းရန် Done ကို နှိပ်ပါ။")
        step("ကီးဘုတ်ကို လွတ်လပ်စွာ ရွှေ့ရန်",
            "MBoard လိုဂိုမှ Floating keyboard ကို ရွေးပါ။ အောက်ဘက်ရှိ ဘားကို ဆွဲပြီး နေရာရွှေ့ပါ။ ဘားကို တစ်ချက်တို့ပြီး ထောင့်တစ်ခုကို ဆွဲလျှင် အရွယ်အစား ပြောင်းနိုင်ပါသည်။ ၃ စက္ကန့်ကြာ မသုံးလျှင် ကီးဘုတ် မှိန်သွားပါမည်။ စာဆက်ရိုက်နိုင်ပါသည်။ မူလပုံစံသို့ ပြန်ရန် ဘားဘေးရှိ ကီးဘုတ်ပုံကို တို့ပါ။")
        step("Emoji နှင့် Themes",
            "ပုဒ်ဖြတ်ခလုတ် (၊ သို့မဟုတ် ,) ကို ဖိပြီးလွှတ်လျှင် Emoji ပွင့်လာပါမည်။ အောက်တန်းရှိ ပုံများကို နှိပ်ပြီး အမျိုးအစား ရွေးနိုင်ပါသည်။ အသားအရောင် ပြောင်းရန် Emoji ကို ဖိထားပါ။ မြန်မာလိုဖြစ်စေ၊ အင်္ဂလိပ်လိုဖြစ်စေ ရှာနိုင်ပါသည်။ ကီးဘုတ်အရောင် ပြောင်းရန် MBoard လိုဂိုကို နှိပ်ပြီး Keyboard themes ကို ရွေးပါ။ အမြင့်ညှိရန် Resize keyboard ကို ရွေးပါ။ လက်ရှိဘာသာစကား၏ ကီးစာလုံးအရွယ်အစားကို ညှိရန် Key label size ကို ရွေးပါ။")
        step("စာလုံးအကြံပြုမှု",
            "အကြံပြုထားသော စာလုံးကို နှိပ်၍ ရွေးပါ။ မူလစာလုံးပေါင်းအတိုင်း ထားလိုလျှင် မျက်တောင်အတွင်းရှိ စာလုံးကို ရွေးပါ။ တွက်ချက်ရန် ညီမျှခြင်းအမှတ်အသားအထိ ရိုက်ပါ။",
            "၃×4=")
        step("ခလုတ်နှိပ်သံနှင့် တုန်ခါမှု",
            "MBoard → Keyboard Preferences တွင် ဖွင့်ပါ။ MBoard ခလုတ်နှိပ်သံကို ရွေးလျှင် ဖုန်း၏ Touch sounds ကို ဖွင့်ရန် မလိုပါ။ အသံအတိုးအကျယ်ကိုလည်း ရွေးနိုင်ပါသည်။ Silent Mode နှင့် Vibrate Mode တွင် အသံမမြည်ပါ။")
    }

    private fun LinearLayout.modesTips() {
        step("Offline Mode",
            "မြန်မာစကားကို စာပြောင်းရန် မော်ဒယ်ပါပြီးသား ဖြစ်ပါသည်။ ဘာသာပြန်ရန်၊ မြန်မာစာ ဖတ်ပြရန်နှင့် လက်ရေးသုံးရန် လိုအပ်သည့်ဖိုင်များကို Offline Tools မှ ရယူပါ။")
        step("Pro Mode",
            "MBoard → Pro တွင် ဖွင့်ပါ။ BYOK ဖြင့် ကိုယ်ပိုင် API Key သုံးနိုင်ပါသည်။ အစက်ပါသော မိုက်ကို တို့လျှင် ချက်ချင်း အသံဖမ်းပြီး အင်တာနက်မှတစ်ဆင့် အသံကို ပို့ပါမည်။ ဘာသာပြန်ရန် မော်ဒယ် ဒေါင်းလုဒ်လုပ်စရာ မလိုပါ။")
        step("တစ်ကြိမ်သာ Offline သုံးရန်",
            "အစက်ပါသော မိုက်ကို Offline ပေါ်သည်အထိ ဖိထားပြီး လွှတ်မှ ပြောပါ။ မပြောလိုတော့လျှင် ခလုတ်မှ လက်ကို ဘေးသို့ ဆွဲထုတ်ပြီး လွှတ်ပါ။")
        step("Language Tools တွင် ပြောင်းရန်",
            "အသံဖမ်းခြင်း၊ ဖတ်ပြခြင်းနှင့် စာပြင်ခြင်း ပြီးလျှင် အပေါ်ဘက်ရှိ Pro Mode ကို တို့ပါ။ Draft နှင့် Undo မပျောက်ပါ။ Offline Mode ကို ထပ်တို့လျှင် Pro ပြန်ဖြစ်ပါမည်။ နောက်တစ်ကြိမ် ဖွင့်လျှင် အက်ပ်ရှိ Pro အပြင်အဆင်အတိုင်း သုံးပါမည်။")
        step("ဘယ်အချိန်မှာ စာပို့သလဲ",
            "Language Tools ဖွင့်ရုံ၊ Paste လုပ်ရုံဖြင့် စာမပို့ပါ။ Pro Mode တွင် ဘာသာပြန်ရန်၊ စာပြင်ရန်၊ Suggest Replies သုံးရန် သို့မဟုတ် အသံဖြင့် ညွှန်ကြားရန် ရွေးမှသာ Draft ကို ပို့ပါသည်။ အသံထွက်ဖတ်ပြခြင်းနှင့် MSpeech Lite မှတ်စုများကို စက်ထဲတွင်သာ လုပ်ဆောင်ပါသည်။")
    }

    private fun LinearLayout.dictationTips() {
        step("ပထမဆုံး အသုံးပြုရန်",
            "MBoard တွင် ကီးဘုတ်ဖြင့် အသံရိုက်ရန် ဖွင့်ပြီး မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။")
        step("တိုက်ရိုက် စာထည့်ရန်",
            "စာထည့်မည့်နေရာကို တို့ပါ။ ကီးဘုတ်ပေါ်ရှိ မိုက်ကို တို့ပြီး ပြောပါ။ ခဏနားလျှင် စာထည့်ပေးပါမည်။ ချက်ချင်းပြန်ဖျက်လိုလျှင် Undo ကို နှိပ်ပါ။")
        step("မိုက်ပေါ်ရှိ အစက်",
            "အစက်ပါလျှင် Pro ဖြင့် အသံကို အွန်လိုင်းပို့ပါမည်။ Offline သုံးလိုလျှင် Offline ပေါ်သည်အထိ ဖိထားပြီး လွှတ်မှ ပြောပါ။")
        step("စာမထည့်မီ စစ်ရန်",
            "Language Tools ကို ဖွင့်ပြီး အောက်ဘက်ရှိ မိုက်ကို နှိပ်ပါ။ Draft တွင် စာထပ်ဖြည့်ပေးပါမည်။ စစ်ဆေးပြီးမှ အမှန်ခြစ်ကို နှိပ်ပါ။")
    }

    private fun LinearLayout.handwritingTips() {
        step("မော်ဒယ် ရယူရန်",
            "MBoard → Offline Tools → လက်ရေး တွင် မြန်မာလက်ရေးမော်ဒယ် (~12 MB) ကို ဒေါင်းလုဒ်လုပ်ပါ။ ကီးဘုတ်ရှိ လက်ရေးမှလည်း တိုက်ရိုက် ရယူနိုင်ပါသည်။")
        step("လက်ရေးဖြင့် ရေးရန်",
            "ကီးဘုတ်ရှိ MBoard လိုဂိုကို တို့ပြီး လက်ရေးကို ရွေးပါ။ လက်ချောင်း သို့မဟုတ် ဘောပင်ဖြင့် ရေးပြီး အပေါ်တန်းမှ လိုချင်သောစာကို တို့ပါ။")
        step("ပြန်ပြင်ရန်",
            "နောက်ဆုံးရေးခြစ်ထားသည့် မျဉ်းကို ဖျက်ရန် Backspace ကို တို့ပါ။ ကီးဘုတ်သို့ ပြန်သွားရန် နောက်ပြန်မြားကို တို့ပါ။")
    }

    private fun LinearLayout.downloadsTips() {
        step("ဘာသာပြန်ရန်",
            "MBoard → Offline Tools → Translation တွင် မြန်မာ ↔ အင်္ဂလိပ် မော်ဒယ် (266 MB) ကို ရယူပါ။ ထည့်သွင်းပြီးလျှင် 424 MB နေရာယူပါသည်။ အခြားဘာသာစကားများအတွက် ထပ်ဆောင်းဖိုင် လိုနိုင်ပါသည်။")
        step("ဒေါင်းလုဒ် ခဏရပ်ရန်",
            "Pause ကို နှိပ်ပြီး နောက်မှ Resume Download ဖြင့် ဆက်လက်ရယူနိုင်ပါသည်။ Cancel Download ကို နှိပ်လျှင် ရယူထားသည့် အပိုင်းများ ပျက်သွားပါမည်။")
        step("အသံနှင့် လက်ရေး",
            "အသံထွက်ဖတ်ပြခြင်းတွင် အသံနမူနာ နားထောင်ပြီး နှစ်သက်ရာအသံကို ရယူပါ။ ဖတ်ပြရန် ဘာသာပြန်မော်ဒယ် မလိုပါ။ လက်ရေးအတွက် လက်ရေးမော်ဒယ်ကို သီးခြား ရယူပါ။")
        step("ဖိုင်များ ဖျက်လျှင်",
            "ကီးဘုတ်နှင့် MSpeech Lite သည် ဘာသာပြန်မော်ဒယ်နှင့် ဖတ်ပြသည့်အသံများကို မျှသုံးပါသည်။ ဖျက်ပြီးလျှင် ပြန်သုံးရန် ထပ်မံရယူရပါမည်။ သိမ်းထားသည့် မှတ်စုနှင့် အသံဖိုင်များ မပျက်ပါ။")
    }

    private fun LinearLayout.translationTips() {
        step("Draft ကို ဖွင့်ရန်",
            "စာမရွေးဘဲ စာအဆုံးတွင် တို့ပြီး Language Tools ကို ဖွင့်ပါ။ စာကူးထည့်ရန် Paste ကို နှိပ်ပါ။ မိုက်ကို နှိပ်ပြီး ပြောလျှင် Draft တွင် စာထပ်ဖြည့်ပေးပါမည်။ မူရင်းစာ မပြောင်းသေးပါ။")
        step("စာတိုများကို အမြန်ပြင်ရန်",
            "ကီးဘုတ်အပေါ်တန်းမှ Refine သို့မဟုတ် Voice Instruction ကို တိုက်ရိုက်သုံးလျှင် မူရင်းစာနှင့် ရလဒ် နှစ်ခုလုံး စာလုံးရေ ၂၀၀ စီ မကျော်ဘဲ စာအပြည့်အစုံကို စစ်ဆေးနိုင်ပါက အလိုအလျောက် အစားထိုးပေးပါသည်။ အရင်စစ်ကြည့်လိုလျှင် Language Tools ကို ဖွင့်ပြီးမှ သုံးပါ။")
        step("ဘာသာပြန်ရန်",
            "Translate နှင့် Refine သုံးရန် စာရိုက်ကွက်ထဲတွင် စာရိုက်ပါ သို့မဟုတ် ကူးထည့်ပါ။ Translate ကို တို့လျှင် ဘာသာပြန်ချက်ကို အရင်ပြပါသည်။ ဘယ်ဘက်ရှိ ဘာသာစကားကို ပြောင်းလျှင် မူရင်းစာကို ပြန်လည်ဘာသာပြန်ပေးပါသည်။ စာရိုက်ကွက်ထဲ ထည့်ရန် ✓ ကို တို့ပါ။")
        step("Offline သို့မဟုတ် Pro",
            "Offline Mode တွင် မြန်မာ ↔ အင်္ဂလိပ် ဘာသာပြန်ရန် MBoard → Offline Tools → Translation မှ မော်ဒယ် (266 MB) ကို ရယူပါ။ Pro Mode တွင် အင်တာနက်သုံးပြီး မော်ဒယ် ရယူစရာ မလိုပါ။ Offline ပြောင်းရန် Pro Mode ကို တို့ပါ။")
        step("Pro ဖြင့် စာပြင်ရန်",
            "မှော်တုတ်ပုံကို တို့ပြီး စာရေးဟန်ကို ရွေးပါ။ စာတိုစေရန် Shorter ကို ရွေးပါ။ အသံဖြင့် ညွှန်ကြားလျှင် အသံနှင့် Draft ကို အွန်လိုင်းပို့ပါမည်။ ဆက်တိုက်ပြောရန် ∞ ကို နှိပ်ပါ။")
        step("နားထောင်ရန်",
            "မြင်နေရသော စာကို နားထောင်ရန် စပီကာပုံကို တို့ပါ။ အသံနှင့် ဖတ်နှုန်း ရွေးရန် ဖိထားပါ။ ဖတ်ပြရန် အင်တာနက် မသုံးပါ။")
        step("အပေါ်တန်းမှ ပြန်စာရွေးရန် (Pro)",
            "Customize Toolbar မှ Suggest Replies ကို ထည့်ပါ။ ထိုခလုတ်ကို နှိပ်လျှင် စာရိုက်ကွက်ထဲရှိ စာကို အွန်လိုင်းပို့ပါသည်။ စာမရှိလျှင် ဝင်လာသောစာကို ကူးပြီး Paste & Suggest နှိပ်ပါ။ ပြန်စာရွေးလျှင် စာတိုကို အစားထိုးပေးပြီး စာရှည်ကို အရင်ပြပါသည်။")
        step("Language Tools မှ ပြန်စာရွေးရန်",
            "ကူးထားသောစာကို Paste နှိပ်၍ ထည့်ပါ။ More (⋯) မှ Suggest Replies ကို ရွေးလျှင် မြင်ရသောစာကို အွန်လိုင်းပို့ပြီး ပြန်စာ ၃ မျိုး ပြပေးပါမည်။ Auto ကို တို့ပြီး ဘယ်သူ့ကို ပြန်ရေးမလဲ ရွေးပြောင်းလျှင် စာနှင့် ရွေးချယ်မှုကို ပို့ပြီး ပြန်စာအသစ်များ ပြပေးပါမည်။ ပြန်စာတစ်ခုကို ရွေးပြီး စစ်ကြည့်ပါ။ ထည့်ရန် အမှန်ခြစ်ကို နှိပ်ပါ။ အလိုအလျောက် မပို့ပါ။")
        step("မူရင်းစာ ပြန်ယူရန်",
            "Draft ကို တစ်ဆင့်ချင်း ပြန်ပြင်ရန် Undo ကို နှိပ်ပါ။ အစက ရေးထားသောစာကို ပြန်ယူရန် More (⋯) မှ Restore Original Draft ကို ရွေးပါ။")
        step("စစ်ဆေးပြီး စာထည့်ရန်",
            "အမှန်ခြစ်ကို တို့လျှင် စစ်ဆေးနိုင်သော စာတိုကို တိုက်ရိုက် အစားထိုးပေးပါသည်။ စာရှည်လျှင် Add Below သို့မဟုတ် Replace ကို ရွေးပါ။ ကူးထည့်ထားသောစာကို မူရင်းအစား ထည့်မပေးပါ။ စာမပြင်ဘဲ ထွက်ရန် ပိတ်ပါ။")
        step("MSpeech Lite မှတ်စုများ",
            "မှတ်စုဘေးရှိ Translate ကို နှိပ်ပါ။ ဘာသာပြန်ချက်အသစ်ကို အလိုအလျောက် သိမ်းပေးပါသည်။ Save translation with note ပေါ်လာလျှင် ဘာသာပြန်ချက်ကို စစ်ဆေးပြီး သိမ်းလိုမှသာ နှိပ်ပါ။")
        step("Offline ဘာသာပြန်ရန် စာရှည်လျှင်",
            "စာလုံးရေ ၂၀၀၀ သို့မဟုတ် 32 KiB ကျော်လျှင် စာကို အပိုင်းခွဲပြီး ဘာသာပြန်ပါ။")
    }

    private fun LinearLayout.readAloudTips() {
        step("ရေးထားသောစာကို ဖတ်ပြရန်",
            "ကီးဘုတ်ပေါ်ရှိ Language Tools ကို ဖွင့်ပါ။ ဖတ်မည့်စာကို စစ်ပြီး စပီကာပုံကို နှိပ်ပါ။ အသံမဖွင့်ဘဲ သိမ်းရန် သို့မဟုတ် ဖတ်နှုန်းပြောင်းရန် စပီကာပုံကို ဖိထားပါ။")
        step("ကူးထားသောစာကို ဖတ်ပြရန်",
            "စာကို Copy လုပ်ပြီး Language Tools ကို ဖွင့်ပါ။ ကလစ်ဘုတ်ပုံကို နှိပ်ပြီး Paste လုပ်ပါ။ ဖတ်မည့်စာသာ ပြောင်းသွားပြီး ရေးထားသောစာ မပြောင်းပါ။")
        step("ဖတ်နှုန်း ပြောင်းရန်",
            "ဖြည်းဖြည်းဖတ်ရန် 0.8×၊ ပုံမှန်ဖတ်ရန် 1×၊ မြန်မြန်ဖတ်ရန် 1.2× ကို ရွေးပါ။ ခဏရပ်ရန် Ⅱ၊ ဆက်ဖတ်ရန် ▶ ကို နှိပ်ပါ။ အပြီးရပ်ရန် ကီးဘုတ်တွင် နောက်ပြန်မြား၊ MSpeech Lite တွင် ■ ကို နှိပ်ပါ။")
        step("အသံ သိမ်းရန်",
            "ဖတ်မည့်စာဘေးရှိ အောက်မြားပုံကို နှိပ်ပါ။ အမှန်ခြစ်ပေါ်လျှင် စာ၊ အသံနှင့် ဖတ်နှုန်းကို သိမ်းပြီးပါပြီ။ အသံဖိုင် ပြင်ဆင်ရန် MBoard ကို ဖွင့်ထားပါ။ သိမ်းထားသောအသံများ သို့မဟုတ် MSpeech → Menu → Saved Audio တွင် နားထောင်နိုင်ပြီး မျှဝေနိုင်ပါသည်။")
        step("အသံ ရွေးရန်",
            "MBoard → Offline Tools → အသံထွက်ဖတ်ပြခြင်း တွင် ▶ ကို နှိပ်ပြီး အသံနမူနာ နားထောင်ပါ။ နှစ်သက်ရာအသံကို ရယူရန် Download ကို နှိပ်ပါ။ ပထမဆုံး ရယူထားသောအသံကို အလိုအလျောက် ရွေးပေးပါမည်။ အသံပြောင်းရန် ရယူထားသော အသံအမည်ကို နှိပ်ပါ။")
        step("အခြားဘာသာစကားဖြင့် ဖတ်ပြရန်",
            "ဘာသာပြန်ရန်နှင့် ဖတ်ပြရန် လိုအပ်သည့် ဖိုင်များ မတူပါ။ ဥပမာ၊ ကိုရီးယားစာကို ဖတ်ပြရန် Add Korean voice ကို နှိပ်ပြီး Korean ကို ရွေးပါ။ အသံကို ဒေါင်းလုဒ်လုပ်ပြီးလျှင် MBoard သို့ ပြန်လာပြီး စပီကာပုံကို ထပ်နှိပ်ပါ။")
        step("MSpeech Lite တွင် နားထောင်ရန်",
            "မိုက်ခရိုဖုန်းပုံ၏ အပေါ်ဘက် သို့မဟုတ် ဘယ်ဘက်ရှိ စပီကာပုံကို နှိပ်ပါ။ စာရိုက်ပါ သို့မဟုတ် ကူးထည့်ပါ။ ပြီးလျှင် “အသံထွက်ဖတ်ပါ” ကို နှိပ်ပါ။ သိမ်းထားသော မှတ်စုကို နားထောင်ရန် မှတ်စုဘေးရှိ စပီကာပုံကို နှိပ်ပါ။")
        step("အင်တာနက်မလိုဘဲ ဖတ်ရန်",
            "မြန်မာစာ၊ အင်္ဂလိပ်စာနှင့် နှစ်ဘာသာရောထားသောစာကို မူရင်းအတိုင်း ဖတ်ပေးပါသည်။ ဘာသာပြန်မော်ဒယ် မလိုပါ။ ကီးဘုတ်တွင် Offline Mode ဖြင့် စာလုံးရေ ၅၀၀၀ အထိ၊ Pro Mode ဖြင့် စာလုံးရေ ၁၀၀၀၀ အထိ ဖတ်နိုင်သည်။ စာအရွယ်အစား 128 KiB ထက် မကျော်ရပါ။ MSpeech Lite တွင် စာလုံးရေ ၁၀၀၀၀ (256 KiB) အထိ ဖတ်နိုင်ပြီး အသံသိမ်းနိုင်သည်။")
    }

    private fun LinearLayout.privacy() {
        step("MBoard for Android",
            "You do not need an account. For privacy questions or requests, email eimg@fairwayweb.com. " +
                "We use your address and message to handle support requests. GitHub issues are public.")
        step("Typing",
            "Typing and standard dictation work offline. MBoard has no ads and does not log keystrokes. " +
                "It reads nearby text to compose words and suggest completions. Ordinary fields that disable suggestions or provide autocomplete can still show bundled dictionary suggestions without learned words or personal shortcuts. " +
                "In private text fields, composition and offline suggestions use the keys you type in this session. A suggestion tap, dictation or Undo checks nearby text to verify the edit. Private fields skip learning, clipboard tools and online processing.")
        step("Email & Websites",
            "Email and website suggestions and remembering start on. In eligible email and URL fields, MBoard can keep up to 128 complete email addresses and website hostnames you type or choose, with usage counts and order. These stay on this device. MBoard does not import pasted addresses, contacts or browser history, or store URL paths, queries or fragments in this list. Ordinary text uses only common domains for address completion. Hold a remembered choice to forget it. Clearing learned words also clears this list. Manage suggestions, remembering and clearing in Keyboard Preferences.")
        step("Optional MBoard Pro",
            "Pro starts off. It uses the internet and third-party AI. When you tap Enable Pro, MBoard sends your device’s public key over HTTPS to MBoard in Singapore. If asked for an Invite Code, MBoard sends the code you enter when you confirm. Registration can complete before the microphone prompt. Enabling Pro requires microphone permission and turns on keyboard dictation. " +
                "Request Invite Code opens a draft email without your code or API key. You choose whether to send it. For automatic access and ordinary invitations, Android Keystore supplies a one-time hardware proof and certificate chain. MBoard checks the app signature and boot state, then discards the proof. Recovery codes from support skip this hardware check. The unlocked device grant requires a new proof when turning Pro back on. The private key stays in Android Keystore. MBoard remembers registration without saving your code. Turning Pro back on or opening Pro settings while enabled checks access and model names without audio or drafts.")
        step("OpenAI Compatible", "For OpenAI Compatible, your device contacts the HTTPS server you enter directly. The key, audio and text bypass MBoard’s server and no MBoard registration is needed. The key stays in the same protected device storage as other BYOK keys. For catalog profiles, Test Connection and model refreshes send the key to list models, including when you reopen BYOK while it is off. Manual profiles skip discovery and require verification of each remote model. Test Voice sends one recorded phrase and Test Text sends a sample sentence. These tests are optional for catalog profiles. Tests and keyboard requests may cost credits. The app and keyboard store model verification status locally. With offline voice, dictation stays local and Voice Instruction sends the transcript and draft for writing. Review your server’s retention and training policies before use. References below to routing through MBoard apply to the other providers.")
        step("Preset BYOK providers",
            "BYOK registers your public signing key without an Invite Code or hardware verification. When you turn on Use BYOK, your inference key is encrypted with Android Keystore outside backups. MBoard receives it over signed HTTPS for validation, quota checks and each online operation. MBoard forwards it in memory to the provider you choose (OpenRouter, Hugging Face, OpenAI or Google Gemini). Your key pays for usage. Opening enabled Pro settings checks usage and available limits. Opening BYOK refreshes the model list with your saved key even if BYOK is off. Replace or remove the key in BYOK. Removal does not revoke it at the provider.")
        step("What Pro sends",
            "Opening Language Tools does not record or send text. The microphone and ∞ send audio through MBoard to your selected voice model (Free Pro uses ElevenLabs Scribe). Continuous mode sends clips as you speak. " +
                "Voice Instruction also sends the transcript and active draft for writing. Refine sends the draft and chosen style. The Translate shortcut sends the draft and suggested language immediately. Changing the language sends the original text again. Suggest Replies sends the full draft or preview and any selected relationship for three suggestions. Paste & Suggest sends the copied message. Changing the relationship or regenerating sends the message again. " +
                "Writing Preferences are saved on this device. Each Pro Suggest Replies, Refine or Translate request includes only that tool’s saved preference, if any. " +
                "These writing requests go through MBoard to the selected text model. Free Pro uses DeepSeek V4.1 Flash on DigitalOcean or Fireworks AI. Providers may process requests outside Singapore. " +
                "Paste and Restore Original Draft run on your device. Check the preview before requesting an online edit.")
        step("Pro privacy and controls",
            "MBoard processes audio, transcripts, drafts, writing preferences and replies in memory without saving or logging them on our server. Free Pro uses OpenRouter zero data retention routes and disallows provider training. Older zero-retention profiles keep that routing when you change Reasoning or turn Use BYOK back on. MBoard asks before saving a model that requires leaving zero retention. New BYOK selections follow your provider’s data policies. It and its processors may retain content or use it for training, including on free tiers. " +
                "Providers may cache prompts in memory. OpenRouter keeps usage metadata, may categorize prompts anonymously and may retain material flagged for suspected child sexual abuse for review and legal reporting. " +
                "Closing the panel discards session history and cancels queued work. Sent requests may finish. Hold the Pro microphone for offline dictation or disable Pro in MBoard → Pro.")
        step("Pro access records",
            "To limit abuse, MBoard uses a temporary IP-based identifier each minute, short-lived replay checks and daily per-device counts. We keep aggregate spending for the current month. " +
                "Disabling Pro or uninstalling MBoard leaves the registration on our server. Code hashes and linked public keys have no scheduled deletion date. Revoking a code removes its registrations and keeps the hash to prevent reuse. " +
                "For deletion requests, email eimg@fairwayweb.com without including codes or private content.")
        step("Data on your device",
            "MBoard stores your settings, shortcuts and recent emoji on this device. Suggestions and learning start on unless you saved a different choice. MBoard remembers accepted words, completed English words and recognized Burmese expressions with up to two preceding words, including mixed-language combinations. " +
                "You can delete shortcuts, learned words and recent emoji in Keyboard Preferences. " +
                "You can remove the resized copy of your keyboard photo in Themes. MBoard excludes its data from Android backups.")
        step("Quick Paste",
            "While the keyboard is open in an eligible field, Quick Paste checks the copy time, text type and sensitivity flag. " +
                "Copies captured by history while the keyboard is open can appear on the Paste button for up to ten seconds. Tap to insert the copied text. MBoard temporarily keeps edit context for Undo while you edit. " +
                "Turn off Quick Paste in the logo menu or Keyboard Preferences.")
        step("Clipboard history",
            "On by default. While enabled, MBoard automatically reads newly copied text " +
                "while the keyboard service runs, even when hidden. It keeps the text of formatted copies and standalone web links. " +
                "It uses the caption when supplied with a link or image. It never opens links or attachments. " +
                "It skips restricted fields and copies marked sensitive. " +
                "Other apps may leave secrets unmarked. Up to 10 distinct copies stay in memory for up to an hour. " +
                "Turn it off in Keyboard Preferences to clear them. Hold a recent copy to delete it or save it permanently on this device.")
        step("Saved Text",
            "MBoard saves only the items you choose to keep on this device. Paste to save lets you review copied text first. " +
                "MBoard checks nearby text and temporarily remembers replaced text for Undo while the panel is open. " +
                "Delete entries in MBoard → သိမ်းထားသောစာများ (Saved Text). Copies already inserted in other apps remain there.")
        step("Dictation and voice notes",
            "Standard dictation and MSpeech convert speech to text on this device. In MSpeech, tap ∞ to keep recording through silence, screen lock and app switches. Use Pause or Stop to stop capture. " +
                "MSpeech Lite saves notes and original audio on this device by default. In Original Recordings, change how long to keep new recordings, turn saving audio off or delete audio without losing text. Longer notes also use a temporary recovery queue. " +
                "Keyboard dictation stays out of this history.")
        step("Saved Audio",
            "Save Audio keeps the passage, voice, speed and date on this device. MBoard prepares the audio offline. " +
                "Share only with apps you trust. Delete individual readings or clear them all in Saved Audio. Clearing voice notes keeps saved readings.")
        step("Read Aloud voices",
            "Optional downloads contact GitHub and its file delivery service, which receive a file request and your IP address. Samples and downloaded Nara voices work offline. GitHub receives no text or audio.")
        step("System voices",
            "When you play a passage or translation with a system voice, the Android speech engine receives the text. " +
                "MBoard requests installed voices marked for offline use. The engine has its own privacy policy. Opening voice setup sends no passage text.")
        step("Downloads and Google ML Kit",
            "MBoard uses internet access to download the English and Burmese model from GitHub and additional language packs from Google. " +
                "ML Kit recognizes Burmese handwriting, identifies copied languages and translates other languages through English on your device. " +
                "Download providers receive your IP address and file requests over HTTPS. Google receives SDK usage and diagnostics, including app and device details, installation identifiers, detected and selected languages, text sizes, timing and errors. " +
                "ML Kit processes handwriting and translations on this device.")
        step("Handwriting",
            "Download the optional Burmese model from Google in MBoard or the keyboard. Only the strokes you draw in the pad go to the recognizer. MBoard keeps them in memory and clears them when you insert a suggestion, clear the pad or leave it. Manage the model in MBoard → Offline Tools → လက်ရေး.")
        step("Translation and sharing",
            "MSpeech Lite automatically saves new translations with the note. Uncertain results, unchanged text and replacements require manual saving. " +
            "Language Tools runs on this device in Offline Mode. In Pro Mode, translation and rewriting run online. MSpeech translation runs on this device. Paste requests clipboard text only when you tap it. Read Aloud saves text and audio only when you choose Save Audio. " +
                "Copy puts text on the system clipboard. Share sends it to the app you choose. The app you type into receives inserted text.")
        step("Keeping and deleting data",
            "MBoard uses private Android app storage. Turning off learning keeps existing words. Deleting a note removes its translations. Removing a model keeps saved text. " +
                "To erase all local MBoard data, clear app storage in Android Settings or uninstall MBoard. This leaves copies you shared and provider records outside the app.")
    }

    private fun LinearLayout.credits() {
        title("Freococo MyanmarTranslator 210M Pro")
        note("Apache 2.0. MBoard quantizes the weights to 10 bits for download. The tokenizer is unchanged.")
        note("The Android decoder uses code from MBoard and MSpeech (MIT) and Google SentencePiece (Apache 2.0).")
        item(action("MBoard translation model · GitHub ↗") {
            external(Intent.ACTION_VIEW, "https://github.com/eimg/mboard/releases/tag/translation-v1")
        })
        title("Nara Mini v1 · Nara contributors")
        note("Htet Myat, Shoon, Thazin and Ko Banyar. MBoard uses mixed INT4/INT8 quantization and windowed inference for mobile playback.")
        item(action("YeeNyunn/nara-mini-v1 ↗") { external(Intent.ACTION_VIEW, ReadingVoices.ORIGINAL) })
        item(action("Nara Audio ↗") { external(Intent.ACTION_VIEW, "https://naraaudio.app") })
        item(action("MBoard voice packs · GitHub ↗") {
            external(Intent.ACTION_VIEW, ReadingVoices.RELEASES + "tag/" + ReadingVoices.VERSION)
        })
        title("Open-source licenses")
        assets.list("licenses").orEmpty().sorted().forEach { file ->
            item(action(file.substringBeforeLast('.').replace('-', ' ')) { openNotice(file) })
        }
    }

    // Some runtime notices span thousands of lines. Lay out only the visible paragraphs.
    private fun openNotice(file: String) {
        val list = ListView(this).apply {
            divider = null
            setPadding(dp(20), dp(12), dp(20), dp(12))
            clipToPadding = false
        }
        val window = AlertDialog.Builder(this).setTitle(file.substringBeforeLast('.'))
            .setView(list).setPositiveButton("Close", null).show()
        reader.execute {
            val pages = runCatching {
                assets.open("licenses/$file").bufferedReader().useLines { lines ->
                    lines.chunked(14).map { it.joinToString("\n") }.toList()
                }
            }.getOrElse { listOf("Could not open this notice.") }
            runOnUiThread {
                if (isFinishing || isDestroyed || !window.isShowing) return@runOnUiThread
                list.adapter = object : BaseAdapter() {
                    override fun getCount() = pages.size
                    override fun getItem(position: Int) = pages[position]
                    override fun getItemId(position: Int) = position.toLong()
                    override fun areAllItemsEnabled() = false
                    override fun isEnabled(position: Int) = false
                    override fun getView(position: Int, recycled: View?, parent: ViewGroup): View =
                        (recycled as? TextView ?: label("", 13f)).apply { text = getItem(position) }
                }
            }
        }
    }

    companion object {
        internal const val GUIDE = "guide"
        internal const val ABOUT_MSPEECH = "About MSpeech"
        internal const val TRANSLATION = "Language Tools"
        internal const val PRO = "Pro Guide"
        internal const val MODES = "Offline & Pro"
        internal const val DICTATION = "အသံဖြင့် စာရေးနည်း"
        internal const val HANDWRITING = "လက်ရေးဖြင့် စာရေးနည်း"
        internal const val DOWNLOADS = "Offline Tools အသုံးပြုနည်း"
        internal const val READ_ALOUD = "စာကို နားထောင်နည်း"
        private const val TYPING = "Typing Tips"
        private const val PRIVACY = "Privacy Policy"
        internal const val CREDITS = "Credits and Licenses"
        private val reader = Executors.newSingleThreadExecutor()
    }
}
