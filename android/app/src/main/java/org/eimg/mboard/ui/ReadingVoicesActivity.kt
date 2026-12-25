package org.eimg.mboard.ui

import android.content.Intent
import android.media.MediaPlayer
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import org.eimg.mboard.R
import org.eimg.mboard.speech.ReadingVoice
import org.eimg.mboard.speech.ReadingVoices
import org.eimg.mboard.speech.VoicePack
import org.eimg.mboard.translation.ModelPack
import kotlin.math.roundToInt

/** Transfers survive navigation and rotation. Partial ZIPs also survive process death. */
private object Transfers {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    var installedRevision by mutableIntStateOf(0)
        private set
    private val running = mutableStateMapOf<ReadingVoice, ModelPack.Work>()
    private val progress = mutableStateMapOf<ReadingVoice, Long>()
    private val errors = mutableStateMapOf<ReadingVoice, String>()
    enum class Stopping { PAUSE, CANCEL }
    private val stopping = mutableStateMapOf<ReadingVoice, Stopping>()
    fun stopping(voice: ReadingVoice) = stopping[voice]
    fun active(voice: ReadingVoice) = running.containsKey(voice)
    fun bytes(voice: ReadingVoice, pack: VoicePack) = progress[voice] ?: pack.partial.length()
    fun error(voice: ReadingVoice) = errors[voice]

    fun start(voice: ReadingVoice, pack: VoicePack, library: ReadingVoices) {
        if (active(voice) || pack.ready()) return
        library.pinSelection()
        errors.remove(voice)
        lateinit var work: ModelPack.Work
        work = ModelPack.Work(pack.zip.bytes) { _, bytes ->
            scope.launch { if (running[voice] === work) progress[voice] = bytes }
        }
        running[voice] = work
        scope.launch {
            try {
                withContext(Dispatchers.IO) { pack.download(work) }
                library.didInstall(voice)
                installedRevision++
            } catch (_: Exception) {
                if (!work.cancelled) errors[voice] = "Download failed. Check your connection and free space."
            } finally {
                if (stopping.remove(voice) == Stopping.CANCEL) clear(voice, pack)
                progress.remove(voice)
                running.remove(voice)
            }
        }
    }

    private fun clear(voice: ReadingVoice, pack: VoicePack) {
        if (!pack.discardDownload()) errors[voice] = "Couldn’t remove download."
        else errors.remove(voice)
    }

    fun stop(voice: ReadingVoice, pack: VoicePack, cancel: Boolean) {
        val work = running[voice]
        if (work == null) {
            if (cancel) clear(voice, pack)
            return
        }
        if (stopping[voice] == Stopping.CANCEL) return
        stopping[voice] = if (cancel) Stopping.CANCEL else Stopping.PAUSE
        work.cancelled = true
    }
}

class ReadingVoicesActivity : MBoardActivity() {
    private val library by lazy { ReadingVoices(this) }
    private var preview by mutableStateOf<ReadingVoice?>(null)
    private var player: MediaPlayer? = null
    private var revision by mutableIntStateOf(0)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        for (voice in ReadingVoice.entries) {
            if (!Transfers.active(voice)) library.pack(voice).recover()
        }
        page(TITLE) {
            item(material {
                Column {
                    Text("Nara Mini v1", style = MaterialTheme.typography.titleLarge)
                    TextButton({ link(ReadingVoices.ORIGINAL) }) { Text("YeeNyunn/nara-mini-v1 ↗") }
                    Text("Optimized by MBoard", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    val changed = Transfers.installedRevision
                    if (remember(changed, revision) { library.showUpgradeNotice }) {
                        Text("MBoard ရဲ့ ဖိုင်အရွယ်အစားကို လျှော့ချနိုင်ဖို့ အသံတွေကို သီးခြားဒေါင်းလုဒ်လုပ်ရတဲ့စနစ် ပြောင်းထားပါတယ်။ အဆင်မပြေမှုအတွက် တောင်းပန်ပါတယ်။", Modifier.padding(top = 12.dp),
                            style = MaterialTheme.typography.bodySmall, lineHeight = 23.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Spacer(Modifier.height(16.dp))
                    Surface(shape = RoundedCornerShape(22.dp), color = MaterialTheme.colorScheme.surfaceContainer) {
                        Column {
                            for (voice in ReadingVoice.entries) {
                                if (voice != ReadingVoice.HTET_MYAT) HorizontalDivider()
                                key(voice, revision, changed) { VoiceRow(voice) }
                            }
                        }
                    }
                    Text("အသံနမူနာကို နားထောင်ရန် ▶ ကို နှိပ်ပါ။ ပထမဆုံး ဒေါင်းလုဒ်လုပ်သည့်အသံကို အလိုအလျောက် ရွေးပေးပါမည်။ အသံပြောင်းရန် ဒေါင်းလုဒ်လုပ်ထားသော အသံအမည်ကို နှိပ်ပါ။",
                        Modifier.padding(12.dp), style = MaterialTheme.typography.bodySmall, lineHeight = 24.sp)
                }
            }, 0)
            group { guideRow(Help.READ_ALOUD, R.drawable.ic_help) }
            group {
                item(settingRow("Voice downloads · GitHub ↗") {
                    link(ReadingVoices.RELEASES + "tag/" + ReadingVoices.VERSION)
                }, 0)
                item(settingRow(Help.CREDITS, kind = RowKind.PAGE) {
                    startActivity(Intent(context, Help::class.java).putExtra(Help.GUIDE, Help.CREDITS))
                }, 0)
            }
            note("Optional voices download from GitHub. For other languages, hold the speaker in Translate & Listen, then tap the voice name. Play sends text to your Android speech engine using an installed offline voice. System voices are for playback only.")
        }
    }

    override fun onResume() {
        super.onResume()
        revision++
    }

    override fun onPause() {
        stop()
        super.onPause()
    }

    private fun link(url: String) {
        runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }.onFailure {
            Toast.makeText(this, "Couldn’t open link.", Toast.LENGTH_SHORT).show()
        }
    }

    private fun stop() {
        player?.release()
        player = null
        preview = null
    }

    private fun play(voice: ReadingVoice) {
        val previous = preview
        stop()
        if (previous == voice) return
        try {
            val clip = MediaPlayer()
            player = clip
            assets.openFd("voices/${voice.id}.m4a").use { clip.setDataSource(it) }
            clip.setOnCompletionListener { if (player === it) stop() }
            clip.setOnErrorListener { p, _, _ -> if (player === p) stop(); true }
            clip.prepare()
            clip.start()
            preview = voice
        } catch (_: Exception) {
            stop()
            Toast.makeText(this, "Couldn’t play the sample.", Toast.LENGTH_SHORT).show()
        }
    }

    @Composable private fun VoiceRow(voice: ReadingVoice) {
        val pack = library.pack(voice)
        val current = library.selected
        val busy = Transfers.active(voice)
        val ready = pack.ready()
        val saved = Transfers.bytes(voice, pack)
        val failure = Transfers.error(voice)
        val colors = MaterialTheme.colorScheme
        val playing = preview == voice
        val size = when {
            ready -> mb(pack.sizes.values.sum())
            else -> mb(pack.zip.bytes)
        }
        val action: @Composable () -> Unit = {
            if (ready) {
                if (current == voice) Icon(painterResource(R.drawable.ic_check), "Selected", tint = colors.primary)
                Options(voice)
            } else if (!busy && (saved == 0L || failure != null)) {
                FilledTonalButton({ Transfers.start(voice, pack, library) },
                    contentPadding = PaddingValues(horizontal = 14.dp)) {
                    Text(if (failure == null) "Download" else "Retry")
                }
            }
        }
        Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp)) {
            val width = LocalWindowInfo.current.containerSize.width
            val stack = with(LocalDensity.current) { fontScale > 1.15f || width.toDp() < 360.dp }
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton({ play(voice) }) {
                    Icon(painterResource(if (playing) R.drawable.ic_speech_stop else R.drawable.ic_speech_play),
                        (if (playing) "Stop " else "Preview ") + voice.title, tint = colors.primary)
                }
                Column(Modifier.weight(1f).semantics { selected = current == voice }
                    .clickable(enabled = ready) { library.select(voice); revision++ }.padding(4.dp)) {
                    Text(voice.title, style = MaterialTheme.typography.titleMedium)
                    if (voice == ReadingVoice.HTET_MYAT && current == null) {
                        Text("Recommended", color = colors.primary, style = MaterialTheme.typography.labelSmall)
                    }
                    Text(voice.gender, color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, lineHeight = 24.sp)
                    Text(size, color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
                }
                if (!stack || ready) action()
            }
            if (stack && !ready) Row(Modifier.padding(start = 48.dp)) { action() }
            if (failure != null) Text(failure, color = colors.error, style = MaterialTheme.typography.bodySmall)
            if (!ready && (busy || saved > 0)) {
                val fraction = (saved.toFloat() / pack.zip.bytes).coerceIn(0f, 1f)
                LinearProgressIndicator(progress = { fraction }, modifier = Modifier.fillMaxWidth())
                Text(if (busy && fraction == 1f) "Checking voice…" else
                    "${mb(saved)} of ${mb(pack.zip.bytes)} · ${(100 * fraction).toInt()}%", style = MaterialTheme.typography.bodySmall)
                when (Transfers.stopping(voice)) {
                    Transfers.Stopping.PAUSE -> Text("Pausing…")
                    Transfers.Stopping.CANCEL -> Text("Cancelling…")
                    null -> Row {
                        if (busy) TextButton({ Transfers.stop(voice, pack, false) }) { Text("Pause") }
                        else if (failure == null) TextButton({ Transfers.start(voice, pack, library) }) { Text("Resume") }
                        TextButton({ Transfers.stop(voice, pack, true); revision++ }) { Text("Cancel Download", color = colors.error) }
                    }
                }
            }
        }
    }

    @Composable private fun Options(voice: ReadingVoice) {
        var expanded by remember { mutableStateOf(false) }
        var confirm by remember { mutableStateOf(false) }
        Box {
            IconButton({ expanded = true }) { Icon(painterResource(R.drawable.ic_overflow), "Options for " + voice.title) }
            DropdownMenu(expanded, { expanded = false }) {
                DropdownMenuItem(text = { Text("Remove Voice") }, onClick = { expanded = false; confirm = true })
            }
        }
        if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("Remove ${voice.title}?") },
            text = { Text("You can download this voice again.") },
            dismissButton = { TextButton({ confirm = false }) { Text("Cancel") } },
            confirmButton = { TextButton({
                confirm = false
                runCatching { library.remove(voice) }.onFailure {
                    Toast.makeText(this, "Couldn’t remove voice.", Toast.LENGTH_SHORT).show()
                }
                revision++
            }) { Text("Remove", color = MaterialTheme.colorScheme.error) } })
    }

    companion object {
        const val TITLE = "အသံထွက်ဖတ်ပြခြင်း"
        private fun mb(bytes: Long) = "${(bytes / 1e6).roundToInt()} MB"
    }
}
