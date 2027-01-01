package org.eimg.mboard.editor

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.FileInputStream
import java.nio.channels.FileChannel
import java.util.concurrent.Executors
import org.eimg.mboard.engine.*
import org.eimg.mboard.ui.Prefs
import org.eimg.mboard.readStoredJson
import org.json.JSONArray

/** One process, one ordered worker. Dictionary construction and storage stay off the IME thread. */
internal object WordStore {
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var memory = History()
    private var loadedFile: java.io.File? = null
    private var unreadable = false
    private var emojiSuggestions: EmojiSuggestions? = null
    private val emojiPaint by lazy { android.graphics.Paint().apply { textSize = 32f } }
    private var dictionary: Lexicon? = null
    private var regionalList: Pair<RegionalLanguage, RegionalWordList>? = null
    private fun file(context: Context) = AtomicFile(context.noBackupFilesDir.resolve("personal-words"))
    private fun day() = System.currentTimeMillis() / 86400000L

    private fun history(context: Context): History {
        val store = file(context)
        if (store.baseFile != loadedFile) {
            // A new application storage root must never inherit another profile.
            memory = History()
            unreadable = false
            try {
                store.openRead().use { memory.load(DataInputStream(it)) }
            } catch (_: Exception) {
                // Never overwrite an unreadable profile with a new word.
                unreadable = store.baseFile.exists() || store.baseFile.resolveSibling("personal-words.bak").exists()
            }
            loadedFile = store.baseFile
        }
        return memory
    }

    private fun persist(context: Context, words: History = memory, verify: Boolean = false): Boolean {
        val output = file(context)
        val stream = try { output.startWrite() } catch (_: Exception) { return false }
        val data = ByteArrayOutputStream()
        try {
            words.save(DataOutputStream(data))
            data.writeTo(stream)
            output.finishWrite(stream)
        } catch (_: Exception) {
            output.failWrite(stream)
            return false
        }
        // AtomicFile can log a failed rename without throwing. Confirm explicit
        // deletions before retiring the original list and its retry actions.
        return !verify || runCatching { output.readFully().contentEquals(data.toByteArray()) }.getOrDefault(false)
    }

    // The keyboard can still use intact pairs in a damaged list. An editor
    // must account for the entire stored list before replacing it.
    private fun readShortcuts(prefs: Prefs, requireAll: Boolean): List<Shortcut>? = runCatching {
        val text = requireNotNull(prefs.data.getString("shortcuts", "[]"))
        val list = if (requireAll) readStoredJson<JSONArray>(text) else JSONArray(text)
        if (requireAll) require(list.length() <= 128)
        (0 until list.length().coerceAtMost(128)).mapNotNull { i ->
            val entry = list.optJSONArray(i)
            val key = entry?.opt(0) as? String
            val value = entry?.opt(1) as? String
            val pair = if (key != null && value != null && entry.length() == 2)
                Shortcut(key, value).takeIf { it.valid() } else null
            if (requireAll) requireNotNull(pair)
            pair
        }
    }.getOrNull()

    fun shortcuts(prefs: Prefs) = readShortcuts(prefs, requireAll = false).orEmpty()

    @Synchronized
    fun saveShortcuts(prefs: Prefs, entries: List<Shortcut>, before: List<Shortcut>? = null): Boolean {
        if (entries.size > 128 || entries.any { !it.valid() }) return false
        val stored = readShortcuts(prefs, requireAll = true) ?: return false
        if (before != null && (before.size != stored.size || stored.indices.any {
                before[it].key != stored[it].key || before[it].value != stored[it].value
            })) return false
        val data = JSONArray()
        entries.forEach { data.put(JSONArray().put(it.key).put(it.value)) }
        prefs.data.edit().putString("shortcuts", data.toString()).apply()
        return true
    }

    fun edit(context: Context, forget: String? = null, clear: Boolean = false,
        show: (List<String>, Boolean) -> Unit) {
        val app = context.applicationContext
        executor.execute {
            val words = history(app)
            val success = when {
                clear -> {
                    val store = file(app)
                    store.delete()
                    val base = store.baseFile
                    val deleted = !base.exists() && !base.resolveSibling(base.name + ".bak").exists() &&
                        !base.resolveSibling(base.name + ".new").exists()
                    if (deleted) {
                        words.clear()
                        unreadable = false
                    }
                    val addressesCleared = Prefs(app).data.edit().remove(Addresses.KEY).commit()
                    deleted && addressesCleared
                }
                unreadable -> false
                forget != null -> {
                    val changed = words.copy().apply { forget(forget) }
                    persist(app, changed, verify = true).also { if (it) memory = changed }
                }
                else -> true
            }
            val result = memory.names
            main.post { show(result, success) }
        }
    }

    fun record(context: Context, word: String, previous: String?, typed: Boolean, explicit: Boolean,
        regional: RegionalLanguage? = null, earlier: String? = null, joined: Boolean = false) {
        val app = context.applicationContext
        executor.execute {
            if (Prefs(app).learn) {
                fun eligible(token: String): Boolean {
                    if (token.firstOrNull()?.isMyanmarWord() != true) return true
                    return lexicon(app).knownBurmese(token)
                }
                val prior = previous?.takeIf(::eligible)
                val words = history(app)
                if (unreadable) return@execute
                val beforePrior = earlier?.takeIf(::eligible)
                if (regional == null && word.firstOrNull()?.isMyanmarWord() == true) {
                    if (!lexicon(app).learnBurmese(words, word, prior, day(), typed, beforePrior, joined)) return@execute
                } else {
                    words.learn(word, prior, day(), typed, explicit, regional, beforePrior, joined)
                }
                persist(app)
            }
        }
    }

    private fun prefixTable(app: Context): PrefixTable? = try {
        app.assets.openFd("language/PrefixPredictions.mbp").use { asset ->
            FileInputStream(asset.fileDescriptor).use { input ->
                PrefixTable(input.channel.map(FileChannel.MapMode.READ_ONLY, asset.startOffset, asset.length))
            }
        }
    } catch (_: java.io.IOException) {
        null // Missing or compressed asset. Keep ordinary completions available.
    }

    private fun lexicon(app: Context) = dictionary ?: Lexicon(prefixTable(app)) { name ->
        app.assets.open("language/$name").bufferedReader().use { it.readLines() }
    }.also { dictionary = it }

    fun lookup(context: Context, at: Window, my: Boolean, shift: Shift, saved: List<Shortcut>,
        deferred: Boolean, allowHistory: Boolean, offerEmoji: Boolean, regional: RegionalLanguage? = null, owned: WordContext? = null, valid: () -> Boolean, show: (List<Candidate>) -> Unit) {
        val app = context.applicationContext
        executor.execute {
            if (!valid()) return@execute
            val prefs = Prefs(app)
            val results = try {
                val direct = Lexicon.direct(at, my, saved)
                if (direct != null && (direct.isNotEmpty() || owned == null)) direct
                else if (regional?.hasDictionary == false) emptyList()
                else if (regional != null) {
                    val words = regionalList?.takeIf { it.first == regional }?.second ?:
                        app.assets.open("language/${regional.code}.txt").bufferedReader().use {
                            RegionalWordList(it.readLines())
                        }.also { regionalList = regional to it }
                    val ranking = if (allowHistory && prefs.learn) history(app) else History()
                    words.matches(at, ranking, regional, day())
                } else {
                    val lexicon = lexicon(app)
                    val ranking = if (allowHistory && prefs.learn) history(app) else History()
                    lexicon.lookup(at, my, shift, ranking, day(), saved, deferred, owned)
                }
            } catch (_: Exception) { emptyList() }
            val ranked = if (offerEmoji && at.atEnd && valid() && prefs.emojiSuggestions &&
                results.none { it.kind == Offer.CALC || it.kind == Offer.SHORTCUT }) {
                try {
                    val index = emojiSuggestions ?: app.assets.open("language/EmojiSuggestions.tsv").bufferedReader().use {
                        EmojiSuggestions(it.readLines())
                    }.also { emojiSuggestions = it }
                    val glyph = index.match(at, my)
                    if (glyph != null && supportsEmoji(glyph, emojiPaint::hasGlyph)) index.adding(glyph, results, at)
                    else results
                } catch (_: java.io.IOException) { results }
            } else results
            main.post { if (valid() && prefs.suggest) show(ranked) }
        }
    }
}
