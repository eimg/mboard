package org.eimg.mboard.translation

import android.content.Context
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.common.MlKit
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.common.model.RemoteModelManager
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.TranslateRemoteModel
import com.google.mlkit.nl.translate.TranslatorOptions
import com.google.mlkit.nl.translate.Translation as GoogleTranslation
import org.eimg.mboard.engine.isMyanmarWord
import java.util.Locale
import java.util.concurrent.TimeUnit

/** One end is Burmese unless [from] names another source, as in Thai to English.
 * For an incoming translation the picker corrects the source. */
internal data class Direction(val incoming: Boolean, val language: String = "en", val from: String? = null) {
    /** Resolve an automatic foreign source on the translation worker before looking up packs. */
    fun resolveSource(detect: () -> String): Direction {
        if (from != AUTOMATIC) return this
        return copy(from = detect().takeUnless { it == "my" })
    }

    val packs get() = listOfNotNull(from, language).filter { it != "en" && it != "my" }
    val extra get() = packs.isNotEmpty()
    val usesModel get() = from == null
    val systemVoice get() = language.takeIf { !incoming && it != "my" }
    val name get() = Languages.name(language)
    val label get() = when {
        language == "my" -> "မြန်မာ"
        incoming -> "$name → မြန်မာ"
        else -> "မြန်မာ → $name"
    }
    val savedCode get() = if (!incoming) language else if (extra) "$language>my" else "my"

    fun translate(text: String, base: (String, Boolean) -> Translation,
                  bridge: (String, String, String) -> Translation): Translation {
        if (language == "my") return Translation(text, false, false)
        if (from != null) {
            val english = if (from == "en") Translation(text, false, false) else bridge(text, from, "en")
            if (language == "en") return english
            val result = bridge(english.text, "en", language)
            return result.copy(uncertain = result.uncertain || english.uncertain)
        }
        if (!extra) return base(text, incoming)
        if (incoming) {
            val english = bridge(text, language, "en")
            val result = base(english.text, true)
            return result.copy(uncertain = result.uncertain || english.uncertain)
        }
        val english = base(text, false)
        val translated = bridge(english.text, "en", language)
        return english.copy(text = translated.text, uncertain = english.uncertain || translated.uncertain)
    }

    companion object {
        const val AUTOMATIC = "und"

        fun saved(code: String): Direction = when {
            code == "my" -> Direction(true)
            code.endsWith(">my") -> Direction(true, code.substringBefore('>'))
            else -> Direction(false, code)
        }
    }
}

internal object Languages {
    private const val MANAGED = "translationPacksRequested"
    private const val LAST = "lastTranslationTarget"
    private const val NOTE_LAST = "lastNoteTranslationTarget"
    private var initialized = false

    // Avoid SDK initialization on unrelated keyboard, speech and launcher starts.
    @Synchronized internal fun initialize(context: Context) {
        if (!initialized) {
            MlKit.initialize(context.applicationContext)
            initialized = true
        }
    }

    fun name(code: String): String = when (code) {
        "my" -> "မြန်မာ"
        "zh-Hans" -> "Simplified Chinese"
        "zh-Hant" -> "Traditional Chinese"
        else -> Locale.forLanguageTag(code).getDisplayLanguage(Locale.ENGLISH)
    }

    fun title(code: String): String {
        val locale = Locale.forLanguageTag(code)
        val native = locale.getDisplayLanguage(locale)
        return if (code == "my" || native.equals(name(code), true)) name(code) else "${name(code)} · $native"
    }

    val choices by lazy {
        val primary = listOf("en", "ja", "th", "ko", "zh")
        primary + (TranslateLanguage.getAllLanguages() - primary.toSet()).sortedBy(::name)
    }

    fun preferred(context: Context, note: Boolean = false): Direction {
        val code = context.getSharedPreferences("keyboard", Context.MODE_PRIVATE)
            .getString(if (note) NOTE_LAST else LAST, "en")
        return Direction(false, code?.takeIf { it in choices } ?: "en")
    }

    fun remember(context: Context, direction: Direction, note: Boolean = false) {
        if (!direction.incoming) context.getSharedPreferences("keyboard", Context.MODE_PRIVATE)
            .edit().putString(if (note) NOTE_LAST else LAST, direction.language).apply()
    }

    /** Called only for an explicit translation, on the translation worker. */
    fun detect(context: Context, source: String): Direction {
        if (source.none { it.isLetter() } || source.any { it.isMyanmarWord() } && !Passage.toBurmese(source))
            return Direction(true, "my")
        initialize(context)
        val code = LanguageIdentification.getClient().use {
            Tasks.await(it.identifyLanguage(source), 10, TimeUnit.SECONDS)
        }
        return Direction(true, if (code == "my") code else TranslateLanguage.fromLanguageTag(code) ?: "en")
    }

    private fun manager(context: Context): RemoteModelManager {
        initialize(context)
        return RemoteModelManager.getInstance()
    }
    private fun model(code: String) = TranslateRemoteModel.Builder(code).build()

    fun installed(context: Context, code: String) =
        Tasks.await(manager(context).isModelDownloaded(model(code)), 15, TimeUnit.SECONDS)

    fun hasManagedPacks(context: Context) = context.getSharedPreferences("keyboard", Context.MODE_PRIVATE)
        .getBoolean(MANAGED, false)

    fun list(context: Context, done: (Set<String>?) -> Unit) {
        val app = context.applicationContext
        manager(app).getDownloadedModels(TranslateRemoteModel::class.java).addOnCompleteListener {
            val codes = if (it.isSuccessful) it.result.map { pack -> pack.language }.toSet() else null
            if (!codes.isNullOrEmpty() && !hasManagedPacks(app))
                app.getSharedPreferences("keyboard", Context.MODE_PRIVATE).edit().putBoolean(MANAGED, true).apply()
            done(codes)
        }
    }

    /** Only called from a confirmed user action. The SDK owns the transfer. */
    fun change(context: Context, code: String, remove: Boolean, done: (Boolean) -> Unit) {
        require(code != "en" && code in choices)
        // Keep packs removable even when the user removes the English model first.
        if (!remove) context.getSharedPreferences("keyboard", Context.MODE_PRIVATE)
            .edit().putBoolean(MANAGED, true).apply()
        val manager = manager(context)
        val task = if (remove) manager.deleteDownloadedModel(model(code))
            else manager.download(model(code), DownloadConditions.Builder().build())
        task.addOnCompleteListener { done(it.isSuccessful) }
    }

    fun translate(context: Context, text: String, from: String, to: String,
                  progress: (Int, Int) -> Unit): Translation {
        initialize(context)
        val options = TranslatorOptions.Builder().setSourceLanguage(from).setTargetLanguage(to).build()
        return GoogleTranslation.getClient(options).use { translator ->
            LanguagePass.translate(text, progress, toEnglish = to == "en") { part ->
                Tasks.await(translator.translate(part), 60, TimeUnit.SECONDS)
            }
        }
    }
}
