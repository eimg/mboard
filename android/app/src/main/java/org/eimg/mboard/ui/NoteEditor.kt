package org.eimg.mboard.ui

import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.activity.ComponentDialog
import androidx.activity.addCallback
import org.eimg.mboard.R
import org.eimg.mboard.speech.Note
import org.eimg.mboard.speech.Notebook

/** The range always belongs to this snapshot. Notebook checks the source before saving. */
internal class NoteEdit(val note: Note?, val range: IntRange? = null, val startMs: Int = 0) {
    val original = if (range == null) note?.body.orEmpty() else requireNotNull(note).body.substring(range)
    val limit = if (range == null) Notebook.LIMIT else Notebook.LIMIT - requireNotNull(note).body.length + original.length
    fun body(draft: String) = if (range == null) draft else requireNotNull(note).body.replaceRange(range, draft)
}

/** A secure window over the originating card or reader. The activity owns draft and save lifetimes. */
internal class NoteEditor(
    private val host: VoiceNotes, val edit: NoteEdit, private val playback: NotePlayback,
    draft: String, back: () -> Unit, save: (String) -> Unit
) {
    private val dialog = ComponentDialog(host)
    private val player = host.column()
    private val editorTitle = when {
        edit.note == null -> "Unsaved note"
        edit.range != null -> "Edit paragraph"
        else -> "Edit note"
    }
    val field = host.reviewField(editorTitle, edit.limit).apply {
        minLines = 1
        maxLines = Int.MAX_VALUE
        isVerticalScrollBarEnabled = true
        setLineSpacing(context.dp(5).toFloat(), 1f)
        filters = emptyArray()
        setText(draft)
        requireWholeEdits(edit.limit)
        setSelection(if (edit.note?.isLong == true) 0 else draft.length)
    }
    private val saveButton = host.action("Save", true) {
        val body = edit.body(field.text.toString())
        if (body.isBlank()) field.error = "စာအရင်ရေးပါ။" else save(body)
    }.apply {
        minimumHeight = context.dp(48)
        setPadding(context.dp(20), context.dp(8), context.dp(20), context.dp(8))
    }

    init {
        with(host) {
            val content = pageColumn().apply {
                setPadding(dp(12), dp(8), dp(12), dp(12))
                item(row().apply {
                    addView(iconButton(R.drawable.ic_back, "Back") { back() }, dp(48), dp(48))
                    weighted(label(editorTitle, 18f, colors.ink, true).apply {
                        maxLines = 1
                        ellipsize = TextUtils.TruncateAt.END
                    }, gap = 4)
                    addView(noteCopyButton("Copy draft") { field.text.toString() }, dp(48), dp(48))
                    addView(saveButton, LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(12) })
                }, 0)
                // Give spare height to the text. Only scroll the outer page in very short windows.
                addView(field, LinearLayout.LayoutParams(-1, dp(112), 1f).apply { topMargin = dp(14) })
                edit.note?.takeIf { it.audio?.expired() == false }?.let { note ->
                    playback.editor(player, note, edit.startMs)
                    item(player, 14)
                }
            }
            dialog.setContentView(ScrollView(host).apply {
                setBackgroundColor(colors.base)
                isFillViewport = true
                addView(content, FrameLayout.LayoutParams(-1, -2, Gravity.CENTER_HORIZONTAL))
            })
        }
        dialog.setTitle(editorTitle)
        dialog.setCanceledOnTouchOutside(false)
        dialog.onBackPressedDispatcher.addCallback { back() }
        dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
    }

    fun show() {
        dialog.show()
        dialog.window?.setLayout(-1, -1)
    }

    fun saving(busy: Boolean) {
        field.isEnabled = !busy
        saveButton.isEnabled = !busy
        saveButton.text = if (busy) "Saving…" else "Save"
    }

    fun expireAudio() {
        if (edit.note?.audio?.expired() == true) {
            playback.stop(player)
            player.visibility = View.GONE
        }
    }

    fun dismiss() {
        playback.stop(player)
        dialog.dismiss()
    }
}
