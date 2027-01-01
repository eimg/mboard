package org.eimg.mboard.ui

import android.app.AlertDialog
import android.app.Dialog
import android.content.Intent
import android.text.SpannableString
import android.text.style.BackgroundColorSpan
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.*
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.R
import org.eimg.mboard.speech.Note
import org.eimg.mboard.speech.foldNoteDigits
import org.eimg.mboard.translation.Passage
import java.util.BitSet
import java.util.Locale

internal fun durationLabel(seconds: Int): String = if (seconds >= 3600)
    String.format(Locale.US, "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
else String.format(Locale.US, "%02d:%02d", seconds / 60, seconds % 60)

private const val ROW_TARGET = 1024

/** One displayed text drives search, speech, sharing and copy. Only the original can be edited. */
internal class LongNoteReader(
    private val host: VoiceNotes, private var note: Note, private val playback: NotePlayback,
    private val translator: Translator, private val edit: (NoteEdit) -> Unit, private val changed: () -> Unit
) {
    private val dialog = Dialog(host)
    // Keep source indices when filtering. A 240,000-unit note can have over 100,000 paragraphs.
    private class Paragraph(val index: Int, val range: IntRange, val value: String) {
        // Even one paragraph can fill a note. Bound shaping and highlight work per row,
        // preferring word breaks and always keeping a written unit together.
        val cuts = if (value.length <= ROW_TARGET) emptyList() else buildList {
            var start = 0
            var word = 0
            for (end in Passage.boundaries(value, value.length)) {
                if (end == 0 || end == value.length) continue
                if (value[end - 1].isWhitespace() || value[end - 1] == '။') word = end
                if (end - start >= ROW_TARGET) {
                    start = if (word - start >= ROW_TARGET * 3 / 4) word else end
                    add(start)
                }
            }
        }
    }

    // The action target is the entire paragraph, including for a continuation row.
    private class Row(val line: Paragraph, val start: Int, val end: Int)
    private var paragraphs = emptyList<Paragraph>()
    private val scroll = ListView(host).apply {
        divider = null
    }
    private val languages = host.column()
    private val audio = host.column()
    private val actions = host.row()
    private val search = host.reviewField("Search note", 200).apply {
        imeOptions = imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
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

    fun show(initialQuery: String = ""): Unit = with(host) {
        if (initialQuery.isNotBlank()) {
            search.setText(initialQuery.trim())
            search.visibility = View.VISIBLE
        }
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
        // Scan once. Restarting a regex search per line stalls long notes on Android.
        paragraphs = buildList {
            var start = 0
            for (end in 0..text.length) {
                if (end < text.length && text[end] != '\r' && text[end] != '\n') continue
                if (end > start) {
                    val line = text.substring(start, end)
                    if (line.isNotBlank()) add(Paragraph(size, start until end, line))
                }
                start = end + 1
            }
        }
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
        val query = search.text.toString().trim().foldNoteDigits()
        val containsDigits = query.any { it in '0'..'9' }
        // Search before splitting so matches can span two rows. Store absolute UTF-16 offsets.
        val hits = BitSet()
        val matches = buildList {
            for (line in paragraphs) {
                if (query.isNotEmpty()) {
                    val value = if (containsDigits) line.value.foldNoteDigits() else line.value
                    var at = value.indexOf(query, ignoreCase = true)
                    if (at < 0) continue
                    while (at >= 0) {
                        hits.set(line.range.first + at)
                        at = value.indexOf(query, at + query.length, ignoreCase = true)
                    }
                }
                var start = 0
                for (end in line.cuts) {
                    add(Row(line, start, end))
                    start = end
                }
                add(Row(line, start, line.value.length))
            }
        }
        val times = note.audio?.paragraphs?.takeIf { review == null && it.size == paragraphs.size }
        scroll.adapter = object : BaseAdapter() {
            override fun getCount() = matches.size
            override fun getItem(position: Int) = matches[position]
            override fun getItemId(position: Int) = position.toLong()

            override fun getView(position: Int, recycled: View?, parent: ViewGroup): View {
                val part = getItem(position)
                val line = part.line
                val row = recycled as? TextView ?: privateLabel("", 18f).apply {
                    setLineSpacing(dp(6).toFloat(), 1f)
                }
                row.setPadding(dp(6), dp(if (part.start == 0) 12 else 2), dp(6), dp(4))
                row.text = part.highlighted(hits, query.length)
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

    private fun Row.highlighted(hits: BitSet, length: Int): CharSequence {
        val value = line.value.substring(start, end)
        if (length == 0) return value
        val offset = line.range.first + start
        val text = SpannableString(value)
        var at = hits.nextSetBit(maxOf(0, offset - length + 1))
        while (at in 0 until offset + value.length) {
            val from = at - offset
            text.setSpan(BackgroundColorSpan(host.colors.soft), maxOf(0, from), minOf(from + length, value.length), 0)
            at = hits.nextSetBit(at + 1)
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
