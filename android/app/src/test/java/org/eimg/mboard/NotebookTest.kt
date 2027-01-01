package org.eimg.mboard

import org.eimg.mboard.speech.Notebook
import org.eimg.mboard.speech.NoteAudio
import org.eimg.mboard.speech.RecordingRetention
import java.util.UUID
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
@org.robolectric.annotation.Config(sdk = [26, 35])
class NotebookTest {
    @Test fun recordingChoicesOnlyAffectNewNotes() {
        val app = RuntimeEnvironment.getApplication()
        assertEquals(RecordingRetention.FOREVER, RecordingRetention.selected(app))
        assertEquals(0L, RecordingRetention.FOREVER.expiry(100L))
        assertEquals(604800100L, RecordingRetention.WEEK.expiry(100L))
        assertEquals(2592000100L, RecordingRetention.MONTH.expiry(100L))
        RecordingRetention.entries.forEach {
            it.save(app)
            assertEquals(it, RecordingRetention.selected(app))
        }
        app.getSharedPreferences("lite-audio", 0).edit().putInt("retention", 7).apply()
        assertEquals(RecordingRetention.OFF, RecordingRetention.selected(app))
    }

    @Test fun audioSurvivesEditsAndCanExpireOrBeDeletedWithoutLosingText() {
        val app = RuntimeEnvironment.getApplication()
        val dir = NoteAudio.directory(app).apply { mkdirs() }
        val expiry = RecordingRetention.WEEK.expiry(System.currentTimeMillis())
        fun clip(until: Long = 0) = NoteAudio(dir.resolve(UUID.randomUUID().toString() + ".m4a")
            .apply { writeBytes(byteArrayOf(1)) }, until, listOf(0, 13000))
        val first = clip(expiry)
        val second = clip()
        val missing = clip()
        val orphan = clip()
        Notebook(app).use { db ->
            db.save(null, "One", continuous = true, audio = first)
            db.save(null, "Two", audio = second)
            db.save(null, "Three", audio = missing)
        }
        Notebook(app).use { db ->
            val one = db.list().single { it.body == "One" }
            assertEquals(first, one.audio)
            assertEquals(listOf("One"), db.list(query = "ONE", continuousOnly = true, withAudio = true).map { it.body })
            db.save(one, "Edited")
            assertFalse(db.delete(one))
            val updated = db.find(one.id)!!
            assertEquals(first, updated.audio)
            assertTrue(db.attach(updated, "en", "Translation"))
            missing.file.delete()
            assertEquals(listOf("Two", "Edited"), db.list(withAudio = true).map { it.body })
            assertEquals(expiry, db.maintainAudio())
            assertFalse(orphan.file.exists())
            assertTrue(db.list(query = "Three", withAudio = true).isEmpty())
            assertNull(db.list().single { it.body == "Three" }.audio)
            assertNull(db.maintainAudio(expiry))
            assertFalse(first.file.exists())
            assertNull(db.find(one.id)!!.audio)
            assertEquals("Translation", db.find(one.id)!!.translation)
            val other = clip()
            val id = db.save(null, "Four", audio = other)
            db.deleteAudio(id)
            assertFalse(other.file.exists())
            assertTrue(second.file.exists())
            db.deleteAudio()
            assertFalse(second.file.exists())
            assertTrue(db.list().all { it.audio == null })
            assertEquals(4, db.list().size)
            val last = clip()
            assertTrue(db.delete(db.find(db.save(null, "Five", audio = last))!!))
            assertFalse(last.file.exists())
            val final = clip()
            db.save(null, "Six", audio = final)
            assertEquals(5, db.clear())
            assertFalse(final.file.exists())
        }
    }

    @Test fun clearPreservesNotesCommittedDuringRecordingCleanup() {
        val app = RuntimeEnvironment.getApplication()
        val file = NoteAudio.directory(app).apply { mkdirs() }
            .resolve(UUID.randomUUID().toString() + ".m4a").apply { writeBytes(byteArrayOf(1)) }
        Notebook(app).use { db ->
            db.save(null, "Old", audio = NoteAudio(file, 0, emptyList()))
            // Insert at the exact point a separate capture writer could finish.
            // The recording can have an earlier start time than the deleted note.
            db.writableDatabase.execSQL("""CREATE TEMP TRIGGER finish_capture AFTER UPDATE OF audio ON notes
                WHEN OLD.audio IS NOT NULL AND NEW.audio IS NULL BEGIN
                    INSERT INTO notes(stamp, body) VALUES(1, 'New recording');
                END""")
            assertEquals(1, db.clear())
            assertFalse(file.exists())
            assertEquals("New recording", db.list().single().body)
        }
    }

    @Test fun damagedExpiryCannotTurnAnAttachmentIntoAnUnlimitedRecording() {
        val app = RuntimeEnvironment.getApplication()
        val dir = NoteAudio.directory(app).apply { mkdirs() }
        Notebook(app).use { db ->
            for (value in listOf(-1, "invalid", 0.25)) {
                val file = dir.resolve(UUID.randomUUID().toString() + ".m4a").apply { writeBytes(byteArrayOf(1)) }
                val id = db.save(null, "Keep text", audio = NoteAudio(file, 1234, emptyList()))
                db.writableDatabase.execSQL("UPDATE notes SET expires=? WHERE id=?", arrayOf<Any>(value, id))
                assertNull(db.find(id)!!.audio)
                assertTrue(db.list(withAudio = true).isEmpty())
                db.maintainAudio()
                assertFalse(file.exists())
                assertEquals("Keep text", db.find(id)!!.body)
            }
        }
    }

    @Test fun legacyResultSurvivesUpgradeAndEachLanguageIsKeptUntilTheSourceChanges() {
        val app = RuntimeEnvironment.getApplication()
        app.openOrCreateDatabase("voice-notes.db", 0, null).use { db ->
            db.execSQL("""CREATE TABLE notes(id INTEGER PRIMARY KEY AUTOINCREMENT,
                stamp INTEGER NOT NULL, body TEXT NOT NULL, translated TEXT, language TEXT)""")
            db.execSQL("INSERT INTO notes VALUES(1, 100, 'မင်္ဂလာပါ', 'Hello', 'en')")
            db.execSQL("INSERT INTO notes VALUES(2, 101, 'Test', NULL, NULL)")
            db.version = 1
        }
        Notebook(app).use { book ->
            val source = book.find(1)!!
            assertEquals("Hello", source.translation)
            assertNull(book.find(2)!!.translation)
            assertTrue(book.attach(source, "ja", "こんにちは"))
            assertFalse(book.attach(source, "en", "Changed", overwrite = false))
            assertEquals("こんにちは", book.find(1)!!.translation)
            assertEquals("Hello", book.find(1)!!.translations["en"])
            assertTrue(book.attach(source, "en", "Hello!"))
            book.save(source, source.body)
        }
        Notebook(app).use { book ->
            val note = book.find(1)!!
            assertEquals(mapOf("en" to "Hello!", "ja" to "こんにちは"), note.translations)
            assertEquals("Hello!", note.translation)
            book.save(note, "Different")
            assertFalse(book.attach(note, "ja", "Stale"))
            assertTrue(book.find(1)!!.translations.isEmpty())
            assertTrue(book.attach(book.find(1)!!, "my", "ပြောင်း"))
            assertTrue(book.delete(book.find(1)!!))
            assertTrue(book.attach(book.find(2)!!, "my", "စမ်း"))
            assertEquals(1, book.clear())
            book.readableDatabase.rawQuery("SELECT count(*) FROM translations", null).use {
                assertTrue(it.moveToFirst())
                assertEquals(0, it.getInt(0))
            }
        }
    }

    @Test fun onlyExplicitSavesPersistAndStaleTranslationsFail() {
        val app = RuntimeEnvironment.getApplication()
        val first = Notebook(app).use { book ->
            assertTrue(book.list().isEmpty())
            assertThrows(IllegalArgumentException::class.java) { book.save(null, " ") }
            book.save(null, "မင်္ဂလာပါ", 100)
            book.list().single()
        }
        Notebook(app).use { book ->
            assertTrue(book.attach(first, "en", "Hello"))
            assertEquals("Hello", book.find(first.id)?.translation)
            assertEquals("Hello", book.list().single().translation)
            book.save(first, "နောက်မှ")
            assertNull(book.list().single().translation)
            assertFalse(book.attach(first, "en", "Hello"))
            assertFalse(book.delete(first))
            assertThrows(IllegalStateException::class.java) { book.save(first, "conflict") }
            assertTrue(book.delete(book.list().single()))
            assertNull(book.find(first.id))
            assertTrue(book.list().isEmpty())
        }
    }

    @Test fun invalidUtf16CannotReplaceSavedNotesOrTranslations() {
        Notebook(RuntimeEnvironment.getApplication()).use { book ->
            val text = "note😀 ကေ e\u0301"
            val first = book.find(book.save(null, text))!!
            assertEquals(text, first.body)
            assertTrue(book.attach(first, "en", "Saved"))
            for (broken in listOf("note\uD83Dend", "note\uDE00end")) {
                assertThrows(IllegalArgumentException::class.java) { book.save(first, broken) }
                assertThrows(IllegalArgumentException::class.java) { book.attach(first, "en", broken) }
                val unchanged = book.find(first.id)!!
                assertEquals(text, unchanged.body)
                assertEquals("Saved", unchanged.translation)
            }
        }
    }

    @Test fun pagingFilterAndClear() {
        Notebook(RuntimeEnvironment.getApplication()).use { book ->
            repeat(35) { book.save(null, "Note $it", it.toLong()) }
            val first = book.list()
            assertEquals(30, first.size)
            assertEquals(31, book.list(query = "note", lookAhead = true).size)
            assertEquals(30, book.list(to = 30, query = "note", lookAhead = true).size)
            assertEquals(5, book.list(before = first.last().id).size)
            assertEquals(3, book.list(from = 10, to = 13).size)
            assertEquals("Note 0", book.list(query = "nOTe ၀").single().body)
            assertEquals(3, book.list(from = 10, to = 13, query = "te ႑").size)
            val value = "မနက်ဖြန်သွားမယ် ၁၂၃_%'? ၀၁၂၃၄၅၆၇၈၉"
            book.save(null, value)
            assertEquals(value, book.list(query = "ဖြန်သွား").single().body)
            assertEquals(value, book.list(query = "123_%'?").single().body)
            assertEquals(value, book.list(query = "0123456789").single().body)
            assertTrue(book.list(query = "note %").isEmpty())
            assertEquals(36, book.clear())
            assertTrue(book.list().isEmpty())

            // Missing files can fill a whole SQL batch after a restore. The
            // older recording must still show up before maintenance runs.
            val directory = NoteAudio.directory(RuntimeEnvironment.getApplication()).apply { mkdirs() }
            fun audio() = NoteAudio(directory.resolve("${UUID.randomUUID()}.m4a"), 0, emptyList())
            val kept = audio().also { it.file.writeBytes(byteArrayOf(1)) }
            book.save(null, "Older", audio = kept)
            repeat(Notebook.PAGE_SIZE + 1) { book.save(null, "Missing", audio = audio()) }
            assertEquals("Older", book.list(withAudio = true, lookAhead = true).single().body)
            book.clear()
        }
    }
}
