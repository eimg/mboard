package org.eimg.mboard.editor

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.util.concurrent.Executors
import org.eimg.mboard.engine.*
import org.eimg.mboard.ui.Prefs
import org.json.JSONArray

/** One process, one ordered worker. Dictionary construction and storage stay off the IME thread. */
internal object WordStore {
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var memory = History()
    private var loaded = false
    private var dictionary: Lexicon? = null
    private var regionalList: Pair<RegionalLanguage, RegionalWordList>? = null
    private fun file(context: Context) = AtomicFile(context.noBackupFilesDir.resolve("personal-words"))
    private fun day() = System.currentTimeMillis() / 86400000L

    private fun history(context: Context): History {
        if (!loaded) {
            runCatching { file(context).openRead().use { memory.load(DataInputStream(it)) } }
            loaded = true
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

    fun shortcuts(prefs: Prefs): List<Shortcut> = runCatching {
        val list = JSONArray(prefs.data.getString("shortcuts", "[]"))
        List(list.length().coerceAtMost(128)) {
            val entry = list.getJSONArray(it)
            Shortcut(entry.getString(0), entry.getString(1))
        }.filter { it.valid() }
    }.getOrDefault(emptyList())

    fun saveShortcuts(prefs: Prefs, entries: List<Shortcut>) {
        val data = JSONArray()
        entries.filter { it.valid() }.take(128).forEach { data.put(JSONArray().put(it.key).put(it.value)) }
        prefs.data.edit().putString("shortcuts", data.toString()).apply()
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
                    if (deleted) words.clear()
                    deleted
                }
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
        regional: RegionalLanguage? = null) {
        val app = context.applicationContext
        executor.execute {
            if (Prefs(app).learn) {
                // Limit Myanmar association keys to known phrases, never personal passages.
                val contextWord = previous?.takeIf {
                    it.all(Char::isLatinLetter) || dictionary?.common?.contains(it) == true
                }
                history(app).learn(word, contextWord, day(), typed, explicit, regional)
                persist(app)
            }
        }
    }

    fun lookup(context: Context, at: Window, my: Boolean, shift: Shift, saved: List<Shortcut>,
        deferred: Boolean, allowHistory: Boolean, regional: RegionalLanguage? = null, valid: () -> Boolean, show: (List<Candidate>) -> Unit) {
        val app = context.applicationContext
        executor.execute {
            if (!valid()) return@execute
            val prefs = Prefs(app)
            val results = try {
                val direct = Lexicon.direct(at, my, saved)
                if (direct != null) direct
                else if (regional?.hasDictionary == false) emptyList()
                else if (regional != null) {
                    val words = regionalList?.takeIf { it.first == regional }?.second ?:
                        app.assets.open("language/${regional.code}.txt").bufferedReader().use {
                            RegionalWordList(it.readLines())
                        }.also { regionalList = regional to it }
                    val ranking = if (allowHistory && prefs.learn) history(app) else History()
                    words.matches(at, ranking, regional, day())
                } else {
                    val lexicon = dictionary ?: Lexicon { name ->
                        app.assets.open("language/$name").bufferedReader().use { it.readLines() }
                    }.also { dictionary = it }
                    val ranking = if (allowHistory && prefs.learn) history(app) else History()
                    lexicon.lookup(at, my, shift, ranking, day(), saved, deferred)
                }
            } catch (_: Exception) { emptyList() }
            main.post { if (valid() && prefs.suggest) show(results) }
        }
    }
}
