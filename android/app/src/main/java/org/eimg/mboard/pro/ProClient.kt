package org.eimg.mboard.pro

import android.content.Context
import org.eimg.mboard.ui.Prefs
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.net.URL
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.UUID
import javax.net.ssl.HttpsURLConnection

internal class ProError(val status: Int) : Exception() {
    val explanation get() = when (status) {
        401 -> "Pro ကို အတည်မပြုနိုင်ပါ။ ခဏနေမှ ပြန်စမ်းပါ။"
        403 -> "Invite Code ကို စစ်ဆေးပြီး ပြန်စမ်းပါ။"
        410 -> "MBoard တွင် Pro ကို ပြန်ဖွင့်ပါ။"
        406 -> "ဤ Key ဖြင့် ရွေးထားသော Model ကို သုံး၍ မရပါ။ BYOK တွင် ပြန်စစ်ပါ။"
        424 -> "Provider က API Key ကို လက်မခံပါ။ Key ကို ပြန်စစ်ပါ။"
        400 -> "API Key နှင့် Model ရွေးချယ်မှုကို စစ်ဆေးပါ။"
        423 -> "ဤစက်တွင် Pro အသုံးပြုခွင့်ကို ရပ်ဆိုင်းထားပါသည်။"
        422 -> "ဤစက်မှာ Pro ကို ဖွင့်လို့ မရသေးပါ။ MBoard ကို ဆက်သွယ်နိုင်ပါတယ်။"
        402 -> "အသုံးပြုမှု ကန့်သတ်ချက် ပြည့်သွားပါပြီ။ နောက်မှ ပြန်စမ်းပါ။"
        429, 503 -> "လောလောဆယ် မအားသေးပါ။ ခဏနေမှ ပြန်စမ်းပါ။"
        else -> "MBoard Pro ကို ဆက်သွယ်၍ မရပါ။ အင်တာနက် စစ်ပြီး ပြန်စမ်းပါ။"
    }
}

internal open class ProClient(private val context: Context?) {
    constructor() : this(null)

    private val prefs = context?.let(::Prefs)
    private val personal = prefs?.personal == true
    private val session = prefs?.proSession
    private val profileRevision = prefs?.personalRevision

    companion object {
        val providers = listOf("OpenRouter", "Hugging Face", "OpenAI", "Google Gemini")
        private const val HOST = "mboard-pro.eimaung.com"
        private const val ALIAS = "mboard.pro.sign"
        private val enrollmentLock = Any()
        internal fun binding(token: String, publicPoint: ByteArray): ByteArray =
            MessageDigest.getInstance("SHA-256").digest("MBoard Android v1:$token:".toByteArray() + publicPoint)
        private fun token(reply: JSONObject) = reply.getString("challenge").also {
            check(it.matches(Regex("[a-f0-9]{64}")))
        }

        internal fun personalActivation(request: JSONObject, reply: JSONObject): JSONObject {
            // An older server may still request attestation. Never generate it for BYOK.
            if (reply.getBoolean("attest")) throw ProError(503)
            return request.put("op", "personalActivate").put("challenge", token(reply))
        }

        private val signingKey by lazy {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val entry = store.getEntry(ALIAS, null) as? KeyStore.PrivateKeyEntry
            if (entry != null) KeyPair(entry.certificate.publicKey, entry.privateKey)
            else KeyPairGenerator.getInstance("EC", "AndroidKeyStore").apply {
                initialize(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
                    .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256).build())
            }.generateKeyPair()
        }
        // The persistent signing key stays in Android Keystore across app updates.
        val point: ByteArray get() = signingKey.public.encoded.let {
            it.copyOfRange(it.size - 65, it.size).also { bytes -> check(bytes[0].toInt() == 4) }
        }
        private val keyID by lazy {
            MessageDigest.getInstance("SHA-256").digest(point).joinToString("") { "%02x".format(it) }
        }
        private fun encode(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)
    }

    @Volatile private var cancelled = false
    @Volatile private var connection: HttpsURLConnection? = null

    open fun cancel() {
        cancelled = true
        connection?.let { active -> kotlin.concurrent.thread { runCatching { active.disconnect() } } }
    }

    open fun checkRegistration(resume: Boolean): JSONObject {
        if (!resume) {
            try {
                return post("/v1/voice", JSONObject().put("op", "status"))
            } catch (error: ProError) {
                // The voice route cannot distinguish a lost grant from a failed signature.
                if (error.status != 401) throw error
            }
        }
        val request = JSONObject().put("op", if (resume) "resume" else "check")
            .put("publicKey", encode(point))
        val reply = post("/v1/activate", request)
        if (!reply.has("challenge") && !reply.has("attest")) return reply
        // An unlocked installation must supply a new hardware proof on each return.
        check(resume && reply.getBoolean("attest"))
        prove(request, reply)
        return post("/v1/activate", request).also { check(!it.has("challenge") && !it.has("attest")) }
    }

    open fun activate(code: String): JSONObject = enroll(code.trim().uppercase())

    open fun activatePublic(): JSONObject = enroll(null)

    private fun enroll(code: String?): JSONObject {
        val request = JSONObject().put("op", if (code == null) "publicChallenge" else "challenge")
            .put("publicKey", encode(point))
        if (code != null) request.put("code", code)
        val challenge = post("/v1/activate", request)
        if (code == null && challenge.optBoolean("registered")) return checkRegistration(resume = true)
        prove(request, challenge)
        return post("/v1/activate", request.put("op", if (code == null) "publicActivate" else "activate"))
    }

    private fun prove(request: JSONObject, challenge: JSONObject) {
        val token = token(challenge)
        check(!cancelled)
        if (challenge.getBoolean("attest")) {
            try {
                attest(request, binding(token, point))
            } catch (_: Exception) {
                throw ProError(422)
            }
        }
        request.put("challenge", token)
    }

    // A short-lived attested key vouches for this installation's existing signing
    // key and the server challenge. Never replace a working key during reactivation.
    private fun attest(request: JSONObject, challenge: ByteArray) {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val alias = "mboard.pro.enroll"
        synchronized(enrollmentLock) {
            try {
                val proofKey = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").run {
                    initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                        .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                        .setDigests(KeyProperties.DIGEST_SHA256)
                        .setAttestationChallenge(challenge).build())
                    generateKeyPair()
                }
                val chain = checkNotNull(store.getCertificateChain(alias))
                check(chain.size in 2..8)
                request.put("androidChain", JSONArray(chain.map { encode(it.encoded) }))
                request.put("proof", Signature.getInstance("SHA256withECDSA").run {
                    initSign(proofKey.private)
                    update(challenge)
                    encode(sign())
                })
            } finally {
                store.deleteEntry(alias)
            }
        }
    }

    private fun registerKeyDevice() {
        val request = JSONObject().put("op", "personalChallenge").put("publicKey", encode(point))
        val reply = post("/v1/activate", request)
        post("/v1/activate", personalActivation(request, reply))
    }

    open fun testKey(provider: String, key: String, saved: Boolean): JSONObject {
        if (saved) {
            try { return catalog(provider, key) }
            catch (failure: ProError) { if (failure.status != 401) throw failure }
        }
        registerKeyDevice()
        return catalog(provider, key)
    }

    private fun catalog(provider: String, key: String): JSONObject {
        return post("/v1/voice", JSONObject().put("op", "testKey")
            .put("provider", provider).put("key", key).put("providerPolicy", true)).also {
            it.getJSONObject("quota")
            check(it.getJSONObject("catalog").getString("provider") == provider)
        }
    }

    open fun personalStatus(profile: JSONObject, activate: Boolean): JSONObject {
        if (activate) registerKeyDevice()
        return personalPost(JSONObject().put("op", "status"), profile).also { it.getJSONObject("quota") }
    }

    private fun personalPost(request: JSONObject, profile: JSONObject): JSONObject {
        val envelope = JSONObject().put("op", "personal").put("personal", profile).put("request", request)
        return post("/v1/voice", envelope).also {
            check(it.getString("provider") == profile.getString("provider") &&
                it.getString("asr") == profile.getString("voice") &&
                it.getString("model") == profile.getString("writing"))
        }
    }

    private fun inference(request: JSONObject): JSONObject {
        val app = checkNotNull(context)
        check(prefs != null && prefs.proEnabled && prefs.personal == personal && prefs.proSession == session)
        return if (personal) personalPost(request, PersonalKey(app).read()) else post("/v1/voice", request)
    }

    open fun voice(audio: ByteArray, instruction: Boolean, draft: String): JSONObject {
        val body = JSONObject().put("op", if (instruction) "intent" else "dictate")
            .put("audio", encode(audio)).put("cloud", true)
        if (instruction) body.put("draft", draft)
        return inference(body)
    }

    open fun refine(draft: String, style: String, preference: String? = null) = inference(
        JSONObject().put("op", "style").put("draft", draft).put("style", style).put("preference", preference))

    private fun post(path: String, request: JSONObject): JSONObject {
        check(!cancelled && prefs?.proSession == session)
        val body = request.toString().replace("\\/", "/").toByteArray()
        val time = System.currentTimeMillis() / 1000
        val nonce = UUID.randomUUID().toString().replace("-", "")
        val signature = Signature.getInstance("SHA256withECDSA").run {
            initSign(signingKey.private)
            update("POST\n$HOST\n$path\n$time\n$nonce\n".toByteArray())
            update(body)
            encode(sign())
        }
        val http = URL("https://$HOST$path").openConnection() as HttpsURLConnection
        connection = http
        try {
            http.apply {
                requestMethod = "POST"
                instanceFollowRedirects = false
                useCaches = false
                connectTimeout = 12000
                readTimeout = 60000
                doOutput = true
                setFixedLengthStreamingMode(body.size)
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("X-MBoard-Key", keyID)
                setRequestProperty("X-MBoard-Time", time.toString())
                setRequestProperty("X-MBoard-Nonce", nonce)
                setRequestProperty("X-MBoard-Signature", signature)
                // Old workers ignore the fast default. Explicit choices stay in the signed profile.
                if (request.getString("op") == "personal") setRequestProperty("X-MBoard-Reasoning-Default", "off")
            }
            check(!cancelled)
            http.outputStream.use {
                val op = request.getString("op")
                if (op == "testKey" || op == "personal") check(prefs?.personalRevision == profileRevision)
                if (path == "/v1/voice" && prefs != null && op != "testKey") {
                    check(prefs.personal == (op == "personal"))
                    val operation = request.optJSONObject("request") ?: request
                    check(operation.getString("op") == "status" || prefs.proEnabled)
                }
                check(!cancelled && prefs?.proSession == session)
                it.write(body)
            }
            if (http.responseCode != 200) throw ProError(http.responseCode)
            return JSONObject(http.inputStream.bufferedReader().use { it.readText() })
                .also { check(it.getBoolean("configured")) }
        } finally {
            body.fill(0)
            connection = null
            http.disconnect()
        }
    }
}
