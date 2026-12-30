package org.eimg.mboard.editor

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.eimg.mboard.engine.*
import org.eimg.mboard.engine.VerifiedEdits.Result.*
import org.eimg.mboard.ui.Prefs

private const val SUGGESTION_RADIUS = 320

/** Only constructed for eligible text input. Retain no content beyond this field. */
internal class Writing(
    private val context: Context, private val prefs: Prefs, private val editor: AndroidEditor,
    private val edits: VerifiedEdits, private val session: Session,
    private val rules: FieldRules, private val redraw: () -> Unit, private val dismissPaste: () -> Unit
) {
    private val main = Handler(Looper.getMainLooper())
    private val dictionaryOnly = !rules.assist
    private val addresses = Addresses(prefs, rules.field)
    private var privateToken = ""
    private val saved = if (dictionaryOnly) emptyList() else WordStore.shortcuts(prefs)
    @Volatile private var revision = 0L
    private var deferred: Window? = null
    private var keep: Window? = null
    private var owned: Window? = null
    private var typed = ""
    // A previous word must come from a confirmed manual run or a chosen word
    // in this field. Never infer it from arbitrary text in a host window.
    private var previous: Pair<Window, WordContext>? = null
    private val settlement = Handler(Looper.getMainLooper())
    private var pendingPick: Runnable? = null

    private fun settle(cancel: Boolean = false) {
        val pending = pendingPick ?: return
        settlement.removeCallbacks(pending)
        pendingPick = null
        if (!cancel) pending.run()
    }

    private fun contextFor(at: Window, word: String, before: Int): WordContext {
        val (where, prior) = previous ?: return WordContext(word)
        val prefix = at.left.dropLast(before)
        val spaces = prefix.length - prefix.trimEnd(' ').length
        val boundary = Window(at.epoch, at.position - before - spaces, prefix.dropLast(spaces), at.right)
        if (!where.matches(boundary)) return WordContext(word)
        return WordContext(word, prior.word, prior.previous, joined = spaces == 0)
    }

    private fun ownedWord(at: Window): WordContext? {
        if (!learningEnabled || session.regional != null || !at.atEnd) return null
        if (typed.isNotEmpty() && owned?.matches(at) == true) return contextFor(at, typed, typed.length)
        val (where, prior) = previous ?: return null
        val spaces = at.left.length - at.left.trimEnd(' ').length
        return prior.takeIf { where.matches(Window(at.epoch, at.position - spaces, at.left.dropLast(spaces), at.right)) }
    }

    private fun complete(at: Window) {
        if (typed.isEmpty() || owned?.matches(at) != true || !at.atEnd ||
            Shortcuts.replacements(at, saved).isNotEmpty()) return
        val entry = contextFor(at, typed, typed.length)
        WordStore.record(context, typed, entry.previous, true, false, earlier = entry.earlier, joined = entry.joined)
        previous = at.bounded(48) to entry
        typed = ""
        owned = null
    }

    private var offers: List<Candidate> = emptyList()
    private var shownAt: Window? = null
    private var dismissedAt: Window? = null
    private var observed: Window? = null

    // The host edit menu bypasses the keyboard. Compare only the overlap of
    // the two bounded windows, including any previously selected text.
    private fun hostChanged(before: Window, now: Window): Boolean {
        if (!now.collapsed || before.epoch != now.epoch || before.matches(now)) return false
        val old = before.left + before.selected + before.right
        val new = now.left + now.right
        val offset = now.position - now.left.length - (before.position - before.left.length)
        val i = maxOf(0, offset)
        val j = maxOf(0, -offset)
        val overlap = minOf(old.length - i, new.length - j)
        if (overlap > 0 && !old.regionMatches(i, new, j, overlap)) return true
        // At the end, even a paste of repeated characters changes the length.
        return before.right.length < SUGGESTION_RADIUS && now.right.length < SUGGESTION_RADIUS &&
            before.position + before.selected.length + before.right.length != now.position + now.right.length
    }

    fun typing() {
        observed = null
        dismissedAt = null
    }

    var insertedGap = false
        private set
    private var expanded = false
    private val learningEnabled get() = !dictionaryOnly && prefs.learn

    fun cursorChanged(position: Int) {
        if (rules.sensitive && privateToken.isNotEmpty() && position != privateEnd) privateToken = ""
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

    fun clear(forDelete: Boolean = false, preserveWords: Boolean = false) {
        settle(cancel = forDelete)
        privateToken = ""
        addresses.cancel()
        deleting = forDelete
        invalidate(keepLabels = forDelete && prefs.suggest)
        deferred = null
        keep = null
        if (!preserveWords) {
            owned = null
            typed = ""
            previous = null
        }
        expanded = false
    }

    private var privateEnd = -1

    // Build private lookups only from this keyboard's current run. No background editor reads.
    fun privateKey(value: String) {
        if (!prefs.suggest) return
        val segment = session.segment
        val replaced = if (segment.isEmpty()) 0 else session.previousSegmentLength
        privateToken = when {
            segment.isNotEmpty() -> privateToken.dropLast(replaced) + segment
            value.all(Lexicon::part) -> privateToken + value
            else -> ""
        }.takeLast(48)
        privateEnd = session.expectedCaret
    }

    fun addressKey(value: String) {
        val before = if (prefs.addressSuggestions && prefs.rememberAddresses) editor.readForExplicitEdit(SUGGESTION_RADIUS) else null
        if (editor.epoch != epoch) return
        session.commitLiteral(value)
        if (before != null && editor.epoch == epoch) addresses.inserted(before, value, editor.readForExplicitEdit(SUGGESTION_RADIUS))
        else addresses.cancel()
    }

    private val epoch = editor.epoch

    fun finishAddress() = addresses.finish()

    fun forgetAddress(pick: Candidate) {
        if (pick.remembered && pick in offers && rules.addressField && prefs.rememberAddresses) {
            addresses.forget(pick.title)
            invalidate()
        }
    }

    private val enabled get() = when {
        rules.addressField -> prefs.addressSuggestions
        rules.sensitive || rules.nameOrAddress -> prefs.suggest
        else -> prefs.suggest || prefs.addressSuggestions
    }

    private fun suggestionWindow() = when {
        rules.addressField -> editor.readForExplicitEdit(SUGGESTION_RADIUS)
        rules.sensitive -> Window(epoch, privateToken.length, privateToken, "")
        else -> editor.read(SUGGESTION_RADIUS)
    }

    // Bind dismissal to the result of this edit, never to the old candidate row.
    fun afterExplicitEdit() {
        invalidate()
        dismissedAt = if (enabled) suggestionWindow() else null
        observed = dismissedAt
    }

    fun request(my: Boolean, shift: Shift, letters: Boolean) {
        // Leave the row in place during debounce, but revoke every old tap immediately.
        invalidate(keepLabels = prefs.suggest && !rules.addressField && !rules.sensitive)
        if (!enabled) {
            observed = null
            return
        }
        val id = revision
        // Held Delete repeats every 68 ms. Wait through repeats and their
        // selection callbacks so intermediate prefixes never flash on screen.
        val delay = if (deleting) 150L else 60L
        main.postDelayed({
            deleting = false
            val at = suggestionWindow()
            if (revision != id) return@postDelayed
            val prior = observed
            observed = at
            if (!rules.sensitive && prior != null && at != null && hostChanged(prior, at)) {
                // Select All and Paste may be delivered as a single callback,
                // even if the pasted text is shorter than the original.
                if (at.position > prior.position || !prior.left.startsWith(at.left)) dismissPaste()
                dismissedAt = at
                offers = emptyList()
                redraw()
                return@postDelayed
            }
            if (dismissedAt?.matches(at) == true) return@postDelayed
            dismissedAt = null
            if (at == null || !at.collapsed || at.left.isEmpty() || dictionaryOnly && at.left.endsWith('=') ||
                keep?.matches(at) == true && deferred == null && ownedWord(at) == null) {
                if (offers.isNotEmpty()) {
                    offers = emptyList()
                    redraw()
                }
                return@postDelayed
            }
            val matches = if (rules.sensitive || rules.nameOrAddress) null else addresses.matches(at)
            if (matches != null || !prefs.suggest) {
                offers = matches.orEmpty()
                shownAt = at
                redraw()
                return@postDelayed
            }
            WordStore.lookup(context, at, my, shift, saved, pendingSpace(at),
                allowHistory = !dictionaryOnly, offerEmoji = letters && !dictionaryOnly && session.regional == null,
                regional = session.regional, owned = ownedWord(at), valid = { revision == id }) { list ->
                offers = list.filter { (letters || it.kind != Offer.NEXT) && (!rules.sensitive || it.kind == Offer.WORD) }
                shownAt = at
                redraw()
            }
        }, delay)
    }

    // Remove stale labels without resetting composition or spacing history.
    fun hideCandidates(dismiss: Boolean = false) {
        // Opening a tool clears the lookup. Keep the user's dismissal for this caret.
        if (dismiss) dismissedAt = shownAt ?: editor.read(SUGGESTION_RADIUS)
        invalidate()
    }

    fun candidates() = offers

    fun accept(candidate: Candidate, my: Boolean): Boolean {
        val at = shownAt ?: return false
        if (candidate !in offers || editor.epoch != epoch) return false
        if (candidate.kind == Offer.ADDRESS) {
            if (!prefs.addressSuggestions || candidate.remembered && !prefs.rememberAddresses ||
                !session.finish() || editor.epoch != epoch) return false
            val result = edits.apply(at, 0, candidate.input, explicitText = true, remember = false)
            if (result != VERIFIED || editor.epoch != epoch) return false
            addresses.accepted(at, candidate)
            clear()
            return true
        }
        if (!prefs.suggest) return false
        if (rules.sensitive) {
            if (privateToken.isEmpty() || privateToken != at.left || !session.finish()) return false
            val actual = editor.readForExplicitEdit(96) ?: return false
            if (actual.epoch != epoch || !actual.collapsed || actual.position != privateEnd ||
                !actual.left.endsWith(privateToken) || actual.right.firstOrNull()?.isWhitespace() == false) return false
            clear()
            return edits.apply(actual, candidate.before, candidate.input, explicitText = true,
                remember = false, wordSuggestion = candidate.kind == Offer.WORD) == VERIFIED
        }
        if (!at.matches(editor.read(SUGGESTION_RADIUS))) return false
        if (candidate.kind == Offer.EMOJI) {
            if (!rules.assist || session.regional != null || !prefs.emojiSuggestions || !at.atEnd ||
                !session.finish() || editor.epoch != epoch) return false
            clear()
            if (edits.apply(at, 0, candidate.input, remember = false) != VERIFIED || editor.epoch != epoch) return false
            prefs.recordEmoji(candidate.input)
            return true
        }
        val wasShortcut = offers.any { it.kind == Offer.SHORTCUT }
        val next = candidate.kind == Offer.NEXT
        val word = if (candidate.keep) candidate.input else candidate.title
        val prior = if (next) ownedWord(at) else null
        val entry = when {
            prior != null -> WordContext(word, prior.word, prior.previous,
                joined = !at.left.endsWith(' ') && !candidate.input.startsWith(' '))
            candidate.keep -> contextFor(at, word, word.length)
            else -> contextFor(at, word, candidate.before)
        }
        if (!session.finish()) return false
        clear(preserveWords = next)
        edits.forget()
        if (!candidate.keep && edits.apply(at, candidate.before, candidate.input, candidate.after,
                remember = false, wordSuggestion = candidate.kind == Offer.WORD) != VERIFIED)
            return false
        val result = editor.read(160)?.bounded() ?: return false
        if (next && learningEnabled) complete(at)
        typed = ""
        owned = null
        previous = null
        keep = result
        if (!dictionaryOnly && (!my || next) && candidate.kind != Offer.CALC && result.atEnd &&
            result.left.lastOrNull()?.isLatinLetter() == true) deferred = result
        if (!wasShortcut && candidate.kind != Offer.CALC && learningEnabled) {
            val regional = session.regional
            val queued = Runnable {
                pendingPick = null
                WordStore.record(context, word, if (regional == null) entry.previous else null,
                    false, candidate.keep, regional, entry.earlier, entry.joined)
            }
            pendingPick = queued
            settlement.postDelayed(queued, 650)
            if (regional == null && result.atEnd && result.left.endsWith(word) && ' ' !in word)
                previous = result.bounded(48) to entry
        }
        return true
    }

    /** Returns true if a shortcut handled this key, including an uncertain commit. */
    fun before(value: String, my: Boolean, at: Window): Boolean {
        dismissedAt = null
        deleting = false
        settle()
        val literal = keep?.matches(at) == true
        val separate = pendingSpace(at) && !my && value.first().isLatinLetter()
        keep = null
        deferred = null
        expanded = false
        if (dictionaryOnly) return false
        if (value == "@" || Addresses.inAddress(at.left)) {
            typed = ""
            owned = null
            previous = null
            insertedGap = false
            return false
        }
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
        if (learningEnabled && session.regional == null) {
            if (owned?.matches(at) != true) typed = ""
            val gap = separate || Typing.needsSpace(at, value) && prefs.spacing
            if (gap || value in listOf(" ", ".", ",", "?", "!", "၊", "။")) complete(at)
            val start = gap || Lexicon.safeStart(at.left, at.hasStart) ||
                my && previous?.first?.matches(at) == true
            typed = when {
                !at.atEnd || !start && typed.isEmpty() -> ""
                my && value.all(Char::isMyanmarWord) -> typed // Finish after composition reorders the syllable.
                !my && value.all(Lexicon::part) && typed.length < 48 -> typed + value
                else -> ""
            }
            owned = if (typed.isEmpty() || my) null else at.bounded(48).afterInsertion(
                (if (gap) " " else "") + value)
        } else {
            owned = null
            typed = ""
            previous = null
        }
        return false
    }

    // Build the expected word from our own composition. Only the next matching
    // editor window can confirm it as a manual run or a prediction context.
    fun composed(at: Window, value: String, spaced: Boolean) {
        if (!learningEnabled || session.regional != null || !at.atEnd || !value.all(Char::isMyanmarWord)) return
        val replace = if (!spaced && session.composing) session.previousSegmentLength else 0
        if (replace > typed.length || typed.isEmpty() && !spaced && !Lexicon.safeStart(at.left, at.hasStart)
            && previous?.first?.matches(at) != true) {
            typed = ""
            return
        }
        val segment = session.segment.ifEmpty { value }
        typed = (typed.dropLast(replace) + segment).takeIf { it.length <= 48 }.orEmpty()
        val insertion = (if (spaced) " " else "") + segment
        owned = Window(at.epoch, at.position - replace + insertion.length,
            at.left.dropLast(replace).takeLast(48) + insertion, at.right)
    }

    fun finishLine() {
        if (learningEnabled && typed.isNotEmpty()) editor.read(160)?.let(::complete)
        clear()
    }

    fun pendingSpace(at: Window) = deferred?.matches(at) == true

    fun keepSpelling(at: Window) = keep?.matches(at) == true

    fun afterUndo() {
        val preserve = expanded
        clear()
        if (preserve) keep = editor.read(128)?.bounded()
    }
}
