package org.eimg.mboard.ui

import android.app.AlertDialog
import android.content.*
import android.media.AudioManager
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.*
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import org.eimg.mboard.R
import org.eimg.mboard.speech.*
import java.text.DateFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

class SavedAudioActivity : MBoardActivity() {
    companion object { const val TITLE = "သိမ်းထားသောအသံများ" }
    private val playback by lazy { NotePlayback(this) }
    private val cards = mutableMapOf<UUID, Card>()
    private val calendar by lazy { FrameLayout(this) }
    private val day = DateFormat.getDateInstance(DateFormat.LONG)
    private val time = DateFormat.getTimeInstance(DateFormat.SHORT)
    private lateinit var body: LinearLayout
    private lateinit var choose: ImageButton
    private lateinit var scroll: ScrollView
    private var filter: LocalDate? = null
    private var page = 0
    private data class Navigation(val filter: LocalDate?, val page: Int, val hasOlder: Boolean)
    private var navigation: Navigation? = null
    private var request: Pair<UUID, Action>? = null
    private enum class Action { PLAY, SHARE }
    private val route = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) { cancelRequest() }
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val root = column().apply { setBackgroundColor(colors.base) }
        edgeInsets(root)
        root.item(row().apply {
            setPadding(dp(6), dp(8), dp(6), dp(8))
            addView(iconButton(R.drawable.ic_back, "Back", colors.ink) { finish() }, dp(48), dp(48))
            weighted(label(TITLE, 18f, bold = true))
            choose = iconButton(R.drawable.ic_calendar, "Choose date") { chooseDate() }
            addView(choose, dp(48), dp(48))
            addView(speechMenu("Saved Audio options", colors.ink) {
                listOf(SpeechAction("Manage Voices", R.drawable.ic_read_aloud) { voices() },
                    SpeechAction("Clear Saved Audio", R.drawable.ic_trash, enabled = savedAudio.items.isNotEmpty(),
                        destructive = true) { confirm(savedAudio.items, all = true) })
            }, dp(48), dp(48))
        }, 0)
        body = pageColumn().apply { setPadding(dp(16), 0, dp(16), dp(32)) }
        scroll = ScrollView(this).apply {
            addView(body, FrameLayout.LayoutParams(-1, -2, Gravity.CENTER_HORIZONTAL))
        }
        root.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))
        root.addView(calendar, 0, 0)
        setContentView(root)
    }

    override fun onResume() {
        super.onResume()
        ContextCompat.registerReceiver(this, route, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            ContextCompat.RECEIVER_NOT_EXPORTED)
        savedAudio.interrupted = ::cancelRequest
        savedAudio.changed = ::refresh
        refresh()
    }

    override fun onPause() {
        savedAudio.interrupted = null
        savedAudio.changed = null
        cancelRequest()
        playback.stop()
        unregisterReceiver(route)
        super.onPause()
    }

    private fun SavedReading.date() = Instant.ofEpochMilli(created).atZone(ZoneId.systemDefault()).toLocalDate()

    private fun chooseDate() {
        cancelRequest()
        val days = savedAudio.items.map { it.reading.date() }.toSet()
        if (days.isEmpty() || calendar.childCount > 0) return
        val dismiss = { calendar.removeAllViews() }
        calendar.addView(material {
            HistoryCalendar(days, filter, dismiss, "Saved Audio by date") { date ->
                dismiss()
                showPage(0, date)
            }
        })
    }

    private fun showPage(number: Int, date: LocalDate?) {
        cancelRequest()
        playback.stop()
        page = number
        filter = date
        refresh()
        scroll.scrollTo(0, 0)
    }

    private fun refresh() {
        val items = savedAudio.items
        val days = items.map { it.reading.date() }.toSet()
        choose.visibility = if (days.size >= 7) View.VISIBLE else View.GONE
        if (filter !in days) filter = null
        val matches = if (filter == null) items else items.filter { it.reading.date() == filter }
        page = page.coerceAtMost(maxOf(0, (matches.size - 1) / 30))
        val visible = matches.drop(page * 30).take(30)
        val ids = visible.map { it.reading.id }
        if (request?.first !in ids) cancelRequest()
        // A day filter can match exactly the same 30 readings as the current page.
        val controls = Navigation(filter, page, (page + 1) * 30 < matches.size)
        if (cards.keys.toList() != ids || navigation != controls) {
            navigation = controls
            body.removeAllViews()
            val previous = cards.toMap()
            cards.clear()
            previous.filterKeys { it !in ids }.values.forEach { playback.stop(it.slot) }
            if (filter != null) body.item(action("Show all") { showPage(0, null) })
            if (page > 0) body.item(action("Newer readings") { showPage(page - 1, filter) })
            if (items.isEmpty()) {
                body.title("No saved audio yet")
                body.note("In Translate & Listen, hold the speaker and tap Save Audio. Keep MBoard open to prepare the audio offline.")
            }
            var last: LocalDate? = null
            for (entry in visible) {
                val item = entry.reading
                if (last != item.date()) body.title(day.format(item.created), 15f)
                last = item.date()
                val card = previous[item.id] ?: Card(item)
                cards[item.id] = card
                body.item(card.view, 12)
            }
            if (controls.hasOlder) body.item(action("Older readings") { showPage(page + 1, filter) })
        }
        for (entry in visible) cards[entry.reading.id]?.update(entry)
        savedAudio.problem?.let { message(it); savedAudio.problem = null }
        val pending = request ?: return
        val item = visible.firstOrNull { it.reading.id == pending.first } ?: return
        when (item.state) {
            AudioState.READY -> perform(item.reading, pending.second)
            AudioState.MISSING_VOICE, AudioState.FAILED -> cancelRequest()
            else -> Unit
        }
    }

    private fun cancelRequest() {
        val id = request?.first ?: return
        request = null
        savedAudio.cancelRequest()
        cards[id]?.showRequest(false)
    }

    private fun perform(item: SavedReading, action: Action) {
        cancelRequest()
        playback.stop()
        val entry = savedAudio.items.firstOrNull { it.reading.id == item.id } ?: return
        when (entry.state) {
            AudioState.MISSING_VOICE -> voices()
            AudioState.READY -> {
                val file = item.audio(this)
                if (!file.isFile) { savedAudio.refresh(); return message("Audio missing. Preparing again.") }
                if (action == Action.PLAY) cards[item.id]?.let { playback.playSaved(it.slot, file) }
                else share(item, audio = true)
            }
            else -> {
                request = item.id to action
                savedAudio.prioritize(item.id)
            }
        }
    }

    private fun share(item: SavedReading, audio: Boolean) {
        cancelRequest()
        try {
            val send = Intent(Intent.ACTION_SEND)
            if (audio) {
                val uri = FileProvider.getUriForFile(this, "$packageName.readings", item.audio(this))
                send.type = "audio/mp4"
                send.clipData = ClipData.newUri(contentResolver, "Reading", uri)
                send.putExtra(Intent.EXTRA_STREAM, uri)
                send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } else {
                send.type = "text/plain"
                send.putExtra(Intent.EXTRA_TEXT, item.text)
            }
            startActivity(Intent.createChooser(send, if (audio) "Share Audio" else "Share Text"))
        } catch (_: RuntimeException) { message("Couldn’t share this reading.") }
    }

    private fun confirm(entries: List<LibraryItem>, all: Boolean = false) {
        cancelRequest()
        AlertDialog.Builder(this).setTitle(if (all) "Clear saved audio?" else "Delete saved audio?")
            .setMessage("This permanently deletes the selected readings and their audio. Voice notes will stay.")
            .setNegativeButton("Cancel", null)
            .setPositiveButton("Delete") { _, _ ->
                entries.forEach { entry -> cards[entry.reading.id]?.let { playback.stop(it.slot) } }
                savedAudio.delete(entries)
            }.show()
    }

    private fun voices() {
        cancelRequest()
        startActivity(Intent(this, ReadingVoicesActivity::class.java))
    }

    private fun message(text: String) = Toast.makeText(this, text, Toast.LENGTH_SHORT).show()

    private inner class Card(private val reading: SavedReading) {
        val slot = column()
        private val play = iconButton(R.drawable.ic_wave, "Play saved audio") {
            if (request?.first == reading.id) cancelRequest() else perform(reading, Action.PLAY)
        }
        private val status = label("", 14f, colors.muted).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        private val spinner = speechProgress()
        private val retry = action("Retry") {
            cancelRequest()
            savedAudio.prioritize(reading.id)
        }
        private val manage = action("Manage Voices") { voices() }
        val view = column().apply {
            background = tile(colors.card, 22)
            setPadding(dp(16), dp(16), dp(12), dp(12))
            item(privateLabel(reading.text, 18f).apply {
                maxLines = 5
                setLineSpacing(dp(6).toFloat(), 1f)
                setOnClickListener { maxLines = if (maxLines == 5) Int.MAX_VALUE else 5 }
            }, 0)
            item(row().apply {
                val speed = if (reading.speed == 1f) "1" else reading.speed.toString()
                weighted(label(reading.voice.title + " · " + speed + "×\n" + time.format(reading.created), 13f, colors.muted))
                addView(play, dp(48), dp(48))
                addView(noteCopyButton("Copy reading", reading.text), dp(48), dp(48))
                addView(speechMenu("Reading options", colors.muted) {
                    listOf(
                        SpeechAction("Share Audio", R.drawable.ic_wave) { perform(reading, Action.SHARE) },
                        SpeechAction("Share Text", R.drawable.ic_share) { share(reading, audio = false) },
                        SpeechAction("Delete", R.drawable.ic_trash, destructive = true) {
                            savedAudio.items.firstOrNull { it.reading.id == reading.id }?.let { confirm(listOf(it)) }
                        }
                    )
                }, dp(48), dp(48))
            })
            item(row().apply {
                addView(spinner, dp(18), dp(18))
                weighted(status)
            }, 4)
            item(retry, 0, -2)
            item(manage, 0, -2)
            item(slot, 0)
            slot.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                play.visibility = if (slot.childCount == 0) View.VISIBLE else View.GONE
            }
        }

        fun showRequest(waiting: Boolean) {
            play.setImageResource(if (waiting) R.drawable.ic_close else R.drawable.ic_wave)
            play.contentDescription = if (waiting) "Cancel request" else "Play saved audio"
        }

        fun update(entry: LibraryItem) {
            showRequest(request?.first == reading.id)
            val preparing = entry.state == AudioState.PREPARING
            spinner.visibility = if (preparing) View.VISIBLE else View.GONE
            status.setPadding(if (preparing) dp(6) else 0, 0, 0, 0)
            retry.visibility = if (entry.state == AudioState.FAILED) View.VISIBLE else View.GONE
            manage.visibility = if (entry.state == AudioState.MISSING_VOICE) View.VISIBLE else View.GONE
            status.text = when (entry.state) {
                AudioState.WAITING -> "Waiting"
                AudioState.PREPARING -> "Preparing…"
                AudioState.READY -> "Ready · " + durationLabel((entry.duration / 1000).toInt())
                AudioState.MISSING_VOICE -> "Download " + reading.voice.title + " to prepare this reading."
                AudioState.FAILED -> "Couldn’t prepare audio."
            }
            val mark = when (entry.state) {
                AudioState.WAITING -> R.drawable.ic_waiting
                AudioState.READY -> R.drawable.ic_check
                else -> 0
            }
            val icon = if (mark == 0) null else getDrawable(mark)?.mutate()?.apply {
                setBounds(0, 0, dp(18), dp(18))
                setTint(if (entry.state == AudioState.WAITING) colors.muted else if (night) 0xff7ddda1.toInt() else 0xff14733c.toInt())
            }
            status.compoundDrawablePadding = dp(6)
            status.setCompoundDrawablesRelative(icon, null, null, null)
        }
    }
}
