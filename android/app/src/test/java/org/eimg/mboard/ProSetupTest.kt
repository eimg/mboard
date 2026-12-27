package org.eimg.mboard

import android.Manifest.permission.RECORD_AUDIO
import android.app.AlertDialog
import android.os.Looper
import android.widget.EditText
import android.widget.Switch
import org.eimg.mboard.pro.ProClient
import org.eimg.mboard.pro.ProError
import org.eimg.mboard.ui.Prefs
import org.eimg.mboard.ui.ProSetup
import org.eimg.mboard.ui.quotaText
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
class ProSetupTest {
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
        fail("No registration reply")
    }

    @Test fun personalSetupNeverEnablesLegacySwitchOrStoresFailedKey() {
        prefs.set("proEnrolled", true)
        prefs.personal = true
        prefs.proEnabled = true
        assertFalse(prefs.flag(Prefs.PRO_ENABLED))
        // No local credential. The client must fail before attempting a managed operation.
        assertEquals(424, assertThrows(ProError::class.java) {
            ProClient(app).refine("synthetic", "Natural")
        }.status)
        prefs.proEnabled = false
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val screen = it.get()
            var attempts = 0
            screen.makeClient = {
                object : ProClient() {
                    override fun catalog() = JSONObject("""{"provider":"OpenRouter","voices":["v"],"writings":["w"]}""")
                    override fun personalStatus(profile: JSONObject, activate: Boolean): JSONObject {
                        check(activate && profile.getString("voice") == "v" && profile.getString("writing") == "w")
                        attempts++
                        throw ProError(424)
                    }
                }
            }
            screen.toggle.performClick()
            settle { getLatestAlertDialog()?.isShowing == true }
            val sheet = getLatestAlertDialog()
            val key = sheet.window!!.decorView.descendants().filterIsInstance<EditText>().single()
            assertFalse(key.isSaveEnabled)
            assertTrue(key.transformationMethod is android.text.method.PasswordTransformationMethod)
            val sample = "sk-or-v1-0123456789abcdef"
            key.setText(sample)
            key.onEditorAction(android.view.inputmethod.EditorInfo.IME_ACTION_DONE)
            assertEquals(0, attempts)
            sheet.getButton(AlertDialog.BUTTON_POSITIVE).performClick()
            settle { screen.toggle.isEnabled }
            assertEquals(1, attempts)
            assertTrue(key.text.isEmpty())
            assertFalse(prefs.data.all.toString().contains(sample))
            assertFalse(prefs.proEnabled)
            assertTrue(prefs.flag("proEnrolled"))
        }
    }

    @Test fun quotaKeepsKeyLimitsSeparateFromUsageAndSharedExhaustion() {
        val missing = quotaText(JSONObject().put("usage", 2), true)
        assertTrue(missing.contains("$2.0000"))
        assertFalse(missing.contains("$0.0000"))
        val key = JSONObject().put("limit_remaining", 5).put("effective_budget", 0)
        assertTrue(quotaText(key, true).contains("$5.0000"))
        assertTrue(quotaText(key, true).contains("$0.0000"))
        val managed = JSONObject().put("percent", 75).put("resetAt", 86400)
        val normal = quotaText(managed, false)
        assertTrue(normal.contains("75%"))
        assertNotEquals(normal, quotaText(managed.put("shared", true), false))
    }

    @Test fun registrationSurvivesPermissionDenialAndDisabling() {
        shadowOf(app).denyPermissions(RECORD_AUDIO)
        Robolectric.buildActivity(ProSetup::class.java).setup().use {
            val screen = it.get()
            var checks = 0
            screen.makeClient = {
                object : ProClient() {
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
            val sheet = getLatestAlertDialog()
            sheet.window!!.decorView.descendants().filterIsInstance<EditText>().single().setText("SAMPLE")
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
