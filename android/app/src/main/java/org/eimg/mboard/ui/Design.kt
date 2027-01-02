package org.eimg.mboard.ui

import android.app.Activity
import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.view.Gravity
import android.view.View
import android.os.Build
import android.view.WindowInsetsController
import android.widget.*
import androidx.core.graphics.ColorUtils
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsCompat.Type
import org.eimg.mboard.R

internal val Context.tabletWindow: Boolean
    get() = with(resources.configuration) { org.eimg.mboard.engine.Dimensions.tablet(screenWidthDp, screenHeightDp) }

internal fun Context.dp(n: Int) = (resources.displayMetrics.density * n + 0.5f).toInt()
internal fun Context.tile(color: Int, radius: Int = 20) = GradientDrawable().apply {
    setColor(color)
    cornerRadius = dp(radius).toFloat()
}

internal fun Context.ripple(fill: Int, radius: Int = 20): RippleDrawable {
    // Without a mask Android clips the ripple to the content's alpha, hiding it on clear controls.
    val tint = ColorStateList.valueOf((colors.ink and 0x00ffffff) or 0x22000000)
    return if (fill == 0) RippleDrawable(tint, null, tile(android.graphics.Color.WHITE, radius))
    else RippleDrawable(tint, tile(fill, radius), null)
}

internal data class Palette(
    val base: Int, val card: Int, val ink: Int, val muted: Int, val accent: Int,
    val onAccent: Int, val soft: Int, val line: Int
) {
    val onlineDotColor get() = androidx.core.graphics.ColorUtils.setAlphaComponent(accent, 204) // 80%

    // Keep prompts distinct from entered text while retaining readable contrast.
    fun placeholder(background: Int = card): Int {
        val surface = ColorUtils.setAlphaComponent(background, 255)
        val alpha = ColorUtils.calculateMinimumAlpha(ink, surface, 4.5f)
        return if (alpha < 0) ink else ColorUtils.setAlphaComponent(ink, alpha)
    }

    fun speechDraftOpacity(online: Boolean) = when {
        !online -> .65f
        android.graphics.Color.luminance(card) < .4f -> .52f
        else -> .60f
    }
}

internal val light = Palette(0xfff3f5fc.toInt(), -1, 0xff181c24.toInt(), 0xff454b59.toInt(),
    0xff075ac6.toInt(), -1, 0xffdbe7ff.toInt(), 0xffc3c9d6.toInt())
internal val dark = Palette(0xff11141b.toInt(), 0xff20242d.toInt(), 0xffe2e6f0.toInt(), 0xffc3c8d6.toInt(),
    0xffaac7ff.toInt(), 0xff002f68.toInt(), 0xff2d435f.toInt(), 0xff424753.toInt())
internal val Context.night get() = resources.configuration.uiMode and
    Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
internal val Context.colors get() = when (this) {
    is MBoardActivity -> palette
    is org.eimg.mboard.Keyboard -> panelPalette
    else -> resolvePalette()
}

internal fun Activity.edgeInsets(target: View, bottomBar: View? = null) {
    ViewCompat.setOnApplyWindowInsetsListener(target) { view, insets ->
        // The IME includes the navigation strip. Reserve their union exactly once.
        val safe = insets.getInsets(Type.systemBars() or Type.ime() or Type.displayCutout())
        val showTabs = bottomBar != null && !insets.isVisible(Type.ime())
        bottomBar?.visibility = if (showTabs) View.VISIBLE else View.GONE
        bottomBar?.setPadding(0, 0, 0, if (showTabs) safe.bottom else 0)
        view.setPadding(safe.left, safe.top, safe.right, if (showTabs) 0 else safe.bottom)
        if (Build.VERSION.SDK_INT >= 35) view.matchNavigationButtons(insets)
        insets
    }
}

// Some Android taskbars tint the three buttons using device brightness even
// when the app overrides it. Only protect that strip, never the gesture handle.
@android.annotation.TargetApi(30)
private fun View.matchNavigationButtons(insets: WindowInsetsCompat) {
    val device = context.applicationContext
    val buttons = androidx.core.graphics.Insets.min(insets.getInsets(Type.tappableElement()),
        insets.getInsets(Type.navigationBars()))
    val start = if (layoutDirection == View.LAYOUT_DIRECTION_RTL) buttons.right else buttons.left
    val width = maxOf(buttons.left, buttons.right)
    val gravity = when {
        context.night == device.night -> 0
        buttons.bottom > 0 -> Gravity.BOTTOM or Gravity.FILL_HORIZONTAL
        start > 0 -> Gravity.START or Gravity.FILL_VERTICAL
        width > 0 -> Gravity.END or Gravity.FILL_VERTICAL
        else -> 0
    }
    if (gravity == 0 && foreground == null) return
    if (gravity == foregroundGravity && foreground?.intrinsicWidth == width &&
        foreground?.intrinsicHeight == buttons.bottom) return
    val night = if (gravity == 0) context.night else device.night
    val flag = WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
    windowInsetsController?.setSystemBarsAppearance(if (night) 0 else flag, flag)
    if (gravity == 0) {
        foreground = null
    } else {
        foregroundGravity = gravity
        foreground = context.tile(device.resolvePalette().base, 0).apply {
            setSize(width, buttons.bottom)
        }
    }
}

internal fun Context.column() = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }

/** The scroll viewport excludes side navigation and cutouts, unlike the display width. */
internal fun Context.pageColumn(): LinearLayout = object : LinearLayout(this) {
    init { orientation = VERTICAL }
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val width = minOf(MeasureSpec.getSize(widthMeasureSpec), context.dp(640))
        super.onMeasure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), heightMeasureSpec)
    }
}

internal fun Context.row() = LinearLayout(this).apply {
    orientation = LinearLayout.HORIZONTAL
    gravity = Gravity.CENTER_VERTICAL
}

internal fun Context.label(value: CharSequence, size: Float = 16f, color: Int = colors.ink,
    bold: Boolean = false) = TextView(this).apply {
    text = value
    textSize = size
    setTextColor(color)
    if (bold) typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    setLineSpacing(dp(3).toFloat(), 1f)
}

internal fun Context.action(value: String, primary: Boolean = false, tap: () -> Unit) =
    Button(this).apply {
        isAllCaps = false
        text = value
        textSize = 15f
        minimumHeight = dp(50)
        minWidth = 0
        setPadding(dp(12), dp(10), dp(12), dp(10))
        setTextColor(if (primary) colors.onAccent else colors.accent)
        background = ripple(if (primary) colors.accent else colors.soft, 28)
        letterSpacing = 0f
        stateListAnimator = null
        setOnClickListener { tap() }
    }

internal fun LinearLayout.item(view: View, top: Int = 8, width: Int = -1, height: Int = -2) {
    addView(view, LinearLayout.LayoutParams(width, height).apply { topMargin = context.dp(top) })
}

internal fun LinearLayout.title(value: String, size: Float = 20f) {
    item(context.label(value, size, context.colors.ink, true).apply { isAccessibilityHeadingCompat() }, 18)
}

private fun View.isAccessibilityHeadingCompat() {
    if (android.os.Build.VERSION.SDK_INT >= 28) isAccessibilityHeading = true
}

internal fun LinearLayout.note(value: String) {
    item(context.label(value, 15f, context.colors.muted))
}

internal fun LinearLayout.weighted(view: View, width: Float = 1f, gap: Int = 0, height: Int = -2) {
    addView(view, LinearLayout.LayoutParams(0, height, width).apply { marginStart = context.dp(gap) })
}

/** A centered, scrollable, keyboard-resizing native screen. */
internal fun Activity.page(heading: String, back: () -> Unit = { finish() },
    titleAppearance: Int = android.R.style.TextAppearance_Material_Headline,
    content: LinearLayout.() -> Unit): LinearLayout {
    val outer = column()
    outer.setBackgroundColor(colors.base)
    edgeInsets(outer)
    val top = Toolbar(this).apply {
        title = heading
        setTitleTextColor(colors.ink)
        setTitleTextAppearance(context, titleAppearance)
        minimumHeight = dp(64)
        navigationIcon = context.getDrawable(org.eimg.mboard.R.drawable.ic_back)?.mutate()?.apply {
            setTint(colors.ink)
        }
        navigationContentDescription = "Back"
        setNavigationOnClickListener { back() }
    }
    outer.item(top, 0)
    val body = pageColumn().apply {
        setPadding(dp(20), dp(4), dp(20), dp(36))
        isFocusableInTouchMode = true
    }
    val scroll = ScrollView(this).apply {
        addView(body, FrameLayout.LayoutParams(-1, -2, Gravity.CENTER_HORIZONTAL))
    }
    outer.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))
    setContentView(outer)
    body.content()
    return body
}

/** The original square artwork belongs to the launcher. App badges use the Material container pair. */
internal fun Context.brandBadge(speech: Boolean = false, radius: Int = 16) = ImageView(this).apply {
    setImageResource(if (speech) R.drawable.speech_mark else R.drawable.mboard_mask)
    setColorFilter(colors.ink)
    background = tile(colors.soft, radius)
    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
}

internal fun Context.iconButton(icon: Int, name: String, color: Int = colors.accent, tap: () -> Unit) =
    ImageButton(this).apply {
        setImageResource(icon)
        setColorFilter(color)
        contentDescription = name
        background = ripple(0, 24)
        setPadding(dp(9), dp(9), dp(9), dp(9))
        scaleType = ImageView.ScaleType.CENTER_INSIDE
        isSoundEffectsEnabled = false
        setOnClickListener { tap() }
    }

internal fun Context.choiceExit(shortcut: Boolean, tap: () -> Unit) =
    if (shortcut) iconButton(R.drawable.ic_close, "Close panel", tap = tap)
    else iconButton(R.drawable.ic_back, "Back to Language Tools", tap = tap)
