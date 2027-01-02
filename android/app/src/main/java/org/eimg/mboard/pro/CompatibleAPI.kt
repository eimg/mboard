package org.eimg.mboard.pro

import android.content.Context
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.URI
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.text.Normalizer
import java.util.UUID
import javax.net.ssl.HttpsURLConnection

/** Direct HTTPS only. Never submit a custom URL or credential to the MBoard worker. */
internal class CompatibleAPI(
    context: Context,
    private val profile: JSONObject,
    private val current: () -> Unit = {},
    private val track: (HttpsURLConnection?) -> Unit = {},
    private val open: (String) -> HttpsURLConnection = { URI(it).toURL().openConnection() as HttpsURLConnection }
) {
    enum class Check { UNTESTED, VERIFIED, INCOMPATIBLE }

    companion object {
        const val NAME = "OpenAI Compatible"
        const val OFFLINE = "Offline (On Device)"
        const val SAMPLE = "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။"
        private val speech = Regex("(?i)(^|[/_.:-])(whisper|transcribe|transcription|asr|stt)([/_.:-]|$)")
        private val specialist = Regex("(?i)(^|[/_.:-])(embeddings?|rerank|tts|image|realtime|moderation)([/_.:-]|$)")
        private val valid = Regex("[a-zA-Z0-9][a-zA-Z0-9._/:+-]{0,255}")
        private val nonWords = Regex("[^\\p{L}\\p{M}\\p{N}]")
        private val word = Regex("[\\p{L}\\p{M}\\p{N}]")
        private val incompatible = setOf("unsupported_model", "model_not_supported", "unsupported_model_for_endpoint",
            "model_not_supported_for_endpoint", "unsupported_endpoint")
        // Only this read-only lookup table survives a request. Never cache the final user message.
        @Volatile private var promptIndex: JSONObject? = null

        fun endpoint(value: String): String? {
            val url = value.trim().trimEnd('/')
            if (url.length > 1024 || !url.matches(Regex("https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~-]+)*"))) return null
            val uri = runCatching { URI(url) }.getOrNull() ?: return null
            if (uri.host.isNullOrEmpty() || (uri.port != -1 && uri.port !in 1..65535) ||
                uri.path.split('/').any { it == "." || it == ".." }) return null
            return url
        }
    }

    private val assets = context.assets
    private val prefs = context.getSharedPreferences("compatibleChecks", Context.MODE_PRIVATE)
    private val base = profile.optString("baseURL")
    private val key = profile.optString("key")
    private val voice = profile.optString("voice")
    private val writing = profile.optString("writing")

    private fun marker(audio: Boolean): String {
        val fields = listOf(NAME, base, key, if (audio) "voice" else "text", if (audio) voice else writing)
        val hash = MessageDigest.getInstance("SHA-256").digest(fields.joinToString("\u0000").toByteArray())
        return Base64.encodeToString(hash, Base64.NO_WRAP)
    }

    fun state(audio: Boolean) = when (runCatching { prefs.getString(marker(audio), null) }.getOrNull()) {
        Check.VERIFIED.name -> Check.VERIFIED
        Check.INCOMPATIBLE.name -> Check.INCOMPATIBLE
        else -> Check.UNTESTED
    }

    private fun mark(audio: Boolean, value: Check) {
        current()
        if (state(audio) != value) prefs.edit().putString(marker(audio), value.name).apply()
    }

    fun validID(id: String) = valid.matches(id) && !id.contains(key)

    fun validCredentials() = profile.opt("provider") == NAME && profile.opt("providerPolicy") == true &&
        endpoint(base) == base && key.length in 1..512 && !base.contains(key) && key.all { it.code in 33..126 }

    fun verifiedModels() = validCredentials() && validID(writing) && state(false) == Check.VERIFIED &&
        (voice == OFFLINE || (validID(voice) && state(true) == Check.VERIFIED))

    private fun request(path: String, audio: Boolean? = null, body: ByteArray? = null,
                        type: String = "application/json"): JSONObject {
        if (!validCredentials()) throw ProError(400, ProProblem.CREDENTIAL)
        current()
        val http = open(base + path)
        track(http)
        try {
            http.instanceFollowRedirects = false
            http.useCaches = false
            http.connectTimeout = 12000
            http.readTimeout = if (body == null) 15000 else 60000
            http.setRequestProperty("Authorization", "Bearer $key")
            current()
            if (body != null) {
                http.requestMethod = "POST"
                http.doOutput = true
                http.setFixedLengthStreamingMode(body.size)
                http.setRequestProperty("Content-Type", type)
                http.outputStream.use { current(); it.write(body) }
            }
            val code = http.responseCode
            current()
            when (code) {
                401 -> throw ProError(424, ProProblem.REJECTED_KEY)
                403 -> throw ProError(424, ProProblem.PROVIDER_ACCESS)
                402 -> throw ProError(402, ProProblem.PROVIDER_QUOTA)
                200, 400, 404, 405, 422, 429 -> Unit
                else -> throw ProError(503)
            }
            val limit = if (audio == null) 4_194_304 else 524_288
            val stream = if (code == 200) http.inputStream else http.errorStream
            val data = stream?.use {
                val bytes = ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    current()
                    val count = it.read(buffer)
                    if (count < 0) break
                    if (bytes.size() + count > limit) throw ProError(503)
                    bytes.write(buffer, 0, count)
                }
                runCatching { JSONObject(bytes.toString("UTF-8")) }.getOrNull()
            }
            current()
            if (code == 200) return data ?: throw ProError(503)
            val error = data?.optJSONObject("error")
            if (code == 429) {
                if (error?.opt("code") == "insufficient_quota" || error?.opt("type") == "insufficient_quota")
                    throw ProError(402, ProProblem.PROVIDER_QUOTA)
                throw ProError(429, ProProblem.PROVIDER_BUSY)
            }
            if (audio == null) throw ProError(406, ProProblem.CATALOG)
            if (error?.optString("code") in incompatible) {
                mark(audio, Check.INCOMPATIBLE)
                if (audio) throw ProError(406, ProProblem.INCOMPATIBLE_VOICE)
            }
            throw ProError(406, if (audio) ProProblem.VOICE_REQUEST else ProProblem.TEXT_REQUEST)
        } finally {
            body?.fill(0)
            track(null)
            http.disconnect()
        }
    }

    fun catalog(status: Boolean = false): JSONObject {
        val result = JSONObject().put("quota", JSONObject()).put("provider", NAME)
        if (status && profile.opt("manualModels") == true) {
            current()
            if (!verifiedModels()) throw ProError(406, ProProblem.MODEL_UNAVAILABLE)
            return result.put("asr", voice).put("model", writing)
        }
        val rows = request("/models").optJSONArray("data") ?: throw ProError(406, ProProblem.CATALOG)
        val voices = linkedSetOf<String>()
        val texts = linkedSetOf<String>()
        val others = linkedSetOf<String>()
        for (index in 0 until rows.length()) {
            val row = rows.optJSONObject(index) ?: continue
            val id = row.opt("id") as? String ?: continue
            if (!validID(id)) continue
            val outputs = row.optJSONArray("output_modalities")
            val mode = row.optJSONObject("model_info")?.optString("mode") ?: row.optString("mode")
            val transcribes = outputs != null && (0 until outputs.length()).any {
                outputs.optString(it) == "transcription" || outputs.optJSONObject(it)?.optString("type") == "transcription"
            }
            val endpoints = row.optJSONArray("supported_endpoints")
            val hasRoute = endpoints != null && (0 until endpoints.length()).any {
                endpoints.optString(it) in listOf("/v1/audio/transcriptions", "/audio/transcriptions")
            }
            if (mode == "audio_transcription" || transcribes || hasRoute || speech.containsMatchIn(id)) voices.add(id)
            else if (specialist.containsMatchIn(id)) others.add(id)
            else texts.add(id)
        }
        if (voices.isEmpty() && texts.isEmpty() && others.isEmpty()) throw ProError(406, ProProblem.NO_MODELS)
        val options = JSONObject().put("provider", NAME)
            .put("voices", JSONArray(voices + OFFLINE + texts + others)).put("writings", JSONArray(texts + voices + others))
        if (!status) return result.put("catalog", options)
        val missingVoice = voice != OFFLINE && voice !in voices && voice !in texts && voice !in others
        val missingText = writing !in texts && writing !in voices && writing !in others
        if (missingVoice || missingText) throw ProError(406, when {
            missingVoice && missingText -> ProProblem.BOTH_MODELS
            missingVoice -> ProProblem.VOICE_MODEL
            else -> ProProblem.TEXT_MODEL
        })
        return result.put("asr", voice).put("model", writing)
    }

    private fun clean(value: Any?, audio: Boolean, limit: Int = 10_000): String {
        if (value !is String || !word.containsMatchIn(value) || value.trim() == "[EMPTY]" ||
            value.contains(key) || '\u0000' in value ||
            value.codePointCount(0, value.length) > limit || !Charsets.UTF_8.newEncoder().canEncode(value))
            throw ProError(503, if (audio) ProProblem.VOICE_OUTPUT else ProProblem.TEXT_OUTPUT)
        return value.trim()
    }

    private fun transcribe(pcm: ByteArray): String {
        if (!validID(voice) || pcm.size !in 2..1_920_000 || pcm.size % 2 != 0)
            throw ProError(406, ProProblem.VOICE_REQUEST)
        val boundary = UUID.randomUUID().toString()
        val start = ("--$boundary\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\n$voice\r\n" +
            "--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\n" +
            "Content-Type: audio/wav\r\n\r\n").toByteArray()
        val end = "\r\n--$boundary--\r\n".toByteArray()
        val body = ByteBuffer.allocate(start.size + 44 + pcm.size + end.size).order(ByteOrder.LITTLE_ENDIAN)
            .put(start).put("RIFF".toByteArray()).putInt(36 + pcm.size).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(16000).putInt(32000).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(pcm.size).put(pcm).put(end).array()
        val result = request("/audio/transcriptions", true, body, "multipart/form-data; boundary=$boundary")
        val text = result.opt("text")
        if (text is String && text.isBlank() && text.fitsPro()) return ""
        return clean(text, true).also { mark(true, Check.VERIFIED) }
    }

    fun voice(pcm: ByteArray, instruction: Boolean, draft: String, test: Boolean = false,
              local: (() -> String)? = null): JSONObject {
        if (instruction && state(false) == Check.INCOMPATIBLE) throw ProError(406, ProProblem.TEXT_REQUEST)
        val raw = if (!test && (voice == OFFLINE || state(true) == Check.INCOMPATIBLE)) {
            local?.invoke()?.takeIf { it.isNotBlank() } ?: throw ProError(406, ProProblem.INCOMPATIBLE_VOICE)
        } else transcribe(pcm)
        if (raw.isEmpty()) return JSONObject().put("raw", "")
        val result = if (instruction) write(draft, instruction = raw) else JSONObject().put("text", raw)
        return result.put("raw", raw)
    }

    // Generated by server/mobile_prompts.py. Asset names come only from the bundled index.
    private fun prompt(name: String) = assets.open("ProPrompts/$name.json").use { it.readBytes().toString(Charsets.UTF_8) }
    private fun index() = promptIndex ?: JSONObject(prompt("index")).also { promptIndex = it }

    // Match intent.echoes on code points. Reject a repeated direction without a paid retry.
    private fun echoes(raw: String, text: String, draft: String): Boolean {
        fun compact(value: String) = Normalizer.normalize(value, Normalizer.Form.NFC).lowercase().replace(nonWords, "")
        val instruction = compact(raw)
        val output = compact(text)
        val rules = index()
        val end = Regex(rules.getString("command"))
        val cue = end.find(instruction)
        if (cue != null) {
            val stem = instruction.substring(0, cue.range.first)
            val length = stem.codePointCount(0, stem.length)
            if ((length >= 3 && stem + cue.groupValues[1] in output) || instruction in output) return true
            val tail = end.find(output)
            if (tail != null) {
                if (cue.groupValues[1] == tail.groupValues[1] && length >= 6 &&
                    output.substring(0, tail.range.first).endsWith(stem.substring(stem.offsetByCodePoints(stem.length, -6))))
                    return true
                val phrases = rules.getJSONArray("phrases")
                if ((0 until phrases.length()).any { phrases.getString(it) in instruction && phrases.getString(it) in output })
                    return true
            }
        }
        if (instruction.codePointCount(0, instruction.length) >= 8 && output.startsWith(instruction) &&
            Regex(rules.getString("english"), RegexOption.IGNORE_CASE).containsMatchIn(raw.trim())) return true
        return draft.isNotEmpty() && output == instruction && output != compact(draft)
    }

    private fun writingBody(draft: String, style: String, preference: String?, instruction: String?): Pair<ByteArray, Boolean> {
        val fields = JSONObject()
        val name: String
        var replies = false
        var rules = ""
        if (instruction != null) {
            name = if (draft.isEmpty()) "voice-compose" else "voice-edit"
            fields.put("instruction", instruction)
            if (draft.isNotEmpty()) fields.put("draft", draft)
        } else {
            val index = index()
            val variants = index.getJSONObject("styles").optJSONArray(style) ?: throw ProError(406, ProProblem.TEXT_REQUEST)
            // Match refine.MYANMAR_LETTER without compiling a regex or copying the draft.
            val burmese = variants.length() == 2 && draft.any { it in 'က'..'ဪ' || it == 'ဿ' }
            name = variants.getString(if (burmese) 1 else 0)
            val senders = index.getJSONArray("replies")
            replies = (0 until senders.length()).any { senders.getString(it) == style }
            fields.put(if (replies) "incoming" else "draft", draft)
            if (!preference.isNullOrBlank()) {
                fields.put("preference", preference.trim())
                rules = index.getString("preference")
            }
        }
        val messages = JSONArray(prompt(name))
        val system = messages.getJSONObject(0)
        if (system.getString("role") != "system") throw ProError(406, ProProblem.TEXT_REQUEST)
        if (rules.isNotEmpty()) system.put("content", system.getString("content") + rules)
        messages.put(JSONObject().put("role", "user").put("content", fields.toString()))
        return JSONObject().put("model", writing).put("messages", messages).toString().toByteArray() to replies
    }

    fun write(draft: String, style: String = "", preference: String? = null,
              instruction: String? = null, test: Boolean = false): JSONObject {
        if (!validID(writing) || !draft.fitsPro() || (!test && state(false) == Check.INCOMPATIBLE))
            throw ProError(406, ProProblem.TEXT_REQUEST)
        val (body, replies) = writingBody(draft, style, preference, instruction)
        val choice = request("/chat/completions", false, body).optJSONArray("choices")?.optJSONObject(0)
        if (choice?.opt("finish_reason") != "stop") throw ProError(503, ProProblem.TEXT_OUTPUT)
        val text = clean(choice.optJSONObject("message")?.opt("content"), false)
        if (instruction != null && echoes(instruction, text, draft)) throw ProError(503, ProProblem.TEXT_OUTPUT)
        val result = JSONObject()
        if (replies) {
            val list = text.replace(Regex("(?i)^\\x60{3}(json)?\\s*|\\s*\\x60{3}$"), "")
            val array = runCatching { JSONArray(list) }.getOrNull()
            if (array == null || array.length() != 3) throw ProError(503, ProProblem.TEXT_OUTPUT)
            val choices = List(3) { clean(array.opt(it), false, 500) }
            if (choices.map { Normalizer.normalize(it.lowercase(), Normalizer.Form.NFC) }.distinct().size != 3)
                throw ProError(503, ProProblem.TEXT_OUTPUT)
            result.put("replies", JSONArray(choices))
        } else result.put("text", text)
        mark(false, Check.VERIFIED)
        return result
    }
}
