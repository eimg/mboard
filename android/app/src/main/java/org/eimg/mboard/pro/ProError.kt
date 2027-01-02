package org.eimg.mboard.pro

/** Only the compact copy is used in the keyboard. Never display server or exception text. */
internal enum class ProProblem(val compact: String, private val detail: String) {
    INCOMPATIBLE_VOICE("BYOK Voice Model စစ်ပါ", "This model rejected transcription. Select another voice model or retest it."),
    VOICE_OUTPUT("Voice Model ပြန်စမ်းပါ",
        "%P ၏ Voice Model ထံမှ သုံးနိုင်သော ရလဒ် မရပါ။ ပြန်စမ်းပါ သို့မဟုတ် အခြား Voice Model ရွေးပါ။"),
    TEXT_OUTPUT("Text Model ပြန်စမ်းပါ",
        "%P ၏ Text Model ထံမှ သုံးနိုင်သော ရလဒ် မရပါ။ ပြန်စမ်းပါ သို့မဟုတ် အခြား Text Model ရွေးပါ။"),
    VOICE_MODEL("Voice Model ပြောင်းပါ",
        "BYOK တွင် ရွေးထားသော Voice Model ကို %P မှာ မရနိုင်တော့ပါ။ အခြား Voice Model ရွေးပါ။"),
    TEXT_MODEL("Text Model ပြောင်းပါ",
        "BYOK တွင် ရွေးထားသော Text Model ကို %P မှာ မရနိုင်တော့ပါ။ အခြား Text Model ရွေးပါ။"),
    BOTH_MODELS("BYOK Model ပြောင်းပါ",
        "%P တွင် ယခင် Model နှစ်ခုလုံး မရနိုင်တော့ပါ။ BYOK တွင် Voice Model နှင့် Text Model အသစ် ပြန်ရွေးပါ။"),
    NO_VOICE("Voice Model မရှိပါ",
        "ဤ Key ဖြင့် %P တွင် MBoard သုံးနိုင်သော Voice Model မတွေ့ပါ။ အသံမှ စာပြောင်းခွင့်ရှိသော Key သို့မဟုတ် အခြား Provider ကို သုံးပါ။"),
    NO_TEXT("Text Model မရှိပါ",
        "ဤ Key ဖြင့် %P တွင် MBoard သုံးနိုင်သော Text Model မတွေ့ပါ။ စာရေးခွင့်ရှိသော Key သို့မဟုတ် အခြား Provider ကို သုံးပါ။"),
    NO_MODELS("BYOK Model မရှိပါ",
        "%P တွင် MBoard သုံးနိုင်သော Model မတွေ့ပါ။ Key ၏ Model အသုံးပြုခွင့်ကို စစ်ပါ သို့မဟုတ် အခြား Provider ရွေးပါ။"),
    VOICE_REQUEST("Voice Model စစ်ပါ",
        "%P က အသံမှ စာပြောင်းရန် တောင်းဆိုမှုကို လက်မခံပါ။ BYOK တွင် Voice Model ပြောင်းပြီး ပြန်စမ်းပါ။"),
    TEXT_REQUEST("Text Model စစ်ပါ",
        "%P က စာရေးရန် တောင်းဆိုမှုကို လက်မခံပါ။ BYOK တွင် Text Model ပြောင်းပြီး ပြန်စမ်းပါ။"),
    CATALOG("BYOK ပြန်စစ်ပါ",
        "%P ထံမှ Model စာရင်း မရသေးပါ။ ခဏစောင့်ပြီး ထပ်စစ်ပါ။"),
    PROVIDER_ACCESS("Key ခွင့်ပြုချက် စစ်ပါ",
        "%P က အသုံးပြုခွင့် မပေးပါ။ Provider အကောင့်တွင် API Key ၏ ခွင့်ပြုချက်နှင့် Model အသုံးပြုခွင့်ကို စစ်ပါ။"),
    PROVIDER_QUOTA("BYOK လက်ကျန် စစ်ပါ",
        "%P ၏ အသုံးပြုခွင့် ကန့်သတ်ချက် ပြည့်သွားပါပြီ။ Provider အကောင့်တွင် လက်ကျန်ငွေနှင့် Usage Limit ကို စစ်ပါ။"),
    PROVIDER_BUSY("ခဏနေမှ ပြန်စမ်းပါ",
        "%P သို့ အချိန်တိုအတွင်း တောင်းဆိုမှု များနေပါသည်။ ခဏစောင့်ပြီး ပြန်စမ်းပါ။"),
    REGISTRATION_RETRY("Pro ပြန်ဖွင့်ပါ",
        "စက်အတည်ပြုမှုကို အစမှ ပြန်လုပ်ရန် လိုပါသည်။ ခဏစောင့်ပြီး Pro ကို ပြန်ဖွင့်ပါ။"),
    CREDENTIAL("BYOK ပြန်စစ်ပါ",
        "BYOK တွင် Provider၊ API Key နှင့် Model ရွေးချယ်မှုကို ပြန်စစ်ပါ။"),
    SAVED_KEY("BYOK Key ပြန်ထည့်ပါ",
        "ဤစက်တွင် သိမ်းထားသော API Key ကို ဖတ်၍ မရပါ။ စက်ကို လော့ခ်ဖွင့်ပြီး ပြန်စမ်းပါ။ မရသေးလျှင် BYOK တွင် Key ပြန်ထည့်ပါ။"),
    MODEL_UNAVAILABLE("BYOK Model စစ်ပါ",
        "%P တွင် ရွေးထားသော Model ကို သုံး၍ မရပါ။ BYOK တွင် Voice Model နှင့် Text Model ကို ပြန်စစ်ပါ။"),
    REJECTED_KEY("API Key စစ်ပါ",
        "%P က API Key ကို လက်မခံပါ။ Provider မှန်မမှန် စစ်ပြီး အသုံးပြုခွင့်ရှိသော Key ကို ပြန်ထည့်ပါ။"),
    BYOK_REGISTRATION("BYOK ပြန်ချိတ်ပါ",
        "MBoard တွင် ဤစက်ကို မှတ်ပုံတင်၍ မရသေးပါ။ API Key ကို မစစ်ရသေးပါ။ အင်တာနက် စစ်ပြီး ပြန်စမ်းပါ။"),
    ENROLLMENT("Pro ပြန်ဖွင့်ပါ",
        "ဤစက်အတွက် Pro ကို ထပ်မံဖွင့်ရန် လိုပါသည်။ MBoard တွင် Pro ကို ပြန်ဖွင့်ပါ။"),
    SUSPENDED("Pro ရပ်ဆိုင်းထားသည်",
        "ဤစက်၏ Pro အသုံးပြုခွင့်ကို ရပ်ဆိုင်းထားပါသည်။ အကူအညီအတွက် MBoard ကို ဆက်သွယ်ပါ။"),
    VERIFICATION("Pro ပြန်စစ်ပါ",
        "ဤစက်၏ Pro မှတ်ပုံတင်မှုကို အတည်မပြုနိုင်ပါ။ စက်၏ နေ့စွဲနှင့် အချိန် မှန်မမှန် စစ်ပြီး ပြန်စမ်းပါ။"),
    INVITE_REQUIRED("Invite Code လိုသည်",
        "လောလောဆယ် Pro ကို အလိုအလျောက် ဖွင့်၍ မရပါ။ Invite Code ထည့်ပါ သို့မဟုတ် Request Invite Code ကို နှိပ်ပါ။"),
    INVALID_CODE("Invite Code စစ်ပါ",
        "Invite Code ကို အတည်မပြုနိုင်ပါ။ စာလုံးများကို ပြန်စစ်ပါ။ လိုအပ်လျှင် Code အသစ် တောင်းပါ။"),
    INVITE_VERIFICATION("Pro ပြန်စစ်ပါ",
        "Invite Code နှင့် ဤစက်ကို အတည်မပြုနိုင်ပါ။ Code ကို စစ်ပြီး ပြန်စမ်းပါ။ မရသေးလျှင် MBoard ထံ အကူအညီ တောင်းပါ။"),
    BUSY("ခဏနေမှ ပြန်စမ်းပါ",
        "Pro ဝန်ဆောင်မှု လောလောဆယ် မအားသေးပါ။ ခဏစောင့်ပြီး ပြန်စမ်းပါ။"),
    LIMITED("Pro Limit ပြည့်ပြီ",
        "Pro အသုံးပြုခွင့် ကန့်သတ်ချက် ပြည့်သွားပါပြီ။ လက်ကျန်နှင့် ပြန်သုံးနိုင်မည့်အချိန်ကို Pro တွင် စစ်ပါ။"),
    UNAVAILABLE("Pro ပြန်စမ်းပါ",
        "MBoard Pro နှင့် ချိတ်ဆက်၍ မရသေးပါ။ အင်တာနက် စစ်ပြီး ပြန်စမ်းပါ။"),
    UNSUPPORTED("Pro အကူအညီ တောင်းပါ",
        "ဤစက်ကို အတည်မပြုနိုင်ပါ။ MBoard ထံမှ စက်အတည်ပြုရန် မလိုသော Invite Code တောင်းပါ။");

    fun explanation(provider: String? = null): String =
        detail.replace("%P", provider?.takeIf { it in ProClient.providers } ?: "Provider")

    companion object {
        fun from(status: Int, hint: String? = null): ProProblem {
            val problem = when (hint) {
                "voice_model" -> if (status == 406) VOICE_MODEL else null
                "text_model" -> if (status == 406) TEXT_MODEL else null
                "models" -> if (status == 406) BOTH_MODELS else null
                "no_voice" -> if (status == 406) NO_VOICE else null
                "no_text" -> if (status == 406) NO_TEXT else null
                "no_models" -> if (status == 406) NO_MODELS else null
                "voice_request" -> if (status == 406) VOICE_REQUEST else null
                "text_request" -> if (status == 406) TEXT_REQUEST else null
                "catalog" -> if (status == 406) CATALOG else null
                "provider_access" -> if (status == 424) PROVIDER_ACCESS else null
                "provider_quota" -> if (status == 402) PROVIDER_QUOTA else null
                "provider_busy" -> if (status == 503) PROVIDER_BUSY else null
                "voice_output" -> if (status == 503) VOICE_OUTPUT else null
                "text_output" -> if (status == 503) TEXT_OUTPUT else null
                "retry_registration" -> if (status == 403 || status == 422) REGISTRATION_RETRY else null
                else -> null
            }
            return problem ?: when (status) {
                400 -> CREDENTIAL
                406 -> MODEL_UNAVAILABLE
                424 -> REJECTED_KEY
                410 -> ENROLLMENT
                423 -> SUSPENDED
                401 -> VERIFICATION
                428 -> INVITE_REQUIRED
                403 -> INVALID_CODE
                429, 503 -> BUSY
                402 -> LIMITED
                422 -> UNSUPPORTED
                else -> UNAVAILABLE
            }
        }
    }
}

internal class ProError(val status: Int, val problem: ProProblem = ProProblem.from(status)) : Exception() {
    val compact get() = problem.compact
    fun explanation(provider: String? = null) = problem.explanation(provider)
}
