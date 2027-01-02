package org.eimg.mboard

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.TextView
import org.eimg.mboard.engine.*
import org.eimg.mboard.ui.*
import org.eimg.mboard.translation.*
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.VoiceUpdate
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = "w360dp-h780dp-xhdpi")
class VisualTest {
    private fun layout(view: View, width: Int, height: Int) {
        view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
        view.layout(0, 0, width, height)
    }

    private fun capture(name: String, view: View, width: Int, height: Int) {
        layout(view, width, height)
        if (name == "Feedback") {
            val scroll = view.descendants().filterIsInstance<android.widget.ScrollView>().first()
            scroll.scrollTo(0, scroll.getChildAt(0).height)
            assertTrue(scroll.scrollY > 0)
        }
        // Geometry checks still run during development. Only the review kit needs PNGs.
        if (!java.lang.Boolean.getBoolean("renderPreviews")) return
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        view.draw(Canvas(bitmap))
        val out = File("build/reports/previews")
        out.mkdirs()
        File(out, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        // Dialog corners are transparent outside the rounded surface.
        val sample = if (name == "NoteLanguages") bitmap.getPixel(width / 2, height / 2) else bitmap.getPixel(4, 4)
        assertTrue(width > 0 && height > 0 && sample != Color.TRANSPARENT)
        bitmap.recycle()
    }

    @Test
    @Config(qualifiers = "w1280dp-h800dp-land-mdpi")
    fun tabletInkAndNoteSelection() {
        val app = org.robolectric.RuntimeEnvironment.getApplication()
        val ink = InkPanel(app, KeyboardTest.TestInk(), app.colors.ink, { true }, { true }, { true }, { true }, "↵", {}, {}, {})
        ink.begin()
        capture("TabletInk", ink, 1000, 264)
        val pad = ink.descendants().filterIsInstance<InkPad>().single()
        val enter = ink.descendants().single { it.contentDescription == "Return" }
        val actions = enter.parent as android.widget.LinearLayout
        assertTrue(actions.left >= pad.right)
        assertTrue(enter.height >= app.dp(48))
        capture("ShortTabletInk", ink, 1000, 230)
        assertTrue(actions.top >= pad.bottom)
        assertTrue(enter.height >= app.dp(48))
        capture("CompactInk", ink, 280, 212)
        for (i in 0 until actions.childCount) {
            assertTrue(actions.getChildAt(i).width >= app.dp(48))
        }
        ink.dispose()

        val text = "မင်္ဂလာပါ။"
        val other = "ဒီနေ့ ရာသီဥတု သာယာပါတယ်။"
        org.eimg.mboard.speech.Notebook(app).use {
            it.save(null, text)
            it.save(null, other)
        }
        val intent = android.content.Intent().putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { screen ->
            val root = screen.get().findViewById<View>(android.R.id.content)
            fun menus() = root.descendants().count { it.contentDescription == "Note options" }
            val timeout = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(15)
            while (menus() == 0) {
                check(System.nanoTime() < timeout) { "History unavailable" }
                Thread.sleep(10)
                org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            }
            fun labels(body: String) = root.descendants().filterIsInstance<TextView>().filter { it.text == body }.toList()
            capture("TabletNotes", root, 1280, 800)
            assertEquals(1, menus())
            assertEquals(2, labels(other).size)
            val summary = labels(text).single().parent as View
            assertTrue(summary.performClick())
            capture("TabletNotesSelected", root, 1280, 800)
            assertTrue(summary.isSelected)
            assertEquals(2, labels(text).size)
            assertEquals(1, labels(other).size)
            capture("TabletNotesNarrow", root, 720, 800)
            assertEquals(2, menus())
            capture("TabletNotesRestored", root, 1280, 800)
            assertEquals(1, menus())
            assertEquals(2, labels(text).size)
        }
    }

    @Test fun savedAudioKeepsPrivateReadingsSeparateFromVoiceNotes() {
        val app = org.robolectric.RuntimeEnvironment.getApplication()
        stageVoice(app, org.eimg.mboard.speech.ReadingVoice.HTET_MYAT)
        val sample = "မင်္ဂလာပါ။ This is a saved reading."
        val item = org.eimg.mboard.speech.SavedReading(sample, org.eimg.mboard.speech.ReadingVoice.HTET_MYAT, 1.2f)
        item.save(app)
        item.copy(voice = org.eimg.mboard.speech.ReadingVoice.SHOON, id = java.util.UUID.randomUUID(),
            created = item.created - 86400000L).save(app)
        org.eimg.mboard.speech.Notebook(app).use { it.clear() }
        Robolectric.buildActivity(SavedAudioActivity::class.java).setup().use { screen ->
            val root = screen.get().findViewById<View>(android.R.id.content)
            assertTrue(screen.get().window.attributes.flags and android.view.WindowManager.LayoutParams.FLAG_SECURE != 0)
            for (i in 0 until 200) {
                org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
                if (root.descendants().any { it.contentDescription == "Reading options" }) break
                Thread.sleep(10)
            }
            capture("SavedAudio", root, screen.get().dp(320), screen.get().dp(640))
            val labels = root.descendants().filterIsInstance<TextView>().filter { it.isShown }
            assertEquals(2, labels.count { it.text == sample })
            assertTrue(labels.any { it.text == "Waiting" })
            assertTrue(labels.any { it.text == "Manage Voices" })
        }
    }

    private fun workspace(ctx: android.content.Context, text: String?, online: Boolean = false, translator: Translator = Translator { _, _, _, _ -> TranslationJob() },
                          record: ((VoiceUpdate) -> Unit) -> Unit = {}): WorkspacePanel {
        val host = WorkspaceHost(microphone = { true }, proAllowed = { online },
            current = { true }, verified = { true }, insert = {}, apply = { _, _ -> }, freeMemory = {}, setup = {},
            translator = translator, record = { _, report ->
                record(report)
                object : Recording {
                    override fun start() = Unit
                    override fun stop() = Unit
                    override fun cancel() = Unit
                }
            }, pro = org.eimg.mboard.pro.ProService())
        return WorkspacePanel(ctx, online, {}, host).apply { begin(text?.let { WorkspaceDraft(it, true, true) }, canInsert = true) }
    }

    private fun WorkspacePanel.control(name: String) = descendants().first { it.contentDescription?.toString() == name }
    private fun WorkspacePanel.translate() = descendants().first {
        it is android.widget.ImageButton && it.contentDescription?.startsWith("Translate to ") == true
    }.performClick()

    /** Every action stays inside the row, clear of its neighbours and large enough to tap. */
    private fun WorkspacePanel.checkRow(row: android.view.ViewGroup, minimum: Int) {
        val controls = (0 until row.childCount).map(row::getChildAt)
            .flatMap { if (it is android.widget.LinearLayout && !it.isClickable) (0 until it.childCount).map(it::getChildAt) else listOf(it) }
            .filter { it.isClickable && it.visibility == View.VISIBLE }
        var end = 0
        for (control in controls) {
            val box = android.graphics.Rect(0, 0, control.width, control.height)
            row.offsetDescendantRectToMyCoords(control, box)
            assertTrue("${control.contentDescription} overlaps at $box after $end in ${row.width}", box.left >= end)
            assertTrue("${control.contentDescription} is ${box.width()} by ${box.height()}",
                box.width() >= minimum && box.height() >= minimum)
            end = box.right
        }
        assertTrue(end in 1..row.width)
    }

    @Test fun workspaceFitsEveryStateOnNarrowKeyboards() {
        stageVoice(org.robolectric.RuntimeEnvironment.getApplication(), org.eimg.mboard.speech.ReadingVoice.HTET_MYAT)
        Robolectric.buildActivity(Activity::class.java).setup().use { screen ->
            val ctx = screen.get()
            val burmese = "ဒီနေ့ ကူညီပေးတဲ့အတွက် ကျေးဇူးတင်ပါတယ်။"
            val english = "Thank you for your help today."
            lateinit var send: (Status) -> Unit
            lateinit var speak: (VoiceUpdate) -> Unit
            val translator = Translator { _, _, _, report -> send = report; TranslationJob() }
            fun WorkspacePanel.snapshot(name: String) {
                for ((suffix, width) in listOf("" to 360, "Floating" to 280)) {
                    capture(name + suffix, this, ctx.dp(width), ctx.dp(264))
                    checkRow(buttons, ctx.dp(38))
                    checkRow(header, ctx.dp(36))
                    assertTrue(buttons.bottom <= height && buttons.top >= scroll.bottom)
                }
            }
            workspace(ctx, null).snapshot("WorkspaceEmpty")
            workspace(ctx, null, online = true).snapshot("WorkspaceProEmpty")
            val pro = workspace(ctx, burmese, online = true)
            pro.snapshot("WorkspacePro")
            ctx.setContentView(pro)
            pro.control("Refine").performClick()
            for (width in listOf(280, 360)) {
                capture("Refine$width", pro, ctx.dp(width), ctx.dp(264))
                for (name in listOf("Proofread", "Casual", "Funny")) {
                    pro.checkRow(pro.control(name).parent as android.view.ViewGroup, ctx.dp(44))
                }
            }
            // Swiping across a button must switch pages without applying a style.
            val picker = pro.descendants().filterIsInstance<RefinePicker>().single()
            val down = android.os.SystemClock.uptimeMillis()
            fun touch(action: Int, x: Float, elapsed: Long) {
                val event = MotionEvent.obtain(down, down + elapsed, action, x * picker.width, picker.height / 2f, 0)
                picker.dispatchTouchEvent(event)
                event.recycle()
            }
            touch(MotionEvent.ACTION_DOWN, .85f, 0)
            touch(MotionEvent.ACTION_MOVE, .68f, 40)
            touch(MotionEvent.ACTION_MOVE, .24f, 100)
            touch(MotionEvent.ACTION_UP, .12f, 130)
            pro.control("Refine, page 2 of 2")
            val pager = pro.descendants().filterIsInstance<androidx.viewpager.widget.ViewPager>().single()
            org.robolectric.shadows.ShadowSystemClock.advanceBy(java.time.Duration.ofSeconds(1))
            pager.computeScroll()
            assertEquals(pager.width, pager.scrollX)
            capture("RefineSecond", pro, ctx.dp(360), ctx.dp(264))
            for (name in listOf("Longer", "Romantic", "Sarcastic")) {
                pro.checkRow(pro.control(name).parent as android.view.ViewGroup, ctx.dp(44))
            }
            pro.control("Back to Language Tools").performClick()
            pro.snapshot("WorkspaceAfterRefine")
            ctx.copyPrivate(english)
            pro.control("Paste").performClick()
            pro.snapshot("WorkspaceProPending")
            val preview = pro.body.getChildAt(0) as TextView
            val large = preview.textSize
            val lines = List(12) { "ကျောင်းသို့ သွားကြမယ်။" }.joinToString("\n")
            ctx.copyPrivate(lines)
            pro.control("Paste").performClick()
            layout(pro, ctx.dp(280), ctx.dp(264))
            assertEquals(lines, preview.text.toString())
            assertTrue(preview.textSize < large)
            assertTrue(pro.scroll.canScrollVertically(1))
            layout(pro, ctx.dp(640), ctx.dp(780))
            assertEquals(large, preview.textSize, .1f)
            layout(pro, ctx.dp(280), ctx.dp(264))
            assertTrue(preview.textSize < large)
            pro.control("Undo").performClick()
            layout(pro, ctx.dp(280), ctx.dp(264))
            assertEquals(english, preview.text.toString())
            assertEquals(large, preview.textSize, .1f)

            val panel = workspace(ctx, burmese, translator = translator) { speak = it }
            panel.snapshot("WorkspaceDraft")
            panel.control("Dictate").performClick()
            speak(VoiceUpdate.Meter(0, 60))
            panel.snapshot("WorkspaceRecording")
            speak(VoiceUpdate.Result("မင်္ဂလာပါ။"))
            panel.translate()
            panel.snapshot("WorkspaceTranslating")
            val stop = panel.control("Stop translation")
            assertTrue(stop.isEnabled)
            assertFalse(panel.control("Dictate").isEnabled)
            send(Status.Reading("Translating offline  ·  3 / 5", 3, 5))
            panel.snapshot("WorkspaceTranslationProgress")
            val bar = panel.descendants().filterIsInstance<android.widget.ProgressBar>().single { it.isShownIn(panel) }
            assertEquals(2, bar.progress)
            assertEquals(5, bar.max)
            assertSame(stop, panel.control("Stop translation"))
            send(Status.Failure("Missing", missing = Direction(false, "th")))
            panel.snapshot("WorkspaceDownload")
            panel.control("Show English").performClick()
            send(Status.Result(Translation(english.repeat(24), false, false), Direction(false)))
            panel.snapshot("WorkspaceTranslated")
            assertTrue(panel.scroll.canScrollVertically(1))
            panel.control("Apply changes").performClick()
            panel.snapshot("WorkspaceApply")
            for (choice in panel.buttons.descendants().filterIsInstance<android.widget.Button>()) {
                assertEquals(1, choice.lineCount)
                assertEquals(0, choice.layout.getEllipsisCount(0))
            }
            panel.control("Back to editing").performClick()
            panel.control("Undo").performClick()
            panel.control("Read Aloud").performLongClick()
            panel.snapshot("WorkspaceListen")

            ctx.copyPrivate("こんにちは")
            panel.control("Back to editing").performClick()
            panel.control("Paste").performClick()
            panel.control("Read Aloud").performLongClick()
            panel.descendants().filterIsInstance<SpeechStatus>().single()
                .show(org.eimg.mboard.speech.SystemReading.UNAVAILABLE, "ja")
            panel.snapshot("WorkspaceVoiceSetup")
            val setup = panel.descendants().filterIsInstance<android.widget.Button>().single { it.text.contains("Japanese") && it.isShownIn(panel) && it.parent is SpeechStatus }
            assertTrue(setup.height >= ctx.dp(48) && setup.layout.height <= setup.height)
            setup.performClick()
            val settings = org.robolectric.Shadows.shadowOf(ctx).nextStartedActivity
            assertEquals(android.speech.tts.TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA, settings.action)
            assertNull(settings.extras)
            assertNull(settings.data)
        }
    }

    private fun View.isShownIn(root: View) = generateSequence(this) { it.parent as? View }
        .takeWhile { it !== root }.all { it.visibility == View.VISIBLE }

    @Test fun recordingAndReviewFitTheNarrowToolbar() {
        Robolectric.buildActivity(Activity::class.java).setup().use { screen ->
            val ctx = screen.get()
            lateinit var send: (VoiceUpdate) -> Unit
            org.robolectric.Shadows.shadowOf(ctx.application).grantPermissions(android.Manifest.permission.RECORD_AUDIO)
            val service = Robolectric.buildService(Keyboard::class.java).create().get()
            val field = android.widget.EditText(ctx)
            ctx.setContentView(field)
            field.requestFocus()
            val info = EditorInfo()
            val ic = field.onCreateInputConnection(info)!!
            val input = service.onCreateInputMethodInterface()
            input.bindInput(android.view.inputmethod.InputBinding(ic, null, 0, 0))
            input.startInput(ic, info)
            val board = service.onCreateInputView() as Keys
            service.onStartInputView(info, false)
            service.createRecording = { _, report ->
                send = report
                object : Recording {
                    override fun start() = Unit
                    override fun stop() = Unit
                    override fun cancel() = Unit
                }
            }
            fun snapshot(name: String) = capture(name, board, 640, board.boardHeight)
            fun action(name: String) = board.descendants().single { it.contentDescription == name }
            action("Burmese dictation").performClick()
            snapshot("Starting")
            send(VoiceUpdate.Meter(1, 66))
            snapshot("Listening")
            val stop = action("Finish dictation")
            assertTrue(stop.width >= ctx.dp(46))
            send(VoiceUpdate.Draft("ဒီနေ့ မင်္ဂလာပါ။ ကျေးဇူးတင်ပါတယ်။ ဒီနေ့ မင်္ဂလာပါ။ ကျေးဇူးတင်ပါတယ်။"))
            snapshot("LiveDraft")
            action("က").performClick()
            send(VoiceUpdate.Reading)
            snapshot("Processing")
            assertEquals(View.GONE, stop.visibility)
            send(VoiceUpdate.Result("မင်္ဂလာပါ။"))
            snapshot("Review")
            action("Insert dictation").performClick()
            snapshot("DictationUndo")
            val undo = action("Undo")
            assertTrue(undo.descendants().filterIsInstance<android.widget.TextView>().any { it.text == "Undo" })
            assertTrue(undo.width >= ctx.dp(48))
            assertEquals(stop.height, undo.height)
            undo.performClick()
            for ((name, message) in listOf("Quiet" to VoiceUpdate.Problem.INSUFFICIENT_SPEECH,
                "Short" to VoiceUpdate.Problem.TOO_SHORT, "Blank" to VoiceUpdate.Problem.NO_TRANSCRIPT)) {
                action("Burmese dictation").performClick()
                send(VoiceUpdate.Problem(message))
                capture("Dictation$name", board, ctx.dp(280), board.boardHeight)
                val notice = board.descendants().filterIsInstance<TextView>().single { it.text == message }
                assertEquals(1, notice.lineCount)
                assertEquals(0, notice.layout.getEllipsisCount(0))
                assertTrue(notice.layout.height <= notice.height)
            }
            service.onFinishInputView(true)
        }
    }

    @Test fun liteReaderFitsACompactPhone() {
        stageVoice(org.robolectric.RuntimeEnvironment.getApplication(), org.eimg.mboard.speech.ReadingVoice.HTET_MYAT)
        val tab = android.content.Intent().putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, tab).setup().use {
            val main = it.get().findViewById<View>(android.R.id.content)
            main.descendants().single { it.contentDescription == "အသံထွက်ဖတ်ရန်" && it.isShown }.performClick()
            val field = main.descendants().filterIsInstance<android.widget.EditText>().single()
            field.setText("မင်္ဂလာပါ။ Hello world. Please read this message aloud.")
            capture("LiteReader", main, 720, 1560)
            val play = main.descendants().single { it.contentDescription == "Read text aloud" }
            assertTrue(play.isShown && play.isEnabled)
            val title = play.descendants().filterIsInstance<TextView>().single()
            assertEquals("အသံထွက်ဖတ်ပါ", title.text.toString())
            assertTrue(title.compoundDrawablesRelative[0] != null)
            assertTrue(title.width < play.width)
            assertEquals(play.width / 2f, title.left + title.width / 2f, 1f)
            assertTrue(field.height > it.get().dp(180))
            capture("LiteReaderNarrow", main, 640, 1280)
            val heading = main.descendants().filterIsInstance<TextView>().single { it.text == "အသံထွက်ဖတ်ရန်" }
            assertEquals(1, heading.lineCount)
            assertTrue(field.height > it.get().dp(100))
            val notice = main.descendants().filterIsInstance<SpeechStatus>().single()
            play.performClick()
            capture("LiteReaderPreparing", main, 640, 1280)
            val spinner = notice.descendants().filterIsInstance<android.widget.ProgressBar>().single()
            assertTrue(spinner.isShown && spinner.isIndeterminate)
            assertTrue(notice.height >= it.get().dp(40))
            val frame = android.graphics.Rect()
            assertTrue(play.getLocalVisibleRect(frame))
            assertEquals(play.height, frame.height())
            play.performClick()
            assertFalse(spinner.isShown)
            play.performClick()
            assertTrue(spinner.isShown)
            main.descendants().single { v -> v.contentDescription == "Stop" }.performClick()
            assertFalse(notice.isShown)
        }
    }

    @Config(qualifiers = "w320dp-h640dp-xhdpi")
    @Test fun savedNoteActionsFitWithAnInlineTranslation() {
        stageVoice(org.robolectric.RuntimeEnvironment.getApplication(), org.eimg.mboard.speech.ReadingVoice.HTET_MYAT)
        val tab = android.content.Intent().putExtra(SPEECH_TAB, true)
        val app = org.robolectric.RuntimeEnvironment.getApplication()
        org.eimg.mboard.speech.Notebook(app).use { notes ->
            notes.save(null, "မနက်ဖြန် ပြန်တွေ့ကြမယ်။")
            val id = notes.save(null, "မင်္ဂလာပါ။ ဒီနေ့ အစည်းအဝေး ရှိပါတယ်။")
            assertTrue(notes.attach(notes.find(id)!!, "en", "Hello. We have a meeting today."))
        }
        Robolectric.buildActivity(VoiceNotes::class.java, tab).setup().use { screen ->
            val main = screen.get().findViewById<View>(android.R.id.content)
            fun action(name: String): View {
                val deadline = System.nanoTime() + 10_000_000_000L
                while (System.nanoTime() < deadline) {
                    org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
                    main.descendants().firstOrNull { it.contentDescription == name }?.let { return it }
                    Thread.sleep(10)
                }
                error(name)
            }
            action("View saved translation").performClick()
            val actions = listOf("Read note aloud", "Hide translation", "Copy note", "Note options",
                "Read translation aloud", "Copy translation").map(::action)
            val scroll = main.descendants().filterIsInstance<android.widget.ScrollView>().first()
            val mic = action("Record Burmese")
            val rings = mic.parent.parent.parent as View
            capture("NoteTranslation", main, 640, 1280)
            assertTrue(scroll.bottom > rings.top)
            assertNull(rings.background)
            val caption = main.descendants().filterIsInstance<TextView>()
                .single { it.text.toString() == Translation("", false, false).explanation() }
            assertEquals(1, caption.lineCount)
            val bounds = android.graphics.Rect()
            caption.getDrawingRect(bounds)
            scroll.offsetDescendantRectToMyCoords(caption, bounds)
            scroll.scrollTo(0, bounds.bottom - rings.top + screen.get().dp(24))
            capture("NoteTranslationNarrow", main, 640, 1280)
            assertTrue(bounds.bottom - scroll.scrollY <= rings.top)
            for (button in actions) {
                assertTrue(button.isShown)
                assertTrue(button.width >= screen.get().dp(48) && button.height >= screen.get().dp(48))
            }
            action("Read note aloud").performClick()
            capture("NotePreparing", main, 640, 1280)
            val badge = main.descendants().filterIsInstance<SpeechStatus>().single { it.isShown }
            val slot = badge.parent as android.widget.LinearLayout
            val controls = slot.getChildAt(slot.indexOfChild(badge) + 1)
            assertTrue(controls.top - badge.bottom >= screen.get().dp(8))
            action("Stop").performClick()
            main.descendants().single { it.contentDescription?.endsWith("Choose language") == true }.performClick()
            val dialog = org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog()
            capture("NoteLanguages", dialog.window!!.decorView, 600, 1000)
            dialog.dismiss()
        }
    }

    @Test fun savedNotesKeepTheMicrophoneAboveTheTabs() {
        val tab = android.content.Intent().putExtra(SPEECH_TAB, true)
        val app = org.robolectric.RuntimeEnvironment.getApplication()
        org.eimg.mboard.speech.Notebook(app).use { notes ->
            val today = java.time.LocalDate.now()
            repeat(8) {
                val date = today.minusDays(7L - it).atStartOfDay(java.time.ZoneId.systemDefault())
                notes.save(null, "မင်္ဂလာပါ။ ဒီနေ့ အစည်းအဝေး ရှိပါတယ်။", date.toInstant().toEpochMilli())
            }
        }
        Robolectric.buildActivity(VoiceNotes::class.java, tab).setup().use {
            val main = it.get().findViewById<View>(android.R.id.content)
            val deadline = System.nanoTime() + 10_000_000_000L
            while (main.descendants().none { v -> v.contentDescription == "Note options" }) {
                check(System.nanoTime() < deadline)
                org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
                Thread.sleep(10)
            }
            capture("SpeechHistory", main, 720, 1560)
            val heading = main.descendants().filterIsInstance<TextView>().single { v -> v.text == "MSpeech Lite" }
            assertEquals(1, heading.lineCount)
            val calendar = main.descendants().single { v -> v.contentDescription == "Choose date" }
            val reader = main.descendants().single { v -> v.contentDescription == "အသံထွက်ဖတ်ရန်" }
            assertTrue(calendar.isShown && reader.isShown && reader.parent !== calendar.parent)
            val scroll = main.descendants().filterIsInstance<android.widget.ScrollView>().first()
            assertTrue(scroll.canScrollVertically(1))
            val mic = main.descendants().single { v -> v.contentDescription == "Record Burmese" }
            assertTrue(mic.isShown)
            assertFalse(scroll.descendants().any { v -> v === mic })
            val rings = mic.parent as View
            assertEquals(it.get().dp(96), rings.width)
            assertEquals(null, (rings.parent as View).background)
            val dock = rings.parent.parent as View
            val continuous = main.descendants().single { v -> v.contentDescription == "Continuous recording" }
            assertSame(reader.parent, rings.parent)
            assertSame(continuous.parent, rings.parent)
            assertTrue(reader.right < rings.left && rings.right < continuous.left)
            assertTrue(scroll.bottom > rings.height + dock.top)
            scroll.scrollTo(0, scroll.getChildAt(0).height)
            val lastCard = scroll.descendants().last { v -> v.contentDescription == "Note options" }
                .parent.parent.parent as View
            val bounds = android.graphics.Rect()
            lastCard.getDrawingRect(bounds)
            scroll.offsetDescendantRectToMyCoords(lastCard, bounds)
            assertTrue(bounds.bottom - scroll.scrollY <= dock.top)
            scroll.scrollTo(0, 0)
            org.robolectric.Shadows.shadowOf(app).grantPermissions(android.Manifest.permission.RECORD_AUDIO)
            it.get().createRecording = { _, report ->
                object : Recording {
                    override fun start() {
                        repeat(20) { report(VoiceUpdate.Meter(2, (it * 29) % 100)) }
                        report(VoiceUpdate.Draft("မင်္ဂလာပါ။ ဒီနေ့ အစည်းအဝေး ရှိပါတယ်။"))
                    }
                    override fun stop() = report(VoiceUpdate.Reading)
                    override fun cancel() = Unit
                }
            }
            mic.performClick()
            capture("NoteDraft", main, 720, 1560)
            assertFalse(calendar.isShown || reader.isShown)
            fun checkDraft() {
                val draft = main.descendants().filterIsInstance<TextView>()
                    .single { v -> v.isShown && v.text.startsWith("မင်္ဂလာပါ။") }
                assertEquals(android.view.Gravity.CENTER_HORIZONTAL,
                    draft.gravity and android.view.Gravity.HORIZONTAL_GRAVITY_MASK)
                assertEquals(main.width - it.get().dp(32), draft.width)
            }
            checkDraft()
            val stop = main.descendants().single { v -> v.contentDescription == "Stop" }
            assertTrue(stop.isShown && !scroll.descendants().any { v -> v === stop })
            stop.performClick()
            capture("NoteProcessing", main, 720, 1560)
            checkDraft()
        }
    }

    @Test fun speechMenuFitsACompactPhone() {
        for (reading in listOf(false, true)) {
            val intent = android.content.Intent()
                .putExtra(SpeechMenuActivity.READER, reading)
                .putExtra(SpeechMenuActivity.HAS_HISTORY, true)
                .putExtra(SpeechMenuActivity.HAS_CONTINUOUS, true)
            Robolectric.buildActivity(SpeechMenuActivity::class.java, intent).setup().use {
                val main = it.get().findViewById<View>(android.R.id.content)
                capture(if (reading) "ReaderMenu" else "SpeechMenu", main, 720, 1560)
                val rows = main.descendants().filterIsInstance<android.widget.Button>().toList()
                val expected = if (reading) listOf("Library", "Saved Audio", "Read Aloud", "Manage Voices")
                    else listOf("Library", "Saved Audio", "Continuous Notes Only", "Speech & Translation",
                        "Manage Voices", "Translation", "Data & Storage", "Original Recordings", "Clear History…")
                val labels = main.descendants().filterIsInstance<TextView>().map { view -> view.text.toString() }
                assertEquals(expected + listOf("About MSpeech", "Help & Info"), labels.filter { label -> label != "Menu" }.toList())
                assertTrue(rows.all { row -> row.height >= row.context.dp(48) && row.layout.lineCount == 1 })
                assertFalse(main.descendants().filterIsInstance<android.widget.ScrollView>().single().canScrollVertically(1))
            }
        }
    }

    @Test fun setupAndPalettes() {
        val tab = android.content.Intent().putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, tab).setup().use {
            capture("SpeechTab", it.get().findViewById(android.R.id.content), 720, 1560)
        }
        for (type in listOf(Practice::class.java, Themes::class.java, Preferences::class.java,
            OfflineTools::class.java, Models::class.java, Help::class.java, ProSetup::class.java)) {
            val ink = KeyboardTest.TestInk()
            Robolectric.buildActivity(type).use {
                (it.get() as? OfflineTools)?.handwritingModel = ink
                it.setup()
                val main = it.get().findViewById<View>(android.R.id.content)
                capture(type.simpleName, main, 720, 1560)
                fun openRow(title: String, destination: Class<*>) {
                    val row = main.descendants().filterIsInstance<android.widget.Button>()
                        .single { it.text.toString().substringBefore('\n') == title }
                    assertTrue(row.performClick())
                    val request = org.robolectric.Shadows.shadowOf(it.get()).nextStartedActivity
                    assertEquals(destination.name, request.component?.className)
                    if (destination == Help::class.java) assertEquals(title, request.getStringExtra(Help.GUIDE))
                }
                if (type == Practice::class.java) openRow(OfflineTools.TITLE, OfflineTools::class.java)
                if (type == OfflineTools::class.java) {
                    openRow("Translation", Models::class.java)
                    openRow(ReadingVoicesActivity.TITLE, ReadingVoicesActivity::class.java)
                    openRow(it.get().getString(R.string.handwriting_title), HandwritingSettings::class.java)
                    openRow(Help.DOWNLOADS, Help::class.java)
                    assertEquals(0, ink.downloads)
                    assertEquals(0, ink.readers)
                }
                if (type == Help::class.java) {
                    openRow(Help.MODES, Help::class.java)
                    openRow(Help.TRANSLATION, Help::class.java)
                }
                if (type == ProSetup::class.java) {
                    openRow(Help.PRO, Help::class.java)
                    assertFalse(main.descendants().any { it is android.widget.EditText })
                    val toggle = main.descendants().filterIsInstance<android.widget.Switch>().single()
                    toggle.performClick()
                    val dialog = org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog()
                    assertFalse(dialog.window!!.decorView.descendants().any { it is android.widget.EditText })
                    assertTrue(dialog.isShowing)
                    dialog.cancel()
                    assertFalse(toggle.isChecked)
                    assertNull(org.robolectric.Shadows.shadowOf(it.get()).lastRequestedPermission)
                    assertFalse(Prefs(it.get()).proEnabled)
                }
                if (type == Preferences::class.java) capture("Feedback", main, 720, 1560)
            }
        }
    }

    @Test
    @Config(qualifiers = "w800dp-h1100dp-night-xhdpi")
    fun tabletNightSetupAndAdaptiveKeyboard() {
        Robolectric.buildActivity(Practice::class.java).setup().use {
            val activity = it.get()
            assertTrue(activity.night)
            capture("TabletNight", activity.findViewById(android.R.id.content), 1600, 2200)
            assertTrue(activity.field.width in activity.dp(530)..activity.dp(640))
        }
        val robot = Robolectric.buildService(Keyboard::class.java).create()
        val keyboard = robot.get()
        val view = keyboard.onCreateInputView() as Keys
        val info = EditorInfo().apply { inputType = android.text.InputType.TYPE_CLASS_TEXT }
        keyboard.onStartInput(info, false)
        keyboard.onStartInputView(info, false)
        assertEquals(BoardStyle.palette(0, keyboard), view.palette)
        capture("TabletKeys", view, 1600, view.boardHeight)
        assertTrue(view.descendants().filterIsInstance<KeyCap>().all {
            it.width >= keyboard.dp(48) && it.height >= keyboard.dp(48)
        })
        robot.destroy()
    }

    @Test
    @Config(qualifiers = "w1280dp-h800dp-land-mdpi")
    fun tabletLandscapeCentersKeysAndKeepsRowsStableDuringEmojiSearch() {
        val robot = Robolectric.buildService(Keyboard::class.java).create()
        val service = robot.get()
        val prefs = Prefs(service)
        prefs.set("paO", true)
        prefs.set("numbers", true)
        prefs.set("hints", true)
        prefs.set("emojiRow", true)
        prefs.set("taller", true)
        val board = service.onCreateInputView() as Keys
        val info = EditorInfo().apply { inputType = android.text.InputType.TYPE_CLASS_TEXT }
        service.onStartInput(info, false)
        service.onStartInputView(info, false)

        fun measure() {
            board.measure(View.MeasureSpec.makeMeasureSpec(1280, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(800, View.MeasureSpec.AT_MOST))
            board.layout(0, 0, 1280, board.measuredHeight)
        }
        fun geometry(root: View) = root.descendants().filterIsInstance<KeyCap>().map {
            val bounds = android.graphics.Rect()
            it.getDrawingRect(bounds)
            board.offsetDescendantRectToMyCoords(it, bounds)
            bounds.offset(0, -board.height)
            bounds
        }.toList()

        measure()
        val original = geometry(board)
        assertEquals(142, original.minOf { it.left })
        assertEquals(1280 - 142, original.maxOf { it.right })
        assertTrue(original.all { it.height() >= 48 && it.bottom <= 0 })
        capture("TabletLandscape", board, 1280, board.height)
        service.switchLanguage(TypingLanguage(true, RegionalLanguage.PA_O))
        assertTrue(board.descendants().filterIsInstance<KeyCap>().any { it.contentDescription == "ꩻ" })
        service.openEmoji()
        val panel = board.descendants().filterIsInstance<EmojiPanel>().single()
        val timeout = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(30)
        while (panel.descendants().none { it.contentDescription == "Search emoji" }) {
            check(System.nanoTime() < timeout) { "Emoji browser unavailable" }
            Thread.sleep(10)
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        }
        measure()
        assertEquals(board.boardHeight, board.height)
        val grid = panel.descendants().filterIsInstance<android.widget.GridView>().single()
        assertEquals(24, grid.numColumns)
        capture("TabletEmoji", board, 1280, board.height)
        panel.descendants().single { it.contentDescription == "Search emoji" }.performClick()
        measure()
        assertTrue(board.emojiRowHeight > 0)
        assertEquals(board.boardHeight - board.emojiRowHeight + 48, board.height)
        assertTrue(board.height <= 440)
        // Both layouts now use the full spacebar without dedicated cursor keys.
        val searchKeys = panel.descendants().filterIsInstance<KeyCap>().map { it.contentDescription }.toList()
        assertTrue("Space" in searchKeys)
        assertTrue("ဋ" in searchKeys && "၏" in searchKeys)
        assertFalse("ႏ" in searchKeys || "ꩻ" in searchKeys)
        assertEquals(RegionalLanguage.PA_O, service.currentLanguage.regional)
        assertEquals(original, geometry(panel))
        panel.descendants().single { it.contentDescription == "Back to emoji" }.performClick()
        measure()
        assertEquals(board.boardHeight, board.height)
        robot.destroy()
    }

    @Test
    @Config(qualifiers = "w1280dp-h800dp-land-mdpi")
    fun tabletPanelsCenterContentAndReflowAtMeasuredWidth() {
        val robot = Robolectric.buildService(Keyboard::class.java).create()
        val service = robot.get()
        val keys = service.onCreateInputView() as Keys
        val info = EditorInfo().apply { inputType = android.text.InputType.TYPE_CLASS_TEXT }
        service.onStartInput(info, false)
        service.onStartInputView(info, false)
        val items = listOf(Snippet("Yangon, Myanmar", "Home address", pinned = true),
            Snippet("မနက်ဖြန် တွေ့ကြမယ်နော်။ ကျေးဇူးတင်ပါတယ်။"), Snippet("https://example.com", "Website"),
            Snippet("I’ll call you when I get there.", "Quick reply"), Snippet("မင်္ဂလာပါ။"),
            Snippet("Mon – Fri, 9 am to 5 pm", "Opening hours"))
        fun press(label: String) = keys.descendants().first { it.contentDescription == label && it.isClickable }.performClick()
        fun panel() = keys.descendants().filterIsInstance<Tray>().single()
        press("Saved Text")
        capture("TabletEmptySavedText", keys, 1280, keys.boardHeight)
        val help = panel().body.getChildAt(0) as TextView
        assertEquals(2, help.lineCount)
        assertTrue(help.width <= 480)
        assertTrue(kotlin.math.abs(panel().body.width - help.left - help.right) <= 1)
        press("Close panel")
        assertTrue(SavedText(service).save(emptyList(), items))
        press("Saved Text")
        for (width in listOf(1280, 319, 320, 679, 680)) {
            capture("TabletSavedText$width", keys, width, keys.boardHeight)
            val tray = panel()
            val rows = tray.body.descendants().filter { it.isLongClickable }.toList()
            assertEquals(items.size, rows.size)
            assertEquals(width >= 320, rows[0].top == rows[1].top)
            assertTrue(rows[2].top > rows[0].bottom)
            assertTrue(rows.all { it.height >= 48 && it.right <= tray.body.width })
            assertEquals(minOf(920, width - 24), tray.header.width)
            assertEquals(width, tray.header.left + tray.header.right)
            assertEquals(0, tray.buttons.childCount)
        }
        press("Close panel")
        press("Keyboard tools")
        capture("TabletTools", keys, 1280, keys.boardHeight)
        assertEquals(920, panel().body.width)
        press("Keyboard themes")
        capture("TabletThemes", keys, 1280, keys.boardHeight)
        assertEquals(920, panel().body.width)
        press("Close panel")
        press("Keyboard tools")
        press("Text editing")
        capture("TabletEditing", keys, 1280, keys.boardHeight)
        assertEquals(720, panel().body.width)
        val sheet = workspace(service, "နေကောင်းလား။ အဆင်ပြေရဲ့လား။", online = true)
        for (width in listOf(1280, 680, 679)) {
            capture("TabletWorkspace$width", sheet, width, keys.boardHeight)
            assertEquals(minOf(720, width - 24), sheet.header.width)
            assertEquals(if (width >= 680) 480 else width - 24, sheet.buttons.width)
            sheet.checkRow(sheet.buttons, 40)
        }
        val controls = Resize(service, Adjustment.HEIGHT, 100, 150, {}) {}
        capture("TabletResize", controls, 1280, 84)
        assertEquals(720, controls.getChildAt(0).width)
        val captions = controls.descendants().filterIsInstance<android.widget.Button>().toList()
        assertEquals(listOf("Cancel", "Reset", "Done"), captions.map { it.text.toString() })
        for (button in captions) {
            val pixels = Bitmap.createBitmap(button.width, button.height, Bitmap.Config.ARGB_8888)
            button.draw(Canvas(pixels))
            val center = button.width / 2
            val fill = pixels.getPixel(center, 4)
            assertTrue("Missing caption: ${button.text}", (10 until button.height - 10).any { y ->
                (center - 30..center + 30).any { x -> pixels.getPixel(x, y) != fill }
            })
            pixels.recycle()
        }
        robot.destroy()
    }

    @Test fun nativeKeyboardLabelsAndGeometry() {
        val robot = Robolectric.buildService(Keyboard::class.java).create()
        val service = robot.get()
        val prefs = Prefs(service)
        val keys = service.onCreateInputView() as Keys
        val info = EditorInfo().apply { inputType = android.text.InputType.TYPE_CLASS_TEXT }
        service.onStartInput(info, false)
        service.onStartInputView(info, false)
        // Android measures the input view against the available screen, not a fixed height.
        keys.measure(View.MeasureSpec.makeMeasureSpec(720, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(1500, View.MeasureSpec.AT_MOST))
        assertEquals(keys.boardHeight, keys.measuredHeight)
        capture("Myanmar", keys, 720, keys.boardHeight)
        keys.descendants().single { it.contentDescription == "Saved Text" }.performClick()
        capture("EmptySavedText", keys, 720, keys.boardHeight)
        keys.descendants().single { it.contentDescription == "Close panel" }.performClick()
        val keyViews = keys.descendants().filterIsInstance<KeyCap>().toList()
        assertTrue(keyViews.size >= 44)
        assertTrue(keyViews.all { it.typeface == android.graphics.Typeface.DEFAULT && !it.paint.isFakeBoldText })
        val globe = keyViews.single { it.contentDescription == "Switch to English" }
        val period = keyViews.single { it.contentDescription == "။" }
        assertEquals(1.2f * period.width, globe.width.toFloat(), 2f)
        val secondRow = keyViews.filter { it.contentDescription in listOf("က", "န", "တ", "စ") }
        assertEquals(4, secondRow.size)
        assertEquals(1, secondRow.map { it.baseline }.distinct().size)
        assertTrue(keyViews.all { it.width >= 56 && it.height >= 80 && it.contentDescription.isNotBlank() })
        // The insets change the painted face, not the button's tap area.
        fun cap(name: String) = keys.descendants().filterIsInstance<KeyCap>().single { it.contentDescription == name }
        fun insets(key: KeyCap) = android.graphics.Rect().also { key.background.getPadding(it) }
        val myGap = insets(cap("က"))
        assertTrue(cap("Space").height > cap("က").height)
        val oldHeight = keys.boardHeight
        val english = Layout(false, Layer.LETTERS, Shift.OFF, FieldRules(), false, "Done")
        // The service otherwise replaces the manually rendered language on width changes.
        val refresh = keys.toolbarWidthChanged
        keys.toolbarWidthChanged = null
        for (shift in listOf(Shift.OFF, Shift.ONCE)) {
            keys.render(english.copy(my = true, regional = RegionalLanguage.MON, shift = shift))
            capture("Mon$shift", keys, service.dp(320), keys.boardHeight)
            val caps = keys.descendants().filterIsInstance<KeyCap>().toList()
            assertTrue(caps.all { it.width >= service.dp(28) && it.height >= service.dp(40) })
            assertTrue(cap("Space").width >= service.dp(110))
            assertTrue(cap(if (shift == Shift.OFF) "ရ" else "။").isClickable)
            assertTrue(cap("၊").right <= cap("Switch to English").left)
            assertEquals(oldHeight, keys.boardHeight)
        }
        keys.render(english)
        assertEquals(oldHeight, keys.boardHeight)
        capture("EnglishLetters", keys, 720, keys.boardHeight)
        keys.toolbarWidthChanged = refresh
        val enGap = insets(cap("q"))
        assertEquals(myGap.left + myGap.right, enGap.left + enGap.right)
        assertTrue(enGap.top + enGap.bottom > myGap.top + myGap.bottom)
        assertEquals(cap("q").right, cap("w").left)
        val englishSpace = cap("Space").height
        val spaceInsets = insets(cap("Space"))
        keys.render(english.copy(layer = Layer.SYMBOLS))
        capture("Symbols", keys, 720, keys.boardHeight)
        assertEquals(englishSpace, cap("Space").height)
        assertEquals(spaceInsets, insets(cap("Space")))
        assertEquals(myGap.top + myGap.bottom, insets(cap("Delete")).bottom + spaceInsets.top)
        assertEquals(cap("=").width * 2f, cap("Show numpad").width.toFloat(), 2f)
        keys.render(english.copy(layer = Layer.NUMPAD))
        assertEquals(oldHeight, keys.boardHeight)
        capture("Numpad", keys, 720, keys.boardHeight)
        assertEquals(englishSpace, cap("Space").height)
        assertEquals(cap("2").left, cap("0").left)
        assertEquals(cap("=").left, cap("Delete").left)
        keys.render(english.copy(layer = Layer.MORE))
        assertEquals(oldHeight, keys.boardHeight)
        prefs.set("theme", 2)
        prefs.set("numbers", true)
        prefs.set("hints", true)
        keys.render(Layout(false, Layer.LETTERS, Shift.AUTO, FieldRules(), true, "Next"), true)
        capture("English", keys, 720, keys.boardHeight)
        assertEquals(myGap, insets(cap("1")))
        fun checkBaselines(letters: String) {
            val baselines = letters.map { cap(it.toString()).baseline }
            assertTrue(baselines.all { it > 0 })
            assertEquals(1, baselines.distinct().size)
        }
        checkBaselines("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        val capital = cap("E")
        val center = capital.height * .5f + capital.spacing.centerOffset
        assertEquals(center, capital.baseline + (capital.paint.ascent() + capital.paint.descent()) * .5f, 1f)
        keys.render(english.copy(numberRow = true), true)
        layout(keys, 720, keys.boardHeight)
        checkBaselines("abcdefghijklmnopqrstuvwxyz")
        keys.toolbarWidthChanged = null
        for (shift in listOf(Shift.OFF, Shift.ONCE)) {
            keys.render(english.copy(shift = shift, numberRow = true), labelPercent = 150)
            layout(keys, 640, keys.boardHeight)
            checkBaselines(if (shift == Shift.OFF) "abcdefghijklmnopqrstuvwxyz" else "ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        }
        keys.toolbarWidthChanged = refresh
        val withNumbers = keys.boardHeight
        assertTrue(withNumbers > oldHeight)
        keys.render(Layout(true, Layer.LETTERS, Shift.ONCE, FieldRules(), true, "Search"), true)
        capture("Shift", keys, 640, keys.boardHeight)
        assertEquals(withNumbers, keys.boardHeight)
        val burmeseSpace = cap("Space").height
        keys.render(english.copy(my = true, layer = Layer.NUMPAD, numberRow = true, myanmarDigits = true))
        assertEquals(withNumbers, keys.boardHeight)
        capture("MyanmarNumpad", keys, 640, keys.boardHeight)
        assertEquals(burmeseSpace, cap("Space").height)
        keys.render(Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), true, "Search"), true)
        capture("NumberRow", keys, 640, keys.boardHeight)
        checkBaselines("ဆတနမအပကငသစ")
        val digits = keys.descendants().filterIsInstance<KeyCap>().filter {
            it.contentDescription.toString().singleOrNull()?.let { c -> c in '၀'..'၉' } == true
        }.toList()
        assertEquals(10, digits.size)
        assertEquals(1, digits.map { it.baseline }.distinct().size)
        assertTrue(keys.descendants().filterIsInstance<KeyCap>().all { it.width > 0 && it.height > 0 })
        keys.descendants().first { it.contentDescription == "Keyboard tools" }.performClick()
        capture("Tools", keys, 720, keys.boardHeight)
        capture("ToolsNarrow", keys, 640, keys.boardHeight)
        for (subtitle in listOf("ပြော၊ ဘာသာပြန်၊ နားထောင်")) {
            val label = keys.descendants().filterIsInstance<TextView>().single { it.text == subtitle }
            assertEquals(0, label.layout.getEllipsisCount(0))
            assertTrue(label.layout.height <= label.height)
        }
        keys.descendants().first { it.contentDescription == "Text editing" && it.isClickable }.performClick()
        capture("EditingPad", keys, 720, keys.boardHeight)
        keys.descendants().single { it.contentDescription == "Close panel" }.performClick()
        keys.render(Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), true, "Done"),
            heightLimit = 295)
        assertEquals(295, keys.boardHeight)
        assertFalse(prefs.emojiRow)
        fun measureTypingKeys() {
            service.onStartInputView(info, false)
            keys.measure(View.MeasureSpec.makeMeasureSpec(720, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(1500, View.MeasureSpec.AT_MOST))
            keys.layout(0, 0, 720, keys.measuredHeight)
        }
        for (numbers in listOf(false, true)) {
            prefs.set("numbers", numbers)
            for (percent in listOf(75, 100, 150)) {
                prefs.heightPercent = percent
                prefs.setLabelPercent(true, 150)
                prefs.set("emojiRow", false)
                measureTypingKeys()
                val height = cap("က").height
                val font = cap("က").textSize
                prefs.set("emojiRow", true)
                measureTypingKeys()
                assertEquals(!(numbers && percent == 150), keys.emojiRowHeight > 0)
                assertEquals(height, cap("က").height)
                assertEquals(font, cap("က").textSize)
                assertTrue(keys.boardHeight <= service.dp(780 * 58 / 100))
            }
        }
        val pad = EditorInfo().apply {
            inputType = android.text.InputType.TYPE_CLASS_NUMBER or android.text.InputType.TYPE_NUMBER_FLAG_DECIMAL
            imeOptions = EditorInfo.IME_ACTION_DONE
        }
        service.onStartInput(pad, false)
        service.onStartInputView(pad, false)
        capture("Digits", keys, 720, keys.boardHeight)
        assertFalse(keys.descendants().any { it.contentDescription == "Language Tools" })
        val secret = EditorInfo().apply {
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD
            imeOptions = EditorInfo.IME_ACTION_GO
        }
        service.onStartInput(secret, false)
        service.onStartInputView(secret, false)
        capture("Password", keys, 720, keys.boardHeight)
        assertEquals(0, keys.emojiRowHeight)
        assertTrue(keys.descendants().none { it.contentDescription == "Emoji" })
        robot.destroy()
    }

    @Test
    @Config(qualifiers = "w640dp-h320dp-land-xhdpi")
    fun actualCompactSearchBudget() {
        val robot = Robolectric.buildService(Keyboard::class.java).create()
        val service = robot.get()
        val keys = service.onCreateInputView() as Keys
        val prefs = Prefs(service)
        prefs.set("theme", 2)
        prefs.set("numbers", true)
        prefs.set("emojiRow", true)
        val info = EditorInfo().apply { inputType = android.text.InputType.TYPE_CLASS_TEXT }
        service.onStartInput(info, false)
        service.onStartInputView(info, false)
        assertEquals(0, keys.emojiRowHeight)
        val base = Layout(true, Layer.LETTERS, Shift.OFF, FieldRules(), true, "Done")
        keys.render(base, true)
        val available = keys.boardHeight - service.dp(48)
        val layout = base.copy(numberRow = searchNumbers(service, prefs, keys.boardHeight))
        assertFalse(layout.numberRow)
        keys.render(layout, heightLimit = available)
        assertEquals(available, keys.boardHeight)
        capture("LandscapeSearch", keys, 1280, available)
        val tray = Tray(service, "Text editing") {}
        EditingPad(tray, service.dp(186), true, true) { _, _ -> true }
        capture("EditingLandscape", tray, 1280, service.dp(186))
        assertTrue(tray.body.height <= (tray.body.parent as View).height)
        assertTrue(keys.descendants().filterIsInstance<KeyCap>().all { it.height >= service.dp(22) })
        robot.destroy()
    }

    @Test
    @Config(qualifiers = "w320dp-h680dp-xhdpi")
    fun narrowLargeTextSetup() {
        org.robolectric.RuntimeEnvironment.setFontScale(1.45f)
        try {
            Robolectric.buildActivity(Practice::class.java).setup().use {
                val root = it.get().findViewById<View>(android.R.id.content)
                capture("LargeText", root, 640, 1360)
                assertTrue(it.get().field.width > 0)
                val buttons = root.descendants().filterIsInstance<android.widget.Button>().toList()
                assertTrue(buttons.isNotEmpty())
                assertTrue(buttons.all { b -> b.height >= b.context.dp(48) })
            }
        } finally {
            org.robolectric.RuntimeEnvironment.setFontScale(1f)
        }
    }

    @Test fun palettesHaveReadableLabelsAndCropStaysInside() {
        fun ratio(a: Int, b: Int): Float {
            val x = Color.luminance(a or Color.BLACK)
            val y = Color.luminance(b or Color.BLACK)
            return (maxOf(x, y) + .05f) / (minOf(x, y) + .05f)
        }
        for (p in BoardStyle.palettes + dark + BoardStyle.palette(0, true)) {
            for (surface in listOf(p.card, p.base)) {
                val hint = p.placeholder(surface)
                val contrast = androidx.core.graphics.ColorUtils.calculateContrast(hint, surface or Color.BLACK)
                assertTrue(contrast >= 4.5 && contrast < ratio(p.ink, surface))
            }
            assertTrue(ratio(p.ink, p.card) >= 4.5f)
            assertTrue(ratio(p.onAccent, p.accent) >= 4.5f)
            assertTrue(ratio(p.ink, p.soft) >= 4.5f)
        }
        val photo = Bitmap.createBitmap(340, 750, Bitmap.Config.ARGB_8888)
        val a = BoardStyle.crop(photo, 700, 240, 0)
        val b = BoardStyle.crop(photo, 700, 240, 100)
        assertEquals(0, a.top)
        assertEquals(750, b.bottom)
        assertEquals(340, b.width())
        photo.recycle()
    }
}
