package org.eimg.mboard.ui

import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.R
import org.eimg.mboard.speech.Note
import org.eimg.mboard.speech.AudioState
import org.eimg.mboard.speech.NoteAudio
import org.eimg.mboard.speech.savedAudio
import org.eimg.mboard.speech.BurmeseVoice
import org.eimg.mboard.speech.ReadingLimit
import org.eimg.mboard.speech.ReadingVoices
import org.eimg.mboard.speech.SystemReading
import org.eimg.mboard.translation.Languages
import org.eimg.mboard.translation.Passage

internal fun Context.speechProgress() = ProgressBar(this, null, android.R.attr.progressBarStyleSmall).apply {
    // ProgressBar drives the rotation. Keep a full-size arc visible from the first frame.
    indeterminateDrawable = android.graphics.drawable.RotateDrawable().apply {
        drawable = context.getDrawable(R.drawable.ic_speech_progress)
    }
    indeterminateTintList = android.content.res.ColorStateList.valueOf(colors.accent)
    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    visibility = View.GONE
}

// IME contexts need a new task. Never attach the passage or clipboard contents.
private fun Context.openSpeechSettings() {
    val engine = Settings.Secure.getString(contentResolver, Settings.Secure.TTS_DEFAULT_SYNTH)
    val installer = Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA).setPackage(engine)
    for (intent in listOf(installer, Intent("com.android.settings.TTS_SETTINGS"),
                          Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))) {
        try {
            if (this !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            return
        } catch (_: ActivityNotFoundException) {
            // Some manufacturers omit the speech settings shortcut.
        } catch (_: SecurityException) {
            // The settings activity may be private on this device.
        }
    }
    Toast.makeText(this, "Search Settings for Text-to-speech and install voice data.", Toast.LENGTH_LONG).show()
}

/** The label announces state changes. The native spinner only runs during preparation. */
internal class SpeechStatus(context: Context) : LinearLayout(context) {
    private val spinner = context.speechProgress()
    private val label = context.label("", 14f, context.colors.muted).apply {
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private var needsDownload = false
    private val setup = lazy {
        context.settingRow("", icon = R.drawable.ic_read_aloud, kind = RowKind.PAGE) {
            if (needsDownload) {
                val intent = Intent(context, ReadingVoicesActivity::class.java)
                if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            } else context.openSpeechSettings()
        }.apply {
            background = context.ripple(context.colors.soft, 14)
            setTextColor(context.colors.accent)
            minimumHeight = context.dp(48)
            textSize = 15f
            setPaddingRelative(context.dp(14), context.dp(8), context.dp(12), context.dp(8))
            accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
            this@SpeechStatus.addView(this, LayoutParams(-1, -2))
        }
    }

    init {
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = context.dp(40)
        addView(spinner, LayoutParams(context.dp(20), context.dp(20)).apply { marginEnd = context.dp(8) })
        addView(label)
    }

    fun show(status: String, language: String? = null) {
        val preparing = status == BurmeseVoice.PREPARING
        visibility = if (status.isEmpty()) GONE else VISIBLE
        spinner.visibility = if (preparing) VISIBLE else GONE
        needsDownload = status == BurmeseVoice.VOICE_SETUP
        if (needsDownload || (status == SystemReading.UNAVAILABLE && language != null)) {
            label.visibility = GONE
            background = null
            setPadding(0, context.dp(4), 0, context.dp(12))
            setup.value.visibility = VISIBLE
            setup.value.text = if (needsDownload) "Choose a voice"
                else context.getString(R.string.add_speech_voice, Languages.name(requireNotNull(language)))
            return
        }
        if (setup.isInitialized()) setup.value.visibility = GONE
        label.visibility = VISIBLE
        label.text = status
        label.setTextColor(if (preparing) context.colors.accent else context.colors.muted)
        background = if (preparing) context.tile(context.colors.soft, 22) else null
        val inset = if (preparing) context.dp(12) else 0
        setPadding(inset, context.dp(6), inset, context.dp(6))
    }
}

/** Only the visible source owns a player. No speech engine per history row. */
internal class NotePlayback(private val host: MBoardActivity) {
    private var engine: BurmeseVoice? = null
    private var reader: BurmeseVoice? = null
    private val expireReader = Runnable {
        val voice = reader ?: return@Runnable
        if (host.savedAudio.reader === voice) host.savedAudio.reader = null
        reader = null
        voice.cancel()
    }

    fun closeReader() {
        stop()
        handler.removeCallbacks(expireReader)
        expireReader.run()
    }

    fun draftChanged() {
        stop()
        reader?.discardReplay()
    }

    private fun readerVoice(): BurmeseVoice {
        handler.removeCallbacks(expireReader)
        reader?.let { return it }
        // The callback always targets the current play request, never an old draft.
        val voice = BurmeseVoice(host, reader = true) { status, active ->
            if (reader != null && engine === reader) {
                listener?.invoke(status, active, reader?.paused == true)
                if (!active) release()
            }
        }
        reader = voice
        host.savedAudio.reader = voice
        return voice
    }

    private var focus: AudioFocusRequest? = null
    private var listener: ((String, Boolean, Boolean) -> Unit)? = null
    private var owner: View? = null
    var speed = 1f
        private set
    private val audio by lazy { host.getSystemService(AudioManager::class.java) }

    fun stop(target: View? = null) {
        if (target != null && target !== owner) return
        release()
        listener?.invoke("", false, false)
        listener = null
        owner = null
    }

    private fun release() {
        releaseOriginal()
        engine?.let { voice ->
            if (voice === reader) {
                voice.stopForReplay()
                handler.postDelayed(expireReader, voice.idleMillis)
            } else voice.cancel()
        }
        engine = null
        focus?.let { audio.abandonAudioFocusRequest(it) }
        focus = null
        host.savedAudio.busy(this, false)
    }

    fun play(target: View, text: String, report: (String, Boolean, Boolean) -> Unit, savedNote: Boolean = false, language: String? = null) {
        if (target === owner && engine != null) {
            engine?.toggle()
            return
        }
        stop()
        owner = target
        listener = report
        val sections = try {
            if (savedNote) Passage.sections(text, speech = true).filter { it.isNotBlank() }
            else ReadingLimit.READER.sections(text)
        } catch (e: Passage.Problem) {
            report(if (e.oversized) ReadingLimit.READER.message else e.explanation, false, false)
            return
        }
        if (sections.isEmpty()) return report("No readable text", false, false)
        if (language == null && ReadingVoices(host).selected == null) {
            report(BurmeseVoice.VOICE_SETUP, false, false)
            return
        }
        var index = 0
        if (!requestFocus()) {
            report("Couldn’t start playback. Try again.", false, false)
            return
        }
        lateinit var voice: BurmeseVoice
        voice = if (host is VoiceNotes && language == null) readerVoice() else BurmeseVoice(host) { status, active ->
            if (engine === voice) {
                if (language != null && !active && status.isEmpty() && index < sections.lastIndex) {
                    voice.play(sections[++index], language, translation = savedNote && language != null)
                } else {
                    report(status, active, voice.paused)
                    if (!active) release()
                }
            }
        }
        engine = voice
        voice.speed = speed
        voice.play(sections.first(), language, translation = savedNote && language != null,
            following = if (language == null) sections.drop(1) else emptyList())
    }

    private var original: android.media.MediaPlayer? = null
    private var ready = false
    private var noisy: android.content.BroadcastReceiver? = null
    private var updatePlayer: Runnable? = null
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    private var originalButton: ImageButton? = null
    private var paragraph: ((Int) -> Unit)? = null
    private var pendingStart = 0

    private fun releaseOriginal() {
        updatePlayer?.let(handler::removeCallbacks)
        updatePlayer = null
        original?.release()
        original = null
        ready = false
        noisy?.let { host.unregisterReceiver(it) }
        noisy = null
        originalButton = null
        paragraph?.invoke(-1)
        paragraph = null
    }

    private fun requestFocus(): Boolean {
        lateinit var request: AudioFocusRequest
        request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            .setOnAudioFocusChangeListener { change ->
                if (change < 0 && focus === request) stop()
            }.build()
        if (audio.requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        focus = request
        host.savedAudio.busy(this, true)
        return true
    }

    fun listen(slot: LinearLayout, note: Note, highlight: ((Int) -> Unit)? = null, enabled: () -> Boolean = { true }): ImageButton {
        val audio = note.audio
        if (audio == null || audio.expired()) return speaker(slot, note.body, "Read note aloud", enabled = enabled)
        return host.iconButton(R.drawable.ic_wave, "Play original recording", host.colors.muted) {
            if (enabled()) replay(slot, note, highlight = highlight)
        }
    }

    fun editor(slot: LinearLayout, note: Note, start: Int = 0) {
        val recording = note.audio ?: return
        if (recording.expired()) return
        slot.gravity = Gravity.CENTER
        slot.item(host.action("Play Original") { replay(slot, note, start, editor = true) }.apply {
            val icon = context.getDrawable(R.drawable.ic_wave)!!.mutate().apply { setTint(context.colors.accent) }
            setCompoundDrawablesRelativeWithIntrinsicBounds(icon, null, null, null)
            compoundDrawablePadding = context.dp(6)
            setPadding(context.dp(18), context.dp(6), context.dp(18), context.dp(6))
        }, 0, -2)
    }

    private fun failed(slot: LinearLayout, note: Note?, editing: Boolean) {
        stop()
        host.toastPlaybackError()
        if (note != null && !editing) {
            owner = slot
            listener = { _, _, _ -> slot.removeAllViews() }
            slot.item(host.action("Read Aloud") { playNote(slot, note.body) }, 4, -2)
        }
    }

    // A native playback error may arrive between a control event and the error callback.
    private inline fun withPlayer(player: android.media.MediaPlayer, action: () -> Unit) {
        if (original !== player || !ready) return
        try { action() } catch (_: RuntimeException) {
            stop()
            host.toastPlaybackError()
        }
    }

    private fun toggleOriginal() {
        val player = original ?: return
        withPlayer(player) {
            if (player.isPlaying) player.pause() else player.start()
            refreshToggle(player)
        }
    }

    private fun refreshToggle(player: android.media.MediaPlayer) {
        val playing = player.isPlaying
        originalButton?.apply {
            setImageResource(if (playing) R.drawable.ic_speech_pause else R.drawable.ic_speech_play)
            contentDescription = if (playing) "Pause" else "Resume"
        }
    }

    private fun MBoardActivity.toastPlaybackError() =
        Toast.makeText(this, "Couldn’t play this audio.", Toast.LENGTH_SHORT).show()

    fun replay(slot: LinearLayout, note: Note, start: Int? = null,
               highlight: ((Int) -> Unit)? = null, editor: Boolean = false) {
        val recording = note.audio ?: return
        if (recording.expired()) {
            stop()
            if (!editor) playNote(slot, note.body) else slot.removeAllViews()
            return
        }
        playFile(slot, recording, note, start, highlight, editor)
    }

    fun playSaved(slot: LinearLayout, file: java.io.File, readerControls: View? = null) {
        playFile(slot, NoteAudio(file, 0, emptyList()), null, null, null, false, readerControls)
    }

    private fun playFile(slot: LinearLayout, recording: NoteAudio, note: Note?, start: Int?,
                         highlight: ((Int) -> Unit)?, editor: Boolean, readerControls: View? = null) {
        val current = original
        if (current != null && owner === slot) {
            if (start == null) toggleOriginal() else {
                pendingStart = start
                withPlayer(current) {
                    current.seekTo(start.toLong(), android.media.MediaPlayer.SEEK_CLOSEST)
                    if (!current.isPlaying) current.start()
                    refreshToggle(current)
                }
            }
            return
        }
        stop()
        if (!requestFocus()) return host.toastPlaybackError()
        owner = slot
        pendingStart = start ?: 0
        paragraph = highlight
        val readerSpeed = speed
        if (readerControls != null) {
            // The export already includes the reader speed.
            readerControls.visibility = View.GONE
            speed = 1f
        }
        listener = { _, _, _ ->
            if (readerControls != null) {
                speed = readerSpeed
                readerControls.visibility = View.VISIBLE
            }
            slot.removeAllViews()
            if (editor && note != null) this.editor(slot, note, pendingStart)
        }
        slot.removeAllViews()
        slot.item(host.label("Loading audio…", 14f, host.colors.muted), 0)
        try {
            val player = android.media.MediaPlayer()
            original = player
            val receiver = object : android.content.BroadcastReceiver() {
                override fun onReceive(context: Context, intent: android.content.Intent) {
                    if (original === player) stop()
                }
            }
            androidx.core.content.ContextCompat.registerReceiver(host, receiver,
                android.content.IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED)
            noisy = receiver
            player.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            player.setOnErrorListener { _, _, _ ->
                if (original === player) failed(slot, note, editor)
                true
            }
            player.setOnCompletionListener { if (original === player) stop() }
            player.setOnPreparedListener {
                if (original !== player) return@setOnPreparedListener
                try {
                    ready = true
                    if (pendingStart > 0) player.seekTo(pendingStart.toLong(), android.media.MediaPlayer.SEEK_CLOSEST)
                    if (speed != 1f) player.playbackParams = player.playbackParams.setSpeed(speed)
                    player.start()
                    originalControls(player, slot, recording, note == null)
                } catch (_: Exception) { failed(slot, note, editor) }
            }
            player.setDataSource(recording.file.path)
            player.prepareAsync()
        } catch (_: Exception) { failed(slot, note, editor) }
    }

    private fun originalControls(player: android.media.MediaPlayer, slot: LinearLayout, recording: NoteAudio, saved: Boolean) = with(host) {
        val time = label("00:00", 13f, colors.muted)
        val seek = SeekBar(host).apply {
            max = player.duration
            contentDescription = if (saved) "Saved audio position" else "Recording position"
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(bar: SeekBar, value: Int, user: Boolean) {
                    if (user) time.text = durationLabel(value / 1000)
                }
                override fun onStartTrackingTouch(bar: SeekBar) {}
                override fun onStopTrackingTouch(bar: SeekBar) {
                    withPlayer(player) { player.seekTo(bar.progress.toLong(), android.media.MediaPlayer.SEEK_CLOSEST) }
                }
            })
        }
        slot.removeAllViews()
        slot.item(column().apply {
            background = tile(colors.soft, 22)
            setPadding(dp(10), dp(4), dp(10), dp(4))
            item(row().apply {
                addView(time)
                weighted(seek)
                addView(label(durationLabel(player.duration / 1000), 13f, colors.muted))
            }, 0)
            item(row().apply {
                weighted(speeds())
                originalButton = iconButton(R.drawable.ic_speech_pause, "Pause") { toggleOriginal() }
                addView(originalButton, dp(48), dp(48))
                addView(iconButton(R.drawable.ic_speech_stop, "Stop") { stop() }, dp(48), dp(48))
            }, 0)
        }, 0)
        updatePlayer = object : Runnable {
            override fun run() {
                if (original !== player) return
                if (recording.expired()) { stop(); return }
                if (!seek.isPressed) withPlayer(player) {
                    val ms = player.currentPosition
                    seek.progress = ms
                    time.text = durationLabel(ms / 1000)
                    paragraph?.invoke(recording.paragraphs.indexOfLast { it <= ms })
                }
                handler.postDelayed(this, 200)
            }
        }.also { it.run() }
    }


    fun speeds(changed: () -> Unit = {}) = host.row().apply {
        background = context.tile(context.colors.soft, 22)
        val rates = listOf(0.8f, 1f, 1.2f)
        fun paint() {
            rates.forEachIndexed { i, rate ->
                val selected = rate == speed
                (getChildAt(i) as Button).apply {
                    isSelected = selected
                    background = context.ripple(if (selected) context.colors.accent else 0, 22)
                    setTextColor(if (selected) context.colors.onAccent else context.colors.ink)
                }
            }
        }
        rates.forEach { rate ->
            weighted(context.action(if (rate == 1f) "1×" else "$rate×") {
                val previous = speed
                speed = rate
                engine?.speed = rate
                original?.let { player ->
                    withPlayer(player) {
                        val playing = player.isPlaying
                        player.playbackParams = player.playbackParams.setSpeed(rate)
                        if (!playing) player.pause()
                    }
                    if (original !== player) speed = previous
                }
                paint()
                changed()
            }.apply {
                setPadding(0, 0, 0, 0)
                minimumHeight = context.dp(44)
                textSize = 14f
            })
        }
        paint()
    }

    fun speaker(slot: LinearLayout, text: String, name: String, language: String? = null, enabled: () -> Boolean = { true }) =
        host.iconButton(R.drawable.ic_read_aloud, name) {
            if (enabled()) playNote(slot, text, language)
        }

    private fun playNote(slot: LinearLayout, text: String, language: String? = null) {
        if (slot === owner && engine != null) {
            engine?.toggle()
            return
        }
        val notice = SpeechStatus(host)
        val toggle = host.iconButton(R.drawable.ic_speech_pause, "Pause") { engine?.toggle() }
        val controls = host.row().apply {
            weighted(speeds())
            addView(toggle, host.dp(48), host.dp(48))
            addView(host.iconButton(R.drawable.ic_speech_stop, "Stop") { stop() }, host.dp(48), host.dp(48))
        }
        play(slot, text, { status, active, paused ->
            if (!active && status.isEmpty()) {
                slot.removeAllViews()
            } else {
                if (notice.parent == null) {
                    slot.removeAllViews()
                    slot.item(notice, 4, width = -2)
                    slot.item(controls, 10)
                }
                notice.show(status, language)
                controls.visibility = if (active) View.VISIBLE else View.GONE
                toggle.contentDescription = if (paused) "Resume" else "Pause"
                toggle.setImageResource(if (paused) R.drawable.ic_speech_play else R.drawable.ic_speech_pause)
            }
        }, savedNote = true, language = language)
    }
}

/** No saved instance state, database, clipboard observer or transcription dependency. */
internal class TextReader(private val host: VoiceNotes, private val playback: NotePlayback, draft: Draft) {
    data class Draft(val text: String = "", val undo: String? = null)
    private var undo = draft.undo
    private fun allowPaste(candidate: String): Boolean {
        playback.stop()
        return try {
            ReadingLimit.READER.validate(candidate)
            true
        } catch (e: Passage.Problem) {
            show(if (e.oversized) ReadingLimit.READER.message else "No readable text to paste", false, false)
            false
        }
    }

    private val slop = ViewConfiguration.get(host).scaledTouchSlop
    private var downX = 0f
    private var downY = 0f
    private var watchingDrag = false

    fun dismissKeyboardOnScroll(event: MotionEvent) {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                watchingDrag = field.hasFocus() &&
                    ViewCompat.getRootWindowInsets(field)?.isVisible(WindowInsetsCompat.Type.ime()) == true
                downX = event.x
                downY = event.y
            }
            MotionEvent.ACTION_MOVE -> if (watchingDrag) {
                val dx = kotlin.math.abs(event.x - downX)
                val dy = kotlin.math.abs(event.y - downY)
                if (maxOf(dx, dy) <= slop) return
                watchingDrag = false
                // Leave long-press selection and horizontal cursor gestures alone.
                if (dy > dx && event.eventTime - event.downTime < ViewConfiguration.getLongPressTimeout()) {
                    hideKeyboard()
                }
            }
            else -> watchingDrag = false
        }
    }

    // The listener only coordinates parent scrolling and always returns false.
    // EditText handles taps and accessibility clicks itself.
    @android.annotation.SuppressLint("ClickableViewAccessibility")
    private val field = host.reviewField("ဖတ်ပြစေလိုသော စာကို ရိုက်ထည့်ပါ သို့မဟုတ် ကူးထည့်ပါ။",
        ReadingLimit.READER.bytes, ::allowPaste, followCaretWhenUnfocused = false).apply {
        // Reject oversized playback as a whole. Never silently shorten typed input.
        filters = emptyArray()
        imeOptions = imeOptions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        // The weighted editor grows to fill larger screens. Leave room for
        // the progress label and playback controls on compact phones.
        minLines = 3
        maxLines = 12
        isVerticalScrollBarEnabled = true
        // Let EditText start a drag, then let the tab take over when the
        // finger keeps moving past either end. Leave taps and selection native.
        var previousY = 0f
        setOnTouchListener { view, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    previousY = event.y
                    view.parent.requestDisallowInterceptTouchEvent(
                        view.canScrollVertically(-1) || view.canScrollVertically(1))
                }
                MotionEvent.ACTION_MOVE -> {
                    val delta = previousY - event.y
                    if (kotlin.math.abs(delta) > slop) {
                        previousY = event.y
                        if (!view.canScrollVertically(if (delta > 0) 1 else -1))
                            view.parent.requestDisallowInterceptTouchEvent(false)
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                    view.parent.requestDisallowInterceptTouchEvent(false)
            }
            false
        }
        setLineSpacing(host.dp(7).toFloat(), 1f)
        setText(draft.text)
        setSelection(text.length)
        background = null
    }
    private val voices = ReadingVoices(host)
    private var override: String? = null
    private val language get() = (override ?: SystemReading.detect(field.text.toString())).takeUnless { it == "my" }
    private val voice = host.action("") { chooseVoice() }.apply {
        background = host.ripple(0, 22)
        setPadding(0, 0, 0, 0)
    }

    private val savedStatus = host.label("", 14f, host.colors.muted).apply {
        visibility = View.GONE
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val savedSlot = host.column()
    private val save = SaveAudioButton(host, feedback = ::hideKeyboard, changed = ::refreshSaved) { notice.show(it) }

    private fun savedEntry() = save.saved?.let { item ->
        host.savedAudio.items.firstOrNull { it.reading.id == item.id }
    }

    fun refreshSaved() {
        savedStatus.text = when (savedEntry()?.state) {
            AudioState.READY -> "Saved audio ready"
            AudioState.PREPARING -> "Preparing saved audio…"
            AudioState.WAITING -> "Saved · Waiting"
            AudioState.MISSING_VOICE, AudioState.FAILED -> "Open Saved Audio in the menu to retry."
            null -> ""
        }
        savedStatus.visibility = if (savedStatus.text.isEmpty()) View.GONE else View.VISIBLE
    }

    private fun updateSave() = save.update(field.text.toString(), voices.selected, playback.speed, readable && language == null)

    private var readable = false

    fun refreshVoice() {
        val selected = voices.selected
        val system = language
        val name = system?.let(Languages::name) ?: selected?.title ?: "Choose voice"
        val needsVoice = system == null && selected == null
        play.isEnabled = needsVoice || readable
        play.alpha = if (play.isEnabled) 1f else 0.45f
        save.button.visibility = if (language == null && !needsVoice) View.VISIBLE else View.GONE
        if (stop.visibility != View.VISIBLE) {
            playTitle.text = if (needsVoice) "Choose a voice" else "အသံထွက်ဖတ်ပါ"
            play.contentDescription = if (needsVoice) "Choose a voice" else "Read text aloud"
            playTitle.setCompoundDrawablesRelativeWithIntrinsicBounds(
                if (needsVoice) R.drawable.ic_read_aloud else R.drawable.ic_speech_play, 0, 0, 0)
        }
        voice.text = host.getString(R.string.speech_voice_menu, name)
        voice.contentDescription = "Voice, $name"
        updateSave()
    }

    private fun chooseVoice() {
        val installed = voices.installed()
        val codes = Languages.choices
        val names = listOf("Automatic") + installed.map { it.title } + codes.map { "System · ${Languages.title(it)}" }
        val selected = when (override) {
            null -> 0
            "my" -> 1 + installed.indexOfFirst { it == voices.selected }
            else -> 1 + installed.size + codes.indexOf(override)
        }
        AlertDialog.Builder(host).setTitle("Reading voice")
            .setSingleChoiceItems(names.toTypedArray(), selected) { dialog, index ->
                playback.closeReader()
                override = when {
                    index == 0 -> null
                    index <= installed.size -> { voices.select(installed[index - 1]); "my" }
                    else -> codes[index - installed.size - 1]
                }
                refreshVoice()
                dialog.dismiss()
            }
            .setNeutralButton("Manage Voices") { _, _ -> host.manageVoices() }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private val count = host.label("", 14f, host.colors.muted)
    private val notice = SpeechStatus(host)
    private val clear = host.action("Clear") {
        val old = field.text.toString()
        val restore = undo
        field.setText(restore.orEmpty())
        if (restore == null) undo = old
        refresh()
    }
    private val stop = host.iconButton(R.drawable.ic_speech_stop, "Stop") { playback.stop() }.apply {
        background = host.ripple(host.colors.soft, 26)
        visibility = View.GONE
    }
    // Keep the drawable next to the title while the full capsule remains one tap target.
    private val playTitle = host.label("", 15f, host.colors.onAccent, bold = true).apply {
        gravity = Gravity.CENTER
        compoundDrawablePadding = host.dp(6)
        compoundDrawableTintList = android.content.res.ColorStateList.valueOf(host.colors.onAccent)
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val play = object : FrameLayout(host) {
        override fun getAccessibilityClassName() = Button::class.java.name
    }.apply {
        minimumHeight = host.dp(50)
        setPadding(host.dp(12), host.dp(10), host.dp(12), host.dp(10))
        background = host.ripple(host.colors.accent, 28)
        addView(playTitle, FrameLayout.LayoutParams(-2, -2, Gravity.CENTER))
        isFocusable = true
        setOnClickListener {
            hideKeyboard()
            if (language == null && voices.selected == null) host.manageVoices()
            else {
                val ready = savedEntry()?.takeIf { it.state == AudioState.READY }
                if (ready != null && stop.visibility != View.VISIBLE) {
                    val file = ready.reading.audio(host)
                    if (file.isFile) {
                        playback.playSaved(savedSlot, file, readerControls)
                        return@setOnClickListener
                    }
                    host.savedAudio.refresh()
                }
                playback.play(field, field.text.toString(), ::show, language = language)
            }
        }
    }

    private val readerControls: LinearLayout = host.column().apply {
        item(savedStatus, 4, width = -2)
        item(context.row().apply {
            weighted(voice)
            addView(playback.speeds(::updateSave), context.dp(164), -2)
        }, 12)
        item(context.row().apply {
            weighted(play)
            addView(stop, LinearLayout.LayoutParams(context.dp(52), context.dp(52)).apply { marginStart = context.dp(8) })
            addView(save.button, LinearLayout.LayoutParams(context.dp(52), context.dp(52)).apply { marginStart = context.dp(8) })
        }, 12)
    }

    val panel = host.column().apply {
        item(context.column().apply {
            background = context.tile(context.colors.card, 20)
            item(field, 0)
            item(context.row().apply {
                setPadding(context.dp(16), 0, context.dp(4), context.dp(4))
                weighted(count)
                addView(clear.apply { background = context.ripple(0, 22) })
            }, 0)
        }, 0)
        (getChildAt(0).layoutParams as LinearLayout.LayoutParams).weight = 1f
        (field.layoutParams as LinearLayout.LayoutParams).weight = 1f
        item(notice, 12, width = -2)
        item(readerControls, 0)
        item(savedSlot, 0)
        refresh()
        refreshVoice()
        field.doAfterTextChanged {
            if (!field.hasFocus()) field.scrollTo(0, 0)
            playback.draftChanged()
            undo = null
            refresh()
        }
    }

    fun snapshot() = Draft(field.text.toString(), undo)

    fun hideKeyboard() {
        field.clearFocus()
        host.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(field.windowToken, 0)
    }

    private fun show(status: String, active: Boolean, paused: Boolean) {
        notice.show(status, language)
        stop.visibility = if (active) View.VISIBLE else View.GONE
        playTitle.text = if (!active) "အသံထွက်ဖတ်ပါ" else if (paused) "Resume" else "Pause"
        play.contentDescription = if (active) playTitle.text else "Read text aloud"
        val icon = if (active && !paused) R.drawable.ic_speech_pause else R.drawable.ic_speech_play
        playTitle.setCompoundDrawablesRelativeWithIntrinsicBounds(icon, 0, 0, 0)
    }

    private fun refresh() {
        val text = field.text.toString()
        val units = try {
            if (text.isEmpty()) 0 else ReadingLimit.READER.validate(text)
        } catch (e: Passage.Problem) {
            show(if (e.oversized) ReadingLimit.READER.message else e.explanation, false, false)
            null
        }
        if (units != null) show("", false, false)
        count.text = if (units == null) "" else String.format(java.util.Locale.US, "%,d / %,d", units, ReadingLimit.READER.units)
        readable = units != null && units > 0
        refreshVoice()
        clear.text = if (undo != null) "Undo" else "Clear"
        clear.isEnabled = undo != null || text.isNotEmpty()
    }

    fun paste() {
        var oversized = false
        val pasted = host.explicitPaste(ReadingLimit.READER.bytes) { oversized = true }
        if (pasted == null) {
            playback.stop()
            return show(if (oversized) ReadingLimit.READER.message else "No readable text to paste", false, false)
        }
        if (allowPaste(pasted) && field.text.toString() != pasted) field.setText(pasted)
    }
}
