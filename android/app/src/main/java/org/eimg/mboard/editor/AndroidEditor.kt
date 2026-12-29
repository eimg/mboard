package org.eimg.mboard.editor

import android.os.Build
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.text.InputType.*
import android.view.inputmethod.EditorInfo.*
import android.view.inputmethod.ExtractedTextRequest
import android.view.inputmethod.InputConnection
import org.eimg.mboard.engine.*

internal fun fieldRules(type: Int, options: Int): FieldRules {
    val variation = type and TYPE_MASK_VARIATION
    val kind = when (type and TYPE_MASK_CLASS) {
        TYPE_CLASS_NUMBER -> Field.NUMBER
        TYPE_CLASS_PHONE -> Field.PHONE
        TYPE_CLASS_DATETIME -> Field.DATE
        TYPE_CLASS_TEXT -> when (variation) {
            TYPE_TEXT_VARIATION_PASSWORD, TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
            TYPE_TEXT_VARIATION_WEB_PASSWORD -> Field.PASSWORD
            TYPE_TEXT_VARIATION_URI -> Field.URL
            TYPE_TEXT_VARIATION_EMAIL_ADDRESS, TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS -> Field.EMAIL
            else -> Field.PROSE
        }
        else -> Field.LITERAL
    }
    // Host-managed prose still allows explicit tools. Names and postal
    // addresses also exclude translation and online processing.
    val hostControlled = type and (TYPE_TEXT_FLAG_NO_SUGGESTIONS or TYPE_TEXT_FLAG_AUTO_COMPLETE) != 0
    val nameOrAddress = variation == TYPE_TEXT_VARIATION_PERSON_NAME || variation == TYPE_TEXT_VARIATION_POSTAL_ADDRESS
    val restricted = type and TYPE_MASK_CLASS != TYPE_CLASS_TEXT || kind == Field.PASSWORD ||
        options and IME_FLAG_NO_PERSONALIZED_LEARNING != 0
    val caps = when {
        restricted || kind != Field.PROSE -> CapitalRequest.NONE
        type and TYPE_TEXT_FLAG_CAP_CHARACTERS != 0 -> CapitalRequest.ALL
        type and TYPE_TEXT_FLAG_CAP_WORDS != 0 -> CapitalRequest.WORDS
        type and TYPE_TEXT_FLAG_CAP_SENTENCES != 0 -> CapitalRequest.SENTENCE
        // Plain text fields (including Practice) often supply no capitalization hints.
        hostControlled || nameOrAddress -> CapitalRequest.NONE
        else -> CapitalRequest.SENTENCE
    }
    return FieldRules(kind, restricted, caps, type and TYPE_NUMBER_FLAG_DECIMAL != 0,
        type and TYPE_NUMBER_FLAG_SIGNED != 0, hostControlled, nameOrAddress)
}

/** Commands are delegated to the active editor, including its own word and line boundaries. */
internal enum class EditCommand(val key: Int = 0, val ctrl: Boolean = false, val menu: Int = 0) {
    LEFT(KeyEvent.KEYCODE_DPAD_LEFT), RIGHT(KeyEvent.KEYCODE_DPAD_RIGHT),
    UP(KeyEvent.KEYCODE_DPAD_UP), DOWN(KeyEvent.KEYCODE_DPAD_DOWN),
    PREVIOUS_WORD(KeyEvent.KEYCODE_DPAD_LEFT, true), NEXT_WORD(KeyEvent.KEYCODE_DPAD_RIGHT, true),
    LINE_START(KeyEvent.KEYCODE_MOVE_HOME), LINE_END(KeyEvent.KEYCODE_MOVE_END),
    TEXT_START(KeyEvent.KEYCODE_MOVE_HOME, true), TEXT_END(KeyEvent.KEYCODE_MOVE_END, true),
    SELECT_ALL(menu = android.R.id.selectAll), DESELECT,
    CUT(menu = android.R.id.cut), COPY(menu = android.R.id.copy), PASTE(menu = android.R.id.paste),
    UNDO(menu = android.R.id.undo), REDO(menu = android.R.id.redo)
}

/** Binds a read or transaction to one specific Android input generation. */
internal class AndroidEditor(private val connection: () -> InputConnection?, private val erase: () -> Unit) :
    EditPort, Editor {
    override var epoch = 0L
        private set
    private var readable = false
    private var explicitEditReadable = false
    private var batch: InputConnection? = null
    private var bound: InputConnection? = null
    private val blocked = mutableListOf<java.lang.ref.WeakReference<InputConnection>>()
    private fun quarantine(ic: InputConnection) {
        if (blocked.none { it.get() === ic }) blocked.add(java.lang.ref.WeakReference(ic))
    }
    private fun unresolved(ic: InputConnection) = blocked.any { it.get() === ic }
    private var marked: InputConnection? = null
    private val current get() = connection()?.takeIf { it === bound && (batch == null || it === batch) }
    val usable get() = writable != null
    private val writable get() = current?.takeUnless(::unresolved)

    // A disconnected or custom editor can throw as well as return false.
    // Never replay a write whose outcome is unknown.
    private inline fun <T> host(fallback: T, call: () -> T): T = try {
        call()
    } catch (_: RuntimeException) {
        fallback
    } catch (_: AbstractMethodError) {
        fallback
    }

    fun restart(allowed: Boolean, allowExplicitEdits: Boolean = allowed) {
        epoch++
        readable = allowed
        explicitEditReadable = allowExplicitEdits
        bound = connection()
        blocked.removeAll { it.get() == null }
        marked?.takeIf { it !== bound }?.let { quarantine(it); marked = null }
    }

    override fun beginBatch() {
        batch = writable
        host(false) { batch?.beginBatchEdit() == true }
    }
    override fun endBatch() {
        val ic = batch
        batch = null
        host(false) { ic?.endBatchEdit() == true }
    }

    override fun canReplaceMark(start: Int, mark: String): Boolean {
        val at = read(mark.length) ?: return false
        return start >= 0 && at.collapsed && at.position - mark.length == start && at.left.endsWith(mark)
    }

    override fun stillAtCaret(position: Int): Boolean {
        // A custom host can select a different range in finishComposingText.
        // Keep ordinary typing available to editors that hide all context.
        val at = snapshot(1) ?: return true
        return !at.hasSelection && (position < 0 || position == at.window?.position)
    }

    override fun stillAtSelection(at: Window): Boolean =
        at.matches(read(maxOf(1, at.left.length, at.right.length)))

    override fun mark(value: String): Boolean {
        val ic = writable ?: return false
        // A remote exception can occur after a write. An absent method cannot dispatch it.
        val old = marked
        val generation = epoch
        marked = ic
        return try {
            ic.setComposingText(value, 1)
        } catch (_: AbstractMethodError) {
            if (generation == epoch) marked = old
            false
        } catch (_: RuntimeException) { false }
    }

    override fun finish() {
        val ic = current ?: return
        val generation = epoch
        val finished = host(false) { ic.finishComposingText() }
        // A synchronous restart can mark fresh text on the very same connection.
        if (generation != epoch) return
        if (finished) {
            if (marked === ic) marked = null
            blocked.removeAll { it.get() === ic }
        } else if (marked === ic) {
            // commitText can replace an old span even after setSelection succeeds.
            quarantine(ic)
        }
    }

    fun disconnect() {
        epoch++
        readable = false
        explicitEditReadable = false
        marked?.let(::quarantine)
        bound = null
        marked = null
    }
    override fun commit(value: String) { write(value) }
    override fun delete() { if (usable) host(Unit) { erase() } }
    override fun write(value: String) = host(false) { writable?.commitText(value, 1) == true }
    override fun select(start: Int, end: Int) = host(false) { writable?.setSelection(start, end) == true }

    fun edit(command: EditCommand, extend: Boolean, selectionEnd: Int): Boolean = host(false) {
        val ic = writable ?: return@host false
        if (command == EditCommand.DESELECT) return@host selectionEnd >= 0 && ic.setSelection(selectionEnd, selectionEnd)
        if (command.menu != 0) return@host ic.performContextMenuAction(command.menu)

        val generation = epoch
        val time = SystemClock.uptimeMillis()
        val shift = KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON
        val meta = (if (command.ctrl) KeyEvent.META_CTRL_ON else 0) or (if (extend) shift else 0)
        fun send(key: Int, action: Int, modifiers: Int) = ic.sendKeyEvent(
            KeyEvent(time, SystemClock.uptimeMillis(), action, key, 0, modifiers,
                KeyCharacterMap.VIRTUAL_KEYBOARD, 0, KeyEvent.FLAG_SOFT_KEYBOARD or KeyEvent.FLAG_KEEP_TOUCH_MODE,
                InputDevice.SOURCE_KEYBOARD))
        fun current() = epoch == generation && writable === ic
        // EditText tracks Shift in the editable itself, in addition to the arrow's meta state.
        try {
            if (extend && (!send(KeyEvent.KEYCODE_SHIFT_LEFT, KeyEvent.ACTION_DOWN, shift) || !current()))
                return@host false
            val down = send(command.key, KeyEvent.ACTION_DOWN, meta)
            current() && send(command.key, KeyEvent.ACTION_UP, meta) && down
        } finally {
            if (extend && current()) send(KeyEvent.KEYCODE_SHIFT_LEFT, KeyEvent.ACTION_UP, 0)
        }
    }

    // Even when the host omits absolute offsets or clips its text, a
    // reported selection still rules out a repeat or follow-on keystroke.
    class Snapshot(val hasSelection: Boolean, val window: Window?)
    private fun selectionOnly(a: Int, b: Int) =
        if (a >= 0 && b >= 0 && a != b) Snapshot(hasSelection = true, window = null) else null

    fun snapshot(radius: Int) = if (readable) inspect(radius) else null
    override fun read(radius: Int) = snapshot(radius)?.window

    // Private text permits a verified edit on an explicit tap. Address fields
    // also use this bounded read for completions, never for whole-draft tools.
    override fun readForExplicitEdit(radius: Int) = if (explicitEditReadable) inspect(radius)?.window else null

    private fun inspect(radius: Int): Snapshot? {
        val ic = current ?: return null
        val generation = epoch
        return host<Snapshot?>(null) {
            if (Build.VERSION.SDK_INT >= 31) {
                val data = ic.getSurroundingText(radius, radius, 0)
                // A host can reuse this connection for a private field during the first read.
                if (epoch != generation || current !== ic) return@host null
                if (data != null) {
                    if (data.offset >= 0) {
                        return@host frame(data.text, data.selectionStart, data.selectionEnd, data.offset, radius, false)
                    }
                    // The default InputConnection can return a relative range with offset -1.
                    val selected = selectionOnly(data.selectionStart, data.selectionEnd)
                    if (selected != null) {
                        val fallback = host<Snapshot?>(null) { extract(ic, radius, false) }
                        return@host fallback?.takeIf { it.hasSelection } ?: selected
                    }
                }
            }
            extract(ic, radius, false)
        }.takeIf { epoch == generation && current === ic }
    }

    fun draft() = wholeField()?.takeIf { it.atEnd }

    /** All of the text with the caret anywhere inside it. Only a caret at the end makes it a draft. */
    fun wholeField(): Window? {
        if (!readable) return null
        val ic = current ?: return null
        val generation = epoch
        return host<Window?>(null) {
            extract(ic, VerifiedEdits.MAX, true)?.window?.takeIf {
                it.whole && it.collapsed && it.position <= VerifiedEdits.MAX
            }
        }.takeIf { readable && epoch == generation && current === ic }
    }

    /** Some hosts clip extracted text but report absolute surrounding offsets. Never
     * scroll or move the cursor to collect a draft. Reconstructed drafts are append-only. */
    fun reviewDraft(): Window? {
        if (!readable) return null
        val ic = current ?: return null
        val generation = epoch
        fun valid() = readable && current === ic && generation == epoch
        val extracted = draft()
        if (!valid()) return null
        if (extracted != null) {
            val nearby = read(maxOf(128, extracted.position)) ?: return null
            if (extracted.matches(nearby)) return extracted
            if (!nearby.matches(extracted)) return null
        }
        val anchor = read(256) ?: return null
        if (!valid() || !anchor.atEnd || anchor.position !in 1..VerifiedEdits.MAX ||
            anchor.left.isEmpty()) return null
        return host<Window?>(null) {
            val source = ic.getTextBeforeCursor(anchor.position + 1, 0)?.toString() ?: return@host null
            if (!valid() || source.length != anchor.position || !source.endsWith(anchor.left) ||
                ic.getTextAfterCursor(1, 0)?.isEmpty() != true || !valid() ||
                !anchor.matches(read(256))) return@host null
            Window(generation, anchor.position, source, "").takeIf { extracted == null || extracted.matches(it) }
        }.takeIf { valid() }
    }

    private fun extract(ic: InputConnection, radius: Int, requireWhole: Boolean): Snapshot? {
        val data = ic.getExtractedText(ExtractedTextRequest().apply {
            hintMaxChars = if (requireWhole) radius + 1 else 2 * radius + 1
        }, 0) ?: return null
        val text = data.text
        if (text == null || data.startOffset < 0 || data.partialStartOffset >= 0)
            return selectionOnly(data.selectionStart, data.selectionEnd)
        val complete = data.startOffset == 0 && text.length <= radius
        if (requireWhole && !complete) return null
        return frame(text, data.selectionStart, data.selectionEnd, data.startOffset, radius, complete)
    }

    private fun frame(value: CharSequence, a: Int, b: Int, offset: Int, n: Int, whole: Boolean): Snapshot? {
        val start = minOf(a, b)
        val end = maxOf(a, b)
        if (start < 0 || end > value.length || offset > Int.MAX_VALUE - end || end - start > VerifiedEdits.MAX)
            return selectionOnly(start, end)
        val window = Window(epoch, offset + start, value.substring(maxOf(0, start - n), start),
            value.substring(end, minOf(value.length, end + n)), value.substring(start, end), whole)
        return Snapshot(!window.collapsed, window)
    }
}
