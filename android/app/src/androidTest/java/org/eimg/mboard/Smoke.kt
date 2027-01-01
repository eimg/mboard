package org.eimg.mboard

import android.accessibilityservice.AccessibilityServiceInfo
import android.media.MediaPlayer
import org.eimg.mboard.speech.OriginalAudio
import org.eimg.mboard.speech.SavedReading
import org.eimg.mboard.speech.savedAudio
import org.eimg.mboard.speech.AudioState
import org.eimg.mboard.speech.RecordingRetention
import android.app.Activity
import android.app.Instrumentation
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.text.InputType
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.view.inputmethod.InputMethodManager
import android.view.inspector.WindowInspector
import androidx.core.view.ViewCompat
import androidx.core.view.descendants
import android.widget.Button
import android.widget.EditText
import android.widget.ListView
import org.eimg.mboard.ui.ProSetup
import org.eimg.mboard.ui.ProviderRow
import org.eimg.mboard.pro.ProClient
import androidx.core.view.WindowInsetsCompat
import org.eimg.mboard.engine.RegionalLanguage
import org.eimg.mboard.handwriting.BurmeseInk
import org.eimg.mboard.handwriting.InkModel
import org.eimg.mboard.handwriting.InkState
import org.eimg.mboard.translation.Direction
import org.eimg.mboard.translation.Languages
import org.eimg.mboard.ui.Keys
import org.eimg.mboard.ui.Prefs
import org.eimg.mboard.ui.SavedText
import org.eimg.mboard.ui.Snippet
import org.eimg.mboard.ui.night

/** Run only on a disposable test image with MBoard enabled. */
class Smoke : Instrumentation() {
    private var suite: String? = null
    private var selectIme = false
    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        suite = arguments?.getString("suite")
        selectIme = arguments?.getString("selectIme") == "true"
        start()
    }

    private fun awaitResult(step: String, detail: (() -> String)? = null, condition: () -> Boolean) {
        val deadline = SystemClock.elapsedRealtime() + when (suite) {
            "review" -> 720000L
            "editing" -> 20000L
            "assist" -> 180000L
            else -> 90000L
        }
        while (SystemClock.elapsedRealtime() < deadline) {
            if (condition()) return
            SystemClock.sleep(if (suite == "review") 400 else 80)
        }
        error(if (detail == null) step else "$step (${detail()})")
    }

    // Wait for the resize before searching the IME accessibility tree.
    private fun checkPracticeTabs(activity: Practice, visible: Boolean) {
        if (android.os.Build.VERSION.SDK_INT < 30) return
        var gap = 0
        awaitResult("Expected practice tabs visible=$visible", { "viewport gap $gap" }) {
            var matched = false
            runOnMainSync {
                val tabs = activity.requireViewById<View>(android.R.id.tabs)
                val decor = activity.window.decorView
                val insets = decor.rootWindowInsets ?: return@runOnMainSync
                val ime = insets.isVisible(WindowInsets.Type.ime())
                val safe = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime() or
                    WindowInsets.Type.displayCutout())
                val page = tabs.parent as ViewGroup
                gap = page.height - page.paddingBottom - page.getChildAt(0).bottom
                // A decor that still fits system windows can consume or double-count insets.
                matched = ime == !visible && tabs.isShown == visible && gap == (if (visible) tabs.height else 0) &&
                    page.height == decor.height && page.width == decor.width &&
                    page.paddingTop == safe.top && page.paddingLeft == safe.left && page.paddingRight == safe.right &&
                    page.paddingBottom == (if (visible) 0 else safe.bottom) &&
                    tabs.paddingBottom == (if (visible) safe.bottom else 0)
            }
            matched
        }
        var contrast = false
        runOnMainSync {
            val appearance = activity.window.insetsController?.systemBarsAppearance ?: return@runOnMainSync
            val darkIcons = appearance and WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS != 0
            contrast = darkIcons == !activity.night
        }
        check(contrast) { "Status bar icons lost contrast against the app background" }
        // Android 12 can retain the pre-resize accessibility windows indefinitely.
        // Refresh the subscription once. Every tap still needs a real accessible key.
        if (!visible && uiAutomation.windows.none { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }) {
            val retrieve = AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
            uiAutomation.serviceInfo = uiAutomation.serviceInfo.apply { flags = flags and retrieve.inv() }
            uiAutomation.serviceInfo = uiAutomation.serviceInfo.apply { flags = flags or retrieve }
        }
    }

    private fun onToolbar(label: String) = uiAutomation.windows.firstOrNull {
        it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD
    }?.root?.findAccessibilityNodeInfosByText(label)?.any { it.contentDescription == label } == true

    private fun tap(key: String, longPress: Boolean = false) {
        awaitResult("Missing key $key") {
            val root = uiAutomation.windows.firstOrNull {
                it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD
            }?.root ?: return@awaitResult false
            // Before API 30 KeyCap includes the state in the spoken name.
            // These steps use Space in English and turn on an inactive Shift.
            val description = if (android.os.Build.VERSION.SDK_INT >= 30) key else when (key) {
                "Space" -> "Space, English"
                "Shift" -> "Shift, Off"
                else -> key
            }
            root.findAccessibilityNodeInfosByText(key).firstOrNull {
                it.packageName == targetContext.packageName && it.isEnabled && (if (longPress) it.isLongClickable else it.isClickable) &&
                    (it.contentDescription?.toString() == description || it.text?.toString() == key)
            }?.let {
                // An accessibility timeout may still deliver the click on software emulation.
                // Dispatch once. Verify the actual layout or editor text in the next assertion.
                it.performAction(if (longPress) AccessibilityNodeInfo.ACTION_LONG_CLICK else AccessibilityNodeInfo.ACTION_CLICK)
                true
            } == true
        }
        waitForIdleSync()
    }

    private fun editor(name: String): AccessibilityNodeInfo? {
        val id = "org.eimg.mboard.probe:id/$name"
        return uiAutomation.windows.firstOrNull {
            it.type == AccessibilityWindowInfo.TYPE_APPLICATION &&
                it.root?.packageName == "org.eimg.mboard.probe"
        }?.root?.findAccessibilityNodeInfosByViewId(id)?.firstOrNull()
    }

    private fun field(name: String, expectedKey: String) {
        awaitResult("Focus $name") {
            editor(name)?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true
        }
        awaitResult("Layout for $name") {
            val root = uiAutomation.windows.firstOrNull {
                it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD
            }?.root ?: return@awaitResult false
            editor(name)?.isFocused == true &&
                root.findAccessibilityNodeInfosByText(expectedKey).any {
                    it.packageName == targetContext.packageName && it.contentDescription == expectedKey
                }
        }
    }

    private fun checkText(name: String, expected: String) {
        awaitResult("Text in $name") { editor(name)?.text?.toString() == expected }
    }

    private fun noSuggestionUndo() {
        val root = uiAutomation.windows.first { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }.root!!
        check(root.findAccessibilityNodeInfosByText("Undo").isEmpty()) { "Undo after suggestion" }
    }

    private fun checkPrivateTools(allowDictation: Boolean = false) {
        val root = uiAutomation.windows.first { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }.root!!
        val mic = if (allowDictation) "Set up dictation" else "Dictation unavailable in this field"
        check(root.findAccessibilityNodeInfosByText(mic).any { it.isEnabled == allowDictation }) {
            "Expected microphone state: $mic"
        }
        for (name in listOf("Emoji", "Undo", "Burmese dictation", "Language Tools", "Saved Text", "Quick Paste"))
            check(root.findAccessibilityNodeInfosByText(name).isEmpty()) { "Private field action $name" }
    }

    // Accessibility clicks can succeed even when the system bar covers the entire key.
    private fun checkBottomRow() {
        if (android.os.Build.VERSION.SDK_INT < 35) return
        awaitResult("Space overlaps the IME navigation controls") {
            var clear = false
            runOnMainSync {
                val window = WindowInspector.getGlobalWindowViews().firstOrNull {
                    it.isShown && (it.layoutParams as? WindowManager.LayoutParams)?.type ==
                        WindowManager.LayoutParams.TYPE_INPUT_METHOD
                } ?: return@runOnMainSync
                val bars = window.rootWindowInsets?.getInsets(WindowInsets.Type.systemBars() or
                    WindowInsets.Type.displayCutout()) ?: return@runOnMainSync
                val keys = ArrayList<View>()
                window.findViewsWithText(keys, "Space", View.FIND_VIEWS_WITH_CONTENT_DESCRIPTION)
                val space = keys.firstOrNull { it.isShown && it.contentDescription == "Space" }
                    ?: return@runOnMainSync
                val location = IntArray(2)
                space.getLocationInWindow(location)
                clear = space.height > 0 && location[1] + space.height <= window.height - bars.bottom
            }
            clear
        }
    }

    private fun checkFloatingKeyboard() {
        if (android.os.Build.VERSION.SDK_INT < 29) return
        tap("Keyboard tools")
        tap("Floating keyboard")
        checkBottomRow()
        val position = IntArray(2)
        awaitResult("Floating keyboard did not fade") {
            var faded = false
            runOnMainSync {
                val keys = ArrayList<View>()
                WindowInspector.getGlobalWindowViews().forEach {
                    it.findViewsWithText(keys, "က", View.FIND_VIEWS_WITH_CONTENT_DESCRIPTION)
                }
                val key = keys.firstOrNull { it.isShown && it.contentDescription == "က" }
                    ?: return@runOnMainSync
                val board = generateSequence(key.parent) { it.parent }.filterIsInstance<Keys>().first()
                val card = board.floating?.card ?: return@runOnMainSync
                faded = card.alpha <= .46f
                key.getLocationOnScreen(position)
                position[0] += key.width / 2
                position[1] += key.height / 2
            }
            faded
        }
        // Exercise the system touch region and the first press after fading.
        android.os.ParcelFileDescriptor.AutoCloseInputStream(uiAutomation.executeShellCommand(
            "input tap ${position[0]} ${position[1]}"
        )).use { it.readBytes() }
        checkText("prose", "က")
        tap("Dock keyboard")
        check(!Prefs(targetContext).floating)
        tap("Delete")
        awaitResult("Floating test cleared") { editor("prose")?.isShowingHintText == true }
    }

    private fun externalEditors() {
        // Instrumentation restarts the IME process. Bind the editor only after it is up.
        android.os.ParcelFileDescriptor.AutoCloseInputStream(uiAutomation.executeShellCommand(
            "am start -S -W -n org.eimg.mboard.probe/.Editors"
        )).use { input -> check(input.bufferedReader().readText().contains("Status: ok")) { "Probe start" } }
        // The selected IME can write a synthetic clip on the disposable emulator.
        // Android 8 creates the clipboard service's Handler on the caller's Looper.
        fun copy(clip: ClipData) = runOnMainSync {
            targetContext.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
        }
        copy(ClipData("Post", arrayOf("text/plain", "text/uri-list"),
            ClipData.Item("မင်္ဂလာပါ 👋", null, android.net.Uri.parse("https://example.org/post"))))
        field("prose", "က")
        checkBottomRow()
        val hideAvailable = onToolbar("Hide keyboard")
        if (targetContext.resources.configuration.smallestScreenWidthDp < 600) {
            check(onToolbar("Saved Text"))
            if (hideAvailable) tap("Hide keyboard")
            else check(uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK))
            awaitResult("Hide during Quick Paste") {
                uiAutomation.windows.none { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
            }
            field("prose", "Quick Paste")
        }
        tap("Quick Paste")
        checkText("prose", "မင်္ဂလာပါ 👋")
        awaitResult("Undo strip") { !onToolbar("Saved Text") && onToolbar("Show toolbar") }
        tap("Show toolbar")
        // The full toolbar stays until the next edit. Closing the menu leads back to Undo.
        tap("Keyboard tools")
        tap("Close panel")
        tap("Undo")
        awaitResult("Paste cleared") { editor("prose")?.isShowingHintText == true }
        tap("Language Tools", longPress = true)
        tap("Remove button")
        tap("Close panel")
        awaitResult("Translate removed") { onToolbar("Saved Text") && !onToolbar("Language Tools") }
        tap("Keyboard tools")
        tap("Customize Toolbar")
        tap("Reset to Default")
        tap("Close panel")
        awaitResult("Translate restored") { onToolbar("Language Tools") }
        val store = SavedText(targetContext)
        val sample = listOf(Snippet("ကခ", "Test reply"))
        check(store.save(emptyList(), sample))
        try {
            tap("Saved Text")
            tap("Test reply, ကခ")
            checkText("prose", "ကခ")
            tap("Test reply, ကခ")
            checkText("prose", "ကခကခ")
            tap("Undo saved text")
            checkText("prose", "ကခ")
            tap("Close panel")
            tap("Delete")
            checkText("prose", "က")
            tap("Delete")
            awaitResult("Saved Text cleared") { editor("prose")?.isShowingHintText == true }
        } finally {
            check(store.save(sample, emptyList()))
        }
        check(Prefs(targetContext).clipboardHistory) { "Clipboard history should start enabled" }
        check(uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK))
        awaitResult("Hide keyboard before copying") {
            uiAutomation.windows.none { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
        }
        copy(ClipData.newHtmlText("Test", "Recent ကခ", "<b>Recent</b> ကခ"))
        field("prose", "Quick Paste")
        tap("Saved Text")
        tap("Recent ကခ")
        checkText("prose", "Recent ကခ")
        tap("Undo saved text")
        awaitResult("Undo recent") { editor("prose")?.isShowingHintText == true }
        tap("Recent ကခ", longPress = true)
        tap("Save")
        awaitResult("Saved recent") { store.load()?.singleOrNull()?.text == "Recent ကခ" }
        tap("Recent ကခ", longPress = true)
        tap("Delete saved text")
        tap("Delete")
        awaitResult("Deleted saved text") { store.load()?.isEmpty() == true }
        tap("Close panel")
        checkFloatingKeyboard()
        tap("ေ")
        tap("က")
        checkText("prose", "ကေ")
        fun jump(from: String, title: String) {
            tap(from, longPress = true)
            awaitResult("Choose $title from the globe menu") {
                uiAutomation.windows.any { window ->
                    window.root?.findAccessibilityNodeInfosByText(title)?.any {
                        it.packageName == targetContext.packageName && it.contentDescription == title &&
                            it.isClickable && it.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                    } == true
                }
            }
        }
        jump("Switch to English", "English")
        jump("Switch to Burmese", "မြန်မာ")
        tap("Switch to English")
        tap("Space")
        tap("A")
        checkText("prose", "ကေ A")
        tap("Space")
        for (key in "Helo") tap(key.toString())
        checkText("prose", "ကေ A Helo")
        // "hello" can already be visible for an earlier prefix. Wait for the
        // literal in the refreshed row before sending the one correction tap.
        fun correctHello(typed: String, correction: String) {
            val literal = "“$typed”"
            awaitResult("Suggestions for $typed") {
                val root = uiAutomation.windows.firstOrNull {
                    it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD
                }?.root ?: return@awaitResult false
                root.findAccessibilityNodeInfosByText(literal).any {
                    it.packageName == targetContext.packageName && it.contentDescription == literal
                }
            }
            tap(correction)
        }
        correctHello("Helo", "Hello")
        checkText("prose", "ကေ A Hello")
        noSuggestionUndo()
        tap("Done")
        checkText("result", "Action received")

        field("amount", "1")
        checkPrivateTools()
        for (key in "-12.3") tap(key.toString())
        checkText("amount", "-12.3")
        tap("Delete")
        checkText("amount", "-12.")
        field("email", "@")
        for (key in "a@g") tap(key.toString())
        tap("gmail.com")
        checkText("email", "a@gmail.com")
        field("secret", "a")
        awaitResult("Password layout") {
            val ime = uiAutomation.windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
            ime?.root?.findAccessibilityNodeInfosByText("Emoji")?.isEmpty() == true
        }
        checkPrivateTools()
        tap("a")
        tap("b")
        awaitResult("Masked characters") {
            val value = editor("secret")
            value?.isPassword == true && value.text?.length == 2
        }
        field("private_field", "Set up dictation")
        checkPrivateTools(allowDictation = true)
        tap("Switch to Burmese")
        tap("ေ")
        tap("က")
        checkText("private_field", "ကေ")

        fun checkSetup(name: String) {
            tap("Set up dictation")
            awaitResult("Microphone setup in $name") {
                val ime = uiAutomation.windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
                ime?.root?.findAccessibilityNodeInfosByText("Open dictation setup")?.any { it.isEnabled } == true
            }
        }
        checkSetup("private_field")
        for ((name, key) in listOf("search" to "Search", "url" to "Go")) {
            field(name, key)
            if (name == "search") {
                for (letter in "helo") tap(letter.toString())
                correctHello("helo", "hello")
                checkText(name, "hello")
            } else {
                for (key in "git") tap(key.toString())
                tap("github.com")
                checkText(name, "github.com")
            }
            checkSetup(name)
        }
    }

    /** Public upstream fixture only. Never record or inspect microphone input. */
    private fun publicSpeechSample() {
        val file = targetContext.cacheDir.resolve("mboard-public.pcm")
        check(file.length() in 14400L..640000L)
        val bytes = file.readBytes()
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString("") { "%02x".format(it) }
        // The original Linux fixture and FFmpeg 9.0 on arm64 macOS, respectively.
        check(hash == "74131804532253ad05a169dc48eb911cd060dd0d76215a352a92c5ddb1d54ce4" ||
            hash == "1f9f66633e5b889d7e132afee03316b6a10e5dabf84aa64e024a2e35d641a8ee")
        val data = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        checkSpeechPauses(targetContext, data.asReadOnlyBuffer())
        val preview = java.util.concurrent.CountDownLatch(1)
        val text = checkNotNull(org.eimg.mboard.speech.Silero.open(targetContext)).use { vad ->
            org.eimg.mboard.engine.Phrase(16000, detector = vad).use { phrase ->
                org.eimg.mboard.speech.SpeechPasses(targetContext, org.eimg.mboard.speech.SpeechStop()).use { passes ->
                    val chunk = ShortArray(400)
                    while (data.hasRemaining()) {
                        val size = minOf(data.remaining(), chunk.size)
                        data.get(chunk, 0, size)
                        phrase.push(chunk, size)
                        if (phrase.elapsed >= 2 && preview.count > 0 && phrase.takePreview()) {
                            passes.preview(phrase) { if (it.isNotBlank()) preview.countDown() }
                            check(preview.await(30, java.util.concurrent.TimeUnit.SECONDS)) { "No live speech draft" }
                        }
                    }
                    check(preview.count == 0L)
                    passes.finalText(phrase)
                }
            }
        }
        check(text == "စစ်ကောင်စီအတွက်လေယာဉ်ဆီရောင်းချဖြန့်ဖြူးပေးနေတဲ့လူ") {
            "Public recording transcript differed from host reference"
        }
        // Feed the same fixture through a full-length Pro preview locally.
        // The full minute must reach the model across multiple windows.
        val max = org.eimg.mboard.engine.Phrase.PRO_SECONDS
        org.eimg.mboard.engine.Phrase(16000, max).use { phrase ->
            val clip = ShortArray(data.capacity())
            data.rewind()
            data.get(clip)
            while (phrase.remainingSamples > 0) phrase.push(clip, minOf(clip.size, phrase.remainingSamples))
            val ready = java.util.concurrent.CountDownLatch(1)
            org.eimg.mboard.speech.SpeechPasses(targetContext, org.eimg.mboard.speech.SpeechStop(), max).use { passes ->
                passes.preview(phrase) { words ->
                    if (words.split("စစ်ကောင်စီ").size >= 5) ready.countDown()
                }
                check(ready.await(30, java.util.concurrent.TimeUnit.SECONDS)) { "Missing long Pro preview" }
            }
            val recovered = org.eimg.mboard.speech.SpeechPasses.recover(
                targetContext, phrase.pcm16(), org.eimg.mboard.speech.SpeechStop())
            check(recovered.split("စစ်ကောင်စီ").size >= 5) { "Missing long offline recovery" }
        }
        // Recover real audio after a partial checkpoint, without requesting the microphone.
        org.eimg.mboard.speech.Notebook(targetContext).use { db ->
            check(db.pendingBlocks().isEmpty() && db.list().isEmpty()) { "Requires a fresh disposable profile" }
            val stamp = System.currentTimeMillis()
            repeat(3) {
                db.enqueue(org.eimg.mboard.speech.NoteBlock(bytes, (it + 1) * 10, it > 0, 0, 0), stamp, true)
            }
            db.decodeBlock(db.pendingBlocks().first()) { text }
            val ready = java.util.concurrent.CountDownLatch(1)
            runOnMainSync {
                org.eimg.mboard.speech.NoteRecording(targetContext, false, recovering = true).apply {
                    observer = { if (it is org.eimg.mboard.speech.VoiceUpdate.Result) ready.countDown() }
                    start()
                }
            }
            check(ready.await(45, java.util.concurrent.TimeUnit.SECONDS)) { "Recovery did not complete" }
            val note = db.list().single()
            check(note.body == listOf(text, text, text).joinToString("\n\n"))
            check(note.continuous && note.seconds == 30 && db.pendingBlocks().isEmpty())
            check(db.delete(note))
        }
    }

    /** Use a fresh, separately verified model directory. No user notes or model files. */
    private fun translations() {
        val dir = targetContext.cacheDir
        val pack = org.eimg.mboard.translation.ModelPack(dir.resolve("translation-fixture"))
        try {
            dir.resolve("mboard-public.zip").inputStream().use {
                pack.unpack(it, org.eimg.mboard.translation.ModelPack.Work(pack.size))
            }
            check(pack.present()) { "Model import" }
            org.eimg.mboard.translation.Decoder(pack.folder, java.util.concurrent.atomic.AtomicBoolean()).use { d ->
                val en = org.eimg.mboard.translation.Passage.translate("ကျေးဇူးတင်ပါတယ်။", false, d)
                check(!en.uncertain && en.text.contains("thank", true)) { "Burmese to English" }
                val my = org.eimg.mboard.translation.Passage.translate("Thank you.", true, d)
                check(!my.uncertain && my.text.contains("ကျေးဇူး")) { "English to Burmese" }
            }
        } finally {
            pack.remove()
        }
    }

    private fun checkLiteReader(recorded: Boolean = false) {
        val activity = startActivitySync(Intent(targetContext, org.eimg.mboard.ui.VoiceNotes::class.java)
            .putExtra(org.eimg.mboard.ui.SPEECH_TAB, true)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
        try {
            awaitResult("MSpeech focus") { activity.hasWindowFocus() }
            fun visible(value: String): View? {
                val hits = ArrayList<View>()
                activity.window.decorView.findViewsWithText(hits, value,
                    View.FIND_VIEWS_WITH_TEXT or View.FIND_VIEWS_WITH_CONTENT_DESCRIPTION)
                return hits.firstOrNull {
                    it.isShown && ((it as? android.widget.TextView)?.text?.toString() == value ||
                        it.contentDescription?.toString() == value)
                }
            }
            fun click(value: String) {
                runOnMainSync { check(visible(value)?.performClick() == true) { "Missing $value" } }
                waitForIdleSync()
            }
            fun waitFor(value: String, press: Boolean = false) {
                awaitResult("Reader missing $value") {
                    var shown = false
                    runOnMainSync {
                        val view = visible(value) ?: return@runOnMainSync
                        if (press) check(view.performClick()) { "Cannot click $value" }
                        shown = true
                    }
                    shown
                }
            }
            if (recorded) {
                waitFor("Play original recording")
                runOnMainSync { check(visible("Read note aloud") == null) }
                // The two-second clip can end while waiting for layout to go idle.
                // Press the control in the same main-loop turn that finds it.
                waitFor("Play original recording", press = true)
                waitFor("Pause", press = true)
                waitFor("Resume")
                click("1.2×")
                waitFor("Resume", press = true)
                waitFor("Pause")
                waitFor("Stop", press = true)
                runOnMainSync { check(visible("Stop") == null) }
                return
            }
            click("အသံထွက်ဖတ်ရန်")
            if (suite == "reader") {
                val longDraft = (1..65).joinToString("\n") { "Line $it မင်္ဂလာပါ။" }
                runOnMainSync {
                    activity.getSystemService(ClipboardManager::class.java)
                        .setPrimaryClip(ClipData.newPlainText("long", longDraft))
                }
                click("Paste")
                waitFor(longDraft)
                lateinit var field: android.widget.EditText
                lateinit var page: android.widget.ScrollView
                fun swipe(direction: Int) {
                    val rect = android.graphics.Rect()
                    check(field.getGlobalVisibleRect(rect)) { "Draft not visible" }
                    val down = SystemClock.uptimeMillis()
                    for (i in 0..10) {
                        val action = when (i) {
                            0 -> MotionEvent.ACTION_DOWN
                            10 -> MotionEvent.ACTION_UP
                            else -> MotionEvent.ACTION_MOVE
                        }
                        val y = rect.exactCenterY() + direction * rect.height() * (5 - i) / 16f
                        val event = MotionEvent.obtain(down, down + i * 16L, action, rect.exactCenterX(), y, 0)
                        activity.dispatchTouchEvent(event)
                        event.recycle()
                    }
                }
                runOnMainSync {
                    field = visible(longDraft) as android.widget.EditText
                    page = generateSequence(field.parent) { it.parent }.filterIsInstance<android.widget.ScrollView>().first()
                    field.requestFocus()
                    activity.getSystemService(InputMethodManager::class.java).showSoftInput(field, 0)
                }
                fun awaitKeyboard(visible: Boolean) {
                    awaitResult("Expected reader keyboard visibility $visible") {
                        var shown: Boolean? = null
                        runOnMainSync {
                            shown = ViewCompat.getRootWindowInsets(field)?.isVisible(WindowInsetsCompat.Type.ime())
                        }
                        shown == visible
                    }
                    // Insets change before the page finishes resizing and scrolling to the focused field.
                    uiAutomation.waitForIdle(350, 5000)
                }
                awaitKeyboard(true)
                var caret = 0
                var initialScroll = 0
                runOnMainSync {
                    caret = field.selectionStart
                    initialScroll = field.scrollY
                    swipe(if (field.canScrollVertically(1)) 1 else -1)
                }
                awaitKeyboard(false)
                var scrolledWithKeyboard = false
                runOnMainSync {
                    scrolledWithKeyboard = field.scrollY != initialScroll
                    // Exercise the same overflow as a short screen even on a tall emulator.
                    field.maxLines = maxOf(field.maxLines, page.height / field.lineHeight)
                }
                check(scrolledWithKeyboard) { "Draft jumped back when the keyboard closed" }
                waitForIdleSync()
                var result: Result<Unit>? = null
                runOnMainSync {
                    result = runCatching {
                        check(field.selectionStart == caret) { "Dismissing the keyboard moved the caret" }
                        val bottom = field.layout.height - field.height + field.totalPaddingTop + field.totalPaddingBottom
                        page.scrollTo(0, 0)
                        check(page.canScrollVertically(1)) { "Reader page should overflow" }
                        field.scrollTo(0, bottom / 2)
                        for (direction in listOf(1, -1)) {
                            val initial = field.scrollY
                            swipe(direction)
                            check((field.scrollY - initial) * direction > 0 && page.scrollY == 0) {
                                "The draft must scroll before the page"
                            }
                        }
                        field.scrollTo(0, bottom - field.lineHeight)
                        swipe(1)
                        check(page.scrollY > 0 && !field.canScrollVertically(1)) { "Swipe stuck at bottom of draft" }
                        val scrolled = page.scrollY
                        field.scrollTo(0, 0)
                        swipe(-1)
                        check(page.scrollY < scrolled && field.scrollY == 0) { "Swipe stuck at top of draft" }
                        check(field.selectionStart == caret && field.text.toString() == longDraft)
                        field.maxLines = 12
                        page.scrollTo(0, 0)
                    }
                }
                checkNotNull(result).getOrThrow()
            }
            val phrase = "မင်္ဂလာပါ။ Hello world. Please read this message aloud."
            val sample = if (suite == "saved") phrase + " ".repeat(9800) + phrase else phrase
            runOnMainSync {
                activity.getSystemService(ClipboardManager::class.java)
                    .setPrimaryClip(ClipData.newPlainText("sample", sample))
            }
            click("Paste")
            waitFor(sample)
            click("Read text aloud")
            waitFor("အသံထွက်ဖတ်နေသည်")
            click("Pause")
            waitFor("Resume")
            click("1.2×")
            if (suite == "saved") {
                click("Save Audio")
                waitFor("Saved")
                val reading = SavedReading.load(targetContext).single()
                check(reading.text == sample && reading.speed == 1.2f)
                check(!reading.audio(targetContext).exists())
                waitFor("Saved · Waiting")
                waitFor("Resume")
                click("Stop")
                waitFor("Saved audio ready")
                click("Read text aloud")
                waitFor("Saved audio position")
                click("Stop")
                waitFor("Saved audio ready")
                click("1×")
                waitFor("Save Audio")
                // Return to a pending request for the library's cancellation check.
                reading.audio(targetContext).delete()
                return
            }
            click("Resume")
            waitFor("Read text aloud")
            val reader = checkNotNull(targetContext.savedAudio.reader)
            val item = SavedReading(sample, org.eimg.mboard.speech.ReadingVoice.HTET_MYAT, 1f)
            runOnMainSync {
                check(reader.cachedAudio(item) != null) { "Completed draft lost on player release" }
                check(reader.cachedAudio(item.copy(text = sample + "!")) == null)
            }
            click("1×")
            runOnMainSync {
                check(visible("Read text aloud")?.performClick() == true)
                check(visible("အသံထွက်ဖတ်နေသည်") != null) { "Replay waited for generation" }
            }
            click("Stop")
            click("Clear")
            runOnMainSync {
                check(targetContext.savedAudio.reader === reader && reader.cachedAudio(item) == null)
            }
            click("Undo")
            click("Read text aloud")
            waitFor("Read text aloud")
            click("Back")
            runOnMainSync {
                check(targetContext.savedAudio.reader === reader && reader.cachedAudio(item) == null) {
                    "Back should discard the passage and retain the warm voice"
                }
            }
            click("အသံထွက်ဖတ်ရန်")
            waitFor(sample)
            runOnMainSync { check(visible("Stop") == null) }
            click("Back")
            check(targetContext.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
                android.content.pm.PackageManager.PERMISSION_GRANTED) { "Grant microphone access on the test emulator" }
            click("Continuous recording")
            waitFor("Pause")
            awaitResult("Microphone did not start") {
                org.eimg.mboard.speech.NoteRecording.current?.seconds?.let { it > 0 } == true
            }
            val live = checkNotNull(org.eimg.mboard.speech.NoteRecording.current)
            val elapsed = live.seconds
            runOnMainSync { activity.moveTaskToBack(true) }
            awaitResult("Recording lost in background") {
                !activity.hasWindowFocus() && live.seconds >= elapsed + 2
            }
            runOnMainSync {
                activity.startActivity(Intent(activity, org.eimg.mboard.ui.VoiceNotes::class.java)
                    .putExtra(org.eimg.mboard.ui.SPEECH_TAB, true)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
            }
            awaitResult("MSpeech did not return to foreground") { activity.hasWindowFocus() }
            waitFor("Pause")
            click("Pause")
            waitFor("Resume")
            SystemClock.sleep(150)
            val paused = live.seconds
            SystemClock.sleep(1200)
            check(live.seconds == paused)
            click("Resume")
            waitFor("Pause")
            awaitResult("Did not resume") { live.seconds > paused }
            click("Stop")
            waitFor("Record Burmese")
            check(org.eimg.mboard.speech.NoteRecording.current == null)
        } finally {
            runOnMainSync { activity.finish() }
        }
    }

    private fun checkSavedAudio() {
        check(SavedReading.load(targetContext).isEmpty())
        checkLiteReader()
        val reading = SavedReading.load(targetContext).single()
        val file = reading.audio(targetContext)
        val activity = startActivitySync(Intent(targetContext, org.eimg.mboard.ui.SavedAudioActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
        fun waitFor(name: String, click: Boolean = false) {
            awaitResult("Missing $name") {
                var found = false
                runOnMainSync {
                    val hits = ArrayList<View>()
                    activity.window.decorView.findViewsWithText(hits, name, View.FIND_VIEWS_WITH_CONTENT_DESCRIPTION)
                    val button = hits.firstOrNull { it.isShown && it.contentDescription == name }
                    found = button != null && (!click || button.performClick())
                }
                found
            }
        }
        try {
            awaitResult("Saved Audio focus") { activity.hasWindowFocus() }
            waitFor("Play saved audio", true)
            waitFor("Cancel request", true)
            awaitResult("Saved audio export") { SavedReading.duration(file) > 0 }
            waitFor("Play saved audio", true)
            waitFor("Pause", true)
            waitFor("Resume")
            waitFor("Stop", true)
            val uri = androidx.core.content.FileProvider.getUriForFile(targetContext,
                targetContext.packageName + ".readings", file)
            targetContext.contentResolver.openFileDescriptor(uri, "r")!!.use { check(it.statSize == file.length()) }
            file.writeText("damaged")
            runOnMainSync { targetContext.savedAudio.refresh() }
            awaitResult("Damaged export stayed Ready") {
                var preparing = false
                runOnMainSync { preparing = targetContext.savedAudio.items.single().state == AudioState.PREPARING }
                preparing
            }
            waitFor("Play saved audio", true)
            waitFor("Pause")
            check(SavedReading.duration(file) > 0)
            waitFor("Stop", true)
            // A completed reading must still play after the last voice is removed.
            runOnMainSync {
                val voices = org.eimg.mboard.speech.ReadingVoices(targetContext)
                voices.remove(reading.voice)
                check(voices.selected == null)
            }
            waitFor("Play saved audio", true)
            waitFor("Pause")
            waitFor("Stop", true)
            runOnMainSync { targetContext.savedAudio.delete(targetContext.savedAudio.items) }
            awaitResult("Reading not deleted") { !file.exists() && !reading.metadata(targetContext).exists() }
        } finally { runOnMainSync { activity.finish() } }
    }

    // Exercise real hardware-rate encoding, playback and cleanup without opening the microphone.
    private fun checkOriginalAudio() {
        for (rate in listOf(16000, 48000)) {
            val file = OriginalAudio(targetContext, rate, RecordingRetention.WEEK).use { recording ->
                val samples = ShortArray(rate / 40) { (8000 * kotlin.math.sin(it * 880 * Math.PI / rate)).toInt().toShort() }
                if (rate == 48000) samples.fill(0) // The history player uses the device volume.
                repeat(80) { recording.append(samples, samples.size) }
                val audio = checkNotNull(recording.finish(listOf(0, 1000)))
                val player = MediaPlayer()
                try {
                    player.setVolume(0f, 0f)
                    player.setDataSource(audio.file.path)
                    player.prepare()
                    check(player.duration in 1900..2200)
                    player.seekTo(1000)
                    player.start()
                    awaitResult("Playback after seek") { player.currentPosition >= 1100 }
                } finally { player.release() }
                if (rate == 48000) {
                    org.eimg.mboard.speech.Notebook(targetContext).use { db ->
                        check(db.list().isEmpty()) { "Requires an empty test profile" }
                        val id = db.save(null, "Playback test", audio = audio)
                        try { checkLiteReader(recorded = true) }
                        finally { db.delete(checkNotNull(db.find(id))) }
                    }
                }
                audio.file
            }
            check(!file.exists())
        }
    }

    private fun checkByok() {
        check(android.os.Build.VERSION.SDK_INT >= 30)
        val screen = startActivitySync(Intent(targetContext, ProSetup::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)) as ProSetup
        fun waitFor(step: String, ready: (ViewGroup) -> Boolean) = awaitResult(step) {
            var done = false
            runOnMainSync {
                val root = WindowInspector.getGlobalWindowViews().filterIsInstance<ViewGroup>()
                    .firstOrNull { it.hasWindowFocus() && it.isShown } ?: return@runOnMainSync
                done = ready(root)
            }
            done
        }
        fun ViewGroup.button(text: String) = descendants.filterIsInstance<Button>()
            .firstOrNull { it.isShown && it.text.startsWith(text) }
        try {
            runOnMainSync {
                check(!screen.credential.exists())
                screen.makeClient = {
                    object : ProClient() {
                        override fun testKey(provider: String, key: String, saved: Boolean): org.json.JSONObject {
                            check(!saved && key == "sample")
                            val models = org.json.JSONArray((1..30).map { "Text-$it" })
                            return org.json.JSONObject().put("catalog", org.json.JSONObject()
                                .put("provider", provider).put("voices", org.json.JSONArray(listOf("elevenlabs/scribe-v3")))
                                .put("writings", models).put("reasoning", org.json.JSONObject().put("Text-1", "optional")))
                        }
                    }
                }
            }
            waitFor("BYOK entry") { it.button("BYOK")?.performClick() == true }
            waitFor("Open provider sheet") { root ->
                val provider = root.descendants.filterIsInstance<ProviderRow>().firstOrNull() ?: return@waitFor false
                root.descendants.filterIsInstance<EditText>().single().setText("old")
                provider.performClick()
            }
            // Compose exposes choices as virtual nodes. Search that tree directly so the
            // underlying provider row can never be mistaken for a choice in the sheet.
            fun openAI(node: AccessibilityNodeInfo): AccessibilityNodeInfo? {
                if (node.isVisibleToUser && node.text?.toString() == "OpenAI") return node
                for (i in 0 until node.childCount) {
                    node.getChild(i)?.let { openAI(it) }?.let { return it }
                }
                return null
            }
            awaitResult("Choose OpenAI") {
                val choice = uiAutomation.rootInActiveWindow?.let(::openAI) ?: return@awaitResult false
                generateSequence(choice) { it.parent }.firstOrNull { it.isClickable }
                    ?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true
            }
            waitFor("Key entry") { root ->
                val provider = root.descendants.filterIsInstance<ProviderRow>().firstOrNull() ?: return@waitFor false
                if (provider.selected != "OpenAI") return@waitFor false
                val key = root.descendants.filterIsInstance<EditText>().single()
                check(key.text.isEmpty() && !root.button("Test Connection")!!.isEnabled)
                key.setText("sample")
                check(root.button("Test Connection")!!.performClick())
                true
            }
            waitFor("Default reasoning") { root ->
                val reasoning = root.descendants.filterIsInstance<android.widget.Switch>()
                    .firstOrNull { it.text == "Reasoning" } ?: return@waitFor false
                check(!reasoning.isChecked)
                reasoning.performClick()
                true
            }
            waitFor("Model selection") { it.button("Text Model")?.performClick() == true }
            waitFor("Search focus") { root ->
                val field = root.descendants.filterIsInstance<EditText>().firstOrNull() ?: return@waitFor false
                if (root.descendants.none { it is ListView }) return@waitFor false
                field.requestFocus()
                field.setText("Text")
                field.context.getSystemService(InputMethodManager::class.java).showSoftInput(field, 0)
            }
            waitFor("Model list must fit above keyboard") { root ->
                val list = root.descendants.filterIsInstance<ListView>().firstOrNull() ?: return@waitFor false
                val insets = root.rootWindowInsets ?: return@waitFor false
                val location = IntArray(2)
                list.getLocationInWindow(location)
                val ime = insets.getInsets(WindowInsets.Type.ime()).bottom
                ime > 0 && list.height > 0 && location[1] + list.height <= root.height - ime
            }
            runOnMainSync { screen.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE }
            waitFor("Search lost on rotation") { root ->
                if (root.width <= root.height) return@waitFor false
                val list = root.descendants.filterIsInstance<ListView>().firstOrNull() ?: return@waitFor false
                val field = root.descendants.filterIsInstance<EditText>().single()
                check(field.text.toString() == "Text")
                field.setText("Text-29")
                check(list.count == 1)
                list.performItemClick(null, 0, 0)
            }
            waitFor("Lost tested key or selection") { root ->
                root.button("Text Model")?.text?.endsWith("Text 29") == true &&
                    root.descendants.filterIsInstance<android.widget.Switch>().none { it.text == "Reasoning" } &&
                    root.descendants.filterIsInstance<EditText>().single().text.toString() == "sample"
            }
        } finally {
            runOnMainSync { screen.finish() }
        }
    }

    override fun onStart() {
        var installed: org.eimg.mboard.translation.ModelPack? = null
        val result = runCatching {
            if (suite in setOf("saved", "reader", "aloud")) {
                val library = org.eimg.mboard.speech.ReadingVoices(targetContext)
                val choice = org.eimg.mboard.speech.ReadingVoice.HTET_MYAT
                val pack = library.pack(choice)
                targetContext.cacheDir.resolve(pack.zip.name).copyTo(pack.partial, overwrite = true)
                pack.download(org.eimg.mboard.translation.ModelPack.Work(pack.zip.bytes))
                runOnMainSync { library.didInstall(choice) }
                check(library.selected == choice)
            }
            if (suite == "saved") {
                checkSavedAudio()
                return@runCatching
            }
            if (suite == "recordings") {
                checkOriginalAudio()
                return@runCatching
            }
            if (suite == "review" || suite == "japanese" || suite == "storeTranslation") {
                val root = targetContext.noBackupFilesDir.resolve("translator")
                check(!root.exists()) { "Requires a new disposable test profile" }
                installed = org.eimg.mboard.translation.ModelPack(root).also { pack ->
                    targetContext.cacheDir.resolve("mboard-public.zip").inputStream().use {
                        pack.unpack(it, org.eimg.mboard.translation.ModelPack.Work(pack.size))
                    }
                }
            }
            if (suite == "japanese") {
                checkJapaneseDraft()
                return@runCatching
            }
            if (suite == "downloaded") {
                checkDownloadedTranslation()
                return@runCatching
            }
            if (suite == "translation") {
                translations()
                return@runCatching
            }
            if (suite == "voices") {
                val library = org.eimg.mboard.speech.ReadingVoices(targetContext)
                check(library.installed().isEmpty() && library.selected == null) { "Requires a new disposable test profile" }
                val samples = mutableSetOf<Int>()
                for (choice in org.eimg.mboard.speech.ReadingVoice.entries) {
                    targetContext.assets.openFd("voices/${choice.id}.m4a").use {
                        val player = android.media.MediaPlayer()
                        try {
                            player.setDataSource(it)
                            player.prepare()
                            check(player.duration in 3000..7000)
                        } finally { player.release() }
                    }
                    val pack = library.pack(choice)
                    check(targetContext.cacheDir.resolve(pack.zip.name).isFile)
                    targetContext.cacheDir.resolve(pack.zip.name).copyTo(pack.partial, overwrite = true)
                    pack.download(org.eimg.mboard.translation.ModelPack.Work(pack.zip.bytes))
                    check(pack.ready())
                    runOnMainSync { library.didInstall(choice) }
                    check(library.selected == choice)
                    org.eimg.mboard.speech.Nara(false, pack.folder).use { model ->
                        var frames = 0
                        var hash = 1
                        model.render(org.json.JSONArray("""[{"symbols":["miɴ→","ɡə","la→","pa→","."],"sentenceEnd":true}]"""),
                            java.util.concurrent.atomic.AtomicBoolean()) { pcm, _, _ ->
                            frames += pcm.size
                            hash = hash * 31 + pcm.contentHashCode()
                        }
                        check(frames > 1000 && samples.add(hash))
                    }
                    runOnMainSync { library.remove(choice) }
                    check(library.selected == null && !pack.ready())
                }
                return@runCatching
            }
            if (suite == "systemVoice" || suite == "missingVoice") {
                val events = java.util.concurrent.LinkedBlockingQueue<String>()
                lateinit var voice: org.eimg.mboard.speech.BurmeseVoice
                fun next() = events.poll(20, java.util.concurrent.TimeUnit.SECONDS) ?: error("Missing speech event")
                val reading = "အသံထွက်ဖတ်နေသည်"
                runOnMainSync {
                    voice = org.eimg.mboard.speech.BurmeseVoice(targetContext) { message, _ -> events.add(message) }
                    voice.play("No fallback", "xx")
                }
                try {
                    check(next() == org.eimg.mboard.speech.BurmeseVoice.PREPARING)
                    check(next().contains("offline"))
                    if (suite == "missingVoice") {
                        runOnMainSync {
                            check(!voice.playing)
                            voice.play("สวัสดี", "th")
                            voice.stop()
                        }
                        check(next() == org.eimg.mboard.speech.BurmeseVoice.PREPARING)
                        check(next().isEmpty())
                        check(events.poll(1, java.util.concurrent.TimeUnit.SECONDS) == null)
                        return@runCatching
                    }
                    runOnMainSync { voice.play("The quick brown fox jumps over the lazy dog.", "en") }
                    check(next() == org.eimg.mboard.speech.BurmeseVoice.PREPARING)
                    val started = next()
                    check(started == reading) { started }
                    runOnMainSync { voice.toggle(); voice.speed = 1.2f; voice.toggle() }
                    check(next() == "Paused")
                    check(next() == org.eimg.mboard.speech.BurmeseVoice.PREPARING)
                    check(next() == reading)
                    check(next().isEmpty())
                } finally { runOnMainSync { voice.cancel() } }
                return@runCatching
            }
            if (suite == "aloud") {
                val result = java.util.concurrent.LinkedBlockingQueue<String>()
                lateinit var voice: org.eimg.mboard.speech.BurmeseVoice
                runOnMainSync {
                    voice = org.eimg.mboard.speech.BurmeseVoice(targetContext, fast = true) { message, _ -> result.add(message) }
                    voice.prepare()
                }
                try {
                    runOnMainSync { voice.play("မြန်".repeat(2001)) }
                    check(result.poll(3, java.util.concurrent.TimeUnit.SECONDS) ==
                        org.eimg.mboard.speech.ReadingLimit.DRAFT.message)
                    // Replace an in-flight preview. Neither text may start audio before Play.
                    runOnMainSync { voice.preview("This text should never play.") }
                    SystemClock.sleep(300)
                    val preview = "Hello world.\n\nOne more sentence."
                    runOnMainSync { voice.preview(preview) }
                    check(result.poll(3, java.util.concurrent.TimeUnit.SECONDS) == null)

                    // The keyboard can sit at the Play button while a note needs
                    // the same serial worker with a different memory profile.
                    val events = java.util.concurrent.LinkedBlockingQueue<String>()
                    lateinit var note: org.eimg.mboard.speech.BurmeseVoice
                    runOnMainSync {
                        note = org.eimg.mboard.speech.BurmeseVoice(targetContext, fast = false) { msg, _ -> events.add(msg) }
                        note.preview("Hello world.")
                        note.play("Hello world.", following = listOf("မင်္ဂလာပါ။", "One more section."))
                    }
                    try {
                        for (expected in listOf("ခဏစောင့်ပါ...", "အသံထွက်ဖတ်နေသည်", "")) {
                            check(events.poll(90, java.util.concurrent.TimeUnit.SECONDS) == expected) {
                                "A silent preview blocked the note"
                            }
                        }
                        check(result.isEmpty())
                    } finally { runOnMainSync { note.cancel() } }
                    var replay = false
                    for (sample in listOf(preview, preview, "Hello." + " ".repeat(4900) + "Goodbye.", "မင်္ဂလာပါရှင်။ ဒီနေ့ meeting ရှိတယ်။",
                        "ဒီနေ့   မိုးရွာတယ်။ အပြင်မထွက်ဖြစ်ဘူး။ အိမ်မှာပဲ နေလိုက်တယ်။",
                        "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။\nမနက်ဖြန် ဘယ်အချိန် တွေ့ကြမလဲ။\nဒီနေ့ meeting ရှိတယ်။ Hello world.",
                        "မနက်စောစော လမ်းလျှောက်ထွက်တော့ မိုးဖွဲဖွဲလေး ရွာနေတယ်။\nလမ်းထောင့်က လက်ဖက်ရည်ဆိုင်မှာ ခဏဝင်ထိုင်ရင်း သူငယ်ချင်းဟောင်းတစ်ယောက်နဲ့ ပြန်ဆုံခဲ့တယ်။\nအရင်က အကြောင်းတွေ ပြန်ပြောရင်း အချိန်ကုန်လို့ ကုန်မှန်းတောင် မသိလိုက်ဘူး။")) {
                        var immediate = false
                        runOnMainSync {
                            // Reuse unscaled audio and drain the track at a slower speed.
                            voice.speed = if (sample == preview && replay) 0.8f else 1f
                            voice.play(sample, limit = org.eimg.mboard.speech.ReadingLimit.KEYBOARD)
                            immediate = result.contains("အသံထွက်ဖတ်နေသည်")
                        }
                        if (sample == preview && replay) check(immediate) { "Replay waited for generation" }
                        replay = true
                        for (expected in listOf("ခဏစောင့်ပါ...", "အသံထွက်ဖတ်နေသည်", "")) {
                            val actual = result.poll(90, java.util.concurrent.TimeUnit.SECONDS)
                            check(actual == expected) { "Playback expected '$expected', got '$actual'" }
                        }
                    }
                    runOnMainSync { voice.preview("Pending preview") }
                } finally { runOnMainSync { voice.cancel() } }
                return@runCatching
            }
            if (suite == "reader") {
                checkLiteReader()
                return@runCatching
            }
            if (suite == "speech") {
                publicSpeechSample()
                return@runCatching
            }
            if (suite == "storeTranslation") {
                Prefs(targetContext).apply {
                    dismissProOffer()
                    set("systemColors", false)
                    val screen = targetContext.resources.configuration
                    heightPercent = if (screen.smallestScreenWidthDp >= 600 && screen.screenHeightDp > screen.screenWidthDp) 100 else 110
                }
            }
            if (suite == "smoke" || suite == "store") {
                Prefs(targetContext).apply {
                    for (language in RegionalLanguage.entries) set(language.code, true)
                    if (suite == "store") {
                        set("systemColors", false)
                        set("emojiRow", true)
                    } else {
                        set("paliSanskrit", true)
                    }
                }
            }
            if (suite == "assist") {
                Prefs(targetContext).apply {
                    set("numbers", true)
                    set("emojiRow", true)
                    heightPercent = 110
                    setLabelPercent(true, 135)
                }
            }
            // Selecting before am instrument can leave Android waiting for the killed IME.
            if (selectIme) {
                android.os.ParcelFileDescriptor.AutoCloseInputStream(uiAutomation.executeShellCommand(
                    "ime set org.eimg.mboard/.Keyboard"
                )).use { it.readBytes() }
            }
            uiAutomation.serviceInfo = uiAutomation.serviceInfo.apply {
                flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS or
                    AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS
            }
            if (suite == "byok") {
                checkByok()
                return@runCatching
            }
            if (suite == "editors") {
                externalEditors()
                return@runCatching
            }
            val activity = startActivitySync(Intent(targetContext, Practice::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)) as Practice
            try {
                awaitResult("Practice window") { activity.hasWindowFocus() }
                runOnMainSync {
                    if (suite == "editing") {
                        // Match the editor flags on a Google Keep note.
                        activity.field.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or
                            InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or InputType.TYPE_TEXT_FLAG_AUTO_CORRECT or
                            InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                        activity.field.setText("one two\nabc xyz")
                    }
                    if (suite == "store" || suite == "storeTranslation") {
                        activity.field.setText(if (suite == "store") "မင်္ဂလာပါ။ Hello, Myanmar!" else "နေကောင်းလား။")
                        activity.field.setSelection(activity.field.length())
                    }
                    if (suite == "review") {
                        activity.field.setText("Thank you.")
                        activity.field.setSelection(activity.field.length())
                    }
                    activity.field.requestFocus()
                    activity.getSystemService(InputMethodManager::class.java)
                        .showSoftInput(activity.field, 0)
                }
                checkPracticeTabs(activity, visible = false)
                var checkpoint = 0
                fun expect(value: String) {
                    checkpoint++
                    var actual = ""
                    // Identify the failing editor assertion without printing either draft.
                    awaitResult("Practice mismatch", {
                        val first = actual.commonPrefixWith(value).length
                        "$suite check $checkpoint, offset $first, expected length ${value.length}, got ${actual.length}"
                    }) {
                        runOnMainSync { actual = activity.field.text.toString() }
                        actual == value
                    }
                }
                if (suite == "store" || suite == "storeTranslation") {
                    fun capture(name: String) {
                        uiAutomation.waitForIdle(500, 5000)
                        val image = checkNotNull(uiAutomation.takeScreenshot())
                        try {
                            java.io.File(targetContext.cacheDir, "$name.png").outputStream().use {
                                check(image.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it))
                            }
                        } finally { image.recycle() }
                    }
                    if (suite == "storeTranslation") {
                        tap("Language Tools")
                        tap("Translate to English")
                        awaitResult("English preview") {
                            uiAutomation.windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
                                ?.root?.findAccessibilityNodeInfosByText("Apply changes")?.isNotEmpty() == true
                        }
                        expect("နေကောင်းလား။")
                        capture("02-translation")
                        return@runCatching
                    }
                    awaitResult("Emoji Row") {
                        uiAutomation.windows.any { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD &&
                            it.root?.findAccessibilityNodeInfosByText("😂")?.isNotEmpty() == true }
                    }
                    capture("01-burmese")
                    tap("Switch to English", longPress = true)
                    capture("04-languages")
                    return@runCatching
                }
                if (suite == "review") {
                    tap("Refine", longPress = true)
                    tap("Translate")
                    tap("Close panel")
                    tap("Translate")
                    expect("Thank you.")
                    tap("Apply changes")
                    expect("ကျေးဇူးတင်ပါတယ်။")
                    tap("Undo")
                    expect("Thank you.")
                    tap("Keyboard tools")
                    tap("Language Tools")
                    tap("Translate to မြန်မာ")
                    tap("Apply changes")
                    expect("ကျေးဇူးတင်ပါတယ်။")
                    tap("Undo")
                    expect("Thank you.")

                    // Fresh profile with only the English model. Never initiate a pack download.
                    val japanese = Direction(false, "ja")
                    val source = "ကျေးဇူးတင်ပါတယ်။"
                    runOnMainSync {
                        Languages.remember(activity, japanese)
                        activity.field.setText(source)
                        activity.field.setSelection(source.length)
                    }
                    tap("Keyboard tools")
                    tap("Language Tools")
                    tap("Translate to Japanese")
                    tap("Show English")
                    awaitResult("English preview") {
                        uiAutomation.windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
                            ?.root?.findAccessibilityNodeInfosByText("Apply changes")?.isNotEmpty() == true
                    }
                    expect(source)
                    tap("Apply changes")
                    awaitResult("English preview was not applied") {
                        var text = ""
                        runOnMainSync { text = activity.field.text.toString() }
                        !text.contains(source) && text.contains("thank", ignoreCase = true)
                    }
                    tap("Undo")
                    expect(source)
                    check(Languages.preferred(activity) == japanese) { "Fallback changed the preferred language" }
                    return@runCatching
                }
                if (suite == "editing") {
                    fun selection(start: Int, end: Int = start) {
                        val deadline = SystemClock.elapsedRealtime() + 5000
                        var actual = -1 to -1
                        do {
                            runOnMainSync { actual = activity.field.selectionStart to activity.field.selectionEnd }
                            if (actual == (start to end)) return
                            SystemClock.sleep(50)
                        } while (SystemClock.elapsedRealtime() < deadline)
                        error("Expected selection $start..$end but found $actual")
                    }
                    tap("Keyboard tools")
                    tap("Text editing")
                    // Focusing the practice field can move the caret during IME startup.
                    runOnMainSync { activity.field.setSelection(0) }
                    tap("Line end")
                    selection(7)
                    tap("Line start")
                    selection(0)
                    tap("Cursor down")
                    selection(8)
                    tap("Cursor up")
                    selection(0)
                    tap("Text end")
                    selection(15)
                    tap("Previous word")
                    selection(12)
                    tap("Next word")
                    selection(15)
                    tap("Text start")
                    selection(0)
                    tap("Select")
                    tap("Cursor right")
                    selection(0, 1)
                    tap("Cursor right")
                    selection(0, 2)
                    tap("Deselect")
                    selection(2)
                    tap("Select all")
                    selection(0, 15)
                    tap("Copy")
                    tap("Text end")
                    selection(15)
                    tap("Select")
                    tap("Cursor left")
                    selection(15, 14)
                    tap("Cut")
                    expect("one two\nabc xy")
                    tap("Paste")
                    expect("one two\nabc xyz")
                    tap("Undo")
                    expect("one two\nabc xy")
                    tap("Redo")
                    expect("one two\nabc xyz")
                    tap("Close panel")
                    if (android.os.Build.VERSION.SDK_INT >= 29) {
                        // Exercise the real IME and editor without a model download or recognition.
                        runOnMainSync {
                            val buttons = ArrayList<View>()
                            WindowInspector.getGlobalWindowViews().forEach {
                                it.findViewsWithText(buttons, "Keyboard tools", View.FIND_VIEWS_WITH_CONTENT_DESCRIPTION)
                            }
                            val keyboard = buttons.first { it.isShown }.context as Keyboard
                            keyboard.handwritingModel = object : InkModel by BurmeseInk {
                                override fun observe(context: android.content.Context, listener: (InkState) -> Unit) {
                                    listener(InkState.READY)
                                }
                            }
                            activity.field.setSelection(activity.field.length())
                        }
                        tap("Keyboard tools")
                        tap("လက်ရေး")
                        tap("Return")
                        expect("one two\nabc xyz\n")
                        tap("Backspace")
                        expect("one two\nabc xyz")
                        tap("Back to keyboard")
                    }
                    // Exercise the app's own Paste command, bypassing the IME.
                    tap("Switch to English")
                    runOnMainSync {
                        activity.getSystemService(ClipboardManager::class.java)
                            .setPrimaryClip(ClipData.newPlainText("test", "Hel"))
                        activity.field.selectAll()
                        check(activity.field.onTextContextMenuItem(android.R.id.paste))
                    }
                    expect("Hel")
                    awaitResult("Restore shortcuts after host Paste", {
                        "paste=${onToolbar("Quick Paste")} completion=${onToolbar("Hello")}"
                    }) { onToolbar("Language Tools") }
                    SystemClock.sleep(350) // Let delayed suggestions and clipboard notifications arrive.
                    check(onToolbar("Language Tools") && !onToolbar("Hello"))
                    tap("l")
                    expect("Hell")
                    awaitResult("Resume predictions after host Paste") { onToolbar("Hello") }
                    return@runCatching
                }
                if (suite == "assist") {
                    // A prefix change revokes the previous tap before the row
                    // redraws. Accessibility can be idle during that interval,
                    // even when the old and new suggestions have the same title.
                    fun choose(title: String) {
                        var visibleSince: Long? = null
                        awaitResult("Stable suggestion $title") {
                            if (!onToolbar(title)) {
                                visibleSince = null
                                return@awaitResult false
                            }
                            val now = SystemClock.elapsedRealtime()
                            if (visibleSince == null) visibleSince = now
                            now - checkNotNull(visibleSince) >= 250
                        }
                        uiAutomation.waitForIdle(200, 5000)
                        tap(title)
                    }
                    // The offline wand still opens customization on a hold.
                    tap("Refine", longPress = true)
                    tap("Read Aloud")
                    tap("Close panel")
                    tap("Read Aloud")
                    awaitResult("Empty Read Aloud shortcut") {
                        uiAutomation.windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
                            ?.root?.findAccessibilityNodeInfosByText("Paste & Listen")?.isNotEmpty() == true
                    }
                    tap("Close panel")
                    tap("က")
                    expect("က")
                    tap("Delete")
                    expect("")
                    tap("Keyboard tools")
                    tap("Language Tools")
                    awaitResult("Empty workspace") {
                        uiAutomation.windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }
                            ?.root?.findAccessibilityNodeInfosByText("Offline Mode")?.isNotEmpty() == true
                    }
                    tap("Close panel")
                    expect("")
                    tap("Switch to English")
                    tap("I")
                    choose("I'll")
                    expect("I'll")
                    tap("Space")
                    expect("I'll ")
                    runOnMainSync { activity.field.text.clear() }
                    expect("")
                    for (c in "Good mir") tap(if (c == ' ') "Space" else c.toString())
                    expect("Good mir")
                    choose("morning")
                    expect("Good morning")
                    for (c in "jeyb") tap(c.toString())
                    awaitResult("Fuzzy completion") { onToolbar("keyboard") }
                    tap("Space")
                    expect("Good morning jeyb ")
                    for (c in "hellowrold") tap(c.toString())
                    expect("Good morning jeyb hellowrold")
                    choose("hello world")
                    expect("Good morning jeyb hello world")
                    for (c in "howareyou") tap(c.toString())
                    awaitResult("Missing spaces") { onToolbar("how are you") }
                    tap("Space")
                    expect("Good morning jeyb hello world howareyou ")
                    runOnMainSync { activity.field.text.clear() }
                    expect("")
                    // Train with two deliberate choices. Replay before the next
                    // space and verify both deferred gaps in the real editor.
                    for (c in "Fairway") tap(c.toString())
                    tap("Space")
                    for (c in "techn") tap(c.toString())
                    expect("Fairway techn")
                    choose("technology")
                    expect("Fairway technology")
                    for (c in "pag") tap(c.toString())
                    expect("Fairway technology pag")
                    choose("page")
                    expect("Fairway technology page")
                    tap("Space")
                    for (c in "fairway") tap(c.toString())
                    choose("technology")
                    choose("page")
                    expect("Fairway technology page fairway technology page")
                    runOnMainSync { activity.field.text.clear() }
                    expect("")
                    tap("Symbols")
                    for (c in "3+4=") tap(c.toString())
                    expect("3+4=")
                    tap("Show toolbar")
                    tap("Read Aloud")
                    tap("Close panel")
                    expect("3+4=")
                    tap("Language Tools")
                    tap("Read Aloud", longPress = true)
                    tap("Back to editing")
                    tap("Close panel")
                    expect("3+4=")
                    tap("Delete")
                    tap("=")
                    tap("3+4=7")
                    expect("3+4=7")
                    noSuggestionUndo()
                    tap("Delete")
                    expect("3+4=")
                    tap("Letters")
                    tap(",", longPress = true)
                    tap("Search emoji")
                    for (c in "heart") tap(c.toString())
                    expect("3+4=")
                    tap("red heart")
                    expect("3+4=❤️")
                    check(org.eimg.mboard.ui.Prefs(targetContext).data.getString("recents", null) == "❤️") {
                        "Recent emoji"
                    }
                    tap(",", longPress = true)
                    tap("Delete")
                    expect("3+4=")
                    tap("red heart")
                    expect("3+4=❤️")
                    tap("Back")
                    tap("Switch to Burmese")
                    tap("၁")
                    tap("က")
                    tap("face with tears of joy")
                    tap("face with tears of joy")
                    expect("3+4=❤️၁က😂😂")
                    tap("thumbs up", longPress = true)
                    tap("thumbs up: medium skin tone")
                    expect("3+4=❤️၁က😂😂👍🏽")
                    tap("က")
                    expect("3+4=❤️၁က😂😂👍🏽က")
                    runOnMainSync { activity.field.text.clear() }
                    expect("")
                    for (c in "စိတ်ဆိုးတယ်") tap(c.toString())
                    expect("စိတ်ဆိုးတယ်")
                    tap("😡")
                    expect("စိတ်ဆိုးတယ်😡")
                    noSuggestionUndo()
                    if (android.os.Build.VERSION.SDK_INT >= 30) {
                        runOnMainSync {
                            activity.getSystemService(InputMethodManager::class.java)
                                .hideSoftInputFromWindow(activity.field.windowToken, 0)
                        }
                        checkPracticeTabs(activity, visible = true)
                    }
                    return@runCatching
                }
                tap("ေ")
                expect("\u200Cေ")
                tap("က")
                expect("ကေ")
                tap("Delete")
                expect("က")
                tap("Switch to English")
                tap("Space")
                tap("A")
                expect("က A")
                tap("v", longPress = true)
                tap("o", longPress = true)
                expect("က Av̀ö")
                tap("Delete")
                tap("Delete")
                expect("က A")
                runOnMainSync { activity.field.setSelection(0, 1) }
                tap("B")
                expect("B A")
                if (suite == "smoke") {
                    tap("Switch to Shan")
                    for (key in "ႄတႉႄတႉ") tap(key.toString())
                    expect("B တႄႉတႄႉ A")
                    runOnMainSync { activity.field.setSelection(2, activity.field.length() - 2) }
                    tap("Switch to Mon")
                    for (key in "မန်") tap(key.toString())
                    tap("တ")
                    tap("်", longPress = true)
                    tap("ၚ")
                    tap("၊")
                    for (key in listOf("ပ", "ါ", "ေ", "ရ", "ာ")) tap(key)
                    expect("B မန်တ္ၚ၊ပါရော A")
                    for (key in "ေဆေ") tap(key.toString())
                    expect("B မန်တ္ၚ၊ပါရောဆေ\u200Cေ A")
                    tap("က")
                    tap("Delete")
                    expect("B မန်တ္ၚ၊ပါရောဆေ\u200Cေ A")
                    tap("ရ")
                    tap("ရ", longPress = true)
                    expect("B မန်တ္ၚ၊ပါရောဆေရေ။ A")
                    runOnMainSync { activity.field.setSelection(2, activity.field.length() - 2) }
                    tap("Switch to S’gaw Karen")
                    tap("ပ")
                    tap("ဲ")
                    tap("Shift")
                    for (key in "ြတီ") tap(key.toString())
                    expect("B ပဲတြီ A")
                    runOnMainSync { activity.field.setSelection(2, activity.field.length() - 2) }
                    tap("Switch to Eastern Pwo Karen")
                    for (key in "ၯာင်ႋေကာြ") tap(key.toString())
                    expect("B ၯာင်ႋကြော A")
                    tap("Switch to Western Pwo Karen")
                    tap("ထ", longPress = true)
                    for (key in "ၧၪ့") tap(key.toString())
                    expect("B ၯာင်ႋကြောၦၧၪ့ A")
                    tap("Delete")
                    expect("B ၯာင်ႋကြောၦၧၪ A")
                    tap("Shift")
                    tap("ြ")
                    tap("က")
                    expect("B ၯာင်ႋကြောၦၧၪကြ A")
                    runOnMainSync { activity.field.setSelection(2, activity.field.length() - 2) }
                    tap("Switch to Ta’ang")
                } else {
                    tap("Switch to Burmese")
                }
                tap("ခ")
                expect("B ခ A")
                if (suite == "smoke") {
                    tap("ဴ")
                    expect("B ခဴ A")
                    tap("Delete")
                    tap("ေ")
                    tap("ႎ")
                    tap("Shift")
                    tap("ႏ")
                    expect("B ခႎေႏ A")
                    tap("Delete")
                    for ((key, tone) in listOf("ည" to "ႇ", "ယ" to "ႈ", "း" to "ႏ")) {
                        tap(key, longPress = true)
                        expect("B ခႎေ${tone} A")
                        tap("Delete")
                    }
                    expect("B ခႎေ A")
                    tap("Shift")
                    tap("သ")
                    tap("ူ")
                    expect("B ခႎေသူ A")
                    tap("ႎ", longPress = true)
                    expect("B ခႎေသူသ A")
                    tap("Switch to Pa’O")
                    tap("ႏ")
                    expect("B ခႎေသူသႏ A")
                    tap("Delete")
                    tap("Switch to Burmese")
                    tap("သ")
                    tap("ုံ")
                    expect("B ခႎေသူသသုံ A")
                }
            } finally {
                runOnMainSync { activity.finish() }
            }
        }
        installed?.remove()
        finish(if (result.isSuccess) Activity.RESULT_OK else Activity.RESULT_CANCELED, Bundle().apply {
            putString("smoke", result.exceptionOrNull()?.message ?: if (result.isSuccess) "PASS" else "FAIL")
        })
    }
}
