package org.eimg.mboard.ui

import android.Manifest
import android.app.AlertDialog
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Bundle
import android.os.CancellationSignal
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.*
import androidx.activity.addCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.widget.doAfterTextChanged
import org.eimg.mboard.R
import org.eimg.mboard.speech.savedAudio
import org.eimg.mboard.speech.NoteRecording
import org.eimg.mboard.speech.Recording
import org.eimg.mboard.speech.ReadingVoices
import org.eimg.mboard.speech.VoiceUpdate
import org.eimg.mboard.speech.Note
import org.eimg.mboard.speech.Notebook
import org.eimg.mboard.speech.canRecord
import java.text.DateFormat
import java.time.Instant
import java.time.ZoneId

private const val MINIMUM_SAVED_DAYS = 7
private const val READ_ALOUD = "အသံထွက်ဖတ်ရန်"

/** Pending blocks are private. Only finalized notes go into history. */
class VoiceNotes : MBoardActivity() {
    private val tab by lazy { intent.getBooleanExtra(SPEECH_TAB, false) }
    private val playback by lazy { NotePlayback(this) }
    private var reader: TextReader? = null
    private var longReader: LongNoteReader? = null
    private var firstVisibleExpiry: Long? = null
    private var readerDraft = TextReader.Draft()
    private lateinit var paste: View
    private lateinit var notesHeading: View
    private lateinit var readerHeading: View
    private var continuousOnly = false
    private var hasContinuous = false
    private var searching = false
    private var withAudio = false
    private var cancellation: CancellationSignal? = null
    private val searchButton by lazy {
        iconButton(R.drawable.ic_search, "Search saved notes") { toggleSearch(!searching) }
    }
    private val search by lazy {
        reviewField("Search notes", 200).apply {
            isSingleLine = true
            minLines = 1
            imeOptions = EditorInfo.IME_ACTION_SEARCH or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING or
                EditorInfo.IME_FLAG_NO_EXTRACT_UI
            setOnEditorActionListener { _, action, _ ->
                if (action != EditorInfo.IME_ACTION_SEARCH) false else {
                    hideSearchKeyboard()
                    listNotes()
                    true
                }
            }
        }
    }
    private val audioFilter by lazy {
        CheckBox(this).apply {
            setText(R.string.notes_with_recording)
            setTextColor(colors.ink)
            minHeight = dp(48)
        }
    }
    private val searchQuery get() = if (searching) search.text.toString() else ""
    private val searchSlot by lazy { FrameLayout(this) }
    private val searchPanel by lazy {
        search.doAfterTextChanged {
            if (!searching) return@doAfterTextChanged
            before = Long.MAX_VALUE
            cancellation?.cancel()
            generation++
            history.visibility = View.GONE
            detail.visibility = View.GONE
            history.removeCallbacks(submitSearch)
            history.postDelayed(submitSearch, 180)
        }
        audioFilter.setOnCheckedChangeListener { _, checked ->
            withAudio = checked
            if (searching) {
                before = Long.MAX_VALUE
                listNotes()
            }
        }
        column().apply {
            item(row().apply {
                weighted(search)
                addView(iconButton(R.drawable.ic_close, "Close search") { toggleSearch(false) }, dp(48), dp(48))
            }, 0)
            item(audioFilter, 0)
        }
    }
    private val submitSearch = Runnable { if (searching) listNotes(refreshDates = false) }

    private fun hideSearchKeyboard() {
        search.clearFocus()
        getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(search.windowToken, 0)
    }

    private fun toggleSearch(open: Boolean) {
        searching = open
        before = Long.MAX_VALUE
        if (!open) {
            hideSearchKeyboard()
            search.text.clear()
            audioFilter.isChecked = false
            withAudio = false
        }
        renderRecorder()
        if (open) {
            (page.parent as? ScrollView)?.scrollTo(0, 0)
            search.requestFocus()
            search.post { if (searching) getSystemService(InputMethodManager::class.java).showSoftInput(search, 0) }
        }
        listNotes()
    }
    private var requestedContinuous = false
    private val timer by lazy { label("", 16f, colors.ink, true) }
    private var following = true
    private val goLive by lazy {
        iconButton(R.drawable.ic_down, "Return to live") {
            following = true
            revealDraft()
        }.apply { background = ripple(colors.card, 24) }
    }
    private var savedDayCount = 0
    private val hasCalendar get() = savedDayCount >= MINIMUM_SAVED_DAYS
    private lateinit var page: LinearLayout
    private lateinit var calendar: View
    private val calendarHost by lazy { FrameLayout(this) }
    private lateinit var bottomSpace: View
    private val prefs by lazy { Prefs(this) }
    private lateinit var controls: LinearLayout
    private lateinit var history: LinearLayout
    private val detail by lazy { ScrollView(this).apply { visibility = View.GONE } }
    private val cards by lazy { column() }
    private var pageNotes = emptyList<Note>()
    private var selectedNote: Long? = null
    private var splitNotes = false
    private val dock by lazy { column().apply { gravity = Gravity.CENTER } }
    private val hasHistory get() = savedDayCount > 0
    private lateinit var menuButton: View
    private lateinit var notice: TextView
    private val clearNotice = Runnable { message("") }
    private lateinit var options: LinearLayout
    internal var createRecording: (android.content.Context, (VoiceUpdate) -> Unit) -> Recording = { context, report ->
        NoteRecording(context, requestedContinuous).also { observe(it, report) }
    }
    private var recorder by mutableStateOf<Recording?>(null)
    private var recordingObserver: ((VoiceUpdate) -> Unit)? = null

    private fun observe(session: NoteRecording, report: (VoiceUpdate) -> Unit = { receive(session, it) }) {
        recordingObserver = report
        session.observer = report
    }

    // Another activity can resume before this window receives onStop.
    private fun detach(session: NoteRecording) {
        if (session.observer === recordingObserver) session.observer = null
        recordingObserver = null
    }

    private var processing = false
    private var startOnResume = false
    private val waveform by lazy { Levels(this, colors.onAccent) }
    private val live by lazy { privateLabel("", 21f).apply { gravity = Gravity.CENTER } }
    private var editor by mutableStateOf<NoteEditor?>(null)
    private var before = Long.MAX_VALUE
    private var from = 0L
    private var to = Long.MAX_VALUE
    private var generation = 0
    internal var createTranslator: () -> Translator = ::reviewTranslator
    private var inlineReview: NoteReview? = null
    private var expanded: LinearLayout? = null
    private var restoreIcon: (() -> Unit)? = null

    private fun collapse() {
        inlineReview?.stop()
        inlineReview = null
        expanded?.removeAllViews()
        expanded = null
        restoreIcon?.invoke()
        restoreIcon = null
    }

    private var pending by mutableStateOf<Save?>(null)
    private val saving get() = pending != null
    // The worker owns only the data. All observer changes and delivery happen on main.
    private class Save(val automatic: String? = null, val audioFailed: Boolean = false) {
        var complete: Boolean? = null
        var observer: (() -> Unit)? = null
        fun finish(success: Boolean) {
            complete = success
            observer?.invoke()
        }
    }
    private val day = DateFormat.getDateInstance(DateFormat.LONG)
    private val clock = DateFormat.getTimeInstance(DateFormat.SHORT)
    private class Draft(val edit: NoteEdit, val text: String, val save: Save?, val fromReader: Boolean,
                        val selectionStart: Int, val selectionEnd: Int)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        onBackPressedDispatcher.addCallback(this) { leave() }
        calendar = iconButton(R.drawable.ic_calendar, "Choose date") { chooseDay() }.apply {
            visibility = View.GONE
        }
        @Suppress("DEPRECATION")
        val retained = lastCustomNonConfigurationInstance as? Retained
        readerDraft = retained?.reader ?: TextReader.Draft()
        retained?.history?.let {
            selectedNote = it.selection
            before = it.before
            from = it.from
            to = it.to
            continuousOnly = it.continuousOnly
            searching = it.searching
            if (searching) {
                search.setText(it.query)
                withAudio = it.withAudio
                audioFilter.isChecked = withAudio
            }
        }
        if (tab) {
            prefs.set(SPEECH_TAB, true)
            tabPage(true, ::home, dock, detail) {
                item(row().apply {
                    notesHeading = brandHeading(true)
                    readerHeading = row().apply {
                        addView(iconButton(R.drawable.ic_back, "Back", colors.ink) { leave() }, dp(48), dp(48))
                        weighted(label(READ_ALOUD, 17f, colors.ink, true), gap = 4)
                    }
                    weighted(notesHeading)
                    weighted(readerHeading)
                    addView(row().apply {
                        background = tile(colors.card, 24)
                        paste = iconButton(R.drawable.ic_clipboard, "Paste") { reader?.paste() }
                        addView(paste, dp(48), dp(48))
                        addView(searchButton, dp(48), dp(48))
                        addView(calendar, dp(48), dp(48))
                        menuButton = iconButton(R.drawable.ic_overflow, "MSpeech options") { openMenu() }
                        addView(menuButton, dp(48), dp(48))
                    })
                }, 0)
                notebook()
            }
            (detail.parent as View).addOnLayoutChangeListener { _, left, _, right, _, oldLeft, _, oldRight, _ ->
                if (right - left != oldRight - oldLeft && splitNotes != useTwoPanes()) {
                    playback.stop()
                    collapse()
                    showCards()
                }
            }
        } else page("MSpeech Lite", ::leave) { notebook() }
        (page.parent as? ScrollView)?.let { scroll ->
            scroll.setOnScrollChangeListener { _, _, y, _, oldY ->
                if (recorder == null) return@setOnScrollChangeListener
                if (!scroll.canScrollVertically(1)) following = true
                else if (y < oldY) following = false
                goLive.visibility = if (following) View.GONE else View.VISIBLE
            }
        }
        val draft = retained?.note
        if (draft == null) idle() else {
            if (draft.fromReader) draft.edit.note?.let(::openLongNote)
            if (draft.save?.automatic == null) {
                review(draft.edit, draft.text)
                if (draft.selectionStart >= 0 && draft.selectionEnd >= 0)
                    editor?.field?.setSelection(draft.selectionStart, draft.selectionEnd)
            }
            draft.save?.let { observeSave(it) }
        }
        if (retained?.reading == true) switchReader(true)
    }

    private val canModify get() = editor == null && recorder == null && !saving

    private val menu = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (!canModify || reader != null) return@registerForActivityResult
        when (result.resultCode) {
            SpeechMenuActivity.SHOW_ALL, SpeechMenuActivity.SHOW_CONTINUOUS -> {
                continuousOnly = result.resultCode == SpeechMenuActivity.SHOW_CONTINUOUS
                before = Long.MAX_VALUE
                if (searching) listNotes() else resetFilter()
            }
            SpeechMenuActivity.CLEAR_NOTES -> deleteNotes(null)
            SpeechMenuActivity.DELETE_AUDIO -> deleteRecordings(null)
        }
    }

    private fun openMenu() {
        // Leaving the recorder activity stops a quick recording.
        if (!canModify) return
        playback.stop()
        reader?.hideKeyboard()
        menu.launch(Intent(this, SpeechMenuActivity::class.java).apply {
            putExtra(SpeechMenuActivity.READER, reader != null)
            putExtra(SpeechMenuActivity.HAS_HISTORY, hasHistory)
            putExtra(SpeechMenuActivity.HAS_CONTINUOUS, hasContinuous)
            putExtra(SpeechMenuActivity.CONTINUOUS_ONLY, continuousOnly)
        })
    }

    internal fun manageVoices() {
        if (!canModify) return
        playback.stop()
        reader?.hideKeyboard()
        startActivity(Intent(this, ReadingVoicesActivity::class.java))
    }

    // Observe before dispatch so the same gesture works in the draft and on the page.
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        reader?.dismissKeyboardOnScroll(event)
        return super.dispatchTouchEvent(event)
    }

    private fun switchReader(open: Boolean) {
        if (!canModify || !tab || open == (reader != null)) return
        playback.draftChanged()
        collapse()
        if (open) {
            reader = TextReader(this, playback, readerDraft).also {
                readerDraft = TextReader.Draft()
                page.item(it.panel, 16)
                (it.panel.layoutParams as LinearLayout.LayoutParams).weight = 1f
            }
        } else {
            reader?.let {
                readerDraft = it.snapshot()
                it.hideKeyboard()
                page.removeView(it.panel)
            }
            reader = null
            refreshExpiredCards()
        }
        renderRecorder()
        (page.parent as? ScrollView)?.scrollTo(0, 0)
    }

    private fun LinearLayout.notebook() {
        page = this
        options = column()
        item(options, 0)
        notice = label("", 15f, colors.accent, true).apply {
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            visibility = View.GONE
        }
        item(notice)
        controls = column()
        controls.gravity = Gravity.CENTER
        addView(controls, LinearLayout.LayoutParams(-1, -2, 1f).apply { topMargin = dp(14) })
        if (!tab) item(searchButton)
        item(searchSlot, 0)
        history = column()
        item(history)
        history.visibility = View.GONE
        bottomSpace = View(context)
        addView(bottomSpace, -1, 0)
        addView(calendarHost, 0, 0)
    }

    // Keep the query with the selected ID. Rotation must reload the same page, not
    // silently replace an older selection with the newest transcript.
    private data class HistoryPosition(val selection: Long?, val before: Long, val from: Long, val to: Long,
                                       val continuousOnly: Boolean, val searching: Boolean,
                                       val query: String, val withAudio: Boolean)
    private data class Retained(val note: Draft?, val reader: TextReader.Draft, val reading: Boolean,
                                val history: HistoryPosition)

    @Deprecated("Keep a draft in RAM only")
    override fun onRetainCustomNonConfigurationInstance(): Any {
        val field = editor?.field
        val draft = (pending?.automatic ?: field?.text?.toString())?.let {
            pending?.observer = null
            Draft(editor?.edit ?: NoteEdit(null), it, pending, longReader != null,
                field?.selectionStart ?: -1, field?.selectionEnd ?: -1)
        }
        return Retained(draft, reader?.snapshot() ?: readerDraft, reader != null,
            HistoryPosition(selectedNote, before, from, to, continuousOnly, searching, searchQuery, withAudio))
    }

    override fun onDestroy() {
        cancellation?.cancel()
        history.removeCallbacks(submitSearch)
        pending?.observer = null
        recoveryDialog?.dismiss()
        notice.removeCallbacks(expireAudio)
        editor?.dismiss()
        longReader?.dismiss()
        notice.removeCallbacks(clearNotice)
        val session = recorder
        if (session is NoteRecording) detach(session) else session?.cancel()
        super.onDestroy()
    }

    private fun observeSave(save: Save) {
        pending = save
        if (save.automatic != null) {
            live.text = save.automatic
            renderRecorder()
        }
        editor?.saving(true)
        save.observer = {
            val ok = save.complete
            if (ok != null && !isDestroyed && !isFinishing && pending === save) {
                save.observer = null
                pending = null
                editor?.saving(false)
                if (ok) {
                    selectedNote = editor?.edit?.note?.id
                    editor?.let { longReader?.saved(it.edit.body(it.field.text.toString())) }
                    idle()
                    if ((splitNotes || searching) && selectedNote != null) listNotes()
                    else {
                        resetFilter()
                        history.post { (page.parent as? ScrollView)?.scrollTo(0, 0) }
                    }
                    message(if (save.audioFailed) audioFailureMessage else "Note saved", temporary = true)
                } else {
                    save.automatic?.let { review(NoteEdit(null), it) }
                    editor?.field?.error = "စာကို မသိမ်းနိုင်သေးပါ။ ကူးယူထားပါ သို့မဟုတ် ပြန်သိမ်းပါ။"
                }
            }
        }
        save.observer?.invoke()
    }

    // The first voice can finish downloading after the user returns to the draft.
    private val voiceListener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == ReadingVoices.KEY) {
            playback.closeReader()
            reader?.refreshVoice()
        }
    }

    override fun onResume() {
        super.onResume()
        prefs.data.registerOnSharedPreferenceChangeListener(voiceListener)
        savedAudio.resume(this, changed = { reader?.refreshSaved() })
        reader?.refreshVoice()
        maintainAudio()
        updateOptions()
        val session = NoteRecording.current
        if (recorder is NoteRecording && recorder !== session) idle()
        listNotes()
        if (session != null && (canModify || recorder === session)) {
            recoveryDialog?.dismiss()
            processing = session.processing || (recorder === session && processing)
            recorder = session
            live.text = session.draft.ifBlank { getString(R.string.mic_recording) }
            observe(session)
            renderRecorder()
        } else if (session == null && canModify && reader == null && recoveryDialog?.isShowing != true) {
            val result = NoteRecording.takeResult()
            if (result != null) completed(result) else Notebook.run(this, { pendingStamp() }) {
                if (it.getOrNull() != null && canModify && reader == null && !isDestroyed && !isFinishing &&
                    NoteRecording.current == null && lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)) recover()
            }
        }
        if (startOnResume) {
            startOnResume = false
            if (canRecord()) record()
        }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= TRIM_MEMORY_RUNNING_LOW && level != TRIM_MEMORY_UI_HIDDEN) playback.closeReader()
    }

    override fun onPause() {
        savedAudio.pause(this)
        prefs.data.unregisterOnSharedPreferenceChangeListener(voiceListener)
        notice.removeCallbacks(expireAudio)
        playback.closeReader()
        collapse()
        val session = recorder
        if (session is NoteRecording) {
            if (!session.continuous && !isChangingConfigurations) session.stop()
        } else if (session != null) {
            idle()
            message("Recording cancelled", temporary = true)
        }
        super.onPause()
    }

    override fun onStop() {
        val session = recorder
        if (session is NoteRecording) {
            detach(session)
            recorder = null
            processing = false
        }
        super.onStop()
    }

    private fun message(text: String, temporary: Boolean = false) {
        notice.removeCallbacks(clearNotice)
        if (temporary) notice.postDelayed(clearNotice, 4000)
        notice.text = text
        notice.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
    }

    private fun updateOptions() {
        options.removeAllViews()
        if (!tab) options.item(action("Original Recordings") {
            if (canModify) {
                playback.stop()
                recordingSettings { deleteRecordings(null) }
            }
        })
        val allowed = canRecord()
        if (allowed || !prefs.flag("askedMic")) return
        with(options) {
            if (!shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO)) {
                item(action("Settings") {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:$packageName")))
                })
            }
        }
    }

    private fun permission() {
        prefs.set("askedMic", true)
        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 30)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != 30) return
        startOnResume = canRecord() && results.singleOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED
        message(if (canRecord()) "" else "မိုက်ခရိုဖုန်း အသုံးပြုခွင့် ပေးပါ။")
        updateOptions()
    }

    private fun idle() {
        playback.stop()
        val previous = recorder
        recorder = null
        if (previous is NoteRecording) detach(previous)
        previous?.cancel()
        processing = false
        live.text = ""
        editor?.dismiss()
        editor = null
        renderRecorder()
    }

    private fun updateDetailVisibility() {
        if (tab) detail.visibility = if (splitNotes && canModify && reader == null) View.VISIBLE else View.GONE
    }

    private fun renderRecorder() {
        updateDetailVisibility()
        val canSearch = canModify && reader == null && hasHistory
        searchButton.visibility = if (canSearch && !searching) View.VISIBLE else View.GONE
        if (canSearch && searching) {
            if (searchSlot.childCount == 0) searchSlot.addView(searchPanel)
        } else if (searchSlot.childCount != 0) {
            searchSlot.removeAllViews()
        }
        if (tab) {
            menuButton.isEnabled = canModify
            menuButton.alpha = if (canModify) 1f else .38f
            val reading = reader != null
            notesHeading.visibility = if (reading) View.GONE else View.VISIBLE
            readerHeading.visibility = if (reading) View.VISIBLE else View.GONE
            paste.visibility = if (reading) View.VISIBLE else View.GONE
            options.visibility = if (reading) View.GONE else View.VISIBLE
            if (reading) {
                calendar.visibility = View.GONE
                if (notice.visibility == View.VISIBLE) message("")
                controls.visibility = View.GONE
                dock.visibility = View.GONE
                history.visibility = View.GONE
                bottomSpace.visibility = View.GONE
                return
            }
        }
        val active = recorder != null || saving
        val compact = tab && (hasHistory || active)
        calendar.visibility = if (canModify && (hasCalendar || searching)) View.VISIBLE else View.GONE
        history.visibility = if (canModify && hasHistory) View.VISIBLE else View.GONE
        dock.visibility = when {
            editor != null || !compact -> View.GONE
            calendarHost.childCount > 0 -> View.INVISIBLE
            else -> View.VISIBLE
        }
        bottomSpace.visibility = if (editor == null && compact) View.VISIBLE else View.GONE
        controls.visibility = if (editor != null || (compact && !active)) View.GONE else View.VISIBLE
        if (editor != null) return
        controls.removeAllViews()
        dock.removeAllViews()
        (waveform.parent as? android.view.ViewGroup)?.removeView(waveform)
        val session = recorder as? NoteRecording
        if (active) {
            controls.item(live, 10)
            live.gravity = if (session?.continuous == true) Gravity.START else Gravity.CENTER
            goLive.visibility = if (following) View.GONE else View.VISIBLE
            revealDraft()
        }
        val parent = if (compact) dock else controls
        val short = resources.configuration.screenHeightDp < 440
        val diameter = when {
            compact && short -> 48
            compact -> 64
            short -> 64
            else -> 88
        }
        val ring = if (short) 4 else if (compact) 8 else 11
        val outer = diameter + 4 * ring
        val rings = FrameLayout(this).apply {
            background = tile((colors.accent and 0xffffff) or 0x0f000000, outer / 2)
            val inner = diameter + 2 * ring
            addView(View(context).apply {
                background = tile((colors.accent and 0xffffff) or 0x1a000000, inner / 2)
            }, FrameLayout.LayoutParams(dp(inner), dp(inner), Gravity.CENTER))
            val size = FrameLayout.LayoutParams(dp(diameter), dp(diameter), Gravity.CENTER)
            val inset = dp((diameter * 2) / 7)
            when {
                processing || saving -> addView(ProgressBar(context).apply {
                    background = tile(colors.accent, diameter / 2)
                    indeterminateTintList = android.content.res.ColorStateList.valueOf(colors.onAccent)
                    setPadding(inset, inset, inset, inset)
                    contentDescription = if (saving) "Saving note" else getString(R.string.mic_reading)
                }, size)
                recorder != null -> addView(waveform.apply {
                    background = ripple(colors.accent, diameter / 2)
                    setPadding(inset / 2, inset / 2, inset / 2, inset / 2)
                    contentDescription = getString(R.string.mic_stop)
                    isFocusable = true
                    setOnClickListener { stopRecording() }
                }, size)
                else -> addView(iconButton(R.drawable.ic_mic, "Record Burmese", colors.onAccent) {
                    playback.stop()
                    begin(false)
                }.apply {
                    background = ripple(colors.accent, diameter / 2)
                    scaleType = ImageView.ScaleType.FIT_CENTER
                    setPadding(inset, inset, inset, inset)
                }, size)
            }
        }
        if (active && android.animation.ValueAnimator.areAnimatorsEnabled()) {
            rings.scaleX = .85f
            rings.scaleY = .85f
            rings.animate().scaleX(1f).scaleY(1f).setDuration(260)
                .setInterpolator(android.view.animation.OvershootInterpolator(1.15f)).start()
        }
        val bottom = if (short || resources.configuration.screenWidthDp >= 600) 12 else 24
        if (compact) {
            // Keep the last line clear of the floating control without painting a footer.
            dock.setPadding(0, 0, 0, dp(bottom))
            bottomSpace.layoutParams = LinearLayout.LayoutParams(-1, dp(outer + bottom + 12))
            detail.setPadding(0, 0, 0, bottomSpace.layoutParams.height)
            detail.clipToPadding = false
        } else {
            controls.setPadding(0, dp(8), 0, dp(8))
        }
        if (!active && tab) {
            val side = if (compact || short) 48 else 52
            val gap = if (short) 12 else if (compact) 20 else 26
            val speaker = iconButton(R.drawable.ic_read_aloud, READ_ALOUD) { switchReader(true) }
            val continuous = iconButton(R.drawable.ic_infinity, "Continuous recording") { begin(true) }
            for (button in listOf(speaker, continuous)) button.background = ripple(colors.card, side / 2)
            if (compact || short) {
                parent.item(row().apply {
                    gravity = Gravity.CENTER
                    addView(speaker, dp(side), dp(side))
                    addView(rings, LinearLayout.LayoutParams(dp(outer), dp(outer)).apply {
                        marginStart = dp(gap)
                        marginEnd = dp(gap)
                    })
                    addView(continuous, dp(side), dp(side))
                }, 0)
            } else {
                parent.item(speaker, 0, dp(side), dp(side))
                parent.item(rings, gap, dp(outer), dp(outer))
                parent.item(continuous, gap, dp(side), dp(side))
            }
        } else if (session != null && compact) {
            parent.item(goLive, 0, dp(48), dp(48))
            timer.text = elapsed(session.seconds)
            parent.item(timer, 0, -2)
            if (!processing && session.continuous) {
                rings.removeView(waveform)
                parent.item(row().apply {
                    gravity = Gravity.CENTER
                    background = tile(colors.card, 36)
                    setPadding(dp(8), dp(6), dp(8), dp(6))
                    val pause = if (session.paused) R.drawable.ic_speech_play else R.drawable.ic_speech_pause
                    addView(iconButton(pause, if (session.paused) "Resume" else "Pause") {
                        session.togglePause()
                        waveform.reset()
                        renderRecorder()
                    }, dp(48), dp(48))
                    waveform.setOnClickListener(null)
                    waveform.isClickable = false
                    waveform.isFocusable = false
                    waveform.contentDescription = null
                    waveform.background = tile(colors.accent, 22)
                    addView(waveform, LinearLayout.LayoutParams(dp(96), dp(44)).apply {
                        marginStart = dp(10)
                        marginEnd = dp(10)
                    })
                    addView(iconButton(R.drawable.ic_speech_stop, "Stop", android.graphics.Color.WHITE) {
                        stopRecording()
                    }.apply { background = ripple(0xffcf353e.toInt(), 24) }, dp(48), dp(48))
                }, 4, -2)
            } else parent.item(rings, 0, dp(outer), dp(outer))
            bottomSpace.layoutParams.height = dp(outer + bottom + 48)
        } else parent.item(rings, 0, dp(outer), dp(outer))
    }

    private fun elapsed(seconds: Int): String {
        val session = recorder as? NoteRecording
        val status = when {
            session?.recovering == true -> "Recovering"
            processing -> "Finishing"
            session?.paused == true -> "Paused"
            else -> "Recording"
        }
        return "$status · ${durationLabel(seconds)}"
    }

    private fun begin(continuous: Boolean) {
        requestedContinuous = continuous
        playback.stop()
        if (canRecord()) record() else permission()
    }

    private fun leave() {
        when {
            reader != null -> switchReader(false)
            inlineReview != null -> collapse()
            saving -> message("Saving note…")
            editor != null -> discard()
            recorder is NoteRecording -> stopRecording()
            recorder != null -> idle()
            searching -> toggleSearch(false)
            else -> home()
        }
    }

    private fun home() {
        if (saving) return message("Saving note…")
        if (editor != null) return discard(::home)
        val session = recorder
        if (session is NoteRecording) {
            detach(session)
            if (!session.continuous) session.stop()
        } else session?.cancel()
        recorder = null
        if (tab) prefs.set(SPEECH_TAB, false)
        finish()
    }

    private fun discard(after: () -> Unit = {}) {
        if (saving) return
        val active = editor ?: return
        fun confirmed() {
            if (active !== editor || saving) return
            idle()
            refreshExpiredCards()
            after()
        }
        if (active.field.text.toString() == active.edit.original) return confirmed()
        AlertDialog.Builder(this).setTitle("Discard unsaved changes?")
            .setMessage("နောက်ဆုံးသိမ်းထားသော စာသာ ကျန်ပါမည်။")
            .setNegativeButton("Keep editing", null)
            .setPositiveButton("Discard") { _, _ ->
                confirmed()
            }.show()
    }

    private fun revealDraft() {
        live.post {
            if (following && live.isShown) {
                goLive.visibility = View.GONE
                val scroll = controls.parent.parent as? ScrollView ?: return@post
                scroll.scrollTo(0, scroll.getChildAt(0).height)
            }
        }
    }

    private fun record() {
        playback.closeReader()
        if (recorder != null || editor != null || saving || isFinishing) return
        collapse()
        message("")
        waveform.reset()
        live.setText(R.string.mic_recording)
        lateinit var session: Recording
        session = createRecording(this) { event -> receive(session, event) }
        following = true
        recorder = session
        renderRecorder()
        session.start()
    }

    private fun recover() {
        if (!canModify || reader != null || NoteRecording.current != null || isDestroyed || isFinishing) return
        val session = NoteRecording(this, continuous = false, recovering = true)
        recorder = session
        observe(session)
        live.setText(R.string.note_recovering)
        processing = true
        renderRecorder()
        session.start()
    }

    private fun receive(session: Recording, event: VoiceUpdate) {
        if (session !== recorder || isDestroyed || isFinishing) return
        when (event) {
            is VoiceUpdate.Meter -> {
                waveform.push(event.level)
                timer.text = elapsed(event.seconds)
            }
            is VoiceUpdate.Draft -> if (!processing || (session as? NoteRecording)?.recovering == true) {
                live.text = event.text
                revealDraft()
            }
            VoiceUpdate.Reading -> showProcessing()
            else -> {
                if (session is NoteRecording) detach(session)
                recorder = null
                processing = false
                completed(event)
            }
        }
    }

    private val audioFailureMessage = "Text saved. Couldn’t save the recording."

    // Switching to the destination app between copies should not start
    // another recovery behind the current choice or confirmation.
    private var recoveryDialog: AlertDialog? = null

    private fun AlertDialog.Builder.showRecovery(): AlertDialog {
        recoveryDialog?.dismiss()
        val dialog = show()
        recoveryDialog = dialog
        dialog.setOnDismissListener { if (recoveryDialog === dialog) recoveryDialog = null }
        return dialog
    }

    private fun copyRecordingParts(stamp: Long) {
        Notebook.run(this, {
            // Leave room for clipboard IPC. Reuse the long-note boundaries
            // so a part never ends inside a Myanmar stack or an emoji.
            buildList {
                val part = StringBuilder()
                for (section in org.eimg.mboard.translation.Passage.sections(oversizedTranscript(stamp))) {
                    if (part.length + section.length > Notebook.LIMIT / 2) {
                        add(part.toString())
                        part.clear()
                    }
                    part.append(section)
                }
                if (part.isNotEmpty()) add(part.toString())
            }
        }) { result ->
            if (isDestroyed || isFinishing || !canModify || reader != null) return@run
            val parts = result.getOrNull() ?: return@run message("Could not read the unfinished recording.")
            val labels = Array(parts.size) { "Copy part ${it + 1} of ${parts.size}" }
            val dialog = AlertDialog.Builder(this).setTitle("Copy transcript")
                .setItems(labels, null).setNegativeButton("Done", null).showRecovery()
            dialog.listView.setOnItemClickListener { _, _, index, _ -> copyPrivate(parts[index]) }
        }
    }

    private fun completed(event: VoiceUpdate) {
        idle()
        when (event) {
            is VoiceUpdate.Problem -> {
                val stamp = event.pendingStamp
                message(event.description, temporary = stamp == null)
                if (stamp != null) AlertDialog.Builder(this).setMessage(event.description)
                    .setPositiveButton(if (event.tooLong) "Copy parts…" else "Retry") { _, _ ->
                        if (event.tooLong) copyRecordingParts(stamp) else recover()
                    }
                    .setNegativeButton("Later", null)
                    .setNeutralButton("Discard…") { _, _ ->
                        AlertDialog.Builder(this).setMessage("Permanently delete the unfinished recording?")
                            .setNegativeButton("Cancel", null).setPositiveButton("Discard") { _, _ ->
                                if (NoteRecording.current == null) Notebook.run(this, { discardPending(stamp) }) {
                                    if (!isDestroyed) message(if (it.getOrNull() == true) "" else "Could not discard recording.")
                                }
                            }.showRecovery()
                    }.showRecovery()
            }
            is VoiceUpdate.Result -> {
                if (event.saved != null) {
                    selectedNote = event.saved.id
                    if (!event.saved.continuous) continuousOnly = false
                    if (searching) {
                        searching = false
                        search.text.clear()
                        audioFilter.isChecked = false
                    }
                    resetFilter()
                    (page.parent as? ScrollView)?.scrollTo(0, 0)
                    maintainAudio()
                    message(when {
                        event.audioFailed -> audioFailureMessage
                        event.interrupted -> "Recovered note · Last part may be missing"
                        else -> "Note saved"
                    }, true)
                } else if (event.text.isBlank()) {
                    message("စကားသံ မကြားရပါ။ ပြန်ပြောကြည့်ပါ။", temporary = true)
                } else {
                    val operation = Save(event.text, event.audioFailed)
                    observeSave(operation)
                    Notebook.run(applicationContext, { save(null, event.text) }) {
                        operation.finish(it.isSuccess)
                    }
                }
            }
            else -> Unit
        }
    }

    private fun showProcessing() {
        if (processing) return
        processing = true
        renderRecorder()
    }

    private fun stopRecording() {
        val session = recorder ?: return
        if (processing) return
        showProcessing()
        session.stop()
    }

    private fun review(edit: NoteEdit, draft: String = edit.original) {
        playback.stop()
        collapse()
        message("")
        editor = NoteEditor(this, edit, playback, draft, { discard() }) { body ->
            if (!saving) {
                val operation = Save()
                observeSave(operation)
                Notebook.run(this, { save(edit.note, body) }) { operation.finish(it.isSuccess) }
            }
        }.also { it.show() }
        renderRecorder()
    }

    private fun resetFilter() {
        from = 0L
        to = Long.MAX_VALUE
        before = Long.MAX_VALUE
        listNotes()
    }

    private fun dismissCalendar() {
        calendarHost.removeAllViews()
        if (tab && hasHistory && editor == null) dock.visibility = View.VISIBLE
    }

    private fun chooseDay() {
        if (searching) hideSearchKeyboard()
        playback.stop()
        val version = generation
        val zone = ZoneId.systemDefault()
        Notebook.run(this, { savedDays(zone, continuousOnly = continuousOnly) }) { result ->
            if (version != generation || isFinishing || isDestroyed || !canModify || reader != null || calendarHost.childCount > 0) return@run
            val dates = result.getOrNull()
            if (dates == null) return@run message("No saved dates available.", temporary = true)
            if (dates.isEmpty() || (!searching && dates.size < MINIMUM_SAVED_DAYS)) return@run listNotes()
            val selected = if (from == 0L) null else Instant.ofEpochMilli(from).atZone(zone).toLocalDate()
            dock.visibility = View.INVISIBLE
            calendarHost.addView(material {
                HistoryCalendar(dates, selected, ::dismissCalendar) { date ->
                    dismissCalendar()
                    from = date.atStartOfDay(zone).toInstant().toEpochMilli()
                    to = date.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
                    before = Long.MAX_VALUE
                    listNotes()
                }
            })
        }
    }

    private fun listNotes(refreshDates: Boolean = true) {
        playback.stop()
        collapse()
        val version = ++generation
        val page = before
        val start = from
        val end = to
        val only = continuousOnly
        history.removeCallbacks(submitSearch)
        cancellation?.cancel()
        val signal = if (searching) CancellationSignal() else null
        cancellation = signal
        val query = searchQuery
        val audio = withAudio
        val currentDates = if (refreshDates) null else (savedDayCount to hasContinuous)
        Notebook.run(this, {
            val notes = list(page, start, end, only, query, audio, signal, lookAhead = true)
            // A single page (or a date filter) can hide older saved days.
            if (currentDates != null) Triple(notes, currentDates.first, currentDates.second)
            else Triple(notes, savedDays(ZoneId.systemDefault(), MINIMUM_SAVED_DAYS, only).size, hasContinuous())
        }) { result ->
            if (version != generation || isFinishing || isDestroyed) return@run
            history.removeAllViews()
            pageNotes = emptyList()
            splitNotes = false
            detail.removeAllViews()
            cards.removeAllViews()
            val (matches, dayCount, anyContinuous) = result.getOrElse {
                savedDayCount = 0
                renderRecorder()
                return@run message("Cannot open notes on this device.")
            }
            val notes = matches.take(Notebook.PAGE_SIZE)
            firstVisibleExpiry = notes.mapNotNull { it.audio?.expires?.takeIf { time -> time > 0 } }.minOrNull()
            hasContinuous = anyContinuous
            if (notes.isEmpty() && page != Long.MAX_VALUE) {
                before = Long.MAX_VALUE
                return@run listNotes()
            }
            if (only && !anyContinuous) {
                continuousOnly = false
                return@run resetFilter()
            }
            with(history) {
                if (only) item(action("∞  Continuous notes    ×") {
                    continuousOnly = false
                    before = Long.MAX_VALUE
                    if (searching) listNotes() else resetFilter()
                })
                val filtered = start != 0L || page != Long.MAX_VALUE
                savedDayCount = dayCount
                renderRecorder()
                if (!hasHistory) {
                    if (searching) {
                        searching = false
                        search.text.clear()
                        audioFilter.isChecked = false
                    }
                    return@run
                }
                if (start != 0L && notes.isEmpty()) note(day.format(start))
                if (!tab || filtered) item(row().apply {
                    val showDate = !tab && (hasCalendar || searching)
                    if (showDate) weighted(action("Choose date") { chooseDay() })
                    val gap = if (showDate) 8 else 0
                    if (page != Long.MAX_VALUE && searching) {
                        weighted(action("First page") { before = Long.MAX_VALUE; listNotes() }, gap = gap)
                    } else if (filtered) {
                        weighted(action(if (searching) "All dates" else "Show all") { resetFilter() }, gap = gap)
                    } else if (!searching) weighted(action("Clear History…") { confirm(null) }, gap = gap)
                })
                if (notes.isEmpty()) note(if (searching) "No matching notes." else "No notes here.")
                item(cards, 0)
                pageNotes = notes
                showCards()
                if (matches.size > notes.size) item(action("Older notes") {
                    before = notes.last().id
                    listNotes()
                })
            }
        }
    }

    private fun useTwoPanes() = tab && pageNotes.size > 1 && tabletWindow &&
        resources.configuration.fontScale < 1.5f && (detail.parent as View).width >= dp(760)

    private fun showCards() {
        splitNotes = useTwoPanes()
        updateDetailVisibility()
        cards.removeAllViews()
        detail.removeAllViews()
        val selected = pageNotes.firstOrNull { it.id == selectedNote } ?: pageNotes.firstOrNull() ?: return
        selectedNote = selected.id
        val version = generation
        var last = ""
        for (record in pageNotes) {
            val date = day.format(record.created)
            if (date != last) cards.title(date, 16f)
            last = date
            if (!splitNotes) {
                cards.item(card(record))
                continue
            }
            val summary = column().apply {
                setPadding(dp(14), dp(12), dp(14), dp(12))
                val duration = if (record.isLong) " · " + durationLabel(record.seconds) else ""
                val kind = if (record.continuous) "∞  " else ""
                item(label(kind + clock.format(record.created) + duration, 14f, colors.muted), 0)
                val summaryText = if (record.isLong) record.preview(240) else record.body.take(240)
                item(privateLabel(summaryText, 16f).apply {
                    maxLines = 3
                    ellipsize = android.text.TextUtils.TruncateAt.END
                }, 6)
                isFocusable = true
                setOnClickListener {
                    if (version == generation && splitNotes && canModify && reader == null && !isSelected)
                        selectNote(record)
                }
            }
            summary.tag = record.id
            cards.item(summary)
        }
        if (splitNotes) selectNote(selected)
    }

    private fun selectNote(record: Note) {
        playback.stop()
        collapse()
        selectedNote = record.id
        for (i in 0 until cards.childCount) {
            val summary = cards.getChildAt(i)
            val id = summary.tag as? Long ?: continue
            summary.isSelected = id == record.id
            summary.background = ripple(if (summary.isSelected) colors.soft else colors.card, 16)
        }
        detail.removeAllViews()
        detail.addView(column().apply {
            setPadding(0, dp(16), dp(16), dp(28))
            item(card(record, full = true), 0)
        })
        detail.scrollTo(0, 0)
    }

    private fun Note.preview(limit: Int) = buildString {
        for (line in body.lineSequence().filterNot { it.isBlank() }) {
            if (isNotEmpty()) append('\n')
            append(line, 0, minOf(line.length, limit - length))
            if (length == limit) break
        }
        if (lastOrNull()?.isHighSurrogate() == true) setLength(length - 1)
    }

    private fun card(record: Note, full: Boolean = false): View = column().apply {
        val stamp = if (full) day.format(record.created) + " · " + clock.format(record.created)
            else clock.format(record.created)
        background = tile(colors.card, 24)
        setPaddingRelative(dp(16), dp(4), dp(6), dp(12))
        val audio = column()
        val version = generation
        if (record.isLong) {
            item(row().apply {
                val kind = if (record.continuous) "∞  " else ""
                weighted(label(kind + stamp + " · " + durationLabel(record.seconds), 14f, colors.muted))
                if (record.audio != null) addView(playback.listen(audio, record) {
                    canModify && version == generation && reader == null
                }, dp(48), dp(48))
                addView(speechMenu("Note options", colors.muted) { noteActions(record) }, dp(48), dp(48))
            }, 0)
            item(privateLabel(record.preview(1200), 18f).apply {
                maxLines = 7
                ellipsize = android.text.TextUtils.TruncateAt.END
                setLineSpacing(dp(6).toFloat(), 1f)
                setOnClickListener { openLongNote(record) }
            }, 0)
            item(audio, 0)
            item(action("Details") { openLongNote(record) }, 4, -2)
            return@apply
        }
        val details = column()
        var translated = record.translation != null
        fun caption() = if (translated) "View saved translation" else "Translate"
        item(row().apply {
            weighted(label(stamp, 14f, colors.muted))
            addView(playback.listen(audio, record) {
                canModify && version == generation && reader == null
            }, dp(48), dp(48))
            val button = iconButton(R.drawable.ic_translate, caption(), colors.muted) {}
            button.setOnClickListener {
                if (!canModify || version != generation || isFinishing) return@setOnClickListener
                val closing = expanded === details
                collapse()
                if (closing) return@setOnClickListener
                expanded = details
                button.contentDescription = "Hide translation"
                button.isSelected = true
                button.setColorFilter(colors.accent)
                button.background = ripple(colors.soft, 24)
                restoreIcon = {
                    button.contentDescription = caption()
                    button.isSelected = false
                    button.setColorFilter(colors.muted)
                    button.background = ripple(0, 24)
                }
                inlineReview = NoteReview(this@VoiceNotes, record.id, details, createTranslator(),
                    inlineSource = record.body, playback = playback, closeInline = ::collapse, bottomClearance = if (full) 0 else bottomSpace.layoutParams.height) {
                    translated = true
                    if (expanded !== details) button.contentDescription = caption()
                }.also { it.start() }
            }
            addView(button, dp(48), dp(48))
            addView(noteCopyButton("Copy note", record.body), dp(48), dp(48))
            addView(speechMenu("Note options", colors.muted) { noteActions(record) }, dp(48), dp(48))
        }, 0)
        item(privateLabel(record.body, 18f).apply {
            if (!full) maxLines = 5
            minHeight = dp(48)
            setPaddingRelative(0, dp(4), dp(10), dp(4))
            setLineSpacing(dp(7).toFloat(), 1f)
            ellipsize = android.text.TextUtils.TruncateAt.END
            background = ripple(0, 8)
            isFocusable = true
            setOnClickListener { reader(record, audio) }
        }, 0)
        item(audio, 0)
        item(details, 0)
    }

    private fun openLongNote(note: Note) {
        playback.stop()
        collapse()
        longReader?.dismiss()
        longReader = LongNoteReader(this, note, playback, createTranslator(), { review(it) }) {
            longReader = null
            if (!isFinishing && !isDestroyed) listNotes()
        }.also { it.show(searchQuery) }
    }

    private fun reader(record: Note, audio: LinearLayout) {
        collapse()
        val parent = audio.parent as LinearLayout
        val index = parent.indexOfChild(audio)
        parent.removeView(audio)
        val dialog = AlertDialog.Builder(this).create()
        val scroll = ScrollView(this)
        scroll.addView(column().apply {
            setPadding(dp(20), 0, dp(20), dp(16))
            item(label(day.format(record.created) + " · " + clock.format(record.created), 14f, colors.muted))
            item(privateLabel(record.body, 18f).apply {
                setTextIsSelectable(true)
                setLineSpacing(dp(7).toFloat(), 1f)
            })
        })
        val content = column().apply {
            item(row().apply {
                setPadding(dp(8), dp(8), dp(8), 0)
                addView(iconButton(R.drawable.ic_close, "Close", colors.muted) { dialog.dismiss() }, dp(48), dp(48))
                weighted(Space(context))
                addView(playback.listen(audio, record), dp(48), dp(48))
                addView(iconButton(R.drawable.ic_translate, "Translate") {
                    dialog.dismiss()
                    startActivity(Intent(this@VoiceNotes, Translate::class.java).putExtra("note", record.id))
                }, dp(48), dp(48))
                addView(noteCopyButton("Copy note", record.body), dp(48), dp(48))
            }, 0)
            addView(scroll, LinearLayout.LayoutParams(-1, -2, 1f))
            item(audio, 0)
        }
        dialog.setView(content)
        dialog.setOnDismissListener {
            content.removeView(audio)
            parent.addView(audio, index)
        }
        dialog.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        dialog.show()
    }

    private fun noteActions(record: Note) = listOfNotNull(
        SpeechAction("Edit", R.drawable.ic_edit, enabled = canModify) {
            if (canModify) review(NoteEdit(record))
        },
        SpeechAction("Share Text", R.drawable.ic_share) {
            startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, record.body)
            }, "Share note"))
        },
        if (record.audio == null) null else SpeechAction("Delete Recording…", R.drawable.ic_wave,
            enabled = canModify, destructive = true) {
            playback.stop()
            confirmAudioDeletion(all = false) { deleteRecordings(record) }
        },
        SpeechAction("Delete Note…", R.drawable.ic_trash, enabled = canModify, destructive = true) {
            confirm(record)
        }
    )

    // A daily cleanup pass must not close an unrelated translation or stop playback.
    private fun refreshExpiredCards() {
        val expiry = firstVisibleExpiry ?: return
        if (expiry <= System.currentTimeMillis() && canModify && reader == null && longReader == null) listNotes()
    }

    private val expireAudio = Runnable {
        if (!isFinishing && !isDestroyed) {
            maintainAudio()
            refreshExpiredCards()
        }
    }

    private fun maintainAudio() {
        longReader?.expireAudio()
        editor?.expireAudio()
        Notebook.run(this, { maintainAudio(System.currentTimeMillis()) }) { result ->
            if (isDestroyed || isFinishing || !lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED))
                return@run
            notice.removeCallbacks(expireAudio)
            result.onSuccess { next ->
                if (next != null) notice.postDelayed(expireAudio, (next - System.currentTimeMillis()).coerceIn(1000L, 86_400_000L))
            }.onFailure {
                notice.postDelayed(expireAudio, 60_000)
                message("Couldn’t check saved recordings. Will retry.", true)
            }
        }
    }

    private fun deleteRecordings(note: Note?) {
        Notebook.run(this, { deleteAudio(note?.id) }) {
            if (!isDestroyed && !isFinishing) {
                listNotes()
                message(if (it.isSuccess) "Recording deleted" else "Couldn’t delete all requested recordings.", true)
            }
        }
    }

    private fun confirm(record: Note?) {
        playback.stop()
        if (!canModify) return message("လက်ရှိစာကို အရင်သိမ်းပါ သို့မဟုတ် Cancel ကို နှိပ်ပါ။")
        confirmNoteDeletion(all = record == null) { deleteNotes(record) }
    }

    private fun deleteNotes(record: Note?) {
        playback.draftChanged()
        collapse()
        Notebook.run(this, { if (record == null) clear() else check(delete(record)) }) {
            if (!isDestroyed && !isFinishing) {
                when {
                    it.isFailure -> message("Could not delete. Please retry.")
                    record != null && (splitNotes || searching) -> listNotes()
                    else -> resetFilter()
                }
            }
        }
    }
}
