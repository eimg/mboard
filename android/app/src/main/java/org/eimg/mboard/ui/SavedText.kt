package org.eimg.mboard.ui

import android.annotation.SuppressLint
import android.app.AlertDialog
import android.content.Context
import android.graphics.Rect
import android.icu.text.BreakIterator
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.view.View
import android.util.AtomicFile
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Toast
import androidx.core.view.doOnNextLayout
import androidx.core.view.isVisible
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.R
import org.eimg.mboard.engine.VerifiedEdits
import org.eimg.mboard.engine.isWellFormedUtf16
import org.eimg.mboard.readStoredJson
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.UUID

internal fun String.previewPrefix(limit: Int): String {
    if (length <= limit) return this
    val boundaries = BreakIterator.getCharacterInstance(Locale.ROOT)
    boundaries.setText(this)
    val end = boundaries.preceding(limit + 1)
    return if (end > 0) substring(0, end) else "…"
}

internal data class Snippet(val text: String, val title: String = "", val pinned: Boolean = false,
    val id: String = UUID.randomUUID().toString()) {
    val valid get() = text.isNotBlank() && text.length <= 4096 && title.length <= 80 &&
        '\u0000' !in text && '\u0000' !in title && text.isWellFormedUtf16() && title.isWellFormedUtf16()
    val preview get() = text.trim().previewPrefix(96)
    val caption get() = (if (pinned) "★ " else "") + title.trim().ifEmpty { preview }
}

// Both clients run in the app process. Reject stale edits instead of overwriting newer entries.
internal class SavedText(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "saved-text.json"))
    companion object {
        const val LIMIT = 128
        // Even if every UTF-16 unit requires a six-byte JSON escape.
        private const val MAX_BYTES = 4 * 1024 * 1024
        // Only active screens subscribe. Send no saved content and let each reader
        // reload under the same lock as a normal open.
        private val readers = mutableSetOf<SavedText>()
    }

    var onChange: ((String?) -> Unit)? = null
        set(value) {
            field = value
            if (value == null) readers.remove(this) else readers.add(this)
        }

    private fun notifyReaders(addedId: String?) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            Handler(Looper.getMainLooper()).post { notifyReaders(addedId) }
            return
        }
        readers.toList().forEach { if (it !== this) it.onChange?.invoke(addedId) }
    }

    private fun read() = file.openRead().use { stream ->
        val size = stream.channel.size()
        require(size in 1L..MAX_BYTES.toLong())
        val bytes = ByteArray(size.toInt())
        java.io.DataInputStream(stream).readFully(bytes)
        check(stream.read() == -1)
        bytes
    }

    private fun valid(items: List<Snippet>) = items.size <= LIMIT && items.all { it.valid } &&
        items.map { it.id }.distinct().size == items.size

    fun load(): List<Snippet>? = synchronized(SavedText::class.java) {
        runCatching {
            // Let AtomicFile restore a legacy backup before deciding the library is empty.
            val bytes = try { read() } catch (missing: java.io.FileNotFoundException) {
                if (file.baseFile.exists() || File(file.baseFile.path + ".bak").exists()) throw missing
                return emptyList()
            }
            val data = readStoredJson<JSONArray>(bytes.decodeToString(throwOnInvalidSequence = true))
            require(data.length() <= LIMIT)
            List(data.length()) { index ->
                val item = data.getJSONObject(index)
                // JSONObject.getString also coerces null, numbers and objects into text.
                Snippet(item.get("text") as String, item.get("title") as String, item.get("pinned") as Boolean,
                    item.get("id") as String)
            }.also { require(valid(it)) }
        }.getOrNull()
    }

    fun save(before: List<Snippet>, next: List<Snippet>): Boolean {
        if (!write(before, next)) return false
        val previous = before.mapTo(mutableSetOf()) { it.id }
        notifyReaders(next.firstOrNull { it.id !in previous }?.id)
        return true
    }

    private fun write(before: List<Snippet>, next: List<Snippet>): Boolean = synchronized(SavedText::class.java) {
        if (!valid(next) || before != load()) return false
        runCatching {
            val data = JSONArray()
            next.sortedByDescending { it.pinned }.forEach {
                data.put(JSONObject().put("id", it.id).put("text", it.text)
                    .put("title", it.title).put("pinned", it.pinned))
            }
            val bytes = data.toString().encodeToByteArray(throwOnInvalidSequence = true)
            require(bytes.size <= MAX_BYTES)
            val out = file.startWrite()
            try {
                out.write(bytes)
                file.finishWrite(out)
            } catch (e: Exception) {
                file.failWrite(out)
                throw e
            }
            // finishWrite can log a failed rename without throwing. Only dismiss
            // the editor or remove a recent copy after the new contents are visible.
            check(read().contentEquals(bytes))
        }.isSuccess
    }
}

@SuppressLint("ViewConstructor")
internal class SavedTextTray(context: Context, private val edits: VerifiedEdits, private val current: () -> Boolean,
    private val edited: () -> Unit, close: () -> Unit) : Tray(context, "Clipboard", close) {
    val store = SavedText(context)
    var historyChanged: (() -> Unit)? = null

    override fun dispose() {
        store.onChange = null
        historyChanged = null
        super.dispose()
    }

    private val undo = context.iconButton(R.drawable.ic_undo, "Undo saved text") {
        if (current() && edits.canUndo) {
            if (edits.undo() == VerifiedEdits.Result.VERIFIED && current()) edited()
            refreshTitle()
        }
    }.apply {
        visibility = View.GONE
    }

    // Keep the contextual menu inside the IME window, including floating mode.
    val cards = FrameLayout(context)
    init {
        header.addView(undo, 0, LinearLayout.LayoutParams(context.dp(48), context.dp(40)))
        removeView(scroll)
        cards.addView(scroll, FrameLayout.LayoutParams(-1, -1))
        addView(cards, 1, LinearLayout.LayoutParams(-1, 0, 1f))
    }

    fun insert(text: String): Boolean {
        val sent = current() && edits.insertExplicitText(text, current)
        if (sent && current()) edited()
        refreshTitle()
        return sent
    }

    fun selectionChanged(start: Int, end: Int) {
        if (edits.canUndo && (start != end || end != edits.undoPosition)) {
            edits.forget()
            refreshTitle()
        }
    }

    fun refreshTitle(review: Boolean = false) {
        val showUndo = !review && edits.canUndo
        heading.visibility = if (showUndo) View.INVISIBLE else View.VISIBLE
        undo.visibility = if (showUndo) View.VISIBLE else View.GONE
    }
}

private fun Context.snippetRow(text: String, title: String = "", pinned: Boolean = false,
    compact: Boolean = false, insert: () -> Unit, preview: () -> Unit) = column().apply {
    val heading = title.trim()
    val body = text.trim().previewPrefix(160)
    minimumHeight = dp(48)
    gravity = android.view.Gravity.CENTER_VERTICAL
    setPadding(dp(12), dp(4), dp(12), dp(4))
    background = ripple(colors.draftSurface(), 12)
    fun line(value: String, lines: Int, secondary: Boolean = false) {
        item(label(value, if (secondary) 14f else 16f, if (secondary) colors.muted else colors.ink).apply {
            if (!secondary && heading.isNotEmpty()) typeface = android.graphics.Typeface.DEFAULT_BOLD
            if (pinned && !secondary) {
                val pin = getDrawable(R.drawable.ic_pin)?.mutate()?.apply { setTint(colors.accent) }
                setCompoundDrawablesRelativeWithIntrinsicBounds(pin, null, null, null)
                compoundDrawablePadding = dp(5)
            }
            maxLines = lines
            ellipsize = TextUtils.TruncateAt.END
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, top = if (secondary) 4 else 0)
    }
    if (heading.isEmpty()) line(body, if (compact) 1 else 2)
    else {
        line(heading, 1)
        line(body, 1, secondary = true)
    }
    contentDescription = (if (pinned) "Pinned, " else "") +
        if (heading.isEmpty()) body else "$heading, $body"
    setOnClickListener { insert() }
    setOnLongClickListener { preview(); true }
}

// Wait for the final scroll range and include the offset of any tablet grid.
private fun ScrollView.reveal(row: View) {
    val rect = Rect()
    row.getDrawingRect(rect)
    offsetDescendantRectToMyCoords(row, rect)
    scrollTo(0, rect.top)
}

internal fun Context.savedTextPanel(tray: SavedTextTray, history: RecentClips, live: () -> Boolean,
    reveal: String? = null, edit: (List<Snippet>, Snippet, Boolean) -> Unit) {
    val store = tray.store
    fun error(message: String) = Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
    var expanded = false
    val headerActions = mutableListOf<View>()
    // A clipboard event or Back can replace the controls while a click is queued.
    var generation = 0
    fun onPage(tap: () -> Unit): () -> Unit {
        val expected = generation
        return { if (expected == generation && live()) tap() }
    }
    fun button(title: String, primary: Boolean = false, tap: () -> Unit) =
        tray.button(title, primary, onPage(tap))
    fun page(review: Boolean, scrollY: Int = 0, overlay: Boolean = false) {
        generation++
        tray.historyChanged = null
        store.onChange = null
        tray.refreshTitle(review)
        headerActions.forEach { tray.header.removeView(it) }
        headerActions.clear()
        if (tray.cards.childCount > 1) tray.cards.removeViewAt(1)
        tray.scroll.importantForAccessibility = if (overlay) View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        tray.buttons.removeAllViews()
        tray.buttons.visibility = if (review) View.VISIBLE else View.GONE
        if (overlay) return
        tray.body.removeAllViews()
        tray.scroll.isFillViewport = false
        tray.body.gravity = android.view.Gravity.TOP
        tray.scroll.scrollTo(0, 0)
        if (scrollY > 0) {
            // Back from a short preview needs the rebuilt list's full scroll range.
            val restore = onPage { tray.scroll.scrollTo(0, scrollY) }
            tray.scroll.doOnNextLayout { restore() }
        }
    }
    fun headerAction(icon: Int, title: String, tap: () -> Unit) {
        headerActions += iconButton(icon, title, tap = onPage(tap)).also {
            tray.header.addView(it, tray.header.childCount - 1, LinearLayout.LayoutParams(dp(48), -1))
        }
    }
    fun show(position: Int = 0, revealId: String? = null) {
        if (!live()) return
        page(false, if (revealId == null) position else 0)
        store.onChange = { show(tray.scroll.scrollY, it) }
        val items = store.load() ?: return tray.message("Couldn’t open Saved Text.")
        fun save(next: List<Snippet>, added: Snippet? = null, reveal: String? = added?.id) {
            if (!live()) return
            if (next.size > SavedText.LIMIT) return error("Remove an item first (128 limit).")
            if (!store.save(items, next)) return error("Couldn’t save. Reopen Saved Text and try again.")
            tray.historyChanged = null
            if (added != null) history.remove(added.text)
            show(revealId = reveal)
        }
        fun insertSaved(item: Snippet) {
            if (store.load()?.contains(item) != true || !tray.insert(item.text))
                error("Couldn’t insert. Reopen Saved Text.")
        }
        fun insertCopy(clip: RecentClips.Clip) {
            if (clip in history.snapshot() && !tray.insert(clip.text))
                error("Couldn’t confirm insertion. Check your text.")
        }
        fun preview(item: Snippet, recent: RecentClips.Clip? = null) {
            if (!live() || (recent != null && recent !in history.snapshot())) return
            val previous = tray.scroll.scrollY
            page(true, overlay = true)
            headerAction(R.drawable.ic_back, "Back") { show(previous) }
            val options = column().apply { background = tile(colors.card, 14) }
            fun option(title: String, icon: Int, description: String = title, tap: () -> Unit) {
                options.item(action(title, tap = onPage(tap)).apply {
                    contentDescription = description
                    background = ripple(colors.card, 12)
                    minimumHeight = dp(48)
                    if (icon == R.drawable.ic_trash) {
                        setTextColor(if (android.graphics.Color.luminance(colors.card) < .4) 0xFFFF8982.toInt() else 0xFFAE2020.toInt())
                    }
                    val glyph = getDrawable(icon)?.mutate()?.apply {
                        setTint(currentTextColor)
                        setBounds(0, 0, dp(18), dp(18))
                    }
                    setCompoundDrawablesRelative(glyph, null, null, null)
                    compoundDrawablePadding = dp(8)
                    gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START
                }, 0)
            }
            option("Insert", R.drawable.ic_clipboard) {
                if (recent == null) insertSaved(item) else insertCopy(recent)
                show(previous)
            }
            if (recent != null) {
                tray.historyChanged = { if (recent !in history.snapshot()) show() }
                if (item.valid && items.size < SavedText.LIMIT) {
                    option("Edit and save", R.drawable.ic_edit) {
                        if (recent in history.snapshot()) edit(items, item, true) else show()
                    }
                }
                option("Save", R.drawable.ic_saved_text) {
                    if (recent in history.snapshot()) save(items + item, item) else show()
                }
                option("Delete", R.drawable.ic_trash) {
                    if (recent in history.snapshot()) history.remove(recent.text) else show()
                }
            } else {
                option(if (item.pinned) "Unpin" else "Pin", R.drawable.ic_pin) {
                    save(items.map { if (it == item) item.copy(pinned = !item.pinned) else it }, reveal = item.id)
                }
                option("Edit", R.drawable.ic_edit) { edit(items, item, false) }
                option("Delete", R.drawable.ic_trash, "Delete saved text") {
                    page(true)
                    tray.message("Delete saved text?")
                    button("Cancel") { show(previous) }
                    button("Delete", true) { save(items - item) }
                }
            }
            val menu = row().apply {
                setBackgroundColor(androidx.core.graphics.ColorUtils.setAlphaComponent(colors.base, 224))
                val dismiss = onPage { show(previous) }
                setOnClickListener { dismiss() }
                weighted(ScrollView(this@savedTextPanel).apply {
                    addView(label(item.text).apply {
                        background = tile(colors.card, 14)
                        setPadding(dp(12), dp(10), dp(12), dp(10))
                        setLineSpacing(dp(6).toFloat(), 1f)
                    })
                }, width = 1.35f)
                weighted(ScrollView(this@savedTextPanel).apply { addView(options) }, gap = 8)
            }
            tray.cards.addView(menu, FrameLayout.LayoutParams(-1, -1))
        }
        tray.historyChanged = { show(tray.scroll.scrollY) }
        headerAction(R.drawable.ic_clipboard, "Paste to save") {
            if (items.size >= SavedText.LIMIT) error("Remove an item first (128 limit).")
            else {
                val text = explicitPaste(4096)
                if (text.isNullOrBlank()) error("Copy one text item up to 4096 characters.")
                else {
                    val previous = tray.scroll.scrollY
                    page(true)
                    tray.message(text)
                    button("Cancel") { show(previous) }
                    button("Edit") { edit(items, Snippet(text), true) }
                    button("Save", true) {
                        val added = Snippet(text)
                        save(items + added, added)
                    }
                }
            }
        }
        if (items.size < SavedText.LIMIT) {
            headerAction(R.drawable.ic_add, "Add text") { edit(items, Snippet(""), true) }
        }
        val recent = history.snapshot()
        fun card(view: View) = tray.gridItem(view, 8, minCellHeight = if (tabletWindow) 72 else 48,
            pairedWidth = 320, firstSpacing = 0)
        fun section(name: String, afterCards: Boolean = false, toggle: Button? = null) {
            tray.body.item(row().apply {
                gravity = android.view.Gravity.BOTTOM
                weighted(groupHeading(name, 13f, colors.muted).apply {
                    includeFontPadding = false
                    setPaddingRelative(dp(12), 0, dp(12), dp(6))
                })
                toggle?.let { addView(it) }
            }, when {
                afterCards -> 11
                toggle != null -> 0
                else -> 6
            })
        }
        if (recent.isNotEmpty()) {
            val collapsible = items.isNotEmpty() && recent.size > 2
            val toggle = if (!collapsible) null else {
                val title = if (expanded) "Show less" else "Show all (${recent.size})"
                action(title, tap = onPage {
                    expanded = !expanded
                    show()
                }).apply {
                    textSize = 13f
                    minimumHeight = dp(44)
                    gravity = android.view.Gravity.BOTTOM or android.view.Gravity.CENTER_HORIZONTAL
                    includeFontPadding = false
                    setPadding(dp(12), 0, dp(12), dp(6))
                    background = ripple(0, 12)
                }
            }
            section("Recently copied", toggle = toggle)
            val copies = if (collapsible && !expanded) recent.take(2) else recent
            for (clip in copies) {
                card(snippetRow(clip.text, compact = items.isNotEmpty() && !expanded, insert = onPage { insertCopy(clip) },
                    preview = onPage { preview(Snippet(clip.text), clip) }))
            }
        } else expanded = false
        if (items.isNotEmpty()) section("Saved Text", afterCards = recent.isNotEmpty())
        for (item in items) {
            val row = snippetRow(item.text, item.title, item.pinned,
                insert = onPage { insertSaved(item) }, preview = onPage { preview(item) })
            card(row)
            if (item.id == revealId) {
                val reveal = onPage { tray.scroll.reveal(row) }
                tray.scroll.doOnNextLayout { reveal() }
            }
        }
        if (items.isEmpty() && recent.isEmpty()) {
            val pasteHint = "စာကူးသိမ်းရန် ကလစ်ဘုတ်ပုံကို နှိပ်ပါ။"
            val manageHint = "စာအသစ်ရေးရန် + ကို နှိပ်ပါ။"
            tray.scroll.isFillViewport = true
            tray.body.gravity = android.view.Gravity.CENTER
            tray.body.item(label("$pasteHint\n$manageHint", 16f, colors.muted).apply {
                gravity = android.view.Gravity.CENTER
                maxWidth = dp(480)
                setLineSpacing(dp(4).toFloat(), 1f)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }, 0, width = -2)
        }
    }
    show(revealId = reveal)
}

class SavedTextActivity : MBoardActivity() {
    private val store by lazy { SavedText(this) }
    private lateinit var bar: SearchBar
    private lateinit var actions: LinearLayout
    private lateinit var noMatches: View
    private val handles = mutableListOf<View>()
    private lateinit var entries: LinearLayout
    private lateinit var scroll: ScrollView
    private var items = emptyList<Snippet>()
    private class Draft(val original: Snippet?, val before: List<Snippet>, val title: FieldDraft,
                        val text: FieldDraft, val pinned: Boolean)
    private class Retained(val query: String, val draft: Draft?)
    private var editor: AlertDialog? = null
    private var snapshot: (() -> Draft)? = null

    @Deprecated("Keep unsaved text in memory only")
    override fun onRetainCustomNonConfigurationInstance(): Any =
        Retained(bar.search.text.toString(), if (editor?.isShowing == true) snapshot?.invoke() else null)

    override fun onDestroy() {
        editor?.dismiss()
        super.onDestroy()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        @Suppress("DEPRECATION")
        val retained = lastCustomNonConfigurationInstance as? Retained
        bar = SearchBar(this, "Search saved text")
        bar.search.setText(retained?.query)
        val body = page("Saved Text") {
            item(bar)
            actions = column().apply {
                note("သိမ်းထားသောစာများ · On this device only. Avoid passwords or codes.")
                item(action("Add text", true) { edit(null) })
            }
            item(actions, 0)
            noMatches = label("No matching saved text", 16f, colors.muted).apply {
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }
            item(noMatches, 16)
            entries = column().apply { isMotionEventSplittingEnabled = false }
            item(entries)
        }
        scroll = body.parent as ScrollView
        bar.search.doAfterTextChanged { filter() }
        retained?.draft?.let { edit(it.original, it) }
    }

    override fun onStart() {
        super.onStart()
        store.onChange = ::refresh
    }

    override fun onStop() {
        store.onChange = null
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        refresh()
        val id = intent.getStringExtra("edit") ?: return
        intent.removeExtra("edit")
        items.find { it.id == id }?.let { edit(it) }
    }

    // Keep one row per stored item. Typing only changes visibility, so a
    // filtered index can never be mistaken for a position in the library.
    private fun filter() {
        val query = bar.search.text.toString().trim()
        actions.isVisible = query.isEmpty()
        handles.forEach { it.isVisible = query.isEmpty() }
        var anyMatch = false
        items.forEachIndexed { index, item ->
            val match = query.isEmpty() || item.title.contains(query, ignoreCase = true)
                || item.text.contains(query, ignoreCase = true)
            entries.getChildAt(index).isVisible = match
            if (match) anyMatch = true
        }
        noMatches.isVisible = query.isNotEmpty() && !anyMatch
    }

    private fun refresh(revealId: String? = null) {
        entries.removeAllViews()
        handles.clear()
        val latest = store.load()
        items = latest.orEmpty()
        bar.isVisible = items.isNotEmpty()
        if (items.isEmpty()) {
            bar.search.text.clear()
            entries.note(if (latest == null) "Couldn’t open Saved Text."
                else "Tap the keyboard bookmark for recent copies. Hold a copy and tap Save to keep it here.")
        }
        val before = items
        val pinnedCount = before.count { it.pinned }
        before.forEachIndexed { index, item ->
            val group = if (item.pinned) 0 until pinnedCount else pinnedCount until before.size
            val movable = group.first != group.last
            val button = settingRow(item.caption, if (item.title.isBlank()) null else item.preview,
                kind = RowKind.PAGE) { edit(item) }.apply {
                maxLines = 3
                ellipsize = TextUtils.TruncateAt.END
                background = ripple(colors.card, 14)
            }
            val entry = if (!movable) button else row().apply {
                background = tile(colors.card, 14)
                button.setCompoundDrawables(null, null, null, null)
                weighted(button)
                val handle = reorderHandle(scroll, entries, index, group, item.caption) { target ->
                    if (before !== items || bar.search.text.isNotBlank()) return@reorderHandle
                    val next = before.toMutableList().apply { add(target, removeAt(index)) }
                    if (!store.save(before, next)) {
                        Toast.makeText(context, "Couldn’t reorder Saved Text. Try again.", Toast.LENGTH_SHORT).show()
                    }
                    refresh()
                }
                handles.add(handle)
                addView(handle, dp(48), dp(48))
            }
            entries.item(entry)
            if (item.id == revealId) scroll.doOnNextLayout {
                if (entry.parent === entries && entry.isVisible) scroll.reveal(entry)
            }
        }
        filter()
    }

    private fun edit(original: Snippet?, draft: Draft? = null) {
        if (editor?.isShowing == true) return
        // Compare against the library the user began editing. The keyboard
        // may have changed or removed that entry during rotation.
        val before = draft?.before ?: items
        if (original != null && original !in before) return
        val fields = column().apply { setPadding(dp(16), 0, dp(16), dp(12)) }
        fun field(prompt: String, limit: Int) = reviewField(prompt, limit).apply {
            imeOptions = imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
            requireWholeEdits(limit)
        }
        val title = field("Title (optional)", 80).apply {
            isSingleLine = true
            minLines = 1
            setText(original?.title)
        }
        val text = field("Type or paste text", 4096).apply {
            setText(original?.text)
        }
        fields.item(title)
        fields.item(text)
        var pinned = draft?.pinned ?: (original?.pinned == true)
        fields.item(settingSwitch("Pin to top", pinned) { pinned = it })
        val dialog = AlertDialog.Builder(this).setTitle(if (original == null) "Add text" else "Edit text")
            .setView(ScrollView(this).apply { addView(fields) })
            .setNegativeButton("Cancel", null).setPositiveButton("Save", null).create()
        fun save(next: List<Snippet>, revealId: String? = null) {
            if (!dialog.isShowing || isFinishing || isDestroyed) return
            if (store.save(before, next)) {
                dialog.dismiss()
                refresh(revealId)
            } else text.error = "Couldn’t save. Reopen Saved Text and try again."
        }
        if (original != null) {
            fields.item(action("Delete") {
                AlertDialog.Builder(this).setTitle("Delete saved text?").setNegativeButton("Cancel", null)
                    .setPositiveButton("Delete") { _, _ -> save(before - original) }.show()
            })
        }
        editor = dialog
        snapshot = { Draft(original, before, FieldDraft(title), FieldDraft(text), pinned) }
        dialog.setOnDismissListener {
            if (editor === dialog) {
                editor = null
                snapshot = null
            }
        }
        dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        dialog.show()
        draft?.title?.restore(title)
        draft?.text?.restore(text)
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
            val updated = (original ?: Snippet("")).copy(text = text.text.toString(),
                title = title.text.toString(), pinned = pinned)
            when {
                original == null && before.size >= SavedText.LIMIT -> text.error = "Remove an item first (128 limit)."
                !updated.valid -> text.error = "Enter text"
                original == null -> save(before + updated, updated.id)
                else -> save(before.map { if (it == original) updated else it }, updated.id)
            }
        }
    }
}
