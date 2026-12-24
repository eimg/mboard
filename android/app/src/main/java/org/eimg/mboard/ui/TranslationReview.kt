package org.eimg.mboard.ui

import android.content.Context
import org.eimg.mboard.translation.*

internal fun interface Translator {
    fun request(context: Context, text: String, direction: Direction?, report: (Status) -> Unit): TranslationJob
}

internal fun reviewTranslator(): Translator {
    val pass = EnglishPass()
    return Translator { context, source, direction, report ->
        Offline.translate(context, source, direction, pass, report)
    }
}

/** Only draft reviews receive an editor action. A reader owns just the copied text. */
internal class TranslationReview(
    private val panel: TranslationPanel, private val source: String,
    private val setup: () -> Unit, private val apply: ((Int, String) -> Unit)? = null,
    private val translator: Translator = reviewTranslator(),
    private val canReplace: Boolean = true,
    private val speak: ((String) -> Unit)? = null
) {
    private val clipboard = apply == null
    private val original = source.takeIf { clipboard }
    private var generation = 0
    private var job: TranslationJob? = null
    private var previewOnly = false
    private val ctx get() = panel.context
    private var direction: Direction? = when {
        clipboard -> null
        Passage.toBurmese(source) -> Direction(true)
        else -> Languages.preferred(ctx)
    }

    fun dispose() {
        generation++
        job?.cancel()
        panel.stopSpeech()
        job = null
    }

    // Retry and Back can restart an unfinished preview without selecting a new target.
    private fun select(route: Direction, preview: Boolean = false) {
        direction = route
        previewOnly = preview
        begin()
    }

    fun begin() {
        dispose()
        val token = generation
        panel.reset()
        panel.heading.text = if (clipboard) "Read in Burmese" else ctx.getString(org.eimg.mboard.R.string.translate_title)
        if (direction != null) languageHeader(token)
        panel.pending("ဘာသာပြန်နေသည်…", original)
        job = translator.request(ctx, source, direction) { result ->
            if (token != generation) return@request
            when (result) {
                is Status.Reading -> panel.pending(
                    if (result.message == "Preparing translation…") "ဘာသာပြန်နေသည်…" else result.message, original)
                is Status.Failure -> {
                    panel.notice(result.message, original)
                    val missing = result.missing
                    when {
                        result.setup -> panel.button("Set up in MBoard", true) {
                            if (token == generation) setup()
                        }
                        missing != null -> {
                            direction = missing
                            languageHeader(token)
                            panel.notice(packPrompt(missing), original)
                            packAlternative(token, missing)
                            panel.button("Download", true) {
                                if (token == generation) install(missing)
                            }
                        }
                        else -> {
                            languageHeader(token)
                            result.failedPack?.let { packAlternative(token, it) }
                            panel.button("Try again", true) { if (token == generation) begin() }
                        }
                    }
                }
                is Status.Result -> {
                    result.direction?.let { direction = it }
                    if (!previewOnly && !clipboard) direction?.let { Languages.remember(ctx, it) }
                    show(result.review, token)
                }
            }
        }
    }

    private fun languageName(current: Direction?) = when {
        current == null -> "Choose language"
        clipboard || !current.incoming -> current.name
        else -> current.label
    }

    private fun languageHeader(token: Int, preview: Translation? = null) {
        panel.heading.apply {
            val current = direction
            val name = languageName(current)
            text = ctx.getString(org.eimg.mboard.R.string.translation_language, name)
            contentDescription = (if (clipboard || current?.incoming == true) "Translate from " else "Translate to ") + name
            background = ctx.ripple(0, 24)
            setOnClickListener {
                if (token == generation) {
                    panel.tapFeedback()
                    choose(preview)
                }
            }
        }
    }

    private fun choose(preview: Translation? = null) {
        dispose()
        val token = generation
        val current = direction ?: Direction(true)
        panel.heading.text = if (current.incoming) "Translate from" else "Translate to"
        panel.reset()
        fun back() {
            if (token != generation) return
            if (preview == null) return begin()
            dispose()
            panel.reset()
            show(preview, generation)
        }
        val choices = if (clipboard) listOf("my") + Languages.choices else Languages.choices
        for (code in choices) {
            val mark = if (code == current.language) "✓  " else ""
            panel.body.item(ctx.settingRow(mark + Languages.title(code)) {
                if (token != generation) return@settingRow
                panel.tapFeedback()
                if (code == current.language && direction != null) back()
                else select(current.copy(language = code))
            }, 0)
        }
        panel.button("Back") { back() }
        if (!clipboard) panel.button("Switch direction") {
            if (token == generation) select(Direction(!current.incoming))
        }
    }

    private fun packAlternative(token: Int, route: Direction) {
        if (clipboard || route.incoming) {
            panel.button("Choose language") { if (token == generation) choose() }
        } else {
            panel.button(ctx.getString(org.eimg.mboard.R.string.show_english)) {
                if (token == generation) select(Direction(false), preview = true)
            }
        }
    }

    private fun install(missing: Direction) {
        dispose()
        val token = generation
        panel.reset()
        languageHeader(token)
        panel.pending("Downloading ${missing.name}…", original)
        Languages.change(ctx, missing.language, false) { ok ->
            if (token != generation) return@change
            if (ok) begin() else {
                panel.notice("Could not install ${missing.name}. Check the connection and available storage.", original)
                packAlternative(token, missing)
                panel.button("Try again", true) { if (token == generation) install(missing) }
            }
        }
    }

    private fun show(result: Translation, token: Int) {
        languageHeader(token, result)
        panel.result(result, clipboard, source.takeUnless { clipboard && direction?.language == "my" },
            direction?.extra == true) {
            token == generation && ctx.copyPrivate(result.text)
        }
        if (clipboard && speak != null && result.text.any { it in 'က'..'ဪ' }) {
            panel.button("အသံထွက်ဖတ်ပြပါ", true) { if (token == generation) speak.invoke(result.text) }
        }
        val edit = apply ?: return
        panel.offerSpeech(result.text, direction?.systemVoice)
        fun use(before: Int, value: String) {
            if (token != generation) return
            dispose()
            if (before > 0) {
                val pending = generation
                panel.replacing(languageName(direction)) {
                    pending == generation && ctx.copyPrivate(result.text)
                }
            } else {
                panel.reset()
                panel.heading.setText(org.eimg.mboard.R.string.translate_title)
            }
            edit(before, value)
        }
        val replaceable = canReplace && result.text != source
        panel.draftActions(replaceable,
            replace = { if (replaceable) use(source.length, result.text) },
            append = { use(0, "\n\n" + result.text) })
    }
}
