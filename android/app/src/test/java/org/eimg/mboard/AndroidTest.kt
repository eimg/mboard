package org.eimg.mboard

import android.app.Activity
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
