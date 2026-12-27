package org.eimg.mboard.editor

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.eimg.mboard.engine.*
import org.eimg.mboard.engine.VerifiedEdits.Result.*
import org.eimg.mboard.ui.Prefs

/** Only constructed for an eligible prose input. Retain no content beyond this field. */
internal class Writing(
    private val context: Context, private val prefs: Prefs, private val editor: AndroidEditor,
    private val edits: VerifiedEdits, private val session: Session,
    private val dictionaryOnly: Boolean, private val redraw: () -> Unit
) {
    private val main = Handler(Looper.getMainLooper())
    private val saved = if (dictionaryOnly) emptyList() else WordStore.shortcuts(prefs)
    @Volatile private var revision = 0L
    private var deferred: Window? = null
    private var keep: Window? = null
    private var owned: Window? = null
    private var typed = ""
    // A previous word must come from a confirmed manual run or a chosen word
    // in this field. Never infer it from arbitrary text in a host window.
    private var previous: Pair<Window, String>? = null

    private fun trustedPrevious(at: Window, before: Int, my: Boolean = false): String? {
        val (where, token) = previous ?: return null
        val prefix = at.left.dropLast(before)
        val spaces = prefix.length - prefix.trimEnd(' ').length
        val boundary = Window(at.epoch, at.position - before - spaces,
            prefix.dropLast(spaces), at.right)
        return token.takeIf { where.matches(boundary) && Lexicon.previousWord(prefix, my) == token }
    }
    private var offers: List<Candidate> = emptyList()
    private var shownAt: Window? = null
    private var dismissedAt: Window? = null
    var insertedGap = false
        private set
    private var expanded = false
    private val learningEnabled get() = !dictionaryOnly && prefs.learn

    fun cursorChanged(position: Int) {
        if (dismissedAt?.position != position) dismissedAt = null
        // An acknowledgement at the expected caret is normal. Moving away and
        // back must not revive pending spacing or a spelling choice.
        if (deferred?.position != position) deferred = null
        if (keep?.position != position) keep = null
        if (owned?.position != position) {
            owned = null
            typed = ""
        }
    }

    private fun invalidate(keepLabels: Boolean = false) {
        revision++
        main.removeCallbacksAndMessages(null)
        if (!keepLabels) offers = emptyList()
        shownAt = null
    }

    private var deleting = false

    fun clear(forDelete: Boolean = false) {
        deleting = forDelete
        invalidate(keepLabels = forDelete && prefs.suggest)
        deferred = null
        keep = null
        owned = null
        typed = ""
        previous = null
        expanded = false
    }

    fun request(my: Boolean, shift: Shift, letters: Boolean) {
        // Leave the row in place during debounce, but revoke every old tap immediately.
        invalidate(keepLabels = prefs.suggest)
        if (!prefs.suggest) return
        val id = revision
        // Held Delete repeats every 68 ms. Wait through repeats and their
        // selection callbacks so intermediate prefixes never flash on screen.
        val delay = if (deleting) 150L else 60L
        main.postDelayed({
            deleting = false
            val at = editor.read(320)
            if (revision != id) return@postDelayed
            if (dismissedAt?.matches(at) == true) return@postDelayed
            dismissedAt = null
            if (at == null || !at.collapsed || at.left.isEmpty() || dictionaryOnly && at.left.endsWith('=') ||
                keep?.matches(at) == true && deferred == null) {
                if (offers.isNotEmpty()) {
                    offers = emptyList()
                    redraw()
                }
                return@postDelayed
            }
            WordStore.lookup(context, at, my, shift, saved, pendingSpace(at),
                allowHistory = !dictionaryOnly, regional = session.regional, valid = { revision == id }) { list ->
                offers = list.filter { letters || it.kind != Offer.NEXT }
                shownAt = at
                redraw()
            }
        }, delay)
    }

    // Remove stale labels without resetting composition or spacing history.
    fun hideCandidates(dismiss: Boolean = false) {
        // Opening a tool clears the lookup. Keep the user's dismissal for this caret.
        if (dismiss) dismissedAt = shownAt ?: editor.read(320)
        invalidate()
    }

    fun candidates() = offers

    fun accept(candidate: Candidate, my: Boolean): Boolean {
        val at = shownAt ?: return false
        if (candidate !in offers || !prefs.suggest || !at.matches(editor.read(320))) return false
        val wasShortcut = offers.any { it.kind == Offer.SHORTCUT }
        val contextWord = trustedPrevious(at, candidate.before, my)
        if (!session.finish()) return false
        clear()
        edits.forget()
        if (!candidate.keep && edits.apply(at, candidate.before, candidate.input, candidate.after,
                remember = false) != VERIFIED)
            return false
        val result = editor.read(160)?.bounded() ?: return false
        keep = result
        if (!dictionaryOnly && !candidate.keep && !my && candidate.kind != Offer.CALC && result.atEnd &&
            result.left.lastOrNull()?.isLatinLetter() == true) deferred = result
        if (!wasShortcut && candidate.kind != Offer.CALC && learningEnabled) {
            val word = if (candidate.keep) candidate.input else candidate.title
            WordStore.record(context, word, if (candidate.keep || session.regional != null) null else contextWord,
                false, candidate.keep, session.regional)
            if (result.atEnd && result.left.endsWith(word)) previous = result.bounded(48) to word
        }
        return true
    }

    /** Returns true if a shortcut handled this key, including an uncertain commit. */
    fun before(value: String, my: Boolean, at: Window): Boolean {
        dismissedAt = null
        deleting = false
        val literal = keep?.matches(at) == true
        val separate = pendingSpace(at) && !my && value.first().isLatinLetter()
        keep = null
        deferred = null
        expanded = false
        if (dictionaryOnly) return false
        if (value == " " && prefs.autoReplace && !literal) {
            val shortcut = Shortcuts.replacements(at, saved).singleOrNull()
            if (shortcut != null) {
                if (!session.finish()) return true
                val result = edits.apply(at, shortcut.before, shortcut.input.trimEnd(' ') + " ", backspace = true)
                // A rejected selection can still move the caret or select unrelated
                // text. Consume this key even when the expansion could not proceed.
                previous = null
                expanded = result == VERIFIED
                typed = ""
                owned = null
                return true
            }
        }
        insertedGap = separate
        if (separate) session.type(" ")
        // Learn only complete runs of manual English letters started here.
        if (learningEnabled) {
            if (owned?.matches(at) != true) typed = ""
            val prefix = at.left.dropLast(typed.length)
            if (typed.isNotEmpty() && (value == " " || value in listOf(".", ",", "?", "!")) &&
                at.atEnd && Lexicon.safeStart(prefix, at.hasStart) &&
                Shortcuts.replacements(at, saved).isEmpty()) {
                WordStore.record(context, typed, trustedPrevious(at, typed.length), true, false)
                previous = at.bounded(48) to typed
            }
            typed = when {
                my || !value.all(Lexicon::part) || !at.atEnd -> ""
                separate || Typing.needsSpace(at, value) && prefs.spacing -> value
                typed.length < 40 && (typed.isNotEmpty() || Lexicon.safeStart(at.left, at.hasStart)) -> typed + value
                else -> ""
            }
            owned = if (typed.isEmpty()) null else at.bounded(48).afterInsertion(
                (if (separate || Typing.needsSpace(at, value) && prefs.spacing) " " else "") + value)
        }
        return false
    }

    fun pendingSpace(at: Window) = deferred?.matches(at) == true

    fun keepSpelling(at: Window) = keep?.matches(at) == true

    fun afterUndo() {
        val preserve = expanded
        clear()
        if (preserve) keep = editor.read(128)?.bounded()
    }
}
