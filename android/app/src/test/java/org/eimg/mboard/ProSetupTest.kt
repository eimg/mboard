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
