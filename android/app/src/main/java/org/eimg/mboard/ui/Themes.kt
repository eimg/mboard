package org.eimg.mboard.ui

import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.graphics.*
import android.os.Bundle
import android.view.View
import android.widget.*
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import org.eimg.mboard.R

class Themes : MBoardActivity() {
    private val prefs by lazy { Prefs(this) }
    private lateinit var preview: Sample
    private val selection = mutableIntStateOf(0)
    private val hasPhoto = mutableStateOf(false)
    private lateinit var photoControls: LinearLayout
    private var photo: Bitmap? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        page("Themes") {
            item(material { AppearancePicker(prefs, ::recreate) })
            title("Keyboard theme")
            preview = Sample(context)
            item(preview, 14, height = dp(200))
            note("System ကို ရွေးလျှင် ဖုန်း၏ အလင်း၊ အမှောင်ပုံစံအတိုင်း ပြောင်းပေးပါမည်။")
            item(material {
                KeyboardGallery(selection.intValue, hasPhoto.value) { index ->
                    prefs.set("theme", index)
                    update()
                }
            }, 12)
            title("နောက်ခံဓာတ်ပုံ")
            note("နောက်ခံဓာတ်ပုံတစ်ပုံကိုသာ ဤစက်တွင် သိမ်းပါသည်။ ဓာတ်ပုံအသစ်ရွေးလျှင် မူလနောက်ခံကို အစားထိုးပါမည်။")
            item(action("Choose photo", true) {
                @Suppress("DEPRECATION")
                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    type = "image/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                    putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                }, 42)
            })
            photoControls = column()
            item(photoControls)
        }
        update()
        load()
    }

    private fun load() = Photos.load(this) {
        if (!isDestroyed && !isFinishing) {
            photo = it
            update()
        }
    }

    private fun update() {
        preview.style = prefs.theme
        preview.photo = photo
        preview.focus = prefs.focus
        preview.contentDescription = "Keyboard preview, " + BoardStyle.names[prefs.theme]
        preview.invalidate()
        selection.intValue = prefs.theme
        hasPhoto.value = photo != null
        photoControls.removeAllViews()
        if (photo != null) with(photoControls) {
            if (prefs.theme == BoardStyle.PHOTO) {
                note("နောက်ခံဓာတ်ပုံ နေရာချရန်")
                item(SeekBar(context).apply {
                    contentDescription = "Photo crop position"
                    max = 100
                    progress = prefs.focus
                    minimumHeight = dp(48)
                    setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                        override fun onProgressChanged(view: SeekBar, value: Int, user: Boolean) {
                            if (user) {
                                prefs.set("focus", value)
                                preview.focus = value
                                preview.invalidate()
                            }
                        }
                        override fun onStartTrackingTouch(view: SeekBar) = Unit
                        override fun onStopTrackingTouch(view: SeekBar) = Unit
                    })
                })
            }
            item(action("Remove photo") {
                AlertDialog.Builder(this@Themes).setTitle("Delete this background?")
                    .setNegativeButton("Cancel", null)
                    .setPositiveButton("Delete") { _, _ ->
                        Photos.remove(this@Themes) { success ->
                            if (success) {
                                if (prefs.theme == BoardStyle.PHOTO) prefs.set("theme", 0)
                                photo = null
                                update()
                            } else errorNotice()
                        }
                    }.show()
            })
        }
    }

    private fun errorNotice() = Toast.makeText(this, "Could not update photo", Toast.LENGTH_LONG).show()

    @Deprecated("Platform document picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 42 || resultCode != RESULT_OK) return
        val uri = data?.data ?: return
        Photos.import(this, uri) { success ->
            if (success) {
                prefs.set("theme", BoardStyle.PHOTO)
                prefs.set("focus", 50)
                load()
            } else errorNotice()
        }
    }
}

private class Sample(context: Context) : View(context) {
    var style = 0
        set(value) {
            field = value
            palette = BoardStyle.palette(value, context)
        }
    private var palette = BoardStyle.palette(0, context)
    private var backdrop: PhotoBackground? = null
    var focus = 50
        set(value) {
            field = value
            backdrop = photo?.let { PhotoBackground(it, field) }
        }
    var photo: Bitmap? = null
        set(value) {
            field = value
            backdrop = value?.let { PhotoBackground(it, focus) }
        }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private val path = Path()
    private val toolbar = listOf(R.drawable.mboard_mask, R.drawable.ic_saved_text, R.drawable.ic_hide_keyboard,
        R.drawable.ic_wand, R.drawable.ic_language, R.drawable.ic_toolbar_mic).map { context.getDrawable(it)!!.mutate() }
    private val shift = context.getDrawable(R.drawable.ic_shift_on)!!.mutate()
    private val delete = context.getDrawable(R.drawable.ic_delete)!!.mutate()
    private val letters = listOf(
        "ဆ တ န မ အ ပ က င".split(' '), "ေ ျ ိ ် ါ ့ ြ ု".split(' '),
        listOf("", "ဖ", "ထ", "ခ", "လ", "ဘ", "ည", "")
    )
    override fun onDraw(canvas: Canvas) {
        val p = palette
        val unit = width / 8.4f
        val row = height / 4.1f
        path.reset()
        path.addRoundRect(0f, 0f, width.toFloat(), height.toFloat(), context.dp(20).toFloat(), context.dp(20).toFloat(), Path.Direction.CW)
        canvas.clipPath(path)
        canvas.drawColor(p.base)
        if (style == BoardStyle.PHOTO) backdrop?.let {
            it.setBounds(0, 0, width, height)
            it.draw(canvas)
        }
        val half = context.dp(10)
        toolbar.forEachIndexed { i, icon ->
            val x = (width * (i + 0.5f) / toolbar.size).toInt()
            val y = (row * 0.5f).toInt()
            val radius = if (i == 0) context.dp(16) else half
            icon.setBounds(x - radius, y - radius, x + radius, y + radius)
            icon.setTint(p.ink)
            icon.draw(canvas)
        }
        paint.textSize = minOf(unit, row) * 0.45f
        letters.forEachIndexed { i, line -> line.forEachIndexed { j, letter ->
            val x = (j + 0.7f) * unit
            val y = (i + 1.56f) * row
            val active = i == 2 && j == 0
            paint.color = if (active) p.accent else if (i == 2 && j == 7) p.soft else p.card
            canvas.drawRoundRect(x - unit * 0.435f, y - row * 0.42f, x + unit * 0.435f,
                y + row * 0.42f, row * 0.22f, row * 0.22f, paint)
            paint.color = if (active) p.onAccent else p.ink
            if (letter.isEmpty()) {
                val icon = if (active) shift else delete
                icon.setTint(paint.color)
                icon.setBounds(x.toInt() - half, y.toInt() - half, x.toInt() + half, y.toInt() + half)
                icon.draw(canvas)
            } else canvas.drawText(keyFace(letter), x, y - (paint.ascent() + paint.descent()) / 2, paint)
        } }
    }
}
