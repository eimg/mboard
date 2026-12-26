package org.eimg.mboard.ui

import android.app.AlertDialog
import android.os.Bundle
import android.widget.LinearLayout
import org.eimg.mboard.R
import org.eimg.mboard.translation.Direction
import org.eimg.mboard.translation.Languages
import org.eimg.mboard.translation.ModelStatus
import org.eimg.mboard.translation.Offline

class Models : MBoardActivity() {
    private lateinit var card: ModelCard
    private lateinit var options: LinearLayout
    private lateinit var packs: LinearLayout
    private var changing: String? = null
    private var refresh = 0
    private var failed: String? = null
    private var expanded = false
    private val listener: (ModelStatus) -> Unit = { show(it) }
    private var last: ModelStatus? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        page("Translation") {
            item(column().apply {
                background = tile(colors.soft, 24)
                setPadding(dp(20), dp(18), dp(20), dp(18))
                item(label("English ↔ မြန်မာ", 23f, colors.ink, true), 0)
                item(label("Offline translation · MBoard & MSpeech Lite", 15f, colors.muted), 4)
            })
            card = ModelCard(this@Models)
            item(card.view, 14)
            group { guideRow(Help.TRANSLATION, R.drawable.ic_help) }
            packs = column()
            item(packs, 0)
            options = column()
            item(options, 0)
        }
    }

    override fun onStart() {
        super.onStart()
        Offline.observe(this, listener)
        if (last != null) loadPacks()
    }
    override fun onStop() {
        Offline.forget(listener)
        super.onStop()
    }

    private fun show(state: ModelStatus) {
        val old = last
        last = state
        card.show(state)
        if (old?.ready != state.ready) loadPacks()
        if (old != null && state.copy(percent = old.percent, bytes = old.bytes) == old) return
        showOptions(state)
    }

    private fun showOptions(state: ModelStatus) {
        with(options) {
            removeAllViews()
            if (state.busy != null || (!state.ready && (!state.hasFiles || state.saved > 0L))) return
            group {
                item(settingRow("Remove English ↔ မြန်မာ", icon = R.drawable.ic_trash) {
                    AlertDialog.Builder(this@Models).setTitle("Remove the translation model?")
                        .setMessage("Saved notes and their translations will be kept.")
                        .setNegativeButton("Cancel", null)
                        .setPositiveButton("Remove") { _, _ -> Offline.remove(context) }.show()
                }, 0)
            }
        }
    }

    private fun loadPacks() {
        val version = ++refresh
        val baseReady = last?.ready == true
        if (!baseReady && !Languages.hasManagedPacks(this)) {
            packs.removeAllViews()
            return
        }
        Languages.list(this) { installed ->
            if (isFinishing || isDestroyed || version != refresh) return@list
            with(packs) {
                removeAllViews()
                if (!baseReady && installed.isNullOrEmpty()) return@with
                if (installed == null) {
                    item(action("Retry loading languages") { loadPacks() })
                    return@with
                }
                group("Additional languages") {
                    val all = Languages.choices.filter { it != "en" }
                    for (code in all) {
                        val ready = code in installed
                        if (!baseReady && !ready) continue
                        if (!expanded && !ready && code !in all.take(4) && code != changing && code != failed) continue
                        val subtitle = when {
                            code == changing -> if (ready) "Removing…" else "Downloading…"
                            code == failed -> "Try again · Check connection and storage"
                            ready -> "Installed · Remove"
                            else -> "Download · About 30 MB"
                        }
                        item(settingRow(Languages.title(code), subtitle) {
                            if (changing == null) confirmPack(code, ready)
                        }.apply { isEnabled = changing == null }, 0)
                    }
                    if (baseReady) item(settingRow(if (expanded) "Show fewer" else "All languages") {
                        expanded = !expanded
                        loadPacks()
                    }, 0)
                }
                note("Google ML Kit translates through English on this device. Google receives SDK usage and diagnostic data. Translation text stays on the device.")
            }
        }
    }

    private fun confirmPack(code: String, remove: Boolean) {
        val name = Languages.name(code)
        AlertDialog.Builder(this).setTitle(name)
            .setMessage(if (remove) "Remove the $name language pack from this device?" else packPrompt(Direction(false, code)))
            .setNegativeButton("Cancel", null)
            .setPositiveButton(if (remove) "Remove" else "Download") { _, _ ->
                changing = code
                failed = null
                loadPacks()
                Languages.change(this, code, remove) { ok ->
                    changing = null
                    failed = if (ok) null else code
                    if (!isDestroyed && !isFinishing) loadPacks()
                }
            }.show()
    }
}
