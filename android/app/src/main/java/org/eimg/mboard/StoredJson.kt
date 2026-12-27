package org.eimg.mboard

import org.json.JSONTokener

// JSONArray(String) and JSONObject(String) silently ignore a second document.
// Never trust a prefix when reopening local records for editing or playback.
internal inline fun <reified T : Any> readStoredJson(text: String): T {
    val input = JSONTokener(text.trimEnd(' ', '\t', '\r', '\n'))
    val value = input.nextValue()
    require(value is T && !input.more())
    return value
}
