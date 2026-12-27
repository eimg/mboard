package org.eimg.mboard.ui

import android.content.Context
import android.graphics.*
import android.graphics.drawable.Drawable
import androidx.exifinterface.media.ExifInterface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

internal object BoardStyle {
    // These indices are persisted. Keep display order separate from saved theme IDs.
    val names = listOf("System", "Jade", "Night tide", "Lilac", "Sand", "Graphite", "Photo",
        "Natural Light", "Natural Dark")
    const val PHOTO = 6
    const val NATURAL_LIGHT = 7
    const val NATURAL_DARK = 8
    val presets = listOf(0, NATURAL_LIGHT, NATURAL_DARK, 1, 2, 3, 4, 5)
    val palettes = listOf(
        light.copy(base = 0xffe5eaf5.toInt(), soft = 0xffcad8ef.toInt()),
        light.copy(base = 0xffb8dfd3.toInt(), soft = 0xff92c6b4.toInt(), accent = 0xff005541.toInt()),
        dark.copy(base = 0xff0b172b.toInt(), card = 0xff22334d.toInt(), soft = 0xff34496b.toInt(),
            accent = 0xff99d8ff.toInt(), onAccent = 0xff0c2847.toInt(), muted = 0xffc3d9f3.toInt()),
        light.copy(base = 0xffe7ddf7.toInt(), card = 0xfffdfaff.toInt(), soft = 0xffcebfe7.toInt(),
            ink = 0xff2d1840.toInt(), muted = 0xff615270.toInt(), accent = 0xff65408c.toInt()),
        light.copy(base = 0xffedddc5.toInt(), card = 0xfffffcf6.toInt(), soft = 0xffe3c098.toInt(),
            ink = 0xff3a261b.toInt(), muted = 0xff664939.toInt(), accent = 0xff8b421e.toInt()),
        dark.copy(base = 0xff17191e.toInt(), card = 0xff33363f.toInt(), soft = 0xff484d58.toInt(),
            ink = -1, accent = 0xffffd782.toInt(), onAccent = 0xff382607.toInt()),
        dark.copy(base = 0xff102423.toInt(), card = 0xde091b1b.toInt(), soft = 0xe22c4546.toInt(),
            ink = -1, muted = 0xffd3ebe9.toInt()),
        Palette(0xffd8d9db.toInt(), -1, 0xff17181a.toInt(), 0xff4a4b4e.toInt(),
            0xff37383b.toInt(), -1, 0xffbcbec2.toInt(), 0xffa8aaad.toInt()),
        Palette(0xff1b1b1d.toInt(), 0xff414143.toInt(), 0xfffafafa.toInt(), 0xffd0d0d2.toInt(),
            0xffe5e5e7.toInt(), 0xff1b1b1d.toInt(), 0xff303032.toInt(), 0xff616163.toInt())
    )
    private val nightKeys = dark.copy(base = 0xff15181f.toInt(), card = 0xff343841.toInt(),
        soft = 0xff40516c.toInt())
    fun palette(id: Int, night: Boolean) = if (id == 0 && night) nightKeys else palettes[id]

    fun palette(id: Int, context: Context): Palette {
        // A forced app brightness shouldn't change how System looks in another app.
        val device = context.applicationContext
        if (id != 0 || !Prefs(device).systemColors) return palette(id, device.night)
        val p = device.resolvePalette()
        fun mix(a: Int, b: Int, amount: Float) = androidx.core.graphics.ColorUtils.blendARGB(a, b, amount)
        return p.copy(
            base = mix(p.base, p.accent, if (device.night) .04f else .08f),
            card = if (device.night) mix(p.card, p.ink, .08f) else p.card,
            soft = mix(p.soft, p.accent, .12f)
        )
    }

    fun crop(source: Bitmap, width: Int, height: Int, position: Int): Rect {
        val scale = max(width.toFloat() / source.width, height.toFloat() / source.height)
        val w = (width / scale).roundToInt().coerceIn(1, source.width)
        val h = (height / scale).roundToInt().coerceIn(1, source.height)
        val x = (source.width - w) * position / 100
        val y = (source.height - h) * position / 100
        return Rect(x, y, x + w, y + h)
    }
}

internal class PhotoBackground(private val photo: Bitmap, private val focus: Int) : Drawable() {
    private val brush = Paint(Paint.FILTER_BITMAP_FLAG)
    override fun draw(canvas: Canvas) {
        if (bounds.isEmpty) return
        val src = BoardStyle.crop(photo, bounds.width(), bounds.height(), focus)
        canvas.drawBitmap(photo, src, bounds, brush)
        canvas.drawRect(bounds, overlay)
    }
    override fun setAlpha(alpha: Int) { brush.alpha = alpha }
    override fun setColorFilter(filter: ColorFilter?) { brush.colorFilter = filter }
    @Deprecated("Legacy Android")
    override fun getOpacity() = PixelFormat.OPAQUE
    companion object {
        private val overlay = Paint().apply { color = 0x8810201e.toInt() }
    }
}

/** Re-encode only a bounded display copy. Do not persist source URIs or metadata. */
internal object Photos {
    private val queue = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private fun file(context: Context) = AtomicFile(context.noBackupFilesDir.resolve("board.jpg"))
    private val AtomicFile.staging get() = baseFile.resolveSibling(baseFile.name + ".new")
    private val AtomicFile.backup get() = baseFile.resolveSibling(baseFile.name + ".bak")
    private var cached: Bitmap? = null
    fun load(context: Context, result: (Bitmap?) -> Unit) {
        val app = context.applicationContext
        queue.execute {
            val bitmap = cached ?: runCatching {
                file(app).openRead().use { BitmapFactory.decodeStream(it) }
            }.getOrNull()
            cached = bitmap
            main.post { result(bitmap) }
        }
    }

    fun remove(context: Context, done: (Boolean) -> Unit) {
        val app = context.applicationContext
        queue.execute {
            cached = null
            val target = file(app)
            target.delete()
            val success = !target.baseFile.exists() && !target.staging.exists() && !target.backup.exists()
            main.post { done(success) }
        }
    }

    fun import(context: Context, uri: Uri, done: (Boolean) -> Unit) {
        val app = context.applicationContext
        queue.execute {
            val saved = runCatching {
                require(uri.scheme == "content")
                fun stream() = requireNotNull(app.contentResolver.openInputStream(uri))
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                stream().use { BitmapFactory.decodeStream(it, null, options) }
                val longest = max(options.outWidth, options.outHeight)
                require(longest in 1..60000)
                options.inJustDecodeBounds = false
                while (longest / options.inSampleSize.coerceAtLeast(1) > 2000) {
                    options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
                }
                val matrix = Matrix()
                runCatching {
                    val orientation = stream().use {
                        ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
                    }
                    if (orientation in listOf(2, 4, 5, 7)) matrix.postScale(-1f, 1f)
                    when (orientation) {
                        3, 4 -> matrix.postRotate(180f)
                        5, 8 -> matrix.postRotate(270f)
                        6, 7 -> matrix.postRotate(90f)
                    }
                }
                val bitmap = requireNotNull(stream().use { BitmapFactory.decodeStream(it, null, options) })
                val ratio = minOf(1f, 1600f / max(bitmap.width, bitmap.height))
                matrix.postScale(ratio, ratio)
                val result = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
                val target = file(app)
                val output = target.startWrite()
                val bytes = try {
                    check(result.compress(Bitmap.CompressFormat.JPEG, 88, output))
                    val size = output.channel.size()
                    target.finishWrite(output)
                    size
                } catch (failure: Throwable) {
                    target.failWrite(output)
                    throw failure
                }
                // AtomicFile may log a failed rename instead of throwing. Never
                // switch themes or cache a replacement that won't survive restart.
                if (target.staging.exists()) {
                    target.staging.delete()
                    error("Photo was not committed")
                }
                check(!target.backup.exists() && target.baseFile.isFile && bytes > 0 && target.baseFile.length() == bytes)
                cached = result
            }.isSuccess
            main.post { done(saved) }
        }
    }
}
