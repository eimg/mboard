package org.eimg.mboard

import android.content.Intent
import android.inputmethodservice.InputMethodService
import android.media.AudioManager
import android.os.SystemClock
import android.text.InputType
import android.view.KeyEvent
import android.view.View
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.EditorInfo.*
import org.eimg.mboard.pro.ProEdit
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
    private val editor = AndroidEditor({ currentInputConnection }) { sendDownUpKeyEvents(KeyEvent.KEYCODE_DEL) }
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
    private class PendingPhrase(val text: String) {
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
    private var readAloud: BurmeseVoice? = null
    private var expandedToolbar = false
    private var speechToolsExpanded = false
    private var translation: TranslationReview? = null
    internal var createTranslator: () -> Translator = ::reviewTranslator
    private var replacement: DraftReplacement? = null
    private var writing: Writing? = null
    private var surface: Keys? = null
    private var rules = FieldRules(Field.LITERAL, true)
    private var enabledLanguages = emptyList<RegionalLanguage>()
    private val languageSwitch get() = !rules.prose || prefs.englishEnabled || enabledLanguages.isNotEmpty()
    private val regional get() = session.regional
    override val currentLanguage get() = TypingLanguage(my, regional)
    override val languages get() = buildList {
        add(TypingLanguage.Burmese)
        if (!rules.prose || prefs.englishEnabled) add(TypingLanguage.English)
        enabledLanguages.forEach { add(TypingLanguage(true, it)) }
    }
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
    private class Tap(val time: Long, val key: Key, val window: Window)

    internal var panelPalette: Palette = light
        private set

    override fun onCreate() {
        super.onCreate()
        recentClips.start()
    }

    override fun onEvaluateFullscreenMode() = false
    override fun onCreateInputView(): View = Keys(this, prefs, this).also {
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
        quickPaste.watch(false)
        clearHidden()
        active = false
        clearInteractions()
        writing = null
        surface?.setEmojiRow(null)
        surface?.toolbar(emptyList())
        session.release()
        rules = fieldRules(info.inputType, info.imeOptions)
        // Chrome sets these display flags on ordinary pages with no focused editor.
        // Keep privacy flags and real TYPE_NULL input connections restricted.
        val displayFlags = IME_FLAG_NO_FULLSCREEN or IME_FLAG_NO_EXTRACT_UI
        val noEditor = info.inputType == InputType.TYPE_NULL && (info.imeOptions and displayFlags.inv()) == 0 &&
            currentInputConnection === currentInputBinding?.connection
        recentClips.restrict(!noEditor && !rules.canInsertText)
        editor.restart(rules.prose, allowExplicitEdits = rules.canDictate)
        if (restarting || !editor.usable) editor.finish()
        selectionStart = info.initialSelStart
        selectionEnd = info.initialSelEnd
        session.begin(minOf(selectionStart, selectionEnd), rules.sensitive)
        my = when (rules.field) {
            Field.PASSWORD, Field.EMAIL, Field.URL -> false
            else -> !prefs.englishEnabled || prefs.myanmar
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
        // Returning from Preferences may reopen the same input view without a new field.
        enabledLanguages = if (rules.numeric) emptyList() else RegionalLanguage.entries.filter { prefs.flag(it.code) }
        val code = if (my && rules.prose) prefs.data.getString("regionalKeyboard", null) else regional?.code
        val selected = enabledLanguages.firstOrNull { it.code == code }
        if (code != null && selected == null && rules.prose) prefs.data.edit().remove("regionalKeyboard").apply()
        if (selected != regional) {
            session.finish()
            session.regional = selected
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
        writing = if (rules.canSuggest) Writing(this, prefs, editor, edits, session,
            dictionaryOnly = rules.hostControlled, redraw = ::toolbar) else null
        surface?.let(::configureEmojiRow)
        autoShift()
        render(true)
    }

    private fun configureEmojiRow(board: Keys) {
        if (!prefs.emojiRow || !rules.canSuggest) return board.setEmojiRow(null)
        val epoch = editor.epoch
        fun current() = active && surface === board && editor.epoch == epoch && editor.usable &&
            !board.showingPanel && ink == null
        board.setEmojiRow(EmojiRow(this, prefs, select = { glyph ->
            if (!current()) return@EmojiRow false
            session.finish()
            // The host can switch fields synchronously while finishing a marked syllable.
            if (!current()) return@EmojiRow false
            clearInteractions(keepSpeech = true)
            if (listening != null) anchored = null
            voiceNotice = null
            speechToolsExpanded = false
            quickPaste.dismiss()
            val inserted = current() && editor.write(glyph)
            if (current()) {
                if (inserted) feedback(false)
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
        readAloud?.cancel()
        readAloud = null
        translation?.dispose()
        translation = null
        main.removeCallbacks(expirePhrase)
        pendingPhrase = null
        voiceNotice = null
        listening?.dispose()
        listening = null
        anchored = null
        editingPad = null
        (tray as? ProPanel)?.cancel()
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

    private fun clearInteractions(keepSpeech: Boolean = false, keepUndo: Boolean = false) {
        expandedToolbar = false
        if (!keepSpeech) closePanel()
        surface?.cancelTouch()
        writing?.clear()
        spaces.clear()
        if (!keepUndo) edits.forget()
        previousTap = null
        lastShift = -1000L
        manualLower = false
        lowerIAt = null
    }

    private fun closeField(hiding: Boolean = false) {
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
        session.finish()
        editor.disconnect()
        surface?.floating?.cancel()
        surface?.toolbar(emptyList())
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        closeField(hiding = !finishingInput)
        super.onFinishInputView(finishingInput)
    }

    override fun onFinishInput() {
        closeField()
        recentClips.restrict(false)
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
            if (readAloud != null || ink != null) dismiss()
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
        (tray as? ProPanel)?.selectionChanged(newSelStart, newSelEnd)
        anchored?.let {
            if (newSelStart != it.position || newSelEnd != it.position) {
                if (listening != null) anchored = null else return dismiss()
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
            speechToolsExpanded = false
        }
        val checkCaps = changed && !my && prefs.caps != Caps.OFF && rules.capitals != CapitalRequest.NONE && shift != Shift.LOCKED &&
            shift != Shift.ONCE && layer == Layer.LETTERS
        val disputed = session.composing &&
            !session.confirms(newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        val live = if (disputed || checkCaps) editor.read(128) else null
        session.selection(newSelStart, newSelEnd, candidatesStart, candidatesEnd, live)
        if (live != null && (minOf(newSelStart, newSelEnd) != live.position ||
                maxOf(newSelStart, newSelEnd) != live.position + live.selected.length)) return
        if (checkCaps && live != null) {
            manualLower = false
            val next = if (shouldCapitalize(live)) Shift.AUTO else Shift.OFF
            if (next != shift) {
                shift = next
                render()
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

    private fun autoShift() {
        if (my || shift == Shift.LOCKED || layer != Layer.LETTERS) return
        shift = if (!manualLower && prefs.caps != Caps.OFF && rules.capitals != CapitalRequest.NONE &&
            shouldCapitalize(editor.read(128))) Shift.AUTO else Shift.OFF
    }

    private fun currentLayout(): Layout {
        val decimal = DecimalFormatSymbols.getInstance(Locale.getDefault()).decimalSeparator.toString()
        return Layout(my, layer, shift, rules, prefs.numbers, returnLabel, decimal, languageSwitch,
            prefs.myanmarDigits, prefs.paliSanskrit, prefs.paO, prefs.taAng, regional,
            adjacentLanguage().label)
    }

    private fun render(force: Boolean = false) {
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

    private fun handwriting() {
        val board = surface ?: return
        if (!active || !rules.assist || !editor.usable) return
        val epoch = editor.epoch
        session.finish()
        // finishComposingText can fail or synchronously switch the active editor.
        if (!active || editor.epoch != epoch || !editor.usable || surface !== board) return
        clearInteractions()
        BurmeseVoice.releaseWarmVoice()
        lateinit var panel: InkPanel
        fun current() = active && ink === panel && editor.epoch == epoch && rules.assist
        panel = InkPanel(this, handwritingModel, board.palette.muted, ::current, wide = { board.wideToolbar }, insert = { text ->
            if (!current() || !editor.usable) false else {
                feedback(false)
                quickPaste.dismiss()
                editor.write(text)
            }
        }, delete = {
            if (current() && editor.usable) {
                feedback(false)
                quickPaste.dismiss()
                editor.delete()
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
        session.finish()
        if (!active || editor.epoch != epoch || surface !== board) return
        clearInteractions()
        lateinit var panel: EmojiPanel
        panel = EmojiPanel(this, prefs, my, board.boardHeight, { text ->
            active && emoji === panel && !rules.sensitive && editor.write(text)
        }, {
            if (emoji === panel) {
                board.refreshEmojiRow()
                clearInteractions()
                render()
            }
        }, ::feedback, deleteFromEditor = {
            if (active && emoji === panel && !rules.sensitive && editor.usable) {
                feedback(false)
                editor.delete()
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

    private fun <T : Tray> showPanel(view: T, keepUndo: Boolean = false): T {
        session.finish()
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

    private fun allowed(action: ToolbarAction) = when (action) {
        ToolbarAction.SAVED -> rules.canInsertText
        ToolbarAction.ALOUD, ToolbarAction.TRANSLATE, ToolbarAction.INK, ToolbarAction.READER -> rules.assist
        ToolbarAction.EMOJI -> !rules.sensitive && rules.canInsertText
        else -> true
    }

    private fun shortcut(action: ToolbarAction) = Tool("", action.title, icon = action.icon,
        hold = Tool.Hold("Customize Toolbar") { customize(action) }) {
        if (active && allowed(action)) when (action) {
            ToolbarAction.SAVED -> savedText()
            ToolbarAction.HIDE -> requestHideSelf(0)
            ToolbarAction.ALOUD -> speechPanel()
            ToolbarAction.TRANSLATE -> translateDraft()
            ToolbarAction.INK -> handwriting()
            ToolbarAction.READER -> readInBurmese()
            ToolbarAction.EMOJI -> openEmoji()
            ToolbarAction.EDIT -> editing()
            ToolbarAction.THEMES -> themes()
            ToolbarAction.RESIZE -> resizeHeight()
            ToolbarAction.LABELS -> resize(Adjustment.labels(my))
        }
    }

    private fun tools() {
        if (!active) return
        with(showPanel(Tray(this, "MBoard", ::dismiss), keepUndo = true)) {
            if (rules.assist) {
                option(R.drawable.ic_translate, getString(R.string.translate_title), "ရေးထားသောစာ → အခြားဘာသာစကား", ::translateDraft)
                option(R.drawable.ic_clipboard, "Read in Burmese", "ကူးထားသောစာ → မြန်မာဘာသာ", ::readInBurmese)
            }
            if (rules.assist && listening == null) {
                option(R.drawable.ic_read_aloud, "Read Aloud", "ရေးထားသောစာကို ဖတ်ပြရန်") {
                    speechPanel()
                }
            }
            if (rules.canInsertText) option(R.drawable.ic_saved_text, "Saved Text", "သိမ်းထားသောစာများ") { savedText() }
            if (rules.assist) option(R.drawable.ic_handwriting, getString(R.string.handwriting_title), action = ::handwriting)
            val floating = surface?.floating
            if (allowed(ToolbarAction.EMOJI)) option(R.drawable.ic_smile, "Emoji", action = ::openEmoji)
            option(R.drawable.ic_edit, "Customize Toolbar") { customize() }
            option(R.drawable.ic_keyboard, "Resize keyboard",
                if (floating == null) "Keyboard height" else "Drag a corner", ::resizeHeight)
            option(R.drawable.ic_floating, if (floating == null) "Floating keyboard" else "Dock keyboard") {
                setFloating(floating == null)
            }
            val labels = Adjustment.labels(my)
            option(R.drawable.ic_label_size, "Key label size", labels.caption + " · " +
                getString(R.string.size_percent, minOf(labels.read(prefs), surface?.limit(labels) ?: 150))) { resize(labels) }
            option(R.drawable.ic_edit, "Text editing") { editing() }
            option(R.drawable.ic_brush, "Keyboard themes") { themes() }
            if (rules.prose) {
                toggle("English keyboard", prefs.englishEnabled) { enabled ->
                    prefs.englishEnabled = enabled
                    if (!enabled && !my) {
                        my = true
                        layer = Layer.LETTERS
                        shift = Shift.OFF
                    }
                    dismiss()
                }
                if (!languageSwitch) option(R.drawable.ic_globe, "Select keyboard") {
                    dismiss()
                    getSystemService(android.view.inputmethod.InputMethodManager::class.java).showInputMethodPicker()
                }
            }
            if (rules.canInsertText) toggle("Quick Paste", prefs.quickPaste) {
                prefs.set("quickPaste", it)
                quickPaste.watch(it)
            }
            if (rules.canSuggest) {
                toggle("Word suggestions", prefs.suggest) {
                    prefs.set("suggest", it)
                    writing?.clear()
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

    private fun savedText() {
        if (!active || !rules.canInsertText) return
        val epoch = editor.epoch
        lateinit var panel: SavedTextTray
        fun current() = active && tray === panel && editor.epoch == epoch && rules.canInsertText
        panel = showPanel(SavedTextTray(this, VerifiedEdits(editor),
            { current() && editor.usable }, ::dismiss))
        savedTextPanel(panel, recentClips, ::current) { id ->
            closePanel()
            startActivity(Intent(this, SavedTextActivity::class.java).putExtra("edit", id)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    private fun resize(setting: Adjustment) {
        val board = surface ?: return
        clearInteractions()
        val epoch = editor.epoch
        lateinit var controls: Resize
        fun current() = active && editor.epoch == epoch && resizing === controls
        controls = Resize(this, setting, setting.read(prefs), board.limit(setting), { draft ->
            if (current()) {
                if (setting == Adjustment.HEIGHT) board.render(currentLayout(), draft = draft)
                else board.render(currentLayout(), labelPercent = draft)
            }
        }) { draft ->
            if (current()) {
                if (draft != null) setting.save(prefs, draft)
                dismiss()
            }
        }
        resizing = controls
        board.preview(controls)
        controls.refresh()
    }

    private fun confirmClearWords() {
        val confirm = panel("Clear learned words?")
        confirm.message("Remove learned words for all languages? Your shortcuts and recent emoji will be kept.")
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
        val picker = panel("Keyboard themes")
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
        val panel = panel("Text editing")
        val epoch = editor.epoch
        editingPad = EditingPad(panel, board.boardHeight, !rules.sensitive, hasSelection) { command, extend ->
            if (!active || tray !== panel || editor.epoch != epoch || !editor.usable) return@EditingPad false
            if (rules.sensitive && (command.key == 0 || extend)) return@EditingPad false
            if (!hasSelection && command in listOf(EditCommand.CUT, EditCommand.COPY, EditCommand.DESELECT))
                return@EditingPad false
            val sent = editor.edit(command, extend, selectionEnd)
            if (sent) feedback(false)
            sent
        }
    }

    private fun speechPanel(preview: String? = null) {
        if (!active || !rules.assist || listening != null) return
        val view = showPanel(SpeechPanel(this, ::dismiss))
        val draft = if (preview == null) editor.reviewDraft() ?: editor.read(VerifiedEdits.MAX)
            ?.takeIf { it.whole && it.collapsed } else null
        anchored = draft
        var text = ""
        lateinit var voice: BurmeseVoice
        voice = BurmeseVoice(this) { status, playing ->
            if (tray === view && readAloud === voice) view.playback(status, playing, voice.paused)
        }
        readAloud = voice

        var limit = ReadingLimit.DRAFT
        fun display(value: String, source: ReadingLimit, autoplay: Boolean = false) {
            val count = try { source.validate(value) } catch (e: Passage.Problem) {
                voice.stop(if (e.oversized) source.message else e.explanation)
                return
            }
            text = value
            limit = source
            view.show(value, count, limit.units)
            if (autoplay) voice.play(value) else if (view.language == null) voice.preview(value)
        }
        view.bindVoices { choice ->
            if (choice == null) voice.stop() else voice.changeVoice(choice)
            if (text.isNotBlank() && view.language == null) voice.preview(text)
        }
        view.bind(onPaste = {
            var oversized = false
            val pasted = explicitPaste(ReadingLimit.KEYBOARD.bytes) { oversized = true }
            if (pasted == null) {
                voice.stop(if (oversized) ReadingLimit.KEYBOARD.message else "No readable text to paste")
            } else {
                voice.stop()
                display(pasted, ReadingLimit.KEYBOARD)
            }
        }, onPlayPause = {
            if (voice.playing) voice.toggle() else if (text.isNotBlank()) voice.play(text, view.language, limit = limit)
        }, onStop = { voice.stop() }, onSpeed = { voice.speed = it })
        val initial = preview ?: draft?.let { it.left + it.right }.orEmpty()
        if (initial.isNotBlank()) display(initial, ReadingLimit.DRAFT, autoplay = preview != null) else voice.prepare()
    }

    private fun readInBurmese() {
        if (!active || !rules.assist || listening != null) return
        val panel = showPanel(TranslationPanel(this, "Read in Burmese", ::dismiss))
        BurmeseVoice.releaseWarmVoice()
        val text = explicitPaste()
        if (text.isNullOrBlank()) {
            panel.notice("မြန်မာလို ဘာသာပြန်လိုသောစာကို အရင် Copy ကူးပါ။")
            return
        }
        translation = TranslationReview(panel, text, { openScreen(Models::class.java) },
            speak = { if (tray === panel) speechPanel(it) }).also { it.begin() }
    }

    private fun translateDraft() {
        if (!active || !rules.assist || listening != null) return
        session.finish()
        val at = editor.reviewDraft()
        if (at != null && at.collapsed && at.left.isBlank()) {
            clearInteractions()
            showVoiceNotice("ဘာသာပြန်ရန် စာအရင်ရေးပါ။")
            val notice = voiceNotice
            main.postDelayed({
                if (active && voiceNotice === notice) {
                    voiceNotice = null
                    toolbar()
                }
            }, 4000)
            return
        }
        val panel = showPanel(TranslationPanel(this, getString(R.string.translate_title), ::dismiss))
        BurmeseVoice.releaseWarmVoice()
        if (at == null || !at.collapsed) {
            panel.notice("စာမရွေးဘဲ စာအဆုံးတွင် တစ်ချက်တို့ပါ။ စာရိုက်ကွက်က စာအပြည့်အစုံ ဖတ်ခွင့်ပြုရန် လိုပါသည်။")
            return
        }
        anchored = at
        translation = TranslationReview(panel, at.left, { openScreen(Models::class.java) },
            apply = { before, text -> applyReviewed(at, before, text) },
            translator = createTranslator(), canReplace = at.whole).also { it.begin() }
    }

    private fun showVoiceNotice(message: String, setup: Boolean = false) {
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
    }

    private fun proAllowed() = rules.assist && prefs.proEnabled && voiceAllowed()

    private fun proPanel() {
        if (!proAllowed()) return
        session.finish()
        val epoch = editor.epoch
        fun current() = proAllowed() && editor.epoch == epoch && editor.usable
        if (!current()) return
        savedAudio.reader?.releaseReaderResources() ?: BurmeseVoice.releaseWarmVoice()
        val edit = ProEdit(editor, edits, prefs.spacing, ::current)
        if (!current()) return
        if (!edit.available) return showVoiceNotice("စာမရွေးဘဲ တစ်ချက်တို့ပါ။")
        showPanel(ProPanel(this, ::dismiss, edit, editor::draft, ::current))
    }

    private fun dictate() {
        if (!active || !rules.canDictate) return
        session.finish()
        clearInteractions()
        savedAudio.reader?.releaseReaderResources() ?: BurmeseVoice.releaseWarmVoice()
        if (!prefs.keyboardDictation || !canRecord()) {
            return showVoiceNotice(getString(R.string.mic_setup), setup = true)
        }
        val at = editor.readForExplicitEdit(256)
        if (at == null || !at.collapsed || !editor.usable) {
            return showVoiceNotice("စာမရွေးဘဲ တစ်ချက်တို့ပါ။")
        }
        anchored = at
        val controls = VoiceControls(this, ::dismiss, createRecording, surface?.palette ?: panelPalette,
            feedback = { feedback(false) }, problem = { showVoiceNotice(it.substringBefore("။ ")) }) { text ->
            when {
                !voiceAllowed() || text.isBlank() -> dismiss()
                anchored === at && at.matches(editor.readForExplicitEdit(256)) ->
                    applyReviewed(at, 0, Transcript.insertion(at, text, prefs.spacing),
                        automatic = true, dictation = true)
                else -> {
                    listening = null
                    anchored = null
                    speechToolsExpanded = false
                    pendingPhrase = PendingPhrase(text)
                    main.postDelayed(expirePhrase, PendingPhrase.LIFETIME)
                    toolbar()
                }
            }
        }
        listening = controls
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
        if (!canInsert(phrase)) return
        session.finish()
        val here = editor.readForExplicitEdit(256)
        if (here == null || !here.collapsed || !editor.usable) {
            surface?.announceForAccessibility("Place the cursor without selecting text.")
            return
        }
        anchored = here
        applyReviewed(here, 0, Transcript.insertion(here, phrase.text, prefs.spacing), dictation = true)
    }

    private fun applyReviewed(at: Window, before: Int, text: String, automatic: Boolean = false,
        dictation: Boolean = false) {
        val allowed = if (dictation) voiceAllowed() else active && rules.assist
        if (!allowed || anchored !== at) return
        // Consume once before calling the host. Never retry uncertain edits.
        main.removeCallbacks(expirePhrase)
        anchored = null
        pendingPhrase = null
        listening = null
        writing?.clear()
        spaces.clear()
        previousTap = null
        if (!dictation && before > 0) {
            val panel = tray as? TranslationPanel ?: return
            val edit = DraftReplacement(editor, edits, main, at, text) { result ->
                if (tray !== panel) return@DraftReplacement
                replacement = null
                if (result == VerifiedEdits.Result.VERIFIED) {
                    feedback(false)
                    dismiss()
                } else panel.replacementFailed(sent = result != STALE)
            }
            replacement = edit
            return edit.start()
        }
        val result = when {
            !dictation && !at.whole -> edits.apply(at, 0, text, translation = true, recheck = editor::reviewDraft)
            !dictation && at.whole && at.atEnd && !at.matches(editor.draft()) -> STALE
            else -> edits.apply(at, before, text, dictation = dictation, translation = !dictation)
        }
        when (result) {
            VerifiedEdits.Result.VERIFIED -> {
                if (!automatic) feedback(false)
                dismiss()
            }
            else -> {
                if (dictation) return showVoiceNotice(if (result == STALE) "စာပြောင်းသွား၍ မထည့်ပါ။"
                    else "ထည့်ထားသည့်စာကို စစ်ဆေးပါ။")
                tray?.buttons?.removeAllViews()
                tray?.message(if (result == STALE) "The editor changed. No text was sent."
                    else "The editor could not confirm the change. Check your text before trying again.")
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
        session.finish()
        if (!current()) return
        clearInteractions()
        feedback(false)
        val inserted = edits.insertExplicitText(text, ::current)
        if (!current()) return
        if (!inserted) surface?.announceForAccessibility("Couldn’t confirm paste. Check your text.")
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
            speech -> !speechToolsExpanded
            else -> !expandedToolbar && (suggesting || undoAvailable)
        }
        val wide = surface?.wideToolbar == true
        val wideSuggestions = compact && suggesting && wide
        val showUndo = compact && undoAvailable
        val customizable = !speech && pasteHint == null && (!compact || wideSuggestions)
        val shortcuts = if (customizable) toolbarLayout(wide).filter(::allowed) else emptyList()
        val minimal = customizable && !wideSuggestions && shortcuts.isEmpty()
        val width = if (minimal || (compact && !wideSuggestions)) 0f else 1f
        val tools = mutableListOf<Tool>()
        tools += Tool("", "Keyboard tools", width, icon = R.drawable.mboard_mask) { tools() }
        if (paste != null) {
            val epoch = editor.epoch
            tools += Tool("", "Saved Text", 0f, icon = R.drawable.ic_saved_text) { savedText() }
            val preview = quickPaste.preview(recentClips)?.trim()?.previewPrefix(100)?.replace('\n', ' ')?.replace('\r', ' ')
            tools += Tool(preview ?: "Paste", "Quick Paste", icon = R.drawable.ic_clipboard, accent = true, copyTime = paste) {
                pasteCopiedText(paste, epoch)
            }
        } else if (showUndo) {
            val dictation = edits.dictationUndo
            val label = when {
                dictation -> "Undo dictation"
                edits.explicitTextUndo -> "Undo paste"
                edits.translationUndo -> "Undo translation"
                else -> "Undo edit"
            }
            tools += Tool(if (suggesting) "" else label, label, if (suggesting) width else 1f, icon = R.drawable.ic_undo, accent = true) {
                if (dictation) feedback(false)
                undo()
            }
        }
        // Suggestions keep their own Undo and replace the wide pen shortcut.
        val besideSuggestions = if (wideSuggestions) shortcuts.filterNot { it == ToolbarAction.INK }.take(3)
            else emptyList()
        besideSuggestions.firstOrNull()?.let { tools += shortcut(it) }
        if (minimal) tools += Tool("", content = emptyToolbarSpace)
        val showSaved = rules.canInsertText && speech && !compact
        if (showSaved)
            tools += Tool("", "Saved Text", width, icon = R.drawable.ic_saved_text, enabled = voice == null) { savedText() }
        if (compact && voice != null) {
            tools += Tool("", content = voice.preview)
        } else if (compact && pending != null) {
            tools += Tool(getString(R.string.mic_insert), "Insert dictation", enabled = !hasSelection,
                hold = Tool.Hold("Review dictation") { reviewPhrase(pending) }) { insertPhrase(pending) }
        } else if (compact && notice != null) {
            tools += Tool("", content = notice)
        } else if (compact && suggesting) {
            // Keep the strongest match in the center and the literal spelling last.
            val order = when {
                showUndo -> offers.take(2)
                offers.size == 3 -> listOf(offers[1], offers[0], offers[2])
                else -> offers
            }
            val share = if (wideSuggestions) (if (showUndo) 2f else 3f) / order.size else 1f
            for (option in order) {
                tools += Tool(option.title.take(32), option.title, weight = share, calculation = option.kind == Offer.CALC) {
                    if (active && writing?.accept(option, my) == true) {
                        quickPaste.dismiss()
                        lowerIAt = null
                        spaces.clear()
                        previousTap = null
                        autoShift()
                        render()
                    }
                }
            }
        }
        if (pasteHint != null) {
            tools += Tool("", content = pasteHint)
        }
        if (compact && !wideSuggestions) {
            tools += Tool("", "Show toolbar", width, icon = R.drawable.ic_show_toolbar) {
                feedback(false)
                when {
                    speech -> speechToolsExpanded = true
                    pasteHint == null -> {
                        if (paste != null) quickPaste.dismiss()
                        expandedToolbar = true
                        writing?.hideCandidates()
                    }
                }
                toolbar()
            }
        } else if (customizable) {
            val remaining = if (wideSuggestions) besideSuggestions.drop(1)
                else shortcuts
            remaining.mapTo(tools, ::shortcut)
            if (expandedToolbar && undoAvailable) {
                tools += Tool("", "Show Undo", width, icon = R.drawable.ic_chevron) {
                    feedback(false)
                    expandedToolbar = false
                    toolbar()
                }
            }
        } else {
            // Recording leaves out Read Aloud, so Hide can still fit in six slots.
            // When seven would be needed, keep the bookmark and rely on Android Back.
            val showReadAloud = rules.assist && voice == null
            val needsSeven = showSaved && showReadAloud
            if (!wide && (!needsSeven || surface?.fitsSevenTools == true)) {
                tools += Tool("", "Hide keyboard", width, icon = R.drawable.ic_hide_keyboard) {
                    requestHideSelf(0)
                }
            }
            if (showReadAloud) {
                tools += Tool("", "Read Aloud", width, icon = R.drawable.ic_read_aloud) { speechPanel() }
            }
            if (rules.assist) tools += Tool("", getString(R.string.translate_title), width, icon = R.drawable.ic_translate,
                enabled = voice == null, tap = ::translateDraft)
            if (speech) tools += Tool("", "Show dictation", width, icon = R.drawable.ic_chevron) {
                feedback(false)
                speechToolsExpanded = false
                toolbar()
            }
        }
        if (voice != null) {
            tools += Tool("", weight = 0f, content = voice.microphone)
        } else if (proAllowed()) {
            tools += Tool("", "Pro Mode", width, icon = R.drawable.ic_pro_mic,
                hold = Tool.Hold("Burmese dictation", ::dictate), tap = ::proPanel)
        } else {
            val name = when {
                !rules.canDictate -> "Dictation unavailable in this field"
                prefs.keyboardDictation && canRecord() -> "Burmese dictation"
                else -> "Set up dictation"
            }
            tools += Tool("", name, width, icon = R.drawable.ic_toolbar_mic, enabled = rules.canDictate) { dictate() }
        }
        surface?.keepOpaque(speech, recording = voice != null)
        surface?.toolbar(tools)
    }

    override fun accept(key: Key, alternate: String?) {
        if (!active || ink != null || emoji != null || tray != null || resizing != null) return
        expandedToolbar = false
        speechToolsExpanded = false
        when (key.command) {
            Command.TYPE, Command.SPACE, Command.ENTER, Command.DELETE -> quickPaste.dismiss()
            else -> Unit
        }
        // Even if typing returns to exactly the same context, require an explicit Insert.
        if (listening != null) anchored = null
        voiceNotice = null
        if (!editor.usable) {
            editor.finish()
            if (!editor.usable) return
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
                session.finish()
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
                val at = editor.read(96)
                session.align(at)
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
                writing?.clear()
                edits.forget()
                session.finish()
                if (!editor.usable) return
                sendReturn()
                if (layer != Layer.NUMPAD) layer = Layer.LETTERS
                autoShift()
            }
            Command.SPACE, Command.TYPE -> {
                val space = key.command == Command.SPACE
                val value = if (space) " " else alternate ?: key.label
                input(value, key, last, now, alternate == null)
                if (space && layer != Layer.NUMPAD) layer = Layer.LETTERS
                if (shift != Shift.LOCKED) shift = Shift.OFF
                manualLower = false
                autoShift()
            }
        }
        render()
    }

    private fun sendReturn() {
        val id = customAction ?: action
        if (customAction != null || id in IME_ACTION_GO..IME_ACTION_PREVIOUS) {
            runCatching { currentInputConnection?.performEditorAction(id) }
        } else runCatching { sendDownUpKeyEvents(KeyEvent.KEYCODE_ENTER) }
    }

    private fun input(value: String, key: Key, last: Tap?, now: Long, tap: Boolean) {
        edits.forget()
        val at = editor.read(160)
        val preserveCase = lowerIAt != null && lowerIAt == at?.position
        lowerIAt = null
        session.align(at)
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
                if (prefs.doubleSpace && edits.onDelete) {
                    val expanded = editor.read(96)
                    if (expanded != null) spaces.tap(now, Window(expanded.epoch, expanded.position - 1,
                        expanded.left.dropLast(1), expanded.right))
                }
                return
            }
            if (value == " " && prefs.doubleSpace && spaces.tap(now, at)) {
                session.finish()
                edits.apply(at, 1, if (my) "။ " else ". ", backspace = true)
                return
            }
            if (rules.assist && !my && !literal && !preserveCase && prefs.caps != Caps.OFF &&
                rules.capitals != CapitalRequest.NONE && value in listOf(" ", ".", ",", "!", "?", ";", ":") &&
                Typing.pronoun(at)) {
                session.finish()
                edits.apply(at, 1, "I" + value, backspace = true)
                return
            }
            spaced = writing?.insertedGap == true
            if (!spaced && prefs.spacing && Typing.needsSpace(at, value)) {
                session.type(" ")
                spaced = true
            }
        }
        if (manualLower && value == "i" && at != null) lowerIAt = at.position + if (spaced) 2 else 1
        val canRevise = regional == null && tap && !key.holdOnly && at?.collapsed == true && key.choices.isNotEmpty() &&
            (prefs.alternates == 2 || my && prefs.alternates == 1)
        session.type(value, prefs.correctAA && rules.prose, at?.left.orEmpty(), mayReviseWa = canRevise,
            allowDigits = my && layer == Layer.LETTERS && rules.prose && at?.collapsed == true)
        if (canRevise) {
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
        if (!active) return
        session.finish()
        previousTap = null
        spaces.clear()
        if (edits.undo() == VerifiedEdits.Result.VERIFIED) {
            writing?.afterUndo()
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
        session.finish()
        if (listening != null) anchored = null
        clearInteractions(keepSpeech = listening != null || pendingPhrase != null)
        my = destination.my
        session.regional = destination.regional
        if (rules.prose) {
            prefs.data.edit().putBoolean("my", my).putString("regionalKeyboard", regional?.code).apply()
        }
        shift = Shift.OFF
        layer = Layer.LETTERS
        autoShift()
        render()
    }

    override fun moveCursor(steps: Int) {
        if (!active || steps == 0 || ink != null || tray != null || resizing != null) return
        lowerIAt = null
        if (listening != null) anchored = null
        voiceNotice = null
        val epoch = editor.epoch
        session.finish()
        if (!active || editor.epoch != epoch || !editor.usable) return
        writing?.clear()
        spaces.clear()
        edits.forget()
        previousTap = null
        repeat(abs(steps)) {
            if (!active || editor.epoch != epoch || !editor.usable) return
            try {
                sendDownUpKeyEvents(if (steps < 0) KeyEvent.KEYCODE_DPAD_LEFT else KeyEvent.KEYCODE_DPAD_RIGHT)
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

}
