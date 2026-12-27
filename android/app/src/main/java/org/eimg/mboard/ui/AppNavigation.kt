package org.eimg.mboard.ui

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.widget.*
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.WindowInsets as ComposeInsets
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import org.eimg.mboard.R

internal const val SPEECH_TAB = "speechTab"

internal fun Activity.openSpeechTab() {
    startActivity(Intent(this, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        .addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION or Intent.FLAG_ACTIVITY_SINGLE_TOP))
}

/** Each destination owns its window. Only MSpeech needs a secure window and draft lifecycle. */
internal fun MBoardActivity.tabPage(speech: Boolean, switch: () -> Unit, floating: View? = null,
    detail: View? = null, content: LinearLayout.() -> Unit) {
    val outer = column().apply { setBackgroundColor(colors.base) }
    val scroll = ScrollView(this).apply {
        isFillViewport = true
        addView(pageColumn().apply {
            isFocusableInTouchMode = true
            setPadding(dp(16), dp(16), dp(16), dp(28))
            content()
        }, FrameLayout.LayoutParams(-1, -2, Gravity.CENTER_HORIZONTAL))
    }
    val viewport = if (floating == null) scroll else FrameLayout(this).apply {
        if (detail == null) addView(scroll, -1, -1)
        else {
            // Each pane scrolls on its own. Hiding detail restores the original centered page.
            val panes = object : LinearLayout(context) {
                override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                    val width = minOf(MeasureSpec.getSize(widthMeasureSpec), context.dp(1120))
                    super.onMeasure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), heightMeasureSpec)
                }
            }
            panes.weighted(scroll, 2f, height = -1)
            panes.weighted(detail, 3f, height = -1)
            addView(panes, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER_HORIZONTAL))
        }
        addView(floating, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
    }
    outer.addView(viewport, LinearLayout.LayoutParams(-1, 0, 1f))
    val tabColor = colors.card
    val nav = material {
        NavigationBar(containerColor = Color(tabColor), windowInsets = ComposeInsets(0, 0, 0, 0)) {
            listOf("MBoard" to R.drawable.ic_keyboard, "MSpeech" to R.drawable.ic_wave)
                .forEachIndexed { index, (title, icon) ->
                    val selected = speech == (index == 1)
                    var entered by remember { mutableStateOf(false) }
                    LaunchedEffect(Unit) { entered = true }
                    val size by animateFloatAsState(if (selected && !entered) .82f else 1f)
                    NavigationBarItem(
                        selected = selected,
                        colors = NavigationBarItemDefaults.colors(selectedTextColor = MaterialTheme.colorScheme.primary),
                        onClick = { if (selected) scroll.smoothScrollTo(0, 0) else switch() },
                        icon = { Icon(painterResource(icon), null, Modifier.scale(size)) },
                        label = { Text(title) }
                    )
                }
        }
    }
    // Older windows paint the system bar separately. Edge-to-edge windows draw the
    // tab background through the bottom inset, keeping the actions above the handle.
    @Suppress("DEPRECATION")
    if (Build.VERSION.SDK_INT in 27..34) window.navigationBarColor = tabColor
    nav.id = android.R.id.tabs
    nav.setBackgroundColor(tabColor)
    outer.item(nav, 0)
    if (Build.VERSION.SDK_INT >= 35) {
        outer.setOnApplyWindowInsetsListener { v, insets ->
            nav.visibility = if (insets.isVisible(WindowInsets.Type.ime())) View.GONE else View.VISIBLE
            v.padSystemBars(insets, nav)
            insets
        }
    } else if (Build.VERSION.SDK_INT >= 30) {
        // With adjustResize the decor can consume the IME insets before they
        // reach this column. Update after layout so the viewport is remeasured.
        outer.viewTreeObserver.addOnGlobalLayoutListener {
            val insets = outer.rootWindowInsets ?: return@addOnGlobalLayoutListener
            val visibility = if (insets.isVisible(WindowInsets.Type.ime())) View.GONE else View.VISIBLE
            if (nav.visibility != visibility) nav.visibility = visibility
        }
    }
    setContentView(outer)
}

internal fun Context.brandHeading(speech: Boolean) = row().apply {
    addView(brandBadge(speech), dp(48), dp(48))
    val size = when {
        !speech -> 26f
        resources.configuration.screenWidthDp < 384 -> 19f
        else -> 23f
    }
    weighted(label(if (speech) "MSpeech Lite" else "MBoard", size, colors.ink, true), gap = 12)
}
