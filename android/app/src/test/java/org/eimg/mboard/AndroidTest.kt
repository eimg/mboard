package org.eimg.mboard

import android.app.Activity
import android.content.pm.PackageManager
import android.content.pm.PermissionInfo
import android.os.Build
import android.view.View
import android.view.WindowManager
import android.view.inspector.WindowInspector
import android.widget.EditText
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.ExtractedTextRequest
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.SurroundingText
import org.eimg.mboard.editor.AndroidEditor
import org.eimg.mboard.engine.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowWindowManagerImpl

// WindowInspector was added in Android 10. Inspect the same display's
// attached windows through Robolectric when testing the minimum SDK.
internal fun testWindowViews(): List<View> {
    if (Build.VERSION.SDK_INT >= 29) return WindowInspector.getGlobalWindowViews()
    val manager = RuntimeEnvironment.getApplication().getSystemService(WindowManager::class.java)
    return Shadow.extract<ShadowWindowManagerImpl>(manager).views
}

// Older Robolectric images do not grant the app's own signature permission
// at install time. Verify the merged manifest before mirroring that grant.
internal fun grantLocalReceiverPermission() {
    if (Build.VERSION.SDK_INT >= 33) return
    val app = RuntimeEnvironment.getApplication()
    val permission = app.packageName + ".DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION"
    val info = app.packageManager.getPackageInfo(app.packageName, PackageManager.GET_PERMISSIONS)
    assertTrue(permission in info.requestedPermissions.orEmpty())
    assertTrue(info.permissions.orEmpty().any {
        it.name == permission && it.protectionLevel == PermissionInfo.PROTECTION_SIGNATURE
    })
    shadowOf(app).grantPermissions(permission)
}

@RunWith(RobolectricTestRunner::class)
@org.robolectric.annotation.Config(sdk = [26, 35])
class AndroidTest {
    @Test fun androidEditTextCompositionReplacementAndPrivateReadGuard() {
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        val field = EditText(activity)
        activity.setContentView(field)
        field.requestFocus()
        field.setText("A  Z")
        field.setSelection(2)
        val connection = field.onCreateInputConnection(EditorInfo())!!
        val editor = AndroidEditor({ connection }) { error("unexpected delete") }
        editor.restart(true)
        val session = Session(editor)
        session.begin(2, false)
        for (key in listOf("ေ", "က", "ျ", "ာ", "့")) {
            session.align(editor.read(96))
            session.type(key)
        }
        session.finish()
        assertEquals("A ကျော့ Z", field.text.toString())
        val edits = VerifiedEdits(editor)
        val at = editor.read(128)!!
        assertEquals(VerifiedEdits.Result.VERIFIED, edits.apply(at, "ကျော့".length, "text"))
        assertEquals("A text Z", field.text.toString())
        assertEquals(VerifiedEdits.Result.VERIFIED, edits.undo())
        assertEquals("A ကျော့ Z", field.text.toString())
        editor.restart(false, allowExplicitEdits = true)
        assertNull(editor.read(256))
        assertNull(editor.reviewDraft())
        assertNotNull(editor.readForExplicitEdit(256))
        editor.restart(false)
        assertNull(editor.readForExplicitEdit(256))
        assertNull(editor.read(256))
        assertNull(editor.draft())
    }

    @Test fun dictationDoesNotRetryAReadAfterTheHostSwitchesToAPrivateField() {
        lateinit var editor: AndroidEditor
        var reads = 0
        val connection = object : InputConnectionWrapper(null, true) {
            private fun switchField(): Nothing? {
                if (++reads > 1) throw AssertionError("Read from the new private field")
                editor.restart(false)
                return null
            }
            override fun getSurroundingText(beforeLength: Int, afterLength: Int, flags: Int): SurroundingText? = switchField()
            override fun getExtractedText(request: ExtractedTextRequest, flags: Int): android.view.inputmethod.ExtractedText? = switchField()
        }
        editor = AndroidEditor({ connection }) { error("unexpected delete") }
        editor.restart(false, allowExplicitEdits = true)
        assertNull(editor.readForExplicitEdit(256))
        assertNull(editor.readForExplicitEdit(256))
        assertEquals(1, reads)
    }
}
