package org.eimg.mboard

import android.Manifest.permission.RECORD_AUDIO
import android.app.AlertDialog
import android.content.ClipboardManager
import android.content.Intent
import android.view.WindowManager
import android.os.Looper
import android.widget.Button
import org.eimg.mboard.ui.ProviderRow
import android.widget.EditText
import android.widget.Switch
import org.eimg.mboard.pro.BYOKStore
import org.eimg.mboard.pro.CompatibleAPI
import org.eimg.mboard.pro.ProCapture
import org.eimg.mboard.pro.ProClient
import org.eimg.mboard.pro.ProError
import org.eimg.mboard.pro.ProProblem
import org.eimg.mboard.pro.ProService
import org.eimg.mboard.pro.ProSigningClock
import org.eimg.mboard.speech.SpeechPasses
import org.eimg.mboard.speech.SpeechStop
import org.eimg.mboard.speech.occupied
import org.eimg.mboard.ui.Prefs
import org.eimg.mboard.ui.WritingTool
import org.eimg.mboard.ui.ProSetup
import org.eimg.mboard.ui.quotaDisplay
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog
import org.robolectric.shadows.ShadowDialog.getLatestDialog
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
class ProSetupTest {
    private open class Reply(val code: Int, val body: String, url: String) :
        javax.net.ssl.HttpsURLConnection(java.net.URL(url)) {
        override fun disconnect() {}
        override fun usingProxy() = false
        override fun connect() {}
        override fun getCipherSuite() = ""
        override fun getLocalCertificates(): Array<java.security.cert.Certificate>? = null
        override fun getServerCertificates() = emptyArray<java.security.cert.Certificate>()
        override fun getOutputStream() = java.io.ByteArrayOutputStream()
        override fun getInputStream() = body.byteInputStream()
        override fun getErrorStream() = body.byteInputStream()
        override fun getResponseCode() = code
    }

    @Test fun manualModelsAndDirectResponses() {
        val profile = JSONObject().put("provider", CompatibleAPI.NAME).put("providerPolicy", true)
            .put("manualModels", true).put("key", "fixture-secret").put("voice", "asr").put("writing", "chat")
            .put("baseURL", "https://example.invalid/v1")
        var speech = "  "
        var output = ""
        var status = 200
        var writes = 0
        val api = CompatibleAPI(app, profile, open = { url ->
            assertFalse(url.endsWith("/models"))
            val body = when {
                status == 429 -> output
                url.endsWith("/transcriptions") -> JSONObject().put("text", speech).toString()
                else -> {
                    writes++
                    """{"choices":[{"finish_reason":"stop","message":{"content":${JSONObject.quote(output)}}}]}"""
                }
            }
            Reply(status, body, url)
        })
        fun request() = api.voice(ByteArray(6400), true, "Send me the report.")
        val silence = request()
        assertEquals("", silence.getString("raw"))
        assertFalse(silence.has("text"))
        assertEquals(CompatibleAPI.Check.UNTESTED, api.state(true))
        speech = "[EMPTY]"
        assertEquals(ProProblem.VOICE_OUTPUT, assertThrows(ProError::class.java) { request() }.problem)
        assertEquals(0, writes)
        for ((raw, echo) in listOf("Make it friendly" to "MAKE it friendly!",
            "မနက်ဖြန် လာမယ်လို့ ပြောပေး" to "မနက်ဖြန်လာမယ်လို့ ပြောပေးပါ။",
            "Shorter" to "Shorter", "Rewrite this" to "[EMPTY]", "Rewrite this" to "...")) {
            speech = raw
            output = echo
            assertEquals(ProProblem.TEXT_OUTPUT, assertThrows(ProError::class.java) { request() }.problem)
        }
        assertEquals(5, writes)
        assertEquals(CompatibleAPI.Check.UNTESTED, api.state(false))
        assertThrows(ProError::class.java) { api.catalog(status = true) }
        output = "Could you send me the report?"
        request()
        assertEquals("chat", api.catalog(status = true).getString("model"))
        val offline = JSONObject(profile.toString()).put("voice", CompatibleAPI.OFFLINE)
        assertTrue(CompatibleAPI(app, offline).verifiedModels())
        assertFalse(CompatibleAPI(app, offline.put("writing", "different")).verifiedModels())
        status = 429
        for (field in listOf("code", "type")) {
            output = """{"error":{"$field":"insufficient_quota"}}"""
            assertEquals(ProProblem.PROVIDER_QUOTA, assertThrows(ProError::class.java) { request() }.problem)
        }
        output = "{}"
        assertEquals(ProProblem.PROVIDER_BUSY, assertThrows(ProError::class.java) { request() }.problem)
        assertTrue(api.verifiedModels())
    }

    @Test fun compatibleCatalogAndKeyboardVerification() {
        for (unsafe in listOf("http://host/v1", "https://user@host", "https://host/?key=x", "https://host/../a",
            "https://host/#frag", "https://host:65536")) assertNull(CompatibleAPI.endpoint(unsafe))
        val profile = JSONObject().put("provider", CompatibleAPI.NAME).put("providerPolicy", true)
            .put("key", "fixture-secret").put("voice", "private-stt").put("writing", "chat")
            .put("baseURL", "https://example.invalid/gateway/v1")
        var code = 200
        var body = """{"data":[{"id":"chat"},{"id":"private-stt"},{"id":"fixture-secret"},{"id":"chat"}]}"""
        var calls = 0
        val sent = java.io.ByteArrayOutputStream()
        val api = CompatibleAPI(app, profile, open = { path ->
            calls++
            assertTrue(path.startsWith("https://example.invalid/gateway/v1/"))
            sent.reset()
            object : Reply(code, body, path) {
                override fun getOutputStream() = sent
                override fun getResponseCode(): Int {
                    assertFalse(instanceFollowRedirects)
                    assertEquals("Bearer fixture-secret", getRequestProperty("Authorization"))
                    assertNull(getRequestProperty("X-MBoard-Key"))
                    return super.getResponseCode()
                }
            }
        })
        val catalog = api.catalog().getJSONObject("catalog")
        assertEquals("""["private-stt","Offline (On Device)","chat"]""", catalog.getJSONArray("voices").toString())
        assertEquals("""["chat","private-stt"]""", catalog.getJSONArray("writings").toString())
        assertEquals(CompatibleAPI.Check.UNTESTED, api.state(true))
        body = """{"data":[{"id":"chat"},{"id":"alias","supported_endpoints":["/audio/transcriptions"]}]}"""
        assertEquals("alias", api.catalog().getJSONObject("catalog").getJSONArray("voices").getString(0))
        body = """{"data":[{"id":"chat"}]}"""
        assertEquals(CompatibleAPI.OFFLINE, api.catalog().getJSONObject("catalog").getJSONArray("voices").getString(0))
        val pcm = ByteArray(1_920_000)
        body = """{"text":"မင်္ဂလာပါ"}"""
        assertEquals("မင်္ဂလာပါ", api.voice(pcm, false, "").getString("text"))
        assertTrue(sent.size() < 1_921_024)
        assertTrue(sent.toString().contains("WAVEfmt "))
        assertFalse(sent.toString().contains("fixture-secret"))
        assertEquals(CompatibleAPI.Check.VERIFIED, api.state(true))
        assertEquals(CompatibleAPI.Check.UNTESTED, api.state(false))
        body = """{"choices":[{"finish_reason":"stop","message":{"content":"Hi"}}]}"""
        api.write("Hello", "Natural", "Keep it short", test = true)
        fun messages() = JSONObject(sent.toString("UTF-8")).getJSONArray("messages")
        fun user() = messages().let { JSONObject(it.getJSONObject(it.length() - 1).getString("content")) }
        fun system() = messages().getJSONObject(0).getString("content")
        assertEquals(2, messages().length())
        assertTrue(system().contains("JSON preference"))
        assertEquals("Keep it short", user().getString("preference"))
        val mixed = "Hello က\n\"draft\""
        api.write(mixed, "Natural")
        assertEquals("assistant", messages().getJSONObject(2).getString("role"))
        assertFalse(system().contains("JSON preference"))
        assertEquals(mixed, user().getString("draft"))
        assertFalse(user().has("preference"))
        api.write(mixed, "English")
        assertTrue(system().contains("idiomatic English"))
        body = """{"choices":[{"finish_reason":"stop","message":{"content":"[\"a\",\"b\",\"c\"]"}}]}"""
        assertEquals(3, api.write(mixed, "Quick Reply: Partner", "  short  ").getJSONArray("replies").length())
        assertTrue(system().contains("romantic partner"))
        assertEquals(mixed, user().getString("incoming"))
        assertEquals("short", user().getString("preference"))
        assertFalse(user().has("draft"))
        val prior = calls
        assertThrows(ProError::class.java) { api.write(mixed, "../index") }
        assertEquals(prior, calls)
        for (status in listOf(401, 403, 429, 503, 400)) {
            code = status
            assertThrows(ProError::class.java) { api.voice(pcm, false, "") }
            assertEquals(CompatibleAPI.Check.VERIFIED, api.state(true))
        }
        body = """{"error":{"code":"unsupported_model"}}"""
        assertThrows(ProError::class.java) { api.voice(pcm, false, "") }
        assertEquals(CompatibleAPI.Check.INCOMPATIBLE, api.state(true))
        assertEquals(CompatibleAPI.Check.VERIFIED, api.state(false))
        val before = calls
        assertEquals("local", api.voice(pcm, false, "") { "local" }.getString("text"))
        assertEquals(before, calls)
        code = 200
        body = """{"choices":[{"finish_reason":"stop","message":{"content":"Hi"}}]}"""
        for (draft in listOf("", mixed)) {
            api.voice(pcm, true, draft) { "make it friendly" }
            assertEquals("make it friendly", user().getString("instruction"))
            assertEquals(draft.isNotEmpty(), user().has("draft"))
            assertEquals(draft, user().optString("draft"))
            assertFalse(user().has("preference"))
            val example = JSONObject(messages().getJSONObject(1).getString("content"))
            assertEquals(draft.isNotEmpty(), example.has("draft"))
        }
        assertEquals(before + 2, calls)
        val changed = JSONObject(profile.toString()).put("baseURL", "https://elsewhere.invalid")
        assertEquals(CompatibleAPI.Check.UNTESTED, CompatibleAPI(app, changed).state(true))
        code = 200
        body = """{"text":"Hello"}"""
        api.voice(pcm, false, "", test = true)
        assertEquals(CompatibleAPI.Check.VERIFIED, api.state(true))
        body = """{"text":"fixture-secret"}"""
        assertEquals(ProProblem.VOICE_OUTPUT, assertThrows(ProError::class.java) { api.voice(pcm, false, "") }.problem)
    }

    @Test fun proSigningTime() {
        val clock = ProSigningClock()
        val server = 1_798_681_162L
        val date = "Thu, 31 Dec 2026 01:39:22 GMT"
        assertNull(clock.time(0))
        assertEquals(server, clock.observe(date, 0, 0))
        for (invalid in listOf(null, date.replace("Thu", "Fri"), date.replace("GMT", "PST"))) {
            assertNull(clock.observe(invalid, 0, 0))
        }
        assertEquals(server + 3_600, clock.time(3_600_000))
        assertNull(clock.time(21_600_000))
        assertNull(clock.observe(date, 0, 121_000))
        assertEquals(server + 1, clock.observe(date.replace(":22 ", ":23 "), 21_600_000, 21_600_000))
        assertNull(clock.observe(date, 21_599_000, 21_599_999))
        assertEquals(server + 3, clock.time(21_602_000))
        for (delta in listOf(-3600, -601, -600, 0, 600, 601, 3600)) {
            assertEquals(kotlin.math.abs(delta) > 600, clock.clockRejected(401, server + delta, server))
        }
        assertFalse(clock.clockRejected(401, server, null))
        assertFalse(clock.clockRejected(503, server + 900, server))
    }

    private val app = RuntimeEnvironment.getApplication()
    private val prefs = Prefs(app)
    private val main = shadowOf(Looper.getMainLooper())
    private val ProSetup.toggle get() = window.decorView.descendants().filterIsInstance<Switch>().single()
    private val reply get() = JSONObject().put("asr", "Voice").put("model", "Text")

    private fun settle(done: () -> Boolean) {
        repeat(400) {
            main.idle()
            if (done()) return
            Thread.sleep(5)
        }
        fail("No Pro callback")
    }

    @Test fun writingPreferencesRequireSaveAndResetOnlyWriting() {
        fun android.view.View.button(label: String) =
            descendants().filterIsInstance<Button>().single { it.text.startsWith(label) }
        prefs.set("proEnrolled", true)
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val activity = it.get()
            activity.window.decorView.button("Writing Preferences").performClick()
            val page = getLatestDialog().window!!.decorView
            val fields = page.descendants().filterIsInstance<EditText>().toList()
            assertEquals(3, fields.size)
            val field = fields.first()
            val save = page.button("Save")
            assertFalse(save.isEnabled)
            fields.last().setText("Conversational")
            assertTrue(save.isEnabled)
            assertEquals(5, WritingTool.count("ကျောင်း မြန်မာ။"))
            assertEquals(9, WritingTool.count("သင်္ကြန်ပွဲတော်\nသင်္ကြန်ပွဲတော်"))
            assertNull(WritingTool.count("က" + "ိ".repeat(3000)))
            val value = "ကျောင်း".repeat(299) + "👩🏽‍💻"
            assertEquals(300, WritingTool.count(value))
            field.setText(value + "x")
            assertFalse(save.isEnabled)
            field.setText(value)
            assertNull(WritingTool.REPLY.read(prefs))
            assertNull(WritingTool.TRANSLATE.read(prefs))
            assertTrue(save.isEnabled)
            save.performClick()
            assertEquals(value, WritingTool.REPLY.read(prefs))
            assertNull(WritingTool.REFINE.read(prefs))
            assertEquals("Conversational", WritingTool.TRANSLATE.read(prefs))
            activity.window.decorView.button("Writing Preferences").performClick()
            val editing = getLatestDialog().window!!.decorView
            editing.descendants().filterIsInstance<EditText>().last().setText("  ")
            editing.button("Save").performClick()
            assertNull(WritingTool.TRANSLATE.read(prefs))
            assertEquals(value, WritingTool.REPLY.read(prefs))
            activity.window.decorView.button("Writing Preferences").performClick()
            val reopened = getLatestDialog().window!!.decorView
            assertFalse(reopened.button("Save").isEnabled)
            reopened.button("Reset All").performClick()
            assertEquals(value, WritingTool.REPLY.read(prefs))
            getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            main.idle()
            assertNull(WritingTool.REPLY.read(prefs))
            assertNull(WritingTool.TRANSLATE.read(prefs))
            assertTrue(reopened.descendants().filterIsInstance<EditText>().all { it.text.isEmpty() })
            assertFalse(reopened.button("Save").isEnabled)
            assertTrue(prefs.flag("proEnrolled"))
            assertFalse(activity.toggle.isChecked)
        }
    }

    @Test fun damagedSessionMetadataCannotAuthorizeUploadsOrBlockSettings() {
        prefs.proEnabled = true
        prefs.data.edit().putString("proSession", "bad").putString("personalRevision", "bad")
            .putInt("proVoice", 3).putBoolean("proText", false).apply()
        val oldSession = prefs.proSession
        val oldProfile = prefs.personalRevision
        assertFalse(prefs.proEnabled)
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            assertFalse(it.get().toggle.isChecked)
        }
        prefs.profileChanged(null, null, null)
        prefs.proEnabled = true
        assertTrue(prefs.proEnabled)
        assertNotEquals(oldSession, prefs.proSession)
        assertNotEquals(oldProfile, prefs.personalRevision)

        prefs.personal = true
        prefs.proEnabled = true
        prefs.data.edit().putBoolean("proSession", true).apply()
        assertFalse(prefs.proEnabled)
        val damaged = prefs.proSession
        prefs.profileChanged("OpenRouter", "new voice", "new text")
        assertNotEquals(damaged, prefs.proSession)
        assertFalse(prefs.proEnabled)
        prefs.proEnabled = true
        assertTrue(prefs.proEnabled)
    }

    @Test fun malformedConsentFlagsKeepTheKeyboardOfflineAndHistoryOff() {
        assertTrue(prefs.keyboardDictation)
        assertTrue(prefs.clipboardHistory)
        prefs.data.edit().putString(Prefs.PRO_ENABLED, "true").putInt("voice", 1)
            .putString("learn", "true").putInt(Prefs.HISTORY, 1).putString("quickPaste", "true")
            .putString("rememberEmoji", "true").putString("recents", "🌐").apply()
        assertFalse(prefs.proEnabled)
        assertFalse(prefs.keyboardDictation)
        assertFalse(prefs.learn)
        assertFalse(prefs.clipboardHistory)
        assertFalse(prefs.quickPaste)
        assertTrue(prefs.recentEmoji.isEmpty())
        prefs.data.edit().putBoolean(Prefs.PRO_ENABLED, true).putString(Prefs.PERSONAL, "on").apply()
        assertTrue(prefs.personal)
        assertFalse(prefs.proEnabled)
        prefs.proEnabled = true
        prefs.data.edit().putString("proResumeInvitation", "yes").apply()
        assertFalse(prefs.resumeInvitation)
    }

    @Test fun missingLocalDecoderDoesNotLeakQueuedAudioOrLoseOtherClips() {
        val service = ProService(decode = { _, pcm, _ ->
            when (pcm.first().toInt()) {
                1 -> "First"
                2 -> throw UnsatisfiedLinkError("Unavailable test decoder")
                else -> "Last"
            }
        })
        val clips = listOf(byteArrayOf(1), byteArrayOf(2), byteArrayOf(3))
        var result: Pair<String, Boolean>? = null
        service.recover(app, clips, SpeechStop()) { words, incomplete -> result = words to incomplete }
        val drained = CountDownLatch(1)
        SpeechPasses.offlineWork { drained.countDown() }
        assertTrue(drained.await(5, TimeUnit.SECONDS))
        main.idle()
        assertTrue(clips.all { it.contentEquals(byteArrayOf(0)) })
        assertEquals("First Last" to true, result)
    }

    private val unavailable = object : android.content.ContextWrapper(app) {
        override fun getAssets(): android.content.res.AssetManager = throw UnsatisfiedLinkError("Unavailable decoder")
        override fun checkSelfPermission(permission: String) = android.content.pm.PackageManager.PERMISSION_DENIED
    }

    @Test fun missingPreviewRuntimeDoesNotBreakCaptureCleanup() {
        val drained = CountDownLatch(1)
        org.eimg.mboard.engine.Phrase(16000).use { phrase ->
            phrase.push(ShortArray(16000) { 3000 }, 16000)
            SpeechPasses(unavailable, SpeechStop()).use { passes ->
                passes.preview(phrase) { fail("Unexpected preview") }
                SpeechPasses.offlineWork { drained.countDown() }
                assertTrue(drained.await(5, TimeUnit.SECONDS))
            }
        }
    }

    @Test fun missingNativeSpeechRuntimeReleasesTheMicrophoneAndReportsFailure() {
        var finished = false
        var error: String? = null
        assertFalse(occupied.get())
        ProCapture(unavailable, false, { fail("Unexpected audio") }, { fail("Unexpected segment") }) {
            error = it
            finished = true
        }.start()
        settle { finished }
        assertFalse(occupied.get())
        assertFalse(error.isNullOrBlank())
    }

    @Test fun interruptedProfileWriteDoesNotSwitchBillingSource() {
        // An older Android release can leave just the backup of the encrypted profile.
        val backup = app.noBackupFilesDir.resolve("pro.personal.bak")
        backup.writeBytes(ByteArray(32))
        prefs.personal = true
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            assertTrue(prefs.personal)
            assertFalse(prefs.proEnabled)
            assertFalse(prefs.flag(Prefs.PRO_ENABLED))
            assertTrue(it.get().credential.exists())
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun personalSetupNeverEnablesLegacySwitchOrStoresFailedKey() {
        prefs.set("proEnrolled", true)
        prefs.personal = true
        prefs.proEnabled = true
        assertFalse(prefs.flag(Prefs.PRO_ENABLED))
        // No local credential. The client must fail before attempting a managed operation.
        assertEquals(ProProblem.SAVED_KEY, assertThrows(ProError::class.java) {
            ProClient(app).refine("synthetic", "Natural")
        }.problem)
        prefs.personal = false
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val screen = it.get()
            var attempts = 0
            val sample = "synthetic-key"
            screen.makeClient = {
                object : ProClient() {
                    override fun compatibleCatalog(profile: JSONObject): JSONObject {
                        assertEquals("https://example.invalid/v1", profile.getString("baseURL"))
                        return JSONObject("""{"catalog":{"provider":"OpenAI Compatible","voices":["v"],"writings":["w"]},"quota":{}}""")
                    }
                    override fun compatibleTest(profile: JSONObject, pcm: ByteArray?) = JSONObject().put("text", "Test result")
                    override fun testKey(provider: String, key: String, saved: Boolean): JSONObject {
                        check(key == sample)
                        attempts++
                        if (attempts == 1) throw ProError(424)
                        return JSONObject("""{"catalog":{"provider":"$provider","voices":["v"],"writings":["w"]},"quota":{}}""")
                    }
                }
            }
            prefs.proEnabled = true
            screen.window.decorView.descendants().filterIsInstance<Button>()
                .single { it.text.startsWith("BYOK") }.performClick()
            val sheet = getLatestDialog()
            fun views() = sheet.window!!.decorView.descendants()
            fun buttons() = views().filterIsInstance<Button>()
            assertTrue(sheet.window!!.attributes.flags and android.view.WindowManager.LayoutParams.FLAG_SECURE != 0)
            val key = views().filterIsInstance<EditText>().single()
            val test = buttons().single { it.text.toString() == "Test Connection" }
            assertFalse(key.isSaveEnabled)
            assertTrue(key.transformationMethod is android.text.method.PasswordTransformationMethod)
            assertFalse(test.isEnabled)
            assertFalse(buttons().any { it.text.toString() == "Delete Key" })
            val input = key.onCreateInputConnection(android.view.inputmethod.EditorInfo())!!
            input.commitText("x".repeat(513), 1)
            assertTrue(key.text.isEmpty())
            assertFalse(test.isEnabled)
            input.commitText("x".repeat(512), 1)
            assertEquals(512, key.length())
            key.selectAll()
            input.commitText("y".repeat(513), 1)
            assertEquals("x".repeat(512), key.text.toString())
            val clipboard = app.getSystemService(android.content.ClipboardManager::class.java)
            clipboard.setPrimaryClip(android.content.ClipData.newPlainText("test", "z".repeat(513)))
            key.selectAll()
            assertTrue(key.onTextContextMenuItem(android.R.id.paste))
            assertEquals("x".repeat(512), key.text.toString())
            key.setText(sample)
            key.onEditorAction(android.view.inputmethod.EditorInfo.IME_ACTION_DONE)
            assertEquals(0, attempts)
            test.performClick()
            settle { test.isEnabled }
            assertEquals(1, attempts)
            assertEquals(1, views().filterIsInstance<ProviderRow>().count())
            assertTrue(prefs.proEnabled)
            test.performClick()
            settle { views().filterIsInstance<Switch>().any { it.text == "Use BYOK" } }
            assertTrue(buttons().any { it.text.startsWith("Voice Model") })
            assertTrue(buttons().any { it.text.startsWith("Text Model") })
            assertNull(shadowOf(screen).lastRequestedPermission)
            key.setText("replacement")
            assertFalse(views().filterIsInstance<Switch>().any { it.text == "Use BYOK" })
            val provider = views().filterIsInstance<ProviderRow>().single()
            assertTrue("OpenAI Compatible" in ProClient.providers)
            provider.select(CompatibleAPI.NAME)
            main.idle()
            assertTrue(key.text.isEmpty())
            val url = views().filterIsInstance<EditText>().single { it !== key }
            url.setText("https://example.invalid/v1/")
            key.setText(sample)
            test.performClick()
            settle { buttons().any { it.text.startsWith("Test Voice") } }
            assertTrue(views().filterIsInstance<Switch>().single { it.text == "Use BYOK" }.isEnabled)
            buttons().single { it.text.startsWith("Test Text") }.performClick()
            settle { views().filterIsInstance<android.widget.TextView>().any { it.text.toString() == "Test result" } }
            assertNull(shadowOf(screen).lastRequestedPermission)
            url.setText("https://other.invalid/v1")
            assertTrue(key.text.isEmpty())
            assertFalse(test.isEnabled)
            assertFalse(buttons().any { it.text.startsWith("Test Voice") })
            provider.select("OpenAI")
            main.idle()
            assertTrue(key.text.isEmpty())
            assertFalse(test.isEnabled)
            sheet.cancel()
            main.idle()
            assertTrue(key.text.isEmpty())
            assertFalse(prefs.data.all.toString().contains(sample))
            assertTrue(prefs.proEnabled)
            assertFalse(prefs.personal)
            assertTrue(prefs.flag("proEnrolled"))
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun manualSetupRequiresVerifiedIDsAndReopensWithoutDiscovery() {
        shadowOf(app).grantPermissions(RECORD_AUDIO)
        var saved: JSONObject? = null
        var catalogs = 0
        Robolectric.buildActivity(ProSetup::class.java).use { controller ->
            val screen = controller.get()
            screen.credential = object : BYOKStore {
                override fun exists() = saved != null
                override fun read() = checkNotNull(saved)
                override fun save(profile: JSONObject) { saved = profile }
                override fun remove() { saved = null }
            }
            screen.makeClient = {
                object : ProClient() {
                    override fun compatibleCatalog(profile: JSONObject): JSONObject {
                        catalogs++
                        throw ProError(406, ProProblem.CATALOG)
                    }
                    override fun compatibleTest(profile: JSONObject, pcm: ByteArray?): JSONObject {
                        val api = CompatibleAPI(app, profile, open = { path ->
                            Reply(200, """{"choices":[{"finish_reason":"stop","message":{"content":"Hi"}}]}""", path)
                        })
                        return api.write(CompatibleAPI.SAMPLE, "Proofread", test = true)
                    }
                }
            }
            controller.setup()
            fun open() {
                screen.window.decorView.descendants().filterIsInstance<Button>()
                    .single { it.text.startsWith("BYOK") }.performClick()
                main.idle()
            }
            open()
            fun views() = getLatestDialog().window!!.decorView.descendants()
            fun field(name: String) = views().filterIsInstance<EditText>().single { it.hint == name }
            fun button(name: String) = views().filterIsInstance<Button>().single { it.text.startsWith(name) }
            views().filterIsInstance<ProviderRow>().single().select(CompatibleAPI.NAME)
            field("Base URL").setText("https://example.invalid/v1")
            field("API Key").setText("manual-key")
            button("Test Connection").performClick()
            settle { button("Test Connection").isEnabled }
            button("Enter Model IDs").performClick()
            field("Text Model ID").setText("chat")
            assertFalse(button("Use BYOK").isEnabled)
            button("Test Text").performClick()
            settle { button("Use BYOK").isEnabled }
            field("Voice Model ID (optional)").setText("stt")
            assertFalse(button("Use BYOK").isEnabled)
            field("Voice Model ID (optional)").setText("")
            button("Use BYOK").performClick()
            main.idle()
            assertTrue(prefs.personal && prefs.proEnabled)
            assertTrue(checkNotNull(saved).getBoolean("manualModels"))
            assertEquals(CompatibleAPI.OFFLINE, saved?.getString("voice"))
            open()
            assertEquals("chat", field("Text Model ID").text.toString())
            field("Text Model ID").setText("chat-2")
            assertFalse(button("Save Models").isEnabled)
            assertEquals("chat", saved?.getString("writing"))
            button("Test Text").performClick()
            settle { button("Save Models").isEnabled }
            button("Save Models").performClick()
            assertEquals("chat-2", saved?.getString("writing"))
            assertEquals(1, catalogs)
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun changingProviderBlocksOldActionsBeforeTheNextLayout() {
        shadowOf(app).grantPermissions(RECORD_AUDIO)
        var saved: JSONObject? = null
        var calls = 0
        Robolectric.buildActivity(ProSetup::class.java).use { controller ->
            val screen = controller.get()
            screen.credential = object : BYOKStore {
                override fun exists() = saved != null
                override fun read() = checkNotNull(saved)
                override fun save(profile: JSONObject) { saved = profile }
                override fun remove() { saved = null }
            }
            screen.makeClient = {
                calls++
                object : ProClient() {
                    override fun testKey(provider: String, key: String, saved: Boolean) =
                        JSONObject("""{"catalog":{"provider":"$provider","voices":["a"],"writings":["b"]},"quota":{}}""")
                }
            }
            controller.setup()
            screen.window.decorView.descendants().filterIsInstance<Button>()
                .single { it.text.startsWith("BYOK") }.performClick()
            main.idle()
            val root = getLatestDialog().window!!.decorView
            val field = root.descendants().filterIsInstance<EditText>().single()
            val provider = root.descendants().filterIsInstance<ProviderRow>().single()
            val test = root.descendants().filterIsInstance<Button>().single { it.text.toString() == "Test Connection" }
            field.setText("first")
            provider.select("OpenAI")
            test.performClick()
            main.idle()
            assertTrue(field.text.isEmpty())
            assertEquals(0, calls)
            field.setText("second")
            test.performClick()
            fun use() = root.descendants().filterIsInstance<Switch>().singleOrNull { it.text == "Use BYOK" }
            settle { use()?.isEnabled == true }
            assertEquals(1, calls)
            val old = checkNotNull(use())
            provider.select("OpenAI")
            assertSame(old, use())
            assertEquals("second", field.text.toString())
            provider.select("Hugging Face")
            old.performClick()
            main.idle()
            assertNull(saved)
            assertFalse(prefs.personal || prefs.proEnabled)
            assertTrue(field.text.isEmpty())
            field.setText("third")
            test.performClick()
            settle { use()?.isEnabled == true }
            checkNotNull(use()).performClick()
            assertTrue(prefs.personal && prefs.proEnabled)
            assertEquals(provider.selected, saved?.getString("provider"))
            assertEquals("third", saved?.getString("key"))
        }
    }

    @Test fun byokSwitchesOnlyAfterConfirmationAndDeletionDoesNotEnableOtherBilling() {
        shadowOf(app).grantPermissions(RECORD_AUDIO)
        prefs.set("proEnrolled", true)
        var saved: JSONObject? = null
        var offline = false
        Robolectric.buildActivity(ProSetup::class.java).use { controller ->
            val screen = controller.get()
            screen.credential = object : BYOKStore {
                override fun exists() = saved != null
                override fun read() = checkNotNull(saved)
                override fun save(profile: JSONObject) { saved = profile }
                override fun remove() { saved = null }
            }
            screen.makeClient = {
                object : ProClient() {
                    override fun checkRegistration(resume: Boolean) = reply
                    override fun testKey(provider: String, key: String, saved: Boolean): JSONObject {
                        if (offline) throw ProError(503)
                        return JSONObject("""{"catalog":{"provider":"$provider","voices":["a","b","c","d","e","f","g"],"writings":["c"],"reasoning":{"c":"minimum"}},"quota":{}}""")
                    }
                }
            }
            controller.setup()
            screen.toggle.performClick()
            settle { prefs.proEnabled }
            fun open() {
                screen.window.decorView.descendants().filterIsInstance<Button>()
                    .single { it.text.startsWith("BYOK") }.performClick()
                main.idle()
            }
            fun views() = getLatestDialog().window!!.decorView.descendants()
            fun button(title: String) = views().filterIsInstance<Button>().singleOrNull { it.text.toString() == title }
            open()
            views().filterIsInstance<EditText>().single().setText("synthetic")
            button("Test Connection")!!.performClick()
            fun switch() = views().filterIsInstance<Switch>().singleOrNull { it.text == "Use BYOK" }
            fun reasoning() = views().filterIsInstance<Switch>().single { it.text == "Reasoning" }
            settle { switch()?.isEnabled == true }
            assertFalse(reasoning().isChecked)
            reasoning().performClick()
            assertFalse(prefs.personal)
            assertNull(saved)
            val sheet = getLatestDialog()
            views().filterIsInstance<Button>().single { it.text.startsWith("Voice Model") }.performClick()
            views().filterIsInstance<EditText>().single().setText("B")
            val list = views().filterIsInstance<android.widget.ListView>().single()
            assertTrue(getLatestDialog().window!!.attributes.flags and android.view.WindowManager.LayoutParams.FLAG_SECURE != 0)
            assertEquals(1, list.count)
            list.performItemClick(null, 0, 0)
            main.idle()
            fun form() = sheet.window!!.decorView.descendants()
            fun activate() = form().filterIsInstance<Switch>().single { it.text == "Use BYOK" }
            shadowOf(app).denyPermissions(RECORD_AUDIO)
            activate().performClick()
            screen.onRequestPermissionsResult(1, arrayOf(RECORD_AUDIO), intArrayOf(-1))
            main.idle()
            assertTrue(sheet.isShowing)
            assertTrue(prefs.proEnabled && !prefs.personal)
            assertNull(saved)
            assertFalse(activate().isChecked)
            assertEquals("synthetic", form().filterIsInstance<EditText>().single().text.toString())
            assertTrue(form().filterIsInstance<Button>().any { it.isShown && it.text == "Open Settings" })
            shadowOf(app).grantPermissions(RECORD_AUDIO)
            activate().performClick()
            main.idle()
            assertTrue(prefs.personal && prefs.proEnabled)
            assertFalse(prefs.flag(Prefs.PRO_ENABLED))
            assertEquals("b", saved!!.getString("voice"))
            assertTrue(saved!!.getBoolean("providerPolicy"))
            assertTrue(saved!!.getBoolean("reasoning"))
            assertFalse(prefs.data.all.containsValue("synthetic"))
            open()
            val returning = getLatestDialog()
            assertTrue(switch()!!.isChecked)
            assertEquals(android.view.View.GONE, button("Test Connection")!!.visibility)
            fun voiceRow() = returning.window!!.decorView.descendants().filterIsInstance<Button>()
                .single { it.text.startsWith("Voice Model") }
            assertTrue(voiceRow().text.endsWith("B"))
            settle { voiceRow().isEnabled }
            assertTrue(reasoning().isChecked)
            val session = prefs.proSession
            reasoning().performClick()
            assertNotEquals(session, prefs.proSession)
            assertFalse(saved!!.getBoolean("reasoning"))
            voiceRow().performClick()
            views().filterIsInstance<android.widget.ListView>().single().performItemClick(null, 2, 2)
            main.idle()
            assertEquals("c", saved!!.getString("voice"))
            assertTrue(prefs.personal && prefs.proEnabled)
            returning.window!!.decorView.descendants().filterIsInstance<Switch>()
                .single { it.text == "Use BYOK" }.performClick()
            settle { !prefs.personal && prefs.proEnabled }
            assertNotNull(saved)
            // An enrolled user who switched Pro off before choosing BYOK must
            // stay offline when leaving BYOK, even after a successful key test.
            screen.toggle.performClick()
            assertFalse(prefs.proEnabled)
            // Reopen a pre-disclosure OpenRouter profile against a catalog without ZDR metadata.
            assertEquals("OpenRouter", saved!!.getString("provider"))
            saved!!.remove("providerPolicy")
            offline = true
            open()
            settle { button("Retry")?.visibility == android.view.View.VISIBLE }
            assertFalse(switch()!!.isChecked)
            assertFalse(switch()!!.isEnabled)
            assertTrue(views().filterIsInstance<Button>().any { it.text.startsWith("Voice Model") && it.text.endsWith("C") })
            assertFalse(prefs.personal)
            offline = false
            button("Retry")!!.performClick()
            settle { switch()?.isEnabled == true }
            reasoning().performClick()
            main.idle()
            assertTrue(saved!!.getBoolean("reasoning"))
            switch()!!.performClick()
            main.idle()
            assertTrue(prefs.personal && prefs.proEnabled)
            assertFalse(saved!!.has("providerPolicy"))
            open()
            switch()!!.performClick()
            main.idle()
            assertFalse(prefs.personal || prefs.proEnabled)
            assertTrue(screen.toggle.isEnabled)
            assertNotNull(saved)
            // Deleting the active key must suppress even a valid invitation restore.
            screen.toggle.performClick()
            settle { prefs.proEnabled }
            open()
            settle { switch()?.isEnabled == true }
            switch()!!.performClick()
            main.idle()
            assertTrue(prefs.resumeInvitation)
            open()
            button("Delete Key")!!.performClick()
            getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            main.idle()
            assertNull(saved)
            assertFalse(prefs.personal || prefs.proEnabled)
            assertTrue(prefs.flag("proEnrolled"))
        }
    }

    @Test fun onlyLeavingZDRRequiresExplicitPolicyConsent() {
        for (policy in listOf(null, false, "true")) {
            var stored = JSONObject().put("provider", "OpenRouter").put("key", "synthetic")
                .put("voice", "a").put("writing", "c").put("providerPolicy", policy)
            Robolectric.buildActivity(ProSetup::class.java).use { controller ->
                val screen = controller.get()
                screen.credential = object : BYOKStore {
                    override fun exists() = true
                    override fun read() = stored
                    override fun save(profile: JSONObject) { stored = profile }
                    override fun remove() = error("Unexpected delete")
                }
                screen.makeClient = {
                    object : ProClient() {
                        override fun testKey(provider: String, key: String, saved: Boolean) =
                            JSONObject("""{"catalog":{"provider":"OpenRouter","voices":["a","b","d"],"writings":["c"],
                                "reasoning":{"c":"optional"},"zdr":{"voices":["a","d"],"writings":["c"]}},"quota":{}}""")
                    }
                }
                controller.setup()
                screen.window.decorView.descendants().filterIsInstance<Button>()
                    .single { it.text.startsWith("BYOK") }.performClick()
                val sheet = getLatestDialog()
                fun voice() = sheet.window!!.decorView.descendants().filterIsInstance<Button>()
                    .single { it.text.startsWith("Voice Model") }
                settle { voice().isEnabled }
                for (enabled in listOf(true, false, true)) {
                    sheet.window!!.decorView.descendants().filterIsInstance<Switch>()
                        .single { it.text == "Reasoning" }.performClick()
                    main.idle()
                    assertEquals(enabled, stored.getBoolean("reasoning"))
                    assertEquals(policy as? Boolean, stored.opt("providerPolicy"))
                }
                fun choose(index: Int) {
                    voice().performClick()
                    getLatestDialog().window!!.decorView.descendants()
                        .filterIsInstance<android.widget.ListView>().single().performItemClick(null, index, index.toLong())
                    main.idle()
                }
                choose(2)
                for (decision in listOf(AlertDialog.BUTTON_NEGATIVE, AlertDialog.BUTTON_POSITIVE)) {
                    choose(1)
                    assertEquals("d", stored.getString("voice"))
                    assertEquals(policy as? Boolean, stored.opt("providerPolicy"))
                    getLatestAlertDialog().getButton(decision).performClick()
                    main.idle()
                }
                assertEquals("b", stored.getString("voice"))
                assertEquals(true, stored.opt("providerPolicy"))
                assertTrue(stored.getBoolean("reasoning"))
                assertFalse(prefs.personal || prefs.proEnabled)
            }
        }
    }

    @Test fun deletingKeyCancelsLookupBeforeStorageAndKeepsTheErrorOnLateSuccess() {
        for (deletedFile in listOf(false, true)) {
            var exists = true
            var cancelled = false
            var cancelledAtRemoval = false
            val waiting = CountDownLatch(1)
            val replyAllowed = CountDownLatch(1)
            lateinit var lookup: Thread
            Robolectric.buildActivity(ProSetup::class.java).use { controller ->
                val screen = controller.get()
                screen.credential = object : BYOKStore {
                    override fun exists() = exists
                    override fun read() = JSONObject().put("provider", "OpenRouter").put("key", "synthetic")
                        .put("voice", "a").put("writing", "b").also { check(exists) }
                    override fun save(profile: JSONObject) = error("Unexpected save")
                    override fun remove() {
                        cancelledAtRemoval = cancelled
                        exists = !deletedFile
                        error("Interrupted deletion")
                    }
                }
                screen.makeClient = {
                    object : ProClient() {
                        override fun cancel() { cancelled = true }
                        override fun testKey(provider: String, key: String, saved: Boolean): JSONObject {
                            lookup = Thread.currentThread()
                            waiting.countDown()
                            check(replyAllowed.await(10, TimeUnit.SECONDS))
                            return JSONObject("""{"catalog":{"provider":"OpenRouter","voices":["a"],"writings":["b"]}}""")
                        }
                    }
                }
                controller.setup()
                val revision = prefs.personalRevision
                screen.window.decorView.descendants().filterIsInstance<Button>()
                    .single { it.text.startsWith("BYOK") }.performClick()
                val sheet = getLatestDialog()
                val content = sheet.window!!.decorView
                try {
                    assertTrue(waiting.await(5, TimeUnit.SECONDS))
                    content.descendants().filterIsInstance<Button>().single { it.text.toString() == "Delete Key" }.performClick()
                    getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
                    main.idle()
                } finally { replyAllowed.countDown() }
                lookup.join(5000)
                assertFalse(lookup.isAlive)
                main.idle()
                assertTrue(cancelledAtRemoval)
                assertEquals(!deletedFile, sheet.isShowing)
                assertEquals(deletedFile, prefs.personalRevision != revision)
                val visible = if (deletedFile) screen.window.decorView else content
                assertTrue(visible.descendants().filterIsInstance<android.widget.TextView>()
                    .any { it.isShown && it.text == screen.getString(R.string.pro_key_delete_failed) })
                if (!deletedFile) assertTrue(content.descendants().filterIsInstance<Button>()
                    .single { it.text.toString() == "Retry" }.isShown)
                assertFalse(prefs.personal || prefs.proEnabled)
            }
        }
    }

    @Test fun staleSetupCannotRestoreAKeyDeletedInAnotherWindow() {
        shadowOf(app).grantPermissions(RECORD_AUDIO)
        var saved: JSONObject? = JSONObject().put("provider", "OpenRouter").put("key", "synthetic")
            .put("voice", "a").put("writing", "b").put("providerPolicy", true)
        val store = object : BYOKStore {
            override fun exists() = saved != null
            override fun read() = checkNotNull(saved)
            override fun save(profile: JSONObject) { saved = profile }
            override fun remove() { saved = null }
        }
        fun open() = Robolectric.buildActivity(ProSetup::class.java).apply {
            get().credential = store
            get().makeClient = {
                object : ProClient() {
                    override fun testKey(provider: String, key: String, saved: Boolean) =
                        JSONObject("""{"catalog":{"provider":"OpenRouter","voices":["a"],"writings":["b"]}}""")
                }
            }
            setup()
            get().window.decorView.descendants().filterIsInstance<Button>()
                .single { it.text.startsWith("BYOK") }.performClick()
        }
        fun views() = getLatestDialog().window!!.decorView.descendants()
        fun toggle() = views().filterIsInstance<Switch>().single { it.text == "Use BYOK" }
        open().use {
            settle { toggle().isEnabled }
            val old = toggle()
            val session = prefs.proSession
            open().use {
                views().filterIsInstance<Button>().single { it.text.toString() == "Delete Key" }.performClick()
                getLatestAlertDialog().getButton(AlertDialog.BUTTON_POSITIVE).performClick()
                main.idle()
                assertNull(saved)
                assertEquals(session, prefs.proSession) // The deleted profile was inactive.
            }
            old.performClick()
            main.idle()
            assertNull(saved)
            assertFalse(prefs.personal || prefs.proEnabled)
        }
    }

    @Test fun quotaKeepsKeyLimitsSeparateFromUsageAndSharedExhaustion() {
        val missing = quotaDisplay(JSONObject().put("usage", 2), true)
        assertTrue(missing.unknown)
        assertFalse(missing.balance.contains("$"))
        assertNull(missing.fraction)
        val key = JSONObject().put("limit", 10).put("limit_remaining", 5.237).put("effective_budget", 0)
        val limited = quotaDisplay(key.put("limit_reset", "weekly"), true)
        assertTrue(limited.balance.contains("$0.00"))
        assertTrue(limited.exhausted)
        assertEquals(0.0, limited.fraction)
        assertFalse(limited.balance.contains("$5.24"))
        assertTrue(limited.reset.isEmpty())
        val lowerKey = quotaDisplay(key.put("effective_budget", 6).put("effectiveResetAt", 86400), true)
        assertTrue(lowerKey.balance.endsWith("$5.24"))
        assertTrue(lowerKey.reset.contains("အပတ်စဉ်"))
        val same = quotaDisplay(key.put("limit_remaining", 6), true)
        assertEquals(1, same.balance.count { it == '$' })
        assertTrue(same.reset.isNotBlank())
        assertEquals(quotaDisplay(JSONObject().put("effective_budget", 6).put("effectiveResetAt", 86400), true).reset, same.reset)
        val small = quotaDisplay(JSONObject().put("effective_budget", 0.009), true)
        assertTrue(small.balance.endsWith("< $0.01"))
        assertFalse(small.exhausted)
        assertNull(small.fraction)
        val cent = quotaDisplay(JSONObject().put("limit_remaining", 0.01).put("effective_budget", 5), true)
        assertTrue(cent.balance.endsWith("$0.01"))
        assertFalse(cent.balance.contains("<"))
        val managed = JSONObject().put("percent", 75).put("resetAt", 86400)
        val normal = quotaDisplay(managed, false)
        assertTrue(normal.balance.contains("75%"))
        assertEquals(0.75, normal.fraction)
        assertTrue(normal.reset.isNotBlank())
        assertTrue(normal.warning.isEmpty())
        assertTrue(quotaDisplay(managed.put("shared", true), false).warning.isNotEmpty())
    }

    @Test fun proOfferSurvivesAnUnsuccessfulAttemptButNeverReturnsAfterDismissalOrUse() {
        assertTrue(prefs.shouldOfferPro())
        prefs.managedEnrolled = false
        assertTrue(Prefs(app).shouldOfferPro())
        prefs.dismissProOffer()
        assertFalse(Prefs(app).shouldOfferPro())

        for (history in listOf("proEnrolled", "proVoice", "personalVoice", Prefs.PERSONAL, Prefs.PRO_ENABLED)) {
            prefs.data.edit().clear().apply {
                when (history) {
                    "proVoice", "personalVoice" -> putString(history, "Voice")
                    else -> putBoolean(history, history != Prefs.PERSONAL)
                }
            }.apply()
            assertFalse(history, prefs.shouldOfferPro())
            prefs.data.edit().remove(history).apply()
            assertFalse(history, Prefs(app).shouldOfferPro())
        }
    }

    @Test fun onboardingShortcutOpensOnlyTheLocalConfirmation() {
        val intent = android.content.Intent(app, ProSetup::class.java).putExtra(ProSetup.FROM_SETUP, true)
        Robolectric.buildActivity(ProSetup::class.java, intent).use {
            val screen = it.get()
            screen.makeClient = { error("No registration before confirmation") }
            it.setup()
            val prompt = getLatestAlertDialog()
            assertTrue(prompt.isShowing)
            assertFalse(prompt.window!!.decorView.descendants().any { it is EditText })
            prompt.cancel()
            assertFalse(screen.toggle.isChecked)
            assertFalse(prefs.proEnabled)
            assertNull(shadowOf(screen).lastRequestedPermission)
        }
    }

    @Test fun automaticAccessWaitsForConsentAndRetriesWithoutAnInvite() {
        shadowOf(app).grantPermissions(RECORD_AUDIO)
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val screen = it.get()
            var attempts = 0
            screen.makeClient = {
                object : ProClient() {
                    override fun activatePublic(): JSONObject {
                        if (++attempts == 1) throw ProError(503)
                        return reply
                    }
                }
            }
            screen.toggle.performClick()
            getLatestAlertDialog().cancel()
            assertEquals(0, attempts)
            assertFalse(prefs.proEnabled)
            screen.toggle.performClick()
            val prompt = getLatestAlertDialog()
            val enable = prompt.getButton(AlertDialog.BUTTON_POSITIVE)
            enable.performClick()
            settle { enable.isEnabled }
            assertFalse(prefs.proEnabled)
            assertTrue(prompt.isShowing)
            assertFalse(prompt.window!!.decorView.descendants().any { it is EditText })
            enable.performClick()
            settle { prefs.proEnabled }
            assertEquals(2, attempts)
            assertFalse(prompt.isShowing)
        }
    }

    @Test fun byokActivationOnlyEchoesTheChallengeWithTheSigningKey() {
        val request = JSONObject().put("op", "personalChallenge").put("publicKey", "fixture")
        val challenge = JSONObject().put("attest", false).put("challenge", "ab".repeat(32))
        val activation = ProClient.personalActivation(request, challenge)
        assertEquals("personalActivate", activation.getString("op"))
        assertEquals("ab".repeat(32), activation.getString("challenge"))
        assertEquals(setOf("op", "publicKey", "challenge"), activation.keys().asSequence().toSet())
        assertEquals(ProProblem.BYOK_REGISTRATION, assertThrows(ProError::class.java) {
            ProClient.personalActivation(request, challenge.put("attest", true))
        }.problem)
    }

    @Test fun proNoticesUseOnlyRecognizedReasonsAndKeepKeyboardCopyShort() {
        assertEquals(ProProblem.VOICE_MODEL, ProProblem.from(406, "voice_model"))
        assertEquals(ProProblem.VOICE_OUTPUT, ProProblem.from(503, "voice_output"))
        assertEquals(ProProblem.TEXT_OUTPUT, ProProblem.from(503, "text_output"))
        assertEquals(ProProblem.NO_TEXT, ProProblem.from(406, "no_text"))
        assertEquals(ProProblem.PROVIDER_ACCESS, ProProblem.from(424, "provider_access"))
        assertEquals(ProProblem.PROVIDER_QUOTA, ProProblem.from(402, "provider_quota"))
        assertEquals(ProProblem.REGISTRATION_RETRY, ProProblem.from(422, "retry_registration"))
        assertEquals(ProProblem.VERIFICATION, ProProblem.from(401, "voice_model"))
        assertEquals(ProProblem.MODEL_UNAVAILABLE, ProProblem.from(406, "untrusted"))
        for (problem in ProProblem.entries) {
            assertFalse(problem.explanation("untrusted").contains("untrusted"))
            assertTrue(problem.compact.isNotBlank() && '\n' !in problem.compact)
            assertTrue(problem.compact.length < problem.explanation().length)
        }
    }

    @Test fun recoveryAndByokRemainAvailableAfterFailedDeviceProof() {
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val screen = it.get()
            screen.makeClient = {
                object : ProClient() {
                    override fun activatePublic(): JSONObject = throw ProError(422)
                }
            }
            screen.toggle.performClick()
            val prompt = getLatestAlertDialog()
            prompt.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            settle { getLatestAlertDialog() !== prompt }
            val codeSheet = getLatestAlertDialog()
            val window = codeSheet.window!!
            assertTrue(window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            val code = window.decorView.descendants().filterIsInstance<EditText>().single()
            code.setText("PRIVATE-CODE")
            fun alternative(label: String) = window.decorView.descendants()
                .filterIsInstance<Button>().single { it.text == label && it.isShown }
            alternative("Request Invite Code").performClick()
            val email = shadowOf(screen).nextStartedActivity
            assertEquals(Intent.ACTION_SENDTO, email.action)
            assertTrue(email.dataString!!.startsWith("mailto:eimg@fairwayweb.com?subject="))
            assertFalse(email.toUri(0).contains("PRIVATE-CODE"))

            // No mail handler installed. Copy only the support address and keep the form open.
            shadowOf(app).checkActivities(true)
            try {
                alternative("Request Invite Code").performClick()
                val fallback = getLatestAlertDialog()
                assertNotSame(codeSheet, fallback)
                fallback.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
                main.idle()
                val clipboard = screen.getSystemService(ClipboardManager::class.java)
                assertEquals("eimg@fairwayweb.com", clipboard.primaryClip!!.getItemAt(0).text)
            } finally {
                shadowOf(app).checkActivities(false)
            }
            assertTrue(codeSheet.isShowing)
            alternative("Use Your Own API Key").performClick()
            main.idle()
            assertFalse(codeSheet.isShowing)
            assertTrue(code.text.isEmpty())
            assertTrue(getLatestDialog().window!!.decorView.descendants().any { it is ProviderRow })
            assertFalse(prefs.proEnabled || prefs.personal)
        }
    }

    @org.robolectric.annotation.Config(sdk = [26, 35])
    @Test fun registrationSurvivesPermissionDenialAndDisabling() {
        shadowOf(app).denyPermissions(RECORD_AUDIO)
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val screen = it.get()
            var checks = 0
            screen.makeClient = {
                object : ProClient() {
                    override fun activatePublic(): JSONObject = throw ProError(428)
                    override fun activate(code: String) = reply
                    override fun checkRegistration(resume: Boolean): JSONObject {
                        check(resume)
                        checks++
                        return reply
                    }
                }
            }
            val toggle = screen.toggle
            toggle.performClick()
            val prompt = getLatestAlertDialog()
            assertFalse(prompt.window!!.decorView.descendants().any { it is EditText })
            prompt.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            settle { getLatestAlertDialog() !== prompt }
            val sheet = getLatestAlertDialog()
            val invitation = sheet.window!!.decorView.descendants().filterIsInstance<EditText>().single()
            invitation.requestFocus()
            invitation.onEditorAction(android.view.inputmethod.EditorInfo.IME_ACTION_DONE)
            assertFalse(invitation.hasFocus())
            val input = invitation.onCreateInputConnection(android.view.inputmethod.EditorInfo())!!
            input.commitText("A".repeat(49), 1)
            assertTrue(invitation.text.isEmpty())
            input.commitText("B".repeat(48), 1)
            assertEquals(48, invitation.length())
            invitation.selectAll()
            input.commitText("C".repeat(49), 1)
            assertEquals("B".repeat(48), invitation.text.toString())
            invitation.setText("SAMPLE")
            sheet.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            settle { shadowOf(screen).lastRequestedPermission != null }
            screen.onRequestPermissionsResult(1, arrayOf(RECORD_AUDIO), intArrayOf(-1))
            assertFalse(prefs.proEnabled)
            assertFalse(prefs.data.all.containsValue("SAMPLE"))
            shadowOf(app).grantPermissions(RECORD_AUDIO)
            toggle.performClick()
            settle { toggle.isChecked }
            toggle.performClick()
            assertTrue(prefs.keyboardDictation)
            assertFalse(prefs.proEnabled)
            toggle.performClick()
            settle { prefs.proEnabled }
            assertEquals(2, checks)
            assertFalse(sheet.isShowing)
        }
    }

    @Test fun previouslyDisabledInstallationRetriesUntilRegistrationIsLost() {
        prefs.data.edit().putString("proVoice", "Voice").apply()
        shadowOf(app).grantPermissions(RECORD_AUDIO)
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val screen = it.get()
            val toggle = screen.toggle
            for (status in listOf(0, 401, 402, 423, 503, 410)) {
                screen.makeClient = {
                    object : ProClient() {
                        override fun checkRegistration(resume: Boolean): JSONObject = throw ProError(status)
                    }
                }
                assertTrue(getLatestAlertDialog()?.isShowing != true)
                toggle.performClick()
                settle { toggle.isEnabled }
                assertFalse(toggle.isChecked)
                assertFalse(prefs.proEnabled)
            }
            assertTrue(getLatestAlertDialog().isShowing)
            getLatestAlertDialog().cancel()
            toggle.performClick()
            assertTrue(getLatestAlertDialog().isShowing)
        }
    }

    @Test fun statusRejectionCannotDisableANewerActivationOfTheSameSource() {
        prefs.proEnabled = true
        Robolectric.buildActivity(ProSetup::class.java).use {
            val started = CountDownLatch(1)
            val respond = CountDownLatch(1)
            lateinit var worker: Thread
            it.get().makeClient = {
                object : ProClient() {
                    override fun checkRegistration(resume: Boolean): JSONObject {
                        worker = Thread.currentThread()
                        started.countDown()
                        check(respond.await(5, TimeUnit.SECONDS))
                        throw ProError(410)
                    }
                }
            }
            it.setup()
            assertTrue(started.await(2, TimeUnit.SECONDS))
            prefs.proEnabled = false
            prefs.proEnabled = true
            respond.countDown()
            worker.join(2000)
            assertFalse(worker.isAlive)
            main.idle()
            assertTrue(prefs.proEnabled)
            assertTrue(prefs.flag("proEnrolled"))
            assertTrue(getLatestAlertDialog()?.isShowing != true)
        }
    }

    @Test fun permissionResultCannotOverrideANewerOptOut() {
        checkLateGrant {
            // Another settings instance enabled Pro, then switched it off.
            prefs.proEnabled = true
            prefs.proEnabled = false
        }
    }

    @Test fun permissionResultRespectsTurningOffKeyboardDictation() {
        checkLateGrant { prefs.keyboardDictation = false }
        assertFalse(prefs.keyboardDictation)
    }

    private fun checkLateGrant(change: () -> Unit) {
        shadowOf(app).denyPermissions(RECORD_AUDIO)
        prefs.set("proEnrolled", true)
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val screen = it.get()
            screen.makeClient = {
                object : ProClient() {
                    override fun checkRegistration(resume: Boolean) = reply
                }
            }
            screen.toggle.performClick()
            settle { shadowOf(screen).lastRequestedPermission != null }
            change()
            shadowOf(app).grantPermissions(RECORD_AUDIO)
            screen.onRequestPermissionsResult(1, arrayOf(RECORD_AUDIO), intArrayOf(0))
            assertFalse(prefs.proEnabled)
            assertFalse(screen.toggle.isChecked)
        }
    }

    @Test fun disablingDuringStatusRefreshIgnoresLateRejection() {
        prefs.proEnabled = true
        Robolectric.buildActivity(ProSetup::class.java).use {
            val screen = it.get()
            val started = CountDownLatch(1)
            val cancelled = CountDownLatch(1)
            lateinit var worker: Thread
            screen.makeClient = {
                object : ProClient() {
                    override fun checkRegistration(resume: Boolean): JSONObject {
                        worker = Thread.currentThread()
                        started.countDown()
                        cancelled.await(5, TimeUnit.SECONDS)
                        throw ProError(410)
                    }
                    override fun cancel() { cancelled.countDown() }
                }
            }
            it.setup()
            assertTrue(started.await(2, TimeUnit.SECONDS))
            screen.toggle.performClick()
            assertEquals(0L, cancelled.count)
            worker.join(2000)
            assertFalse(worker.isAlive)
            main.idle()
            assertFalse(prefs.proEnabled)
            assertTrue(getLatestAlertDialog()?.isShowing != true)
        }
    }
}
