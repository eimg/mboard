package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.ScaleDrawable
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ReplacementSpan
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import org.eimg.mboard.R
import org.json.JSONObject
import java.text.DateFormat
import java.util.Date
import java.util.Locale

internal data class QuotaDisplay(
    val balance: String,
    val reset: String = "",
    val warning: String = "",
    val fraction: Double? = null,
    val exhausted: Boolean = false,
    val unknown: Boolean = false
)

internal fun quotaDisplay(quota: JSONObject?, personal: Boolean): QuotaDisplay {
    fun resetTime(field: String) = quota?.optLong(field)?.takeIf { it > 0 }?.let {
        DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(it * 1000)) + " ပြန်စမည်။"
    }
    if (!personal) {
        val percent = quota?.optInt("percent", -1)?.takeIf { it in 0..100 }
        return QuotaDisplay(
            balance = if (percent != null) "ယနေ့ လက်ကျန် $percent%" else "လက်ကျန် မသိရသေးပါ။",
            reset = resetTime("resetAt").orEmpty(),
            warning = if (quota?.optBoolean("shared") == true) "ဝန်ဆောင်မှု ကန့်သတ်ချက် ပြည့်ပါပြီ။" else "",
            fraction = percent?.div(100.0), exhausted = percent == 0, unknown = percent == null
        )
    }
    fun amount(field: String) = quota?.optDouble(field)?.takeIf { it.isFinite() && it >= 0 }
    fun usd(value: Double) = if (value > 0 && value < 0.01) "< $0.01" else String.format(Locale.US, "$%.2f", value)
    val key = amount("limit_remaining")
    val budget = amount("effective_budget")
    val limit = amount("limit")
    val available = listOfNotNull(key, budget).minOrNull()
        ?: return QuotaDisplay(balance = "လက်ကျန် မသိရသေးပါ။", unknown = true)
    // Only show a reset for the balance that determines available credit.
    val budgetReset = if (available == budget) resetTime("effectiveResetAt") else null
    val interval = when (quota?.optString("limit_reset")) {
        "daily" -> "နေ့စဉ်"
        "weekly" -> "အပတ်စဉ်"
        "monthly" -> "လစဉ်"
        else -> null
    }
    return QuotaDisplay(
        balance = "လက်ကျန် " + usd(available),
        reset = budgetReset ?: if (available == key && interval != null) "$interval ပြန်စမည်။" else "",
        fraction = if (key != null && limit != null && limit > 0)
            (available / limit).coerceAtMost(1.0) else null,
        exhausted = available == 0.0
    )
}

@SuppressLint("ViewConstructor") // Created by ProSetup with its refresh action, never inflated.
internal class QuotaPanel(context: Context, refresh: () -> Unit) : LinearLayout(context) {
    private val alert = if (context.night) 0xFFFF8982.toInt() else 0xFFAE2020.toInt()
    private val balance = context.label("", 16f)
    private val reset = context.label("", 12f, context.colors.muted)
    private val warning = context.label("", 13f, alert)
    private val timestamp = context.label("", 12f)
    private val button = context.iconButton(R.drawable.ic_refresh, "လက်ကျန် ပြန်စစ်ရန်", tap = refresh)
    private val bar = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal)

    init {
        orientation = VERTICAL
        accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        with(context) {
            setPaddingRelative(dp(16), 0, dp(16), dp(12))
            item(row().apply {
                weighted(balance)
                addView(button, dp(48), dp(48))
            }, 0)
            bar.max = 10000
            bar.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            val fill = ScaleDrawable(tile(colors.accent, 3), Gravity.START, 1f, -1f)
            bar.progressDrawable = LayerDrawable(arrayOf(tile(colors.soft, 3), fill)).apply {
                setId(0, android.R.id.background)
                setId(1, android.R.id.progress)
            }
            item(bar, 0, height = dp(4))
            listOf(warning, reset, timestamp).forEach {
                it.setLineSpacing(dp(4).toFloat(), 1f)
                item(it, 4)
            }
        }
    }

    fun show(snapshot: QuotaDisplay?, updated: String, stale: Boolean, busy: Boolean) {
        button.isEnabled = !busy
        button.alpha = if (busy) 0.5f else 1f
        balance.text = snapshot?.balance ?: "လက်ကျန်"
        balance.setTextColor(when {
            snapshot?.exhausted == true -> alert
            snapshot == null || snapshot.unknown -> context.colors.muted
            else -> context.colors.ink
        })
        bar.visibility = if (snapshot?.fraction != null) VISIBLE else GONE
        bar.progress = ((snapshot?.fraction ?: 0.0) * bar.max).toInt()
        fun TextView.line(value: String?) {
            text = value
            visibility = if (value.isNullOrEmpty()) GONE else VISIBLE
        }
        warning.line(snapshot?.warning)
        reset.line(snapshot?.reset)
        timestamp.setTextColor(if (stale) alert else context.colors.muted)
        timestamp.line(snapshot?.let {
            val checked = "နောက်ဆုံးစစ်ချိန် $updated။"
            if (stale) context.getString(R.string.pro_quota_stale, checked) else checked
        })
    }
}

// Keep the badge within the switch label so it wraps and is read as one control.
internal fun Context.proCaption(personal: Boolean): CharSequence {
    if (!personal) return "MBoard Pro"
    val caption = SpannableString("MBoard Pro  BYOK")
    val pad = dp(7)
    val palette = colors
    val badge = object : ReplacementSpan() {
        private fun small(paint: Paint) = Paint(paint).apply {
            textSize *= .75f
            isFakeBoldText = true
        }
        override fun getSize(paint: Paint, text: CharSequence, start: Int, end: Int, fm: Paint.FontMetricsInt?) =
            small(paint).measureText(text, start, end).toInt() + 2 * pad
        override fun draw(canvas: Canvas, text: CharSequence, start: Int, end: Int, x: Float,
            top: Int, y: Int, bottom: Int, paint: Paint) {
            val p = small(paint)
            val center = y + (paint.ascent() + paint.descent()) / 2
            val radius = paint.textSize * .65f
            p.color = palette.soft
            canvas.drawRoundRect(x, center - radius, x + getSize(paint, text, start, end, null),
                center + radius, radius, radius, p)
            p.color = palette.accent
            canvas.drawText(text, start, end, x + pad, center - (p.ascent() + p.descent()) / 2, p)
        }
    }
    caption.setSpan(badge, caption.length - 4, caption.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
    return caption
}
