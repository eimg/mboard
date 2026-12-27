package org.eimg.mboard.ui

import org.json.JSONObject
import java.text.DateFormat
import java.util.Date
import java.util.Locale

internal fun quotaText(quota: JSONObject?, personal: Boolean): String {
    if (!personal) {
        if (quota == null || !quota.has("percent") || !quota.has("resetAt")) return "လက်ကျန် မသိရသေးပါ။"
        val reset = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT)
            .format(Date(quota.optLong("resetAt") * 1000))
        val warning = if (quota.optBoolean("shared")) "ဝန်ဆောင်မှု ကန့်သတ်ချက် ပြည့်ပါပြီ။\n" else ""
        return warning + "ယနေ့ ဤစက်တွင် ${quota.optInt("percent")}% ကျန်သည်။ · $reset ပြန်စမည်။"
    }
    fun amount(field: String): String? = quota?.optDouble(field)?.takeIf { it.isFinite() && it >= 0 }?.let {
        if (it > 0 && it < 0.0001) "< $0.0001" else String.format(Locale.US, "$%.4f", it)
    }
    return listOfNotNull(
        amount("limit_remaining")?.let { "Key လက်ကျန် $it" } ?: "Key လက်ကျန် မသိရသေးပါ။",
        amount("limit")?.let { "ကန့်သတ်ငွေ $it" },
        amount("usage")?.let { "သုံးပြီး $it" },
        quota?.optString("limit_reset")?.takeIf { it.isNotBlank() }?.let { "Key reset $it" },
        amount("effective_budget")?.let { "သုံးနိုင်ငွေ လက်ကျန် $it" },
        quota?.optLong("effectiveResetAt")?.takeIf { it > 0 }?.let {
            DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(it * 1000)) + " ပြန်စမည်။"
        }
    ).joinToString(" · ")
}
