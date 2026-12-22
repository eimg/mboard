package org.eimg.mboard.speech

import android.content.Context
import org.eimg.mboard.translation.ModelPack
import org.eimg.mboard.translation.ModelTransfer
import org.json.JSONArray
import java.io.File
import java.security.MessageDigest
import java.util.zip.ZipFile

internal enum class ReadingVoice(val id: String, val title: String, val female: Boolean = false) {
    HTET_MYAT("htet-myat", "Htet Myat"), SHOON("shoon", "Shoon", true),
    THAZIN("thazin", "Thazin", true), KO_BANYAR("ko-banyar", "Ko Banyar");

    val gender get() = if (female) "အမျိုးသမီးအသံ" else "အမျိုးသားအသံ"
}

/** App-private storage. Only complete, verified directories are visible to the keyboard. */
internal class ReadingVoices(context: Context) {
    private val app = context.applicationContext
    private val prefs = app.getSharedPreferences("keyboard", Context.MODE_PRIVATE)
    private val root = File(context.filesDir, VERSION)
    private val packs = context.assets.open("voices/catalog.json").bufferedReader().use { input ->
        val catalog = JSONArray(input.readText())
        List(catalog.length()) { index ->
            val info = catalog.getJSONObject(index)
            val voice = ReadingVoice.entries.first { it.id == info.getString("id") }
            val files = info.getJSONArray("files")
            val sizes = (0 until files.length()).associate {
                val part = files.getJSONObject(it)
                part.getString("name") to part.getLong("size")
            }
            val zip = ModelPack.Part("nara-${voice.id}-mixed.zip", info.getLong("bytes"), info.getString("sha256"))
            voice to VoicePack(zip, sizes, File(root, voice.id), File(root, zip.name))
        }.toMap()
    }
    fun pack(voice: ReadingVoice) = packs.getValue(voice)
    fun installed() = ReadingVoice.entries.filter { pack(it).ready() }

    val selected: ReadingVoice? get() {
        val id = prefs.getString(KEY, null)
        val preferred = ReadingVoice.entries.firstOrNull { it.id == id }
        return preferred?.takeIf { pack(it).ready() } ?: ReadingVoice.entries.firstOrNull { pack(it).ready() }
    }

    val showUpgradeNotice get() = prefs.getBoolean(NOTICE, false) && selected == null

    fun select(voice: ReadingVoice) {
        if (!pack(voice).ready()) return
        if (voice != selected) BurmeseVoice.releaseWarmVoice()
        prefs.edit().putString(KEY, voice.id).putBoolean(NOTICE, false).apply()
    }

    // An older install may have packs but no explicit choice, or point at the
    // former bundled voice. Keep its current fallback when another pack arrives.
    fun pinSelection() {
        val current = selected
        if (prefs.getString(KEY, null) != current?.id) {
            prefs.edit().putString(KEY, current?.id).apply()
        }
    }

    // Record the first completed choice. Subsequent downloads must not change it.
    fun didInstall(voice: ReadingVoice) {
        if (!pack(voice).ready()) return
        val prior = prefs.getString(KEY, null)
        val preferred = ReadingVoice.entries.firstOrNull { it.id == prior && pack(it).ready() }
        select(preferred ?: voice)
        app.savedAudio.refresh()
    }

    fun remove(voice: ReadingVoice) {
        val wasSelected = voice == selected
        check(pack(voice).folder.deleteRecursively())
        if (wasSelected) prefs.edit().putString(KEY, selected?.id).apply()
        BurmeseVoice.releaseWarmVoice()
        app.savedAudio.refresh()
    }

    companion object {
        private const val NOTICE = "readingVoiceUpgradeNotice"

        // Snapshot once, before a later app update can make a fresh install look like an upgrade.
        fun recordUpgrade(context: Context) {
            val prefs = context.getSharedPreferences("keyboard", Context.MODE_PRIVATE)
            if (prefs.contains(NOTICE)) return
            val info = context.packageManager.getPackageInfo(context.packageName, 0)
            val upgraded = info.firstInstallTime < info.lastUpdateTime
            val current = if (upgraded) ReadingVoices(context).selected else null
            prefs.edit().putBoolean(NOTICE, upgraded && current == null)
                .putString(KEY, current?.id).apply()
        }

        const val KEY = "readingVoice"
        const val VERSION = "voices-v1"
        const val RELEASES = "https://github.com/eimg/mboard/releases/"
        const val ORIGINAL = "https://huggingface.co/YeeNyunn/nara-mini-v1"
    }
}

internal class VoicePack(val zip: ModelPack.Part, val sizes: Map<String, Long>, val folder: File, val partial: File) {
    private val staging = File(folder.parentFile, folder.name + ".tmp")
    fun ready() = sizes.all { (name, size) -> File(folder, name).let { it.isFile && it.length() == size } }

    // After process death only the ZIP can be resumed. An interrupted
    // extraction has to start over from verified bytes.
    fun recover() {
        staging.deleteRecursively()
        if (partial.exists() && ready()) partial.delete()
    }

    fun discardDownload() = staging.deleteRecursively() && (!partial.exists() || partial.delete())

    fun download(work: ModelPack.Work, transfer: ModelTransfer = ModelTransfer()) {
        val root = requireNotNull(folder.parentFile)
        // Two different voices may start their first download concurrently.
        check(root.mkdirs() || root.isDirectory)
        recover()
        if (ready()) return
        if (partial.length() > zip.bytes) check(partial.delete())
        transfer.fetch(zip, partial, work, ReadingVoices.RELEASES + "download/" + ReadingVoices.VERSION + "/")
        val hash = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(131072)
        partial.inputStream().use { source ->
            while (true) {
                work.check()
                val n = source.read(buffer)
                if (n < 0) break
                hash.update(buffer, 0, n)
            }
        }
        if (partial.length() != zip.bytes || hash.digest().joinToString("") { "%02x".format(it) } != zip.hash) {
            partial.delete()
            throw ModelTransfer.InvalidModel()
        }
        // Paths and expansion limits come only from the signed app catalog.
        check(staging.mkdir())
        try {
            ZipFile(partial).use { source ->
                for ((name, size) in sizes) {
                    val entry = requireNotNull(source.getEntry(name))
                    require(entry.size == size)
                    source.getInputStream(entry).use { input ->
                        File(staging, name).outputStream().use { out ->
                            var written = 0L
                            while (true) {
                                work.check()
                                val n = input.read(buffer)
                                if (n < 0) break
                                written += n
                                require(written <= size)
                                out.write(buffer, 0, n)
                            }
                            require(written == size)
                            out.fd.sync()
                        }
                    }
                }
            }
            work.check()
            if (!ready()) check(folder.deleteRecursively() && staging.renameTo(folder))
            partial.delete()
        } finally { staging.deleteRecursively() }
    }
}
