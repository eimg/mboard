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
