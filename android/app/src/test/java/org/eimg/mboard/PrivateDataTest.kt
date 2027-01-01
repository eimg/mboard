package org.eimg.mboard

import android.app.AlertDialog
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.widget.EditText
import android.widget.TextView
import org.eimg.mboard.editor.WordStore
import org.eimg.mboard.engine.Shortcut
import org.eimg.mboard.ui.PersonalWords
import org.eimg.mboard.speech.Note
import org.eimg.mboard.speech.Notebook
import org.eimg.mboard.ui.LongNoteReader
import org.eimg.mboard.ui.NoteEdit
import org.eimg.mboard.ui.NoteEditor
import org.eimg.mboard.ui.NotePlayback
import org.eimg.mboard.speech.NoteBlock
import org.eimg.mboard.speech.NoteRecording
import org.eimg.mboard.speech.NoteAudio
import org.eimg.mboard.speech.RecordingRetention
import org.eimg.mboard.speech.ReadingVoice
import org.eimg.mboard.speech.ReadingVoices
import org.eimg.mboard.speech.SavedReading
import org.eimg.mboard.speech.AudioState
import org.eimg.mboard.speech.savedAudio
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.ui.Translate
import org.eimg.mboard.ui.Translator
import org.eimg.mboard.translation.Languages
import org.eimg.mboard.translation.Status
import org.eimg.mboard.translation.Translation
import org.eimg.mboard.translation.TranslationJob
import org.eimg.mboard.ui.Prefs
import org.eimg.mboard.ui.VoiceNotes
import org.eimg.mboard.ui.SPEECH_TAB
import android.content.Intent
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.LooperMode
import org.robolectric.shadows.ShadowAlertDialog
import org.robolectric.shadows.ShadowTextToSpeech
import android.view.View
import android.view.WindowManager
import org.eimg.mboard.ui.SpeechMenuActivity
import org.eimg.mboard.ui.RegionalLanguages
import org.eimg.mboard.ui.SavedAudioActivity
import org.eimg.mboard.ui.SavedText
import org.eimg.mboard.ui.SavedTextActivity
import org.eimg.mboard.ui.Snippet
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@LooperMode(LooperMode.Mode.PAUSED)
class PrivateDataTest {
    private val app by lazy { RuntimeEnvironment.getApplication() }
    @Test fun damagedLanguageChoiceDoesNotBlockTranslationOrChangeTheNoteTarget() {
        Prefs(app).data.edit().putInt("lastTranslationTarget", 1)
            .putString("lastNoteTranslationTarget", "ja").putString("translationPacksRequested", "unknown").apply()
        assertEquals("en", Languages.preferred(app).language)
        assertEquals("ja", Languages.preferred(app, note = true).language)
        assertFalse(Languages.hasManagedPacks(app))
    }

    @Test fun damagedVoiceChoiceDoesNotBlockReaderOrVoiceManagement() {
        Prefs(app).data.edit().putInt(ReadingVoices.KEY, 9).putString("readingVoiceUpgradeNotice", "no").apply()
        val voices = ReadingVoices(app)
        assertNull(voices.selected)
        assertFalse(voices.showUpgradeNotice)
        voices.pinSelection()
        assertNull(voices.selected)
    }

    @Test fun savedTextRecoversInterruptedWriteBeforeAcceptingAnotherEdit() {
        val store = SavedText(app)
        val saved = listOf(Snippet("မင်္ဂလာပါ 👋"))
        assertTrue(store.save(emptyList(), saved))
        val file = app.noBackupFilesDir.resolve("saved-text.json")
        // Older AtomicFile implementations move the last good file aside first.
        assertTrue(file.renameTo(app.noBackupFilesDir.resolve("saved-text.json.bak")))
        assertFalse(store.save(emptyList(), listOf(Snippet("stale"))))
        assertEquals(saved, store.load())
        assertTrue(store.save(saved, emptyList()))
    }

    @Test fun savedTextBoundsDamagedFilesButAcceptsMaximumEscapedLibrary() {
        val store = SavedText(app)
        val items = List(SavedText.LIMIT) { Snippet("a" + "\u0001".repeat(4095), "\u0001".repeat(80)) }
        assertTrue(store.save(emptyList(), items))
        assertTrue(store.load() == items)
        val file = app.noBackupFilesDir.resolve("saved-text.json")
        val damaged = ("[]" + " ".repeat(4 * 1024 * 1024)).toByteArray()
        file.writeBytes(damaged)
        assertNull(store.load())
        assertFalse(store.save(emptyList(), items))
        assertTrue(file.readBytes().contentEquals(damaged))
    }

    @Test fun savedTextCannotOverwriteADamagedFileWithTwoDocuments() {
        val store = SavedText(app)
        val file = app.noBackupFilesDir.resolve("saved-text.json")
        assertTrue(store.save(emptyList(), listOf(Snippet("Do not lose"))))
        val contents = file.readText()
        file.writeText("[]\n" + contents)
        assertNull(store.load())
        assertFalse(store.save(emptyList(), listOf(Snippet("Replacement"))))
        assertEquals("[]\n" + contents, file.readText())
        file.writeText(contents + "\r\n ")
        assertEquals("Do not lose", store.load()?.single()?.text)
    }

    @Test fun savedTextRefusesLossyUnicodeRoundTrips() {
        val store = SavedText(app)
        val saved = listOf(Snippet("keep"))
        assertTrue(store.save(emptyList(), saved))
        assertFalse(store.save(saved, listOf(Snippet("bad\uD800"))))
        assertFalse(store.save(saved, listOf(Snippet("ok", "bad\uDC00"))))
        val file = app.noBackupFilesDir.resolve("saved-text.json")
        val bytes = file.readBytes()
        bytes[bytes.decodeToString().indexOf("keep")] = 0xff.toByte()
        file.writeBytes(bytes)
        assertNull(store.load())
        assertFalse(store.save(emptyList(), saved))
        assertArrayEquals(bytes, file.readBytes())
        file.writeText("""[{"id":"1","text":null,"title":"","pinned":false}]""")
        assertNull(store.load())
    }

    private fun await(description: String, check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(15)
        do {
            shadowOf(Looper.getMainLooper()).idle()
            if (check()) return
            Thread.sleep(10)
        } while (System.nanoTime() < deadline)
        error(description)
    }

    private fun editorDialog() = org.robolectric.shadows.ShadowDialog.getLatestDialog() as androidx.activity.ComponentDialog
    private fun editorRoot() = editorDialog().window!!.decorView
    private fun editorField() = editorRoot().descendants().filterIsInstance<EditText>().single()
    private fun saveEditor() = editorRoot().descendants().filterIsInstance<TextView>().single { it.text == "Save" }.performClick()

    private fun VoiceNotes.withMenu(block: (SpeechMenuActivity) -> Unit) {
        window.decorView.descendants().single { it.contentDescription == "MSpeech options" }.performClick()
        val request = shadowOf(this).nextStartedActivityForResult
        assertEquals(SpeechMenuActivity::class.java.name, request.intent.component?.className)
        Robolectric.buildActivity(SpeechMenuActivity::class.java, request.intent).setup().use { controller ->
            val page = controller.get()
            assertTrue(page.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            block(page)
            if (!page.isFinishing) {
                page.window.decorView.descendants().single { it.contentDescription == "Back" }.performClick()
            }
            assertTrue(page.isFinishing)
            assertTrue(activityResultRegistry.dispatchResult(request.requestCode, shadowOf(page).resultCode, null))
        }
    }

    private fun SpeechMenuActivity.row(caption: String) =
        window.decorView.descendants().filterIsInstance<TextView>().single { it.text.toString() == caption }

    private fun View.openNoteMenu(): View {
        // Compose polls its anchor once per frame while a popup is visible.
        org.robolectric.shadows.ShadowChoreographer.setPaused(true)
        val previous = testWindowViews().toSet()
        descendants().first { it.contentDescription == "Note options" }.performClick()
        repeat(24) { shadowOf(Looper.getMainLooper()).idleFor(16, TimeUnit.MILLISECONDS) }
        val popup = testWindowViews().single { it !in previous }
        assertEquals(WindowManager.LayoutParams.TYPE_APPLICATION_SUB_PANEL,
            (popup.layoutParams as WindowManager.LayoutParams).type)
        assertTrue((popup.layoutParams as WindowManager.LayoutParams).flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
        return popup
    }

    private fun View.chooseMenu(label: String) {
        clickMaterial(label)
        repeat(24) { shadowOf(Looper.getMainLooper()).idleFor(16, TimeUnit.MILLISECONDS) }
        assertFalse(testWindowViews().contains(this))
        org.robolectric.shadows.ShadowChoreographer.setPaused(false)
    }

    private fun VoiceNotes.startNote(): (VoiceUpdate) -> Unit {
        shadowOf(app).grantPermissions(android.Manifest.permission.RECORD_AUDIO)
        lateinit var send: (VoiceUpdate) -> Unit
        createRecording = { _, update ->
            send = update
            object : Recording {
                override fun start() = update(VoiceUpdate.Meter(1, 50))
                override fun stop() = update(VoiceUpdate.Reading)
                override fun cancel() = Unit
            }
        }
        window.decorView.descendants().single { it.contentDescription == "Record Burmese" }.performClick()
        return send
    }

    @Test fun homeCardsOpenTheirManagementScreens() {
        Robolectric.buildActivity(Practice::class.java).setup().use { controller ->
            val activity = controller.get()
            val rows = activity.window.decorView.descendants().filterIsInstance<TextView>()
            for ((label, target) in listOf(
                SavedAudioActivity.TITLE to SavedAudioActivity::class.java,
                "သိမ်းထားသောစာများ" to SavedTextActivity::class.java,
                RegionalLanguages.TITLE to RegionalLanguages::class.java
            )) {
                rows.single { it.text.toString() == label }.performClick()
                assertEquals(target.name, shadowOf(activity).nextStartedActivity.component?.className)
            }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun savedAudioPausingAnotherWindowCannotLeaveDeletedReadingsOrPendingPlaybackOnScreen() {
        grantLocalReceiverPermission()
        stageVoice(app, ReadingVoice.SHOON)
        val library = app.savedAudio
        library.busy(this, true) // Hold synthesis until the waiting Play action is interrupted.
        val first = SavedReading("Read later", ReadingVoice.SHOON, 1f)
        first.save(app)
        fun screen() = Robolectric.buildActivity(SavedAudioActivity::class.java).setup()
        try {
            screen().use { old ->
                screen().use { current ->
                    val root = current.get().window.decorView
                    fun control(name: String) = root.descendants().singleOrNull { it.contentDescription == name }
                    await("No saved reading") { control("Play saved audio") != null }
                    assertEquals(AudioState.WAITING, library.items.single().state)
                    checkNotNull(control("Play saved audio")).performClick()
                    assertNotNull(control("Cancel request"))
                    old.pause()
                    library.busy(current, true)
                    val wasCancelled = control("Cancel request") == null
                    assertNotNull(control("Play saved audio"))
                    library.busy(current, false)
                    library.delete(library.items)
                    await("Reading still in the library") { library.items.isEmpty() }
                    assertFalse(first.metadata(app).exists())
                    assertNull(control("Reading options"))
                    assertTrue(wasCancelled)

                    old.resume()
                    var saved = false
                    library.save(SavedReading("New reading", ReadingVoice.SHOON, 1f)) { saved = it }
                    await("New reading was not saved") { saved }
                    assertNotNull(control("Reading options"))
                    assertTrue(old.get().window.decorView.descendants().any { it.contentDescription == "Reading options" })
                }
            }
        } finally { library.busy(this, false) }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun savedAudioDateMatchingTheWholeFirstPageCanBeCleared() {
        grantLocalReceiverPermission()
        val zone = java.time.ZoneId.systemDefault()
        val latest = java.time.LocalDate.of(2026, 12, 12)
        repeat(36) { index ->
            val date = latest.minusDays((index - 29L).coerceAtLeast(0))
            SavedReading("Reading $index", ReadingVoice.SHOON, 1f,
                created = date.atStartOfDay(zone).toInstant().toEpochMilli()).save(app)
        }
        Robolectric.buildActivity(SavedAudioActivity::class.java).setup().use {
            val root = it.get().window.decorView
            fun action(text: String) = root.descendants().filterIsInstance<TextView>()
                .singleOrNull { view -> view.text.toString() == text }
            await("First page") { action("Older readings") != null }
            root.descendants().single { view -> view.contentDescription == "Choose date" }.performClick()
            await("Calendar") {
                shadowOf(Looper.getMainLooper()).idleFor(16, TimeUnit.MILLISECONDS)
                testWindowViews().any { view -> view !== root }
            }
            testWindowViews().single { view -> view !== root }.clickMaterial("12")
            await("Date filter") { action("Show all") != null }
            assertNull(action("Older readings"))
            action("Show all")!!.performClick()
            action("Older readings")!!.performClick()
            assertNotNull(action("Newer readings"))
            assertEquals(6, root.descendants().count { view -> view.contentDescription == "Reading options" })
        }
    }

    @Test fun savedAudioOpensFromMSpeechAndPreservesTheReaderDraft() {
        val target = org.eimg.mboard.ui.SavedAudioActivity::class.java.name
        val intent = Intent(app, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { controller ->
            val activity = controller.get()
            val root = activity.window.decorView
            fun open() = activity.withMenu { menu ->
                menu.row("Saved Audio").performClick()
                assertEquals(target, shadowOf(menu).nextStartedActivity.component?.className)
            }
            open()
            root.descendants().single { it.contentDescription == "အသံထွက်ဖတ်ရန်" && it.isShown }.performClick()
            val draft = root.descendants().filterIsInstance<EditText>().single()
            draft.setText("မင်္ဂလာပါ။")
            open()
            assertEquals("မင်္ဂလာပါ။", draft.text.toString())
        }
    }

    @Test fun textReaderStaysPrivateAcrossModesAndRotationAndRejectsOversizedPaste() {
        val intent = Intent(app, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        val clipboard = app.getSystemService(android.content.ClipboardManager::class.java)
        fun clip(value: String) = clipboard.setPrimaryClip(android.content.ClipData.newPlainText("test", value))
        clip("မင်္ဂလာပါ။ Hello.")
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { controller ->
            fun views() = controller.get().window.decorView.descendants()
            fun tap(name: String) = views().single {
                it.isShown && it.contentDescription != "Read text aloud" &&
                    ((it as? TextView)?.text?.toString() == name || it.contentDescription == name)
            }.performClick()
            fun field() = views().filterIsInstance<EditText>().single()
            tap("အသံထွက်ဖတ်ရန်")
            assertTrue(field().text.isEmpty())
            assertFalse(field().isSaveEnabled)
            assertFalse(views().any { it.isShown && it.contentDescription == "Record Burmese" })
            tap("Paste")
            assertEquals("မင်္ဂလာပါ။ Hello.", field().text.toString())
            clip("a".repeat(10001))
            tap("Paste")
            assertEquals("မင်္ဂလာပါ။ Hello.", field().text.toString())
            field().setSelection(field().length())
            clip("a".repeat(10000))
            field().onTextContextMenuItem(android.R.id.paste)
            assertEquals("မင်္ဂလာပါ။ Hello.", field().text.toString())
            field().selectAll()
            field().onTextContextMenuItem(android.R.id.pasteAsPlainText)
            assertEquals(10000, field().length())
            field().selectAll()
            clip("မင်္ဂလာပါ။ Hello.")
            field().onTextContextMenuItem(android.R.id.paste)
            tap("Clear")
            assertTrue(field().text.isEmpty())
            tap("Undo")
            tap("Back")
            assertTrue(views().none { it is EditText })
            tap("အသံထွက်ဖတ်ရန်")
            assertEquals("မင်္ဂလာပါ။ Hello.", field().text.toString())
            controller.recreate()
            assertEquals("မင်္ဂလာပါ။ Hello.", field().text.toString())
            field().setText("a".repeat(10001))
            // Setup is available even when the draft cannot be read yet.
            views().single { it.contentDescription == "Choose a voice" }.performClick()
            assertEquals("org.eimg.mboard.ui.ReadingVoicesActivity",
                shadowOf(controller.get()).nextStartedActivity.component?.className)
            assertEquals(10001, field().length())
            views().single { it.contentDescription == "Voice, Choose voice" }.performClick()
            val picker = ShadowAlertDialog.getLatestAlertDialog()
            assertEquals("Automatic", picker.listView.adapter.getItem(0))
            assertFalse((0 until picker.listView.adapter.count).any { picker.listView.adapter.getItem(it) == "Htet Myat" })
            picker.getButton(AlertDialog.BUTTON_NEUTRAL).performClick()
            shadowOf(Looper.getMainLooper()).idle()
            assertEquals("org.eimg.mboard.ui.ReadingVoicesActivity",
                shadowOf(controller.get()).nextStartedActivity.component?.className)
            stageVoice(app, ReadingVoice.HTET_MYAT)
            shadowOf(Looper.getMainLooper()).idle()
            assertFalse(views().single { it.contentDescription == "Read text aloud" }.isEnabled)
            assertEquals(10001, field().length())
            field().setText("Hello")
            assertTrue(views().single { it.contentDescription == "Read text aloud" }.isEnabled)
            Notebook(app).use { assertTrue(it.list().isEmpty()) }
        }
    }

    @Test fun speechTabShowsDraftAndOnlySavesEachFinalResultOnce() {
        val intent = Intent(app, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { controller ->
            val root = controller.get().window.decorView
            val send = controller.get().startNote()
            val menu = root.descendants().single { it.contentDescription == "MSpeech options" }
            assertFalse(menu.isEnabled)
            send(VoiceUpdate.Draft("မင်္ဂလာ"))
            assertTrue(root.descendants().filterIsInstance<TextView>().any { it.text == "မင်္ဂလာ" })
            Notebook(app).use { assertTrue(it.list().isEmpty()) }
            send(VoiceUpdate.Reading)
            send(VoiceUpdate.Result("မင်္ဂလာပါ"))
            send(VoiceUpdate.Result("duplicate"))
            await("Saved automatically") { root.descendants().any { it.contentDescription == "Note options" } }
            assertTrue(root.descendants().none { it is EditText })
            assertTrue(menu.isEnabled)
            val second = controller.get().startNote()
            root.descendants().single { it.contentDescription == "Stop" }.performClick()
            second(VoiceUpdate.Result("က"))
            await("Second note") { root.descendants().count { it.contentDescription == "Note options" } == 2 }
            val third = controller.get().startNote()
            controller.pause()
            third(VoiceUpdate.Result("late"))
            controller.resume()
            Notebook(app).use { assertEquals(listOf("က", "မင်္ဂလာပါ"), it.list().map { note -> note.body }) }
            assertFalse(Prefs(app).data.contains("voice"))
        }
    }

    @Test fun automaticTextRetryDisclosesLostRecording() {
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use { controller ->
            val root = controller.get().window.decorView
            val send = controller.get().startNote()
            send(VoiceUpdate.Reading)
            // No more microphone access is needed to retry the completed text.
            shadowOf(app).denyPermissions(android.Manifest.permission.RECORD_AUDIO)
            send(VoiceUpdate.Result("Recovered text", audioFailed = true))
            await("Recording warning") {
                root.descendants().filterIsInstance<TextView>().any { it.text == "Text saved. Couldn’t save the recording." }
            }
            Notebook(app).use { db ->
                val note = db.list().single()
                assertEquals("Recovered text", note.body)
                assertNull(note.audio)
            }
        }
    }

    @Test fun failedAutomaticSaveSurvivesRotationAndRetriesWithoutDuplicating() {
        Notebook(app).use {
            it.writableDatabase.execSQL("CREATE TRIGGER blocked BEFORE INSERT ON notes BEGIN SELECT RAISE(ABORT, 'busy'); END")
        }
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use { controller ->
            val send = controller.get().startNote()
            val release = java.util.concurrent.CountDownLatch(1)
            Notebook.run(app, { release.await(15, TimeUnit.SECONDS) }) {}
            try {
                send(VoiceUpdate.Result("မင်္ဂလာပါ"))
                controller.recreate()
            } finally { release.countDown() }
            val root = controller.get().window.decorView
            await("Retry note") { org.robolectric.shadows.ShadowDialog.getLatestDialog() is androidx.activity.ComponentDialog }
            assertEquals("မင်္ဂလာပါ", editorField().text.toString())
            Notebook(app).use { it.writableDatabase.execSQL("DROP TRIGGER blocked") }
            saveEditor()
            await("Saved on retry") { root.descendants().any { it.contentDescription == "Note options" } }
            Notebook(app).use { assertEquals("မင်္ဂလာပါ", it.list().single().body) }
        }
    }

    private fun withRecording(test: (NoteRecording, Intent) -> Unit) {
        val session = NoteRecording(app, continuous = true)
        session.start() // The shadow service does not open a microphone.
        try {
            test(session, Intent().putExtra(SPEECH_TAB, true))
        } finally {
            if (NoteRecording.current === session) session.serviceFailed()
            NoteRecording.takeResult()
        }
    }

    @Test fun olderWindowStoppingCannotDisconnectTheResumedRecorder() = withRecording { session, intent ->
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { first ->
            val initial = checkNotNull(session.observer)
            first.pause()
            Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { next ->
                val transferred = checkNotNull(session.observer)
                assertNotSame(initial, transferred)
                first.stop()
                assertSame(transferred, session.observer)
                session.serviceFailed()
                assertNull(NoteRecording.current)
                assertNull(NoteRecording.takeResult())
                val root = next.get().window.decorView
                assertTrue(root.descendants().filterIsInstance<TextView>().any {
                    it.text == "Could not start background recording."
                })
            }
        }
    }

    @Test fun pausedWindowReattachesWhenTheNewerRecordingWindowCloses() = withRecording { session, intent ->
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { first ->
            first.pause()
            Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use {
                assertNotNull(session.observer)
            }
            assertNull(session.observer)
            first.resume()
            assertNotNull(session.observer)
            session.serviceFailed()
            assertNull(NoteRecording.takeResult())
        }
    }

    @Test fun pausedWindowReturnsToIdleIfAnotherWindowFinishedTheRecording() = withRecording { session, intent ->
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { first ->
            first.pause()
            Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { session.serviceFailed() }
            first.resume()
            val root = first.get().window.decorView
            assertTrue(root.descendants().any { it.contentDescription == "Record Burmese" })
        }
    }

    @Test fun oversizedRecordingOffersLosslessPrivateCopiesWithoutDeletingTheQueue() {
        val body = "က".repeat(119999) + "က္က" + "👋".repeat(60000) + " အဆုံး"
        val block = NoteBlock(byteArrayOf(1, 2, 3, 4), 12, false, 1, 0)
        Notebook(app).use { db ->
            for (text in listOf(body.substring(0, 100000), body.substring(100000))) {
                db.decodeBlock(db.enqueue(block, 1000L, true)) { text }
            }
            // Replaying completed blocks cannot make the recording shorter.
            repeat(2) { assertTrue(runCatching { db.commitRecording() }.isFailure) }
            assertEquals(2, db.pendingBlocks().size)
        }
        val clipboard = app.getSystemService(android.content.ClipboardManager::class.java)
        clipboard.setPrimaryClip(android.content.ClipData.newPlainText("test", "Untouched"))
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use { controller ->
            await("Recovery choices") { ShadowAlertDialog.getLatestAlertDialog()?.isShowing == true }
            val action = ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE)
            assertEquals("Copy parts…", action.text)
            action.performClick()
            await("Transcript parts") { ShadowAlertDialog.getLatestAlertDialog()?.listView != null }
            val chooser = ShadowAlertDialog.getLatestAlertDialog()
            val list = chooser.listView
            assertTrue(list.count >= 2)
            assertEquals("Untouched", clipboard.primaryClip!!.getItemAt(0).text)
            val text = StringBuilder()
            repeat(list.count) { index ->
                assertTrue(list.performItemClick(null, index, index.toLong()))
                val clip = clipboard.primaryClip!!
                assertTrue(clip.description.extras!!.getBoolean("android.content.extra.IS_SENSITIVE"))
                val part = clip.getItemAt(0).text.toString()
                assertTrue(part.length in 1..Notebook.LIMIT)
                assertFalse(part.endsWith("္"))
                assertFalse(part.last().isHighSurrogate())
                text.append(part)
                if (index == 0) {
                    // Paste elsewhere and return for the next part.
                    controller.pause().resume()
                    var drained = false
                    Notebook.run(app, {}) { drained = true }
                    await("Resumed") { drained }
                    assertNull(NoteRecording.current)
                    assertSame(chooser, ShadowAlertDialog.getLatestAlertDialog())
                    assertTrue(chooser.isShowing)
                }
            }
            assertEquals(body, text.toString())
            Notebook(app).use { db ->
                assertEquals(2, db.pendingBlocks().size)
                assertTrue(db.list().isEmpty())
            }
        }
    }

    @Test fun confirmedDiscardRemovesOnlyTheUnfinishedRecordingThatWasOffered() = discardRecording(false)

    @Test fun oldDiscardDialogCannotDeleteANewerRecordingWithTheSameRowId() = discardRecording(true)

    private fun discardRecording(replaced: Boolean) {
        val block = NoteBlock(byteArrayOf(0, 1), 12, false, 0, 0)
        val first = Notebook(app).use { db ->
            val seq = db.enqueue(block, 1000L, true)
            db.decodeBlock(seq) { "Original" }
            db.writableDatabase.execSQL("CREATE TRIGGER blocked BEFORE INSERT ON notes BEGIN SELECT RAISE(ABORT, 'busy'); END")
            seq
        }
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use {
            await("Recovery dialog") {
                ShadowAlertDialog.getLatestAlertDialog()?.getButton(AlertDialog.BUTTON_NEUTRAL)?.text == "Discard…"
            }
            ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_NEUTRAL).performClick()
            shadowOf(Looper.getMainLooper()).idle()
            val confirm = ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE)
            assertEquals("Discard", confirm.text)
            if (replaced) Notebook(app).use { db ->
                db.writableDatabase.execSQL("DROP TRIGGER blocked")
                assertEquals("Original", db.commitRecording()!!.body)
                assertEquals(first, db.enqueue(block, 2000L, true))
            }
            confirm.performClick()
            shadowOf(Looper.getMainLooper()).idle()
            var drained = false
            Notebook.run(app, {}) { drained = true }
            await("Discard completed") { drained }
            Notebook(app).use { db ->
                if (replaced) {
                    assertEquals(listOf(first), db.pendingBlocks())
                    db.decodeBlock(first) { "Newer" }
                    assertEquals("Newer", db.commitRecording()!!.body)
                } else assertTrue(db.pendingBlocks().isEmpty())
            }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun speechTabRemembersSelectionAndGuardsAnEditedNote() {
        val launcher = Intent(app, Practice::class.java).setAction(Intent.ACTION_MAIN)
        val intent = Robolectric.buildActivity(Practice::class.java, launcher).setup().use {
            val first = it.get()
            assertNull(shadowOf(first).nextStartedActivity)
            first.window.decorView.clickMaterial("MSpeech")
            shadowOf(first).nextStartedActivity
        }
        assertTrue(intent.getBooleanExtra(SPEECH_TAB, false))
        Notebook(app).use { it.save(null, "Original") }
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use {
            val screen = it.get()
            val root = screen.window.decorView
            assertTrue(Prefs(app).flag(SPEECH_TAB))
            assertTrue(Prefs(app).keyboardDictation)
            assertTrue(root.descendants().any { v -> v.contentDescription == "Record Burmese" })
            await("History") { root.descendants().any { v -> v.contentDescription == "Note options" } }
            assertFalse(root.descendants().any { v -> v.contentDescription == "Choose date" && v.isShown })
            root.openNoteMenu().chooseMenu("Edit")
            assertFalse(root.descendants().any { v -> v.contentDescription == "အသံထွက်ဖတ်ရန်" && v.isShown })
            val modal = editorDialog()
            val draft = editorField()
            draft.setText("Keep this")
            modal.onBackPressedDispatcher.onBackPressed()
            ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_NEGATIVE).performClick()
            shadowOf(Looper.getMainLooper()).idle()
            assertFalse(screen.isFinishing)
            assertEquals("Keep this", draft.text.toString())
            assertTrue(modal.isShowing)
            modal.onBackPressedDispatcher.onBackPressed()
            ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            shadowOf(Looper.getMainLooper()).idle()
            assertFalse(modal.isShowing)
            root.clickMaterial("MBoard")
            assertTrue(screen.isFinishing)
            assertFalse(Prefs(app).flag(SPEECH_TAB))
        }
        Prefs(app).set(SPEECH_TAB, true)
        Robolectric.buildActivity(Practice::class.java, launcher).setup().use {
            assertTrue(shadowOf(it.get()).nextStartedActivity.getBooleanExtra(SPEECH_TAB, false))
        }
    }

    @Test fun menuFilterReturnsToHistoryAndRestoresAllNotes() {
        val original = " \n".repeat(610) + "First  line\n \t\nSecond"
        Notebook(app).use {
            it.save(null, "Quick")
            it.save(null, original, continuous = true, seconds = 70)
        }
        val intent = Intent(app, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { controller ->
            val notes = controller.get()
            fun count() = notes.window.decorView.descendants().count { it.contentDescription == "Note options" }
            await("Both notes") { count() == 2 }
            notes.withMenu {
                val filter = it.row("Continuous Notes Only")
                assertFalse(filter.isSelected)
                assertNull(filter.compoundDrawablesRelative[2])
                filter.performClick()
            }
            await("Just continuous") { count() == 1 }
            assertTrue(notes.window.decorView.descendants().filterIsInstance<TextView>()
                .any { it.text.toString() == "First  line\nSecond" })
            Notebook(app).use { assertEquals(original, it.list().single { note -> note.continuous }.body) }
            notes.withMenu {
                val filter = it.row("Continuous Notes Only")
                assertTrue(filter.isSelected)
                assertNotNull(filter.compoundDrawablesRelative[2])
                filter.performClick()
            }
            await("All notes again") { count() == 2 }
        }
    }

    @Test fun clearHistoryIsAlwaysListedAndRequiresConfirmation() {
        Notebook(app).use { it.save(null, "Original") }
        val intent = Intent(app, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { controller ->
            val notes = controller.get()
            val root = notes.window.decorView
            await("History") { root.descendants().any { it.contentDescription == "Note options" } }
            notes.withMenu { menu ->
                val clear = menu.row("Clear History…")
                assertTrue(clear.isEnabled)
                clear.performClick()
                ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_NEGATIVE).performClick()
                shadowOf(Looper.getMainLooper()).idle()
                assertFalse(menu.isFinishing)
                Notebook(app).use { assertEquals("Original", it.list().single().body) }
                clear.performClick()
                ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
                shadowOf(Looper.getMainLooper()).idle()
                assertTrue(menu.isFinishing)
            }
            await("Empty recorder") { root.descendants().none { it.contentDescription == "Note options" } }
            notes.withMenu { assertFalse(it.row("Clear History…").isEnabled) }
            assertTrue(root.descendants().any { it.contentDescription == "Record Burmese" && it.isShown })
            Notebook(app).use { assertTrue(it.list().isEmpty()) }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun calendarSelectsOnlySavedDaysAndRestoresFloatingMic() {
        val zone = java.time.ZoneId.systemDefault()
        val first = java.time.LocalDate.of(2026, 12, 3)
        val second = first.plusDays(9)
        Notebook(app).use { notes ->
            for (offset in 1L..5L) {
                notes.save(null, "Earlier", first.plusDays(offset).atStartOfDay(zone).toInstant().toEpochMilli())
            }
            notes.save(null, "Older day", first.atStartOfDay(zone).toInstant().toEpochMilli())
            repeat(31) { notes.save(null, "Latest day", second.atStartOfDay(zone).toInstant().toEpochMilli()) }
            assertEquals(7, notes.savedDays(zone).size)
        }
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use {
            val root = it.get().window.decorView
            fun micVisible() = root.descendants().any { v -> v.contentDescription == "Record Burmese" && v.isShown }
            await("Notes loaded") { root.descendants().any { v -> v.contentDescription == "Note options" } }
            val search = root.descendants().single { v -> v.contentDescription == "Search saved notes" }
            search.performClick()
            val input = root.descendants().filterIsInstance<EditText>().single { v -> v.contentDescription == "Search notes" }
            assertTrue(input.imeOptions and android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING != 0)
            input.setText("latest")
            input.setText("OLDER")
            shadowOf(Looper.getMainLooper()).idleFor(250, TimeUnit.MILLISECONDS)
            await("Match beyond first page") { root.descendants().filterIsInstance<TextView>().any { v -> v.text == "Older day" } }
            assertEquals(1, root.descendants().count { v -> v.contentDescription == "Note options" })
            val audio = root.descendants().filterIsInstance<android.widget.CheckBox>().single { v -> v.text == "With recording" }
            audio.performClick()
            await("No recorded matches") { root.descendants().none { v -> v.contentDescription == "Note options" } }
            assertEquals("OLDER", input.text.toString())
            root.descendants().single { v -> v.contentDescription == "Close search" }.performClick()
            await("History after search") { root.descendants().count { v -> v.contentDescription == "Note options" } == 30 }
            val calendar = root.descendants().single { v -> v.contentDescription == "Choose date" }
            assertTrue(calendar.isShown)
            val speaker = root.descendants().single { v -> v.contentDescription == "အသံထွက်ဖတ်ရန်" }
            assertTrue(speaker.isShown)
            speaker.performClick()
            assertFalse(calendar.isShown)
            assertFalse(speaker.isShown)
            it.get().onBackPressedDispatcher.onBackPressed()
            assertTrue(calendar.isShown)
            calendar.performClick()
            await("Calendar window") {
                shadowOf(Looper.getMainLooper()).idleFor(16, TimeUnit.MILLISECONDS)
                !micVisible() && testWindowViews().any { v -> v !== root }
            }
            val picker = testWindowViews().single { v -> v !== root }
            assertTrue((picker.layoutParams as WindowManager.LayoutParams).flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            picker.clickMaterial("3")
            await("Date filtered") { micVisible() && root.descendants().filterIsInstance<TextView>().any { v -> v.text == "Older day" } }
            assertEquals(1, root.descendants().count { v -> v.contentDescription == "Note options" })
            root.descendants().filterIsInstance<TextView>().single { v -> v.text == "Show all" }.performClick()
            await("All notes") { root.descendants().count { v -> v.contentDescription == "Note options" } == 30 }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun paragraphEditorRejectsOverLimitImeReplacementAsAWhole() {
        val rest = "\n\n" + "x".repeat(Notebook.LIMIT - 6)
        val note = Note(1, 0, "keep" + rest, null, continuous = true)
        val edit = NoteEdit(note, 0..3)
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use { screen ->
            val host = screen.get()
            var saved: String? = null
            val editor = NoteEditor(host, edit, NotePlayback(host), edit.original, {}) { saved = it }
            editor.show()
            try {
                val field = editor.field
                val input = field.onCreateInputConnection(android.view.inputmethod.EditorInfo())!!
                field.selectAll()
                input.commitText("longer", 1)
                assertEquals("keep", field.text.toString())
                field.setSelection(1, 3)
                input.commitText("👋က", 1)
                assertEquals("keep", field.text.toString())
                field.setSelection(1, 3)
                input.commitText("👋", 1)
                assertEquals("k👋p", field.text.toString())
                saveEditor()
                assertTrue(saved == "k👋p" + rest)
            } finally {
                editor.dismiss()
            }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun longReaderLimitsAttachedRowsAndKeepsFilteredParagraphOffsets() {
        val lines = List(512) { "Line $it မင်္ဂလာပါ 👋🏽" }
        val body = lines.joinToString("\r\n  \n")
        val times = lines.indices.map { it * 3000 }
        val recording = NoteAudio(app.cacheDir.resolve("example.m4a"), 0, times)
        val note = Note(1, 0, body, null, continuous = true, audio = recording)
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use { screen ->
            val host = screen.get()
            var edit: NoteEdit? = null
            val reader = LongNoteReader(host, note, NotePlayback(host), host.createTranslator(), { edit = it }, {})
            reader.show()
            try {
                val content = org.robolectric.shadows.ShadowDialog.getLatestDialog().window!!.decorView
                fun paragraphs(): List<TextView> {
                    shadowOf(Looper.getMainLooper()).idle()
                    return content.descendants().filterIsInstance<TextView>().filter { it.text.startsWith("Line ") }.toList()
                }
                val visible = paragraphs()
                assertEquals(lines.first(), visible.first().text.toString())
                assertTrue("Offscreen paragraphs should not all have views", visible.size < lines.size)
                content.descendants().single { it.contentDescription == "Search" }.performClick()
                val search = content.descendants().filterIsInstance<EditText>().single()
                assertTrue(search.imeOptions and android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING != 0)
                search.setText("missing")
                assertTrue(paragraphs().isEmpty())
                assertTrue(content.descendants().any { it is TextView && it.text == "No matches" && it.isShown })
                search.setText("line")
                assertTrue(paragraphs().size in 1 until lines.size)
                search.setText("line ၅႑၁")
                val match = paragraphs().single()
                assertEquals(lines.last(), match.text.toString())
                val marked = match.text as android.text.Spanned
                val span = marked.getSpans(0, marked.length, android.text.style.BackgroundColorSpan::class.java).single()
                assertEquals(0, marked.getSpanStart(span))
                assertEquals(search.length(), marked.getSpanEnd(span))
                match.performLongClick()
                shadowOf(ShadowAlertDialog.getLatestAlertDialog()).clickOnItem(1)
                val selected = requireNotNull(edit)
                assertEquals(lines.last(), selected.original)
                assertEquals(times.last(), selected.startMs)
                assertEquals(body.removeSuffix(lines.last()) + "Edited", selected.body("Edited"))

                // Keep the same filter across Save, including original breaks around the edited paragraph.
                val prefix = "\r\n\t \r" + lines.dropLast(1).joinToString("\r") + "\n \t\n"
                val updated = lines.last() + " မြန်မာ  "
                val suffix = "\r\n  \n\t\r"
                reader.saved(prefix + updated + suffix)
                edit = null
                val refreshed = paragraphs().single()
                assertEquals(updated, refreshed.text.toString())
                refreshed.performLongClick()
                shadowOf(ShadowAlertDialog.getLatestAlertDialog()).clickOnItem(1)
                val reopened = requireNotNull(edit)
                assertEquals(updated, reopened.original)
                assertEquals(times.last(), reopened.startMs)
                assertEquals(prefix + "Edited" + suffix, reopened.body("Edited"))
            } finally {
                reader.dismiss()
            }
        }
    }

    @Test fun oneLongParagraphKeepsAllSearchMatchesAndOneEditRange() {
        val word = "က္က👋🏽"
        val body = word.repeat(512)
        val note = Note(1, 0, body, null, continuous = true)
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use { screen ->
            val host = screen.get()
            var edit: NoteEdit? = null
            val reader = LongNoteReader(host, note, NotePlayback(host), host.createTranslator(), { edit = it }, {})
            reader.show()
            try {
                val content = org.robolectric.shadows.ShadowDialog.getLatestDialog().window!!.decorView
                val list = content.descendants().filterIsInstance<android.widget.ListView>().single()
                assertTrue("Avoid shaping a whole recording in one row", list.count > 1)
                content.descendants().single { it.contentDescription == "Search" }.performClick()
                content.descendants().filterIsInstance<EditText>().single().setText(word)
                shadowOf(Looper.getMainLooper()).idle()
                val boundaries = org.eimg.mboard.translation.Passage.boundaries(body, body.length)
                val restored = StringBuilder()
                for (index in 0 until list.count) {
                    val row = list.adapter.getView(index, null, list) as TextView
                    val text = row.text as android.text.Spanned
                    val spans = text.getSpans(0, text.length, android.text.style.BackgroundColorSpan::class.java)
                    assertEquals(text.length, spans.sumOf { text.getSpanEnd(it) - text.getSpanStart(it) })
                    restored.append(text)
                    assertTrue(restored.length in boundaries)
                }
                assertEquals(body, restored.toString())
                list.setSelection(list.count - 1)
                shadowOf(Looper.getMainLooper()).idle()
                assertEquals(list.count - 1, list.lastVisiblePosition)
                list.getChildAt(list.childCount - 1).performLongClick()
                shadowOf(ShadowAlertDialog.getLatestAlertDialog()).clickOnItem(1)
                assertEquals(body, requireNotNull(edit).original)
            } finally {
                reader.dismiss()
            }
        }
    }

    @Test fun continuousReaderSearchesDisplayedTextAndEditsOnlyOneParagraph() {
        val original = "အပိုင်းတစ်\n\nအပိုင်းနှစ်"
        val id = Notebook(app).use { db ->
            db.save(null, original, continuous = true, seconds = 92).also {
                assertTrue(db.attach(db.find(it)!!, "en", "First\n\nSecond"))
            }
        }
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use { screen ->
            val root = screen.get().window.decorView
            await("Details") { root.descendants().any { it is TextView && it.text == "Details" } }
            root.descendants().filterIsInstance<TextView>().single { it.text == "Details" }.performClick()
            val dialog = org.robolectric.shadows.ShadowDialog.getLatestDialog()
            val content = dialog.window!!.decorView
            fun text(label: String) = content.descendants().filterIsInstance<TextView>()
                .firstOrNull { it.text.toString() == label }
            fun tap(label: String) = content.descendants().single { it.contentDescription == label }.performClick()
            assertNotNull(text("01:32"))
            tap("Translate")
            await("Translation") { text("Second") != null }
            assertNull(text("အပိုင်းနှစ်"))
            tap("Search")
            val search = content.descendants().filterIsInstance<EditText>().single()
            search.setText("second")
            shadowOf(Looper.getMainLooper()).idle() // Bind the visible search results.
            assertNull(text("First"))
            assertNotNull(text("Second"))
            search.setText("")
            tap("Return to original transcript")
            shadowOf(Looper.getMainLooper()).idle()
            text("အပိုင်းနှစ်")!!.performLongClick()
            val options = ShadowAlertDialog.getLatestAlertDialog()
            shadowOf(options).clickOnItem(1)
            assertEquals("အပိုင်းနှစ်", editorField().text.toString())
            editorField().setText("Edited")
            saveEditor()
            await("Edited paragraph") { text("Edited") != null }
            val saved = Notebook(app).use { it.find(id)!! }
            assertEquals("အပိုင်းတစ်\n\nEdited", saved.body)
            assertTrue(saved.continuous && saved.seconds == 92 && saved.translations.isEmpty())
            tap("Edit note")
            assertTrue(dialog.isShowing)
            assertEquals(saved.body, editorField().text.toString())
            editorRoot().descendants().single { it.contentDescription == "Back" }.performClick()
            assertTrue(dialog.isShowing)
            tap("Edit note")
            editorField().setText("All updated")
            saveEditor()
            await("Back to details") { dialog.isShowing && text("All updated") != null }
            dialog.dismiss()
        }
    }

    @Test fun stopReturnsToHistoryAndRetentionChangesLeaveSavedNotesIntact() {
        val intent = Intent(app, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { controller ->
            val root = controller.get().window.decorView
            val send = controller.get().startNote()
            send(VoiceUpdate.Reading)
            val audio = NoteAudio(NoteAudio.directory(app).apply { mkdirs() }
                .resolve(java.util.UUID.randomUUID().toString() + ".m4a").apply { writeBytes(byteArrayOf(1)) },
                0, listOf(0))
            val saved = Notebook(app).use { db ->
                db.find(db.save(null, "Continuous", continuous = true, seconds = 70, audio = audio))!!
            }
            send(VoiceUpdate.Result(saved.body, saved))
            await("Saved note") { root.descendants().any { it.contentDescription == "Play original recording" } }
            assertTrue(root.descendants().filterIsInstance<TextView>().any { it.text == "Note saved" })
            assertTrue(root.descendants().none { it is EditText || it.contentDescription == "Read note aloud" })
            assertTrue(root.descendants().filterIsInstance<TextView>().any { it.text == "Details" })
            controller.get().withMenu { menu ->
                menu.row("Original Recordings").performClick()
                val choices = ShadowAlertDialog.getLatestAlertDialog()
                assertEquals(4, choices.listView.adapter.count)
                assertEquals("Until I delete them", choices.listView.adapter.getItem(3))
                shadowOf(choices).clickOnItem(0)
                assertEquals(RecordingRetention.OFF, RecordingRetention.selected(app))
                assertTrue(audio.file.exists())
                choices.getButton(AlertDialog.BUTTON_NEUTRAL).performClick()
                shadowOf(Looper.getMainLooper()).idle()
                val confirm = ShadowAlertDialog.getLatestAlertDialog()
                assertTrue(audio.file.exists())
                confirm.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
                shadowOf(Looper.getMainLooper()).idle()
                assertTrue(menu.isFinishing)
            }
            await("Deleted recording") { root.descendants().none { it.contentDescription == "Play original recording" } }
            assertFalse(audio.file.exists())
            Notebook(app).use { assertEquals("Continuous", it.find(saved.id)!!.body) }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun noteMenuConfirmsDeletionOfOnlyTheChosenNote() {
        Notebook(app).use { notes ->
            notes.save(null, "Keep")
            notes.save(null, "Remove")
        }
        Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use {
            val root = it.get().window.decorView
            await("Notes") { root.descendants().count { v -> v.contentDescription == "Note options" } == 2 }
            val menu = root.openNoteMenu()
            menu.materialAction("Share Text")
            menu.chooseMenu("Delete Note…")
            Notebook(app).use { notes -> assertEquals(2, notes.list().size) }
            ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            await("Note removed") { root.descendants().count { v -> v.contentDescription == "Note options" } == 1 }
            Notebook(app).use { notes -> assertEquals("Keep", notes.list().single().body) }
        }
    }

    @Test fun missingModelOffersDownloadDirectlyOnNoteWithoutOpeningFiles() {
        val id = Notebook(app).use { it.save(null, "ကျေးဇူးတင်ပါတယ်။") }
        val intent = Intent(app, Translate::class.java).putExtra("note", id)
        Robolectric.buildActivity(Translate::class.java, intent).setup().use { controller ->
            val root = controller.get().window.decorView
            await("Download from the note") {
                root.descendants().filterIsInstance<TextView>().any { it.text == "Download Model (266 MB)" }
            }
            assertNull(shadowOf(controller.get()).nextStartedActivity)
            assertTrue(root.descendants().filterIsInstance<TextView>().none { it.text.contains("ZIP") })
            Notebook(app).use { assertNull(it.find(id)?.translation) }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun disconnectDuringTranslationMustNotStartTheNextSection() {
        grantLocalReceiverPermission()
        val text = "A".repeat(1000) + "Second section."
        assertEquals(2, org.eimg.mboard.translation.Passage.sections(text, speech = true).size)
        Robolectric.buildActivity(VoiceNotes::class.java).setup().use { controller ->
            val host = controller.get()
            val playback = NotePlayback(host)
            val events = mutableListOf<Boolean>()
            fun play() = playback.play(View(host), text, { _, active, _ -> events.add(active) },
                savedNote = true, language = "en")
            fun engine() = checkNotNull(ShadowTextToSpeech.getLastTextToSpeechInstance())
            ShadowTextToSpeech.addVoice(android.speech.tts.Voice("en-US", java.util.Locale.US, 300, 300, false, emptySet()))
            val main = shadowOf(Looper.getMainLooper())
            try {
                play()
                val preparing = engine()
                assertEquals(listOf(true), events)
                host.sendBroadcast(Intent(android.media.AudioManager.ACTION_AUDIO_BECOMING_NOISY))
                main.idle()
                assertTrue(shadowOf(preparing).isShutdown)
                assertSame("Disconnect started another voice", preparing, engine())
                assertEquals(listOf(true, false), events)

                // Only natural completion may continue into the second section.
                play()
                val first = engine()
                shadowOf(preparing).onInitListener.onInit(TextToSpeech.SUCCESS)
                main.idle()
                assertNull(shadowOf(preparing).lastSpokenText)
                shadowOf(first).onInitListener.onInit(TextToSpeech.SUCCESS)
                main.idle()
                assertEquals("A".repeat(1000), shadowOf(first).lastSpokenText)
                val second = engine()
                assertNotSame(first, second)
                shadowOf(second).onInitListener.onInit(TextToSpeech.SUCCESS)
                main.idle()
                assertEquals("Second section.", shadowOf(second).lastSpokenText)
                assertFalse(events.last())
            } finally { playback.stop() }
        }
    }

    @Test fun systemSpeechRequiresAnInstalledOfflineVoiceForTheRequestedLanguage() {
        fun voice(tag: String, network: Boolean = false, features: Set<String> = emptySet()) =
            android.speech.tts.Voice(tag, java.util.Locale.forLanguageTag(tag), 300, 300, network, features)
        val invalid = listOf(voice("en-US"), voice("th-TH", true),
            voice("th-TH", features = setOf(android.speech.tts.TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED)))
        val local = voice("th-TH")
        assertNull(org.eimg.mboard.speech.SystemReading.offline(invalid, "th"))
        assertSame(local, org.eimg.mboard.speech.SystemReading.offline(invalid + local, "th"))
        val uk = voice("en-GB")
        assertSame(uk, org.eimg.mboard.speech.SystemReading.offline(listOf(uk), "en"))
        assertSame(invalid.first(), org.eimg.mboard.speech.SystemReading.offline(listOf(uk) + invalid, "en"))
    }

    @Test fun choosingAnotherSavedLanguageWorksWithoutTheModel() {
        val id = Notebook(app).use {
            val id = it.save(null, "မင်္ဂလာပါ")
            val note = it.find(id)!!
            assertTrue(it.attach(note, "en", "Hello"))
            assertTrue(it.attach(note, "ja", "こんにちは"))
            id
        }
        val intent = Intent(app, Translate::class.java).putExtra("note", id)
        Robolectric.buildActivity(Translate::class.java, intent).setup().use { controller ->
            val labels = controller.get().window.decorView.descendants().filterIsInstance<TextView>()
            await("Last saved language") { labels.any { it.text.toString() == "こんにちは" } }
            assertTrue(controller.get().window.decorView.descendants().any { it.contentDescription == "Read translation aloud" })
            labels.single { it.contentDescription?.endsWith("Choose language") == true }.performClick()
            val list = ShadowAlertDialog.getLatestAlertDialog().listView
            assertEquals("English · Saved", list.adapter.getItem(0))
            list.performItemClick(null, 0, 0)
            await("Earlier saved language") { labels.any { it.text.toString() == "Hello" } }
            assertTrue(controller.get().window.decorView.descendants().any { it.contentDescription == "Read translation aloud" })
            assertFalse(labels.any { it.text.toString() == "Download Model (266 MB)" })
        }
    }

    @Test fun inlineReviewAutoSavesOnlyNewConfidentTranslations() {
        val id = Notebook(app).use { it.save(null, "မင်္ဂလာပါ") }
        val replies = mutableListOf<(Status) -> Unit>()
        Robolectric.buildActivity(VoiceNotes::class.java).setup().use { controller ->
            val activity = controller.get()
            activity.createTranslator = { Translator { _, _, _, report ->
                replies.add(report)
                TranslationJob()
            } }
            val root = activity.window.decorView
            fun tap(label: String) = root.descendants().single { it.contentDescription == label }.performClick()
            fun open() {
                val count = replies.size
                tap("Translate")
                await("Translation started") { replies.size > count }
            }
            fun deliver(text: String = "Hello", uncertain: Boolean = false) =
                replies.last()(Status.Result(Translation(text, uncertain, false)))
            fun result() = Notebook(app).use { it.find(id)?.translation }
            val labels = root.descendants().filterIsInstance<TextView>()
            await("Note") { root.descendants().any { it.contentDescription == "Translate" } }
            Prefs(app).set("autoSaveTranslations", false) // Simulate upgrading with automatic saving off.
            open()
            deliver("မင်္ဂလာပါ")
            assertTrue(labels.any { it.text == "Save translation with note" })
            assertNull(result())
            tap("Hide translation")
            open()
            tap("Hide translation")
            deliver()
            assertNull(result())
            open()
            deliver(uncertain = true)
            assertTrue(labels.any { it.text == "Save translation with note" })
            assertNull(result())
            tap("Hide translation")
            open()
            deliver()
            await("Saved") { labels.any { it.text == "Saved translation" } }
            assertEquals("Hello", result())
            tap("Hide translation")
            tap("View saved translation")
            await("Reopened") { labels.any { it.text.toString() == "Hello" } }
            assertEquals(4, replies.size)

            labels.single { it.contentDescription?.endsWith("Choose language") == true }.performClick()
            ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            await("Translating again") { replies.size == 5 }
            deliver("Hi")
            assertEquals("Hello", result())
            labels.single { it.text == "Save translation with note" }.performClick()
            await("Replaced") { labels.any { it.text == "Saved translation" } }
            assertEquals("Hi", result())
        }
    }

    @Test fun failedAutoSaveKeepsTheResultForRetryWithoutRunningTheModelAgain() {
        val id = Notebook(app).use { it.save(null, "မင်္ဂလာပါ") }
        val replies = mutableListOf<(Status) -> Unit>()
        Robolectric.buildActivity(VoiceNotes::class.java).setup().use { controller ->
            val activity = controller.get()
            activity.createTranslator = { Translator { _, _, _, report ->
                replies.add(report)
                TranslationJob()
            } }
            val root = activity.window.decorView
            val labels = root.descendants().filterIsInstance<TextView>()
            await("Note") { root.descendants().any { it.contentDescription == "Translate" } }
            root.descendants().single { it.contentDescription == "Translate" }.performClick()
            await("Translation started") { replies.isNotEmpty() }
            Notebook(app).use { it.save(it.find(id), "Changed") }
            replies.single()(Status.Result(Translation("Hello", false, false)))
            await("Conflict") { labels.any { it.text == "Retry Save" } }
            assertTrue(labels.any { it.text.toString() == "Hello" })
            Notebook(app).use {
                assertNull(it.find(id)?.translation)
                it.save(it.find(id), "မင်္ဂလာပါ")
            }
            labels.single { it.text == "Retry Save" }.performClick()
            await("Saved") { labels.any { it.text == "Saved translation" } }
            assertEquals(1, replies.size)
            Notebook(app).use { assertEquals("Hello", it.find(id)?.translation) }
        }
    }

    @Test fun savedNoteTranslationRemainsAvailableWithoutFreeTextInput() {
        Notebook(app).use {
            it.save(null, "Hello")
            assertTrue(it.attach(it.list().single(), "my", "မင်္ဂလာပါ"))
        }
        val intent = Robolectric.buildActivity(VoiceNotes::class.java, Intent().putExtra(SPEECH_TAB, true)).setup().use {
            val root = it.get().window.decorView
            await("Note actions") { root.descendants().any { it.contentDescription == "View saved translation" } }
            root.descendants().single { it.contentDescription == "View saved translation" }.performClick()
            await("Saved inline") { root.descendants().filterIsInstance<TextView>().any { it.text.toString() == "မင်္ဂလာပါ" } }
            val toggle = root.descendants().single { it.contentDescription == "Hide translation" }
            assertTrue(toggle.isSelected)
            val copy = root.descendants().single { it.contentDescription == "Copy translation" }
            copy.performClick()
            assertEquals("Copied", copy.contentDescription)
            assertEquals("မင်္ဂလာပါ", app.getSystemService(android.content.ClipboardManager::class.java)
                .primaryClip!!.getItemAt(0).text.toString())
            root.descendants().single { it.contentDescription?.endsWith("Choose language") == true }.performClick()
            val chooser = ShadowAlertDialog.getLatestAlertDialog()
            assertEquals("Translate again", chooser.getButton(AlertDialog.BUTTON_POSITIVE).text)
            chooser.window!!.decorView.descendants().single { it.contentDescription == "Switch direction" }.performClick()
            shadowOf(Looper.getMainLooper()).idle()
            assertFalse(root.descendants().any { it.contentDescription == "Read translation aloud" })
            root.descendants().single { it.contentDescription == "Close translation" }.performClick()
            assertFalse(toggle.isSelected)
            assertNull(shadowOf(it.get()).nextStartedActivity)
            root.descendants().filterIsInstance<TextView>().single { it.text.toString() == "Hello" }.performClick()
            val dialog = ShadowAlertDialog.getLatestAlertDialog()
            val controls = dialog.window!!.decorView.descendants()
            controls.single { it.contentDescription == "Copy note" }.performClick()
            assertTrue(dialog.isShowing)
            assertEquals("Hello", app.getSystemService(android.content.ClipboardManager::class.java)
                .primaryClip!!.getItemAt(0).text.toString())
            controls.single { it.contentDescription == "Translate" }.performClick()
            shadowOf(Looper.getMainLooper()).idle()
            checkNotNull(shadowOf(it.get()).nextStartedActivity)
        }
        Robolectric.buildActivity(Translate::class.java, intent).setup().use {
            val root = it.get().window.decorView
            await("Saved translation") { root.descendants().filterIsInstance<TextView>().any { it.text.toString() == "မင်္ဂလာပါ" } }
            assertTrue(root.descendants().none { it is EditText })
            assertTrue(root.descendants().filterIsInstance<TextView>().any { it.text.toString() == "Hello" })
        }
    }

    @Test
    @org.robolectric.annotation.Config(qualifiers = "w1024dp-h768dp-land-mdpi")
    fun tabletRotationKeepsTheSelectedNoteOnAnOlderPage() {
        Notebook(app).use { db -> repeat(33) { db.save(null, "Note $it") } }
        val intent = Intent(app, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { controller ->
            fun labels(text: String) = controller.get().window.decorView.descendants()
                .filterIsInstance<TextView>().filter { it.text == text }.toList()
            await("First page") { labels("Note 32").size == 2 }
            labels("Older notes").single().performClick()
            await("Older page") { labels("Note 2").size == 2 }
            (labels("Note 1").single().parent as View).performClick()
            assertEquals(2, labels("Note 1").size)
            controller.recreate()
            await("Restored history") { labels("Note 1").isNotEmpty() || labels("Note 32").isNotEmpty() }
            assertEquals(2, labels("Note 1").size)
            assertEquals(1, labels("Show all").size)
        }
    }

    @Test
    @org.robolectric.annotation.Config(sdk = [26, 35], qualifiers = "w1024dp-h768dp-land-mdpi")
    fun tabletEditAndDeleteFollowTheSelectedNote() {
        Notebook(app).use {
            it.save(null, "First")
            it.save(null, "Second")
            it.save(null, "Third")
        }
        val intent = Intent(app, VoiceNotes::class.java).putExtra(SPEECH_TAB, true)
        Robolectric.buildActivity(VoiceNotes::class.java, intent).setup().use { controller ->
            val root = controller.get().window.decorView
            fun labels(text: String) = root.descendants().filterIsInstance<TextView>().filter { it.text == text }.toList()
            await("Latest selected") { labels("Third").size == 2 }
            (labels("Second").single().parent as View).performClick()
            root.openNoteMenu().chooseMenu("Edit")
            assertEquals("Second", editorField().text.toString())
            editorField().setText("Changed")
            saveEditor()
            await("Edited row and detail") {
                // Advance past the dialog window's frame barrier on Android 8.
                shadowOf(Looper.getMainLooper()).idleFor(16, TimeUnit.MILLISECONDS)
                labels("Changed").size == 2
            }
            root.openNoteMenu().chooseMenu("Delete Note…")
            ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            await("Return to newest") { labels("Changed").isEmpty() && labels("Third").size == 2 }
            Notebook(app).use { assertEquals(listOf("Third", "First"), it.list().map { note -> note.body }) }
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun noteEditCanBeKeptDiscardedOrExplicitlySaved() {
        Notebook(app).use { it.save(null, "Original") }
        Robolectric.buildActivity(VoiceNotes::class.java).setup().use { controller ->
            val activity = controller.get()
            val root = activity.window.decorView
            fun edit(): EditText {
                await("Saved card") { root.descendants().any { it.contentDescription == "Note options" } }
                root.openNoteMenu().chooseMenu("Edit")
                return editorField()
            }
            val draft = edit()
            val modal = editorDialog()
            val header = editorRoot()
            assertTrue(modal.window!!.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            assertFalse(draft.isSaveEnabled)
            draft.setText("Unsaved")
            header.descendants().first { it.contentDescription == "Back" }.performClick()
            val confirm = ShadowAlertDialog.getLatestAlertDialog()
            assertTrue(confirm.isShowing)
            confirm.getButton(AlertDialog.BUTTON_NEGATIVE).performClick()
            shadowOf(Looper.getMainLooper()).idle()
            assertEquals("Unsaved", draft.text.toString())
            assertFalse(activity.isFinishing)
            modal.onBackPressedDispatcher.onBackPressed()
            ShadowAlertDialog.getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            shadowOf(Looper.getMainLooper()).idle()
            assertFalse(modal.isShowing)
            val second = edit()
            assertEquals("Original", second.text.toString())
            second.setText("Saved version")
            editorRoot().descendants().single { it.contentDescription == "Copy draft" }.performClick()
            assertEquals("Saved version", app.getSystemService(android.content.ClipboardManager::class.java)
                .primaryClip!!.getItemAt(0).text.toString())
            saveEditor()
            await("Saved edit") {
                root.descendants().filterIsInstance<TextView>().any { it !is EditText && it.text.toString() == "Saved version" }
            }
            Notebook(app).use { assertEquals("Saved version", it.list().single().body) }
        }
    }

    @Test fun staleShortcutEditsCannotRestoreDeletedReplacementsOrEraseNewOnes() {
        val prefs = Prefs(app)
        for (button in listOf(AlertDialog.BUTTON_POSITIVE, AlertDialog.BUTTON_NEUTRAL)) {
            WordStore.saveShortcuts(prefs, listOf(Shortcut("old", "Original")))
            Robolectric.buildActivity(PersonalWords::class.java).setup().use { controller ->
                controller.get().window.decorView.descendants().filterIsInstance<TextView>()
                    .single { it.text.toString().startsWith("old   →") }.performClick()
                val dialog = ShadowAlertDialog.getLatestAlertDialog()
                dialog.window!!.decorView.descendants().filterIsInstance<EditText>().last().setText("My draft")
                WordStore.saveShortcuts(prefs, listOf(Shortcut("new", "Newer")))
                dialog.getButton(button).performClick()
                assertEquals(listOf("Newer"), WordStore.shortcuts(prefs).map { it.value })
                assertTrue(dialog.isShowing)
                dialog.dismiss()
            }
        }
    }

    @Test fun shortcutDraftAndSelectionSurviveRecreationUntilExplicitSave() {
        val prefs = Prefs(app)
        WordStore.saveShortcuts(prefs, listOf(Shortcut("old", "Original")))
        Robolectric.buildActivity(PersonalWords::class.java).setup().use { controller ->
            controller.get().window.decorView.descendants().filterIsInstance<TextView>()
                .single { it.text.toString().startsWith("old   →") }.performClick()
            val dialog = ShadowAlertDialog.getLatestAlertDialog()
            val message = "Hello 👋\nကျောင်း"
            dialog.window!!.decorView.descendants().filterIsInstance<EditText>().last().apply {
                setText(message)
                setSelection(2, 5)
            }
            controller.recreate()
            val next = ShadowAlertDialog.getLatestAlertDialog()
            assertNotSame(dialog, next)
            assertFalse(dialog.isShowing)
            val body = next.window!!.decorView.descendants().filterIsInstance<EditText>().last()
            assertEquals(message, body.text.toString())
            assertEquals(2, body.selectionStart)
            assertEquals(5, body.selectionEnd)
            assertFalse(body.isSaveEnabled)
            assertEquals("Original", WordStore.shortcuts(prefs).single().value)
            next.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            assertEquals(message, WordStore.shortcuts(prefs).single().value)
        }
    }

    @Test fun shortcutEditorCannotSilentlyOverwriteDamagedPairs() {
        val prefs = Prefs(app)
        for (bad in listOf("[[\"ok\",\"Valid\"],[null,\"Wrong\"]]", "[[\"bad\",3]]", "[[", "[]\n[[\"ok\",\"Other\"]]")) {
            prefs.data.edit().putString("shortcuts", bad).apply()
            val intact = if ("Valid" in bad) listOf("Valid") else emptyList()
            assertEquals(intact, WordStore.shortcuts(prefs).map { it.value })
            Robolectric.buildActivity(PersonalWords::class.java).setup().use { controller ->
                controller.get().window.decorView.descendants().filterIsInstance<TextView>()
                    .single { it.text.toString() == "Add shortcut" }.performClick()
                val dialog = ShadowAlertDialog.getLatestAlertDialog()
                val fields = dialog.window!!.decorView.descendants().filterIsInstance<EditText>().toList()
                fields.first().setText("new")
                fields.last().setText("Updated")
                dialog.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
                assertEquals(bad, prefs.data.getString("shortcuts", null))
                assertTrue(dialog.isShowing)
                dialog.dismiss()
            }
        }
    }

    @Test fun shortcutPreviewPreservesEmojiAndRetiredRowCannotReopenTheEditor() {
        val prefs = Prefs(app)
        val prefix = "a".repeat(89)
        WordStore.saveShortcuts(prefs, listOf(Shortcut("k", prefix + "👋")))
        Robolectric.buildActivity(PersonalWords::class.java).setup().use { controller ->
            val row = controller.get().window.decorView.descendants().filterIsInstance<TextView>()
                .single { it.text.toString().startsWith("k   →") }
            assertEquals("k   →   $prefix", row.text.toString())
            row.performClick()
            val dialog = ShadowAlertDialog.getLatestAlertDialog()
            dialog.getButton(AlertDialog.BUTTON_NEUTRAL).performClick()
            assertTrue(WordStore.shortcuts(prefs).isEmpty())
            row.performClick()
            assertFalse(ShadowAlertDialog.getLatestAlertDialog().isShowing)
        }
    }

    @Test fun shortcutEditorUsesASecureWindow() {
        Robolectric.buildActivity(org.eimg.mboard.ui.PersonalWords::class.java).setup().use { controller ->
            controller.get().window.decorView.descendants().filterIsInstance<TextView>()
                .single { it.text.toString() == "Add shortcut" }.performClick()
            val dialog = ShadowAlertDialog.getLatestAlertDialog()
            assertTrue(dialog.window!!.attributes.flags and android.view.WindowManager.LayoutParams.FLAG_SECURE != 0)
            dialog.dismiss()
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun failedSaveDuringRotationReturnsTheUnsavedDraft() {
        Notebook(app).use { it.save(null, "Version one") }
        Robolectric.buildActivity(VoiceNotes::class.java).setup().use { controller ->
            fun root() = controller.get().window.decorView
            fun action(text: String) = root().descendants().filterIsInstance<TextView>()
                .firstOrNull { it.isClickable && it.text.toString() == text }
            await("Saved card") { action("Version one") != null }
            action("Version one")!!.performClick()
            val reader = ShadowAlertDialog.getLatestAlertDialog()
            assertTrue(reader.window!!.attributes.flags and android.view.WindowManager.LayoutParams.FLAG_SECURE != 0)
            reader.dismiss()
            root().openNoteMenu().chooseMenu("Edit")
            fun field() = editorRoot().descendants().filterIsInstance<EditText>().singleOrNull()
            field()!!.setText("Unsaved edit")
            Notebook(app).use { it.save(it.list().single(), "Other edit") }
            val release = java.util.concurrent.CountDownLatch(1)
            Notebook.run(app, { release.await(15, TimeUnit.SECONDS) }) {}
            try {
                saveEditor()
                controller.recreate()
            } finally { release.countDown() }
            await("Retry field") { field()?.isEnabled == true }
            assertEquals("Unsaved edit", field()!!.text.toString())
            Notebook(app).use { assertEquals("Other edit", it.list().single().body) }
        }
    }

    @Test fun learningDefaultsOnRespectsOptOutAndBothEraseActionsPersist() {
        val prefs = Prefs(app)
        fun entries(forget: String? = null, clear: Boolean = false, expectedSuccess: Boolean = true): List<String> {
            var words: List<String>? = null
            WordStore.edit(app, forget, clear) { items, ok -> assertEquals(expectedSuccess, ok); words = items }
            await("Personal dictionary") { words != null }
            return words!!
        }
        val file = app.noBackupFilesDir.resolve("personal-words")
        assertTrue(prefs.learn)
        prefs.set("learn", false)
        assertFalse(prefs.learn)
        WordStore.record(app, "Example", null, true, false)
        assertTrue(entries().isEmpty())
        assertFalse(file.exists())
        prefs.set("learn", true)
        WordStore.record(app, "Example", null, true, false)
        WordStore.record(app, "Sample", "Example", false, true)
        assertEquals(listOf("Example", "Sample"), entries())
        assertTrue(file.length() > 0)
        prefs.set("suggest", false)
        WordStore.record(app, "Another", null, true, false)
        assertEquals(listOf("Example", "Sample"), entries())
        // A blocked rename can fail silently in AtomicFile.finishWrite.
        val prior = file.resolveSibling("prior")
        assertTrue(file.renameTo(prior))
        assertTrue(file.mkdir())
        val blocker = file.resolve("block").apply { writeText("busy") }
        try {
            assertEquals(listOf("Example", "Sample"), entries(forget = "Example", expectedSuccess = false))
            assertEquals(listOf("Example", "Sample"), entries(clear = true, expectedSuccess = false))
        } finally {
            blocker.delete()
            file.delete()
            assertTrue(prior.renameTo(file))
        }
        assertEquals(listOf("Sample"), entries(forget = "Example"))
        assertFalse(file.readBytes().decodeToString().contains("example", true))
        assertTrue(entries(clear = true).isEmpty())
        assertFalse(file.exists())
    }
}
