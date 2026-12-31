package org.eimg.mboard

import android.app.Activity
import android.content.*
import android.net.Uri
import android.view.inputmethod.EditorInfo
import android.widget.*
import org.eimg.mboard.editor.AndroidEditor
import org.eimg.mboard.engine.*
import org.eimg.mboard.engine.VerifiedEdits.Result.*
import org.eimg.mboard.pro.*
import org.eimg.mboard.speech.Note
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.translation.*
import org.eimg.mboard.ui.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
class ReviewTest {
    private val activity by lazy { Robolectric.buildActivity(Activity::class.java).setup().get() }
    private val field by lazy {
        EditText(activity).apply {
            activity.setContentView(this)
            requestFocus()
            setText("Thank you.")
            setSelection(length())
        }
    }
    private val editor by lazy {
        val ic = field.onCreateInputConnection(EditorInfo())!!
        AndroidEditor({ ic }) { error("delete is not a review action") }.apply { restart(true) }
    }
    private val edits by lazy { VerifiedEdits(editor) }
    private lateinit var panel: WorkspacePanel
    private val answered = mutableListOf<(Status) -> Unit>()
    private val routes = mutableListOf<Direction?>()
    private val sources = mutableListOf<String>()
    private val calls = mutableListOf<VerifiedEdits.Result>()
    private val inserted = mutableListOf<String>()
    private val translated = "ကျေးဇူးတင်ပါတယ်။"
    private var verified = true
    private var closes = 0
    private val phrase = mutableListOf<(VoiceUpdate) -> Unit>()

    /** Records requests and answers from memory. Nothing in these tests reaches a microphone or the network. */
    private inner class Online {
        val preferences = mutableListOf<String?>()
        val styles = mutableListOf<Pair<String, String>>()
        val speech = mutableListOf<Pair<Boolean, String>>()
        val replies = ArrayDeque<() -> org.json.JSONObject>()
        val captures = mutableListOf<Mic>()
        val cancelled = java.util.concurrent.atomic.AtomicInteger()
        inner class Mic(val level: (Int) -> Unit, val segment: (ByteArray) -> Unit, val done: (String?) -> Unit) :
            ProCapture(activity, false, level, segment, done) {
            var stops = 0
            var cancels = 0
            override fun start() = level(40)
            override fun stop() { stops++ }
            override fun cancel() { cancels++ }
        }
        val service = ProService({ _, _, level, segment, done -> Mic(level, segment, done).also { captures += it } }, {
            object : ProClient() {
                override fun voice(audio: ByteArray, instruction: Boolean, draft: String): org.json.JSONObject {
                    speech += instruction to draft
                    return replies.removeFirst()()
                }
                override fun refine(draft: String, style: String, preference: String?): org.json.JSONObject {
                    preferences += preference
                    styles += draft to style
                    return replies.removeFirst()()
                }
                override fun cancel() { cancelled.incrementAndGet() }
            }
        }, { _, audio, _ -> "part" + audio.first() })
        fun reply(text: String, raw: String = "") { replies += { org.json.JSONObject().put("text", text).put("raw", raw) } }
        fun fail(status: Int) { replies += { throw ProError(status) } }
    }
    private val pro = Online()

    private fun begin(online: Boolean = false, draft: Boolean = true, canReplace: Boolean = true,
                      canInsert: Boolean = true, opening: WorkspacePanel.Opening = WorkspacePanel.Opening.PREVIEW): WorkspacePanel {
        val at = if (draft) editor.draft()!! else null
        val host = WorkspaceHost(
            microphone = { true }, proAllowed = { online }, current = { true }, verified = { verified }, insert = { inserted += it },
            apply = { value, replace ->
                val result = if (replace) edits.apply(at!!, at.left.length, value) else edits.apply(at!!, 0, "\n\n" + value)
                calls += result
                if (result != VERIFIED) panel.rejected("Changed")
            }, freeMemory = {}, setup = {}, translator = Translator { _, source, route, report ->
                sources += source
                routes += route
                answered += report
                TranslationJob()
            }, record = { _, report ->
                phrase += report
                object : Recording {
                    override fun start() = report(VoiceUpdate.Meter(0, 40))
                    override fun stop() = report(VoiceUpdate.Reading)
                    override fun cancel() = Unit
                }
            }, pro = pro.service)
        panel = WorkspacePanel(activity, online, { closes++ }, host)
        activity.addContentView(panel, android.widget.FrameLayout.LayoutParams(-1, -2, android.view.Gravity.BOTTOM))
        panel.begin(at?.let { WorkspaceDraft(it.left, canReplace, true) }, canInsert = canInsert, opening = opening)
        return panel
    }

    private fun respond(index: Int = answered.lastIndex, text: String = translated, route: Direction? = null) =
        answered[index](Status.Result(Translation(text, false, false), route))

    private fun find(name: String) = panel.descendants().firstOrNull {
        ((it.contentDescription ?: (it as? Button)?.text)?.toString()?.removeSuffix(", Pro online") == name) &&
            generateSequence(it) { view -> view.parent as? android.view.View }.all { view -> view.visibility == android.view.View.VISIBLE }
    }
    private fun button(name: String) = find(name) ?: error("Missing $name")
    private fun translate() = panel.descendants().first {
        it is ImageButton && it.contentDescription?.startsWith("Translate to ") == true
    }.performClick()
    private fun shows(text: String) = panel.descendants().filterIsInstance<TextView>()
        .any { it.visibility == android.view.View.VISIBLE && it.text.toString() == text }

    private fun choose(anchor: String, title: String) {
        button(anchor).performClick()
        if (anchor == "Refine") {
            shadowOf(android.os.Looper.getMainLooper()).idle()
            find(title)?.let { it.performClick(); return }
            error("Missing style $title")
        }
        val menu = ToolMenu.latest ?: error("No menu")
        if (!menu.choose(title)) {
            val opened = menu.choose("More Languages") || menu.choose("System Voices") ||
                (menu.list?.adapter as? android.widget.ListAdapter)?.let { adapter ->
                    (0 until adapter.count).map { adapter.getItem(it) as ToolMenu.Item }
                        .firstOrNull { it.children.isNotEmpty() }?.title?.let(menu::choose)
                } == true
            if (!opened || !menu.choose(title)) error("Missing $title")
        }
    }

    /** Pro replies cross a worker thread before the panel sees them. */
    private fun settle(done: () -> Boolean) {
        for (i in 0 until 400) {
            shadowOf(android.os.Looper.getMainLooper()).idle()
            if (done()) return
            Thread.sleep(5)
        }
        fail("No reply")
    }

    @Test fun suggestRepliesPreviewsBeforeInsertingIndependentText() {
        WritingTool.save(Prefs(activity), mapOf(WritingTool.REPLY to "Short replies", WritingTool.REFINE to "Casual"))
        begin(online = true)
        activity.copyPrivate("Free tonight?")
        button("Paste").performClick()
        button("More").performClick()
        val stale = ToolMenu.latest!!
        assertTrue(pro.styles.isEmpty())
        button("More").performClick()
        val reopened = ToolMenu.latest!!
        stale.choose("Suggest Replies")
        assertTrue(pro.styles.isEmpty())
        button("Undo").performClick()
        reopened.choose("Suggest Replies")
        assertTrue(pro.styles.isEmpty())
        button("Paste").performClick()
        val options = listOf("See you tonight!", "Next time?", "What’s the plan? 👀")
        repeat(5) {
            pro.replies += { org.json.JSONObject().put("replies", org.json.JSONArray(options)) }
        }
        choose("More", "Suggest Replies")
        settle { find(options.last()) != null }
        assertTrue(inserted.isEmpty())
        val first = button(options.first())
        choose("Replying to, Auto", "Auto")
        choose("Replying to, Auto", "Partner")
        settle { find("Replying to, Partner") != null }
        button("Regenerate replies").performClick()
        settle { find("Replying to, Partner") != null && pro.styles.size == 3 }
        button("Back to Language Tools").performClick()
        choose("More", "Suggest Replies")
        settle { find("Replying to, Partner") != null }
        button("Back to Language Tools").performClick()
        button("Paste").performClick()
        choose("More", "Suggest Replies")
        settle { find("Replying to, Auto") != null }
        first.performClick()
        assertTrue(inserted.isEmpty())
        button(options.last()).performClick()
        assertTrue(inserted.isEmpty() && shows(options.last()))
        button("Insert").performClick()
        assertEquals(listOf(options.last()), inserted)
        assertEquals(List(5) { "Short replies" }, pro.preferences)
        assertEquals(List(5) { "Free tonight?" to if (it in 1..3) "Quick Reply: Partner" else "Quick Reply" }, pro.styles)
        assertTrue(calls.isEmpty() && pro.captures.isEmpty())
    }

    @Test fun replyShortcutRequiresExplicitPasteAndAChoiceInAnEmptyField() {
        activity.copyPrivate("First")
        begin(online = true, draft = false, opening = WorkspacePanel.Opening.SUGGEST_REPLIES)
        assertTrue(pro.styles.isEmpty())
        activity.copyPrivate(" ")
        val stale = button("Paste & Suggest")
        stale.performClick()
        activity.copyPrivate("Second")
        stale.performClick()
        assertTrue(pro.styles.isEmpty())
        pro.replies += { org.json.JSONObject().put("replies", org.json.JSONArray(listOf("Yes!", "No", "Later"))) }
        button("Paste & Suggest").performClick()
        settle { find("Yes!") != null }
        assertEquals(listOf("Second" to "Quick Reply"), pro.styles)
        assertTrue(inserted.isEmpty())
        button("Yes!").performClick()
        assertEquals(listOf("Yes!"), inserted)
        assertTrue(calls.isEmpty())
    }

    @Test fun replyShortcutKeepsTheDraftThroughRegenerationAndReviewsLongText() {
        for (length in listOf(201, 200)) {
            val original = "a".repeat(length)
            field.setText(original)
            field.setSelection(length)
            repeat(2) {
                pro.replies += { org.json.JSONObject().put("replies", org.json.JSONArray(listOf("Yes!", "No", "Later"))) }
            }
            begin(online = true, opening = WorkspacePanel.Opening.SUGGEST_REPLIES)
            settle { find("Yes!") != null }
            choose("Replying to, Auto", "Partner")
            settle { find("Replying to, Partner") != null }
            assertEquals(original to "Quick Reply: Partner", pro.styles.last())
            assertEquals(original, field.text.toString())
            button("Yes!").performClick()
            if (length > 200) {
                assertTrue(calls.isEmpty() && shows("Yes!"))
                button("Apply changes").performClick()
                assertTrue(button("Replace").isEnabled)
                panel.dispose()
            } else {
                assertEquals(listOf(VERIFIED), calls)
                assertEquals("Yes!", field.text.toString())
            }
            assertTrue(inserted.isEmpty())
        }
    }

    @Test fun suggestRepliesWithoutInsertionKeepsTheChoiceLocalAndUndoable() {
        begin(online = true, draft = false, canInsert = false)
        activity.copyPrivate("Free tonight?")
        button("Paste").performClick()
        val options = listOf("Yes!", "Next time?", "What time?")
        pro.replies += { org.json.JSONObject().put("replies", org.json.JSONArray(options)) }
        choose("More", "Suggest Replies")
        settle { find(options.first()) != null }
        button(options.first()).performClick()
        assertTrue(shows(options.first()) && button("Copy").isEnabled)
        assertNull(find("Insert"))
        button("Undo").performClick()
        assertTrue(shows("Free tonight?"))
        assertTrue(inserted.isEmpty() && calls.isEmpty())
    }

    @Test fun appendOnlyDraftNeverOffersReplacement() {
        begin(canReplace = false)
        // Pasting identical text still requires explicit restoration of the draft's edit rights.
        activity.copyPrivate("Thank you.")
        button("Paste").performClick()
        assertTrue(button("Insert").isEnabled)
        choose("More", "Restore Original Draft")
        assertNull(find("Insert"))
        translate()
        respond()
        button("Apply changes").performClick()
        assertFalse(button("Replace").isEnabled)
        button("Replace").performClick()
        assertTrue(calls.isEmpty())
        button("Add below").performClick()
        assertEquals(listOf(VERIFIED), calls)
    }

    @Test fun confirmedReplaceBelowAndOneShotUndo() {
        begin()
        assertFalse("An unchanged draft has nothing to apply", find("Apply changes") != null)
        translate()
        respond()
        val checkmark = button("Apply changes")
        checkmark.performClick()
        checkmark.performClick()
        assertEquals(listOf(VERIFIED), calls)
        assertEquals(translated, field.text.toString())
        assertEquals(VERIFIED, edits.undo())
        assertEquals("Thank you.", field.text.toString())
        assertEquals(STALE, edits.undo())
        begin()
        translate()
        val long = "ကျောင်း".repeat(201)
        respond(text = long)
        button("Apply changes").performClick()
        button("Add below").performClick()
        assertEquals("Thank you.\n\n" + long, field.text.toString())
        assertEquals(VERIFIED, edits.undo())
        assertEquals("Thank you.", field.text.toString())
    }

    @Test fun changesWhileReviewingNeverOverwriteOrRetry() {
        fun apply(action: String, change: () -> Unit) {
            begin(canReplace = action == "Replace")
            translate()
            respond()
            change()
            button("Apply changes").performClick()
            if (action == "Add below") button(action).performClick()
            // The result stays readable, but this session can never edit again.
            assertTrue(shows(translated))
            assertTrue(button("Copy").isEnabled)
            assertFalse(button("Paste").isEnabled)
            assertNull(find("Replace"))
        }
        apply("Replace") { field.setSelection(0, 2) }
        assertEquals("Thank you.", field.text.toString())
        field.setSelection(field.length())
        apply("Replace") {
            field.setText("Other day.")
            field.setSelection(field.length())
        }
        apply("Add below") { editor.restart(true) }
        assertEquals(listOf(STALE, STALE, STALE), calls)
        assertEquals("Other day.", field.text.toString())
        assertFalse(edits.canUndo)
    }

    @Test fun pastedTextInsertsButNeverInheritsPermissionToReplace() {
        begin()
        activity.copyPrivate("Copied message")
        assertTrue(shows("Thank you."))
        button("Paste").performClick()
        assertTrue(shows("Copied message"))
        assertNull(find("Apply changes"))
        translate()
        assertNull("The language is identified on the device", routes.single())
        respond(route = Direction(true, "fr"))
        button("Insert").performClick()
        assertEquals(listOf(translated), inserted)
        assertNull(find("Replace"))
        assertTrue(calls.isEmpty())
        begin()
        button("Paste").performClick()
        choose("More", "Restore Original Draft")
        assertTrue(shows("Thank you."))
        assertFalse(button("Refine").isEnabled)
        button("Undo").performClick()
        assertTrue(shows("Copied message"))
        assertTrue(button("Insert").isEnabled)
        assertNull(find("Apply changes"))
        choose("More", "Restore Original Draft")
        translate()
        respond()
        button("Apply changes")
    }

    @Test fun undoRestoresEachPreviewAndClearStaysLocal() {
        begin()
        assertFalse(button("Refine").isEnabled)
        button("Dictate").performClick()
        phrase.last()(VoiceUpdate.Result("Today."))
        assertTrue(shows("Thank you. Today."))
        choose("More", "Restore Original Draft")
        assertTrue(shows("Thank you."))
        button("Undo").performClick()
        assertTrue(shows("Thank you. Today."))
        button("Undo").performClick()
        translate()
        respond()
        button("More").performClick()
        val stale = ToolMenu.latest ?: error("No menu")
        val restore = stale.list?.adapter?.let { adapter ->
            (0 until adapter.count).map { adapter.getItem(it) as ToolMenu.Item }.single { it.title == "Restore Original Draft" }
        } ?: error("No restore row")
        assertEquals("Restore Original Draft", restore.title)
        assertTrue(stale.choose(restore.title))
        assertTrue(shows("Thank you."))
        assertTrue(calls.isEmpty() && inserted.isEmpty())
        button("Undo").performClick()
        assertTrue(shows(translated))
        choose("More", "Clear Preview")
        assertTrue(button("More").isEnabled)
        stale.choose(restore.title)
        assertFalse(button("Copy").isEnabled)
        button("Dictate").performClick()
        phrase.last()(VoiceUpdate.Draft("မင်္ဂလာ"))
        assertTrue(shows("မင်္ဂလာ"))
        assertFalse("A partial phrase is not a result", button("Undo").isEnabled)
        phrase.last()(VoiceUpdate.Result("မင်္ဂလာပါ။"))
        phrase.last()(VoiceUpdate.Result("late"))
        assertTrue(shows("မင်္ဂလာပါ။"))
        for (expected in listOf(null, translated, "Thank you.")) {
            button("Undo").performClick()
            if (expected != null) assertTrue(expected, shows(expected)) else assertFalse(button("Copy").isEnabled)
        }
        assertFalse(button("Undo").isEnabled)
        assertEquals("Thank you.", field.text.toString())
    }

    @Test fun lateTranslationCannotReturnAfterStopOrClose() {
        begin()
        translate()
        assertTrue(shows("Thank you."))
        assertFalse(button("Dictate").isEnabled)
        assertFalse(button("Paste").isEnabled)
        button("Stop translation").performClick()
        respond()
        assertTrue(shows("Thank you."))
        assertFalse(button("Undo").isEnabled)
        translate()
        panel.dispose()
        respond()
        assertFalse(shows(translated))
        assertTrue(calls.isEmpty())

        begin(online = true)
        val started = java.util.concurrent.CountDownLatch(1)
        val gate = java.util.concurrent.CountDownLatch(1)
        pro.replies += { started.countDown(); gate.await(); org.json.JSONObject().put("text", "Late") }
        translate()
        try {
            assertTrue(started.await(2, java.util.concurrent.TimeUnit.SECONDS))
            assertFalse(button("Pro Mode").isEnabled)
            button("Stop translation").performClick()
            assertEquals(1, pro.cancelled.get())
        } finally { gate.countDown() }
        pro.reply(translated)
        translate()
        settle { shows(translated) }
        button("Undo").performClick()
        assertTrue(shows("Thank you."))
        assertFalse(button("Undo").isEnabled)
    }

    @Test fun oversizedOfflineTranslationKeepsTheText() {
        val long = "a ".repeat(1200)
        begin(draft = false)
        activity.copyPrivate(long)
        button("Paste").performClick()
        translate()
        assertTrue(routes.isEmpty())
        assertTrue(shows(org.eimg.mboard.speech.ReadingLimit.DRAFT.message))
        button("Insert").performClick()
        assertEquals(listOf(long), inserted)
    }

    @Test fun translationShortcutPreviewsAndRetargetsTheOriginalUntilConfirmed() {
        val original = field.text.toString()
        begin(opening = WorkspacePanel.Opening.TRANSLATE)
        assertEquals(listOf(original), sources)
        respond()
        assertTrue(shows(translated))
        choose("Translate to မြန်မာ, choose language", "Japanese")
        assertEquals(listOf(original, original), sources)
        respond(text = "ありがとう")
        assertEquals(original, field.text.toString())
        assertTrue(calls.isEmpty())
        button("Apply changes").performClick()
        assertEquals("ありがとう", field.text.toString())
    }

    @Test fun namedSourceTranslatesToAnotherForeignLanguage() {
        begin(draft = false)
        activity.copyPrivate("ขอบคุณ")
        button("Paste").performClick()
        choose("Translate to မြန်မာ, choose language", "Japanese")
        assertEquals(Direction(false, "ja", from = "th"), routes.single())
        respond(text = "ありがとう")
        assertTrue(shows("ありがとう"))
        assertTrue(shows("JA"))
        assertEquals(Direction(false), Languages.preferred(activity))

        // Identifying a Latin-script source must also work when English is the target.
        activity.copyPrivate("Merci beaucoup.")
        button("Paste").performClick()
        choose("Translate to မြန်မာ, choose language", "English")
        val french = routes.last()!!.resolveSource { "fr" }
        assertEquals(Direction(false, "en", from = "fr"), french)
        respond(text = "Thank you.", route = french)
        assertTrue(shows("Thank you.") && shows("EN"))
    }

    @Test fun proKeepsTheTranslatedLanguageAndRetriesOnlyTheChosenStyle() {
        WritingTool.save(Prefs(activity), mapOf(WritingTool.TRANSLATE to "Spoken", WritingTool.REFINE to "Polite"))
        field.setText(translated)
        field.setSelection(field.length())
        begin(online = true)
        pro.reply("Thank you.")
        translate()
        settle { shows("Thank you.") }
        assertEquals(translated to "English", pro.styles.single())
        assertTrue("Urdu is also available offline", "ur" in Languages.choices)
        for ((language, reply) in listOf("Hindi" to "धन्यवाद", "Urdu" to "شکریہ")) {
            pro.reply(reply)
            choose("Translate to English, choose language", language)
            settle { shows(reply) }
            assertEquals(translated to language, pro.styles.last())
            button("Undo").performClick()
            settle { shows("Thank you.") }
        }
        pro.fail(503)
        choose("Refine", "Natural")
        settle { shows("Retry") }
        assertEquals("Thank you." to "Natural", pro.styles.last())
        pro.reply("Thanks!")
        button("Retry").performClick()
        settle { shows("Thanks!") }
        assertEquals(listOf("Spoken", "Spoken", "Spoken", "Polite", "Polite"), pro.preferences)
        assertEquals(5, pro.styles.size)
        assertEquals("Thank you." to "Natural", pro.styles.last())
        choose("More", "Restore Original Draft")
        assertTrue(shows(translated))
        button("Undo").performClick()
        assertTrue(shows("Thanks!"))
        assertEquals(5, pro.styles.size)
        pro.reply("Thanks!")
        choose("Refine", "Shorter")
        settle { shows("စာအပြောင်းအလဲ မရှိပါ။") }
        button("Undo").performClick()
        assertTrue("An unchanged reply is not an Undo step", shows("Thank you."))

        // Selecting the locally detected source language is still a translation.
        pro.reply("ကျေးဇူးပါ။")
        choose("Translate to English, choose language", "မြန်မာ")
        settle { shows("ကျေးဇူးပါ။") }
        pro.reply("ありがとう")
        choose("Translate to မြန်မာ, choose language", "Japanese")
        settle { shows("ありがとう") }
        assertEquals(translated to "Japanese", pro.styles.last())
        assertTrue(routes.isEmpty())
        assertEquals(translated, field.text.toString())
    }

    @Test fun switchingModeStaysInTheSessionAndNeverSendsOffline() {
        begin(online = true)
        button("Continuous dictation")
        button("Pro Mode").performClick()
        assertTrue(shows("Offline Mode") && shows("Thank you."))
        assertTrue(find("Continuous dictation") == null && !button("Refine").isEnabled)
        button("Dictate").performClick()
        assertFalse("Recording keeps its mode", button("Offline Mode").isEnabled)
        phrase.last()(VoiceUpdate.Result(""))
        translate()
        respond()
        assertEquals(1, routes.size)
        assertTrue(pro.styles.isEmpty() && pro.captures.isEmpty())
        // Undo can bring back a language that only the other mode supports.
        choose("Translate to မြန်မာ, choose language", "Swedish")
        assertEquals("sv", routes.last()?.language)
        button("Stop translation").performClick()
        choose("More", "Clear Preview")
        button("Offline Mode").performClick()
        button("Undo").performClick()
        assertTrue(shows("Pro Mode") && shows(translated))
        pro.reply("Thanks.")
        translate()
        settle { shows("Thanks.") }
        assertEquals("Thank you." to "မြန်မာ", pro.styles.single())
        pro.fail(0)
        translate()
        settle { button("Pro Mode").isEnabled }
        assertTrue(shows("Thanks."))
        button("Pro Mode").performClick()
        assertTrue(shows("Offline Mode") && shows("Thanks."))
        assertEquals("Changing modes never resubmits the failed translation", 2, routes.size)
        assertEquals(2, pro.styles.size)
        begin()
        assertTrue("With Pro off the label is plain text", shows("Offline Mode") && find("Offline Mode") == null)
    }

    @Test fun proStopsBeforeSendingAndDropsRepliesWhenTheFieldChanges() {
        begin(online = true)
        verified = false
        choose("Refine", "Polite")
        assertTrue(pro.styles.isEmpty())
        assertFalse(button("Paste").isEnabled)
        assertTrue(button("Copy").isEnabled)
        verified = true
        begin(online = true)
        pro.replies += {
            verified = false
            org.json.JSONObject().put("text", "Late")
        }
        choose("Refine", "Polite")
        settle { !shows("စာပြင်နေသည်…") }
        assertFalse(shows("Late"))
        assertTrue(shows("Thank you."))
        verified = true
        begin(online = true)
        val gate = java.util.concurrent.CountDownLatch(1)
        pro.replies += {
            gate.await()
            org.json.JSONObject().put("text", "Late")
        }
        choose("Refine", "Polite")
        panel.dispose()
        assertEquals(1, pro.cancelled.get())
        gate.countDown()
        Thread.sleep(20)
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertFalse(shows("Late"))
    }

    @Test fun rejectedRegistrationTurnsProOffAndKeepsTheWork() {
        val prefs = Prefs(activity)
        prefs.keyboardDictation = true
        prefs.proEnabled = true
        begin(online = true, draft = false)
        activity.copyPrivate("Copied message")
        button("Paste").performClick()
        pro.fail(401)
        button("Refine").performClick()
        shadowOf(android.os.Looper.getMainLooper()).idle()
        button("Refine, page 1 of 2").performClick()
        button("Refine, page 2 of 2")
        assertTrue(pro.styles.isEmpty())
        button("Romantic").performClick()
        settle { !prefs.proEnabled }
        assertTrue(shows("Copied message"))
        assertFalse(shows("Retry"))
        assertTrue(shows("Offline Mode"))
        assertFalse(button("Refine").isEnabled)
        assertNull(find("Continuous dictation"))
        translate()
        assertEquals(listOf("Copied message"), sources)
        assertEquals(1, pro.styles.size)
        button("Stop translation").performClick()
        button("Insert").performClick()
        assertEquals(listOf("Copied message"), inserted)
    }

    @Test fun quietCaptureStaysLocalAndDiffersFromAnEmptyTranscript() {
        begin(online = true)
        button("Dictate").performClick()
        pro.captures.last().done(null)
        assertTrue(pro.speech.isEmpty())
        assertTrue(shows(VoiceUpdate.Problem.INSUFFICIENT_SPEECH))
        pro.reply(" ")
        button("Dictate").performClick()
        pro.captures.last().segment(ByteArray(4))
        pro.captures.last().done(null)
        settle { shows(VoiceUpdate.Problem.NO_TRANSCRIPT) }
        assertFalse(shows(VoiceUpdate.Problem.INSUFFICIENT_SPEECH))
        assertTrue(shows("Thank you."))
        assertEquals(1, pro.speech.size)
    }

    @Test fun lostNetworkKeepsDictationInOrderAndNeverAppendsAnInstruction() {
        begin(online = true)
        pro.fail(0)
        button("Continuous dictation").performClick()
        val mic = pro.captures.single()
        mic.segment(byteArrayOf(1))
        mic.segment(byteArrayOf(2))
        settle { mic.stops == 1 }
        mic.segment(byteArrayOf(3))
        mic.done(null)
        settle { shows("Thank you. part1 part2 part3") }
        assertTrue(inserted.isEmpty())
        assertEquals(1, pro.speech.size)
        button("Undo").performClick()
        assertTrue(shows("Thank you."))
        pro.fail(0)
        button("Voice Instruction").performClick()
        pro.captures.last().segment(byteArrayOf(4))
        pro.captures.last().done(null)
        settle { button("Pro Mode").isEnabled }
        assertTrue(shows("Thank you."))
    }

    @Test fun continuousDictationStopsWhenSpeechWaitsTooLong() {
        begin(online = true, draft = false)
        button("Continuous dictation").performClick()
        val mic = pro.captures.single()
        assertTrue(button("Stop recording").isEnabled)
        val gate = java.util.concurrent.CountDownLatch(1)
        pro.replies += {
            gate.await()
            org.json.JSONObject().put("text", "Late")
        }
        val audio = List(5) { ByteArray(4) { 1 } }
        mic.preview!!("First")
        mic.segment(audio.first())
        mic.preview!!("Second")
        assertTrue(shows("First Second"))
        audio.drop(1).forEach(mic.segment)
        settle { shows("part1 part1 part1 part1 part1") }
        assertFalse(shows("First Second"))
        assertEquals(1, mic.cancels)
        for (waiting in audio.drop(1)) assertTrue(waiting.all { it == 0.toByte() })
        gate.countDown()
        Thread.sleep(20)
        shadowOf(android.os.Looper.getMainLooper()).idle()
        assertFalse(shows("Late"))
        button("Undo").performClick()
        pro.reply("Hello", raw = "helo")
        button("Dictate").performClick()
        pro.captures.last().segment(ByteArray(4))
        pro.captures.last().done(null)
        settle { shows("Hello") }
        choose("More", "View Transcript")
        assertTrue(shows("helo"))
        button("Back to draft").performClick()
        pro.reply("Hi", raw = "shorter")
        button("Voice Instruction").performClick()
        pro.captures.last().preview!!("Instruction")
        assertTrue(shows("Hello\n\nInstruction"))
        pro.captures.last().segment(ByteArray(4))
        pro.captures.last().done(null)
        settle { shows("Hi") }
        assertEquals(listOf(false to "", false to "", true to "Hello"), pro.speech)
    }

    @Test fun idlePanelClosesButActiveWorkDoesNot() {
        begin()
        val clock = shadowOf(android.os.Looper.getMainLooper())
        translate()
        clock.idleFor(16, java.util.concurrent.TimeUnit.MINUTES)
        assertEquals(0, closes)
        respond()
        clock.idleFor(16, java.util.concurrent.TimeUnit.MINUTES)
        assertEquals(1, closes)
        // A download question and stopped playback also hold private text.
        begin()
        translate()
        answered.last()(Status.Failure("Missing", missing = Direction(false, "th")))
        button("Download")
        clock.idleFor(16, java.util.concurrent.TimeUnit.MINUTES)
        assertEquals(2, closes)
        begin()
        button("Read Aloud").performClick()
        button("Play")
        clock.idleFor(16, java.util.concurrent.TimeUnit.MINUTES)
        assertEquals(3, closes)
    }

    @Test fun memoryPressureStopsShortcutPlaybackWithoutClosingTheDraft() {
        begin(opening = WorkspacePanel.Opening.READ_ALOUD)
        button("Stop playback")
        panel.releaseMemory()
        assertEquals(0, closes)
        assertTrue(shows(field.text.toString()))
        assertTrue(button("Read Aloud").isEnabled)
        assertTrue(button("Copy").isEnabled)
    }

    @Test fun proPasteAndRefineAcceptTenThousandCodePoints() {
        begin(online = true)
        val draft = "a".repeat(9999) + "🙂"
        activity.copyPrivate(draft)
        button("Paste").performClick()
        assertTrue(shows(draft))
        pro.reply("Done")
        choose("Refine", "Natural")
        settle { shows("Done") }
        assertEquals(draft to "Natural", pro.styles.single())
        assertFalse((draft + "a").fitsPro())

        // Valid for a local preview, over the Pro code point limit.
        val long = "ကျောင်း".repeat(1500)
        assertFalse(long.fitsPro())
        activity.copyPrivate(long)
        button("Paste").performClick()
        choose("Refine", "Proofread")
        assertTrue(shows(long) && button("Copy").isEnabled)
        assertEquals(1, pro.styles.size)
        button("Undo").performClick()
        assertTrue(shows("Done"))

        pro.reply(long)
        choose("Refine", "Proofread")
        settle { button("Copy").isEnabled }
        assertTrue(shows("Done"))
        assertEquals(0, closes)
        assertTrue(calls.isEmpty())
    }

    @Test fun longNoteCanBePastedWithoutRelaxingTranslatorLimits() {
        val note = "a".repeat(2001)
        activity.copyPrivate(note)
        assertNull(activity.explicitPaste())
        val field = activity.reviewField("Note", 10000)
        field.setSelection(0)
        assertTrue(field.onTextContextMenuItem(android.R.id.paste))
        assertEquals(note, field.text.toString())
    }

    @Test fun contextMenuPasteAndCopyFollowTheSamePrivacyRules() {
        val board = activity.getSystemService(ClipboardManager::class.java)
        val input = activity.reviewField("Draft", 10000)
        input.setText("undo")
        input.selectAll()
        board.setPrimaryClip(ClipData.newPlainText("", "One").apply { addItem(ClipData.Item("Two")) })
        assertTrue(input.onTextContextMenuItem(android.R.id.paste))
        assertEquals("undo", input.text.toString())
        for (unusable in listOf("", "partial\uD83D", "\uDFFF", "bad\u0000text")) {
            input.selectAll()
            board.setPrimaryClip(ClipData.newPlainText("", unusable))
            assertTrue(input.onTextContextMenuItem(android.R.id.pasteAsPlainText))
            assertEquals("undo", input.text.toString())
        }
        input.selectAll()
        assertTrue(input.onTextContextMenuItem(android.R.id.copy))
        assertTrue(board.primaryClipDescription!!.extras.getBoolean("android.content.extra.IS_SENSITIVE"))
        assertEquals("undo", activity.explicitPaste())
    }

    @Test fun privateCutAndPasteNeverSplitAnEmoji() {
        val input = activity.reviewField("Draft", 10000)
        input.setText("A😀B")
        activity.copyPrivate("new")
        input.setSelection(2)
        assertTrue(input.onTextContextMenuItem(android.R.id.paste))
        assertEquals("A😀B", input.text.toString())
        input.setSelection(1, 2)
        assertTrue(input.onTextContextMenuItem(android.R.id.cut))
        assertEquals("A😀B", input.text.toString())
        assertEquals("new", activity.explicitPaste())
        input.setSelection(1, 3)
        assertTrue(input.onTextContextMenuItem(android.R.id.cut))
        assertEquals("AB", input.text.toString())
        assertEquals("😀", activity.explicitPaste())
        assertTrue(input.onTextContextMenuItem(android.R.id.paste))
        assertEquals("A😀B", input.text.toString())
    }

    @Test fun pasteOnlyAcceptsSinglePlainTextAndReviewNeverAutoPastes() {
        val clipboard = activity.getSystemService(ClipboardManager::class.java)
        clipboard.setPrimaryClip(ClipData.newRawUri("file", Uri.parse("content://example.unused/item")))
        assertNull(activity.explicitPaste())
        clipboard.setPrimaryClip(ClipData.newPlainText("", "One").apply { addItem(ClipData.Item("Two")) })
        assertNull(activity.explicitPaste())
        activity.copyPrivate("One")
        assertTrue(clipboard.primaryClipDescription!!.extras.getBoolean("android.content.extra.IS_SENSITIVE"))
        assertEquals("One", activity.explicitPaste())
        Robolectric.buildActivity(Translate::class.java).setup().use {
            assertTrue(it.get().isFinishing)
        }
    }

    @Test fun additionalLanguagesUseEnglishInBothDirections() {
        val outbound = Direction(false, "th")
        val result = outbound.translate("ကျေးဇူးတင်ပါတယ်။", { source, my ->
            assertFalse(my)
            assertEquals(translated, source)
            Translation("Thank you.", false, false)
        }, { text, from, to ->
            assertEquals(listOf("Thank you.", "en", "th"), listOf(text, from, to))
            Translation("ขอบคุณ", false, false)
        })
        val across = Direction(false, "ja", from = "th")
        assertFalse(across.usesModel)
        val steps = mutableListOf<String>()
        assertEquals("ありがとう", across.translate("ขอบคุณ", { _, _ -> error("No Burmese is involved") }, { _, from, to ->
            steps += "$from-$to"
            Translation(if (to == "en") "Thank you." else "ありがとう", false, false)
        }).text)
        assertEquals(listOf("th-en", "en-ja"), steps)
        val inbound = Direction(true, "th")
        assertNull(inbound.systemVoice)
        assertNull(Direction(true).systemVoice)
        assertEquals("en", Direction(false).systemVoice)
        assertEquals("th", outbound.systemVoice)
        val back = inbound.translate(result.text, { source, my ->
            assertTrue(my)
            assertEquals("Thank you.", source)
            Translation(translated, false, false)
        }, { text, from, to ->
            assertEquals(listOf("ขอบคุณ", "th", "en"), listOf(text, from, to))
            Translation("Thank you.", false, false)
        })
        assertEquals(translated, back.text)
        for (route in listOf(inbound, outbound, Direction(true), Direction(false))) {
            assertEquals(route, Direction.saved(route.savedCode))
        }
        Languages.remember(activity, outbound)
        Languages.remember(activity, Direction(true, "ja"))
        assertEquals(Direction(false), Languages.preferred(activity, note = true))
        Languages.remember(activity, Direction(false, "ja"), note = true)
        assertEquals(Direction(false, "ja"), Languages.preferred(activity, note = true))
        assertEquals(outbound, Languages.preferred(activity))
    }

    @Test fun showEnglishPreservesTheDraftAndPreferredTargetAcrossLateReplies() {
        val japanese = Direction(false, "ja")
        Languages.remember(activity, japanese)
        field.setText(translated)
        field.setSelection(field.length())
        begin()
        translate()
        assertEquals(japanese, routes.single())
        answered.last()(Status.Failure("Japanese unavailable", failedPack = japanese))
        val retry = button("Try again")
        button("Show English").performClick()
        assertEquals(Direction(false), routes.last())
        respond(text = "Thank you.", route = Direction(false))
        retry.performClick()
        answered.first()(Status.Result(Translation("遅い", false, false), japanese))
        assertEquals(2, routes.size)
        assertEquals(japanese, Languages.preferred(activity))
        button("Copy").performClick()
        assertEquals("Thank you.", activity.explicitPaste())
        assertEquals(translated, field.text.toString())
        assertEquals(translated.length, field.selectionStart)
        assertTrue(calls.isEmpty())
        button("Apply changes").performClick()
        assertEquals("Thank you.", field.text.toString())
        assertEquals(VERIFIED, edits.undo())
        assertEquals(translated, field.text.toString())
    }

    @Test fun missingPacksRequireConfirmationAndOfferEnglishOnlyForBurmeseDrafts() {
        val thai = Direction(false, "th")
        Languages.remember(activity, thai)
        field.setText(translated)
        field.setSelection(field.length())
        begin()
        translate()
        answered.last()(Status.Failure("Missing", missing = thai))
        assertTrue(shows(packPrompt(thai)))
        val download = button("Download")
        button("Show English").performClick()
        download.performClick()
        assertEquals(listOf(thai, Direction(false)), routes)
        answered.last()(Status.Failure("Low memory"))
        assertNull(find("Show English"))
        button("Try again").performClick()
        respond(text = "Thanks", route = Direction(false))
        assertEquals(thai, Languages.preferred(activity))
        begin(draft = false)
        activity.copyPrivate("ขอบคุณ")
        button("Paste").performClick()
        translate()
        answered.last()(Status.Failure("Failed", failedPack = Direction(true, "th")))
        assertNull(find("Show English"))
        assertTrue(shows("ขอบคุณ"))
        button("Back to editing").performClick()
        assertTrue(button("Paste").isEnabled)
    }

    @Test fun noteEnglishFallbackIsPreviewOnlyAndPrefersExistingSavedEnglish() {
        Robolectric.buildActivity(Practice::class.java).setup().use { controller ->
            val host = controller.get()
            val japanese = Direction(false, "ja")
            Languages.remember(host, japanese, note = true)
            for (saved in listOf(emptyMap(), mapOf("en" to "Already saved"))) {
                val container = host.column()
                val note = Note(1, 0, translated, null, saved)
                val review = NoteReview(host, note.id, container, Translator { _, _, route, report ->
                    routes += route
                    answered += report
                    TranslationJob()
                }, saved = NoteReview.Draft(note, japanese, null, false, false))
                review.start()
                fun tap(text: String) = container.descendants().filterIsInstance<Button>()
                    .single { it.text == text }.performClick()
                tap("Translate with Google")
                answered.last()(Status.Failure("Missing", missing = japanese))
                val count = routes.size
                tap("Show English")
                if (saved.isEmpty()) {
                    assertEquals(Direction(false), routes.last())
                    answered.last()(Status.Result(Translation("Thank you.", false, false), Direction(false)))
                } else assertEquals(count, routes.size)
                val preview = review.snapshot()!!
                assertEquals(saved["en"] ?: "Thank you.", preview.review?.text)
                assertEquals(saved.isNotEmpty(), preview.saved)
                assertEquals(japanese, Languages.preferred(host, note = true))
                assertEquals(note, preview.note)
                review.stop()
            }
        }
    }

    @Test fun downloadCardSeparatesPauseResumeDiscardAndVerification() {
        val card = ModelCard(activity)
        fun controls(state: ModelStatus): List<String> {
            card.show(state)
            return card.view.descendants().filterIsInstance<Button>().map { it.text.toString() }.toList()
        }
        assertEquals(listOf("Download Model (266 MB)"), controls(ModelStatus()))
        assertEquals(listOf("Pause"), controls(ModelStatus(busy = "Downloading", percent = 40)))
        assertEquals(listOf("Resume Download", "Cancel Download"), controls(ModelStatus(saved = 1024)))
        assertEquals(listOf("Try Again"), controls(ModelStatus(failed = true)))
        assertEquals(listOf("Verify model"), controls(ModelStatus(ready = true)))
    }

    @Test fun voicePhraseUsesExactCursorAndRejectsPrivateFields() {
        field.setSelection(6)
        val at = editor.read(256)!!
        val speech = Transcript.insertion(at, "က", true)
        assertEquals(VERIFIED, edits.apply(at, 0, speech))
        assertEquals("Thank က you.", field.text.toString())
        assertEquals(VERIFIED, edits.undo())
        field.setSelection(7)
        assertEquals(STALE, edits.apply(at, 0, speech))
        editor.restart(false)
        assertEquals(STALE, edits.apply(at, 0, speech))
        assertEquals("Thank you.", field.text.toString())
    }
}
