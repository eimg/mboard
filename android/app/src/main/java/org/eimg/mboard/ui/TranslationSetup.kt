package org.eimg.mboard.ui

import android.app.AlertDialog
import android.content.Context
import android.view.View
import android.widget.*
import org.eimg.mboard.R
import org.eimg.mboard.translation.*

/** Shared by Translation settings and an MSpeech note that needs the base model. */
internal class ModelCard(private val ctx: Context) {
    private val summary = ctx.label("Checking model…", 18f, ctx.colors.ink, true)
    private val status = ctx.label("", 15f, ctx.colors.muted)
    private val actions = ctx.column()
    private val meter = ProgressBar(ctx, null, android.R.attr.progressBarStyleHorizontal).apply {
        visibility = View.GONE
        progressTintList = android.content.res.ColorStateList.valueOf(ctx.colors.accent)
        progressBackgroundTintList = android.content.res.ColorStateList.valueOf(ctx.colors.soft)
    }
    val view = ctx.column().apply {
        background = ctx.tile(ctx.colors.card)
        setPadding(ctx.dp(16), ctx.dp(14), ctx.dp(16), ctx.dp(16))
        item(summary, 0)
        item(meter, 10)
        item(status)
        item(actions)
    }
    private var previous: ModelStatus? = null

    fun show(state: ModelStatus) {
        val busy = state.busy
        val paused = state.saved > 0 && !state.ready
        val bytes = if (busy != null) state.bytes else state.saved
        val progress = busy == "Downloading" || busy == "Verifying" || (paused && busy == null)
        val percent = if (busy != null) state.percent else (bytes * 100 / ModelPack.RELEASE.sumOf { it.packed?.bytes ?: it.bytes }).toInt()
        summary.text = when {
            busy == "Removing" || busy == "Discarding" -> "$busy…"
            busy == "Downloading" && percent == 100 -> "Installing model…"
            busy != null -> "$busy  ·  $percent%"
            state.ready -> "Installed on this device"
            paused -> "Download paused  ·  $percent%"
            else -> "Set up offline translation"
        }
        meter.visibility = if (progress) View.VISIBLE else View.GONE
        meter.progress = percent
        status.text = buildList {
            if (progress) {
                val totalMB = if (busy == "Verifying") 424 else 266
                add("${bytes / 1_000_000} of $totalMB MB")
            }
            if (state.message != null && state.message != "Download paused.") add(state.message)
            if (busy == null && !progress && !state.ready && !state.failed) add("Download from GitHub. The installed model uses 424 MB. Pro Mode translates online without it.")
        }.joinToString("\n")
        status.visibility = if (status.text.isEmpty()) View.GONE else View.VISIBLE
        val old = previous
        previous = state
        if (old != null && old.busy == busy && old.ready == state.ready && old.saved == state.saved &&
            old.failed == state.failed) return
        with(actions) {
            removeAllViews()
            when {
                busy == "Downloading" -> item(ctx.action("Pause") { Offline.cancel() }, 0)
                busy == "Removing" || busy == "Discarding" -> Unit
                busy != null -> item(ctx.action("Cancel") { Offline.cancel() }, 0)
                state.ready -> item(ctx.action("Verify model") { Offline.verify(ctx) }, 0)
                else -> {
                    val label = when {
                        paused -> "Resume Download"
                        state.failed -> "Try Again"
                        else -> "Download Model (266 MB)"
                    }
                    item(ctx.action(label, true) { Offline.download(ctx) }, 0)
                }
            }
            if (busy == null && state.saved > 0)
                item(ctx.action("Cancel Download") { Offline.discard(ctx) })
        }
    }
}

// Official short badges from https://cloud.google.com/translate/attribution.
// An IME palette can have the opposite brightness from the device.
internal fun Context.translationBadge() = getDrawable(
    if (android.graphics.Color.luminance(colors.base) < .4f) R.drawable.google_translate_white
    else R.drawable.google_translate
)!!.mutate().apply { setBounds(0, 0, dp(122), dp(16)) }

internal const val COPY_CONFIRMATION_MS = 1500L

internal fun packPrompt(direction: Direction) =
    "Download the ${direction.name} language pack from Google (about 30 MB)? Wi-Fi is recommended. " +
    "Translation uses English as an intermediate language and runs on this device."

internal fun Context.chooseLanguage(direction: Direction, saved: Set<String>,
    switchDirection: (() -> Unit)? = null, translateAgain: (() -> Unit)? = null,
    selected: (Direction) -> Unit) {
    val codes = Languages.choices
    val labels = codes.map { code ->
        val title = Languages.title(code)
        if (direction.copy(language = code).savedCode in saved) "$title · Saved" else title
    }
    val title = if (direction.incoming) "Translate from" else "Translate to"
    val dialog = AlertDialog.Builder(this).setTitle(title)
        .setSingleChoiceItems(labels.toTypedArray(), codes.indexOf(direction.language)) { dialog, index ->
            dialog.dismiss()
            selected(direction.copy(language = codes[index]))
        }.apply {
            if (translateAgain != null) setPositiveButton("Translate again") { _, _ -> translateAgain() }
        }.setNegativeButton("Cancel", null).create()
    if (switchDirection != null) dialog.setCustomTitle(row().apply {
        setPaddingRelative(dp(24), dp(12), dp(12), 0)
        weighted(label(title, 20f, colors.ink, true))
        addView(iconButton(R.drawable.ic_swap_direction, "Switch direction") {
            dialog.dismiss()
            switchDirection()
        }, dp(48), dp(48))
    })
    dialog.show()
}
