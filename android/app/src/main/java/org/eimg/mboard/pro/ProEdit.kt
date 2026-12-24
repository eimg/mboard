package org.eimg.mboard.pro

import org.eimg.mboard.engine.EditPort
import org.eimg.mboard.engine.Transcript
import org.eimg.mboard.engine.VerifiedEdits
import org.eimg.mboard.engine.Window

/** Track only this panel's last verified insertion. Never search the field for replacement text. */
internal class ProEdit(
    private val editor: EditPort,
    private val edits: VerifiedEdits,
    private val spacing: Boolean,
    private val current: () -> Boolean
) {
    private var anchor = editor.readForExplicitEdit(128)?.takeIf { it.collapsed }
    private var owned = ""
    private var writing = false
    val available get() = anchor != null
    val hasDraft get() = anchor?.let { it.atEnd && it.position in 1..10000 } == true

    fun moved(start: Int, end: Int): Boolean {
        val at = anchor ?: return false
        if (writing || (start == end && at.position == start)) return false
        anchor = null
        return true
    }

    /** A host can change surrounding text without sending a selection callback. */
    fun verified(): Boolean {
        val at = anchor ?: return false
        if (!current()) return false
        val nearby = editor.readForExplicitEdit(maxOf(128, at.left.length, at.right.length))
        if (anchor === at && current() && at.matches(nearby)) return true
        anchor = null
        return false
    }

    fun importDraft(source: Window?): String? {
        if (source == null || !source.whole || !source.atEnd || !source.hasStart ||
            !source.left.fitsPro() || source.left.isBlank() || anchor?.matches(source) != true || !current()) return null
        anchor = source
        owned = source.left
        return owned
    }

    fun releaseDraft() {
        owned = ""
        anchor = anchor?.bounded()
    }

    fun apply(text: String): Boolean {
        val at = anchor ?: return false
        if (!current() || !at.left.endsWith(owned)) return false
        val base = Window(at.epoch, at.position - owned.length, at.left.dropLast(owned.length), at.right)
        val value = if (text.isEmpty()) "" else Transcript.insertion(base, text, spacing)
        // An unconfirmed commit is terminal, even if the host eventually shows the write.
        anchor = null
        writing = true
        try {
            if (edits.apply(at, owned.length, value, dictation = true) != VerifiedEdits.Result.VERIFIED ||
                !current()) return false
            anchor = base.bounded(48).afterInsertion(value)
            owned = value
            return true
        } finally {
            writing = false
        }
    }
}

internal fun String.fitsPro() = codePointCount(0, length) <= 5000
