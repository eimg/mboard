package org.eimg.mboard

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Looper
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.*
import android.widget.*
import org.eimg.mboard.editor.AndroidEditor
import org.eimg.mboard.engine.*
import org.eimg.mboard.speech.Listening
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.ui.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowAlertDialog
import org.robolectric.shadows.ShadowPopupMenu

@RunWith(RobolectricTestRunner::class)
class BoundaryTest {
    private val activity by lazy { Robolectric.buildActivity(Activity::class.java).setup().get() }

    @Test fun restrictedAndDisconnectedEditors() {
        val field = EditText(activity)
        activity.setContentView(field)
        field.setText("original")
        field.setSelection(8)
        field.requestFocus()
        val base = field.onCreateInputConnection(EditorInfo())!!
        var reads = 0
        var commits = 0
        val host = object : InputConnectionWrapper(base, false) {
            override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText? {
                reads++
                throw IllegalStateException()
            }
            override fun getExtractedText(request: ExtractedTextRequest?, flags: Int): ExtractedText? {
                reads++
                throw IllegalStateException()
            }
            override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                commits++
                super.commitText(text, newCursorPosition)
                throw IllegalStateException()
            }
            override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean =
                throw AbstractMethodError()
            override fun finishComposingText(): Boolean = throw IllegalStateException()
        }
        val port = AndroidEditor({ host }) { throw IllegalStateException() }
        port.restart(false)
        assertNull(port.read(64))
        assertNull(port.draft())
        assertEquals(0, reads)
        port.restart(true)
        assertNull(port.read(256))
        assertNull(port.draft())
        assertEquals(2, reads)
        val session = Session(port)
        session.begin(8, false)
        session.type("က")
        assertFalse(session.composing)
        session.type("a")
        assertEquals("originala", field.text.toString())
        assertEquals(1, commits)
        session.backspace()
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun oldFinishCannotClearANewerMarkOnTheSameConnection() {
        val field = EditText(activity)
        activity.setContentView(field)
        field.requestFocus()
        lateinit var port: AndroidEditor
        var reject = false
        val host = object : InputConnectionWrapper(field.onCreateInputConnection(EditorInfo())!!, false) {
            override fun finishComposingText(): Boolean {
                if (reject) return false
                val finished = super.finishComposingText()
                port.restart(true)
                assertTrue(port.mark("ခ"))
                reject = true
                return finished
            }
        }
        port = AndroidEditor({ host }) {}
        port.restart(true)
        assertTrue(port.mark("က"))
        port.finish()
        assertEquals("ကခ", field.text.toString())
        port.finish() // The host declines to release the second span.
        port.commit("!")
        assertEquals("ကခ", field.text.toString())
        assertFalse(port.usable)
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun clippedHostNeedsCompleteStableTextBeforeAppending() {
        val field = EditText(activity)
        activity.setContentView(field)
        field.requestFocus()
        val text = "abc ".repeat(900)
        fun fill(body: String) {
            field.setText(body)
            field.setSelection(body.length)
        }
        fill(text)
        var clipped = false
        var hiddenTail = false
        var reads = 0
        val host = object : InputConnectionWrapper(field.onCreateInputConnection(EditorInfo())!!, false) {
            override fun getExtractedText(request: ExtractedTextRequest?, flags: Int): ExtractedText? {
                if (android.os.Build.VERSION.SDK_INT >= 31) return null
                reads++
                return ExtractedText().apply {
                    startOffset = field.selectionStart - 128
                    partialStartOffset = -1
                    this.text = field.text.substring(startOffset)
                    selectionStart = 128
                    selectionEnd = field.selectionEnd - startOffset
                }
            }
            override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText {
                reads++
                val offset = field.selectionStart - 128
                return SurroundingText(field.text.substring(offset), 128, field.selectionEnd - offset, offset)
            }
            override fun getTextBeforeCursor(n: Int, flags: Int) =
                super.getTextBeforeCursor(if (clipped) 256 else n, flags)
            override fun getTextAfterCursor(n: Int, flags: Int) =
                if (hiddenTail) "!" else super.getTextAfterCursor(n, flags)
        }
        val port = AndroidEditor({ host }) {}
        port.restart(false)
        assertNull(port.reviewDraft())
        assertEquals(0, reads)
        port.restart(true)
        val at = port.reviewDraft()!!
        assertFalse(at.whole)
        assertEquals(text, at.left)
        clipped = true
        assertNull(port.reviewDraft())
        clipped = false
        hiddenTail = true
        assertNull(port.reviewDraft())
        hiddenTail = false
        field.setSelection(text.length - 1, text.length)
        assertNull(port.reviewDraft())
        val edits = VerifiedEdits(port)
        fill("X" + text.drop(1))
        fun append() = edits.apply(at, 0, "added", recheck = port::reviewDraft)
        assertEquals(VerifiedEdits.Result.STALE, append())
        fill(text)
        assertEquals(VerifiedEdits.Result.VERIFIED, append())
        assertEquals(text + "added", field.text.toString())
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun refuseTruncatedDraftAndInconsistentOffsets() {
        val field = EditText(activity)
        val base = field.onCreateInputConnection(EditorInfo())!!
        val extract = ExtractedText().apply {
            startOffset = 0
            text = "abc"
            selectionStart = 3
            selectionEnd = 3
            partialStartOffset = -1
            partialEndOffset = -1
        }
        val host = object : InputConnectionWrapper(base, false) {
            override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText? = null
            override fun getExtractedText(request: ExtractedTextRequest?, flags: Int) = extract
        }
        val port = AndroidEditor({ host }) {}
        port.restart(true)
        assertEquals("abc", port.draft()!!.left)
        extract.startOffset = 8
        assertNull(port.draft())
        extract.startOffset = 0
        extract.partialStartOffset = 1
        assertNull(port.draft())
        extract.selectionStart = 1
        assertFalse(port.stillAtCaret(3))
        assertNull(port.read(1))
        extract.partialStartOffset = -1
        assertNull(port.draft())
        assertEquals("bc", port.read(1)?.selected)
        extract.selectionEnd = 10
        assertFalse(port.stillAtCaret(3))
        assertNull(port.read(1))
        extract.selectionStart = 10
        extract.selectionEnd = 10
        assertNull(port.draft())
        extract.text = "a".repeat(32769)
        extract.selectionStart = 32769
        extract.selectionEnd = 32769
        assertNull(port.draft())
    }

    @Test fun savedTextSearchAndDragRespectTheStoredGroups() {
        Robolectric.buildActivity(SavedTextActivity::class.java).setup().use { controller ->
            val screen = controller.get()
            val store = SavedText(screen)
            val pinned = Snippet("Pinned", pinned = true)
            val first = Snippet("First")
            val last = Snippet("Reply ".repeat(30) + "မင်္ဂလာပါ", "Greeting")
            val before = listOf(pinned, first, last)
            assertTrue(store.save(emptyList(), before))
            val views = screen.window.decorView.descendants()
            val search = views.filterIsInstance<EditText>().single()
            assertFalse(search.isSaveEnabled)
            assertTrue(search.imeOptions and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING != 0)
            val handle = views.single { it.contentDescription == "Reorder Greeting" }
            val greeting = views.filterIsInstance<Button>().single { it.text.startsWith("Greeting") }
            for (query in listOf(" gReEt ", "မင်္ဂ")) {
                search.setText(query)
                assertTrue(greeting.isShown)
                assertFalse(views.filterIsInstance<Button>().single { it.text.toString() == "First" }.isShown)
                assertFalse(handle.isShown)
            }
            search.setText("missing")
            assertFalse(greeting.isShown)
            views.single { it.contentDescription == "Clear search" }.performClick()
            shadowOf(Looper.getMainLooper()).idle()
            assertTrue(handle.isShown)
            fun drag(end: Int) {
                fun send(action: Int, y: Float) {
                    val event = MotionEvent.obtain(0, 0, action, 0f, y, 0)
                    handle.dispatchTouchEvent(event)
                    event.recycle()
                }
                send(MotionEvent.ACTION_DOWN, 0f)
                send(MotionEvent.ACTION_MOVE, -screen.window.decorView.height.toFloat())
                send(end, -screen.window.decorView.height.toFloat())
            }
            drag(MotionEvent.ACTION_CANCEL)
            assertEquals(before, store.load())
            drag(MotionEvent.ACTION_UP)
            assertEquals(listOf(pinned, last, first), store.load())
            views.single { it.contentDescription == "Reorder Greeting" }.performClick()
            val menu = ShadowPopupMenu.getLatestPopupMenu().menu
            assertEquals(1, menu.size())
            assertTrue(menu.performIdentifierAction(menu.getItem(0).itemId, 0))
            assertEquals(before, store.load())
        }
    }

    @Test fun savedTextAppCreatesAndEditsAnEntryInPrivateFields() {
        Robolectric.buildActivity(SavedTextActivity::class.java).setup().use { controller ->
            val screen = controller.get()
            val store = SavedText(screen)
            val existing = List(16) { Snippet("Earlier $it") }
            assertTrue(store.save(emptyList(), existing))
            val buttons = screen.window.decorView.descendants().filterIsInstance<Button>()
            buttons.single { it.text == "Add text" }.performClick()
            val dialog = ShadowAlertDialog.getLatestAlertDialog()
            val fields = dialog.window!!.decorView.descendants().filterIsInstance<EditText>().toList()
            fields.forEach {
                assertFalse(it.isSaveEnabled)
                assertTrue(it.imeOptions and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING != 0)
            }
            fields[0].setText("Greeting")
            fields[1].setText("မင်္ဂလာပါ\nHello")
            // A keyboard may commit an entire clipboard entry in a single edit.
            for ((field, limit) in fields.zip(listOf(80, 4096))) {
                val original = field.text.toString()
                field.setSelection(0, field.length())
                field.onCreateInputConnection(EditorInfo())!!.commitText("x".repeat(limit + 1), 1)
                assertEquals(original, field.text.toString())
            }
            dialog.getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
            val entry = store.load()!!.last()
            assertEquals("မင်္ဂလာပါ\nHello", entry.text)
            shadowOf(Looper.getMainLooper()).idle()
            val row = buttons.single { it.text.startsWith("Greeting") }
            assertTrue(row.getGlobalVisibleRect(android.graphics.Rect()))
            row.performClick()
            val edit = ShadowAlertDialog.getLatestAlertDialog()
            edit.window!!.decorView.descendants().filterIsInstance<Switch>().single().performClick()
            edit.getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
            assertEquals(listOf(entry.copy(pinned = true)) + existing, store.load())
            shadowOf(Looper.getMainLooper()).idle()
            assertTrue(buttons.single { it.text.contains("Greeting") }.getGlobalVisibleRect(android.graphics.Rect()))
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun savedTextDraftSurvivesRecreationOnlyInMemory() {
        Robolectric.buildActivity(SavedTextActivity::class.java).setup().use { controller ->
            val store = SavedText(controller.get())
            val message = "ကျောင်း\nHello 👋"
            controller.get().window.decorView.descendants().filterIsInstance<Button>()
                .single { it.text == "Add text" }.performClick()
            val original = ShadowAlertDialog.getLatestAlertDialog()
            val views = original.window!!.decorView.descendants()
            val fields = views.filterIsInstance<EditText>().toList()
            fields[0].setText("Title")
            fields[1].apply {
                setText(message)
                requestFocus()
                setSelection(message.length, message.indexOf("Hello"))
            }
            views.filterIsInstance<Switch>().single().performClick()
            controller.recreate()
            val restored = ShadowAlertDialog.getLatestAlertDialog()
            assertNotSame(original, restored)
            assertFalse(original.isShowing)
            assertTrue(restored.isShowing)
            assertTrue(restored.window!!.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            val inputs = restored.window!!.decorView.descendants().filterIsInstance<EditText>().toList()
            assertTrue(inputs.none { it.isSaveEnabled })
            assertEquals("Title", inputs[0].text.toString())
            assertEquals(message, inputs[1].text.toString())
            assertEquals(message.length, inputs[1].selectionStart)
            assertEquals(message.indexOf("Hello"), inputs[1].selectionEnd)
            assertTrue(store.load()!!.isEmpty())
            restored.getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
            val entry = store.load()!!.single()
            assertEquals(Snippet(message, "Title", true, entry.id), entry)
            controller.recreate()
            assertFalse(ShadowAlertDialog.getLatestAlertDialog().isShowing)
        }
    }

    @Test fun savedTextRecreationCannotOverrideANewerKeyboardEdit() {
        Robolectric.buildActivity(SavedTextActivity::class.java).setup().use { controller ->
            val store = SavedText(controller.get())
            val item = Snippet("First", "Title")
            assertTrue(store.save(emptyList(), listOf(item)))
            controller.pause().resume()
            controller.get().window.decorView.descendants().filterIsInstance<Button>()
                .single { it.text.startsWith("Title") }.performClick()
            val original = ShadowAlertDialog.getLatestAlertDialog()
            original.window!!.decorView.descendants().filterIsInstance<EditText>().last().setText("Draft")
            val changed = listOf(item.copy(text = "Newer"))
            assertTrue(store.save(listOf(item), changed))
            controller.recreate()
            val restored = ShadowAlertDialog.getLatestAlertDialog()
            assertNotSame(original, restored)
            restored.getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
            assertTrue(restored.isShowing)
            val text = restored.window!!.decorView.descendants().filterIsInstance<EditText>().last()
            assertEquals("Draft", text.text.toString())
            assertNotNull(text.error)
            assertEquals(changed, store.load())
            restored.cancel()
            controller.recreate()
            assertFalse(ShadowAlertDialog.getLatestAlertDialog().isShowing)
        }
    }

    @Test fun deletedSavedTextRowCannotOpenAnEditorWithAMissingPosition() {
        Robolectric.buildActivity(SavedTextActivity::class.java).setup().use { controller ->
            val store = SavedText(controller.get())
            val item = Snippet("\n".repeat(100) + "Only entry", title = "  ")
            assertTrue(store.save(emptyList(), listOf(item)))
            val row = controller.get().window.decorView.descendants().filterIsInstance<Button>()
                .single { it.text.toString() == "Only entry" }
            assertEquals(item, store.load()!!.single())
            assertTrue(store.save(listOf(item), emptyList()))
            assertNull(row.parent)
            row.performClick()
            assertFalse(ShadowAlertDialog.getLatestAlertDialog()?.isShowing == true)
        }
    }

    @Test fun systemClicksMigrateAndOnlyMBoardOffersVolume() {
        val prefs = Prefs(activity)
        assertEquals(TapSound.OFF, prefs.tapSound)
        prefs.set("sound", true)
        assertEquals(TapSound.SYSTEM, prefs.tapSound)
        assertEquals(TapVolume.NORMAL, prefs.tapVolume)
        Robolectric.buildActivity(Preferences::class.java).setup().use { controller ->
            val buttons = controller.get().window.decorView.descendants().filterIsInstance<Button>()
            val mode = buttons.single { it.text.startsWith("ခလုတ်နှိပ်သံ\n") }
            val volume = buttons.single { it.text.contains("Tap Sound Volume") }
            fun select(button: Button, index: Int) {
                button.performClick()
                val dialog = ShadowAlertDialog.getLatestAlertDialog()
                dialog.listView.performItemClick(null, index, index.toLong())
                dialog.dismiss()
            }
            assertEquals(View.GONE, volume.visibility)
            select(mode, TapSound.MBOARD.ordinal)
            assertEquals(View.VISIBLE, volume.visibility)
            select(volume, TapVolume.SOFT.ordinal)
            select(mode, TapSound.OFF.ordinal)
            assertEquals(View.GONE, volume.visibility)
            assertEquals(TapSound.OFF, Prefs(activity).tapSound)
            assertEquals(TapVolume.SOFT, Prefs(activity).tapVolume)
        }
    }

    @Suppress("DEPRECATION")
    @Test fun customHapticsRespectModeAndResetToSystem() {
        val prefs = Prefs(activity)
        prefs.set("hapticStrength", 1)
        prefs.set("haptic", 1)
        assertNull(prefs.hapticPercent)
        val motor = activity.getSystemService(android.os.Vibrator::class.java)!!
        val vibrator = shadowOf(motor)
        vibrator.setHasVibrator(true)
        vibrator.setHasAmplitudeControl(false)
        Robolectric.buildActivity(Preferences::class.java).setup().use { controller ->
            val views = controller.get().window.decorView.descendants()
            val custom = views.filterIsInstance<Switch>().single { it.text.contains("Haptic Strength") }
            custom.performClick()
            val slider = views.filterIsInstance<SeekBar>().single()
            assertEquals(50, prefs.hapticPercent)
            assertTrue(vibrator.isVibrating)
            val right = android.view.KeyEvent.KEYCODE_DPAD_RIGHT
            slider.onKeyDown(right, android.view.KeyEvent(android.view.KeyEvent.ACTION_DOWN, right))
            assertEquals(55, Prefs(activity).hapticPercent)
            motor.cancel()
            prefs.haptics.play(slider)
            assertFalse(vibrator.isVibrating)
            prefs.haptics.play(slider, alternate = true)
            assertTrue(vibrator.isVibrating)
            val mode = views.filterIsInstance<Button>().single { it.text.contains("Haptic Feedback") }
            fun select(index: Int) {
                mode.performClick()
                ShadowAlertDialog.getLatestAlertDialog().listView.performItemClick(null, index, index.toLong())
            }
            select(0)
            assertFalse(slider.isEnabled)
            assertEquals(55, Prefs(activity).hapticPercent)
            motor.cancel()
            prefs.haptics.preview(slider)
            assertFalse(vibrator.isVibrating)
            select(2)
            vibrator.setHasAmplitudeControl(true)
            val supported = Prefs(activity).haptics
            assertTrue(supported.amplitudeControl)
            supported.play(slider)
            assertTrue(vibrator.isVibrating)
            motor.cancel()
            android.provider.Settings.System.putInt(activity.contentResolver,
                android.provider.Settings.System.HAPTIC_FEEDBACK_ENABLED, 0)
            prefs.haptics.play(slider)
            assertFalse(vibrator.isVibrating)
            assertTrue(slider.isEnabled)
            views.filterIsInstance<Button>().single { it.text == "Reset" }.performClick()
            assertNull(Prefs(activity).hapticPercent)
            assertEquals(2, prefs.hapticMode)
        }
    }

    @Test fun sizingMigratesOldFlagsAndCommitsOnlyOnDone() {
        val prefs = Prefs(activity)
        prefs.set("taller", true)
        prefs.set("small", true)
        assertEquals(120, prefs.heightPercent)
        assertEquals(85, prefs.labelPercent(true))
        Robolectric.buildActivity(Preferences::class.java).setup().use { controller ->
            val row = controller.get().window.decorView.descendants().filterIsInstance<Button>()
                .single { it.text.startsWith("ကီးဘုတ်အမြင့်") }
            assertTrue(row.text.contains("120%"))
            fun reset(end: String) {
                row.performClick()
                val buttons = ShadowAlertDialog.getLatestAlertDialog().window!!.decorView.descendants()
                    .filterIsInstance<Button>()
                buttons.single { it.text == "Reset" }.performClick()
                buttons.single { it.text == end }.performClick()
            }
            reset("Cancel")
            assertEquals(120, prefs.heightPercent)
            reset("Done")
            assertEquals(100, prefs.heightPercent)
            assertEquals(85, prefs.labelPercent(true))
            val sizeRow = controller.get().window.decorView.descendants().filterIsInstance<Button>()
                .single { it.text.startsWith("မြန်မာကီးစာလုံးအရွယ်အစား") }
            assertTrue(sizeRow.text.contains("85%"))
            sizeRow.performClick()
            val buttons = ShadowAlertDialog.getLatestAlertDialog().window!!.decorView.descendants()
                .filterIsInstance<Button>()
            buttons.single { it.text == "Reset" }.performClick()
            buttons.single { it.text == "Done" }.performClick()
            assertEquals(100, Prefs(activity).labelPercent(true))
            assertTrue(sizeRow.text.contains("100%"))
            prefs.setLabelPercent(false, 200)
            assertEquals(150, prefs.labelPercent(false))
            assertEquals(100, prefs.labelPercent(true))
            prefs.setLabelPercent(true, 25)
            assertEquals(75, prefs.labelPercent(true))
            assertEquals(100, prefs.heightPercent)
            assertFalse(row.text.contains("120%"))
        }
    }

    @Test fun deniedMicrophoneDoesNotStartOrChangeKeyboardPreference() {
        val app = RuntimeEnvironment.getApplication()
        shadowOf(app).denyPermissions(Manifest.permission.RECORD_AUDIO)
        assertTrue(Prefs(app).keyboardDictation)
        val updates = mutableListOf<VoiceUpdate>()
        Listening(app) { updates += it }.start()
        assertTrue(updates.single() is VoiceUpdate.Problem)
        Robolectric.buildActivity(VoiceNotes::class.java).setup().use {
            val screen = it.get()
            val root = screen.window.decorView
            assertTrue(screen.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            assertTrue(root.descendants().none { view -> view.contentDescription == "Finish dictation" })
            screen.onRequestPermissionsResult(30, arrayOf(Manifest.permission.RECORD_AUDIO),
                intArrayOf(PackageManager.PERMISSION_DENIED))
            assertTrue(root.descendants().filterIsInstance<TextView>().any { v ->
                v.text.contains("မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။") && v.visibility == View.VISIBLE
            })
            assertTrue(Prefs(app).keyboardDictation)
        }
    }

    @Test fun lateOrDuplicateSpeechCannotCrossAPanelOrRetry() {
        val events = mutableListOf<(VoiceUpdate) -> Unit>()
        val results = mutableListOf<String>()
        var cancels = 0
        val view = VoiceControls(activity, {}, { _, callback ->
            events += callback
            object : org.eimg.mboard.speech.Recording {
                override fun start() = Unit
                override fun stop() = Unit
                override fun cancel() { cancels++ }
            }
        }, problem = { fail(it) }) { results.add(it) }
        view.listen()
        view.dispose()
        view.listen()
        events[0](VoiceUpdate.Result("late"))
        events[1](VoiceUpdate.Result("current"))
        events[1](VoiceUpdate.Result("duplicate"))
        assertEquals(listOf("current"), results)
        assertEquals(2, cancels)
    }

    @Test fun recentsEraseControlAndPrivateScreens() {
        val prefs = Prefs(activity)
        prefs.data.edit().putString("recents", "👌🏽 💃").apply()
        Robolectric.buildActivity(Learning::class.java).setup().use {
            val views = it.get().window.decorView.descendants()
            views.filterIsInstance<Switch>().first { item -> item.text.contains("Emoji") }.performClick()
            assertFalse(prefs.flag("rememberEmoji", true))
            val erase = views.filterIsInstance<Button>().single { item -> item.text.toString() == "Emoji မှတ်တမ်း ဖျက်ရန်" }
            assertNotNull(erase.compoundDrawablesRelative[0])
            erase.performClick()
            assertTrue(prefs.data.contains("recents"))
            ShadowAlertDialog.getLatestAlertDialog().getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick()
            shadowOf(Looper.getMainLooper()).idle()
            assertFalse(prefs.data.contains("recents"))
        }
        Robolectric.buildActivity(PersonalWords::class.java).setup().use {
            assertTrue(it.get().window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
        }
    }

    @Test fun toolbarRejectsMalformedAndOversizedLayouts() {
        val prefs = Prefs(activity)
        val defaults = ToolbarAction.defaults(false)
        prefs.data.edit().putString("toolbar", "SAVED,HIDE,ALOUD,TRANSLATE")
            .putString("wideToolbar", "SAVED,INK,ALOUD,TRANSLATE").apply()
        assertEquals(defaults, ToolbarAction.load(prefs, false))
        assertEquals(ToolbarAction.defaults(true), ToolbarAction.load(prefs, true))
        prefs.data.edit().putString("toolbar", "SAVED,HIDE,TRANSLATE").apply()
        assertEquals(defaults, ToolbarAction.load(prefs, false))
        val withoutWand = defaults.filterNot { it == ToolbarAction.REFINE }
        ToolbarAction.save(prefs, false, withoutWand)
        assertEquals(withoutWand, ToolbarAction.load(prefs, false))
        prefs.data.edit().putInt("toolbar", 1).apply()
        assertEquals(defaults, ToolbarAction.load(prefs, false))
        for (value in listOf("SAVED,UNKNOWN", "SAVED,SAVED", "SAVED,HIDE,ALOUD,TRANSLATE,INK")) {
            prefs.data.edit().putString("toolbar", value).apply()
            assertEquals(value, defaults, ToolbarAction.load(prefs, false))
        }
        // The three earlier speech and translation shortcuts became one.
        for ((value, expected) in listOf(
            "HIDE,SAVED,ALOUD,TRANSLATE" to listOf(ToolbarAction.HIDE, ToolbarAction.SAVED, ToolbarAction.TRANSLATE),
            "READER,INK,ALOUD" to listOf(ToolbarAction.TRANSLATE, ToolbarAction.INK))) {
            prefs.data.edit().putString("toolbar", value).apply()
            assertEquals(value, expected, ToolbarAction.load(prefs, false))
        }
    }

    @Test fun toolbarReusesControlsWithoutHoldingStaleActions() {
        val service = Robolectric.buildService(Keyboard::class.java).create()
        val keys = service.get().onCreateInputView() as Keys
        var active = 0
        keys.toolbar(listOf(Tool("Test") { active = 1 }))
        val first = keys.descendants().single { it.contentDescription == "Test" }
        keys.toolbar(listOf(Tool("Test") { active = 2 }))
        assertSame(first, keys.descendants().single { it.contentDescription == "Test" })
        first.performClick()
        assertEquals(2, active)
        keys.toolbar(emptyList())
        first.performClick()
        assertEquals(2, active)
        keys.toolbar(listOf(Tool("Test") { active = 3 }))
        first.performClick()
        assertEquals(2, active)
        keys.descendants().single { it.contentDescription == "Test" }.performClick()
        assertEquals(3, active)
        service.destroy()
    }
}
