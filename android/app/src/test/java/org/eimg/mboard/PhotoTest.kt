package org.eimg.mboard

import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.os.Looper
import androidx.exifinterface.media.ExifInterface
import org.eimg.mboard.ui.Photos
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.GraphicsMode
import org.robolectric.annotation.LooperMode
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@LooperMode(LooperMode.Mode.PAUSED)
class PhotoTest {
    @get:Rule val files = TemporaryFolder()
    private val app by lazy { RuntimeEnvironment.getApplication() }
    private fun <T> result(request: ((T) -> Unit) -> Unit): T {
        var value: T? = null
        var done = false
        request { value = it; done = true }
        val timeout = System.nanoTime() + TimeUnit.SECONDS.toNanos(20)
        while (!done && System.nanoTime() < timeout) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(8)
        }
        assertTrue("Photo worker completed", done)
        @Suppress("UNCHECKED_CAST")
        return value as T
    }

    @Test fun photoImportCannotPublishAnUncommittedPreviewAfterRenameFailure() {
        val source = files.newFile("small.jpg")
        val bitmap = Bitmap.createBitmap(48, 24, Bitmap.Config.ARGB_8888)
        source.outputStream().use { assertTrue(bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it)) }
        bitmap.recycle()
        val uri = Uri.parse("content://test.photo/small")
        shadowOf(app.contentResolver).registerInputStreamSupplier(uri) { source.inputStream() }

        // AtomicFile cannot replace a non-empty directory but finishWrite can still return.
        val target = app.noBackupFilesDir.resolve("board.jpg")
        assertTrue(target.mkdir())
        target.resolve("block").writeText("keep")
        assertFalse(result<Boolean> { Photos.import(app, uri, it) })
        assertNull(result<Bitmap?> { Photos.load(app, it) })
        assertFalse(target.resolveSibling("board.jpg.new").exists())
        assertEquals("keep", target.resolve("block").readText())
    }

    @Test fun removalMustConfirmThereAreNoStagedOrRestorablePhotos() {
        for (name in listOf("board.jpg.bak", "board.jpg.new")) {
            val blocked = app.noBackupFilesDir.resolve(name)
            assertTrue(blocked.mkdir())
            val leftover = blocked.resolve("keep")
            leftover.writeText("private")
            assertFalse(result<Boolean> { Photos.remove(app, it) })
            assertTrue(leftover.delete())
            assertTrue(result<Boolean> { Photos.remove(app, it) })
            assertFalse(blocked.exists())
        }
    }

    @Test fun stripMetadataApplyRotationAndRemovePrivateCopy() {
        val source = files.newFile("sample.jpg")
        val bitmap = Bitmap.createBitmap(1920, 960, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(Color.rgb(19, 104, 94))
        source.outputStream().use { assertTrue(bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it)) }
        bitmap.recycle()
        ExifInterface(source).apply {
            setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_ROTATE_90.toString())
            setAttribute(ExifInterface.TAG_ARTIST, "Synthetic photo fixture")
            saveAttributes()
        }
        val uri = Uri.parse("content://test.photo/ok")
        shadowOf(app.contentResolver).registerInputStreamSupplier(uri) { source.inputStream() }
        assertTrue(result<Boolean> { Photos.import(app, uri, it) })
        val target = app.noBackupFilesDir.resolve("board.jpg")
        assertTrue(target.isFile)
        val header = ExifInterface(target)
        assertNull(header.getAttribute(ExifInterface.TAG_ARTIST))
        val display = result<Bitmap?> { Photos.load(app, it) }!!
        assertEquals(1600, display.height)
        assertEquals(800, display.width)
        assertFalse(result<Boolean> { Photos.import(app, Uri.parse("file:///sample.jpg"), it) })
        assertTrue(target.isFile)
        assertTrue(result<Boolean> { Photos.remove(app, it) })
        assertFalse(target.exists())
        assertNull(result<Bitmap?> { Photos.load(app, it) })
    }
}
