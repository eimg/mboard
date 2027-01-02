package org.eimg.mboard

import android.content.Intent
import android.inputmethodservice.InputMethodService
import android.media.AudioManager
import android.os.SystemClock
import android.text.InputType
import android.view.Choreographer
import android.view.KeyEvent
import android.view.View
import android.view.WindowInsets
import android.widget.EditText
import android.widget.Toast
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.EditorInfo.*
import org.eimg.mboard.pro.ProPhrase
import org.eimg.mboard.pro.ProService
import org.eimg.mboard.editor.AndroidEditor
import org.eimg.mboard.editor.DraftReplacement
import org.eimg.mboard.editor.EditCommand
import org.eimg.mboard.editor.Writing
import org.eimg.mboard.editor.WordStore
import org.eimg.mboard.editor.fieldRules
import org.eimg.mboard.engine.*
import org.eimg.mboard.engine.VerifiedEdits.Result.STALE
import org.eimg.mboard.ui.*
import org.eimg.mboard.handwriting.BurmeseInk
import org.eimg.mboard.handwriting.InkModel
import org.eimg.mboard.speech.BurmeseVoice
import org.eimg.mboard.speech.ReadingLimit
import org.eimg.mboard.speech.savedAudio
import org.eimg.mboard.translation.Passage
import org.eimg.mboard.speech.canRecord
import org.eimg.mboard.speech.Listening
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.VoiceUpdate
import java.text.DecimalFormatSymbols
import java.util.Locale
import kotlin.math.abs

internal class Keyboard : InputMethodService(), TouchTarget {
    private val prefs by lazy { Prefs(this) }
    private val tapSounds by lazy { TapSounds(this) }
    // The connection, generation and selection change together. A failed local
    // connection must never fall back to the application that opened the IME.
    private class DraftSession(val view: InlineDraft, val rules: FieldRules, val label: String,
        var start: Int, var end: Int, val workspace: WorkspacePanel?, val owner: InputConnection,
        val resume: (String?) -> Unit) {
        var connection: InputConnection? = null
    }
    private var draft: DraftSession? = null
    private fun inputConnection() = if (draft == null) currentInputConnection else draft?.connection
    private fun keyEvent(code: Int) {
        val local = draft ?: return sendDownUpKeyEvents(code)
        val field = local.view.target
        field.onKeyDown(code, KeyEvent(KeyEvent.ACTION_DOWN, code))
        field.onKeyUp(code, KeyEvent(KeyEvent.ACTION_UP, code))
    }

    private fun localSelection() {
        val field = draft?.view?.target ?: return
        selectionStart = field.selectionStart
        selectionEnd = field.selectionEnd
    }

    private fun bindDraft(field: EditText) {
        val local = draft ?: return
        if (local.connection != null && local.view.target === field) {
            if (!local.view.typing) toggleKeys()
            if (selectionStart != field.selectionStart || selectionEnd != field.selectionEnd) {
                session.release()
                clearInteractions()
                localSelection()
                session.begin(minOf(selectionStart, selectionEnd), false)
                render()
            }
            return
        }
        session.release()
        clearInteractions()
        local.connection?.closeConnection()
        local.view.target = field
        local.view.showKeys(true)
        local.connection = field.onCreateInputConnection(EditorInfo())
        val title = field === local.view.title
        returnLabel = if (title) "Next" else "↵"
        rules = FieldRules(hostControlled = true, nameOrAddress = title || !local.rules.canUseTools)
        localSelection()
        restartTyping()
        surface?.draft(local.view)
        field.requestFocus()
    }

    private fun restartTyping() {
        editor.restart(rules.prose, allowExplicitEdits = rules.canDictate)
        // Row actions must capture the new host connection's epoch before layout.
        if (draft == null) surface?.let(::configureEmojiRow)
        session.begin(minOf(selectionStart, selectionEnd), false)
        layer = Layer.LETTERS
        shift = Shift.OFF
        writing = Writing(this, prefs, editor, edits, session, rules, ::toolbar, quickPaste::dismiss)
        autoShift()
        render(true)
    }

    private fun toggleKeys() {
        val local = draft ?: return
        if (tray != null) return
        if (ink != null || emoji != null || listening != null || pendingPhrase != null) dismiss()
        if (!session.finish()) return
        surface?.cancelTouch()
        local.view.showKeys(!local.view.typing)
        surface?.draft(local.view)
    }

    private fun startDraft(item: Snippet, before: List<Snippet>? = null, adding: Boolean = false,
                           workspace: WorkspacePanel? = null, resume: (String?) -> Unit = {}) {
        val board = surface ?: return
        if (!active || draft != null || !rules.canInsertText || !session.finish()) return
        val owner = currentInputConnection ?: return
        if (workspace != null) tray = null // Keep the review, its source permissions and Undo stack.
        clearInteractions()
        quickPaste.watch(false)
        board.setEmojiRow(null)
        // Bind the original copy before editing. A later copy can have identical text.
        val sourceClip = if (adding) recentClips.snapshot().firstOrNull { it.text == item.text } else null
        lateinit var view: InlineDraft
        fun current() = draft?.view === view && active
        fun submit() {
            if (!current() || !session.finish()) return
            val value = view.result
            workspace?.editError(value.text)?.let {
                view.warn(it)
                return
            }
            if (before != null) {
                val next = if (adding) before + value else before.map { if (it.id == value.id) value else it }
                val store = SavedText(this)
                val error = when {
                    !value.valid -> "Enter text to save"
                    !store.save(before, next) -> if (store.load()?.let { it != before } == true)
                        "Library changed\nCopy before closing" else "Save failed\nRetry or copy text"
                    else -> null
                }
                if (error != null) {
                    view.warn(error)
                    return
                }
                if (sourceClip != null) recentClips.remove(sourceClip)
            }
            leaveDraft(value)
        }
        val caption = if (workspace != null) "Edit preview" else if (adding) "Add text" else "Edit text"
        view = InlineDraft(this, item, caption, workspace?.previewLimit,
            { if (current()) bindDraft(it) },
            { if (current()) leaveDraft(null) }, ::submit)
        draft = DraftSession(view, rules, returnLabel, selectionStart, selectionEnd, workspace, owner, resume)
        bindDraft(view.body)
    }

    private fun leaveDraft(result: Snippet?, discard: Boolean = false) {
        val local = draft ?: return
        clearInteractions()
        session.release()
        local.connection?.closeConnection()
        editor.disconnect()
        draft = null
        surface?.draft(null)
        rules = local.rules
        returnLabel = local.label
        selectionStart = local.start
        selectionEnd = local.end
        if (discard || currentInputConnection !== local.owner) {
            local.workspace?.dispose()
            writing = null
            return
        }
        quickPaste.watch(rules.canInsertText && prefs.quickPaste)
        restartTyping()
        if (local.workspace == null) savedText(result?.id)
        else {
            tray = local.workspace
            surface?.panel(local.workspace)
            local.resume(result?.text)
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val local = draft
        if (keyCode == KeyEvent.KEYCODE_BACK && local != null) {
            if (event.repeatCount == 0) {
                when {
                    tray != null || ink != null || emoji != null -> dismiss()
                    local.view.typing -> toggleKeys()
                    else -> leaveDraft(null)
                }
            }
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    private val editor = AndroidEditor(::inputConnection) { keyEvent(KeyEvent.KEYCODE_DEL) }
    private val session = Session(editor)
    private val edits = VerifiedEdits(editor)
    private val spaces = SpacePair()
    private var ink: InkPanel? = null
    internal var handwritingModel: InkModel = BurmeseInk
    private var emoji: EmojiPanel? = null
    private var tray: Tray? = null
    private var resizing: Resize? = null
    private var editingPad: EditingPad? = null
    private var selectionStart = -1
    private var selectionEnd = -1
    private val hasSelection get() = selectionStart >= 0 && selectionEnd >= 0 && selectionStart != selectionEnd
    internal var createRecording: (android.content.Context, (VoiceUpdate) -> Unit) -> Recording =
        { context, report -> Listening(context, Phrase.KEYBOARD_SECONDS, report) }
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private val quickPaste = QuickPaste(this, main, ::toolbar)
    private val recentClips by lazy {
        RecentClips(this, main, prefs) {
            (tray as? SavedTextTray)?.historyChanged?.invoke()
            if (active && quickPaste.offer != null && tray == null) toolbar()
        }
    }
    private class PendingPhrase(val text: String, val offline: Boolean = false) {
        companion object { const val LIFETIME = 120_000L }
        val expires = SystemClock.elapsedRealtime() + LIFETIME
    }
    private var pendingPhrase: PendingPhrase? = null
    private class HiddenPhrase(val phrase: PendingPhrase, connection: android.view.inputmethod.InputConnection) {
        val owner = java.lang.ref.WeakReference(connection)
    }
    private var hiddenPhrase: HiddenPhrase? = null
    private val forgetHidden = Runnable { hiddenPhrase = null }

    private fun clearHidden() {
        main.removeCallbacks(forgetHidden)
        hiddenPhrase = null
    }
    private var voiceNotice: View? = null
    private val expirePhrase = Runnable { if (pendingPhrase != null) dismiss() }
    private var listening: VoiceControls? = null
    private var anchored: Window? = null
    /** An online phrase never outlives the caret it was started at. */
    private var onlinePhrase = false
    internal var pro = ProService(client = { org.eimg.mboard.pro.ProClient(this) })
    private var expandedToolbar = false
    private var speechToolsExpanded = false
    internal var createTranslator: () -> Translator = ::reviewTranslator
    private var replacement: DraftReplacement? = null
    private var writing: Writing? = null
    private var surface: Keys? = null
    private var rules = FieldRules(Field.LITERAL, true)
    override var languages = TypingLanguage.primary
        private set
    private val languageSwitch get() = languages.size > 1
    private val regional get() = session.regional
    override val currentLanguage get() = TypingLanguage(my, regional)
    private var my = true
    private var shift = Shift.OFF
    private var layer = Layer.LETTERS
    private var lastShift = -1000L
    private var action = IME_ACTION_NONE
    private var customAction: Int? = null
    private var returnLabel = "↵"
    private var active = false
    private var previousTap: Tap? = null
    private var manualLower = false
    private var lowerIAt: Int? = null
    // One acknowledgement of a letter already checked by autoShift. Never
    // use this position to authorize an edit or to supply suggestion text.
    private var confirmedLetterEnd = -1
    private class Tap(val time: Long, val key: Key, val window: Window)

    internal var panelPalette: Palette = light
        private set

    override fun onCreate() {
        super.onCreate()
        recentClips.start()
    }

    override fun onEvaluateFullscreenMode() = false
    override fun onCreateInputView(): View = Keys(this, prefs, this).also {
        if (draft != null) {
            leaveDraft(null, discard = true)
            if (active) restartTyping()
        }
        closePanel()
        surface?.retire()
        surface = it
        if (active) configureEmojiRow(it)
        it.toolbarWidthChanged = {
            resizing?.refresh() ?: it.render(currentLayout())
            toolbar()
        }
        it.setFloating(prefs.floating) { if (surface === it) setFloating(false) }
        // Android 15 draws the IME behind system navigation. Inset the outer board
        // once for all panels. The IME caption bar can be taller than the gesture bar.
        if (android.os.Build.VERSION.SDK_INT >= 35) {
            it.setOnApplyWindowInsetsListener { board, insets ->
                val bars = insets.getInsets(WindowInsets.Type.systemBars() or
                    WindowInsets.Type.displayCutout())
                if (board.paddingLeft != bars.left || board.paddingRight != bars.right ||
                    board.paddingBottom != bars.bottom) {
                    board.setPadding(bars.left, 0, bars.right, bars.bottom)
                    // Insets can change after the IME window was measured during first show.
                    board.post { if (board.isAttachedToWindow) board.requestLayout() }
                }
                insets
            }
        }
        // A new presentation builds the keys in onStartInputView, after the field,
        // language and shift state are known. Only a live replacement needs them now.
        if (active) render(true)
    }

    override fun onComputeInsets(outInsets: Insets) {
        super.onComputeInsets(outInsets)
        surface?.floating?.takeIf { it.isShown }?.computeInsets(outInsets)
    }

    private fun setFloating(enabled: Boolean) {
        val board = surface ?: return
        if (!active || listening != null) return
        if (board.showingPanel) closePanel()
        prefs.floating = enabled
        board.setFloating(enabled) { if (surface === board) setFloating(false) }
        render(true)
        board.floating?.handles(true)
    }

    override fun onStartInput(info: EditorInfo, restarting: Boolean) {
        super.onStartInput(info, restarting)
        leaveDraft(null, discard = true)
        writing?.finishAddress()
        quickPaste.watch(false)
        clearHidden()
        active = false
        clearInteractions()
        writing = null
        surface?.setEmojiRow(null)
        surface?.toolbar(emptyList())
        // A host can restart input on the same connection while releasing a mark.
        if (!session.release()) return
        rules = fieldRules(info.inputType, info.imeOptions)
        // Chrome sets these display flags on ordinary pages with no focused editor.
        // Keep privacy flags and real TYPE_NULL input connections restricted.
        val displayFlags = IME_FLAG_NO_FULLSCREEN or IME_FLAG_NO_EXTRACT_UI
        val noEditor = info.inputType == InputType.TYPE_NULL && (info.imeOptions and displayFlags.inv()) == 0 &&
            currentInputConnection === currentInputBinding?.connection
        recentClips.restrict(!noEditor && !rules.canInsertText)
        editor.restart(rules.prose, allowExplicitEdits = rules.canDictate)
        if (restarting || !editor.usable) {
            val epoch = editor.epoch
            editor.finish()
            if (editor.epoch != epoch) return
        }
        selectionStart = info.initialSelStart
        selectionEnd = info.initialSelEnd
        session.begin(minOf(selectionStart, selectionEnd), rules.sensitive && !rules.canSuggest)
        my = when (rules.field) {
            Field.PASSWORD, Field.EMAIL, Field.URL -> false
            else -> prefs.myanmar
        }
        session.regional = null
        layer = Layer.LETTERS
        shift = Shift.OFF
        val enter = info.imeOptions and IME_FLAG_NO_ENTER_ACTION != 0
        action = if (enter) IME_ACTION_NONE else info.imeOptions and IME_MASK_ACTION
        customAction = info.actionId.takeIf { !enter && !info.actionLabel.isNullOrBlank() && it != 0 }
        returnLabel = if (customAction != null) info.actionLabel.toString().take(12) else when (action) {
            IME_ACTION_GO -> "Go"
            IME_ACTION_NEXT -> "Next"
            IME_ACTION_PREVIOUS -> "Prev"
            IME_ACTION_DONE -> "Done"
            IME_ACTION_SEARCH -> "Search"
            IME_ACTION_SEND -> "Send"
            else -> "↵"
        }
    }

    override fun onStartInputView(info: EditorInfo, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        leaveDraft(null, discard = true)
        // Returning from Preferences may reopen the same input view without a new field.
        languages = if (rules.numeric) TypingLanguage.primary else prefs.enabledLayouts(restricted = !rules.prose)
        val selected = if (rules.prose) prefs.savedLayout(languages)
            else currentLanguage.takeIf { it in languages } ?: languages.first()
        if (selected != currentLanguage) {
            if (!session.finish()) return
            my = selected.my
            session.regional = selected.regional
            layer = Layer.LETTERS
            shift = Shift.OFF
        }
        if (prefs.tapSound == TapSound.MBOARD) tapSounds.prepare() else tapSounds.release()
        savedAudio.busy(this, true)
        clearInteractions()
        active = true
        surface?.floating?.wake()
        editor.restart(rules.prose, allowExplicitEdits = rules.canDictate)
        writing?.clear()
        val saved = hiddenPhrase
        clearHidden()
        if (!restarting && saved != null && editor.usable && saved.owner.get() === currentInputConnection &&
            fieldRules(info.inputType, info.imeOptions).canDictate && voiceAllowed()) {
            val remaining = saved.phrase.expires - SystemClock.elapsedRealtime()
            if (remaining > 0) {
                pendingPhrase = saved.phrase
                main.postDelayed(expirePhrase, remaining)
                editor.readForExplicitEdit(256)?.let {
                    selectionStart = it.position
                    selectionEnd = it.position + it.selected.length
                }
            }
        }
        quickPaste.watch(rules.canInsertText && prefs.quickPaste)
        writing = if (rules.canSuggest || rules.addressField) Writing(this, prefs, editor, edits, session, rules, ::toolbar, quickPaste::dismiss) else null
        surface?.let(::configureEmojiRow)
        autoShift()
        render(true)
    }

    private fun configureEmojiRow(board: Keys) {
        if (!prefs.emojiRow || !rules.canUseTools) return board.setEmojiRow(null)
        val epoch = editor.epoch
        fun current() = active && surface === board && editor.epoch == epoch && editor.usable &&
            !board.showingPanel && ink == null
        board.setEmojiRow(EmojiRow(this, prefs, select = { glyph ->
            if (!current() || !session.finish()) return@EmojiRow false
            // The host can switch fields synchronously while finishing a marked syllable.
            if (!current()) return@EmojiRow false
            clearInteractions(keepSpeech = true)
            detachSpeech()
            voiceNotice = null
            quickPaste.dismiss()
            val inserted = current() && editor.write(glyph)
            if (current()) {
                if (inserted) {
                    writing?.afterExplicitEdit()
                    feedback(false)
                }
                if (shift != Shift.LOCKED) shift = Shift.OFF
                autoShift()
                render()
            }
            inserted
        }, variants = { choices -> if (current()) openEmoji(choices) }))
    }

    private fun closePanel() {
        replacement?.cancel(restoreCaret = active)
        replacement = null
        speechToolsExpanded = false
        ink?.dispose()
        ink = null
        surface?.inputPanel(null)
        main.removeCallbacks(expirePhrase)
        pendingPhrase = null
        voiceNotice = null
        listening?.dispose()
        listening = null
        onlinePhrase = false
        anchored = null
        editingPad = null
        tray?.dispose()
        tray = null
        emoji?.dispose()
        emoji = null
        if (resizing != null) {
            resizing = null
            surface?.preview(null)
            if (active) render(true)
        } else surface?.panel(null)
    }

    private fun dismiss() {
        closePanel()
        if (active) {
            autoShift()
            render()
        }
    }

    /** Offline speech can wait for an explicit Insert. Online speech stops before it is sent or applied. */
    private fun detachSpeech() {
        if (listening == null) return
        if (onlinePhrase) closePanel() else anchored = null
    }

    private fun clearInteractions(keepSpeech: Boolean = false, keepUndo: Boolean = false, preserveWords: Boolean = false) {
        expandedToolbar = false
        if (!keepSpeech) closePanel()
        surface?.cancelTouch()
        writing?.clear(preserveWords = preserveWords)
        spaces.clear()
        if (!keepUndo) edits.forget()
        previousTap = null
        lastShift = -1000L
        manualLower = false
        lowerIAt = null
        confirmedLetterEnd = -1
    }

    private fun closeField(hiding: Boolean = false): Boolean {
        leaveDraft(null, discard = true)
        writing?.finishAddress()
        savedAudio.busy(this, false)
        quickPaste.watch(false)
        if (!hiding) clearHidden()
        val phrase = pendingPhrase
        val owner = currentInputConnection
        if (hiding && phrase != null && owner != null && editor.usable && voiceAllowed()) {
            clearHidden()
            hiddenPhrase = HiddenPhrase(phrase, owner)
            main.postDelayed(forgetHidden, phrase.expires - SystemClock.elapsedRealtime())
        }
        active = false
        surface?.setEmojiRow(null)
        clearInteractions()
        writing = null
        // The host can start another field while confirming or releasing the old mark.
        if (!session.finish()) return false
        editor.disconnect()
        surface?.floating?.cancel()
        surface?.toolbar(emptyList())
        return true
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        closeField(hiding = !finishingInput)
        super.onFinishInputView(finishingInput)
    }

    override fun onFinishInput() {
        if (closeField()) recentClips.restrict(false)
        super.onFinishInput()
    }

    override fun onWindowShown() {
        super.onWindowShown()
        surface?.beginOpening()
    }

    override fun onWindowHidden() {
        surface?.endOpening()
        closeField(hiding = true)
        super.onWindowHidden()
    }

    override fun onUnbindInput() {
        closeField()
        super.onUnbindInput()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW &&
            level != android.content.ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            if (ink != null) dismiss()
            (tray as? WorkspacePanel)?.releaseMemory()
            BurmeseVoice.releaseWarmVoice()
        }
    }

    override fun onDestroy() {
        surface?.endOpening()
        tapSounds.release()
        closeField()
        recentClips.stop()
        surface = null
        super.onDestroy()
    }

    override fun onUpdateSelection(oldSelStart: Int, oldSelEnd: Int, newSelStart: Int,
        newSelEnd: Int, candidatesStart: Int, candidatesEnd: Int) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd,
            candidatesStart, candidatesEnd)
        if (!active) return
        draft?.let {
            it.start = newSelStart
            it.end = newSelEnd
            return
        }
        val letterAck = confirmedLetterEnd >= 1 && newSelStart == confirmedLetterEnd &&
            newSelEnd == newSelStart && oldSelStart == newSelStart - 1 && oldSelEnd == oldSelStart &&
            candidatesStart < 0 && candidatesEnd < 0
        confirmedLetterEnd = -1
        selectionStart = newSelStart
        selectionEnd = newSelEnd
        replacement?.let {
            it.selectionChanged(newSelStart, newSelEnd)
            return
        }
        if (ink != null) {
            session.selection(newSelStart, newSelEnd, candidatesStart, candidatesEnd)
            return
        }
        if (emoji != null) return
        editingPad?.let {
            session.selection(newSelStart, newSelEnd, candidatesStart, candidatesEnd)
            it.selectionChanged(hasSelection)
            return
        }
        anchored?.let {
            if (minOf(newSelStart, newSelEnd) != it.position ||
                maxOf(newSelStart, newSelEnd) != it.position + it.selected.length) {
                if (listening == null) return dismiss()
                detachSpeech()
                if (listening == null) toolbar()
            }
        }
        (tray as? SavedTextTray)?.selectionChanged(newSelStart, newSelEnd)
        val undoMoved = edits.canUndo && (newSelStart != newSelEnd || newSelEnd != edits.undoPosition)
        if (tray != null || resizing != null) {
            if (undoMoved) edits.forget()
            return
        }
        val changed = oldSelStart != newSelStart || oldSelEnd != newSelEnd
        if (changed) {
            voiceNotice = null
            expandedToolbar = false
        }
        val checkCaps = changed && !letterAck && !my && prefs.caps != Caps.OFF &&
            rules.capitals != CapitalRequest.NONE && shift != Shift.LOCKED && shift != Shift.ONCE && layer == Layer.LETTERS
        val disputed = session.composing &&
            !session.confirms(newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        val epoch = editor.epoch
        val live = if (disputed || checkCaps) editor.read(128) else null
        if (editor.epoch != epoch) return
        session.selection(newSelStart, newSelEnd, candidatesStart, candidatesEnd, live)
        if (editor.epoch != epoch) return
        if (live != null && (minOf(newSelStart, newSelEnd) != live.position ||
                maxOf(newSelStart, newSelEnd) != live.position + live.selected.length)) return
        if (checkCaps && live != null) {
            manualLower = false
            val next = if (shouldCapitalize(live)) Shift.AUTO else Shift.OFF
            if (next != shift) {
                shift = next
                // Suggestions and the toolbar update once below, after cursorChanged.
                surface?.render(currentLayout())
            }
        }
        if (newSelStart != newSelEnd) writing?.clear()
        if (changed) {
            writing?.cursorChanged(newSelEnd)
            spaces.cursorChanged(newSelEnd)
            if (previousTap?.window?.position != newSelEnd) previousTap = null
            if (lowerIAt != newSelEnd || hasSelection) lowerIAt = null
        }
        writing?.request(my, shift, layer == Layer.LETTERS)
        if (undoMoved) edits.forget()
        toolbar()
        if (newSelStart != newSelEnd) {
            previousTap = null
            spaces.clear()
        }
    }

    private fun shouldCapitalize(at: Window?): Boolean {
        // The next letter and predictions share the same pending word boundary.
        val context = if (at != null && writing?.pendingSpace(at) == true) at.afterInsertion(" ") else at
        return Typing.upper(context, rules.capitals, prefs.caps)
    }

    private fun autoShift(typed: String? = null) {
        confirmedLetterEnd = -1
        if (my || shift == Shift.LOCKED || layer != Layer.LETTERS) return
        if (manualLower || prefs.caps == Caps.OFF || rules.capitals == CapitalRequest.NONE) {
            shift = Shift.OFF
            return
        }
        val epoch = editor.epoch
        val letter = typed?.singleOrNull()?.takeIf { it.isLatinLetter() }
        // A verified double-tap candidate already confirms the last letter.
        // Earlier context cannot affect capitalization immediately after it.
        val verified = if (letter != null) previousTap?.window else null
        val at = verified ?: editor.read(128)
        if (editor.epoch != epoch) return
        shift = if (shouldCapitalize(at)) Shift.AUTO else Shift.OFF
        if (letter != null && at?.collapsed == true && at.left.lastOrNull() == letter &&
            selectionStart == selectionEnd && selectionEnd == at.position - 1 &&
            !session.composing && session.expectedCaret == at.position) {
            confirmedLetterEnd = at.position
        }
    }

    private fun currentLayout(): Layout {
        val decimal = if (rules.field == Field.NUMBER && rules.decimal)
            DecimalFormatSymbols.getInstance(Locale.getDefault()).decimalSeparator.toString() else "."
        return Layout(my, layer, shift, rules, prefs.numbers, returnLabel, decimal, languageSwitch,
            prefs.myanmarDigits, prefs.paliSanskrit, regional,
            adjacentLanguage().label)
    }

    private fun render(force: Boolean = false) {
        localSelection()
        if (force) {
            panelPalette = when (val id = prefs.theme) {
                BoardStyle.NATURAL_LIGHT, BoardStyle.NATURAL_DARK -> BoardStyle.palettes[id]
                else -> resolvePalette()
            }
        }
        surface?.render(currentLayout(), force)
        if (active) writing?.request(my, shift, layer == Layer.LETTERS)
        toolbar()
    }

    // Panel repeat timers can run before onUpdateSelection. Check the live
    // selection where allowed, then revalidate the panel after the host call.
    private inline fun mayDelete(repeating: Boolean, current: () -> Boolean): Boolean {
        if (!current() || !editor.usable) return false
        if (!repeating) return true
        val at = editor.snapshot(1)
        return current() && editor.usable && !hasSelection && at?.hasSelection != true
    }

    private fun handwriting() {
        val board = surface ?: return
        if (!active || !allowed(ToolbarAction.INK) || !editor.usable) return
        val epoch = editor.epoch
        if (!session.finish()) return
        // finishComposingText can fail or synchronously switch the active editor.
        if (!active || editor.epoch != epoch || !editor.usable || surface !== board) return
        clearInteractions()
        BurmeseVoice.releaseWarmVoice()
        lateinit var panel: InkPanel
        fun current() = active && ink === panel && editor.epoch == epoch && allowed(ToolbarAction.INK)
        panel = InkPanel(this, handwritingModel, board.palette.muted, ::current, wide = { board.wideToolbar }, insert = { text ->
            if (!current() || !editor.usable) false else {
                feedback(false)
                quickPaste.dismiss()
                editor.write(text).also { if (it && current()) writing?.afterExplicitEdit() }
            }
        }, delete = { repeating ->
            if (!mayDelete(repeating, ::current)) false else {
                feedback(false)
                quickPaste.dismiss()
                editor.delete()
                true
            }
        }, returnLabel = returnLabel, enter = {
            if (current() && editor.usable) {
                feedback(false)
                quickPaste.dismiss()
                sendReturn()
            }
        }, close = ::dismiss, refresh = ::toolbar)
        ink = panel
        board.inputPanel(panel)
        panel.begin()
    }

    override fun openEmoji() = openEmoji(emptyList())

    private fun openEmoji(variants: List<Emoji>) {
        if (!active || rules.sensitive) return
        val board = surface ?: return
        val epoch = editor.epoch
        if (!session.finish() || !active || editor.epoch != epoch || surface !== board) return
        clearInteractions()
        lateinit var panel: EmojiPanel
        fun current() = active && emoji === panel && editor.epoch == epoch && !rules.sensitive
        panel = EmojiPanel(this, prefs, my, board.boardHeight, { text ->
            current() && editor.write(text).also { if (it && current()) writing?.afterExplicitEdit() }
        }, {
            if (emoji === panel) {
                board.refreshEmojiRow()
                clearInteractions()
                render()
            }
        }, ::feedback, deleteFromEditor = { repeating ->
            if (!mayDelete(repeating, ::current)) false else {
                feedback(false)
                editor.delete()
                true
            }
        }, initialVariants = variants, emojiRowHeight = board.emojiRowHeight)
        emoji = panel
        board.panel(panel)
    }

    private fun openScreen(screen: Class<*>) {
        closePanel()
        startActivity(Intent(this, screen).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun panel(title: String) = showPanel(Tray(this, title, ::dismiss))

    private fun <T : Tray> showPanel(view: T, keepUndo: Boolean = false): T? {
        if (!session.finish()) return null
        clearInteractions(keepUndo = keepUndo)
        return view.also {
            tray = it
            surface?.panel(it)
        }
    }

    private val toolbarLayouts = mutableMapOf<Boolean, List<ToolbarAction>>()
    private val emptyToolbarSpace by lazy { android.widget.Space(this) }

    private fun toolbarLayout(wide: Boolean) = toolbarLayouts.getOrPut(wide) { ToolbarAction.load(prefs, wide) }

    private fun customize(initial: ToolbarAction? = null) {
        if (draft != null) return
        if (!active || listening != null || pendingPhrase != null || voiceNotice != null) return
        val wide = surface?.wideToolbar ?: return
        val actions = toolbarLayout(wide)
        if (initial != null && initial !in actions) return
        showPanel(ToolbarEditor(this, wide, actions, initial, { updated ->
            ToolbarAction.save(prefs, wide, updated)
            toolbarLayouts[wide] = updated
        }, ::dismiss), keepUndo = true)
    }

    private fun resizeHeight() {
        val floating = surface?.floating
        if (floating == null) resize(Adjustment.HEIGHT) else {
            dismiss()
            floating.handles(true)
        }
    }

    private fun allowed(action: ToolbarAction) = when {
        draft != null && action !in listOf(ToolbarAction.HIDE, ToolbarAction.EMOJI, ToolbarAction.INK,
            ToolbarAction.TRANSLATE, ToolbarAction.REFINE, ToolbarAction.INSTRUCTION,
            ToolbarAction.TRANSLATE_NOW, ToolbarAction.READ_ALOUD) -> false
        draft?.workspace != null && action !in listOf(ToolbarAction.HIDE, ToolbarAction.EMOJI, ToolbarAction.INK) -> false
        else -> permitted(action)
    }

    private fun permitted(action: ToolbarAction) = when (action) {
        ToolbarAction.SAVED -> rules.canInsertText
        ToolbarAction.INK -> rules.canDictate
        ToolbarAction.TRANSLATE, ToolbarAction.TRANSLATE_NOW, ToolbarAction.READ_ALOUD,
        ToolbarAction.REFINE, ToolbarAction.INSTRUCTION, ToolbarAction.SUGGEST_REPLIES -> rules.canUseTools
        ToolbarAction.EMOJI -> !rules.sensitive && rules.canInsertText
        else -> true
    }

    private fun shortcut(action: ToolbarAction, online: Boolean) = Tool("", action.title, icon = action.icon,
        // Recording keeps the microphone. Only Hide can interrupt it.
        enabled = allowed(action) && (listening == null || action == ToolbarAction.HIDE),
        online = online && (action.requiresPro || action == ToolbarAction.TRANSLATE || action == ToolbarAction.TRANSLATE_NOW),
        holdOnly = action.requiresPro && !online,
        hold = if (draft == null) Tool.Hold("Customize Toolbar") { customize(action) } else null) {
        if (active && allowed(action)) when (action) {
            ToolbarAction.SAVED -> savedText()
            ToolbarAction.HIDE -> if (draft != null) toggleKeys() else requestHideSelf(0)
            ToolbarAction.TRANSLATE -> openWorkspace()
            ToolbarAction.TRANSLATE_NOW -> openWorkspace(WorkspacePanel.Opening.TRANSLATE)
            ToolbarAction.READ_ALOUD -> openWorkspace(WorkspacePanel.Opening.READ_ALOUD)
            ToolbarAction.REFINE -> if (proAllowed()) openWorkspace(WorkspacePanel.Opening.REFINE)
            ToolbarAction.SUGGEST_REPLIES -> if (proAllowed()) openWorkspace(WorkspacePanel.Opening.SUGGEST_REPLIES)
            ToolbarAction.INSTRUCTION -> if (proAllowed()) openWorkspace(WorkspacePanel.Opening.INSTRUCTION)
            ToolbarAction.INK -> handwriting()
            ToolbarAction.EMOJI -> openEmoji()
            ToolbarAction.EDIT -> editing()
            ToolbarAction.THEMES -> themes()
            ToolbarAction.RESIZE -> resizeHeight()
            ToolbarAction.LABELS -> resize(Adjustment.labels(my))
        }
    }

    private fun tools() {
        val local = draft
        if (local != null) {
            with(panel("Draft tools") ?: return) {
                if (allowed(ToolbarAction.TRANSLATE)) option(R.drawable.ic_language, "Language Tools") { openWorkspace() }
                option(R.drawable.ic_keyboard, "Hide typing keys") { dismiss(); toggleKeys() }
                val field = local.view.target
                option(R.drawable.ic_copy, if (field === local.view.title) "Copy title" else "Copy text") {
                    if (draft === local && field === local.view.target) {
                        dismiss()
                        if (field.length() == 0) local.view.warn("Nothing to copy")
                        else if (!copyPrivate(field.text.toString())) local.view.warn("Copy failed. Try again.")
                    }
                }
                option(R.drawable.ic_clipboard, "Paste") {
                    if (draft === local && field === local.view.target) {
                        dismiss()
                        field.onTextContextMenuItem(android.R.id.paste)
                    }
                }
                option(R.drawable.ic_handwriting, getString(R.string.handwriting_title), action = ::handwriting)
                option(R.drawable.ic_smile, "Emoji", action = ::openEmoji)
            }
            return
        }
        if (!active) return
        with(showPanel(Tray(this, "MBoard", ::dismiss), keepUndo = true) ?: return) {
            if (rules.canUseTools) option(R.drawable.ic_language, getString(R.string.translate_title),
                "ပြော၊ ဘာသာပြန်၊ နားထောင်") { openWorkspace() }
            if (rules.canInsertText) option(R.drawable.ic_saved_text, "Saved Text", "သိမ်းထားသောစာများ") { savedText() }
            if (allowed(ToolbarAction.INK)) option(R.drawable.ic_handwriting, getString(R.string.handwriting_title), action = ::handwriting)
            val floating = surface?.floating
            if (allowed(ToolbarAction.EMOJI)) option(R.drawable.ic_smile, "Emoji", action = ::openEmoji)
            option(R.drawable.ic_edit, "Customize Toolbar") { customize() }
            option(R.drawable.ic_keyboard, "Resize keyboard",
                if (floating == null) "Height, width and position" else "Drag a corner", ::resizeHeight)
            option(R.drawable.ic_floating, if (floating == null) "Floating keyboard" else "Dock keyboard") {
                setFloating(floating == null)
            }
            val labels = Adjustment.labels(my)
            option(R.drawable.ic_label_size, "Key label size", labels.caption + " · " +
                getString(R.string.size_percent, minOf(labels.read(prefs), surface?.limit(labels) ?: 150))) { resize(labels) }
            option(R.drawable.ic_edit, "Text editing") { editing() }
            option(R.drawable.ic_brush, "Keyboard themes") { themes() }
            if (rules.prose && !languageSwitch) option(R.drawable.ic_globe, "Select keyboard") {
                dismiss()
                getSystemService(android.view.inputmethod.InputMethodManager::class.java).showInputMethodPicker()
            }
            if (rules.canInsertText) toggle("Quick Paste", prefs.quickPaste) {
                prefs.set("quickPaste", it)
                quickPaste.watch(it)
            }
            if (rules.canSuggest) {
                var emojiSwitch: android.widget.Switch? = null
                toggle("Word suggestions", prefs.suggest) {
                    prefs.set("suggest", it)
                    emojiSwitch?.isEnabled = it
                    writing?.clear()
                }
                if (rules.assist) {
                    emojiSwitch = toggle("Emoji suggestions", prefs.emojiSuggestions) {
                        prefs.set("emojiSuggestions", it)
                        writing?.hideCandidates()
                    }.apply { isEnabled = prefs.suggest }
                }
            }
            if (rules.assist) {
                toggle("Auto text replacement", prefs.autoReplace) { prefs.set("autoReplace", it) }
                option(R.drawable.ic_trash, "Clear learned words") { confirmClearWords() }
            }
            option(R.drawable.ic_gear, "Keyboard preferences") { openScreen(Preferences::class.java) }
            option(R.drawable.ic_hide_keyboard, "Hide keyboard") { requestHideSelf(0) }
        }
    }

    private fun savedText(reveal: String? = null) {
        if (draft != null) return
        if (!active || !rules.canInsertText) return
        val epoch = editor.epoch
        lateinit var panel: SavedTextTray
        fun current() = active && tray === panel && editor.epoch == epoch && rules.canInsertText
        panel = showPanel(SavedTextTray(this, VerifiedEdits(editor),
            { current() && editor.usable }, { writing?.afterExplicitEdit() }, ::dismiss)) ?: return
        savedTextPanel(panel, recentClips, ::current, reveal) { before, item, adding ->
            if (current()) startDraft(item, before, adding)
        }
    }

    private fun resize(setting: Adjustment) {
        val board = surface ?: return
        clearInteractions()
        val epoch = editor.epoch
        lateinit var controls: Resize
        fun current() = active && editor.epoch == epoch && resizing === controls
        var previousHeight: Int? = null
        val position = if (setting == Adjustment.HEIGHT) prefs.position(board.landscape) else null
        controls = Resize(this, setting, setting.read(prefs), board.limit(setting), { draft ->
            if (current()) {
                val placement = controls.position
                if (placement != null) {
                    board.positionPreview(placement)
                    if (previousHeight != draft) {
                        previousHeight = draft
                        board.render(currentLayout(), draft = draft)
                    }
                } else board.render(currentLayout(), labelPercent = draft)
            }
        }, position) { draft ->
            if (current()) {
                if (draft != null) {
                    val placement = controls.position
                    if (placement != null) prefs.saveSize(board.landscape, draft, placement)
                    else setting.save(prefs, draft)
                }
                dismiss()
            }
        }
        resizing = controls
        board.preview(controls)
        controls.refresh()
    }

    private fun confirmClearWords() {
        val confirm = panel("Clear learned words?") ?: return
        confirm.message("Remove learned words for all languages, remembered emails and websites? Your shortcuts and recent emoji will be kept.")
        confirm.button("Cancel") { tools() }
        confirm.button("Clear") {
            confirm.buttons.removeAllViews()
            confirm.message("Clearing…")
            WordStore.edit(this, clear = true) { _, ok ->
                if (tray === confirm) {
                    if (ok) dismiss() else confirm.message("Could not clear learned words. Please try again.")
                }
            }
        }
    }

    private fun themes() {
        if (!active) return
        val picker = panel("Keyboard themes") ?: return
        for (id in BoardStyle.presets) {
            picker.paletteOption(id, prefs.theme == id) {
                prefs.set("theme", id)
                closePanel()
                render(true)
            }
        }
        picker.button("Photo and preview") { openScreen(Themes::class.java) }
    }

    private fun editing() {
        val board = surface ?: return
        val panel = panel("Text editing") ?: return
        val epoch = editor.epoch
        editingPad = EditingPad(panel, board.boardHeight, !rules.sensitive, hasSelection) { command, extend ->
            if (!active || tray !== panel || editor.epoch != epoch || !editor.usable) return@EditingPad false
            if (rules.sensitive && (command.key == 0 || extend)) return@EditingPad false
            if (!hasSelection && command in listOf(EditCommand.CUT, EditCommand.COPY, EditCommand.DESELECT))
                return@EditingPad false
            val sent = editor.edit(command, extend, selectionEnd)
            if (sent && active && tray === panel && editor.epoch == epoch) {
                when (command) {
                    EditCommand.CUT, EditCommand.PASTE, EditCommand.UNDO, EditCommand.REDO -> {
                        if (command == EditCommand.PASTE) quickPaste.dismiss()
                        writing?.afterExplicitEdit()
                    }
                    else -> Unit
                }
                feedback(false)
            }
            sent
        }
    }

    /** Copied text and the current draft share one panel. Only a verified draft can be replaced. */
    private fun openWorkspace(opening: WorkspacePanel.Opening = WorkspacePanel.Opening.PREVIEW) {
        if (!active || draft?.workspace != null || !rules.canUseTools || !session.finish()) return
        if (!active || !rules.canUseTools || !editor.usable) return
        localSelection()
        var epoch = editor.epoch
        val start = selectionStart
        val end = selectionEnd
        val local = draft?.view?.body
        val original = local?.text?.toString()
        // Bind one-tap actions to the text at the tap. A host can replace the
        // same number of characters before the first frame without moving the caret.
        val initial = if (opening == WorkspacePanel.Opening.PREVIEW) null else editor.read(64)
        if (!active || !rules.canUseTools || editor.epoch != epoch || !editor.usable ||
            start != selectionStart || end != selectionEnd) return
        val empty = initial != null && initial.atEnd && initial.position == 0 && initial.left.isEmpty()
        if (empty && (opening == WorkspacePanel.Opening.REFINE || opening == WorkspacePanel.Opening.TRANSLATE)) {
            showToolbarNotice("စာရိုက်ပါ သို့မဟုတ် ကူးထည့်ပါ။", duration = 2000)
            return
        }
        val action = if (initial == null) WorkspacePanel.Opening.PREVIEW else opening
        val online = proAllowed()
        val proSession = prefs.proSession
        var at = initial
        lateinit var panel: WorkspacePanel
        fun current() = active && tray === panel && editor.epoch == epoch && editor.usable && rules.canUseTools &&
            anchored === at
        fun edit(before: Int, value: String, draftEdit: Boolean) {
            val caret = at
            if (caret == null || !caret.collapsed || !current()) return panel.rejected(FIELD_CHANGED)
            if (draftEdit && local != null && original != null) {
                if (local.text.toString() != original) return panel.rejected(FIELD_CHANGED)
                val result = if (before > 0) value else original + value
                if (result.length > 4096) return panel.rejected("Saved Text allows up to 4,096 characters.")
                local.text.replace(0, local.length(), result)
                local.setSelection(result.length)
                session.begin(result.length, false)
                return dismiss()
            }
            applyReviewed(caret, before, value, draftEdit = draftEdit)
        }
        val host = WorkspaceHost(
            microphone = { voiceAllowed() },
            proAllowed = { proAllowed() && prefs.proSession == proSession }, current = ::current,
            verified = {
                val window = at
                current() && window != null &&
                    window.matches(editor.read(maxOf(256, window.left.length, window.right.length))) && current()
            },
            insert = { value -> at?.let { edit(0, Transcript.insertion(it, value, prefs.spacing), false) } },
            apply = { value, replace ->
                if (replace) edit(original?.length ?: at?.left?.length ?: 0, value, true) else edit(0, "\n\n" + value, true)
            },
            freeMemory = ::freeSpeechMemory, setup = { openScreen(Models::class.java) },
            translator = createTranslator(), record = createRecording, pro = pro
        )
        panel = WorkspacePanel(this, online, ::dismiss, host, onlineDotColor = (surface?.palette ?: panelPalette).onlineDotColor)
        if (draft == null) panel.editText = { text, done ->
            if (current()) startDraft(Snippet(text), workspace = panel) { value ->
                // A local field round trip created a new input generation. Keep
                // the original bytes and bounds, and verify them in that generation.
                epoch = editor.epoch
                val original = at
                val restored = original?.let {
                    Window(epoch, it.position, it.left, it.right, it.selected, it.whole)
                }
                at = restored
                anchored = restored
                val valid = restored == null ||
                    restored.matches(editor.read(maxOf(256, restored.left.length, restored.right.length)))
                if (current()) {
                    done(value)
                    if (!valid) panel.rejected(FIELD_CHANGED)
                }
            }
        }
        showPanel(panel) ?: return
        anchored = initial
        panel.prepareForDraft(action)
        // Post from the frame callback so the panel draws before any whole-field reads.
        Choreographer.getInstance().postFrameCallback {
            main.post {
                if (!current()) return@post
                if (selectionStart != start || selectionEnd != end) return@post dismiss()
                freeSpeechMemory()
                val review = editor.reviewDraft()
                if (!current()) return@post
                val whole = review ?: editor.wholeField()
                if (!current()) return@post
                val window = whole ?: editor.read(256)
                if (!current()) return@post
                if (initial != null && !initial.matches(window)) {
                    // A host may answer the small toolbar read, then withhold
                    // or clip the larger one. Never run a shortcut on that text.
                    if (window != null && !window.matches(initial)) return@post dismiss()
                    panel.begin(null, canInsert = false, notice = UNREADABLE_DRAFT, readable = false)
                    return@post
                }
                at = window
                anchored = window
                val text = whole?.let { it.left + it.right }.orEmpty()
                val limit = if (online) ReadingLimit.PRO else ReadingLimit.KEYBOARD
                val fits = try {
                    text.isBlank() || limit.validate(text) > 0
                } catch (_: Passage.Problem) { false }
                val draft = if (text.isBlank() || !fits) null else
                    WorkspaceDraft(text, canReplace = review?.whole == true || local != null, canAppend = review != null || local != null)
                val notice = when {
                    !fits -> limit.message
                    draft != null -> if (review == null && local == null) "စာထည့်ရန် စာအဆုံးတွင် တစ်ချက်တို့ပါ။" else null
                    // A blank surrounding window can be a clipped draft. Only a complete
                    // field can authorize starting Voice Instruction with no source.
                    whole != null && (action != WorkspacePanel.Opening.INSTRUCTION || text.isEmpty()) -> null
                    action != WorkspacePanel.Opening.INSTRUCTION && window != null &&
                        window.collapsed && window.left.isBlank() && window.right.isBlank() -> null
                    else -> UNREADABLE_DRAFT
                }
                panel.begin(draft, window?.collapsed == true, notice, action, readable = window != null,
                    empty = whole != null && text.isEmpty())
            }
        }
    }

    private fun freeSpeechMemory() {
        savedAudio.reader?.releaseReaderResources() ?: BurmeseVoice.releaseWarmVoice()
    }

    private fun showToolbarNotice(message: String, setup: Boolean = false, duration: Long = 0) {
        closePanel()
        voiceNotice = label(message, 14f, surface?.palette?.ink ?: panelPalette.ink).apply {
            setPadding(dp(5), 0, dp(5), 0)
            gravity = android.view.Gravity.CENTER
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            setAutoSizeTextTypeUniformWithConfiguration(11, 15, 1, android.util.TypedValue.COMPLEX_UNIT_DIP)
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            if (setup) {
                contentDescription = "Open dictation setup"
                isSoundEffectsEnabled = false
                setOnClickListener {
                    if (voiceNotice !== it || !active || !rules.canDictate) return@setOnClickListener
                    closePanel()
                    requestHideSelf(0)
                    startActivity(Intent(this@Keyboard, Practice::class.java).setAction(Practice.MICROPHONE)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
                }
            }
        }
        toolbar()
        if (duration > 0) {
            val notice = voiceNotice
            main.postDelayed({
                if (active && voiceNotice === notice) {
                    voiceNotice = null
                    toolbar()
                }
            }, duration)
        }
    }

    private fun localVoice() = prefs.personal &&
        prefs.text("personalProvider", "") == org.eimg.mboard.pro.CompatibleAPI.NAME &&
        prefs.text("personalVoice", "") == org.eimg.mboard.pro.CompatibleAPI.OFFLINE

    private fun proAllowed() = rules.canUseTools && prefs.proEnabled && voiceAllowed()

    private fun dictate(offline: Boolean = false) {
        localSelection()
        if (!active || !rules.canDictate || !session.finish() || !editor.usable) return
        clearInteractions()
        freeSpeechMemory()
        if (!prefs.keyboardDictation || !canRecord()) {
            return showToolbarNotice(getString(R.string.mic_setup), setup = true)
        }
        val at = editor.readForExplicitEdit(256)
        if (at == null || !at.collapsed || !editor.usable) {
            return showToolbarNotice("စာမရွေးဘဲ တစ်ချက်တို့ပါ။")
        }
        anchored = at
        val online = !offline && proAllowed() && !localVoice()
        val proSession = prefs.proSession
        fun unchanged() = anchored === at && at.matches(editor.readForExplicitEdit(256))
        val record: (android.content.Context, (VoiceUpdate) -> Unit) -> Recording = { context, report ->
            if (online) ProPhrase(context, pro, { proAllowed() && prefs.proSession == proSession && unchanged() }, report)
            else createRecording(context, report)
        }
        fun offer(text: String, offline: Boolean) {
            // A restart inside the final caret check also revokes manual insertion.
            if (editor.epoch != at.epoch) return
            if (!voiceAllowed() || text.isBlank()) return dismiss()
            listening = null
            anchored = null
            speechToolsExpanded = false
            pendingPhrase = PendingPhrase(text, offline)
            main.postDelayed(expirePhrase, PendingPhrase.LIFETIME)
            toolbar()
        }
        val controls = VoiceControls(this, ::dismiss, record, surface?.palette ?: panelPalette,
            online = online,
            showOfflineOffer = {
                // A new insertion choice needs its tap target even if the
                // user hid the live draft while waiting for Pro.
                if (speechToolsExpanded) {
                    speechToolsExpanded = false
                    toolbar()
                }
            },
            feedback = { feedback(false) }, recovered = { offer(it, true) },
            problem = { showToolbarNotice(it.substringBefore("။ ")) }) { text ->
            when {
                !voiceAllowed() || text.isBlank() -> dismiss()
                unchanged() ->
                    applyReviewed(at, 0, Transcript.insertion(at, text, prefs.spacing),
                        automatic = true, dictation = true)
                else -> offer(text, false)
            }
        }
        listening = controls
        onlinePhrase = online
        toolbar()
        feedback(false)
        controls.listen()
    }

    private fun voiceAllowed() = active && rules.canDictate && prefs.keyboardDictation && canRecord()

    private fun canInsert(phrase: PendingPhrase): Boolean {
        if (pendingPhrase !== phrase) return false
        if (voiceAllowed() && SystemClock.elapsedRealtime() < phrase.expires) return true
        dismiss()
        return false
    }

    private fun reviewPhrase(phrase: PendingPhrase) {
        if (!canInsert(phrase)) return
        val review = Tray(this, getString(R.string.mic_review), ::dismiss)
        tray = review
        review.message(phrase.text)
        review.button("Cancel") { if (tray === review) dismiss() }
        review.button("Insert", true) { if (tray === review) insertPhrase(phrase) }
        surface?.panel(review)
    }

    private fun insertPhrase(phrase: PendingPhrase) {
        if (!canInsert(phrase) || !session.finish()) return
        val here = editor.readForExplicitEdit(256)
        if (!canInsert(phrase)) return
        if (here == null || !here.collapsed || !editor.usable) {
            surface?.announceForAccessibility("Place the cursor without selecting text.")
            return
        }
        anchored = here
        applyReviewed(here, 0, Transcript.insertion(here, phrase.text, prefs.spacing), dictation = true)
    }

    private fun applyReviewed(at: Window, before: Int, text: String, automatic: Boolean = false,
        dictation: Boolean = false, draftEdit: Boolean = false) {
        val allowed = if (dictation) voiceAllowed() else active && rules.canUseTools
        if (!allowed || anchored !== at) return
        // Consume once before calling the host. Never retry uncertain edits.
        main.removeCallbacks(expirePhrase)
        anchored = null
        pendingPhrase = null
        listening = null
        writing?.clear()
        spaces.clear()
        previousTap = null
        if (draftEdit && before > 0) {
            val panel = tray as? WorkspacePanel ?: return
            val edit = DraftReplacement(editor, edits, main, at, text) { result ->
                if (tray !== panel) return@DraftReplacement
                replacement = null
                if (result == VerifiedEdits.Result.VERIFIED) {
                    writing?.afterExplicitEdit()
                    feedback(false)
                    dismiss()
                } else panel.rejected(if (result == STALE) FIELD_CHANGED else CHECK_FIELD)
            }
            replacement = edit
            return edit.start()
        }
        val result = when {
            draftEdit && !at.whole -> edits.apply(at, 0, text, recheck = editor::reviewDraft)
            draftEdit && !at.matches(editor.draft()) -> STALE
            else -> edits.apply(at, before, text, dictation = dictation)
        }
        if (editor.epoch != at.epoch) return
        when (result) {
            VerifiedEdits.Result.VERIFIED -> {
                writing?.afterExplicitEdit()
                if (!automatic) feedback(false)
                dismiss()
            }
            else -> {
                val message = if (result == STALE) FIELD_CHANGED else CHECK_FIELD
                (tray as? WorkspacePanel)?.rejected(message) ?: showToolbarNotice(message)
            }
        }
    }

    private fun pasteCopiedText(timestamp: Long, epoch: Long) {
        fun current() = active && editor.epoch == epoch && editor.usable && rules.canInsertText &&
            prefs.quickPaste && tray == null && emoji == null && resizing == null &&
            listening == null && pendingPhrase == null && voiceNotice == null
        if (!current() || edits.canUndo) return
        val text = quickPaste.take(timestamp)
        if (!current()) return
        if (text == null) {
            // Retire draft suggestions so they cannot crowd or replace the hint.
            writing?.hideCandidates()
            // Android can suppress toasts from the IME. The next toolbar refresh replaces this hint.
            val hint = label("Hold the text field → Paste", 14f, surface?.palette?.ink ?: panelPalette.ink).apply {
                gravity = android.view.Gravity.CENTER
                maxLines = 1
                setAutoSizeTextTypeUniformWithConfiguration(11, 15, 1, android.util.TypedValue.COMPLEX_UNIT_DIP)
                accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            }
            toolbar(pasteHint = hint)
            main.postDelayed({ if (active && hint.parent != null) toolbar() }, 4000)
            return
        }
        if (!session.finish()) {
            if (current()) toolbar()
            return
        }
        if (!current()) return
        clearInteractions()
        feedback(false)
        val inserted = edits.insertExplicitText(text, ::current)
        if (!current()) return
        if (inserted) writing?.afterExplicitEdit()
        else surface?.announceForAccessibility("Couldn’t confirm paste. Check your text.")
        autoShift()
        render()
    }

    private fun toolbar(pasteHint: View? = null) {
        ink?.let {
            surface?.toolbar(it.tools)
            return
        }
        val voice = listening
        val pending = pendingPhrase
        val notice = voiceNotice
        val speech = voice != null || pending != null || notice != null
        // Expanding suggestions applies to that edit, not to a subsequent copy.
        val paste = quickPaste.offer?.takeIf {
            !speech && !edits.canUndo && active && rules.canInsertText && prefs.quickPaste
        }
        val offers = if (paste == null) writing?.candidates().orEmpty() else emptyList()
        val suggesting = offers.isNotEmpty() && !speech &&
            !edits.dictationUndo && !edits.explicitTextUndo
        val undoAvailable = edits.canUndo && !speech
        val compact = when {
            pasteHint != null || paste != null -> true
            speech -> !speechToolsExpanded || voice == null
            else -> !expandedToolbar && (suggesting || undoAvailable)
        }
        val wide = surface?.wideToolbar == true
        val wideSuggestions = compact && suggesting && wide
        val showUndo = compact && undoAvailable
        val customizable = pasteHint == null && (!compact || wideSuggestions)
        val shortcuts = when {
            !customizable -> emptyList()
            draft != null -> toolbarLayout(wide) // Disabled actions keep their usual positions.
            else -> toolbarLayout(wide).filter(::allowed)
        }
        val minimal = customizable && !wideSuggestions && shortcuts.isEmpty()
        val tools = mutableListOf<Tool>()
        tools += Tool("", "Keyboard tools", 0f, icon = R.drawable.mboard_mask) { tools() }
        if (paste != null) {
            val epoch = editor.epoch
            tools += Tool("", "Saved Text", 0f, icon = R.drawable.ic_saved_text) { savedText() }
            val preview = quickPaste.preview(recentClips)?.trim()?.previewPrefix(100)?.replace('\n', ' ')?.replace('\r', ' ')
            tools += Tool(preview ?: "Paste", "Quick Paste", icon = R.drawable.ic_clipboard, accent = true, copyTime = paste) {
                pasteCopiedText(paste, epoch)
            }
        } else if (showUndo) {
            val dictation = edits.dictationUndo
            tools += Tool(if (suggesting) "" else "Undo", "Undo", if (suggesting && !wideSuggestions) 0f else 1f, icon = R.drawable.ic_undo, accent = true) {
                if (dictation) feedback(false)
                undo()
            }
        }
        // Suggestions keep their own Undo and replace the wide pen shortcut.
        val online = proAllowed()
        val besideSuggestions = if (wideSuggestions) shortcuts.filterNot { it == ToolbarAction.INK }.take(4)
            else emptyList()
        besideSuggestions.firstOrNull()?.let { tools += shortcut(it, online) }
        if (minimal) tools += Tool("", content = emptyToolbarSpace)
        if (compact && voice != null) {
            tools += Tool("", content = voice.preview)
        } else if (compact && pending != null) {
            val title = if (pending.offline) "Offline  " + pending.text else getString(R.string.mic_insert)
            tools += Tool(title, if (pending.offline) "Insert offline dictation" else "Insert dictation", enabled = !hasSelection,
                hold = Tool.Hold("Review dictation") { reviewPhrase(pending) }) { insertPhrase(pending) }
        } else if (compact && notice != null) {
            tools += Tool("", content = notice)
        } else if (compact && suggesting) {
            // Keep the strongest match in the center and the literal spelling last.
            val order = when {
                showUndo && offers.size == 3 && offers.last().kind.keepInPair -> listOf(offers.first(), offers.last())
                showUndo -> offers.take(2)
                offers.size == 3 -> listOf(offers[1], offers[0], offers[2])
                else -> offers
            }
            val share = if (wideSuggestions) (if (showUndo) 2f else 3f) / order.size else 1f
            for (option in order) {
                val forget = if (option.remembered) Tool.Hold("Forget this suggestion") {
                    if (active) {
                        writing?.forgetAddress(option)
                        render()
                    }
                } else null
                tools += Tool(option.title, weight = share, offer = option.kind, hold = forget) {
                    val owner = writing ?: return@Tool
                    if (!active) return@Tool
                    var accepted = false
                    if (!editKey { accepted = owner.accept(option, my) }) return@Tool render()
                    if (!active || writing !== owner) return@Tool
                    if (accepted) {
                        owner.typing()
                        quickPaste.dismiss()
                        lowerIAt = null
                        spaces.clear()
                        previousTap = null
                        autoShift()
                    }
                    render()
                }
            }
        }
        if (pasteHint != null) {
            tools += Tool("", content = pasteHint)
        }
        if (compact && !wideSuggestions) {
            tools += Tool("", "Show toolbar", 0f, icon = R.drawable.ic_show_toolbar) {
                feedback(false)
                when {
                    voice != null -> speechToolsExpanded = true
                    // A phrase that was not inserted is discarded, not hidden.
                    speech -> return@Tool dismiss()
                    pasteHint == null -> {
                        if (paste != null) quickPaste.dismiss()
                        expandedToolbar = showUndo || paste != null
                        writing?.hideCandidates(dismiss = suggesting)
                    }
                }
                toolbar()
            }
        } else if (customizable) {
            val remaining = if (wideSuggestions) besideSuggestions.drop(1)
                else shortcuts
            remaining.mapTo(tools) { shortcut(it, online) }
        }
        if (voice != null) {
            tools += Tool("", weight = 0f, content = voice.microphone)
        } else if (online && !localVoice()) {
            tools += Tool("", "Dictation", 0f, icon = R.drawable.ic_toolbar_mic, online = true,
                hold = Tool.Hold("Offline Dictation", release = "Offline") { dictate(offline = true) }) { dictate() }
        } else {
            val name = when {
                !rules.canDictate -> "Dictation unavailable in this field"
                prefs.keyboardDictation && canRecord() -> "Burmese dictation"
                else -> "Set up dictation"
            }
            tools += Tool("", name, 0f, icon = R.drawable.ic_toolbar_mic, enabled = rules.canDictate) { dictate() }
        }
        surface?.keepOpaque(speech, recording = voice != null)
        surface?.toolbar(tools)
    }

    override fun accept(key: Key, alternate: String?, repeating: Boolean) {
        if (!active || ink != null || emoji != null || tray != null || resizing != null) return
        if (draft?.view?.typing == false) return
        localSelection()
        confirmedLetterEnd = -1
        if (repeating && hasSelection) {
            surface?.cancelTouch()
            return
        }
        val epoch = editor.epoch
        expandedToolbar = false
        when (key.command) {
            Command.TYPE, Command.SPACE, Command.ENTER, Command.DELETE -> {
                writing?.typing()
                quickPaste.dismiss()
            }
            else -> Unit
        }
        // Even if typing returns to exactly the same context, require an explicit Insert.
        detachSpeech()
        voiceNotice = null
        if (!editor.usable) {
            editor.finish()
            if (!editor.usable || editor.epoch != epoch) return
        }
        if (alternate == null) feedback(false)
        val now = SystemClock.uptimeMillis()
        val last = previousTap
        previousTap = null
        if (key.command != Command.SPACE) spaces.clear()
        if (key.command != Command.SHIFT) lastShift = -1000L
        when (key.command) {
            Command.LANGUAGE -> return switchLanguage()
            Command.SHIFT -> {
                val double = !my && now - lastShift in 0..375
                shift = when {
                    double -> Shift.LOCKED
                    shift != Shift.OFF -> Shift.OFF
                    else -> Shift.ONCE
                }
                manualLower = shift == Shift.OFF
                lastShift = if (double) -1000L else now
            }
            Command.NUMPAD -> {
                if (!session.finish()) return
                layer = Layer.NUMPAD
                shift = Shift.OFF
                manualLower = false
            }
            Command.DIGITS -> prefs.myanmarDigits = !prefs.myanmarDigits
            Command.SYMBOLS, Command.LETTERS -> {
                layer = if (key.command == Command.SYMBOLS) Layer.SYMBOLS else Layer.LETTERS
                shift = Shift.OFF
                autoShift()
            }
            Command.MORE -> layer = if (layer == Layer.MORE) Layer.SYMBOLS else Layer.MORE
            Command.DELETE -> {
                lowerIAt = null
                // Even a failed undo can leave a host-selected range. Never send a
                // second, destructive key to a selection we didn't ask to erase.
                if (edits.onDelete) return undo()
                writing?.clear(forDelete = true)
                edits.forget()
                val snapshot = editor.snapshot(96)
                if (editor.epoch != epoch) return
                val at = snapshot?.window
                val selected = snapshot?.hasSelection == true
                if (!session.align(at, selected) || repeating && (hasSelection || selected)) {
                    if (repeating && editor.epoch == epoch) surface?.cancelTouch()
                    return
                }
                // KEYCODE_DEL can remove just the accent. Treat the two-unit Rawang
                // choices as one edit, with no second delete after a rejected write.
                if (!session.composing && at?.collapsed == true && Typing.endsInRawangTone(at.left)) {
                    edits.apply(at, 2, "", remember = false)
                } else session.backspace()
                manualLower = false
                autoShift()
            }
            Command.ENTER -> {
                lowerIAt = null
                writing?.finishAddress()
                writing?.finishLine()
                if (editor.epoch != epoch) return
                edits.forget()
                if (!session.finish() || !editor.usable) return
                sendReturn()
                if (layer != Layer.NUMPAD) layer = Layer.LETTERS
                autoShift()
            }
            Command.SPACE, Command.TYPE -> {
                val space = key.command == Command.SPACE
                val value = if (space) " " else alternate ?: key.label
                if (!editKey { input(value, key, last, now, alternate == null) }) return render()
                if (editor.epoch != epoch) return
                if (space && layer != Layer.NUMPAD) layer = Layer.LETTERS
                if (shift != Shift.LOCKED) shift = Shift.OFF
                manualLower = false
                autoShift(value)
            }
        }
        render()
    }

    private inline fun editKey(action: () -> Unit): Boolean {
        val local = draft
        if (local == null) {
            action()
            return true
        }
        if (local.view.editKey(action)) return true
        // A rejected local replacement can still leave the IME expecting a
        // composing span or a caret advance. Rebind at the restored selection.
        session.release()
        localSelection()
        session.begin(minOf(selectionStart, selectionEnd), false)
        previousTap = null
        edits.forget()
        spaces.clear()
        writing?.clear()
        return false
    }

    private fun sendReturn() {
        draft?.let {
            if (it.view.target === it.view.title) bindDraft(it.view.body)
            else editKey { it.connection?.commitText("\n", 1) }
            return
        }
        val id = customAction ?: action
        if (customAction != null || id in IME_ACTION_GO..IME_ACTION_PREVIOUS) {
            runCatching { currentInputConnection?.performEditorAction(id) }
        } else runCatching { sendDownUpKeyEvents(KeyEvent.KEYCODE_ENTER) }
    }

    private fun input(value: String, key: Key, last: Tap?, now: Long, tap: Boolean) {
        edits.forget()
        val epoch = editor.epoch
        if (rules.addressField && value.all { it.code < 128 }) {
            writing?.addressKey(value)
            return
        }
        val snapshot = editor.snapshot(160)
        val at = snapshot?.window
        // A null read can also mean that another field replaced the caller.
        if (editor.epoch != epoch) return
        val preserveCase = lowerIAt != null && lowerIAt == at?.position
        lowerIAt = null
        if (!session.align(at, snapshot?.hasSelection == true)) return
        if (layer == Layer.NUMPAD && key.command == Command.TYPE) {
            writing?.clear()
            session.commitLiteral(value)
            return
        }
        var spaced = false
        if (at != null && at.collapsed) {
            if (tap && last != null && last.key == key && now - last.time in 0..290 &&
                last.window.matches(at)) {
                val choice = key.choices.first()
                if (session.revise(at, choice, prefs.correctAA)) return
                if (!session.composing && at.left.endsWith(value)) {
                    edits.apply(at, value.length, choice, remember = false)
                    return
                }
            }
            val literal = writing?.keepSpelling(at) == true
            if (writing?.before(value, my, at) == true) {
                if (editor.epoch == epoch && prefs.doubleSpace && edits.onDelete) {
                    val expanded = editor.read(96)
                    if (expanded != null) spaces.tap(now, Window(expanded.epoch, expanded.position - 1,
                        expanded.left.dropLast(1), expanded.right))
                }
                return
            }
            if (editor.epoch != epoch) return
            if (value == " " && prefs.doubleSpace && spaces.tap(now, at)) {
                if (!session.finish()) return
                edits.apply(at, 1, if (my) "။ " else ". ", backspace = true)
                return
            }
            if (rules.assist && !my && !literal && !preserveCase && prefs.caps != Caps.OFF &&
                rules.capitals != CapitalRequest.NONE && value in listOf(" ", ".", ",", "!", "?", ";", ":") &&
                Typing.pronoun(at)) {
                if (!session.finish()) return
                edits.apply(at, 1, "I" + value, backspace = true)
                return
            }
            spaced = writing?.insertedGap == true
            if (!spaced && prefs.spacing && Typing.needsSpace(at, value)) {
                session.type(" ")
                spaced = true
            }
            if (spaced) {
                // A host can change its selection from inside commitText.
                // Only continue at the inserted gap or the unchanged caret
                // of an editor that rejected the space.
                if (editor.epoch != epoch) return
                val current = editor.read(48) ?: return
                if (!current.matches(at.afterInsertion(" "))) {
                    if (!current.matches(at)) return
                    spaced = false
                    if (!session.align(current)) return
                }
            }
        }
        if (editor.epoch != epoch) return
        if (manualLower && value == "i" && at != null) lowerIAt = at.position + if (spaced) 2 else 1
        val canRevise = session.usesBurmeseComposition && tap && !key.holdOnly && at?.collapsed == true && key.choices.isNotEmpty() &&
            (prefs.alternates == 2 || my && prefs.alternates == 1)
        session.type(value, prefs.correctAA && rules.prose, at?.left.orEmpty(), mayReviseWa = canRevise,
            allowDigits = my && layer == Layer.LETTERS && rules.prose && at?.collapsed == true)
        if (rules.sensitive && editor.epoch == epoch) writing?.privateKey(value)
        if (my && at != null && editor.epoch == epoch) writing?.composed(at, value, spaced)
        if (canRevise && editor.epoch == epoch) {
            // Verify the actual delta, including reordered Burmese and an inserted gap.
            // A filtered tap can leave a pre-existing identical suffix at the caret.
            val replaced = if (!spaced && session.composing) session.previousSegmentLength else 0
            val added = (if (spaced) " " else "") + session.segment.ifEmpty { value }
            val expected = Window(at.epoch, at.position - replaced + added.length,
                at.left.dropLast(replaced).takeLast(32) + added, at.right.take(48))
            if (expected.matches(editor.read(128))) previousTap = Tap(now, key, expected)
        }
    }

    private fun undo() {
        if (!active || !session.finish()) return
        previousTap = null
        spaces.clear()
        val explicitEdit = !edits.onDelete
        if (edits.undo() == VerifiedEdits.Result.VERIFIED) {
            writing?.afterUndo()
            if (explicitEdit) writing?.afterExplicitEdit() else writing?.typing()
        } else {
            surface?.cancelTouch()
            writing?.clear()
        }
        autoShift()
        render()
    }

    override fun switchLanguage(destination: TypingLanguage) {
        if (!active || rules.numeric || !languageSwitch || layer == Layer.NUMPAD ||
            destination == currentLanguage || destination !in languages) return
        if (!session.finish()) return
        detachSpeech()
        clearInteractions(keepSpeech = listening != null || pendingPhrase != null,
            preserveWords = session.regional == null && destination.regional == null)
        my = destination.my
        session.regional = destination.regional
        if (rules.prose) prefs.saveLayout(destination)
        shift = Shift.OFF
        layer = Layer.LETTERS
        autoShift()
        render()
    }

    override fun moveCursor(steps: Int) {
        if (!active || steps == 0 || ink != null || tray != null || resizing != null) return
        confirmedLetterEnd = -1
        lowerIAt = null
        detachSpeech()
        voiceNotice = null
        val epoch = editor.epoch
        if (!session.finish() || !active || editor.epoch != epoch || !editor.usable) return
        writing?.clear()
        spaces.clear()
        edits.forget()
        previousTap = null
        repeat(abs(steps)) {
            if (!active || editor.epoch != epoch || !editor.usable) return
            try {
                keyEvent(if (steps < 0) KeyEvent.KEYCODE_DPAD_LEFT else KeyEvent.KEYCODE_DPAD_RIGHT)
            } catch (_: RuntimeException) {
                toolbar()
                return
            }
        }
        toolbar()
    }

    override fun feedback(alternate: Boolean) {
        surface?.let { prefs.haptics.play(it, alternate) }
        if (alternate) return
        when (prefs.tapSound) {
            TapSound.OFF -> Unit
            TapSound.SYSTEM -> getSystemService(AudioManager::class.java)
                .playSoundEffect(AudioManager.FX_KEYPRESS_STANDARD)
            TapSound.MBOARD -> if (listening == null) tapSounds.play(prefs.tapVolume)
        }
    }

    private companion object {
        const val UNREADABLE_DRAFT = "စာမရွေးဘဲ စာအဆုံးတွင် တစ်ချက်တို့ပါ။ စာရိုက်ကွက်က စာအပြည့်အစုံ ဖတ်ခွင့်ပြုရန် လိုပါသည်။"
        const val FIELD_CHANGED = "စာပြောင်းသွား၍ မထည့်ပါ။"
        const val CHECK_FIELD = "ထည့်ထားသည့်စာကို စစ်ဆေးပါ။"
    }
}
