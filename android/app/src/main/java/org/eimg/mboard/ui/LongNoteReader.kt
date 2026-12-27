package org.eimg.mboard.ui

import android.app.AlertDialog
import android.app.Dialog
import android.content.Intent
import android.text.SpannableString
import android.text.style.BackgroundColorSpan
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.*
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.R
import org.eimg.mboard.speech.Note
import java.util.Locale

internal fun durationLabel(seconds: Int): String = if (seconds >= 3600)
    String.format(Locale.US, "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
else String.format(Locale.US, "%02d:%02d", seconds / 60, seconds % 60)

/** One displayed text drives search, speech, sharing and copy. Only the original can be edited. */
internal class LongNoteReader(
    private val host: VoiceNotes, private var note: Note, private val playback: NotePlayback,
    private val translator: Translator, private val edit: (NoteEdit) -> Unit, private val changed: () -> Unit
) {
    private val dialog = Dialog(host)
    // Keep source indices when filtering. A 240,000-unit note can have over 100,000 paragraphs.
    private class Paragraph(val index: Int, val range: IntRange, val value: String)
    private var paragraphs = emptyList<Paragraph>()
    private val scroll = ListView(host).apply {
        divider = android.graphics.drawable.ColorDrawable(android.graphics.Color.TRANSPARENT)
        dividerHeight = host.dp(8)
        setPadding(0, host.dp(8), 0, 0)
    }
    private val languages = host.column()
    private val audio = host.column()
    private val actions = host.row()
    private val search = host.reviewField("Search note", 200).apply {
        minLines = 1
        maxLines = 1
        visibility = View.GONE
        doAfterTextChanged { render() }
    }
    private var active = -1
    private fun highlight(index: Int) {
        if (active == index) return
        for (i in 0 until scroll.childCount) {
            val row = scroll.getChildAt(i)
            when (row.tag) {
                active -> row.background = null
                index -> row.background = host.tile(host.colors.soft, 8)
            }
        }
        active = index
    }

    private var displayed = note.body
    private var review: NoteReview? = null
    fun dismiss() = dialog.dismiss()

    fun expireAudio() {
        if (note.audio?.expired() != true) return
        note = note.copy(audio = null)
        if (review == null && dialog.isShowing) {
            playback.stop(audio)
            refreshOriginal()
        }
    }

    fun show(): Unit = with(host) {
        val content = column().apply {
            setPadding(dp(12), dp(8), dp(12), dp(12))
            setBackgroundColor(colors.card)
            item(row().apply {
                addView(iconButton(R.drawable.ic_close, "Close") { dialog.dismiss() }, dp(48), dp(48))
                weighted(label(durationLabel(note.seconds), 15f, colors.muted))
                addView(iconButton(R.drawable.ic_search, "Search") {
                    if (search.visibility == View.VISIBLE) {
                        search.setText("")
                        search.visibility = View.GONE
                    } else {
                        search.visibility = View.VISIBLE
                        search.requestFocus()
                    }
                }, dp(48), dp(48))
                addView(iconButton(R.drawable.ic_share, "Share text") {
                    startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, displayed)
                    }, "Share note"))
                }, dp(48), dp(48))
            }, 0)
            item(search, 0)
            addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))
            val empty = label("No matches", 15f, colors.muted)
            addView(empty, LinearLayout.LayoutParams(-1, 0, 1f).apply { topMargin = dp(8) })
            scroll.emptyView = empty
            item(languages, 0)
            item(audio, 0)
            item(actions, 4)
        }
        dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        dialog.setContentView(content)
        dialog.setOnDismissListener {
            playback.stop()
            review?.stop()
            changed()
        }
        display(note.body, true)
        dialog.show()
        dialog.window?.setLayout(-1, -1)
    }

    private fun display(text: String, speak: Boolean, language: String? = null): Unit = with(host) {
        if (text != displayed) playback.stop()
        displayed = text
        paragraphs = Regex("[^\r\n]+").findAll(text).filterNot { it.value.isBlank() }
            .mapIndexed { index, line -> Paragraph(index, line.range, line.value) }.toList()
        actions.removeAllViews()
        with(actions) {
            if (review == null) {
                addView(iconButton(R.drawable.ic_translate, "Translate", colors.muted) { translate() }, dp(48), dp(48))
                addView(iconButton(R.drawable.ic_edit, "Edit note") {
                    playback.stop()
                    edit(NoteEdit(note))
                }, dp(48), dp(48))
            } else {
                addView(iconButton(R.drawable.ic_original, "Return to original transcript") { original() }.apply {
                    setPadding(dp(4), dp(9), dp(4), dp(9))
                }, dp(48), dp(48))
            }
            weighted(Space(host))
            if (review == null) addView(playback.listen(audio, note, ::highlight), dp(48), dp(48))
            else if (speak) addView(playback.speaker(audio, displayed, "Read translation aloud", language), dp(48), dp(48))
            addView(noteCopyButton("Copy note", displayed), dp(48), dp(48))
        }
        render()
    }

    private fun original() {
        playback.stop()
        review?.stop()
        review = null
        languages.removeAllViews()
        display(note.body, true)
    }

    private fun translate() {
        playback.stop()
        review = NoteReview(host, note.id, languages, translator, inlineSource = note.body, playback = playback,
            onDisplay = { result, direction ->
                display(result?.text ?: note.body, result != null, direction.systemVoice)
            })
        display(note.body, false)
        review?.start()
    }

    private fun render(): Unit = with(host) {
        val query = search.text.toString().trim()
        val matches = if (query.isEmpty()) paragraphs else paragraphs.filter { it.value.contains(query, ignoreCase = true) }
        val times = note.audio?.paragraphs?.takeIf { review == null && it.size == paragraphs.size }
        scroll.adapter = object : BaseAdapter() {
            override fun getCount() = matches.size
            override fun getItem(position: Int) = matches[position]
            override fun getItemId(position: Int) = getItem(position).index.toLong()

            override fun getView(position: Int, recycled: View?, parent: ViewGroup): View {
                val line = getItem(position)
                val row = recycled as? TextView ?: privateLabel("", 18f).apply {
                    setLineSpacing(dp(6).toFloat(), 1f)
                    setPadding(dp(6), dp(4), dp(6), dp(4))
                }
                row.text = highlighted(line.value, query)
                row.tag = if (times == null) null else line.index
                row.background = if (row.tag == active) tile(colors.soft, 8) else null
                row.setOnClickListener(if (times == null) null else View.OnClickListener {
                    playback.replay(audio, note, times[line.index], ::highlight)
                })
                row.isClickable = times != null
                row.setOnLongClickListener {
                    val options = if (review == null) arrayOf("Copy paragraph", "Edit paragraph")
                        else arrayOf("Copy paragraph")
                    AlertDialog.Builder(host).setItems(options) { _, which ->
                        if (which == 0) copyPrivate(line.value) else {
                            playback.stop()
                            edit(NoteEdit(note, line.range, times?.get(line.index) ?: 0))
                        }
                    }.show()
                    true
                }
                return row
            }
        }
    }

    private fun highlighted(value: String, query: String): CharSequence {
        if (query.isEmpty()) return value
        val text = SpannableString(value)
        var at = value.indexOf(query, ignoreCase = true)
        while (at >= 0) {
            text.setSpan(BackgroundColorSpan(host.colors.soft), at, at + query.length, 0)
            at = value.indexOf(query, at + query.length, ignoreCase = true)
        }
        return text
    }

    private fun refreshOriginal() {
        val index = scroll.firstVisiblePosition
        val offset = scroll.getChildAt(0)?.top?.minus(scroll.paddingTop) ?: 0
        display(note.body, true)
        if (scroll.count > 0) scroll.setSelectionFromTop(index.coerceIn(0, scroll.count - 1), offset)
    }

    fun saved(body: String) {
        if (note.body == body) return
        note = note.copy(body = body, translations = emptyMap(), language = null)
        refreshOriginal()
    }
}
