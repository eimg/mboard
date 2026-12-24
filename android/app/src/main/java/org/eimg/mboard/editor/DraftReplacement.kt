package org.eimg.mboard.editor

import android.os.Handler
import android.os.SystemClock
import org.eimg.mboard.engine.VerifiedEdits
import org.eimg.mboard.engine.VerifiedEdits.Result
import org.eimg.mboard.engine.Window
import org.eimg.mboard.engine.isWellFormedUtf16

/** A whole-draft Replace can outlive the button tap. Never hold a batch open
 * across a callback, and never repeat either command while waiting for a read. */
internal class DraftReplacement(
    private val editor: AndroidEditor, private val edits: VerifiedEdits, private val main: Handler,
    private val draft: Window, private val text: String, private val complete: (Result) -> Unit
) {
    private val selected = Window(draft.epoch, 0, "", "", draft.left, whole = true)
    private val radius = maxOf(128, draft.position, text.length + 64)
    private var finished = false
    private var sent = false
    private var checks = 0
    private var selectionDeadline = 0L
    private val check = Runnable { verify() }

    private fun current() = !finished && editor.epoch == draft.epoch && editor.usable

    fun start() {
        edits.forget()
        if (!current() || !draft.whole || !draft.atEnd || !draft.hasStart ||
            draft.position !in 1..VerifiedEdits.MAX || text.length !in 1..VerifiedEdits.MAX ||
            !draft.left.isWellFormedUtf16() || !text.isWellFormedUtf16() ||
            !draft.matches(editor.draft())) return finish(Result.STALE)

        editor.beginBatch()
        val requested = try {
            if (!draft.matches(editor.read(radius)) || !current()) return finish(Result.STALE)
            editor.select(0, draft.position)
        } finally {
            editor.endBatch()
        }
        if (!requested || !current()) return finish(Result.STALE, restoreCaret = true)
        // Some hosts publish the selection only after endBatchEdit. Others never
        // notify the IME, so also check on a short timer.
        selectionDeadline = SystemClock.uptimeMillis() + SELECTION_TIMEOUT_MS
        main.postDelayed(check, CHECK_MS)
    }

    fun selectionChanged(start: Int, end: Int) {
        if (finished || sent) return
        if (minOf(start, end) != 0 || maxOf(start, end) != draft.position)
            return finish(Result.STALE)
        if (checks == 0) {
            main.removeCallbacks(check)
            main.post(check)
        }
    }

    private fun verify() {
        main.removeCallbacks(check)
        val failure = if (sent) Result.UNCONFIRMED else Result.STALE
        if (!current()) return finish(failure)
        val actual = editor.read(radius)
        if (!current()) return finish(failure)
        if (sent) {
            if (edits.confirmDraftReplacement(draft, text, actual)) return finish(Result.VERIFIED)
        } else if (SystemClock.uptimeMillis() >= selectionDeadline) {
            // A slow IPC or a stalled main thread must not turn into a late write.
            return finish(Result.STALE, restoreCaret = true)
        } else if (selected.matches(actual)) {
            sent = true
            checks = 0
            if (!editor.write(text)) return finish(Result.UNCONFIRMED, restoreCaret = true)
            return verify()
        } else if (actual != null && !draft.matches(actual)) {
            // A different selection, changed source or extra text invalidates the review.
            return finish(Result.STALE)
        }
        if (++checks < MAX_CHECKS) main.postDelayed(check, CHECK_MS)
        else finish(failure, restoreCaret = true)
    }

    fun cancel(restoreCaret: Boolean) {
        if (finished) return
        finished = true
        main.removeCallbacks(check)
        if (restoreCaret && editor.epoch == draft.epoch && selected.matches(editor.read(radius)) &&
            editor.usable) editor.select(draft.position, draft.position)
    }

    private fun finish(result: Result, restoreCaret: Boolean = false) {
        if (finished) return
        cancel(restoreCaret)
        complete(result)
    }

    private companion object {
        const val CHECK_MS = 60L
        const val MAX_CHECKS = 4
        const val SELECTION_TIMEOUT_MS = 300L
    }
}
