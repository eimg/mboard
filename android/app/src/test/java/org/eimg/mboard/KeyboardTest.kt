package org.eimg.mboard

import android.app.Activity
import com.google.mlkit.vision.digitalink.recognition.Ink
import org.eimg.mboard.handwriting.InkModel
import org.eimg.mboard.handwriting.InkReader
import org.eimg.mboard.handwriting.InkState
import org.eimg.mboard.ui.InkPad
import org.eimg.mboard.ui.InkPanel
import android.content.ClipData
import android.content.ClipboardManager
import android.graphics.Insets
import android.graphics.Rect
import android.inputmethodservice.InputMethodService
import android.net.Uri
import android.text.InputType
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.ExtractedTextRequest
import android.view.inputmethod.InputBinding
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.SurroundingText
import android.widget.EditText
import android.widget.ImageView
import android.widget.TextView
import org.eimg.mboard.editor.WordStore
import org.eimg.mboard.engine.Command
import org.eimg.mboard.engine.Key
import org.eimg.mboard.engine.Offer
import org.eimg.mboard.engine.RegionalLanguage
import org.eimg.mboard.engine.Shortcut
import org.eimg.mboard.engine.VerifiedEdits
import org.eimg.mboard.ui.InlineDraft
import org.eimg.mboard.speech.ReadingLimit
import org.eimg.mboard.ui.Prefs
import org.eimg.mboard.ui.Keys
import org.eimg.mboard.ui.OpeningBarSpace
import org.eimg.mboard.ui.SavedText
import org.eimg.mboard.ui.Snippet
import org.eimg.mboard.ui.Tool
import org.eimg.mboard.ui.ToolbarAction
import org.eimg.mboard.ui.ToolbarEditor
import org.eimg.mboard.ui.Translator
import org.eimg.mboard.translation.Status
import org.eimg.mboard.translation.Translation
import org.eimg.mboard.translation.TranslationJob
import org.eimg.mboard.ui.dp
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.VoiceUpdate
import org.robolectric.Shadows.shadowOf
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

internal fun View.descendants(): Sequence<View> = sequence {
    yield(this@descendants)
    if (this@descendants is ViewGroup) {
        for (i in 0 until childCount) yieldAll(getChildAt(i).descendants())
    }
}

@RunWith(RobolectricTestRunner::class)
class KeyboardTest {
    private val activity by lazy { Robolectric.buildActivity(Activity::class.java).setup().get() }
    private val service by lazy { Robolectric.buildService(Keyboard::class.java).create().get() }
    private val view by lazy { service.onCreateInputView() }
    private val input by lazy { service.onCreateInputMethodInterface() }
    private val prefs by lazy { Prefs(activity) }

    private fun start(type: Int = InputType.TYPE_CLASS_TEXT, text: String = "",
        options: Int? = null, wrap: (InputConnection) -> InputConnection = { it }): EditText {
        val field = EditText(activity)
        activity.setContentView(field)
        field.inputType = type
        field.setText(text)
        field.setSelection(text.length)
        field.requestFocus()
        val info = EditorInfo()
        val ic = wrap(field.onCreateInputConnection(info)!!)
        if (options != null) info.imeOptions = options
        input.bindInput(InputBinding(ic, null, 0, 0))
        input.startInput(ic, info)
        view.visibility = View.VISIBLE
        service.onStartInputView(info, false)
        return field
    }

    private fun tap(vararg keys: String) {
        for (key in keys) {
            val button = view.descendants().firstOrNull {
                it.contentDescription?.toString() == key && it.visibility == View.VISIBLE &&
                    generateSequence(it.parent) { parent -> parent.parent }.filterIsInstance<View>().all { parent -> parent.visibility == View.VISIBLE }
            }
                ?: error("Missing key $key")
            assertTrue(button.performClick())
            if (key.removeSuffix(", Pro online") in listOf("Language Tools", "Refine", "Read Aloud", "Translate", "Voice Instruction", "Suggest Replies")) {
                shadowOf(android.os.Looper.getMainLooper()).idleFor(32, java.util.concurrent.TimeUnit.MILLISECONDS)
            }
        }
    }

    internal class TestInk : InkModel, InkReader {
        var state = InkState.READY
        var listener: ((InkState) -> Unit)? = null
        var downloads = 0
        var readers = 0
        var closed = 0
        val requests = mutableListOf<Int>()
        val results = ArrayDeque<(List<String>?) -> Unit>()
        override fun observe(context: android.content.Context, listener: (InkState) -> Unit) {
            this.listener = listener
            listener(state)
        }
        override fun forget(listener: (InkState) -> Unit) { this.listener = null }
        override fun check(context: android.content.Context) = Unit
        override fun download(context: android.content.Context) {
            downloads++
            listener?.invoke(InkState.DOWNLOADING)
        }
        override fun remove() = Unit
        override fun reader(): InkReader { readers++; return this }
        override fun read(strokes: List<Ink.Stroke>, width: Float, height: Float, result: (List<String>?) -> Unit) {
            assertTrue(width > 0 && height > 0)
            requests.add(strokes.size)
            results.add(result)
        }
        override fun close() { closed++ }
    }

    private fun stroke(cancel: Boolean = false, afterEvent: () -> Unit = {}) {
        layoutKeyboard()
        val pad = view.descendants().filterIsInstance<InkPad>().single()
        val now = android.os.SystemClock.uptimeMillis()
        val end = if (cancel) MotionEvent.ACTION_CANCEL else MotionEvent.ACTION_UP
        for ((i, action) in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE, end).withIndex()) {
            val event = MotionEvent.obtain(now, now + i, action, 28f + i * 4, 36f, 0)
            try { assertTrue(pad.onTouchEvent(event)) } finally { event.recycle() }
            afterEvent()
        }
    }

    // Google Keep's note body sets both AUTO_CORRECT and NO_SUGGESTIONS.
    private val keepNote = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or
        InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or InputType.TYPE_TEXT_FLAG_AUTO_CORRECT or
        InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS

    @Test fun handwritingSerializesRequestsAndCommitsOnlyTheCurrentChoice() {
        val ink = TestInk()
        service.handwritingModel = ink
        prefs.set("suggest", false)
        val field = start(keepNote, text = "ab")
        field.setSelection(1)
        layoutKeyboard()
        assertFalse(view.descendants().any { it.contentDescription == "လက်ရေး" })
        tap("Keyboard tools", "လက်ရေး")
        val clock = shadowOf(android.os.Looper.getMainLooper())
        fun waitForWord() = clock.idleFor(355, java.util.concurrent.TimeUnit.MILLISECONDS)
        stroke(cancel = true)
        waitForWord()
        assertTrue(ink.requests.isEmpty())
        stroke()
        stroke()
        assertTrue(ink.requests.isEmpty())
        waitForWord()
        stroke()
        waitForWord()
        assertEquals(listOf(2), ink.requests)
        ink.results.removeFirst()(listOf("old"))
        assertEquals(listOf(2, 3), ink.requests)
        assertFalse(view.descendants().any { it.contentDescription == "old" })
        ink.results.removeFirst()(listOf("မင်္ဂလာပါ", "ခ", "ဂ"))
        val stale = view.descendants().single { it.contentDescription == "မင်္ဂလာပါ" }
        tap("Undo stroke")
        stale.performClick()
        assertEquals("ab", field.text.toString())
        waitForWord()
        ink.results.removeFirst()(listOf("က"))
        tap("က", "Space")
        stroke()
        waitForWord()
        ink.results.removeFirst()(listOf("Test"))
        tap("Test")
        assertEquals("aက Testb", field.text.toString())
        assertEquals(1, ink.readers)
        tap("Back to keyboard")
        assertEquals(1, ink.closed)
        assertNull(ink.listener)
    }

    @Test
    @org.robolectric.annotation.Config(qualifiers = "w1280dp-h800dp-land-xhdpi")
    fun resizingInkKeepsStrokesAndNewTouchesInOneCoordinateSpace() {
        val pad = InkPad(activity) {}
        fun stroke(x: Int, y: Int) {
            for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                val event = MotionEvent.obtain(0L, 1L, action, activity.dp(x).toFloat(), activity.dp(y).toFloat(), 0)
                try { assertTrue(pad.onTouchEvent(event)) } finally { event.recycle() }
            }
        }
        pad.layout(0, 0, activity.dp(800), activity.dp(240))
        stroke(120, 100)
        stroke(720, 180)
        pad.layout(0, 0, activity.dp(360), activity.dp(160))
        assertEquals(720f, pad.areaWidth, .01f)
        assertEquals(320f, pad.areaHeight, .01f)
        stroke(60, 50)
        val point = pad.strokes.last().pointsInGlobalCoordinates.first()
        assertEquals(120f, point.x, .01f)
        assertEquals(100f, point.y, .01f)
        pad.clear()
        assertEquals(360f, pad.areaWidth, .01f)
        assertEquals(160f, pad.areaHeight, .01f)
    }

    @Test fun handwritingReturnWaitsForInkAndUsesTheEditorAction() {
        val ink = TestInk()
        service.handwritingModel = ink
        val actions = mutableListOf<Int>()
        val keys = mutableListOf<Int>()
        fun open(options: Int): View {
            start(options = options) {
                object : InputConnectionWrapper(it, false) {
                    override fun performEditorAction(actionCode: Int) = actions.add(actionCode)
                    override fun sendKeyEvent(event: KeyEvent): Boolean {
                        if (event.action == KeyEvent.ACTION_DOWN) keys.add(event.keyCode)
                        return true
                    }
                }
            }
            tap("Keyboard tools", "လက်ရေး")
            return view.descendants().filterIsInstance<InkPanel>().single()
        }
        val panel = open(EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_ENTER_ACTION)
        val enter = panel.descendants().single { it.contentDescription == "Return" }
        stroke { assertFalse(enter.isEnabled) }
        enter.performClick()
        assertTrue(keys.isEmpty())
        shadowOf(android.os.Looper.getMainLooper()).idleFor(355, java.util.concurrent.TimeUnit.MILLISECONDS)
        ink.results.removeFirst()(listOf("က"))
        assertFalse(enter.isEnabled)
        tap("က")
        assertTrue(enter.isEnabled)
        tap("Return", "Return")
        assertEquals(listOf(KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_ENTER), keys)
        assertTrue(actions.isEmpty())
        assertTrue(view.descendants().any { it === panel })

        val send = open(EditorInfo.IME_ACTION_SEND).descendants().single { it.contentDescription == "Send" }
        stroke()
        send.performClick()
        assertTrue(actions.isEmpty())
        tap("Clear handwriting", "Send")
        open(EditorInfo.IME_ACTION_SEARCH)
        send.performClick()
        tap("Search")
        assertEquals(listOf(EditorInfo.IME_ACTION_SEND, EditorInfo.IME_ACTION_SEARCH), actions)
        assertEquals(2, keys.size)
    }

    @Test fun handwritingNeverFollowsFocusAndDoesNotStartInRestrictedFields() {
        val ink = TestInk()
        service.handwritingModel = ink
        ToolbarAction.save(prefs, false, listOf(ToolbarAction.INK))
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_AUTO_COMPLETE)
        tap("လက်ရေး")
        stroke()
        shadowOf(android.os.Looper.getMainLooper()).idleFor(355, java.util.concurrent.TimeUnit.MILLISECONDS)
        val password = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        ink.results.removeFirst()(listOf("stale"))
        assertEquals("", field.text.toString())
        assertEquals("", password.text.toString())
        assertEquals(1, ink.closed)
        fun assertNoHandwriting() {
            assertFalse(view.descendants().any { it.contentDescription in listOf("လက်ရေး", "stale") })
            tap("Keyboard tools")
            assertFalse(view.descendants().any { it.contentDescription == "လက်ရေး" })
            tap("Close panel")
        }
        assertNoHandwriting()
        start(InputType.TYPE_CLASS_NUMBER)
        assertNoHandwriting()
        for (variation in listOf(InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS, InputType.TYPE_TEXT_VARIATION_URI,
                InputType.TYPE_TEXT_VARIATION_PERSON_NAME, InputType.TYPE_TEXT_VARIATION_POSTAL_ADDRESS)) {
            start(InputType.TYPE_CLASS_TEXT or variation)
            tap("လက်ရေး", "Back to keyboard")
        }
        start(keepNote, options = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING)
        tap("Keyboard tools", "လက်ရေး", "Back to keyboard")
    }

    @Test fun handwritingDownloadNeedsATapAndCannotReopenADismissedPanel() {
        val ink = TestInk().apply { state = InkState.MISSING }
        service.handwritingModel = ink
        start()
        assertNull(ink.listener)
        layoutKeyboard()
        assertFalse(view.descendants().any { it.contentDescription == "လက်ရေး" })
        tap("Keyboard tools", "လက်ရေး")
        assertEquals(0, ink.downloads)
        val late = checkNotNull(ink.listener)
        view.descendants().filterIsInstance<android.widget.Button>().single { it.text.startsWith("ဒေါင်းလုဒ်လုပ်ရန်") }.performClick()
        assertEquals(1, ink.downloads)
        tap("Back to keyboard")
        late(InkState.READY)
        assertEquals(0, ink.readers)
        assertFalse(view.descendants().any { it is InkPad })
    }

    @Test fun handwritingBackspaceAndClearProtectEditorTextWhileThereIsInk() {
        val ink = TestInk()
        service.handwritingModel = ink
        lateinit var host: ClampingHost
        val field = start(text = "draft") { ClampingHost(it).also { editor -> host = editor } }
        tap("Keyboard tools", "လက်ရေး")
        stroke()
        stroke()
        tap("Backspace")
        val clock = shadowOf(android.os.Looper.getMainLooper())
        clock.idleFor(360, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals(listOf(1), ink.requests)
        tap("Clear handwriting")
        ink.results.removeFirst()(listOf("stale"))
        assertFalse(view.descendants().any { it.contentDescription == "stale" })
        assertEquals("draft", field.text.toString())
        assertEquals(0, host.deletes)
        tap("Backspace")
        assertEquals(2, host.deletes) // One pair of key down and up events.
        val button = view.descendants().single { it.contentDescription == "Backspace" }
        stroke()
        button.isPressed = true
        assertTrue(button.performLongClick())
        assertEquals(2, host.deletes) // Remove the stroke before touching the editor.
        clock.idleFor(160, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertTrue(host.deletes >= 6)
        val cancel = MotionEvent.obtain(0L, 1L, MotionEvent.ACTION_CANCEL, 0f, 0f, 0)
        try { view.descendants().filterIsInstance<InkPanel>().single().dispatchTouchEvent(cancel) }
        finally { cancel.recycle() }
        val released = host.deletes
        clock.idleFor(160, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals(released, host.deletes)
        button.isPressed = true
        button.performLongClick()
        tap("Back to keyboard")
        val dismissed = host.deletes
        clock.idleFor(160, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals(dismissed, host.deletes)
    }

    @Test fun handwritingRetiredButtonsCannotWriteOrStartDownloads() {
        val ink = TestInk()
        service.handwritingModel = ink
        val field = start(text = "draft")
        tap("Keyboard tools", "လက်ရေး")
        val space = view.descendants().filterIsInstance<InkPanel>().single().descendants()
            .single { it.contentDescription == "Space" }
        stroke()
        ink.listener!!(InkState.REMOVING)
        assertEquals(1, ink.closed)
        space.performClick()
        ink.listener!!(InkState.MISSING)
        val download = view.descendants().filterIsInstance<android.widget.Button>()
            .single { it.text.startsWith("ဒေါင်းလုဒ်လုပ်ရန်") }
        tap("Back to keyboard")
        download.performClick()
        assertEquals(0, ink.downloads)
        assertEquals("draft", field.text.toString())
    }

    @Test fun handwritingSecondPointerCannotTriggerSpaceDuringAStroke() {
        service.handwritingModel = TestInk()
        val field = start(text = "draft")
        tap("Keyboard tools", "လက်ရေး")
        layoutKeyboard()
        val pad = view.descendants().filterIsInstance<InkPad>().single()
        val space = view.descendants().filterIsInstance<InkPanel>().single().descendants()
            .single { it.contentDescription == "Space" }
        val coords = arrayOf(pad, space).map { child ->
            val rect = Rect(0, 0, child.width, child.height)
            (view as ViewGroup).offsetDescendantRectToMyCoords(child, rect)
            MotionEvent.PointerCoords().apply { x = rect.exactCenterX(); y = rect.exactCenterY() }
        }.toTypedArray()
        val pointers = Array(2) { i -> MotionEvent.PointerProperties().apply { id = i } }
        val now = android.os.SystemClock.uptimeMillis()
        fun send(action: Int, count: Int) {
            val event = MotionEvent.obtain(now, now, action, count, pointers, coords, 0, 0, 1f, 1f, 0, 0, 0, 0)
            try { assertTrue(view.dispatchTouchEvent(event)) } finally { event.recycle() }
        }
        send(MotionEvent.ACTION_DOWN, 1)
        send(MotionEvent.ACTION_POINTER_DOWN or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT), 2)
        assertFalse(space.isPressed)
        send(MotionEvent.ACTION_POINTER_UP or (1 shl MotionEvent.ACTION_POINTER_INDEX_SHIFT), 2)
        send(MotionEvent.ACTION_UP, 1)
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals("draft", field.text.toString())
        assertEquals(1, pad.strokes.size)
    }

    @Test
    @org.robolectric.annotation.Config(qualifiers = "w1280dp-h800dp-land-mdpi")
    fun handwritingCannotOpenWhenTheHostRefusesToFinishComposition() {
        val ink = TestInk()
        service.handwritingModel = ink
        prefs.set("suggest", false)
        val field = start { base -> object : InputConnectionWrapper(base, false) {
            override fun finishComposingText() = false
        } }
        layoutKeyboard(800, 1280)
        tap("က", "လက်ရေး")
        assertEquals("က", field.text.toString())
        assertNull(ink.listener)
        assertFalse(view.descendants().any { it is InkPad })
    }

    @Test fun handwritingMemoryPressureAndHideDiscardPendingInk() {
        val ink = TestInk()
        service.handwritingModel = ink
        val field = start()
        tap("Keyboard tools", "လက်ရေး")
        stroke()
        val clock = shadowOf(android.os.Looper.getMainLooper())
        clock.idleFor(360, java.util.concurrent.TimeUnit.MILLISECONDS)
        service.onTrimMemory(android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW)
        assertEquals(1, ink.closed)
        assertNull(ink.listener)
        tap("Keyboard tools", "လက်ရေး")
        ink.results.removeFirst()(listOf("stale"))
        assertFalse(view.descendants().any { it.contentDescription == "stale" })
        stroke()
        service.onWindowHidden()
        clock.idleFor(360, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals(2, ink.closed)
        assertNull(ink.listener)
        assertEquals(listOf(1), ink.requests)
        assertEquals("", field.text.toString())
    }

    @Test fun newFieldRestoresLettersButRemembersNumpadDigits() {
        val first = start()
        tap("Symbols", "Show numpad", "Use Myanmar digits", "၁")
        service.switchLanguage()
        tap("၂")
        service.onFinishInputView(true)
        val second = start()
        tap("က", "Symbols", "Show numpad", "၃", "Use English digits", "4")
        assertEquals("၁၂", first.text.toString())
        assertEquals("က၃4", second.text.toString())
    }

    @Test fun savedTextDraftKeepsCompositionAndCommandsOutOfHost() {
        val field = start(text = "host")
        layoutKeyboard()
        val typingHeight = view.height
        tap("Saved Text", "Add text", "ေ", "က")
        layoutKeyboard()
        val draft = view.descendants().filterIsInstance<InlineDraft>().single()
        assertTrue(view.height > typingHeight)
        val bodyHeight = draft.body.height
        assertTrue(bodyHeight >= service.dp(40))
        tap("Hide keyboard")
        layoutKeyboard()
        assertTrue(draft.body.height > bodyHeight)
        draft.body.performClick()
        assertEquals("ကေ", draft.body.text.toString())
        draft.title.performClick()
        tap("က", "Save")
        val item = SavedText(activity).load()!!.single()
        assertEquals("က", item.title)
        assertEquals("ကေ", item.text)
        view.descendants().single { it.contentDescription?.startsWith("က, ") == true }.performLongClick()
        tap("Edit", "Delete", "Cancel")
        assertEquals(item, SavedText(activity).load()!!.single())
        assertEquals("host", field.text.toString())
        tap("က, ကေ")
        assertEquals("hostကေ", field.text.toString())
    }

    @Test fun savedTextDraftRejectsTheEntireKeyAndOversizedPaste() {
        val host = start(text = "host")
        tap("Saved Text", "Add text")
        val draft = view.descendants().filterIsInstance<InlineDraft>().single()
        val original = "ကျောင်း".repeat(584) + "English"
        draft.body.setText(original)
        draft.body.setSelection(original.length)
        tap("က") // Automatic space would fit, but the whole key would not.
        assertEquals(original, draft.result.text)
        assertEquals(4095, draft.body.selectionStart)
        val clipboard = activity.getSystemService(ClipboardManager::class.java)
        clipboard.setPrimaryClip(ClipData.newPlainText("text", "ကျောင်း".repeat(600)))
        draft.body.setSelection(7, 14)
        draft.body.onTextContextMenuItem(android.R.id.paste)
        assertEquals(7, draft.body.selectionStart)
        assertEquals(14, draft.body.selectionEnd)
        assertEquals(original, draft.result.text)
        clipboard.setPrimaryClip(ClipData.newPlainText("text", "သင်္ကြန်"))
        draft.body.onTextContextMenuItem(android.R.id.paste)
        assertEquals(original.replaceRange(7, 14, "သင်္ကြန်"), draft.result.text)
        assertEquals("host", host.text.toString())
    }

    @Test fun previewDraftCountsBurmeseAcrossTheCaretAndRejectsExcessBytes() {
        for (limit in listOf(ReadingLimit.KEYBOARD, ReadingLimit.PRO)) {
            val full = "မြန်မာ".repeat(limit.units / 2 - 1) + "ကခ"
            assertEquals(limit.units, limit.validate(full))
            val draft = InlineDraft(activity, Snippet(full), "Preview", limit, {}, {}, {})
            val body = draft.body
            assertTrue(draft.descendants().filterIsInstance<TextView>().any { " / " in it.text })
            body.text.insert(body.length() - 1, "ိ")
            val expected = full.dropLast(1) + "ိခ"
            assertEquals(expected, draft.result.text)
            body.text.insert(0, "က")
            assertEquals(expected, draft.result.text)
            body.text.replace(0, 6, "မြန်မာစာ")
            assertEquals(expected, draft.result.text)
            val stack = "က" + "ု".repeat(9)
            val exact = stack.repeat(limit.bytes / 30) + "x".repeat(limit.bytes % 30)
            body.text.replace(0, body.length(), exact)
            body.text.append("x")
            assertEquals(exact, draft.result.text)
            body.text.clear()
            assertEquals("", draft.result.text)
        }
    }

    @Test fun savedTextDraftRejectsStaleSavesAndLateActionsAfterRestart() {
        val original = Snippet("original")
        val store = SavedText(activity)
        assertTrue(store.save(emptyList(), listOf(original)))
        val host = start(text = "unchanged")
        tap("Saved Text")
        view.descendants().single { it.contentDescription == "original" }.performLongClick()
        tap("Edit", "က")
        val changed = listOf(original.copy(text = "another writer"))
        assertTrue(store.save(listOf(original), changed))
        val save = view.descendants().single { it.contentDescription == "Save" }
        save.performClick()
        assertEquals(changed, store.load())
        val local = view.descendants().filterIsInstance<InlineDraft>().single().result.text
        tap("Keyboard tools", "Copy text")
        val clip = activity.getSystemService(ClipboardManager::class.java).primaryClip!!
        assertEquals(local, clip.getItemAt(0).text.toString())
        assertTrue(clip.description.extras.getBoolean("android.content.extra.IS_SENSITIVE"))
        val next = start(text = "other")
        save.performClick()
        assertEquals("unchanged", host.text.toString())
        assertEquals("other", next.text.toString())
        assertEquals(changed, store.load())
    }

    @Test fun savedTextDraftOwnsDictationUntilTheFieldChanges() {
        val callbacks = voice()
        val host = start(text = "untouched")
        tap("Saved Text", "Add text", "Burmese dictation", "Finish dictation")
        callbacks.single()(VoiceUpdate.Result("ရန်ကုန်"))
        val draft = view.descendants().filterIsInstance<InlineDraft>().single()
        assertEquals("ရန်ကုန်", draft.body.text.toString())
        tap("Burmese dictation")
        draft.title.performClick()
        callbacks.last()(VoiceUpdate.Result("late"))
        assertEquals("", draft.title.text.toString())
        tap("Cancel")
        assertEquals("untouched", host.text.toString())
        assertTrue(SavedText(activity).load()!!.isEmpty())
    }

    @Test fun savedTextTranslationReturnsToBodyAndBackNeverInserts() {
        service.createTranslator = {
            Translator { _, _, _, report ->
                report(Status.Result(Translation("Thank you.", false, false)))
                TranslationJob()
            }
        }
        val item = Snippet("ကျေးဇူးတင်ပါတယ်။", "Greeting")
        val store = SavedText(activity)
        assertTrue(store.save(emptyList(), listOf(item)))
        val field = start(text = "unrelated")
        tap("Saved Text")
        view.descendants().single { it.contentDescription?.startsWith("Greeting, ") == true }.performLongClick()
        tap("Edit")
        val draft = view.descendants().filterIsInstance<InlineDraft>().single()
        draft.body.setSelection(2)
        tap("Language Tools")
        translate()
        tap("Apply changes")
        assertEquals("Thank you.", draft.body.text.toString())
        assertEquals(item.title, draft.title.text.toString())
        fun back() = service.onKeyDown(KeyEvent.KEYCODE_BACK, KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_BACK))
        assertTrue(back())
        assertFalse(draft.typing)
        assertTrue(back())
        assertEquals(listOf(item), store.load())
        assertEquals("unrelated", field.text.toString())
    }

    @Test fun workspaceManualDraftPreservesSourceUntilApply() {
        val host = start(text = "start")
        tap("Language Tools")
        fun edit() {
            assertTrue(view.descendants().filterIsInstance<TextView>().first { it.text.toString() == "start" }.performClick())
            tap("က", "Apply")
            assertEquals("start", host.text.toString())
        }
        edit()
        tap("Undo")
        edit()
        tap("Apply changes")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(100, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals("start က", host.text.toString())
    }

    @Test fun workspaceManualDraftCannotReplaceChangedHost() {
        val host = start(text = "start")
        tap("Language Tools")
        view.descendants().filterIsInstance<TextView>().first { it.text.toString() == "start" }.performClick()
        tap("က")
        host.setText("other")
        host.setSelection(5)
        tap("Apply")
        assertFalse(view.descendants().any { it.contentDescription == "Apply changes" && it.isEnabled })
        assertEquals("other", host.text.toString())
    }

    @Test fun savedTextPreservesWhitespaceAndCannotFollowTheUserIntoAnotherField() {
        val store = SavedText(activity)
        val item = Snippet("  မင်္ဂလာပါ\nHello 👋  ", "Reply")
        val pinned = Snippet("second", pinned = true)
        assertTrue(store.save(emptyList(), listOf(item, pinned)))
        assertEquals(listOf(pinned, item), store.load())
        assertFalse(store.save(emptyList(), listOf(item)))
        assertFalse(store.save(listOf(pinned, item), listOf(Snippet("   "))))
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE, text = "ab")
        field.setSelection(1)
        tap("Saved Text")
        val card = view.descendants().single { it.contentDescription?.startsWith("Reply, ") == true }
        card.performClick()
        card.performClick()
        assertEquals("a" + item.text.repeat(2) + "b", field.text.toString())
        val undo = view.descendants().single { it.contentDescription == "Undo saved text" } as ImageView
        assertNotNull(undo.drawable)
        assertEquals(View.VISIBLE, undo.visibility)
        tap("Undo saved text")
        assertEquals("a" + item.text + "b", field.text.toString())
        assertEquals(View.GONE, undo.visibility)
        field.setSelection(0, 1)
        card.performClick()
        assertEquals(item.text.repeat(2) + "b", field.text.toString())
        tap("Undo saved text")
        assertEquals("a" + item.text + "b", field.text.toString())
        card.performClick()
        field.setSelection(0)
        service.onUpdateSelection(1, 1, 0, 0, -1, -1)
        assertEquals(View.GONE, undo.visibility)
        undo.performClick()
        assertEquals("a" + item.text.repeat(2) + "b", field.text.toString())
        val password = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        card.performClick()
        assertEquals("", password.text.toString())
        tap("Keyboard tools")
        assertFalse(view.descendants().any { it.contentDescription == "Saved Text" })
    }

    @Test fun savedTextStaysVisibleWithHistoryAndRevealsTheNewCard() {
        historyClipboard()
        prefs.set(Prefs.HISTORY, true)
        val store = SavedText(activity)
        val field = start()
        repeat(10) { copyText("Copy $it") }
        tap("Saved Text")
        val scroll = view.descendants().filterIsInstance<org.eimg.mboard.ui.SavedTextTray>().single().scroll
        fun card(name: String) = view.descendants().single { it.contentDescription == name && it.isLongClickable }
        fun visible(row: View): Boolean {
            val rect = Rect()
            row.getDrawingRect(rect)
            scroll.offsetDescendantRectToMyCoords(row, rect)
            return rect.top >= scroll.scrollY && rect.bottom <= scroll.scrollY + scroll.height
        }
        val library = List(12) { Snippet("Saved $it", pinned = it == 0) }
        // A different writer adds items while this panel is already open.
        assertTrue(store.save(emptyList(), library))
        layoutKeyboard()
        assertTrue(visible(card("Pinned, Saved 0")))
        assertEquals(card("Copy 8").top, card("Copy 9").top)
        assertTrue(card("Copy 9").right < card("Copy 8").left)
        assertFalse("Copy 0" in historyRows())
        pressPanel("Show all (10)")
        layoutKeyboard()
        assertTrue("Copy 0" in historyRows())
        pressPanel("Show less")
        layoutKeyboard()
        assertTrue(visible(card("Copy 9")))
        card("Copy 9").performLongClick()
        layoutKeyboard()
        pressPanel("Save")
        layoutKeyboard()
        assertEquals("Copy 9", store.load()!!.last().text)
        assertTrue(visible(card("Copy 9")))
        card("Copy 9").performClick()
        assertEquals("Copy 9", field.text.toString())
        val stale = card("Copy 9")
        assertTrue(store.save(store.load()!!, library))
        assertFalse(view.descendants().any { it.contentDescription == "Copy 9" })
        stale.performClick()
        assertEquals("Copy 9", field.text.toString())
    }

    @Test fun savedTextUndoInUrlChecksTheEditorAgainBeforeChangingText() {
        assertTrue(SavedText(activity).save(emptyList(), listOf(Snippet("example.org", "Link"))))
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI, text = "https://")
        tap("Saved Text")
        val card = view.descendants().single { it.contentDescription?.startsWith("Link, ") == true }
        card.performClick()
        assertEquals("https://example.org", field.text.toString())
        tap("Undo saved text")
        assertEquals("https://", field.text.toString())
        card.performClick()
        field.setText("https://example.net")
        field.setSelection(field.length())
        tap("Undo saved text")
        assertEquals("https://example.net", field.text.toString())
    }

    @Test fun explicitPasteRequiresReviewAndDoesNotChangeTheHost() {
        prefs.set(Prefs.HISTORY, false)
        val field = start(text = "sample")
        val clipboard = activity.getSystemService(android.content.ClipboardManager::class.java)
        clipboard.setPrimaryClip(android.content.ClipData.newPlainText("test", "hello"))
        tap("Keyboard tools", "Saved Text")
        fun press(text: String) = view.descendants().filterIsInstance<TextView>().single { it.text == text }.performClick()
        val tray = view.descendants().filterIsInstance<org.eimg.mboard.ui.SavedTextTray>().single()
        val guidance = tray.body.descendants().filterIsInstance<TextView>().single {
            it.accessibilityLiveRegion == View.ACCESSIBILITY_LIVE_REGION_POLITE
        }.text
        assertTrue(guidance.isNotBlank())
        fun hasGuidance() = tray.body.descendants().any { it is TextView && it.text == guidance }
        tap("Paste to save")
        assertFalse(hasGuidance())
        assertEquals(emptyList<Snippet>(), SavedText(activity).load())
        press("Edit")
        tap("က", "Cancel")
        assertTrue(SavedText(activity).load()!!.isEmpty())
        tap("Paste to save")
        press("Save")
        assertEquals("hello", SavedText(activity).load()!!.single().text)
        assertFalse(hasGuidance())
        assertEquals("sample", field.text.toString())
        assertEquals("hello", clipboard.primaryClip!!.getItemAt(0).text)
    }

    @Test fun resizePreviewsWithoutTypingAndCancelRestoresTheKeyboard() {
        prefs.heightPercent = 75
        val field = start()
        val board = view as Keys
        val original = board.boardHeight
        fun press(text: String) = view.descendants().filterIsInstance<android.widget.Button>()
            .single { it.text == text }.performClick()
        tap("Keyboard tools", "Resize keyboard")
        press("Reset")
        assertTrue(board.boardHeight > original)
        assertEquals(75, prefs.heightPercent)
        val oldDone = view.descendants().filterIsInstance<android.widget.Button>().single { it.text == "Done" }
        press("Cancel")
        assertEquals(original, board.boardHeight)
        tap("Keyboard tools", "Resize keyboard")
        oldDone.performClick()
        assertEquals(75, prefs.heightPercent)
        assertEquals(1, view.descendants().filterIsInstance<android.widget.SeekBar>().count())
        press("Reset")
        press("Done")
        assertEquals(100, prefs.heightPercent)
        assertTrue(board.boardHeight > original)
        assertEquals("", field.text.toString())
    }

    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @org.robolectric.annotation.Config(qualifiers = "w360dp-h760dp-xhdpi")
    @Test fun dockedPositionMovesTheTouchTargetsAndLeavesFloatingIndependent() {
        val field = start()
        val board = view as Keys
        fun press(text: String) = view.descendants().filterIsInstance<android.widget.Button>()
            .single { it.text == text }.performClick()
        fun resize() {
            tap("Keyboard tools", "Resize keyboard")
            layoutKeyboard()
        }
        layoutKeyboard()
        val height = board.height
        val body = board.getChildAt(0)
        resize()
        // The IME may measure again at exactly the previous height. This must
        // leave Lift available even though that pass has no unused space.
        board.measure(View.MeasureSpec.makeMeasureSpec(board.width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.AT_MOST))
        board.layout(0, 0, board.measuredWidth, board.measuredHeight)
        press("Lift")
        assertTrue(view.descendants().filterIsInstance<android.widget.SeekBar>().single().isEnabled)
        press("Width")
        val slider = view.descendants().filterIsInstance<android.widget.SeekBar>().single()
        assertTrue(slider.onKeyDown(KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_LEFT)))
        layoutKeyboard()
        assertTrue(body.width < board.width)
        val x = body.width / 2
        val y = body.bottom - service.dp(20)
        touchKeyboard(MotionEvent.ACTION_DOWN, x, y)
        touchKeyboard(MotionEvent.ACTION_MOVE, x + service.dp(40), y - service.dp(30))
        touchKeyboard(MotionEvent.ACTION_UP, x + service.dp(40), y - service.dp(30))
        layoutKeyboard()
        assertEquals(board.width, body.right)
        assertEquals(height + service.dp(30), board.height)
        assertEquals(height, body.height)
        assertEquals(0, prefs.position(board.landscape).lift)
        press("Done")
        layoutKeyboard()
        assertEquals(30, prefs.position(board.landscape).lift)
        assertEquals(0, prefs.position(!board.landscape).lift)
        assertEquals(board.width, body.right)
        assertEquals(height + service.dp(30), board.height)
        val typingWidth = body.width
        service.handwritingModel = TestInk()
        tap("Keyboard tools", "လက်ရေး")
        layoutKeyboard()
        assertEquals(board.width, body.width)
        tap("Back to keyboard")
        layoutKeyboard()
        assertEquals(typingWidth, body.width)
        assertEquals(board.width, body.right)
        tap("Keyboard tools", "Floating keyboard")
        layoutKeyboard()
        assertTrue(board.floating!!.card.width > 0)
        tap("Dock keyboard")
        layoutKeyboard()
        assertEquals(height + service.dp(30), board.height)
        resize()
        press("Reset")
        layoutKeyboard()
        assertEquals(height, board.height)
        assertEquals(board.width, body.width)
        press("Cancel")
        layoutKeyboard()
        assertEquals(height + service.dp(30), board.height)
        assertEquals("", field.text.toString())
    }

    private fun layoutKeyboard(w: Int = 360, h: Int = 760) {
        view.requestLayout()
        val width = View.MeasureSpec.makeMeasureSpec(service.dp(w), View.MeasureSpec.EXACTLY)
        // An intermediate measure without system bars must not interrupt a drag.
        for (height in listOf(h + 24, h)) {
            view.measure(width, View.MeasureSpec.makeMeasureSpec(service.dp(height), View.MeasureSpec.AT_MOST))
        }
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
    }

    private fun touchKeyboard(action: Int, x: Int, y: Int) {
        val event = MotionEvent.obtain(0L, 1L, action, x.toFloat(), y.toFloat(), 0)
        try {
            assertTrue(view.dispatchTouchEvent(event))
        } finally {
            event.recycle()
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun heldDeleteStopsWhenSelectionIsTooLargeToCopy() {
        lateinit var host: ClampingHost
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE,
            text = "x".repeat(VerifiedEdits.MAX + 1)) { ClampingHost(it).also { ic -> host = ic } }
        field.setSelection(0, field.length())
        service.accept(Key("Delete", command = Command.DELETE), null, repeating = true)
        assertEquals(0, host.deletes)
    }

    @Test fun heldDeleteStopsAtANewSelection() = heldDelete(reportSelection = true)

    @Test fun heldDeleteChecksForASelectionBeforeTheHostCallback() = heldDelete(reportSelection = false)

    @Test @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun heldDeleteInTheEmojiGridAlsoStopsAtASelection() = heldDelete(reportSelection = false, grid = true)

    @Test fun heldDeleteStopsAtAPrivateSelectionWithoutReadingText() =
        heldDelete(reportSelection = true, privateField = true)

    @Test fun heldDeleteFromHandwritingStopsBeforeErasingSelectedText() {
        service.handwritingModel = TestInk()
        lateinit var host: ClampingHost
        val field = start(text = "draft") { ClampingHost(it).also { editor -> host = editor } }
        tap("Keyboard tools", "လက်ရေး")
        val button = view.descendants().single { it.contentDescription == "Backspace" }
        button.isPressed = true
        assertTrue(button.performLongClick())
        assertEquals(2, host.deletes)
        field.setSelection(0, 4)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(80, java.util.concurrent.TimeUnit.MILLISECONDS)
        field.setSelection(5)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(80, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals(2, host.deletes)
        button.isPressed = false
        tap("Backspace")
        assertEquals(4, host.deletes)
    }

    private fun heldDelete(reportSelection: Boolean, grid: Boolean = false, privateField: Boolean = false) {
        val options = if (privateField) EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING else null
        val field = start(text = "Keep all text here", options = options) { base -> object : InputConnectionWrapper(base, false) {
            override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): android.view.inputmethod.SurroundingText? {
                assertFalse(privateField)
                return super.getSurroundingText(beforeLength, afterLength, flags)
            }
            override fun getExtractedText(request: ExtractedTextRequest?, flags: Int): android.view.inputmethod.ExtractedText? {
                assertFalse(privateField)
                return super.getExtractedText(request, flags)
            }
            override fun sendKeyEvent(event: KeyEvent): Boolean {
                if (event.keyCode != KeyEvent.KEYCODE_DEL) return super.sendKeyEvent(event)
                if (event.action != KeyEvent.ACTION_DOWN) return true
                return if (getSelectedText(0).isNullOrEmpty()) deleteSurroundingText(1, 0) else commitText("", 1)
            }
        } }
        activity.addContentView(view, ViewGroup.LayoutParams(-1, -2))
        layoutKeyboard()
        val main = shadowOf(android.os.Looper.getMainLooper())
        main.idle()
        if (grid) {
            service.openEmoji()
            awaitSuggestion("Search emoji")
            main.idleFor(500, java.util.concurrent.TimeUnit.MILLISECONDS) // finish presenting the grid before holding
        }
        val key = view.descendants().single { it.isShown && it.contentDescription == "Delete" }
        fun touch(action: Int) {
            val event = MotionEvent.obtain(0L, 1L, action, key.width / 2f, key.height / 2f, 0)
            try { assertTrue(key.dispatchTouchEvent(event)) } finally { event.recycle() }
        }

        touch(MotionEvent.ACTION_DOWN)
        main.idle()
        val first = field.length()
        assertEquals("Keep all text her", field.text.toString())
        main.idleFor(prefs.hold + 130, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertTrue("Repeats in the original field", field.length() < first)
        val before = field.text.toString()
        field.setSelection(0, 8)
        if (reportSelection) service.onUpdateSelection(before.length, before.length, 0, 8, -1, -1)
        main.idleFor(280, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals(before, field.text.toString())
        assertEquals(0, field.selectionStart)
        assertEquals(8, field.selectionEnd)
        touch(MotionEvent.ACTION_UP)

        // Explicit user deletion of the new selection still works.
        assertTrue(key.performClick())
        main.idle()
        assertEquals(before.drop(8), field.text.toString())
    }

    @Test fun damagedLayoutSettingsKeepTypingAndValidPreferencesAvailable() {
        prefs.heightPercent = 115
        prefs.data.edit().putInt("regionalKeyboard", 7).putString("theme", "broken")
            .putBoolean("recents", true).putString("portraitLift", "bad")
            .putFloat("burmeseLabelPercent", 100f).putString("hapticPercent", "bad").apply()
        val field = start()
        layoutKeyboard()
        tap("က")
        assertEquals("က", field.text.toString())
        assertEquals(115, prefs.heightPercent)
        assertEquals(0, prefs.theme)
        assertTrue(prefs.recentEmoji.isEmpty())
        assertEquals(100, prefs.labelPercent(true))
        assertNull(prefs.hapticPercent)
    }

    @Test fun damagedFloatingCoordinatesStayOnScreenAfterRotation() {
        prefs.floating = true
        prefs.data.edit().putFloat("floatX", Float.NaN).putFloat("floatY", Float.POSITIVE_INFINITY).apply()
        val field = start()
        layoutKeyboard()
        val card = (view as Keys).floating!!.card
        assertTrue(card.left >= 0 && card.top >= 0 && card.right <= view.width && card.bottom <= view.height)
        prefs.data.edit().putString("floatX", "0.5").putString("floatWidth", "bad").apply()
        layoutKeyboard(760, 360)
        assertTrue(card.left >= 0 && card.top >= 0 && card.right <= view.width && card.bottom <= view.height)
        tap("က")
        assertEquals("က", field.text.toString())
    }

    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @Test fun floatingDragResizeRotationAndDockPreserveTheTwoSizes() {
        prefs.heightPercent = 120
        prefs.set("emojiRow", true)
        // The first drag should cross the minimum typing height for Emoji Row.
        prefs.set("floatHeight", 276)
        val field = start()
        val board = view as Keys
        val original = board.boardHeight
        fun frame() = Rect().also { board.floating!!.card.getHitRect(it) }
        fun drag(x: Int, y: Int, dx: Int, dy: Int, cancel: Boolean = false) {
            touchKeyboard(MotionEvent.ACTION_DOWN, x, y)
            touchKeyboard(MotionEvent.ACTION_MOVE, x + dx, y + dy)
            layoutKeyboard()
            assertEquals(.85f, board.floating!!.card.alpha)
            touchKeyboard(if (cancel) MotionEvent.ACTION_CANCEL else MotionEvent.ACTION_UP, x + dx, y + dy)
            layoutKeyboard()
        }
        tap("Keyboard tools", "Floating keyboard")
        layoutKeyboard()
        assertTrue(prefs.floating)
        val emojiRow = view.descendants().filterIsInstance<org.eimg.mboard.ui.EmojiRow>().single()
        assertEquals(View.VISIBLE, emojiRow.visibility)
        val first = frame()
        val grips = board.floating!!.systemGestureExclusionRects
        assertEquals(4, grips.size)
        assertTrue(grips.any { it.contains(first.left, first.top) })
        assertFalse(grips.any { it.contains(first.left, first.centerY()) })
        val handle = first.bottom - service.dp(19)
        drag(first.centerX(), handle, 0, -service.dp(150), cancel = true)
        assertEquals(first, frame())
        assertTrue(board.floating!!.systemGestureExclusionRects.isEmpty())
        drag(first.centerX(), handle, 0, -service.dp(150))
        val moved = frame()
        assertEquals(first.top - service.dp(150), moved.top)
        tap("Keyboard tools", "Resize keyboard")
        layoutKeyboard()
        drag(moved.left + service.dp(8), moved.top + service.dp(8), service.dp(24), service.dp(16))
        val resized = frame()
        assertEquals(moved.width() - service.dp(24), resized.width())
        assertEquals(moved.height() - service.dp(16), resized.height())
        assertEquals(View.GONE, emojiRow.visibility)
        assertTrue(prefs.emojiRow)
        val insets = InputMethodService.Insets()
        board.floating!!.computeInsets(insets)
        assertEquals(InputMethodService.Insets.TOUCHABLE_INSETS_REGION, insets.touchableInsets)
        assertEquals(resized, insets.touchableRegion.bounds)
        assertEquals(view.height, insets.contentTopInsets)
        assertEquals(view.height, insets.visibleTopInsets)
        layoutKeyboard(720, 240)
        assertTrue(Rect(0, 0, board.width, board.height).contains(frame()))
        layoutKeyboard()
        assertEquals(resized, frame())
        tap("Dock keyboard")
        assertFalse(prefs.floating)
        assertEquals(original, board.boardHeight)
        tap("Keyboard tools", "Floating keyboard")
        layoutKeyboard()
        assertEquals(resized, frame())
        drag(resized.centerX(), resized.bottom - service.dp(19), 0, view.height - resized.bottom + service.dp(18))
        assertNull(board.floating)
        assertEquals(120, prefs.heightPercent)
        assertEquals(original, board.boardHeight)
        assertEquals("", field.text.toString())
    }

    private fun checkAccentIcon(name: String) {
        val control = view.descendants().single { it.contentDescription == name }
        val toolbar = control.parent as ViewGroup
        assertEquals("Keyboard tools", toolbar.getChildAt(0).contentDescription)
        val icon = if (control is ImageView) control else {
            assertTrue(control.descendants().filterIsInstance<TextView>().any { it.text.isNotBlank() })
            control.descendants().filterIsInstance<ImageView>().single()
        }
        assertNotNull(icon.drawable)
        val accent = android.graphics.PorterDuffColorFilter((view as Keys).palette.accent, android.graphics.PorterDuff.Mode.SRC_ATOP)
        assertEquals(accent, icon.colorFilter)
        val background = control.background as android.graphics.drawable.RippleDrawable
        assertEquals(1, background.numberOfLayers)
        assertNotNull(background.findDrawableByLayerId(android.R.id.mask))
    }

    @Test fun inputViewWaitsForTheFieldButLiveReplacementIsReadyImmediately() {
        val original = view as Keys
        assertFalse(original.descendants().any { it is org.eimg.mboard.ui.KeyCap })
        val field = start(InputType.TYPE_CLASS_NUMBER)
        val digit = original.descendants().single { it.contentDescription == "1" }
        val replacement = service.onCreateInputView() as Keys
        digit.performClick()
        assertEquals("", field.text.toString())
        assertTrue(replacement.descendants().single { it.contentDescription == "1" }.performClick())
        assertEquals("1", field.text.toString())
    }

    @Test fun keyboardHandoffReservesOnlyTheMissingBarSpace() {
        fun portrait() = OpeningBarSpace().apply { assertTrue(bind(0, 1080, 800, 480)) }
        val first = portrait()
        for (bottom in listOf(132, 48, 0, 48, 132)) {
            assertTrue(first.bind(0, 1080, 800, 480))
            first.update(bottom)
            assertEquals(132, bottom + first.extra)
        }
        first.settle(132)
        val returning = portrait()
        returning.update(48)
        assertEquals(84, returning.extra)
        assertFalse(first.bind(0, 2400, 360, 480))
        val rotated = OpeningBarSpace()
        assertTrue(rotated.bind(0, 2400, 360, 480))
        rotated.update(48)
        assertEquals(0, rotated.extra)
        returning.settle(48)
        val changedMode = portrait()
        changedMode.update(48)
        assertEquals(0, changedMode.extra)
    }

    @Test fun bottomRowAndPanelsReserveTheFullImeBarOnce() {
        start()
        val board = view as Keys
        val typingHeight = board.boardHeight
        fun checkLayout(navigation: Int, caption: Int, expected: Int) {
            val insets = WindowInsets.Builder()
                .setInsets(WindowInsets.Type.navigationBars(), Insets.of(0, 0, 0, navigation))
                .setInsets(WindowInsets.Type.captionBar(), Insets.of(0, 0, 0, caption))
                .setInsets(WindowInsets.Type.statusBars(), Insets.of(0, 80, 0, 0))
                .setInsets(WindowInsets.Type.ime(), Insets.of(0, 0, 0, 600))
                .build()
            board.dispatchApplyWindowInsets(insets)
            board.measure(View.MeasureSpec.makeMeasureSpec(720, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(1600, View.MeasureSpec.AT_MOST))
            board.layout(0, 0, board.measuredWidth, board.measuredHeight)
            assertEquals(typingHeight + expected, board.height)
            assertEquals(typingHeight, board.getChildAt(board.childCount - 1).bottom)
        }
        checkLayout(0, 0, 0)
        checkLayout(0, 96, 96)
        checkLayout(48, 96, 96)
        tap("Keyboard tools")
        checkLayout(48, 96, 96)
        checkLayout(96, 0, 96)
        tap("Close panel")
        checkLayout(48, 0, 48)
        checkLayout(0, 0, 0)
    }

    @Test fun editingCommandsFollowTheActiveSelectionAndNeverRetryRejectedActions() {
        val events = mutableListOf<KeyEvent>()
        val requests = mutableListOf<Int>()
        val field = start(text = "test") { ic ->
            object : InputConnectionWrapper(ic, false) {
                override fun sendKeyEvent(event: KeyEvent): Boolean {
                    events.add(KeyEvent(event))
                    return true
                }
                override fun performContextMenuAction(id: Int): Boolean {
                    requests.add(id)
                    return id != android.R.id.paste
                }
            }
        }
        tap("Keyboard tools", "Text editing")
        val cut = view.descendants().single { it.contentDescription == "Cut" }
        assertFalse(cut.isEnabled)
        tap("Select", "Previous word")
        assertEquals(listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP, KeyEvent.ACTION_UP),
            events.map { it.action })
        assertEquals(KeyEvent.KEYCODE_SHIFT_LEFT, events.first().keyCode)
        assertEquals(KeyEvent.KEYCODE_SHIFT_LEFT, events.last().keyCode)
        assertTrue(events.subList(1, 3).all { it.isShiftPressed && it.isCtrlPressed && it.keyCode == KeyEvent.KEYCODE_DPAD_LEFT })
        service.onUpdateSelection(4, 4, 4, 0, -1, -1)
        assertTrue(cut.isEnabled)
        tap("Deselect")
        assertEquals(0, field.selectionStart)
        assertEquals(0, field.selectionEnd)
        service.onUpdateSelection(4, 0, 0, 0, -1, -1)
        tap("Cursor right", "Select all", "Paste", "Undo", "Redo")
        assertFalse(events.last().isShiftPressed)
        assertEquals(listOf(android.R.id.selectAll, android.R.id.paste, android.R.id.undo, android.R.id.redo), requests)
        assertEquals("test", field.text.toString())
        val paste = view.descendants().single { it.contentDescription == "Paste" }
        start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD) { ic ->
            object : InputConnectionWrapper(ic, false) {
                override fun performContextMenuAction(id: Int): Boolean = throw AssertionError("Unexpected command $id")
            }
        }
        paste.performClick()
        assertEquals(4, requests.size)
        tap("Keyboard tools", "Text editing")
        val hidden = setOf("Undo", "Redo", "Cut", "Copy", "Paste", "Select", "Select all", "Deselect")
        assertTrue(view.descendants().none { it.contentDescription in hidden })
        assertTrue(view.descendants().any { it.contentDescription == "Cursor left" })
    }

    @Test fun quickSettingsUseTheSamePreferencesAndRespectPrivateFields() {
        start()
        assertTrue(view.descendants().any { it.contentDescription == "Set up dictation" })
        assertTrue(prefs.keyboardDictation)
        assertFalse(view.descendants().any { it.contentDescription == "Select keyboard" })
        tap("Keyboard tools")
        val toggles = view.descendants().filterIsInstance<android.widget.Switch>().toList()
        assertEquals(listOf("Quick Paste", "Word suggestions", "Emoji suggestions", "Auto text replacement"), toggles.map { it.text })
        val emoji = toggles[2]
        assertTrue(emoji.isChecked && emoji.isEnabled)
        emoji.performClick()
        assertFalse(prefs.emojiSuggestions)
        toggles[1].performClick()
        assertFalse(emoji.isEnabled)
        toggles[1].performClick()
        assertTrue(emoji.isEnabled && !emoji.isChecked)
        toggles.filterNot { it === emoji }.forEach { it.performClick() }
        assertFalse(prefs.quickPaste)
        assertFalse(prefs.suggest)
        assertTrue(prefs.autoReplace)
        tap("Text editing")
        assertTrue(view.descendants().any { it.contentDescription == "Cursor left" })
        start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        toggles.forEach { it.performClick() }
        assertTrue(prefs.flag("englishEnabled", true))
        assertFalse(prefs.suggest)
        assertTrue(prefs.autoReplace)
        tap("Keyboard tools")
        assertTrue(view.descendants().none { it is android.widget.Switch ||
            it.contentDescription in listOf("Set up dictation", "Burmese dictation", "Language Tools") })
    }

    @Test fun clearingWordsRequiresConfirmationAndKeepsShortcuts() {
        val field = start(text = "sample")
        WordStore.saveShortcuts(prefs, listOf(Shortcut("brb", "Be right back")))
        tap("Keyboard tools", "Clear learned words")
        fun action(title: String) = view.descendants().filterIsInstance<android.widget.Button>()
            .single { it.text.toString() == title }.performClick()
        action("Cancel")
        tap("Clear learned words")
        action("Clear")
        val until = System.nanoTime() + 10_000_000_000L
        while ((view as Keys).showingPanel && System.nanoTime() < until) {
            shadowOf(android.os.Looper.getMainLooper()).idle()
            Thread.sleep(10)
        }
        assertFalse((view as Keys).showingPanel)
        assertEquals("brb", WordStore.shortcuts(prefs).single().key)
        assertEquals("sample", field.text.toString())
    }

    @Test fun keyboardMicOffersSetupWithoutPermissionOrAfterExplicitOptOut() {
        service.createRecording = { _, _ -> error("Setup must never start recording") }
        val app = activity.application
        shadowOf(app).denyPermissions(android.Manifest.permission.RECORD_AUDIO)
        fun checkSetup() {
            start()
            tap("Set up dictation")
            assertNull(shadowOf(app).nextStartedActivity)
            tap("Open dictation setup")
            val intent = shadowOf(app).nextStartedActivity
            assertEquals(Practice.MICROPHONE, intent.action)
            assertEquals(Practice::class.java.name, intent.component?.className)
        }
        checkSetup()
        assertTrue(prefs.keyboardDictation)
        prefs.keyboardDictation = false
        shadowOf(app).grantPermissions(android.Manifest.permission.RECORD_AUDIO)
        checkSetup()
        assertFalse(prefs.keyboardDictation)
    }

    private fun voice(): MutableList<(VoiceUpdate) -> Unit> {
        shadowOf(activity.application).grantPermissions(android.Manifest.permission.RECORD_AUDIO)
        assertFalse(prefs.data.contains("voice"))
        val callbacks = mutableListOf<(VoiceUpdate) -> Unit>()
        service.createRecording = { _, update ->
            callbacks += update
            object : Recording {
                override fun start() = update(VoiceUpdate.Meter(1, 45))
                override fun stop() = update(VoiceUpdate.Reading)
                override fun cancel() = Unit
            }
        }
        return callbacks
    }

    /** Online speech with no microphone or network. [answer] runs on the request thread. */
    private class OnlineVoice(var answer: () -> org.json.JSONObject) {
        val segments = mutableListOf<(ByteArray) -> Unit>()
        lateinit var draft: (String) -> Unit
        var cancels = 0
        @Volatile var uploads = 0
        @Volatile var refinement: Pair<String, String>? = null
        @Volatile var instructionDraft: String? = null
        val service = org.eimg.mboard.pro.ProService({ context, continuous, level, segment, done ->
            object : org.eimg.mboard.pro.ProCapture(context, continuous, level, segment, done) {
                override fun start() { segments += segment; draft = checkNotNull(preview); level(40) }
                override fun stop() = Unit
                override fun cancel() { cancels++ }
            }
        }, {
            object : org.eimg.mboard.pro.ProClient() {
                override fun refine(draft: String, style: String, preference: String?): org.json.JSONObject {
                    refinement = draft to style
                    uploads++
                    return answer()
                }
                override fun voice(audio: ByteArray, instruction: Boolean, draft: String): org.json.JSONObject {
                    uploads++
                    if (instruction) instructionDraft = draft else assertEquals("", draft)
                    return answer()
                }
                override fun cancel() = Unit
            }
        }, { _, audio, _ -> if (audio.first() == 1.toByte()) "Recovered" else "" })
        fun speak() = ByteArray(4) { 1 }.also { segments.last()(it) }
    }

    private fun online(text: String) = OnlineVoice { org.json.JSONObject().put("text", text).put("raw", text) }.also {
        voice()
        prefs.proEnabled = true
        service.pro = it.service
    }

    private fun settle(done: () -> Boolean) {
        for (i in 0 until 400) {
            shadowOf(android.os.Looper.getMainLooper()).idle()
            if (done()) return
            Thread.sleep(5)
        }
        fail("No reply")
    }

    private fun has(name: String) = view.descendants().any { it.contentDescription?.toString() == name }

    @Test fun proDictatesInlineAndMovingOrTypingStopsItBeforeUpload() {
        val pro = online("ရန်ကုန်")
        val field = start()
        tap("Dictation, Pro online")
        assertFalse((view as Keys).showingPanel)
        pro.draft("Local words")
        assertTrue(view.descendants().filterIsInstance<android.widget.TextView>().any { it.text.toString() == "Local words" })
        assertTrue(field.text.isEmpty())
        assertEquals(0, pro.uploads)
        pro.speak()
        pro.draft("Late draft")
        settle { field.text.isNotEmpty() }
        assertEquals("ရန်ကုန်", field.text.toString())
        tap("Undo", "Dictation, Pro online")
        assertEquals("", field.text.toString())
        tap("က")
        val typed = field.text.toString()
        assertTrue(pro.speak().all { it == 0.toByte() })
        assertTrue(pro.cancels > 0)
        tap("Dictation, Pro online")
        field.setSelection(0)
        service.onUpdateSelection(1, 1, 0, 0, -1, -1)
        assertTrue(has("Dictation, Pro online"))
        pro.speak()
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(1, pro.uploads)
        assertEquals(typed, field.text.toString())
        assertFalse(has("Insert dictation"))
        // A new activation can replace the billing source without moving the caret.
        tap("Dictation, Pro online")
        prefs.proEnabled = false
        prefs.proEnabled = true
        assertTrue(pro.speak().all { it == 0.toByte() })
        assertEquals(1, pro.uploads)
    }

    @Test fun offlineSpeechNeedsATapAndLateRepliesCannotInsertTwice() {
        val pro = online("late")
        val field = start()
        pro.answer = { throw java.net.SocketTimeoutException() }
        tap("Dictation, Pro online")
        pro.speak()
        settle { has("Insert offline dictation") }
        assertTrue(view.descendants().filterIsInstance<android.widget.TextView>().any {
            it.text.toString().contains("Recovered")
        })
        assertEquals("", field.text.toString())
        tap("Insert offline dictation")
        assertEquals("Recovered", field.text.toString())
        tap("Undo")
        val gate = java.util.concurrent.CountDownLatch(1)
        pro.answer = { gate.await(); org.json.JSONObject().put("text", "late") }
        try {
            tap("Dictation, Pro online", "Show toolbar")
            assertTrue(has("Language Tools, Pro online"))
            pro.speak()
            shadowOf(android.os.Looper.getMainLooper()).idleFor(2, java.util.concurrent.TimeUnit.SECONDS)
            settle { has("Insert offline dictation") }
            assertEquals("", field.text.toString())
            tap("Insert offline dictation")
        } finally { gate.countDown() }
        Thread.sleep(30)
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals("Recovered", field.text.toString())
        tap("Undo")
        assertEquals("", field.text.toString())
    }

    @Test fun lateOnlineSpeechCannotReachAnotherFieldAndRejectionTurnsProOff() {
        val gate = java.util.concurrent.CountDownLatch(1)
        val pro = online("late")
        pro.answer = { gate.await(); org.json.JSONObject().put("text", "late") }
        start()
        tap("Dictation, Pro online")
        pro.speak()
        val next = start()
        gate.countDown()
        Thread.sleep(20)
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals("", next.text.toString())
        val previousCancels = pro.cancels
        pro.answer = {
            prefs.personal = true
            prefs.proEnabled = true
            throw org.eimg.mboard.pro.ProError(401)
        }
        tap("Dictation, Pro online")
        pro.speak()
        settle { pro.cancels > previousCancels }
        assertTrue("A late rejection must leave the new source enabled", prefs.personal && prefs.proEnabled)
        pro.answer = { throw org.eimg.mboard.pro.ProError(401) }
        tap("Dictation, Pro online")
        pro.speak()
        settle { !prefs.proEnabled }
        assertTrue(has("Burmese dictation"))
        assertEquals("", next.text.toString())
    }

    @Test fun holdingTheMarkedMicUsesOfflineOnlyWhenReleasedInside() {
        val pro = online("online")
        val offline = voice()
        val field = start(text = "draft")
        activity.addContentView(view, ViewGroup.LayoutParams(-1, -2))
        layoutKeyboard()
        fun hold(name: String, slide: Boolean) {
            val button = view.descendants().single { it.contentDescription?.toString() == name }
            fun touch(action: Int, x: Float) {
                val event = MotionEvent.obtain(0L, 1L, action, x, button.height / 2f, 0)
                try { button.dispatchTouchEvent(event) } finally { event.recycle() }
            }
            touch(MotionEvent.ACTION_DOWN, button.width / 2f)
            assertTrue(button.performLongClick())
            assertTrue(offline.isEmpty())
            if (slide) touch(MotionEvent.ACTION_MOVE, -40f)
            touch(MotionEvent.ACTION_UP, if (slide) -40f else button.width / 2f)
            shadowOf(android.os.Looper.getMainLooper()).idle()
        }
        val tools = view.descendants().single { it.contentDescription?.toString() == "Language Tools, Pro online" }
        val mic = view.descendants().single { it.contentDescription?.toString() == "Dictation, Pro online" }
        assertNotNull(mic.foreground)
        assertNull(tools.foreground)
        // Pro must not take the hold that every other shortcut uses for customizing.
        assertTrue(tools.performLongClick())
        assertTrue(has("Remove button"))
        tap("Close panel")
        layoutKeyboard()
        hold("Dictation, Pro online", slide = true)
        assertTrue(offline.isEmpty())
        hold("Dictation, Pro online", slide = false)
        assertEquals(1, offline.size)
        assertTrue(pro.segments.isEmpty())
        assertEquals("draft", field.text.toString())
    }

    @Test fun proWorkspacePastesLocallyAndPrivateFieldsKeepOfflineDictation() {
        val pro = online("unused")
        val offline = voice()
        val field = start(keepNote)
        val clipboard = activity.getSystemService(ClipboardManager::class.java)
        clipboard.setPrimaryClip(ClipData.newPlainText("", "Hello မင်္ဂလာပါ"))
        tap("Language Tools, Pro online")
        assertFalse(view.descendants().filterIsInstance<TextView>().any { it.text.toString() == "Hello မင်္ဂလာပါ" })
        tap("Paste")
        assertEquals("", field.text.toString())
        tap("Insert")
        assertEquals("Hello မင်္ဂလာပါ", field.text.toString())
        assertFalse((view as Keys).showingPanel)
        tap("Undo")
        assertEquals("", field.text.toString())
        tap("Language Tools, Pro online", "Paste")
        service.onUpdateSelection(0, 0, 1, 1, -1, -1)
        assertFalse("Moving the caret closes the session", (view as Keys).showingPanel)
        assertTrue(offline.isEmpty() && pro.segments.isEmpty())
        tap("Language Tools, Pro online", "Dictate, Pro online")
        prefs.proEnabled = false
        assertTrue(pro.speak().all { it == 0.toByte() })
        assertEquals(0, pro.uploads)
        assertFalse(has("Dictate, Pro online"))
        tap("Close panel")
        prefs.proEnabled = true
        start()
        tap("Language Tools, Pro online", "Dictate, Pro online")
        prefs.personal = true
        prefs.proEnabled = true
        assertTrue(pro.speak().all { it == 0.toByte() })
        assertEquals(0, pro.uploads)
        tap("Close panel")
        // A host that exposes no editor window still permits an independent local preview.
        start { host ->
            object : InputConnectionWrapper(host, false) {
                override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText? = null
                override fun getExtractedText(request: android.view.inputmethod.ExtractedTextRequest?, flags: Int) = null
            }
        }
        clipboard.setPrimaryClip(ClipData.newPlainText("", "Hello"))
        tap("Language Tools, Pro online", "Paste")
        assertTrue(has("Read Aloud") && has("Translate to မြန်မာ"))
        assertFalse(view.descendants().any { it.contentDescription == "Refine" && it.isEnabled })
        assertFalse(has("Dictate") || has("Dictate, Pro online") || has("Insert"))
        tap("Close panel")
        start(options = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING)
        assertFalse(has("Dictation, Pro online"))
        tap("Burmese dictation")
        assertEquals(1, offline.size)
        prefs.keyboardDictation = false
        assertFalse(prefs.proEnabled)
    }

    @Test fun floatingDockWaitsForDictationToFinish() {
        prefs.floating = true
        val callbacks = voice()
        val field = start()
        layoutKeyboard()
        val dock = view.descendants().single { it.contentDescription == "Dock keyboard" }
        tap("Burmese dictation")
        assertFalse(dock.isEnabled)
        dock.performClick()
        assertTrue(prefs.floating)
        callbacks.single()(VoiceUpdate.Result("ရန်ကုန်"))
        assertTrue(dock.isEnabled)
        tap("Dock keyboard")
        assertFalse(prefs.floating)
        assertEquals("ရန်ကုန်", field.text.toString())
    }

    @Test fun dictationInSearchAndAddressFieldsRespectsToolEligibilityAndNeverSubmits() {
        val callbacks = voice()
        for ((variation, action) in listOf(
            (InputType.TYPE_TEXT_FLAG_AUTO_COMPLETE or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS) to EditorInfo.IME_ACTION_SEARCH,
            (InputType.TYPE_TEXT_VARIATION_WEB_EDIT_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS) to EditorInfo.IME_ACTION_SEARCH,
            InputType.TYPE_TEXT_VARIATION_URI to EditorInfo.IME_ACTION_GO,
            InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS to EditorInfo.IME_ACTION_NEXT
        )) {
            val field = start(InputType.TYPE_CLASS_TEXT or variation, options = action) { host ->
                object : InputConnectionWrapper(host, false) {
                    override fun performEditorAction(actionCode: Int): Boolean = error("Unexpected submission")
                }
            }
            assertEquals(action == EditorInfo.IME_ACTION_SEARCH, view.descendants().any { it.contentDescription == "Language Tools" })
            tap("Burmese dictation")
            callbacks.last()(VoiceUpdate.Result("ရန်ကုန်"))
            assertEquals("ရန်ကုန်", field.text.toString())
            tap("Undo")
            assertEquals("", field.text.toString())
        }
    }

    @Test fun addressBarProtectsSelectionsAndRequiresInsertAfterCaretMoves() {
        val callbacks = voice()
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI, "example.org")
        field.selectAll()
        tap("Burmese dictation")
        assertTrue(callbacks.isEmpty())
        field.setSelection(0)
        tap("Burmese dictation")
        field.setSelection(field.length())
        callbacks.single()(VoiceUpdate.Result("က"))
        assertEquals("example.org", field.text.toString())
        tap("Insert dictation")
        assertTrue(field.text.toString().endsWith("က"))
        tap("Undo")
        assertEquals("example.org", field.text.toString())
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun privateChatAllowsExplicitDictationAndUndoWithoutOrdinaryTextReads() {
        val callbacks = voice()
        val type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or
            InputType.TYPE_TEXT_FLAG_MULTI_LINE
        val flags = EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        var reads = 0
        val field = start(type, options = flags) { host ->
            object : InputConnectionWrapper(host, false) {
                override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int):
                    android.view.inputmethod.SurroundingText? {
                    reads++
                    return super.getSurroundingText(beforeLength, afterLength, flags)
                }
                override fun getExtractedText(request: ExtractedTextRequest?, flags: Int): android.view.inputmethod.ExtractedText? {
                    reads++
                    return super.getExtractedText(request, flags)
                }
                override fun performEditorAction(actionCode: Int): Boolean = error("Unexpected submission")
            }
        }
        tap("ေ", "က")
        assertEquals("ကေ", field.text.toString())
        assertEquals(0, reads)
        assertTrue(callbacks.isEmpty())
        assertFalse(view.descendants().any { it.contentDescription == "Saved Text" })
        assertFalse(view.descendants().any { it.contentDescription == "Language Tools" })
        tap("Burmese dictation", "Finish dictation")
        callbacks.single()(VoiceUpdate.Result("ရန်ကုန်"))
        assertTrue(reads > 0)
        assertTrue(field.text.toString().endsWith("ရန်ကုန်"))
        tap("Undo")
        assertEquals("ကေ", field.text.toString())
        org.eimg.mboard.speech.Notebook(activity).use { assertTrue(it.list().isEmpty()) }

        tap("Burmese dictation")
        val next = start(type, options = flags)
        callbacks.last()(VoiceUpdate.Result("late"))
        assertEquals("", next.text.toString())
        assertFalse(view.descendants().any { it.contentDescription == "Insert dictation" })
    }

    @Test fun restrictedFieldsKeepADisabledMicAndNeverRecord() {
        val callbacks = voice()
        for ((type, options) in listOf(
            (InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD) to 0,
            (InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD) to EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING,
            (InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD) to 0,
            InputType.TYPE_CLASS_NUMBER to 0
        )) {
            start(type, options = options)
            val mic = view.descendants().single { it.contentDescription == "Dictation unavailable in this field" }
            assertFalse(mic.isEnabled)
            mic.performClick()
            assertTrue(callbacks.isEmpty())
        }
    }

    @Test fun inlineDictationInsertsOnlyTheFinalPhraseOnceWithUndo() {
        val callbacks = voice()
        val field = start()
        val board = view as Keys
        val height = board.boardHeight
        activity.addContentView(board, ViewGroup.LayoutParams(-1, -2))
        tap("Burmese dictation")
        assertFalse(board.showingPanel)
        fun item(name: String) = view.descendants().single { it.contentDescription == name }
        val toolbar = item("Keyboard tools").parent as ViewGroup
        assertSame(item("Show toolbar"), toolbar.getChildAt(toolbar.childCount - 2))
        assertFalse(view.descendants().any { it.contentDescription == "Language Tools" })
        callbacks.last()(VoiceUpdate.Draft("မင်္ဂလာ"))
        val draft = view.descendants().filterIsInstance<android.widget.TextView>().single { it.text == "မင်္ဂလာ" }
        assertSame(toolbar, draft.parent)
        val microphone = toolbar.getChildAt(toolbar.childCount - 1)
        assertTrue(microphone.isAttachedToWindow)
        tap("Show toolbar")
        assertFalse(item("Language Tools").isEnabled)
        assertNull(draft.parent)
        assertSame(microphone, toolbar.getChildAt(toolbar.childCount - 1))
        assertFalse(item("Language Tools").performClick() && board.showingPanel)
        assertEquals("", field.text.toString())
        callbacks.last()(VoiceUpdate.Reading)
        callbacks.last()(VoiceUpdate.Draft("late"))
        assertEquals("မင်္ဂလာ", draft.text.toString())
        assertTrue(view.descendants().any { it.contentDescription == "Transcribing" })
        callbacks.last()(VoiceUpdate.Result("ခ"))
        callbacks.last()(VoiceUpdate.Result("duplicate"))
        assertEquals("ခ", field.text.toString())
        assertFalse(board.showingPanel)
        assertEquals(height, board.boardHeight)
        checkAccentIcon("Undo")
        tap("Undo")
        assertEquals("", field.text.toString())
        tap("Burmese dictation", "Finish dictation")
        callbacks.last()(VoiceUpdate.Result("ခ"))
        assertEquals("ခ", field.text.toString())
        org.eimg.mboard.speech.Notebook(activity).use { assertTrue(it.list().isEmpty()) }
    }

    private fun insert() = view.descendants().single { it.contentDescription == "Insert dictation" }

    @Test fun hiddenPendingPhraseNeedsFreshTapInSameInputAndKeepsOriginalDeadline() {
        val callbacks = voice()
        val field = start()
        fun hide() {
            tap("Burmese dictation", "က")
            callbacks.last()(VoiceUpdate.Result("ခ"))
            service.onFinishInputView(false)
            service.onWindowHidden()
        }
        fun reopen() = service.onStartInputView(service.currentInputEditorInfo, false)
        hide()
        reopen()
        assertEquals("က", field.text.toString())
        insert().performClick()
        assertEquals("ကခ", field.text.toString())
        hide()
        val main = org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper())
        main.idleFor(100, java.util.concurrent.TimeUnit.SECONDS)
        reopen()
        insert()
        main.idleFor(21, java.util.concurrent.TimeUnit.SECONDS)
        assertFalse(view.descendants().any { it.contentDescription == "Insert dictation" })
        hide()
        prefs.keyboardDictation = false
        reopen()
        assertFalse(view.descendants().any { it.contentDescription == "Insert dictation" })
        prefs.keyboardDictation = true
        service.onStartInputView(service.currentInputEditorInfo, true)
        hide()
        val other = start()
        assertFalse(view.descendants().any { it.contentDescription == "Insert dictation" })
        assertEquals("", other.text.toString())
    }

    private fun reviewAction(label: String) =
        view.descendants().filterIsInstance<android.widget.Button>().single { it.text == label }.performClick()

    @Test fun typingOrMovingAwayAndBackRequiresExplicitInsertionAtACollapsedCursor() {
        val callbacks = voice()
        val field = start()
        tap("Burmese dictation", "က")
        callbacks.last()(VoiceUpdate.Result("ခ"))
        assertEquals("က", field.text.toString())
        val stale = insert()
        assertTrue(stale.performLongClick())
        reviewAction("Insert")
        assertEquals("ကခ", field.text.toString())
        tap("Undo")
        assertEquals("က", field.text.toString())
        tap("Burmese dictation")
        field.setSelection(0)
        service.onUpdateSelection(1, 1, 0, 0, -1, -1)
        field.setSelection(1)
        service.onUpdateSelection(0, 0, 1, 1, -1, -1)
        callbacks.last()(VoiceUpdate.Result("ဂ"))
        assertEquals("က", field.text.toString())
        field.setSelection(0, 1)
        insert().performClick()
        assertEquals("က", field.text.toString())
        field.setSelection(0)
        insert().performClick()
        stale.performClick()
        assertEquals("ဂက", field.text.toString())
    }

    @Test fun changedContextCancelRevocationAndNewFieldBlockAutomaticWrites() {
        val callbacks = voice()
        val field = start(text = "က")
        tap("Burmese dictation")
        field.setText("ခ")
        field.setSelection(1)
        callbacks.last()(VoiceUpdate.Result("ဂ"))
        assertEquals("ခ", field.text.toString())
        val stale = insert()
        assertTrue(stale.performLongClick())
        reviewAction("Cancel")
        tap("Burmese dictation")
        assertTrue(view.descendants().single { it.contentDescription == "Finish dictation" }.performLongClick())
        callbacks.last()(VoiceUpdate.Result("late"))
        tap("Burmese dictation")
        prefs.set("voice", false)
        callbacks.last()(VoiceUpdate.Result("disabled"))
        prefs.set("voice", true)
        service.onStartInputView(EditorInfo(), true)
        tap("Burmese dictation")
        val next = start()
        callbacks.last()(VoiceUpdate.Result("another field"))
        stale.performClick()
        assertEquals("", next.text.toString())
        assertEquals("ခ", field.text.toString())
        assertFalse((view as Keys).showingPanel)
    }

    @Test fun startingAndPendingSpeechCanBeSupersededWithoutReplayingTheOldPhrase() {
        val callbacks = voice()
        val field = start()
        val create = service.createRecording
        service.createRecording = { ctx, send ->
            val actual = create(ctx, send)
            object : Recording by actual {
                override fun start() = Unit
            }
        }
        tap("Burmese dictation", "Starting dictation, cancel")
        callbacks.last()(VoiceUpdate.Result("late"))
        assertEquals("", field.text.toString())
        service.createRecording = create
        tap("Burmese dictation", "က")
        callbacks.last()(VoiceUpdate.Result("ခ"))
        val old = insert()
        tap("Burmese dictation")
        old.performClick()
        assertTrue(old.performLongClick())
        assertTrue(view.descendants().none { it.contentDescription == "Close panel" })
        callbacks.last()(VoiceUpdate.Problem("No speech"))
        tap("ဂ")
        assertEquals("ကဂ", field.text.toString())
        assertTrue(view.descendants().filterIsInstance<android.widget.TextView>().none { it.text == "No speech" })
    }

    @Test fun retryUsesFreshCursorAndExpiredInsertCannotWrite() {
        val callbacks = voice()
        val field = start()
        tap("Burmese dictation", "က")
        callbacks.last()(VoiceUpdate.Problem("No speech"))
        assertTrue(view.descendants().filterIsInstance<android.widget.TextView>().any { it.text == "No speech" })
        tap("Burmese dictation")
        callbacks.first()(VoiceUpdate.Result("obsolete"))
        callbacks.last()(VoiceUpdate.Result("ခ"))
        assertEquals("ကခ", field.text.toString())
        tap("Burmese dictation", "ဂ")
        callbacks.last()(VoiceUpdate.Result("မင်္ဂလာပါ"))
        val button = insert()
        shadowOf(android.os.Looper.getMainLooper()).idleFor(120, java.util.concurrent.TimeUnit.SECONDS)
        button.performClick()
        assertEquals("ကခဂ", field.text.toString())
        assertFalse((view as Keys).showingPanel)
    }

    @Test fun automaticInsertionKeepsBothNeighborsAndUndoesOnlyThePhrase() {
        val callbacks = voice()
        val field = start(text = "HelloWorld")
        field.setSelection(5)
        tap("Burmese dictation")
        callbacks.last()(VoiceUpdate.Result("မင်္ဂလာပါ"))
        assertEquals("Hello မင်္ဂလာပါ World", field.text.toString())
        tap("Undo")
        assertEquals("HelloWorld", field.text.toString())
        assertEquals(5, field.selectionStart)
    }

    @Test fun uncertainAutomaticWriteIsNeverRepeated() {
        val callbacks = voice()
        var writes = 0
        val field = start { host ->
            object : InputConnectionWrapper(host, false) {
                override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                    writes++
                    super.commitText(text, newCursorPosition)
                    return false
                }
            }
        }
        tap("Burmese dictation")
        callbacks.last()(VoiceUpdate.Result("ခ"))
        callbacks.last()(VoiceUpdate.Result("ခ"))
        assertEquals(1, writes)
        assertEquals("ခ", field.text.toString())
        assertTrue(view.descendants().none { it.contentDescription == "Undo" })
        assertTrue(view.descendants().none { it.contentDescription == "Insert dictation" })
    }

    @Test fun leftChevronDiscardsAPhraseThatWasNotInserted() {
        val callbacks = voice()
        val field = start()
        tap("Burmese dictation", "က")
        val typed = field.text.toString()
        callbacks.last()(VoiceUpdate.Result("ရန်ကုန်"))
        assertTrue(has("Insert dictation"))
        tap("Show toolbar")
        assertFalse(has("Insert dictation"))
        assertTrue(has("Language Tools"))
        assertEquals(typed, field.text.toString())
    }

    private fun layoutStyles() {
        val picker = view.descendants().filterIsInstance<org.eimg.mboard.ui.RefinePicker>().single()
        picker.measure(View.MeasureSpec.makeMeasureSpec(720, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(500, View.MeasureSpec.EXACTLY))
        picker.layout(0, 0, 720, 500)
    }

    @Test fun workspaceKeepsLocalPreviewWhenProofreadLosesEditorContext() {
        val pro = online("Unexpected")
        for (remaining in listOf(0, 8)) {
            var clipped = false
            val original = "Original draft. ".repeat(40)
            val field = start(text = original) { host ->
                object : InputConnectionWrapper(host, false) {
                    override fun getExtractedText(request: ExtractedTextRequest?, flags: Int) =
                        if (clipped) null else super.getExtractedText(request, flags)
                    override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText? =
                        when {
                            !clipped -> super.getSurroundingText(beforeLength, afterLength, flags)
                            remaining == 0 -> null
                            else -> SurroundingText(original.takeLast(remaining), remaining, remaining, original.length - remaining)
                        }
                    override fun getTextBeforeCursor(n: Int, flags: Int) =
                        if (clipped) null else super.getTextBeforeCursor(n, flags)
                }
            }
            activity.addContentView(view, android.widget.FrameLayout.LayoutParams(-1, -2))
            if (has("Show toolbar")) tap("Show toolbar")
            assertTrue(view.descendants().single { it.contentDescription == "Refine, Pro online" }.performClick())
            layoutStyles()
            tap("Proofread")
            clipped = true
            shadowOf(android.os.Looper.getMainLooper()).idleFor(32, java.util.concurrent.TimeUnit.MILLISECONDS)
            assertTrue((view as Keys).showingPanel)
            assertFalse(has("Proofread"))
            copyText("Short paste")
            tap("Paste")
            assertTrue(view.descendants().filterIsInstance<TextView>().any { it.text.toString() == "Short paste" })
            assertFalse(view.descendants().any { it.contentDescription == "Refine" && it.isEnabled })
            assertFalse(has("Insert") || has("Dictate") || has("Dictate, Pro online"))
            assertEquals(0, pro.uploads)
            assertEquals(original, field.text.toString())
            assertEquals(original.length, field.selectionStart)
            tap("Close panel")
        }
    }

    @Test fun workspaceShortcutsWaitForTheDraftAndIgnoreClosedPanels() {
        val pro = online("Revised")
        val blank = start()
        tap("Refine, Pro online")
        assertFalse((view as Keys).showingPanel)
        tap("က")
        assertEquals("က", blank.text.toString())
        val field = start(text = "Original")
        activity.addContentView(view, android.widget.FrameLayout.LayoutParams(-1, -2))
        val wand = view.descendants().single { it.contentDescription == "Refine, Pro online" }
        assertTrue(wand.performClick())
        layoutStyles()
        assertTrue((view as Keys).showingPanel)
        assertTrue(has("Funny"))
        tap("Funny", "Close panel")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(32, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals(0, pro.uploads)
        assertTrue(view.descendants().single { it.contentDescription == "Refine, Pro online" }.performClick())
        tap("Close panel")
        assertFalse((view as Keys).showingPanel)
        tap("Language Tools, Pro online")
        copyText("Pasted")
        tap("Paste")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(32, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertTrue(view.descendants().filterIsInstance<TextView>().any { it.text.toString() == "Pasted" })
        tap("Undo", "Close panel")
        assertEquals(0, pro.uploads)
        tap("Refine, Pro online")
        layoutStyles()
        assertEquals(0, pro.uploads)
        tap("Proofread")
        fun checkReplacement(editor: EditText) {
            settle { editor.selectionStart == 0 || !(view as Keys).showingPanel }
            shadowOf(android.os.Looper.getMainLooper()).idleFor(100, java.util.concurrent.TimeUnit.MILLISECONDS)
            assertEquals("Revised", editor.text.toString())
            assertFalse((view as Keys).showingPanel)
            tap("Undo")
            assertEquals("Original", editor.text.toString())
        }
        checkReplacement(field)
        assertEquals("Original" to "Proofread", pro.refinement)
        assertTrue(view.descendants().single { it.contentDescription == "Refine, Pro online" }.performLongClick())
        tap("Translate", "Close panel")
        // No selection callback when the host silently swaps a same-length draft.
        assertTrue(view.descendants().single { it.contentDescription == "Translate, Pro online" }.performClick())
        field.text.replace(0, field.length(), "Switched")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(32, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertFalse((view as Keys).showingPanel)
        assertEquals(1, pro.uploads)
        field.text.replace(0, field.length(), "Original")
        tap("Translate, Pro online")
        settle { has("Apply changes") }
        assertEquals(2, pro.uploads)
        assertEquals("Original", field.text.toString())
        assertEquals("Original" to "မြန်မာ", pro.refinement)
        tap("Apply changes")
        checkReplacement(field)
        start()
        // Quick Paste offers the earlier clip. Revealing Translate must leave it untouched.
        tap("Show toolbar", "Translate, Pro online")
        assertFalse((view as Keys).showingPanel)
        assertEquals(2, pro.uploads)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(2100, java.util.concurrent.TimeUnit.MILLISECONDS)
        if (has("Show toolbar")) tap("Show toolbar")
        assertTrue(view.descendants().single { it.contentDescription == "Translate, Pro online" }.performLongClick())
        tap("Voice Instruction · Pro", "Close panel", "Voice Instruction, Pro online")
        assertEquals(1, pro.segments.size)
        tap("Close panel")
        assertEquals(1, pro.cancels)
        assertEquals(2, pro.uploads)

        // An empty surrounding window alone cannot authorize recording.
        start { host ->
            object : InputConnectionWrapper(host, false) {
                override fun getExtractedText(request: android.view.inputmethod.ExtractedTextRequest?, flags: Int) = null
            }
        }
        if (has("Show toolbar")) tap("Show toolbar")
        tap("Voice Instruction, Pro online")
        assertEquals(1, pro.segments.size)
        tap("Close panel")
        val empty = start()
        if (has("Show toolbar")) tap("Show toolbar")
        tap("Voice Instruction, Pro online")
        pro.speak()
        settle { !(view as Keys).showingPanel }
        assertEquals("", pro.instructionDraft)
        assertEquals("Revised", empty.text.toString())
        tap("Undo")
        assertEquals("", empty.text.toString())
        val existing = start(text = "Original")
        if (has("Show toolbar")) tap("Show toolbar")
        tap("Voice Instruction, Pro online")
        pro.speak()
        checkReplacement(existing)
        assertEquals("Original", pro.instructionDraft)

        assertTrue(view.descendants().single { it.contentDescription == "Voice Instruction, Pro online" }.performLongClick())
        pro.answer = { org.json.JSONObject().put("replies", org.json.JSONArray(listOf("Revised", "Later", "Maybe"))) }
        tap("Suggest Replies · Pro", "Close panel", "Suggest Replies, Pro online")
        settle { has("Regenerate replies") }
        assertEquals("Original" to "Quick Reply", pro.refinement)
        assertEquals("Original", existing.text.toString())
        view.descendants().filterIsInstance<android.widget.Button>().single { it.text == "Revised" }.performClick()
        checkReplacement(existing)
    }

    @Test fun translateShortcutReviewsLongUncertainAndReconstructedDrafts() {
        ToolbarAction.save(prefs, false, listOf(ToolbarAction.TRANSLATE_NOW))
        val short = "ကျောင်း".repeat(200)
        fun check(original: String, result: String, oneTap: Boolean = false,
                  uncertain: Boolean = false, clipped: Boolean = false) {
            var needsReview = uncertain
            service.createTranslator = {
                Translator { _, source, _, report ->
                    assertEquals(original, source)
                    report(Status.Result(Translation(result, needsReview, false)))
                    TranslationJob()
                }
            }
            val field = start(text = original) { host ->
                if (!clipped) host else object : InputConnectionWrapper(host, false) {
                    override fun getExtractedText(request: ExtractedTextRequest?, flags: Int) = null
                }
            }
            tap("Translate")
            assertEquals(original, field.text.toString())
            assertTrue(has("Apply changes"))
            if (oneTap) {
                tap("Apply changes")
                shadowOf(android.os.Looper.getMainLooper()).idleFor(150, java.util.concurrent.TimeUnit.MILLISECONDS)
                assertEquals(result, field.text.toString())
                learnedWords() // Flush any prediction scheduled by the replacement.
                assertTrue(has("Undo"))
                assertFalse(has("Hello"))
                tap("Undo")
            } else {
                assertTrue(has("Apply changes"))
                if (uncertain) {
                    tap("Apply changes")
                    assertTrue(has("Add below") && has("Replace"))
                    tap("Back to editing")
                    // Undo returns to the original. The next translation is a panel action.
                    tap("Undo")
                    needsReview = false
                    translate()
                    shadowOf(android.os.Looper.getMainLooper()).idleFor(150, java.util.concurrent.TimeUnit.MILLISECONDS)
                    assertTrue(has("Apply changes"))
                }
                tap("Close panel")
            }
            assertEquals(original, field.text.toString())
        }
        check(short, "School", oneTap = true)
        check(short + "!", "School")
        check("Hello", short, oneTap = true)
        check("Hello", short + "!")
        check("ကျောင်း", "School", uncertain = true)
        check("ကျောင်း", "School", clipped = true)

        // Both the result and the restored word normally offer Hello.
        prefs.myanmar = false
        check("Hel", "Hell", oneTap = true)
        service.onUpdateSelection(4, 4, 3, 3, -1, -1)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(200, java.util.concurrent.TimeUnit.MILLISECONDS)
        learnedWords()
        assertTrue(has("Translate"))
        assertFalse(has("Hello"))
        tap("l")
        awaitSuggestion("Hello")
    }

    @Test fun workspaceOpensEmptyAndOffersNoEditFromInsideTheText() {
        val field = start()
        tap("Keyboard tools", "Language Tools")
        assertFalse(view.descendants().single { it.contentDescription == "Copy" }.isEnabled)
        tap("Close panel", "Switch to English", "A")
        assertEquals("A", field.text.toString())
        val middle = start(text = "ကျေးဇူးတင်ပါတယ်။")
        middle.setSelection(3)
        service.onUpdateSelection(16, 16, 3, 3, -1, -1)
        tap("Language Tools")
        assertTrue(view.descendants().filterIsInstance<TextView>().any { it.text.toString() == middle.text.toString() })
        assertFalse(has("Apply changes") || has("Insert"))
        tap("Close panel")
        assertEquals(3, middle.selectionStart)
        middle.setSelection(1, 3)
        service.onUpdateSelection(3, 3, 1, 3, -1, -1)
        tap("Language Tools")
        assertTrue((view as Keys).showingPanel)
        middle.setSelection(3)
        service.onUpdateSelection(1, 3, 3, 3, -1, -1)
        assertFalse("Leaving the original selection closes the preview", (view as Keys).showingPanel)
    }

    private fun translate() {
        assertTrue(view.descendants().first {
            it is android.widget.ImageButton && it.contentDescription?.startsWith("Translate to ") == true
        }.performClick())
    }

    private fun draftEditor(wrap: (InputConnection) -> InputConnection): EditText {
        service.createTranslator = {
            Translator { _, _, _, report ->
                report(Status.Result(Translation("Thank you.", false, false)))
                TranslationJob()
            }
        }
        val field = start(text = "ကျေးဇူးတင်ပါတယ်။", wrap = wrap)
        tap("Language Tools")
        translate()
        return field
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun translationReplaceWaitsForSelectionAndReadbackWithoutReplaying() {
        var writes = 0
        var requests = 0
        val field = draftEditor { base ->
            object : InputConnectionWrapper(base, false) {
                var pending = -1
                var stale: SurroundingText? = null
                var legacy: android.view.inputmethod.ExtractedText? = null
                private fun capture() {
                    if (android.os.Build.VERSION.SDK_INT >= 31) {
                        stale = super.getSurroundingText(128, 128, 0)
                    } else {
                        legacy = super.getExtractedText(ExtractedTextRequest(), 0)?.apply { text = text.toString() }
                    }
                }
                override fun getExtractedText(request: ExtractedTextRequest?, flags: Int) =
                    legacy?.also { legacy = null } ?: super.getExtractedText(request, flags)
                override fun setSelection(start: Int, end: Int): Boolean {
                    if (writes > 0) return super.setSelection(start, end) // Undo
                    requests++
                    capture()
                    pending = end
                    return true
                }
                override fun endBatchEdit(): Boolean {
                    if (pending >= 0) super.setSelection(0, pending)
                    pending = -1
                    return super.endBatchEdit()
                }
                override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int) =
                    stale?.also { stale = null } ?: super.getSurroundingText(beforeLength, afterLength, flags)
                override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                    if (++writes == 1) capture()
                    return super.commitText(text, newCursorPosition)
                }
            }
        }
        val original = field.text.toString()
        val replace = view.descendants().single { it.contentDescription == "Apply changes" }
        replace.performClick()
        replace.performClick()
        assertEquals(0, writes)
        assertEquals(0, field.selectionStart)
        service.onUpdateSelection(original.length, original.length, 0, original.length, -1, -1)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(1, java.util.concurrent.TimeUnit.SECONDS)
        assertEquals(1, requests)
        assertEquals(1, writes)
        assertEquals("Thank you.", field.text.toString())
        tap("Undo")
        assertEquals(original, field.text.toString())
    }

    @Test fun translationReplaceKeepsCopyWhenSelectionOrCommitFails() {
        for (failure in listOf("ignored selection", "rejected commit", "ignored commit", "truncated commit")) {
            var writes = 0
            val field = draftEditor { base ->
                object : InputConnectionWrapper(base, false) {
                    override fun setSelection(start: Int, end: Int) =
                        failure == "ignored selection" || super.setSelection(start, end)
                    override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                        writes++
                        return when (failure) {
                            "ignored commit" -> true
                            "truncated commit" -> super.commitText("Thank", newCursorPosition)
                            else -> false
                        }
                    }
                }
            }
            val original = field.text.toString()
            tap("Apply changes")
            shadowOf(android.os.Looper.getMainLooper()).idleFor(1, java.util.concurrent.TimeUnit.SECONDS)
            assertEquals(failure, if (failure == "ignored selection") 0 else 1, writes)
            val expected = if (failure == "truncated commit") "Thank" else original
            assertEquals(failure, expected, field.text.toString())
            assertEquals(expected.length, field.selectionStart)
            assertEquals(expected.length, field.selectionEnd)
            assertFalse(view.descendants().any { it.contentDescription in listOf("Replace", "Add below") })
            assertTrue(view.descendants().filterIsInstance<TextView>().any { it.text.toString() == "Thank you." })
            tap("Copy", "Close panel")
            assertEquals("Thank you.", activity.getSystemService(ClipboardManager::class.java)
                .primaryClip!!.getItemAt(0).text.toString())
            assertFalse(view.descendants().any { it.contentDescription == "Undo" })
        }
    }

    @Test fun translationReplaceCancelsOnCloseChangedDraftCaretAndFieldRestart() {
        var writes = 0
        val host = { base: InputConnection ->
            object : InputConnectionWrapper(base, false) {
                override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                    writes++
                    return super.commitText(text, newCursorPosition)
                }
            }
        }
        val clock = shadowOf(android.os.Looper.getMainLooper())
        val field = draftEditor(host)
        tap("Apply changes", "Close panel")
        assertEquals(field.length(), field.selectionStart)
        assertEquals(field.length(), field.selectionEnd)
        tap("Language Tools")
        translate()
        tap("Apply changes")
        // A blocked main thread can deliver the first check long after the tap.
        org.robolectric.shadows.ShadowSystemClock.advanceBy(java.time.Duration.ofSeconds(1))
        clock.idle()
        assertEquals(field.length(), field.selectionStart)
        tap("Close panel")
        tap("Language Tools")
        translate()
        tap("Apply changes")
        field.setSelection(1, 2)
        service.onUpdateSelection(0, field.length(), 1, 2, -1, -1)
        clock.idleFor(1, java.util.concurrent.TimeUnit.SECONDS)
        assertEquals(1, field.selectionStart)
        assertEquals(2, field.selectionEnd)
        tap("Close panel")
        val changed = draftEditor(host)
        tap("Apply changes")
        changed.setText("x".repeat(changed.length()))
        changed.selectAll()
        clock.idleFor(1, java.util.concurrent.TimeUnit.SECONDS)
        assertEquals(0, changed.selectionStart)
        assertEquals(changed.length(), changed.selectionEnd)
        tap("Close panel")
        val last = draftEditor(host)
        tap("Apply changes")
        val next = start(text = last.text.toString(), wrap = host)
        next.selectAll()
        clock.idleFor(1, java.util.concurrent.TimeUnit.SECONDS)
        assertEquals(0, writes)
    }

    @Test fun missingBaseModelOffersSetupWithoutSharingTheDraft() {
        val field = start(text = "ကျေးဇူးတင်ပါတယ်။")
        tap("Language Tools")
        translate()
        val deadline = System.nanoTime() + 5_000_000_000L
        fun setup() = view.descendants().filterIsInstance<android.widget.Button>()
            .firstOrNull { it.text.toString() == "Set up in MBoard" }
        while (setup() == null) {
            check(System.nanoTime() < deadline)
            shadowOf(android.os.Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        setup()!!.performClick()
        val intent = shadowOf(activity.application).nextStartedActivity
        assertEquals(org.eimg.mboard.ui.Models::class.java.name, intent.component?.className)
        assertNull(intent.extras)
        assertEquals("ကျေးဇူးတင်ပါတယ်။", field.text.toString())
    }

    @Test fun overlappingFingerReleasesUseCurrentCase() {
        prefs.myanmar = false
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES)
        fun key(label: String) = view.descendants().single { it.contentDescription == label }
            .apply { layout(0, 0, 100, 60) }
        fun touch(key: View, action: Int) {
            val event = android.view.MotionEvent.obtain(0L, 1L, action, 50f, 30f, 0)
            try { assertTrue(key.onTouchEvent(event)) } finally { event.recycle() }
        }
        val h = key("H")
        val i = key("I")
        touch(h, android.view.MotionEvent.ACTION_DOWN)
        touch(i, android.view.MotionEvent.ACTION_DOWN)
        touch(h, android.view.MotionEvent.ACTION_UP)
        touch(i, android.view.MotionEvent.ACTION_UP)
        assertEquals("Hi", field.text.toString())
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun confirmedLetterDoesNotFetchTheDocumentAgainOnAcknowledgement() {
        prefs.myanmar = false
        var extracts = 0
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE, "b".repeat(10_000)) {
            object : InputConnectionWrapper(it, false) {
                override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText? = null
                override fun getExtractedText(request: ExtractedTextRequest?, flags: Int): android.view.inputmethod.ExtractedText? {
                    extracts++
                    return super.getExtractedText(request, flags)
                }
            }
        }
        for ((mode, letter) in listOf(0 to "b", 2 to "a")) {
            prefs.set("alternates", mode)
            val end = field.length()
            extracts = 0
            tap(letter)
            assertEquals(end + 1, field.selectionEnd)
            service.onUpdateSelection(end, end, end + 1, end + 1, -1, -1)
            assertTrue("At most one pre-edit and one post-edit extraction", extracts <= 2)
        }
        // A cursor move must still use the host's current text.
        field.setSelection(0)
        service.onUpdateSelection(field.length(), field.length(), 0, 0, -1, -1)
        val capital = view.descendants().single { it.contentDescription == "H" }
        tap("H")
        assertSame(capital, view.descendants().single { it.contentDescription == "h" })
        field.setSelection(0)
        service.onUpdateSelection(1, 1, 0, 0, -1, -1)
        tap("A")
        assertTrue(field.text.startsWith("AH"))
    }

    @Test fun rawangHoldsKeepDoubleVLiteralAndDoubleOUnchanged() {
        prefs.myanmar = false
        prefs.set("alternates", 2)
        val field = start(text = "a")
        tap("v", "v", "o", "o")
        assertEquals("avvö", field.text.toString())
        fun hold(label: String) = view.descendants().single { it.contentDescription == label }.performLongClick()
        assertTrue(hold("v"))
        assertTrue(hold("o"))
        assertEquals("avvöv̀ö", field.text.toString())
        field.setSelection(6)
        tap("Delete")
        assertEquals("avvöö", field.text.toString())
    }

    @Test fun rejectedTapCannotArmAnAlternateOnExistingText() {
        prefs.myanmar = false
        prefs.set("alternates", 2)
        val field = start(text = "a")
        field.filters = arrayOf(android.text.InputFilter.LengthFilter(1))
        tap("a", "a")
        assertEquals("a", field.text.toString())
    }

    @Test fun failedFinishCannotOverwriteTheLastSyllable() {
        val field = start { base -> object : InputConnectionWrapper(base, false) {
            override fun finishComposingText() = false
        } }
        tap("က", "ခ", "Space", "Delete")
        assertEquals("က", field.text.toString())
    }

    @Test fun oldKeyCannotSubmitAnotherField() {
        start()
        val old = view.descendants().first { it.contentDescription == "a" || it.contentDescription == "က" }
        service.onFinishInputView(true)
        val fresh = start()
        old.performClick()
        assertEquals("", fresh.text.toString())
    }

    private fun learnedWords(clear: Boolean = false): List<String> {
        var words: List<String>? = null
        WordStore.edit(activity, clear = clear) { items, ok -> assertTrue(ok); words = items }
        val deadline = System.nanoTime() + 15_000_000_000L
        while (words == null && System.nanoTime() < deadline) {
            shadowOf(android.os.Looper.getMainLooper()).idle()
            Thread.sleep(10)
        }
        return checkNotNull(words)
    }

    private fun withLearning(test: () -> Unit) {
        prefs.set("learn", true)
        try {
            test()
        } finally {
            WordStore.saveShortcuts(prefs, emptyList())
            assertEquals(emptyList<String>(), learnedWords(clear = true))
        }
    }

    @Test fun addressPicksStaySeparateFromWordsAndRequireTheOriginalField() {
        val email = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
        val url = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        prefs.set("suggest", false)
        val field = start(email)
        tap("m", "e", "@", "g")
        awaitSuggestion("gmail.com")
        tap("gmail.com")
        assertEquals("me@gmail.com", field.text.toString())
        start(email)
        tap("m", "e")
        awaitSuggestion("me@gmail.com")
        val old = view.descendants().single { it.contentDescription == "me@gmail.com" }
        val secret = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        old.performClick()
        assertEquals("", secret.text.toString())
        val site = start(url, "https://git")
        awaitSuggestion("github.com")
        tap("github.com")
        assertEquals("https://github.com", site.text.toString())
        assertFalse(prefs.text("addressHistory", "")!!.contains("https://"))
        start(url, "gm")
        awaitSuggestion("gmail.com")
        tap("gmail.com")
        start(email, "other@gm")
        awaitSuggestion("gmail.com")
        assertFalse(view.descendants().single { it.contentDescription == "gmail.com" }.isLongClickable)
        assertTrue(prefs.text("addressHistory", "")!!.lineSequence().any { it.endsWith(" gmail.com") })
        val draft = start(text = "Mail me at someone@g")
        awaitSuggestion("gmail.com")
        tap("gmail.com")
        assertEquals("Mail me at someone@gmail.com", draft.text.toString())
        assertFalse(prefs.text("addressHistory", "")!!.contains("someone"))
        start(email, "me")
        awaitSuggestion("me@gmail.com")
        assertTrue(view.descendants().single { it.contentDescription == "me@gmail.com" }.performLongClick())
        assertFalse(prefs.text("addressHistory", "")!!.contains("me@"))
        assertTrue(learnedWords(clear = true).isEmpty())
        assertNull(prefs.text("addressHistory", null))
    }

    @Test fun addressHistoryOnlyLearnsVerifiedManualInputAndRespectsOptOut() {
        val url = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        val email = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
        fun type(text: String) {
            for (ch in text) service.accept(Key(ch.toString()), null, false)
        }
        start(url)
        type("https://news.example.org/path?token=private")
        start(email, "pasted@example.or")
        type("g")
        start(url)
        type("https://username:password@example.org/private")
        start(email, options = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING)
        type("private@example.org")
        val saved = prefs.text("addressHistory", "")!!
        assertTrue(saved.endsWith("news.example.org"))
        for (secret in listOf("path", "token", "pasted", "username", "password", "private"))
            assertFalse(saved.contains(secret))
        prefs.set("rememberAddresses", false)
        start(email)
        type("me@g")
        awaitSuggestion("gmail.com")
        tap("gmail.com")
        val field = start(url, "news")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(120, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertFalse(has("news.example.org"))
        assertEquals("news", field.text.toString())
        assertEquals(saved, prefs.text("addressHistory", ""))
        prefs.set("addressSuggestions", false)
        start(url, "git")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(120, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertFalse(has("github.com"))
    }

    @Test fun privateAndContactCompletionsUseOnlyBundledWords() = withLearning {
        prefs.myanmar = false
        WordStore.saveShortcuts(prefs, listOf(Shortcut("hel", "secret")))
        for (variation in listOf(0, InputType.TYPE_TEXT_VARIATION_PERSON_NAME, InputType.TYPE_TEXT_VARIATION_POSTAL_ADDRESS)) {
            val field = start(InputType.TYPE_CLASS_TEXT or variation,
                options = if (variation == 0) EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING else 0)
            tap("h", "e", "l")
            awaitSuggestion("hello")
            assertFalse(view.descendants().any { it.contentDescription == "secret" })
            tap("hello")
            assertEquals("hello", field.text.toString())
        }
        assertTrue(learnedWords().isEmpty())
    }

    @Test fun noteAndSearchFlagsAllowDictionaryTapsWithoutPersonalEdits() = withLearning {
        prefs.myanmar = false
        prefs.set("autoReplace", true)
        WordStore.saveShortcuts(prefs, listOf(Shortcut("hel", "Private expansion")))
        WordStore.record(activity, "Helcanary", null, typed = false, explicit = true)
        val field = start(keepNote)
        tap("H", "e", "l")
        awaitSuggestion("Hello")
        assertFalse(view.descendants().any { it.contentDescription == "Helcanary" })
        tap("Hello")
        assertEquals("Hello", field.text.toString())
        val title = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS)
        tap("h", "e", "l")
        awaitSuggestion("hello")
        tap("Space")
        assertEquals("hel ", title.text.toString())
        prefs.myanmar = true
        val search = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_AUTO_COMPLETE,
            text = "မင်္ဂ", options = EditorInfo.IME_ACTION_SEARCH)
        awaitSuggestion("မင်္ဂလာပါ")
        tap("မင်္ဂလာပါ")
        assertEquals("မင်္ဂလာပါ", search.text.toString())
        assertEquals(listOf("Helcanary"), learnedWords())
    }

    @Test fun mappedPrefixCompletesOnlyTheCurrentWord() = withLearning {
        prefs.myanmar = false
        val field = start(text = "book a ")
        tap("t")
        awaitSuggestion("table")
        tap("table")
        assertEquals("book a table", field.text.toString())
    }

    @Test fun joinedBurmeseLearnsOnlyConfirmedRunsAndAppendsOnce() = withLearning {
        prefs.myanmar = true
        val field = start()
        repeat(2) { tap("အ", "ိ", "မ", "်", "လ", "ာ", "မ", "ယ", "်", "Space") }
        assertEquals("အိမ်လာမယ် ".repeat(2), field.text.toString())
        assertEquals(setOf("အိမ်", "လာမယ်"), learnedWords().toSet())
        tap("အ")
        awaitSuggestion("အိမ်လာမယ်")
        tap("အိမ်လာမယ်")
        assertEquals("အိမ်လာမယ် ".repeat(2) + "အိမ်လာမယ်", field.text.toString())
        tap("Space", "အ", "ိ", "မ", "်")
        awaitSuggestion("လာမယ်")
        tap("လာမယ်")
        assertEquals("အိမ်လာမယ် ".repeat(3) + "အိမ်လာမယ်", field.text.toString())
    }

    @Test fun personalPredictionsChainAcrossTypedAndAcceptedWords() = withLearning {
        prefs.myanmar = false
        val field = start()
        fun type(text: String) {
            for (letter in text) tap(if (letter == ' ') "Space" else letter.toString())
        }
        repeat(3) { type(if (it == 0) "Fairway technology page " else "fairway technology page ") }
        type("fairway ")
        awaitSuggestion("technology")
        tap("technology")
        awaitSuggestion("page")
        tap("page")
        assertTrue(field.text.endsWith("fairway technology page"))
    }

    @Test fun personalPredictionsLearnMixedTypingAndIgnoreAnImmediatelyDeletedPick() = withLearning {
        prefs.myanmar = false
        val field = start()
        tap("H", "e", "l")
        awaitSuggestion("Hello")
        tap("Hello", "Delete")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(750, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertTrue(learnedWords().isEmpty())
        tap("Space", "p", "a", "g", "e", "Switch to Burmese", "က", "ု", "ိ", "Space")
        assertTrue(field.text.endsWith("page ကို "))
        tap("Switch to English", "P", "a", "g", "e", "Switch to Burmese", "က", "ိ", "ု", "Space")
        assertTrue("ကို" in learnedWords())
        tap("Switch to English", "P", "a", "g", "e", "Space")
        awaitSuggestion("ကို")
        tap("ကို")
        assertTrue(field.text.endsWith("Page ကို"))
    }

    @Test
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun emojiSuggestionAppendsAfterCompositionAndRechecksTheCaret() {
        val field = start()
        tap("ခ", "ျ", "စ", "်", "တ", "ယ", "်")
        awaitSuggestion("❤️")
        tap("❤️")
        assertEquals("ချစ်တယ်❤️", field.text.toString())
        assertEquals(listOf("❤️"), prefs.recentEmoji)
        tap("Space", "Switch to English", "T", "h", "a", "n", "k", "s")
        awaitSuggestion("🙏")
        val original = field.text.toString()
        field.setSelection(0)
        tap("🙏")
        assertEquals(original, field.text.toString())
        assertEquals(listOf("❤️"), prefs.recentEmoji)
    }

    @Test fun wordTapsPreserveTheDraftWhenSelectionIsPublishedAtBatchEnd() {
        prefs.myanmar = false
        val commits = mutableListOf<String>()
        val selections = mutableListOf<Pair<Int, Int>>()
        val field = start(keepNote, text = "Draft. ") { ic ->
            object : InputConnectionWrapper(ic, false) {
                private var pending: Pair<Int, Int>? = null
                override fun setSelection(start: Int, end: Int): Boolean {
                    selections.add(start to end)
                    pending = start to end
                    return true
                }
                override fun endBatchEdit(): Boolean {
                    pending?.let { (start, end) -> super.setSelection(start, end) }
                    pending = null
                    return super.endBatchEdit()
                }
                override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                    commits.add(text.toString())
                    return super.commitText(text, newCursorPosition)
                }
            }
        }
        tap("I")
        service.onUpdateSelection(7, 7, 8, 8, -1, -1)
        awaitSuggestion("I'll")
        tap("I'll")
        assertEquals(listOf("I", "'ll"), commits)
        assertTrue(selections.isEmpty())
        assertEquals("Draft. I'll", field.text.toString())
        service.onUpdateSelection(8, 8, field.selectionStart, field.selectionEnd, -1, -1)
        tap("Space", "t", "e", "h")
        awaitSuggestion("the")
        tap("the", "Space")
        assertEquals(listOf(12 to 15), selections)
        assertEquals("Draft. I'll the ", field.text.toString())
        assertEquals(field.length(), field.selectionStart)
        assertEquals(field.length(), field.selectionEnd)
    }

    @Test fun ignoredCorrectionCanBeTappedAgainWithoutReplacingTheDraft() {
        prefs.myanmar = false
        var attempts = 0
        val field = start(text = "Draft teh") { ic ->
            object : InputConnectionWrapper(ic, false) {
                override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                    if (text.toString() == "the" && ++attempts == 1) return true
                    return super.commitText(text, newCursorPosition)
                }
            }
        }
        awaitSuggestion("the")
        tap("the")
        assertEquals(1, attempts)
        assertEquals("Draft teh", field.text.toString())
        assertEquals(field.length(), field.selectionStart)
        assertEquals(field.length(), field.selectionEnd)
        awaitSuggestion("the")
        tap("the", "Space")
        assertEquals(2, attempts)
        assertEquals("Draft the ", field.text.toString())
    }

    @Test fun selectedSuggestionSeparatesTheNextAlternateExactlyOnce() {
        prefs.myanmar = false
        prefs.set("alternates", 2)
        val field = start()
        tap("H", "e", "l")
        awaitSuggestion("Hello")
        tap("Hello")
        assertEquals("Hello", field.text.toString())
        assertTrue(view.descendants().none { it.contentDescription == "Undo" })
        tap("a", "a")
        assertEquals("Hello ă", field.text.toString())
    }

    private fun awaitSuggestion(label: String) {
        val clock = org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper())
        clock.idleFor(100, java.util.concurrent.TimeUnit.MILLISECONDS)
        val deadline = System.nanoTime() + 30_000_000_000L
        while (view.descendants().none { it.contentDescription == label } &&
            System.nanoTime() < deadline) {
            Thread.sleep(10)
            clock.idle()
        }
        assertTrue("Missing $label", view.descendants().any { it.contentDescription == label })
    }

    @Test
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @org.robolectric.annotation.Config(qualifiers = "w360dp-h780dp")
    fun emojiRowKeepsTapPositionsAndRespectsHistoryAndPrivateFields() {
        prefs.set("emojiRow", true)
        prefs.set("numbers", true)
        val field = start()
        tap("Saved Text", "Add text", "Cancel", "Close panel")
        awaitSuggestion("red heart")
        fun buttons() = view.descendants().filterIsInstance<org.eimg.mboard.ui.EmojiRow>()
            .single().descendants().filterIsInstance<TextView>().toList()
        val defaults = buttons()
        assertEquals(8, defaults.map { it.text.toString() }.distinct().size)
        assertTrue(prefs.recentEmoji.isEmpty())
        tap("က", "red heart", "red heart")
        assertEquals("က❤️❤️", field.text.toString())
        assertEquals(defaults, buttons())
        assertEquals(listOf("❤️"), prefs.recentEmoji)
        start()
        awaitSuggestion("red heart")
        assertEquals("❤️", buttons().first().text.toString())
        val stale = buttons().first()
        val password = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        stale.performClick()
        assertEquals("", password.text.toString())
        assertEquals(0, (view as Keys).emojiRowHeight)
        start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PERSON_NAME)
        assertEquals(0, (view as Keys).emojiRowHeight)
        start(options = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING)
        assertEquals(0, (view as Keys).emojiRowHeight)
        prefs.set("rememberEmoji", false)
        start()
        awaitSuggestion("red heart")
        assertEquals(defaults.map { it.text.toString() }, buttons().map { it.text.toString() })
        tap("face with tears of joy")
        assertEquals("❤️", prefs.data.getString("recents", null))
    }

    @Test
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @org.robolectric.annotation.Config(qualifiers = "w360dp-h780dp")
    fun emojiTapStopsIfFinishingCompositionSwitchesEditors() {
        prefs.set("emojiRow", true)
        var next: EditText? = null
        var switchOnFinish = false
        val first = start { base -> object : InputConnectionWrapper(base, false) {
            override fun finishComposingText(): Boolean {
                val finished = super.finishComposingText()
                if (switchOnFinish) {
                    switchOnFinish = false
                    next = start()
                }
                return finished
            }
        } }
        awaitSuggestion("red heart")
        tap("က")
        switchOnFinish = true
        tap("red heart")
        assertEquals("က", first.text.toString())
        assertEquals("", checkNotNull(next).text.toString())
        assertTrue(prefs.recentEmoji.isEmpty())

        lateinit var host: SwitchingHost
        val current = start(text = "keep ") { SwitchingHost(it).also { wrapper -> host = wrapper } }
        awaitSuggestion("red heart")
        tap("က")
        host.afterFinish = { host.setSelection(0, 4) }
        tap("red heart")
        assertEquals("keep က", current.text.toString())
        assertTrue(prefs.recentEmoji.isEmpty())
    }

    @Test fun regionalCompletionsFollowTheActiveKeyboard() {
        for (language in RegionalLanguage.entries) prefs.set(language.code, true)
        val field = start()
        tap("Switch to English", "Switch to Shan", "မ")
        awaitSuggestion("မႂ်ႇသုင်")
        tap("မႂ်ႇသုင်")
        for ((key, choice) in listOf("။" to "ꧦ", "ၸ" to "ၹ", "ၺ" to "႟")) {
            if (key == "ၸ") tap("ႄ")
            val cap = view.descendants().single { it.contentDescription == key }
            val action = cap.createAccessibilityNodeInfo().actionList.single { it.label == choice }
            assertTrue(cap.performAccessibilityAction(action.id, null))
        }
        assertEquals("မႂ်ႇသုင်ꧦၹႄ႟", field.text.toString())
        tap("Space", "Switch to Mon", "တ")
        awaitSuggestion("တ္ၚဲ")
        tap("တ္ၚဲ", "Space", "Switch to S’gaw Karen", "တ")
        awaitSuggestion("တၢ်ဘျုး")
        tap("တၢ်ဘျုး", "Space", "Switch to Eastern Pwo Karen", "ၯ", "ာ", "င", "်", "ႋ")
        tap("Space", "Switch to Western Pwo Karen", "Shift", "ၦ", "ၧ", "ၪ", "့")
        assertTrue(field.text.endsWith("ၦၧၪ့"))
        tap("Delete", "Switch to Ta’ang", "Switch to Pa’O", "Switch to Burmese", "က")
        assertEquals("မႂ်ႇသုင်ꧦၹႄ႟ တ္ၚဲ တၢ်ဘျုး ၯာင်ႋ ၦၧၪက", field.text.toString())
    }

    @Test fun singleLayoutAndEmptySelectionRestoreBurmese() {
        prefs.set("englishEnabled", false) // From the former Keyboard tools switch.
        prefs.set("paO", true) // Existing extension preference.
        prefs.set("paliSanskrit", true)
        Robolectric.buildActivity(org.eimg.mboard.ui.RegionalLanguages::class.java).setup().use { activity ->
            fun toggle(name: String) = activity.get().window.decorView.descendants()
                .filterIsInstance<android.widget.Switch>().single { it.text.startsWith(name) }
            val burmese = toggle("ဗမာ")
            val english = toggle("English")
            val paO = toggle("ပအိုဝ်ႏ")
            val taAng = toggle("တအာင်း")
            assertFalse(english.isChecked)
            val pali = toggle("ပါဠိ")
            burmese.performClick()
            assertTrue(paO.isEnabled && paO.isChecked)
            assertTrue(pali.isEnabled && prefs.paliSanskrit)
            start()
            assertEquals(listOf("Pa’O"), service.languages.map { it.label })
            taAng.performClick()
            paO.performClick()
            val field = start()
            assertEquals(listOf("Ta’ang"), service.languages.map { it.label })
            assertFalse(view.descendants().any { it.contentDescription?.startsWith("Switch to ") == true })
            tap("က", "ဴ")
            assertEquals("ကဴ", field.text.toString())
            start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS)
            assertEquals("English", service.currentLanguage.label)
            assertTrue(service.languages.any { it.label == "Burmese" })
            start()
            assertEquals("Ta’ang", service.currentLanguage.label)
            english.performClick()
            service.onStartInputView(service.currentInputEditorInfo, false)
            assertEquals(listOf("English", "Ta’ang"), service.languages.map { it.label })
            tap("Switch to English", "Switch to Ta’ang")
            taAng.performClick()
            service.onStartInputView(service.currentInputEditorInfo, false)
            assertEquals("English", service.currentLanguage.label)
            assertEquals(1, service.languages.size)
            assertFalse(pali.isEnabled)
            assertTrue(pali.isChecked)
            assertFalse(prefs.paliSanskrit)
            english.performClick()
            assertTrue(burmese.isChecked)
            assertTrue(pali.isEnabled && prefs.paliSanskrit)
            burmese.performClick()
            assertTrue(burmese.isChecked)
            service.onStartInputView(service.currentInputEditorInfo, false)
            assertEquals(listOf("Burmese"), service.languages.map { it.label })
            tap("သ", "ဋ")
        }
    }

    @Test fun regionalTypingWithoutEnglishAndDisablingTheCurrentKeyboard() {
        prefs.set("shn", true)
        prefs.set("mnw", true)
        prefs.set("englishEnabled", false)
        val field = start()
        assertEquals(listOf("Burmese", "Shan", "Mon"), service.languages.map { it.label })
        service.switchLanguage(service.adjacentLanguage(previous = true))
        assertEquals("Mon", service.currentLanguage.label)
        val comma = view.descendants().single { it.contentDescription == "၊" }
        assertTrue(comma.createAccessibilityNodeInfo().actionList.any { it.label == "Emoji" })
        service.switchLanguage(service.languages.first())
        tap("Switch to Shan", "ၵ", "Shift", "ႂ", "Shift", "ႃ", "ႇ", "Delete")
        assertEquals("ၵႂႃ", field.text.toString())
        tap("Space", "Switch to Mon", "မ", "န", "်", "Space", "တ", "Shift", "္", "ၚ", "Shift", "ဲ")
        tap("Space", "မ", "Shift", "ၞ", "ိ", "ဟ", "်")
        assertEquals("ၵႂႃ မန် တ္ၚဲ မၞိဟ်", field.text.toString())
        val reopened = start()
        tap("Shift", "ၜ")
        prefs.set("mnw", false)
        service.onStartInputView(service.currentInputEditorInfo, false)
        tap("က", "Switch to Shan", "မ")
        assertEquals("ၜကမ", reopened.text.toString())
    }

    @Test fun burmeseSpellingAcrossShiftAndNumberRow() {
        prefs.set("numbers", true)
        val field = start()
        val ka = view.descendants().single { it.contentDescription == "က" }
        assertTrue(ka.isLongClickable)
        tap("Shift")
        assertSame(ka, view.descendants().single { it.contentDescription == "ဥ" })
        assertFalse(ka.isLongClickable)
        tap("ဉ")
        assertEquals("က", ka.contentDescription)
        assertTrue(ka.isLongClickable)
        tap("ပ", "မ", "ာ", "Space", "၄", "င", "်", "း", "Space",
            "၀", "င", "်", "Space", "၂", "ဝ", "၂", "၆")
        assertEquals("ဥပမာ ၎င်း ဝင် ၂၀၂၆", field.text.toString())
        assertTrue(ka.performLongClick())
        assertTrue(field.text.endsWith("ဥ"))
    }

    @Test fun paliSanskritPreferenceRefreshesAlternateActionsBetweenFields() {
        fun ra() = view.descendants().single { it.contentDescription == "ရ" }
        fun repha() = ra().createAccessibilityNodeInfo().actionList.singleOrNull { it.label == "ရေဖ" }
        start()
        assertNull(repha())
        Robolectric.buildActivity(org.eimg.mboard.ui.RegionalLanguages::class.java).setup().use { controller ->
            val toggle = controller.get().window.decorView.descendants().filterIsInstance<android.widget.Switch>()
                .single { it.text.contains("သက္ကတ") }
            toggle.performClick()
            assertTrue(prefs.paliSanskrit)
            val field = start()
            assertTrue(ra().performAccessibilityAction(requireNotNull(repha()).id, null))
            tap("က")
            assertEquals("ရ်္က", field.text.toString())
            toggle.performClick()
            start()
            assertNull(repha())
        }
    }

    @Test fun taAngCompositionAndToneDeletion() {
        assertFalse(prefs.flag("taAng"))
        Robolectric.buildActivity(org.eimg.mboard.ui.RegionalLanguages::class.java).setup().use { controller ->
            controller.get().window.decorView.descendants().filterIsInstance<android.widget.Switch>()
                .single { it.text.startsWith("တအာင်း") }.performClick()
            prefs.set("paO", true)
            prefs.set("paliSanskrit", true)
            prefs.set("alternates", 1)
            assertTrue(prefs.flag("taAng"))
            val field = start()
            assertTrue(view.descendants().any { it.contentDescription == "သ" })
            assertFalse(view.descendants().any { it.contentDescription == "ႏ" })
            tap("Switch to English", "Switch to Ta’ang")
            assertEquals("ဟံမ်းတအာင်း", service.currentLanguage.title)
            tap("ေ", "ႎ", "Shift", "ႏ")
            assertEquals("ႎေႏ", field.text.toString())
            tap("Delete")
            for ((key, tone) in listOf("ည" to "ႇ", "ယ" to "ႈ", "း" to "ႏ")) {
                tap(key, key)
                assertEquals("ႎေ" + tone, field.text.toString())
                tap("Delete")
            }
            for ((key, tone) in listOf("့" to "ႇ", "း" to "ႈ")) {
                val cap = view.descendants().single { it.contentDescription == key }
                val action = cap.createAccessibilityNodeInfo().actionList.single { it.label == tone }
                assertTrue(cap.performAccessibilityAction(action.id, null))
                assertEquals("ႎေ" + tone, field.text.toString())
                tap("Delete")
                assertEquals("ႎေ", field.text.toString())
            }
            tap("Space", "Shift", "သ", "ူ", "Shift", "သ", "ည", "်")
            assertEquals("ႎေ သူသည်", field.text.toString())
            assertTrue(view.descendants().single { it.contentDescription == "ႎ" }.performLongClick())
            tap("ဋ", "က", "ဴ", "Shift", "ႈ")
            assertEquals("ႎေ သူသည်သဋကဴႈ", field.text.toString())
            tap("Delete", "Delete")
            assertEquals("ႎေ သူသည်သဋက", field.text.toString())
            val cap = view.descendants().single { it.contentDescription == "ႎ" }
            val ssa = cap.createAccessibilityNodeInfo().actionList.single { it.label == "ဿ" }
            assertTrue(cap.performAccessibilityAction(ssa.id, null))
            assertEquals("ႎေ သူသည်သဋကဿ", field.text.toString())
            tap("Space", "ႎ", "ႎ", "ူ")
            assertEquals("ႎေ သူသည်သဋကဿ သူ", field.text.toString())
            tap("Switch to Pa’O", "သ", "ုံ", "ႏ", "ꩻ")
            assertTrue(field.text.endsWith("သုံႏꩻ"))
        }
    }

    @Test fun paOTonesAndPunctuationFollowThePreference() {
        assertFalse(prefs.flag("paO"))
        Robolectric.buildActivity(org.eimg.mboard.ui.RegionalLanguages::class.java).setup().use { controller ->
            val toggle = controller.get().window.decorView.descendants().filterIsInstance<android.widget.Switch>()
                .single { it.text.startsWith("ပအိုဝ်ႏ") }
            toggle.performClick()
            assertFalse(prefs.paliSanskrit)
            val field = start()
            assertEquals("Burmese", service.currentLanguage.label)
            tap("Switch to English", "Switch to Pa’O")
            assertEquals("ပအိုဝ်ႏ", service.currentLanguage.title)
            tap("ပ", "အ", "ိ", "ု", "ဝ", "်", "ႏ")
            assertEquals("ပအိုဝ်ႏ", field.text.toString())
            tap("Delete")
            assertEquals("ပအိုဝ်", field.text.toString())
            tap("ႏ", "၊", "က", "ꩻ", "။")
            for (tone in listOf("ႏ", "ꩻ")) {
                assertTrue(view.descendants().single { it.contentDescription == tone }.performLongClick())
            }
            assertEquals("ပအိုဝ်ႏ၊ကꩻ။ဋ၏", field.text.toString())
            for ((key, shortcut) in listOf("ရ" to "့ႏ", "ဂ" to "ုဲ")) {
                tap("က")
                val cap = view.descendants().single { it.contentDescription == key }
                val action = cap.createAccessibilityNodeInfo().actionList.single { it.label == shortcut }
                assertTrue(cap.performAccessibilityAction(action.id, null))
            }
            assertEquals("ပအိုဝ်ႏ၊ကꩻ။ဋ၏က့ႏကုဲ", field.text.toString())
            toggle.performClick()
            val plain = start()
            tap("၊", "။")
            assertEquals("၊။", plain.text.toString())
        }
    }

    @Test fun doubleTapWaRevisesTheActiveSyllable() {
        prefs.set("alternates", 1)
        val field = start()
        tap("ေ", "က", "ဝ")
        assertEquals("ကေဝ", field.text.toString())
        tap("ဝ", "း")
        assertEquals("ကွေး", field.text.toString())
        tap("ပ", "ါ", "ဝ", "ဝ")
        assertEquals("ကွေးပွါ", field.text.toString())
        tap("ဝ")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(310, java.util.concurrent.TimeUnit.MILLISECONDS)
        tap("ဝ", "ု", "ိ")
        assertEquals("ကွေးပွါဝဝို", field.text.toString())
    }

    @Test fun literalBurmeseAlternatesReplaceTheMarkedTapAndFinishIt() {
        prefs.set("alternates", 1)
        val field = start()
        var expected = ""
        for ((key, alternate) in listOf("မ" to "၎င်း", "ပ" to "၌", "င" to "၍")) {
            tap(key)
            assertEquals(expected + key, field.text.toString())
            tap(key)
            expected += alternate
            assertEquals(expected, field.text.toString())
            assertEquals(-1, android.view.inputmethod.BaseInputConnection.getComposingSpanStart(field.text))
        }
        tap("က", "က")
        assertEquals(expected + "ဥ", field.text.toString())
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun literalAlternateCannotFinishTheNextPendingVowel() {
        prefs.set("alternates", 1)
        lateinit var next: EditText
        val first = start { base ->
            object : InputConnectionWrapper(base, false) {
                override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean {
                    val result = super.setComposingText(text, newCursorPosition)
                    if (text.toString() == "၌") {
                        next = start()
                        tap("ေ")
                    }
                    return result
                }
            }
        }
        tap("ပ", "ပ", "က")
        assertEquals("၌", first.text.toString())
        assertEquals("ကေ", next.text.toString())
    }

    @Test fun literalBurmeseAlternatesRespectTimingAndTheOriginalSegment() {
        prefs.set("alternates", 2)
        val field = start()
        tap("မ")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(310, java.util.concurrent.TimeUnit.MILLISECONDS)
        tap("မ")
        assertEquals("မမ", field.text.toString())
        tap("ေ", "ပ", "ပ")
        assertEquals("မမ\u200Cေ၌", field.text.toString())
        prefs.set("alternates", 0)
        tap("င", "င")
        assertEquals("မမ\u200Cေ၌ငင", field.text.toString())
    }

    @Test fun rapidDeleteKeepsTheStripStableButRevokesOldTaps() {
        prefs.myanmar = false
        WordStore.saveShortcuts(prefs, listOf(Shortcut("abcd", "FullWord"), Shortcut("ab", "ShortWord")))
        var reads = 0
        val field = start(text = "abcd") { base -> object : InputConnectionWrapper(base, false) {
            override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int):
                android.view.inputmethod.SurroundingText? {
                reads++
                return super.getSurroundingText(beforeLength, afterLength, flags)
            }
            override fun sendKeyEvent(event: KeyEvent): Boolean {
                if (event.keyCode != KeyEvent.KEYCODE_DEL) return super.sendKeyEvent(event)
                return event.action != KeyEvent.ACTION_DOWN || deleteSurroundingText(1, 0)
            }
        } }
        val clock = shadowOf(android.os.Looper.getMainLooper())
        awaitSuggestion("FullWord")
        val original = view.descendants().single { it.contentDescription == "FullWord" }
        repeat(2) {
            val end = field.length()
            tap("Delete")
            service.onUpdateSelection(end, end, end - 1, end - 1, -1, -1)
            val beforeRepeat = reads
            clock.idleFor(68, java.util.concurrent.TimeUnit.MILLISECONDS)
            assertEquals("No lookup between repeats", beforeRepeat, reads)
            assertSame(original, view.descendants().firstOrNull { it.contentDescription == "FullWord" })
            assertFalse(view.descendants().any { it.contentDescription == "Saved Text" })
            original.performClick()
            assertEquals("abcd".take(end - 1), field.text.toString())
        }
        clock.idleFor(160, java.util.concurrent.TimeUnit.MILLISECONDS)
        awaitSuggestion("ShortWord")
        tap("ShortWord")
        assertEquals("ShortWord", field.text.toString())
        repeat(field.length()) { tap("Delete") }
        clock.idleFor(160, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals("", field.text.toString())
        assertTrue(view.descendants().any { it.contentDescription == "Saved Text" })
    }

    @Test fun immediateSpaceAcknowledgementDoesNotMoveTheShanSyllableStart() {
        prefs.set("shn", true)
        val field = start(text = "B A") { delegate ->
            object : InputConnectionWrapper(delegate, false) {
                override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                    val accepted = super.commitText(text, newCursorPosition)
                    if (text == " ") service.onUpdateSelection(1, 1, 2, 2, -1, -1)
                    return accepted
                }
            }
        }
        field.setSelection(1)
        tap("Switch to English", "Switch to Shan", "ႄ")
        assertEquals("B ႄ A", field.text.toString())
        service.onUpdateSelection(2, 2, 3, 3, 2, 3)
        tap("တ", "ႉ", "ႄ", "တ", "ႉ")
        assertEquals("B တႄႉတႄႉ A", field.text.toString())
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun finishingAPendingShanSignCannotReplaceANewSelection() {
        prefs.set("shn", true)
        prefs.set("englishEnabled", false)
        for (changed in listOf(false, true)) {
            val field = start(text = "ၼႆ")
            tap("Switch to Shan", "ႄ")
            assertEquals("ၼႆ\u200Cႄ", field.text.toString())
            if (changed) {
                // A host can replace the text before delivering onUpdateSelection.
                field.setText("keep this")
                field.setSelection(0, 4)
            }
            tap("Switch to Burmese")
            assertEquals(if (changed) "keep this" else "ၼႆႄ", field.text.toString())
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun finishingAPendingShanSignCannotDisconnectTheNextField() {
        prefs.set("shn", true)
        prefs.set("englishEnabled", false)
        lateinit var host: SwitchingHost
        start(text = "ၼႆ") { SwitchingHost(it).also { connection -> host = connection } }
        tap("Switch to Shan", "ႄ")
        lateinit var replacement: EditText
        host.afterRead = {
            replacement = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD, "safe")
        }
        service.onFinishInputView(true)
        assertEquals("safe", replacement.text.toString())
        tap("a")
        assertEquals("safea", replacement.text.toString())
    }

    @Test fun delayedAckCannotBreakTheNextSyllable() {
        val field = start()
        tap("က", "ေ")
        service.onUpdateSelection(0, 0, 1, 1, 0, 1)
        tap("ခ")
        assertEquals("ကခေ", field.text.toString())
    }

    @Test fun shortcutExpansionMustNeverEnterPersonalContext() = withLearning {
        prefs.myanmar = false
        prefs.set("autoReplace", true)
        WordStore.saveShortcuts(prefs, listOf(Shortcut("zz", "VioletCanary")))
        val field = start()
        tap("Z", "z", "Space", "h", "e", "l", "l", "o", "Space")
        assertEquals("VioletCanary hello ", field.text.toString())
        assertEquals(listOf("hello"), learnedWords())
        val file = activity.noBackupFilesDir.resolve("personal-words")
        assertFalse(file.readText(Charsets.ISO_8859_1).contains("violetcanary", ignoreCase = true))
    }

    @Test fun overlappingSentenceCapitalKeepsTheSecondFinger() {
        prefs.myanmar = false
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES)
        val second = view.descendants().single { it.contentDescription == "I" }
        second.isPressed = true
        tap("H")
        assertTrue(second.isPressed)
        second.performClick()
        assertEquals("Hi", field.text.toString())
    }

    private fun copyText(text: String, age: Long = 1000, sensitive: Boolean = false) {
        val clip = android.content.ClipData.newPlainText("test", text)
        if (sensitive) clip.description.extras = android.os.PersistableBundle().apply {
            putBoolean(android.content.ClipDescription.EXTRA_IS_SENSITIVE, true)
        }
        val clipboard = activity.getSystemService(android.content.ClipboardManager::class.java)
        clipboard.setPrimaryClip(clip)
        // Robolectric stamps clips with uptime. Android uses wall time.
        org.robolectric.util.ReflectionHelpers.callInstanceMethod<Void>(clip.description, "setTimestamp",
            org.robolectric.util.ReflectionHelpers.ClassParameter.from(Long::class.javaPrimitiveType!!,
                System.currentTimeMillis() - age))
    }

    // Robolectric stamps with uptime. Repair the timestamp before the IME's live listeners run.
    private fun historyClipboard(repeatTimestamp: () -> Long? = { null }): ClipboardManager {
        val clipboard = activity.getSystemService(ClipboardManager::class.java)
        clipboard.addPrimaryClipChangedListener {
            val description = clipboard.primaryClipDescription ?: return@addPrimaryClipChangedListener
            Thread.sleep(2) // Give successive copies distinct wall-clock milliseconds.
            org.robolectric.util.ReflectionHelpers.callInstanceMethod<Void>(description, "setTimestamp",
                org.robolectric.util.ReflectionHelpers.ClassParameter.from(Long::class.javaPrimitiveType!!,
                    repeatTimestamp() ?: System.currentTimeMillis()))
        }
        return clipboard
    }

    private fun historyRows() = view.descendants().filter { it.isLongClickable && it.isClickable &&
        it is android.widget.LinearLayout }.map { it.contentDescription.toString() }.toList()

    private fun pressPanel(text: String) {
        assertTrue(view.descendants().filterIsInstance<android.widget.Button>().single { it.text == text }.performClick())
    }

    @Test fun finishingOldInputCannotEnableClipboardHistoryInANewPrivateField() =
        checkPrivateSwitch { service.onFinishInput() }

    @Test fun restartingOldInputCannotEnableClipboardHistoryInANewPrivateField() =
        checkPrivateSwitch {
            // A same-connection restart releases the previous composing span.
            service.onStartInput(EditorInfo().apply { inputType = InputType.TYPE_CLASS_TEXT }, true)
        }

    private fun checkPrivateSwitch(action: () -> Unit) {
        historyClipboard()
        prefs.set("quickPaste", false)
        lateinit var host: SwitchingHost
        start { SwitchingHost(it).also { connection -> host = connection } }
        tap("က")
        host.afterFinish = {
            start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        }
        action()
        assertNull(host.afterFinish)
        copyText("private")
        start()
        tap("Saved Text")
        assertTrue(historyRows().isEmpty())
        copyText("public")
        assertEquals(listOf("public"), historyRows())
    }

    @Test fun restartingAnUnmarkedFieldCannotResetANewPendingVowel() {
        lateinit var host: SwitchingHost
        start { SwitchingHost(it).also { connection -> host = connection } }
        lateinit var next: EditText
        host.afterFinish = {
            next = start()
            tap("ေ")
        }
        service.onStartInput(EditorInfo().apply { inputType = InputType.TYPE_CLASS_TEXT }, true)
        tap("ခ")
        assertEquals("ခေ", next.text.toString())
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun selectionReadCannotReleaseAPendingVowelInANewField() {
        lateinit var host: SwitchingHost
        start { SwitchingHost(it).also { connection -> host = connection } }
        tap("က")
        lateinit var next: EditText
        host.afterRead = {
            next = start()
            tap("ေ")
        }
        service.onUpdateSelection(1, 1, 0, 0, -1, -1)
        tap("ခ")
        assertEquals("ခေ", next.text.toString())
    }

    @Test fun delayedClipboardNotificationCannotImportALockedCopyOrRestoreADeletedCopy() {
        var repeated: Long? = null
        val clipboard = historyClipboard { repeated }
        val lock = shadowOf(activity.getSystemService(android.app.KeyguardManager::class.java))
        prefs.set("quickPaste", false)
        start()
        tap("Saved Text")
        fun copy(text: String) = clipboard.setPrimaryClip(ClipData.newPlainText("test", text))
        lock.setIsDeviceLocked(true)
        copy("locked")
        repeated = clipboard.primaryClipDescription!!.timestamp
        lock.setIsDeviceLocked(false)
        copy("locked")
        assertTrue(historyRows().isEmpty())
        repeated = null
        copy("public")
        repeated = clipboard.primaryClipDescription!!.timestamp
        view.descendants().single { it.contentDescription == "public" }.performLongClick()
        pressPanel("Delete")
        copy("public")
        assertTrue(historyRows().isEmpty())
    }

    @Test fun dismissedRecentReviewCannotSaveOrDelete() {
        historyClipboard()
        prefs.set("quickPaste", false)
        start()
        copyText("temporary")
        tap("Saved Text")
        view.descendants().single { it.contentDescription == "temporary" }.performLongClick()
        fun button(label: String) = view.descendants().filterIsInstance<android.widget.Button>()
            .single { it.text == label }
        val save = button("Save")
        val delete = button("Delete")
        tap("Back")
        save.performClick()
        assertTrue(SavedText(activity).load()!!.isEmpty())
        delete.performClick()
        assertEquals(listOf("temporary"), historyRows())
        view.descendants().single { it.contentDescription == "temporary" }.performLongClick()
        pressPanel("Insert")
        tap("Undo saved text")
        assertEquals(listOf("temporary"), historyRows())
    }

    @Test fun replacedHistoryRowCannotInsertOrOpenAPreview() {
        historyClipboard()
        prefs.set("quickPaste", false)
        val field = start()
        copyText("first")
        tap("Saved Text")
        val old = view.descendants().single { it.contentDescription == "first" }
        copyText("second")
        old.performClick()
        old.performLongClick()
        assertEquals("", field.text.toString())
        assertEquals(listOf("second", "first"), historyRows())
        tap("first")
        assertEquals("first", field.text.toString())
    }

    @Test fun recentCopiesDefaultOnBoundedNewestFirstAndClearedOnDisable() {
        val clipboard = historyClipboard()
        fun copy(value: String) = clipboard.setPrimaryClip(ClipData.newPlainText("test", value))
        copy("before startup")
        assertFalse(prefs.data.contains(Prefs.HISTORY))
        assertTrue(prefs.clipboardHistory)
        prefs.set("quickPaste", false)
        start()
        tap("Saved Text")
        assertTrue(historyRows().isEmpty())
        for (i in 0..10) copy("sample $i")
        copy("sample 5")
        val expected = listOf(5) + (10 downTo 1).filter { it != 5 }
        assertEquals(expected.map { "sample $it" }, historyRows())
        val stale = view.descendants().single { it.contentDescription == "sample 5" }
        stale.performLongClick()
        prefs.set(Prefs.HISTORY, false)
        assertFalse(Prefs(activity).clipboardHistory)
        assertTrue(historyRows().isEmpty())
        assertFalse(view.descendants().any { it is TextView && it.text == "sample 5" })
        assertEquals("sample 5", clipboard.primaryClip!!.getItemAt(0).text)
        copy("while disabled")
        prefs.set(Prefs.HISTORY, true)
        assertTrue(historyRows().isEmpty())
        copy("after enabling")
        assertEquals(listOf("after enabling"), historyRows())
    }

    @Test
    @org.robolectric.annotation.Config(qualifiers = "w800dp-h1280dp-mdpi")
    fun tabletClipboardHistoryKeepsSeparateRowsAndSupportsUndo() {
        historyClipboard()
        prefs.set(Prefs.HISTORY, true)
        prefs.set("quickPaste", false)
        assertTrue(SavedText(activity).save(emptyList(), listOf(Snippet("Saved one"), Snippet("Saved two"))))
        val field = start()
        copyText("Recent")
        tap("Saved Text")
        layoutKeyboard(800, 1280)
        fun card(text: String) = view.descendants().single { it.contentDescription == text }
        val recent = card("Recent")
        val first = card("Saved one")
        val second = card("Saved two")
        assertNotSame(first.parent, recent.parent)
        assertEquals(first.top, second.top)
        assertEquals(first.width, recent.width)
        assertTrue(first.right < second.left)
        tap("Saved two")
        assertEquals("Saved two", field.text.toString())
        tap("Undo saved text", "Recent")
        assertEquals("Recent", field.text.toString())
    }

    @Test fun formattedCopiesUseOriginalTextForQuickPasteAndHistory() {
        val clipboard = historyClipboard()
        prefs.set(Prefs.HISTORY, true)
        val field = start()
        val text = "  ကခ & link\nSecond line  "
        val html = "<b>ကခ</b> &amp; <a href='https://example.org'>link</a><br>Second line"
        clipboard.setPrimaryClip(ClipData.newHtmlText("page", text, html))
        assertTrue(view.descendants().any { it is TextView && it.text == "ကခ & link Second line" })
        tap("Quick Paste")
        assertEquals(text, field.text.toString())
        tap("Undo", "Saved Text")
        assertEquals(listOf(text.trim()), historyRows())
        clipboard.setPrimaryClip(ClipData("note", arrayOf("text/markdown"), ClipData.Item("Note")))
        clipboard.setPrimaryClip(ClipData("page", arrayOf("text/plain", "text/html"), ClipData.Item(text, html)))
        assertEquals(listOf(text.trim(), "Note"), historyRows())
        tap(text.trim())
        assertEquals(text, field.text.toString())
        assertEquals(html, clipboard.primaryClip!!.getItemAt(0).htmlText)
        assertTrue(SavedText(activity).load()!!.isEmpty())
    }

    @Test fun quickPasteAndHistoryPreferCaptionsAndAcceptStandaloneWebLinks() {
        val clipboard = historyClipboard()
        val field = start()
        val link = Uri.parse("https://example.org/post?id=42%20a#reply")
        val http = Uri.parse("http://example.org/a")
        val international = Uri.parse("https://münchen.example/စာ")
        val clips = listOf(
            ClipData("post", arrayOf("text/plain", "text/uri-list"),
                ClipData.Item("စာ\nCaption", null, link)) to "စာ\nCaption",
            ClipData("picture", arrayOf("text/plain", "image/png"),
                ClipData.Item("Label", null, Uri.parse("content://test/clip"))) to "Label",
            ClipData.newRawUri("link", link) to link.toString(),
            ClipData.newRawUri("link", http) to http.toString(),
            ClipData.newRawUri("link", international) to international.toString()
        )
        for ((clip, expected) in clips) {
            clipboard.setPrimaryClip(clip)
            tap("Quick Paste")
            assertEquals(expected, field.text.toString())
            tap("Undo")
        }
        tap("Saved Text")
        assertEquals(clips.map { it.second }.reversed(), historyRows())
    }

    @Test fun longQuickPasteIsUndoableWithoutExpandingHistoryOrTruncating() {
        var repeated: Long? = null
        val clipboard = historyClipboard { repeated }
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE, text = "abc")
        field.setSelection(1, 2)
        val article = "ကခ👋".repeat(4096)
        clipboard.setPrimaryClip(ClipData.newPlainText("article", article))
        tap("Quick Paste")
        assertEquals("a${article}c", field.text.toString())
        tap("Undo")
        assertEquals("abc", field.text.toString())
        val oversized = ClipData.newPlainText("too long", article + "က")
        clipboard.setPrimaryClip(oversized)
        tap("Quick Paste")
        assertEquals("abc", field.text.toString())
        val hint = view.descendants().filterIsInstance<TextView>().single {
            it.accessibilityLiveRegion == View.ACCESSIBILITY_LIVE_REGION_POLITE && it.text.contains("Paste")
        }
        // A second notification for the same copy must not erase the instructions.
        repeated = clipboard.primaryClipDescription!!.timestamp
        clipboard.setPrimaryClip(oversized)
        assertNotNull(hint.parent)
        repeated = null
        clipboard.setPrimaryClip(ClipData.newPlainText("retry", article))
        assertNull(hint.parent)
        tap("Quick Paste", "Undo")
        tap("Saved Text")
        assertTrue(historyRows().isEmpty())
    }

    @Test fun historyCapturesCopiesBeforeFieldFocusButSkipsRestrictedEditors() {
        val clipboard = historyClipboard()
        prefs.set("quickPaste", false)
        val fallback = android.view.inputmethod.BaseInputConnection(View(activity), false)
        input.bindInput(InputBinding(fallback, null, 0, 0))
        input.startInput(null, EditorInfo())
        copyText("Copied while browsing")
        // Chrome sets both presentation flags even on a page with no active text editor.
        val pageFlags = EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        input.startInput(null, EditorInfo().apply { imeOptions = pageFlags })
        clipboard.setPrimaryClip(ClipData.newHtmlText("page", "Article", "<b>Article</b>"))
        input.startInput(android.view.inputmethod.BaseInputConnection(View(activity), false),
            EditorInfo().apply { imeOptions = pageFlags })
        copyText("Unknown editor")
        input.startInput(null, EditorInfo().apply {
            imeOptions = pageFlags or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        })
        copyText("Private")
        start()
        tap("Saved Text")
        assertEquals(listOf("Article", "Copied while browsing"), historyRows())
    }

    @Test fun recentCopiesRejectPrivateSensitiveAndUnsupportedItems() {
        val clipboard = historyClipboard()
        prefs.set(Prefs.HISTORY, true)
        prefs.set("quickPaste", false)
        start(options = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING)
        copyText("private")
        start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        copyText("password")
        start()
        tap("Saved Text")
        copyText("secret", sensitive = true)
        copyText(" ")
        copyText("a\u0000b")
        copyText("a".repeat(4097))
        clipboard.setPrimaryClip(ClipData.newHtmlText("rich", "secret", "<b>secret</b>").apply {
            description.extras = android.os.PersistableBundle().apply {
                putBoolean(android.content.ClipDescription.EXTRA_IS_SENSITIVE, true)
            }
        })
        clipboard.setPrimaryClip(ClipData.newHtmlText("blank", " ", "<b>hidden</b>"))
        clipboard.setPrimaryClip(ClipData("blank", arrayOf("text/uri-list"),
            ClipData.Item(" ", null, Uri.parse("https://example.org"))))
        clipboard.setPrimaryClip(ClipData.newPlainText("invalid", "a\uD800b"))
        clipboard.setPrimaryClip(ClipData("intent", arrayOf("text/plain"),
            ClipData.Item("label", android.content.Intent(), null)))
        clipboard.setPrimaryClip(ClipData.newPlainText("two", "a").apply { addItem(ClipData.Item("b")) })
        for (uri in listOf("content://test/clip", "file:///tmp/test", "mailto:user@example.org",
            "https:///no-host", "https://bad host/path", "javascript:alert(1)")) {
            clipboard.setPrimaryClip(ClipData.newRawUri("uri", Uri.parse(uri)))
        }
        assertTrue(historyRows().isEmpty())
        copyText("safe")
        assertEquals(listOf("safe"), historyRows())
        val stale = view.descendants().single { it.contentDescription == "safe" }
        val other = start()
        stale.performClick()
        assertEquals("", other.text.toString())
        tap("Saved Text")
        assertEquals(listOf("safe"), historyRows())
    }

    @Test fun savedTextDraftMovesOnlyTheOriginalCopyAfterSave() {
        historyClipboard()
        prefs.set("quickPaste", false)
        start()
        copyText("original")
        tap("Saved Text")
        fun editCopy(text: String) {
            view.descendants().single { it.contentDescription == text }.performLongClick()
            pressPanel("Edit and save")
        }
        editCopy("original")
        tap("Cancel")
        assertEquals(listOf("original"), historyRows())
        editCopy("original")
        tap("Delete", "Save")
        assertEquals("origina", SavedText(activity).load()!!.single().text)
        assertEquals(listOf("origina"), historyRows())
        copyText("again")
        editCopy("again")
        copyText("again")
        tap("Delete", "Save")
        assertTrue("again" in historyRows())
        assertTrue(SavedText(activity).load()!!.any { it.text == "agai" })
    }

    @Test fun recentCopiesInsertUndoExpireAndMoveToPermanentStorageOnlyOnSave() {
        historyClipboard()
        prefs.set(Prefs.HISTORY, true)
        val field = start(text = "abc")
        field.setSelection(1, 2)
        copyText("  ကခ  ")
        assertTrue(view.descendants().any { it.contentDescription == "Quick Paste" })
        tap("Keyboard tools", "Saved Text", "ကခ")
        assertEquals("a  ကခ  c", field.text.toString())
        tap("Undo saved text")
        assertEquals("abc", field.text.toString())
        fun hold(key: String) = view.descendants().single { it.contentDescription == key }.performLongClick()
        hold("ကခ")
        assertTrue(SavedText(activity).load()!!.isEmpty())
        pressPanel("Save")
        assertEquals("  ကခ  ", SavedText(activity).load()!!.single().text)
        assertEquals(listOf("ကခ"), historyRows())
        copyText("remove")
        hold("remove")
        pressPanel("Delete")
        assertEquals(listOf("ကခ"), historyRows())
        copyText("expires")
        val expired = view.descendants().single { it.contentDescription == "expires" }
        expired.performLongClick()
        shadowOf(android.os.Looper.getMainLooper()).idleFor(1, java.util.concurrent.TimeUnit.HOURS)
        expired.performClick()
        assertEquals("abc", field.text.toString())
        assertEquals(listOf("ကခ"), historyRows())
        assertFalse(view.descendants().any { it is TextView && it.text == "Recently copied" })
        hold("ကခ")
        pressPanel("Pin")
        hold("Pinned, ကခ")
        tap("Delete saved text")
        assertTrue(SavedText(activity).load()!!.single().pinned)
        pressPanel("Delete")
        assertTrue(SavedText(activity).load()!!.isEmpty())
    }

    @Test fun customToolbarSwapsRemovesAndRestoresShortcutsThroughChevron() {
        val clipboard = historyClipboard()
        prefs.set("suggest", false)
        val field = start(text = "draft")
        fun item(name: String) = view.descendants().single { it.contentDescription == name }
        val wand = item("Refine")
        assertFalse(wand.isClickable)
        assertTrue(wand.performLongClick())
        assertTrue(item("Slot 3, Refine").isSelected)
        tap("Remove button", "Close panel")
        assertTrue(item("Language Tools").performLongClick())
        val second = item("Slot 2, Hide keyboard")
        val panel = view.descendants().filterIsInstance<ToolbarEditor>().single()
        fun savedChoice() = panel.descendants().single { it.contentDescription == "Saved Text" }
        val saved = savedChoice()
        tap("Saved Text") // Swap, then keep only Language Tools and Hide.
        assertSame(saved, savedChoice())
        assertSame(second, item("Slot 2, Hide keyboard"))
        assertTrue(saved.isSelected)
        tap("Remove button")
        tap("Close panel")
        assertEquals(listOf(ToolbarAction.TRANSLATE, ToolbarAction.HIDE), ToolbarAction.load(prefs, false))
        assertEquals(ToolbarAction.defaults(true), ToolbarAction.load(prefs, true))
        layoutKeyboard()
        assertTrue(item("Language Tools").left < item("Hide keyboard").left)
        clipboard.setPrimaryClip(ClipData.newPlainText("test", "hi"))
        item("Saved Text")
        tap("Show toolbar")
        item("Hide keyboard")
        item("Language Tools")
        clipboard.setPrimaryClip(ClipData.newPlainText("test", "again"))
        tap("Quick Paste", "Show toolbar")
        assertTrue(item("Hide keyboard").performLongClick())
        tap("Close panel", "Undo")
        assertEquals("draft", field.text.toString())
        assertTrue(item("Language Tools").performLongClick())
        tap("Remove button")
        tap("Slot 2, Hide keyboard")
        tap("Remove button")
        tap("Close panel")
        assertTrue(ToolbarAction.load(prefs, false).isEmpty())
        val logo = item("Keyboard tools")
        service.onUpdateSelection(5, 5, 5, 5, -1, -1)
        assertSame(logo, item("Keyboard tools"))
        copyText("paste")
        start()
        tap("Quick Paste", "Keyboard tools", "Customize Toolbar", "Close panel", "Undo")
        tap("Keyboard tools", "Customize Toolbar", "Slot 1, Add button", "လက်ရေး", "Close panel")
        assertTrue(item("လက်ရေး").performLongClick())
        tap("Reset to Default")
        tap("Close panel")
        assertTrue(item("Saved Text").isEnabled)
    }

    @Test fun movingCaretDuringToolbarCustomizationInvalidatesUndoEvenIfItMovesBack() {
        copyText("paste")
        val field = start()
        tap("Quick Paste", "Keyboard tools", "Customize Toolbar")
        field.setSelection(0)
        service.onUpdateSelection(5, 5, 0, 0, -1, -1)
        field.setSelection(5)
        service.onUpdateSelection(0, 0, 5, 5, -1, -1)
        tap("Close panel")
        assertFalse(view.descendants().any { it.contentDescription == "Undo" })
        assertEquals("paste", field.text.toString())
    }

    @Test fun quickPasteIsExplicitVerbatimAndUndoableEvenWithoutSuggestions() {
        prefs.set(Prefs.HISTORY, false)
        prefs.set("suggest", false)
        copyText("မင်္ဂလာပါ\nHello")
        val field = start(text = "ab")
        assertEquals("ab", field.text.toString())
        assertTrue(view.descendants().any { it.contentDescription == "Saved Text" })
        assertFalse(view.descendants().any { it is TextView && it.text.contains("Hello") })
        field.setSelection(1, 2)
        tap("Quick Paste")
        assertEquals("aမင်္ဂလာပါ\nHello", field.text.toString())
        tap("Undo")
        assertEquals("ab", field.text.toString())
        assertTrue(view.descendants().any { it.contentDescription == "Saved Text" })
        val url = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI)
        assertFalse(view.descendants().any { it.contentDescription == "Quick Paste" })
        assertEquals("", url.text.toString())
    }

    @Test fun hostPasteAndEditorActionsKeepShortcutsUntilTyping() {
        val clipboard = historyClipboard()
        prefs.myanmar = false
        val field = start()
        fun settle() {
            shadowOf(android.os.Looper.getMainLooper()).idleFor(200, java.util.concurrent.TimeUnit.MILLISECONDS)
            learnedWords()
        }
        fun checkToolbar() {
            settle()
            assertTrue(has("Language Tools"))
            assertFalse(has("Quick Paste"))
            assertFalse(has("Hello"))
        }
        settle()
        clipboard.setPrimaryClip(ClipData.newPlainText("test", "Hel"))
        assertTrue(field.onTextContextMenuItem(android.R.id.paste))
        assertEquals("Hel", field.text.toString())
        service.onUpdateSelection(0, 0, 3, 3, -1, -1)
        checkToolbar()
        tap("l")
        awaitSuggestion("Hello")
        // Selection alone can restore predictions. Replacing a different word
        // at the same offsets should leave the toolbar available.
        field.setSelection(0, 4)
        service.onUpdateSelection(4, 4, 0, 4, -1, -1)
        settle()
        field.setSelection(4)
        service.onUpdateSelection(0, 4, 4, 4, -1, -1)
        awaitSuggestion("Hello")
        field.text.replace(0, 4, "Hope")
        service.onUpdateSelection(4, 4, 4, 4, -1, -1)
        settle()
        field.text.replace(0, 4, "Hell")
        service.onUpdateSelection(4, 4, 4, 4, -1, -1)
        checkToolbar()
        field.text.replace(0, 4, "Hel")
        field.setSelection(3)
        service.onUpdateSelection(4, 4, 3, 3, -1, -1)
        checkToolbar()
        field.setSelection(2)
        service.onUpdateSelection(3, 3, 2, 2, -1, -1)
        settle()
        field.setSelection(3)
        service.onUpdateSelection(2, 2, 3, 3, -1, -1)
        awaitSuggestion("Hello")

        clipboard.setPrimaryClip(ClipData.newPlainText("test", "l"))
        tap("Keyboard tools", "Text editing", "Paste", "Close panel")
        assertEquals("Hell", field.text.toString())
        checkToolbar()
    }

    @Test fun newCopiesReplaceSuggestionsAndExpandedToolsWithoutChangingTheDraft() {
        val clipboard = historyClipboard()
        prefs.myanmar = false
        val field = start()
        fun edges(): List<Int> {
            layoutKeyboard()
            val bar = view.descendants().first { it.contentDescription == "Keyboard tools" }.parent as ViewGroup
            return listOf(bar.getChildAt(0).right, bar.getChildAt(bar.childCount - 1).left)
        }
        val idle = edges()
        tap("H", "e", "l")
        awaitSuggestion("Hello")
        assertEquals(idle, edges())
        tap("Show toolbar", "Language Tools", "Close panel", "Saved Text", "Close panel")
        shadowOf(android.os.Looper.getMainLooper()).idleFor(200, java.util.concurrent.TimeUnit.MILLISECONDS)
        learnedWords()
        assertTrue(has("Language Tools"))
        assertFalse(has("Hello"))
        assertEquals(idle, edges())
        field.setSelection(2)
        service.onUpdateSelection(3, 3, 2, 2, -1, -1)
        field.setSelection(3)
        service.onUpdateSelection(2, 2, 3, 3, -1, -1)
        awaitSuggestion("Hello")
        clipboard.setPrimaryClip(ClipData.newPlainText("test", "first"))
        checkAccentIcon("Quick Paste")
        tap("Show toolbar")
        assertTrue(view.descendants().any { it.contentDescription == "Hide keyboard" })
        clipboard.setPrimaryClip(ClipData.newPlainText("test", "second"))
        service.onUpdateSelection(3, 3, 3, 3, -1, -1)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(150, java.util.concurrent.TimeUnit.MILLISECONDS)
        assertEquals("Hel", field.text.toString())
        tap("Quick Paste")
        assertEquals("Helsecond", field.text.toString())
        tap("Undo")
        service.onUpdateSelection(9, 9, 3, 3, -1, -1)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(200, java.util.concurrent.TimeUnit.MILLISECONDS)
        learnedWords()
        assertTrue(has("Language Tools"))
        assertFalse(has("Hello"))
        tap("l")
        awaitSuggestion("Hello")
        clipboard.setPrimaryClip(ClipData.newPlainText("blank", " "))
        tap("Quick Paste")
        assertFalse(view.descendants().any { it.contentDescription == "Hello" })
        tap("Show toolbar")
        assertTrue(view.descendants().any { it.contentDescription == "Hide keyboard" })
        assertEquals("Hell", field.text.toString())
    }

    @Test fun previewExpiresOnTimeoutReopeningOrDisablingHistoryWithoutDisablingPaste() {
        val clipboard = historyClipboard()
        prefs.set(Prefs.HISTORY, true)
        start()
        fun copy() = clipboard.setPrimaryClip(ClipData.newPlainText("test", "temporary preview"))
        fun visible() = view.descendants().any { it is TextView && it.text == "temporary preview" }
        copy()
        assertTrue(visible())
        shadowOf(android.os.Looper.getMainLooper()).idleFor(10, java.util.concurrent.TimeUnit.SECONDS)
        assertFalse(visible())
        checkAccentIcon("Quick Paste")
        copy()
        assertTrue(visible())
        val field = start()
        assertFalse(visible())
        checkAccentIcon("Quick Paste")
        copy()
        assertTrue(visible())
        prefs.set(Prefs.HISTORY, false)
        assertFalse(visible())
        tap("Quick Paste")
        assertEquals("temporary preview", field.text.toString())
    }

    @Test fun quickPasteRejectsStaleSensitivePrivateAndDisabledOffers() {
        fun offered() = view.descendants().any { it.contentDescription == "Quick Paste" }
        copyText("expired", 61000)
        start()
        assertFalse(offered())
        copyText("secret", sensitive = true)
        start()
        assertFalse(offered())
        copyText("hello")
        start(options = EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING)
        assertFalse(offered())
        start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        assertFalse(offered())
        prefs.set("quickPaste", false)
        start()
        assertFalse(offered())
        prefs.set("quickPaste", true)
        val field = start()
        val old = view.descendants().single { it.contentDescription == "Quick Paste" }
        copyText("new", 100)
        old.performClick()
        assertEquals("", field.text.toString())
        val next = start()
        tap("က", "Delete")
        assertFalse(offered())
        assertEquals("", next.text.toString())
        start()
        assertFalse(offered())
    }

    @Test fun quickPasteExpiresAndSupportsUrlUndo() {
        copyText("recent", 55000)
        start()
        assertTrue(view.descendants().any { it.contentDescription == "Quick Paste" })
        shadowOf(android.os.Looper.getMainLooper()).idleFor(6, java.util.concurrent.TimeUnit.SECONDS)
        assertFalse(view.descendants().any { it.contentDescription == "Quick Paste" })
        copyText("a.com")
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI)
        checkAccentIcon("Quick Paste")
        tap("Quick Paste")
        assertEquals("a.com", field.text.toString())
        checkAccentIcon("Undo")
        tap("Undo")
        assertEquals("", field.text.toString())
    }

    @Test
    @org.robolectric.annotation.Config(qualifiers = "w1280dp-h800dp-land-mdpi")
    fun tabletPasteAndUndoRestorePenAndKeepFullSpacebar() {
        copyText("ကခ")
        val field = start()
        fun has(name: String) = view.descendants().any { it.contentDescription == name }
        for (action in listOf("Quick Paste", "Undo", "Symbols")) {
            layoutKeyboard(680, 800)
            if (action != "Symbols") checkAccentIcon(action)
            for (name in listOf("Move cursor left", "Move cursor right", "Open Emoji", "Open numpad"))
                assertFalse(name, has(name))
            assertEquals(action == "Symbols", has("လက်ရေး"))
            if (action == "Undo") {
                tap("Show toolbar")
                assertTrue(has("လက်ရေး"))
                // The full toolbar stays. The logo menu still leads back to Undo.
                tap("Keyboard tools", "Close panel")
            }
            tap(action)
        }
        assertTrue(has("Show numpad"))
        assertEquals("", field.text.toString())
        assertTrue(view.descendants().single { it.contentDescription == "လက်ရေး" }.performLongClick())
        tap("Text editing", "Close panel")
        for (width in listOf(680, 679, 680)) {
            layoutKeyboard(width, 800)
            assertEquals(width >= 680, has("Text editing"))
            assertTrue(has("Hide keyboard"))
            assertFalse(has("လက်ရေး"))
        }
    }

    @Test
    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    fun narrowSuggestionsKeepTheLiteralAndRestoreThreeAtFullWidth() {
        start()
        val titles = listOf("မြန်", "မြန်မာနိုင်ငံတော်", "“မြန်မာနိုင်ငံသား”")
        var picked: String? = null
        fun display(items: List<String>, last: Offer) {
            val choices = items.mapIndexed { i, title ->
                Tool(title, offer = if (i == items.lastIndex) last else Offer.WORD) { picked = title }
            }
            (view as Keys).toolbar(listOf(Tool("", "Menu", 0f, icon = R.drawable.mboard_mask)) +
                choices + listOf(Tool("", "Show toolbar", 0f, icon = R.drawable.ic_show_toolbar),
                    Tool("", "Dictation", 0f, icon = R.drawable.ic_toolbar_mic)))
        }
        display(titles, Offer.KEEP)
        for (width in listOf(600, 300, 600)) {
            layoutKeyboard(width)
            val visible = view.descendants().filterIsInstance<TextView>().filter {
                it.visibility == View.VISIBLE && it.contentDescription in titles
            }.toList()
            assertEquals(if (width == 300) titles.drop(1) else titles, visible.map { it.contentDescription })
            assertEquals(1, visible.map { it.textSize }.distinct().size)
            for (button in visible) {
                assertTrue(button.textSize >= service.dp(14))
                assertTrue(button.width >= service.dp(44))
            }
            for ((a, b) in visible.zipWithNext()) assertTrue(a.paddingRight + b.paddingLeft >= service.dp(10))
        }
        val words = listOf("internationally", "international", "internationalization")
        val menu = view.descendants().single { it.contentDescription == "Menu" }
        val oldWord = view.descendants().single { it.contentDescription == titles.first() }
        display(words, Offer.WORD)
        layoutKeyboard(420)
        assertSame(menu, view.descendants().single { it.contentDescription == "Menu" })
        oldWord.performClick()
        assertNull(picked)
        val pair = view.descendants().filterIsInstance<TextView>().filter {
            it.visibility == View.VISIBLE && it.contentDescription in words
        }.toList()
        assertEquals(words.take(2), pair.map { it.contentDescription })
        assertEquals(service.dp(17).toFloat(), pair.first().textSize, 0.1f)
        pair.first().performClick()
        assertEquals(words.first(), picked)
        val thanks = listOf("Thanksgivings", "Thanksgiving", "🙏")
        display(thanks, Offer.EMOJI)
        layoutKeyboard(300)
        val shown = view.descendants().filterIsInstance<TextView>().filter {
            it.visibility == View.VISIBLE && it.contentDescription in thanks
        }
        assertEquals(thanks.drop(1), shown.map { it.contentDescription }.toList())
    }

    @Test
    @org.robolectric.annotation.Config(qualifiers = "w1280dp-h800dp-land-mdpi")
    fun tabletSuggestionsShareTheToolbarAndSurviveNarrowing() {
        prefs.myanmar = false
        val field = start()
        layoutKeyboard(1280, 800)
        fun toolbarItem(name: String) = view.descendants().first { it.contentDescription == name }
        val anchors = listOf("Saved Text", "Hide keyboard", "Language Tools")
        val menu = toolbarItem("Keyboard tools").right
        val slot = toolbarItem("Saved Text").width
        assertTrue(slot > 0)
        for (key in anchors + "လက်ရေး") assertTrue(kotlin.math.abs(slot - toolbarItem(key).width) <= 1)
        tap("H", "e", "l")
        awaitSuggestion("Hello")
        layoutKeyboard(1280, 800)
        val suggestions = toolbarItem("Hello").parent as View
        assertEquals(menu, toolbarItem("Keyboard tools").right)
        assertTrue(toolbarItem("Saved Text").right <= suggestions.left)
        assertTrue(suggestions.right <= toolbarItem("Hide keyboard").left)
        fun has(name: String) = view.descendants().any { it.contentDescription == name }
        for (width in listOf(1280, 679, 680)) {
            layoutKeyboard(width, 800)
            assertEquals(width < 680, has("Show toolbar"))
            assertFalse(has("လက်ရေး"))
            for (name in listOf("Saved Text", "Hide keyboard", "Language Tools"))
                assertEquals(name, width >= 680, has(name))
            assertTrue(has("Hello"))
            assertEquals("Hel", field.text.toString())
        }
        tap("Hello")
        assertEquals("Hello", field.text.toString())
    }

    /** Hold the speaker: show the playback controls without starting. */
    private fun playbackControls() {
        assertTrue(view.descendants().single { it.contentDescription == "Read Aloud" }.performLongClick())
    }

    private fun pickSpeed(title: String) {
        tap("Playback speed")
        check(org.eimg.mboard.ui.ToolMenu.latest?.choose(title) == true) { "Missing $title" }
    }

    @Test fun readAloudSaveKeepsDraftAndSettingsWithoutPlayback() {
        stageVoice(activity, org.eimg.mboard.speech.ReadingVoice.HTET_MYAT)
        val sample = "ကျောင်း မြန်မာ။ Hello world."
        val field = start(text = sample)
        tap("Language Tools")
        playbackControls()
        pickSpeed("1.2×")
        tap("Save Audio")
        settle { has("Saved") }
        val item = org.eimg.mboard.speech.SavedReading.load(service).single()
        assertEquals(sample, item.text)
        assertEquals(1.2f, item.speed)
        assertFalse(item.audio(service).exists())
        pickSpeed("1×")
        assertTrue(view.descendants().single { it.contentDescription == "Save Audio" }.isEnabled)
        tap("Back to editing", "Close panel")
        assertEquals(sample, field.text.toString())
        item.delete(service)
    }

    @Test fun oversizedOfflineTranslationLeavesReaderAndSaveOnOriginalDraft() {
        stageVoice(activity, org.eimg.mboard.speech.ReadingVoice.HTET_MYAT)
        // Within the translator's 32 KiB output budget, above both reading limits.
        service.createTranslator = {
            Translator { _, _, _, report ->
                report(Status.Result(Translation("က".repeat(10001), false, false)))
                TranslationJob()
            }
        }
        val sample = "Hello world."
        val field = start(text = sample)
        tap("Language Tools")
        translate()
        val rejected = view.descendants().filterIsInstance<TextView>().any {
            it.text.toString() == org.eimg.mboard.speech.ReadingLimit.KEYBOARD.message
        }
        playbackControls()
        tap("Save Audio")
        settle { has("Saved") }
        val item = org.eimg.mboard.speech.SavedReading.load(service).single()
        assertTrue(rejected)
        assertEquals(sample, item.text)
        assertEquals(sample, field.text.toString())
        item.delete(service)
    }

    @Test fun workspaceCountsStacksRejectsExcessAndPicksTheVoiceLanguage() {
        val field = start(text = "ကျောင်း မြန်မာ။")
        tap("Language Tools")
        fun label(value: String) = view.descendants().filterIsInstance<TextView>().any { it.text.toString() == value }
        playbackControls()
        val setup = view.descendants().filterIsInstance<TextView>().first { it.text.toString() == "Choose a voice" }
        assertTrue(setup.performClick())
        val request = shadowOf(activity.application).nextStartedActivity
        assertEquals("org.eimg.mboard.ui.ReadingVoicesActivity", request.component?.className)
        assertNull(request.extras)
        assertNull(request.data)
        for ((text, name) in listOf("สวัสดี" to "Thai", "你好" to "Chinese", "日本語です" to "Japanese")) {
            copyText(text)
            tap("Back to editing", "Paste")
            playbackControls()
            assertTrue(label(service.getString(R.string.speech_voice_menu, name)))
            assertFalse(view.descendants().any { it.contentDescription == "Save Audio" && it.visibility == View.VISIBLE })
        }
        tap("Back to editing")
        copyText("မြန်".repeat(5000))
        tap("Paste")
        assertTrue(label("5,000 / 5,000"))
        copyText("မြန်".repeat(5001))
        tap("Paste")
        assertTrue(label(org.eimg.mboard.speech.ReadingLimit.KEYBOARD.message))
        assertTrue(label("မြန်".repeat(5000)))
        tap("Close panel")
        assertEquals("ကျောင်း မြန်မာ။", field.text.toString())
        val long = start()
        long.filters = emptyArray() // EditText stops at 5,000 characters by default.
        long.setText("က".repeat(5001))
        long.setSelection(long.length())
        service.onUpdateSelection(0, 0, long.length(), long.length(), -1, -1)
        tap("Keyboard tools", "Language Tools")
        assertTrue(label(org.eimg.mboard.speech.ReadingLimit.KEYBOARD.message))
        assertFalse(view.descendants().single { it.contentDescription == "Read Aloud" }.isEnabled)
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun disconnectDuringPreparationStopsSpeechAndLeavesDraftAlone() {
        grantLocalReceiverPermission()
        stageVoice(activity, org.eimg.mboard.speech.ReadingVoice.HTET_MYAT)
        val field = start(text = "မင်္ဂလာပါ။")
        tap("Language Tools", "Read Aloud")
        assertTrue(has("Pause"))
        activity.sendBroadcast(android.content.Intent(android.media.AudioManager.ACTION_AUDIO_BECOMING_NOISY))
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertTrue(has("Play"))
        tap("Play", "Stop playback")
        assertFalse(has("Pause"))
        tap("Close panel")
        assertEquals("မင်္ဂလာပါ။", field.text.toString())
    }

    @Test fun workspacePreservesDraftAndReadsClipboardOnlyWhenChosen() {
        val field = start(text = "မင်္ဂလာပါ။")
        fun labels() = view.descendants().filterIsInstance<TextView>().map { it.text.toString() }.toList()
        val clipboard = activity.getSystemService(android.content.ClipboardManager::class.java)
        clipboard.setPrimaryClip(android.content.ClipData.newPlainText("", "ကျေးဇူးတင်ပါတယ်။"))
        tap("Language Tools")
        assertTrue("မင်္ဂလာပါ။" in labels())
        assertFalse("ကျေးဇူးတင်ပါတယ်။" in labels())
        tap("Close panel", "Keyboard tools", "Language Tools", "Paste")
        assertTrue("ကျေးဇူးတင်ပါတယ်။" in labels())
        tap("Close panel")
        assertEquals("မင်္ဂလာပါ။", field.text.toString())
        start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        tap("Keyboard tools")
        assertFalse("Language Tools" in labels())
    }

    @Test fun staleTrayCannotReadClipboardOrReopenInANewField() {
        start()
        tap("Keyboard tools")
        val old = view.descendants().single { it is android.widget.LinearLayout && it.contentDescription == "Language Tools" }
        service.onFinishInputView(true)
        start()
        old.performClick()
        assertTrue(view.descendants().none { it.contentDescription == "Close panel" })
    }

    private class SwitchingHost(base: InputConnection) : InputConnectionWrapper(base, false) {
        var afterRead: (() -> Unit)? = null
        var afterFinish: (() -> Unit)? = null
        var relativeOnly = false
        val keys = mutableListOf<Int>()
        override fun sendKeyEvent(event: KeyEvent): Boolean {
            if (event.action == KeyEvent.ACTION_DOWN) keys.add(event.keyCode)
            return super.sendKeyEvent(event)
        }
        override fun finishComposingText(): Boolean {
            val finished = super.finishComposingText()
            afterFinish?.also { afterFinish = null }?.invoke()
            return finished
        }
        override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText? {
            val result = super.getSurroundingText(beforeLength, afterLength, flags)
            afterRead?.also { afterRead = null }?.invoke()
            return if (relativeOnly && result != null)
                SurroundingText(result.text, result.selectionStart, result.selectionEnd, -1) else result
        }
        override fun getExtractedText(request: ExtractedTextRequest?, flags: Int): android.view.inputmethod.ExtractedText? {
            if (relativeOnly) return null
            val result = super.getExtractedText(request, flags)
            afterRead?.also { afterRead = null }?.invoke()
            return result
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun dictationReadbackCannotOfferAPhraseToAnotherField() {
        val callbacks = voice()
        lateinit var host: SwitchingHost
        val original = start { SwitchingHost(it).also { connection -> host = connection } }
        tap("Burmese dictation")
        lateinit var next: EditText
        host.afterRead = { next = start() }
        callbacks.single()(VoiceUpdate.Result("ခ"))
        assertEquals("", original.text.toString())
        assertEquals("", next.text.toString())
        assertFalse(view.descendants().any { it.contentDescription == "Insert dictation" })
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun ordinaryKeysCannotFollowAReadIntoAnotherField() {
        for (key in listOf("က", "Delete")) {
            lateinit var host: SwitchingHost
            lateinit var replacement: EditText
            val original = start(text = "က") { SwitchingHost(it).also { connection -> host = connection } }
            host.afterRead = {
                replacement = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD, "safe")
            }
            tap(key)
            assertEquals("က", original.text.toString())
            assertEquals("safe", replacement.text.toString())
            tap("a")
            assertEquals("safea", replacement.text.toString())
        }
    }

    @Test fun automaticSpaceCannotSendTheFollowingKeyToANewField() {
        var replacement: EditText? = null
        val original = start(text = "word") { base ->
            object : InputConnectionWrapper(base, false) {
                override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                    val result = super.commitText(text, newCursorPosition)
                    if (text.toString() == " ") {
                        replacement = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD, "safe")
                    }
                    return result
                }
            }
        }
        tap("က")
        assertEquals("word ", original.text.toString())
        assertEquals("safe", checkNotNull(replacement).text.toString())
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun automaticSpaceCannotSendTheFollowingKeyToANewSelection() {
        for (end in listOf(4, 0)) {
            val field = start(text = "keep word") { base ->
                object : InputConnectionWrapper(base, false) {
                    override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                        val result = super.commitText(text, newCursorPosition)
                        if (text.toString() == " ") super.setSelection(0, end)
                        return result
                    }
                }
            }
            tap("က")
            assertEquals("keep word ", field.text.toString())
            assertEquals(0, field.selectionStart)
            assertEquals(end, field.selectionEnd)
            tap("ခ")
            assertEquals("ခ" + "keep word ".drop(end), field.text.toString())
        }
    }

    @Test fun automaticSpaceRejectionKeepsTheTypedSyllable() {
        val field = start(text = "word") { base ->
            object : InputConnectionWrapper(base, false) {
                override fun commitText(text: CharSequence?, newCursorPosition: Int) =
                    text.toString() != " " && super.commitText(text, newCursorPosition)
            }
        }
        tap("က", "ိ")
        assertEquals("wordကိ", field.text.toString())
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun finishingCompositionCannotCommitToANewSelection() {
        val clipboard = historyClipboard()
        for (key in listOf("Space", "ခ", "Quick Paste")) {
            lateinit var host: SwitchingHost
            val field = start(text = "keep ") { SwitchingHost(it).also { wrapper -> host = wrapper } }
            tap("က")
            host.afterFinish = { host.setSelection(0, 4) }
            if (key == "Quick Paste") clipboard.setPrimaryClip(ClipData.newPlainText("test", "paste"))
            tap(key)
            assertEquals("keep က", field.text.toString())
            assertEquals("keep", field.text.subSequence(field.selectionStart, field.selectionEnd).toString())
            tap("ဂ")
            assertEquals("ဂ က", field.text.toString())
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun finishingCompositionAfterACaretMoveCannotRedirectDeleteOrTyping() {
        for (action in listOf("ခ", "Delete")) {
            lateinit var host: SwitchingHost
            val field = start(text = "keep ") { SwitchingHost(it).also { wrapper -> host = wrapper } }
            tap("က")
            field.setSelection(2)
            host.afterFinish = { host.setSelection(0, 4) }
            tap(action)
            assertTrue(host.keys.isEmpty())
            assertEquals("keep က", field.text.toString())
            assertEquals("keep", field.text.subSequence(field.selectionStart, field.selectionEnd).toString())
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun finishingCompositionStopsWhenSelectionIsTooLargeToCopy() {
        lateinit var host: SwitchingHost
        val length = VerifiedEdits.MAX + 1
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE,
            text = "x".repeat(length) + " ") { SwitchingHost(it).also { ic -> host = ic } }
        tap("က")
        host.afterFinish = { host.setSelection(0, length) }
        tap("Space")
        assertEquals(length + 2, field.length())
        assertEquals(0, field.selectionStart)
        assertEquals(length, field.selectionEnd)
    }

    @Test fun finishingCompositionProtectsASelectionWithoutAbsoluteOffsets() {
        lateinit var host: SwitchingHost
        val field = start(text = "keep ") { SwitchingHost(it).also { ic -> host = ic } }
        tap("က")
        host.afterFinish = { host.relativeOnly = true; host.setSelection(0, 4) }
        tap("Space")
        assertEquals("keep က", field.text.toString())
        assertEquals(0, field.selectionStart)
        assertEquals(4, field.selectionEnd)
    }

    @Test fun selectionWithoutAbsoluteOffsetsStopsChangesToAnOldMark() {
        for (key in listOf("ိ", "Delete")) {
            lateinit var host: SwitchingHost
            val field = start(text = "keep ") { SwitchingHost(it).also { ic -> host = ic } }
            tap("က")
            host.relativeOnly = true
            field.setSelection(0, 4)
            tap(key)
            assertEquals("keep က", field.text.toString())
            assertEquals(0, field.selectionStart)
            assertEquals(4, field.selectionEnd)
            tap("ဂ")
            assertEquals("ဂ က", field.text.toString())
        }
    }

    @Test fun heldDeleteStopsAtASelectionWithoutAbsoluteOffsets() {
        lateinit var host: SwitchingHost
        val field = start(text = "keep") { SwitchingHost(it).also { ic -> host = ic } }
        host.relativeOnly = true
        field.setSelection(0, 4)
        service.accept(Key("Delete", command = Command.DELETE), null, repeating = true)
        assertTrue(host.keys.isEmpty())
        field.setSelection(4)
        tap("က", "Space")
        assertEquals("keepက ", field.text.toString())
    }

    @Test fun finishingCompositionCannotOpenPanelsOrMoveANewSelection() {
        prefs.set("suggest", false)
        service.handwritingModel = TestInk()
        ToolbarAction.save(prefs, false, listOf(ToolbarAction.INK, ToolbarAction.EMOJI))
        for (action in listOf("လက်ရေး", "Emoji", "Move")) {
            lateinit var host: SwitchingHost
            val field = start(text = "keep ") { SwitchingHost(it).also { wrapper -> host = wrapper } }
            tap("က")
            host.afterFinish = { host.setSelection(0, 4) }
            if (action == "Move") service.moveCursor(-1) else tap(action)
            assertFalse((view as Keys).showingPanel)
            assertFalse(view.descendants().any { it is InkPanel })
            assertTrue(host.keys.isEmpty())
            assertEquals("keep", field.text.subSequence(field.selectionStart, field.selectionEnd).toString())
        }
    }

    private fun switchWhileFinishingComposition(action: String): EditText {
        var armed = false
        var replacement: EditText? = null
        start { base ->
            object : InputConnectionWrapper(base, false) {
                override fun finishComposingText(): Boolean {
                    val sent = super.finishComposingText()
                    if (armed) {
                        armed = false
                        replacement = start(text = "new field")
                    }
                    return sent
                }
            }
        }
        tap("က")
        armed = true
        tap(action)
        return checkNotNull(replacement)
    }

    @Test fun finishingCompositionCannotCommitToANewField() {
        for (action in listOf("Space", "ခ")) {
            val next = switchWhileFinishingComposition(action)
            assertEquals("new field", next.text.toString())
            tap("က")
            assertEquals("new field က", next.text.toString())
        }
    }

    @Test fun finishingCompositionCannotOpenToolsOrRecordInANewField() {
        val callbacks = voice()
        switchWhileFinishingComposition("Burmese dictation")
        assertTrue(callbacks.isEmpty())
        for (action in listOf("Keyboard tools", "Language Tools")) {
            switchWhileFinishingComposition(action)
            assertFalse((view as Keys).showingPanel)
        }
    }

    @Test fun replacementsAndSensitiveRestart() {
        prefs.set("autoReplace", true)
        prefs.set("suggest", false)
        WordStore.saveShortcuts(prefs, listOf(Shortcut("brb", "Be right back")))
        val normal = start()
        tap("Switch to English", "B", "r", "b", "Space")
        assertEquals("Be right back ", normal.text.toString())
        tap("Delete", "Space")
        assertEquals("Brb ", normal.text.toString())
        service.onFinishInputView(true)
        val password = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD)
        tap("b", "r", "b", "Space", "Switch to Burmese", "ေ", "က")
        assertEquals("brb ေက", password.text.toString())
        assertTrue(view.descendants().none { it.contentDescription == "Undo" })
    }

    private class ClampingHost(base: InputConnection) : InputConnectionWrapper(base, false) {
        var clamp = false
        var deletes = 0
        override fun setSelection(start: Int, end: Int): Boolean =
            if (clamp) super.setSelection(0, 1) else super.setSelection(start, end)
        override fun sendKeyEvent(event: android.view.KeyEvent): Boolean {
            if (event.keyCode == android.view.KeyEvent.KEYCODE_DEL) deletes++
            return super.sendKeyEvent(event)
        }
    }

    @Test fun failedShortcutCannotReplaceHostSelectionWithSpace() {
        prefs.myanmar = false
        prefs.set("autoReplace", true)
        WordStore.saveShortcuts(prefs, listOf(Shortcut("brb", "Be right back")))
        val field = start(text = "other brb") { ClampingHost(it).apply { clamp = true } }
        tap("Space")
        assertEquals("other brb", field.text.toString())
        assertTrue(view.descendants().none { it.contentDescription == "Undo" })
    }

    @Test fun clampedUndoNeverFallsThroughToDelete() {
        prefs.myanmar = false
        prefs.set("autoReplace", true)
        WordStore.saveShortcuts(prefs, listOf(Shortcut("brb", "Be right back")))
        lateinit var host: ClampingHost
        val field = start(text = "other brb") { ClampingHost(it).also { host = it } }
        tap("Space")
        assertEquals("other Be right back ", field.text.toString())
        host.clamp = true
        tap("Delete")
        assertEquals(0, host.deletes)
        assertEquals("other Be right back ", field.text.toString())
        assertTrue(view.descendants().none { it.contentDescription == "Undo" })
    }

    @Test fun failedDoubleSpaceCannotReplaceHostSelection() {
        prefs.myanmar = false
        val field = start(text = "other text") { ClampingHost(it).apply { clamp = true } }
        tap("Space", "Space")
        assertEquals("other text ", field.text.toString())
    }

    @Test fun alternateAndPronounNeverReplaceAnotherRange() {
        prefs.myanmar = false
        prefs.set("alternates", 2)
        val alt = start(text = "other ") { ClampingHost(it).apply { clamp = true } }
        tap("a", "a")
        assertEquals("other a", alt.text.toString())
        service.onFinishInputView(true)
        val pronoun = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES,
            "other i") { ClampingHost(it).apply { clamp = true } }
        tap("Space")
        assertEquals("other i", pronoun.text.toString())
    }

    @Test fun pronounDoesNotRewriteAWordAtAnInteriorCaret() {
        prefs.myanmar = false
        val type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
        val field = start(type, "an input")
        field.setSelection(4)
        tap("Space")
        assertEquals("an i nput", field.text.toString())
        service.onFinishInputView(true)
        val sentence = start(type, "and i")
        tap("Space")
        assertEquals("and I ", sentence.text.toString())
        tap("Delete")
        assertEquals("and i", sentence.text.toString())
    }

    @Test fun cursorRoundTripCancelsDoubleSpaceAndDoubleTap() {
        prefs.myanmar = false
        prefs.set("alternates", 2)
        val field = start(text = "text")
        fun roundTrip() {
            val end = field.length()
            field.setSelection(0)
            service.onUpdateSelection(end, end, 0, 0, -1, -1)
            field.setSelection(end)
            service.onUpdateSelection(0, 0, end, end, -1, -1)
        }
        tap("Space")
        roundTrip()
        tap("Space", "a")
        roundTrip()
        tap("a")
        assertEquals("text  aa", field.text.toString())
    }

    @Test fun doubleSpaceCapsAndUndo() {
        prefs.myanmar = false
        val field = start(InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES)
        tap("H", "i", "Space", "Space")
        assertEquals("Hi. ", field.text.toString())
        checkAccentIcon("Undo")
        tap("Undo")
        assertEquals("Hi ", field.text.toString())
    }

    @Test fun delayedPredictionKeepsUndoReachableAfterRevealingTools() {
        prefs.myanmar = false
        prefs.set("autoReplace", true)
        WordStore.saveShortcuts(prefs, listOf(Shortcut("zz", "how are")))
        val field = start()
        tap("Z", "z", "Space")
        assertEquals("how are ", field.text.toString())
        awaitSuggestion("you")
        tap("Show toolbar")
        val end = field.length()
        service.onUpdateSelection(end, end, end, end, -1, -1)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(200, java.util.concurrent.TimeUnit.MILLISECONDS)
        learnedWords() // Wait behind the prediction on WordStore's serial worker.
        tap("Keyboard tools", "Close panel", "Undo")
        assertEquals("Zz", field.text.toString())
    }
}
