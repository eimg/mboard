package org.eimg.mboard.speech

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import org.eimg.mboard.engine.isWellFormedUtf16
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.concurrent.Executors

// These digits are all one UTF-16 unit, so reader highlights and edit ranges stay valid.
internal fun String.foldNoteDigits(): String {
    if (none { it in '၀'..'၉' || it in '႐'..'႙' }) return this
    return buildString(length) {
        for (digit in this@foldNoteDigits) append(when (digit) {
            in '၀'..'၉' -> '0' + (digit - '၀')
            in '႐'..'႙' -> '0' + (digit - '႐')
            else -> digit
        })
    }
}

internal data class Note(val id: Long, val created: Long, val body: String, val language: String?,
                         val translations: Map<String, String> = emptyMap(),
                         val continuous: Boolean = false, val seconds: Int = 0, val audio: NoteAudio? = null) {
    val isLong get() = continuous || seconds > 20 || body.length > 2000
    val translation get() = translations[language]
}

/** MSpeech notes only. Use the original id and text for conflict detection. */
// SQLiteOpenHelper only implements AutoCloseable from API 29. Keep use {} safe on 26–28.
internal class Notebook(app: Context) : SQLiteOpenHelper(app, "voice-notes.db", null, 4), java.io.Closeable {
    private val directory = NoteAudio.directory(app)
    private fun createAudioColumns(db: SQLiteDatabase) {
        db.execSQL("ALTER TABLE notes ADD COLUMN audio TEXT")
        db.execSQL("ALTER TABLE notes ADD COLUMN expires INTEGER NOT NULL DEFAULT 0")
        db.execSQL("ALTER TABLE notes ADD COLUMN offsets TEXT")
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""CREATE TABLE notes(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            stamp INTEGER NOT NULL,
            body TEXT NOT NULL,
            language TEXT)""")
        createTranslations(db)
        createRecordingTables(db)
        createAudioColumns(db)
    }

    private fun createRecordingTables(db: SQLiteDatabase) {
        db.execSQL("ALTER TABLE notes ADD COLUMN continuous INTEGER NOT NULL DEFAULT 0")
        db.execSQL("ALTER TABLE notes ADD COLUMN seconds INTEGER NOT NULL DEFAULT 0")
        // A single recording owns this queue. Replace each audio block with text on success.
        db.execSQL("""CREATE TABLE pending(
            seq INTEGER PRIMARY KEY, stamp INTEGER NOT NULL, continuous INTEGER NOT NULL,
            seconds INTEGER NOT NULL, paragraph INTEGER NOT NULL, leading INTEGER NOT NULL,
            trailing INTEGER NOT NULL, pcm BLOB, result TEXT)""")
    }

    private fun createTranslations(db: SQLiteDatabase) {
        db.execSQL("""CREATE TABLE translations(
            note INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            language TEXT NOT NULL,
            result TEXT NOT NULL,
            PRIMARY KEY(note, language))""")
        db.execSQL("""CREATE TRIGGER invalidate_translations AFTER UPDATE OF body ON notes
            WHEN OLD.body != NEW.body BEGIN
                DELETE FROM translations WHERE note = OLD.id;
            END""")
    }

    override fun onUpgrade(db: SQLiteDatabase, old: Int, new: Int) {
        if (old < 2) {
            createTranslations(db)
            db.execSQL("""INSERT INTO translations(note, language, result)
                SELECT id, language, translated FROM notes WHERE translated IS NOT NULL""")
            db.execSQL("UPDATE notes SET translated=NULL WHERE translated IS NOT NULL")
        }
        if (old < 3) createRecordingTables(db)
        if (old < 4) createAudioColumns(db)
    }

    override fun onConfigure(db: SQLiteDatabase) {
        db.setForeignKeyConstraintsEnabled(true)
        db.rawQuery("PRAGMA secure_delete = ON", null).use { it.moveToFirst() }
    }

    fun save(existing: Note?, text: String, created: Long = System.currentTimeMillis(),
             continuous: Boolean = false, seconds: Int = 0, audio: NoteAudio? = null): Long {
        require(text.isNotBlank() && text.length <= LIMIT && text.isWellFormedUtf16())
        val values = ContentValues().apply { put("body", text) }
        if (existing == null) {
            values.put("stamp", created)
            values.put("continuous", continuous)
            values.put("seconds", seconds)
            if (audio != null) {
                require(audio.file.parentFile == directory && NoteAudio.validName.matches(audio.file.name))
                values.put("audio", audio.file.name)
                values.put("expires", audio.expires)
                values.put("offsets", audio.paragraphs.joinToString(","))
            }
            return writableDatabase.insertOrThrow("notes", null, values)
        }
        if (existing.body != text) values.putNull("language")
        check(writableDatabase.update("notes", values, "id=? AND body=?",
            arrayOf(existing.id.toString(), existing.body)) == 1)
        return existing.id
    }

    fun attach(note: Note, language: String, translation: String, overwrite: Boolean = true): Boolean {
        require(translation.isNotBlank() && translation.length <= LIMIT && translation.isWellFormedUtf16())
        val db = writableDatabase
        db.beginTransaction()
        try {
            val latest = ContentValues().apply { put("language", language) }
            if (db.update("notes", latest, "id=? AND body=?",
                    arrayOf(note.id.toString(), note.body)) != 1) return false
            val values = ContentValues().apply {
                put("note", note.id)
                put("language", language)
                put("result", translation)
            }
            val policy = if (overwrite) SQLiteDatabase.CONFLICT_REPLACE else SQLiteDatabase.CONFLICT_IGNORE
            if (db.insertWithOnConflict("translations", null, values, policy) == -1L) return false
            db.setTransactionSuccessful()
            return true
        } finally {
            db.endTransaction()
        }
    }

    // Include older pages without loading note bodies or translations into the picker.
    fun savedDays(zone: ZoneId, limit: Int = Int.MAX_VALUE, continuousOnly: Boolean = false): Set<LocalDate> =
        readableDatabase.rawQuery("SELECT stamp FROM notes" + if (continuousOnly) " WHERE continuous=1" else "", null).use { rows ->
            buildSet {
                while (size < limit && rows.moveToNext()) add(Instant.ofEpochMilli(rows.getLong(0)).atZone(zone).toLocalDate())
            }
        }

    fun find(id: Long): Note? {
        if (id <= 0) return null
        val args = arrayOf(id.toString())
        val note = readableDatabase.rawQuery("SELECT stamp, body, language, continuous, seconds, audio, expires, offsets FROM notes WHERE id=?", args).use {
            if (!it.moveToFirst()) return null
            Note(id, it.getLong(0), it.getString(1), it.getString(2), continuous = it.getInt(3) != 0, seconds = it.getInt(4), audio = it.audio(5))
        }
        val saved = readableDatabase.rawQuery("SELECT language, result FROM translations WHERE note=?", args).use {
            buildMap { while (it.moveToNext()) put(it.getString(0), it.getString(1)) }
        }
        return note.copy(translations = saved)
    }

    fun list(before: Long = Long.MAX_VALUE, from: Long = 0, to: Long = Long.MAX_VALUE,
             continuousOnly: Boolean = false, query: String = "", withAudio: Boolean = false,
             cancellation: CancellationSignal? = null, lookAhead: Boolean = false): List<Note> {
        val where = mutableListOf(before.toString(), from.toString(), to.toString())
        val filters = buildString {
            if (continuousOnly) append(" AND n.continuous=1")
            if (withAudio) {
                append(" AND n.audio IS NOT NULL AND typeof(n.expires)='integer' AND (n.expires=0 OR n.expires>?)")
                where.add(System.currentTimeMillis().toString())
            }
            val term = query.trim()
            if (term.isNotEmpty()) {
                // Literal substrings work inside unspaced Burmese. Fold only the digits
                // actually requested, keeping the original text and offsets intact.
                val digits = term.foldNoteDigits()
                var body = "n.body"
                for (digit in digits.filter { it in '0'..'9' }.toSet()) {
                    val offset = digit - '0'
                    body = "replace(replace($body,'${'၀' + offset}','$digit'),'${'႐' + offset}','$digit')"
                }
                append(" AND instr(lower($body),lower(?))>0")
                where.add(digits)
            }
        }
        val limit = if (lookAhead) PAGE_SIZE + 1 else PAGE_SIZE
        val sql = """SELECT n.id, n.stamp, n.body, n.language, t.result, n.continuous, n.seconds, n.audio, n.expires, n.offsets FROM notes n
                LEFT JOIN translations t ON t.note=n.id AND t.language=n.language
                WHERE n.id<? AND n.stamp>=? AND n.stamp<? $filters ORDER BY n.id DESC LIMIT $limit"""
        return buildList {
            // An attachment may disappear before maintenance runs. Count only
            // usable recordings and continue past stale rows to fill the page.
            do {
                cancellation?.throwIfCanceled()
                var scanned = 0
                readableDatabase.rawQuery(sql, where.toTypedArray(), cancellation).use { cursor ->
                    while (size < limit && cursor.moveToNext()) {
                        scanned++
                        val id = cursor.getLong(0)
                        where[0] = id.toString()
                        val audio = cursor.audio(7)
                        if (withAudio && audio == null) continue
                        val language = cursor.getString(3)
                        val saved = if (language == null) emptyMap() else mapOf(language to cursor.getString(4))
                        add(Note(id, cursor.getLong(1), cursor.getString(2), language, saved,
                            cursor.getInt(5) != 0, cursor.getInt(6), audio))
                    }
                }
            } while (size < limit && scanned == limit)
        }
    }

    fun hasContinuous() = readableDatabase.rawQuery("SELECT 1 FROM notes WHERE continuous=1 LIMIT 1", null)
        .use { it.moveToFirst() }

    fun pendingStamp(): Long? = readableDatabase.rawQuery(
        "SELECT stamp FROM pending ORDER BY seq LIMIT 1", null
    ).use { if (it.moveToFirst()) it.getLong(0) else null }

    fun needsDecoding() = readableDatabase.rawQuery("SELECT 1 FROM pending WHERE result IS NULL LIMIT 1", null)
        .use { it.moveToFirst() }

    fun pendingBlocks() = readableDatabase.rawQuery("SELECT seq FROM pending ORDER BY seq", null)
        .use { rows -> buildList { while (rows.moveToNext()) add(rows.getLong(0)) } }

    fun enqueue(block: NoteBlock, stamp: Long, continuous: Boolean): Long =
        writableDatabase.insertOrThrow("pending", null, ContentValues().apply {
            put("stamp", stamp)
            put("continuous", continuous)
            put("seconds", block.seconds)
            put("paragraph", block.paragraph)
            put("leading", block.leading)
            put("trailing", block.trailing)
            put("pcm", block.pcm)
        })

    fun decodeBlock(seq: Long, decode: (NoteBlock) -> String): String {
        val args = arrayOf(seq.toString())
        val block = readableDatabase.rawQuery(
            "SELECT pcm, seconds, paragraph, leading, trailing, result FROM pending WHERE seq=?", args
        ).use {
            check(it.moveToFirst())
            if (!it.isNull(5)) return it.getString(5)
            NoteBlock(it.getBlob(0), it.getInt(1), it.getInt(2) != 0, it.getInt(3), it.getInt(4))
        }
        val text = try { block.format(decode(block)) } finally { block.pcm.fill(0) }
        // SQLite can consume the next character after a lone surrogate.
        // Keep the original block available for retry if conversion would be lossy.
        require(text.isWellFormedUtf16())
        check(writableDatabase.update("pending", ContentValues().apply {
            putNull("pcm")
            put("result", text)
        }, "seq=?", args) == 1)
        return text
    }

    // Row IDs restart at 1 after a successful recovery. A confirmation can
    // still be on screen when a different recording starts using the queue.
    fun discardPending(stamp: Long) =
        writableDatabase.delete("pending", "stamp=?", arrayOf(stamp.toString())) > 0

    class RecordingTooLong(val stamp: Long) : IllegalArgumentException()

    // Only read the transcript after the user requests copies. A stale
    // recovery dialog must not expose a newer recording.
    fun oversizedTranscript(stamp: Long): String {
        val text = buildString {
            readableDatabase.rawQuery("SELECT result FROM pending WHERE stamp=? ORDER BY seq",
                arrayOf(stamp.toString())).use { rows ->
                while (rows.moveToNext()) append(checkNotNull(rows.getString(0)))
            }
        }.trim()
        check(text.length > LIMIT)
        return text
    }

    fun commitRecording(seconds: Int = 0, audio: NoteAudio? = null): Note? {
        val db = writableDatabase
        db.beginTransaction()
        try {
            var stamp = 0L
            var continuous = false
            var duration = seconds
            val body = buildString {
                db.rawQuery("SELECT stamp, continuous, seconds, result FROM pending ORDER BY seq", null).use {
                    while (it.moveToNext()) {
                        check(!it.isNull(3))
                        stamp = it.getLong(0)
                        continuous = it.getInt(1) != 0
                        duration = maxOf(duration, it.getInt(2))
                        append(it.getString(3))
                    }
                }
            }.trim()
            if (body.length > LIMIT) throw RecordingTooLong(stamp)
            val note = if (body.isBlank()) null else {
                val id = save(null, body, stamp, continuous, duration, audio)
                Note(id, stamp, body, null, continuous = continuous, seconds = duration, audio = audio)
            }
            db.delete("pending", null, null)
            db.setTransactionSuccessful()
            return note
        } finally {
            db.endTransaction()
        }
    }

    // SQLite can coerce damaged text and fractions to 0. Only an explicit
    // integer zero represents an original recording with unlimited retention.
    private fun android.database.Cursor.validExpiry(column: Int, now: Long): Long? {
        if (getType(column) != android.database.Cursor.FIELD_TYPE_INTEGER) return null
        return getLong(column).takeIf { it == 0L || it > now }
    }

    private fun android.database.Cursor.audio(column: Int): NoteAudio? {
        val name = getString(column) ?: return null
        if (!NoteAudio.validName.matches(name)) return null
        val file = java.io.File(directory, name)
        val expiry = validExpiry(column + 1, System.currentTimeMillis()) ?: return null
        if (!file.isFile) return null
        val times = getString(column + 2).orEmpty().split(',').map { it.toIntOrNull() }
        val offsets = if (times.any { it == null || it < 0 }) emptyList() else times.filterNotNull()
        return NoteAudio(file, expiry, offsets)
    }

    private fun removeAudio(id: Long, name: String) {
        if (NoteAudio.validName.matches(name)) {
            val file = java.io.File(directory, name)
            check(!file.exists() || file.delete())
        }
        writableDatabase.execSQL("UPDATE notes SET audio=NULL, expires=0, offsets=NULL WHERE id=? AND audio=?",
            arrayOf<Any>(id, name))
    }

    fun deleteAudio(id: Long? = null) {
        if (id == null) deleteMatchingAudio("", null)
        else deleteMatchingAudio(" AND id=?", arrayOf(id.toString()))
    }

    private fun deleteMatchingAudio(filter: String, args: Array<String>?) {
        val records = readableDatabase.rawQuery(
            "SELECT id, audio FROM notes WHERE audio IS NOT NULL$filter", args
        ).use { rows ->
            buildList { while (rows.moveToNext()) add(rows.getLong(0) to rows.getString(1)) }
        }
        records.forEach { (key, name) -> removeAudio(key, name) }
    }

    // Snapshot files before querying references. Never collect an encoder's live output.
    fun maintainAudio(now: Long = System.currentTimeMillis()): Long? {
        val files = directory.listFiles()?.filter { NoteAudio.validName.matches(it.name) }.orEmpty()
        val orphans = files.toMutableSet()
        val captureActive = NoteRecording.current != null
        val missing = mutableListOf<Pair<Long, String>>()
        var next: Long? = null
        readableDatabase.rawQuery("SELECT id, audio, expires FROM notes WHERE audio IS NOT NULL", null).use {
            while (it.moveToNext()) {
                val name = it.getString(1)
                val file = java.io.File(directory, name)
                val expires = it.validExpiry(2, now)
                orphans.remove(file)
                if (!NoteAudio.validName.matches(name) || !file.isFile || expires == null)
                    missing.add(it.getLong(0) to name)
                else if (expires > 0) next = minOf(next ?: Long.MAX_VALUE, expires)
            }
        }
        if (!captureActive) orphans.forEach { it.delete() }
        missing.forEach { (id, name) -> removeAudio(id, name) }
        return next
    }

    fun delete(note: Note): Boolean {
        val current = find(note.id) ?: return false
        if (current.body != note.body) return false
        deleteAudio(note.id)
        return writableDatabase.delete("notes", "id=? AND body=?",
            arrayOf(note.id.toString(), note.body)) == 1
    }

    fun clear(): Int {
        // Capture commits on a separate connection while files are being
        // removed. Limit both steps to the same AUTOINCREMENT high-water mark.
        val last = readableDatabase.rawQuery("SELECT MAX(id) FROM notes", null).use {
            if (!it.moveToFirst() || it.isNull(0)) return 0
            it.getLong(0)
        }
        val args = arrayOf(last.toString())
        deleteMatchingAudio(" AND id<=?", args)
        return writableDatabase.delete("notes", "id<=?", args)
    }

    companion object {
        const val PAGE_SIZE = 30
        const val LIMIT = 240000
        private val queue = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
        fun <T> run(context: Context, job: Notebook.() -> T, done: (Result<T>) -> Unit) {
            val app = context.applicationContext
            queue.execute {
                val result = runCatching { Notebook(app).use(job) }
                main.post { done(result) }
            }
        }
    }
}
