package org.eimg.mboard.engine

/**
 * A bounded editor window. Positions are absolute UTF-16 offsets. The epoch
 * changes even if the same app restarts input with identical text.
 */
internal class Window(
    val epoch: Long, val position: Int, val left: String, val right: String,
    val selected: String = "", val whole: Boolean = false
) {
    val collapsed get() = selected.isEmpty()
    val atEnd get() = collapsed && right.isEmpty()
    val hasStart get() = position == left.length

    fun matches(other: Window?): Boolean = other != null && other.epoch == epoch &&
        position == other.position && selected == other.selected &&
        other.left.endsWith(left) && other.right.startsWith(right) &&
        (right.isNotEmpty() || other.right.isEmpty()) &&
        (!whole || (left == other.left && right == other.right))

    fun afterInsertion(text: String) = Window(epoch, position + text.length, left + text, right)

    fun bounded(n: Int = 96) = Window(epoch, position, left.takeLast(n), right.take(n), selected)
}

internal interface EditPort {
    fun read(radius: Int): Window?
    fun readForExplicitEdit(radius: Int): Window? = read(radius)
    fun select(start: Int, end: Int): Boolean
    fun write(value: String): Boolean
    fun beginBatch()
    fun endBatch()
}

/** A single confirmed transaction. Never delete first or retry after a write. */
internal class VerifiedEdits(private val port: EditPort) {
    enum class Result { STALE, UNCONFIRMED, VERIFIED }

    private class Restore(
        val expected: Window, val inserted: Int, val original: String,
        val cursor: Int, val backspace: Boolean, val dictation: Boolean, val explicitText: Boolean = false
    )

    private var restore: Restore? = null
    val canUndo get() = restore != null
    val dictationUndo get() = restore?.dictation == true
    val explicitTextUndo get() = restore?.explicitText == true
    val onDelete get() = restore?.backspace == true
    val undoPosition get() = restore?.expected?.position

    fun forget() { restore = null }

    /** The draft editor already issued its single commit. Only an exact readback
     * of the entire replacement in this input generation can authorize Undo. */
    fun confirmDraftReplacement(draft: Window, text: String, actual: Window?): Boolean {
        val expected = Window(draft.epoch, text.length, text, "", whole = true)
        if (!expected.matches(actual)) return false
        restore = Restore(expected, text.length, draft.left, draft.position, backspace = false, dictation = false)
        return true
    }

    /** An explicit text insertion still commits once in editors that hide their text.
     * Only offer Undo when the entire insertion and its boundaries are visible. */
    fun insertExplicitText(value: String, current: () -> Boolean): Boolean {
        forget()
        val before = port.readForExplicitEdit(48)
        // A host can expose a caret or selection halfway through an emoji.
        // Committing there would strand one half of a UTF-16 pair.
        if (before != null && (before.left.lastOrNull()?.isHighSurrogate() == true ||
            before.right.firstOrNull()?.isLowSurrogate() == true || !before.selected.isWellFormedUtf16())) return false
        if (!value.isWellFormedUtf16() || !current() || !port.write(value)) return false
        if (before == null) return true
        val expected = before.afterInsertion(value)
        if (expected.matches(port.readForExplicitEdit(value.length + 48)) && current() &&
            intactBoundaries(before.left, before.selected, before.right) &&
            intactBoundaries(before.left, value, before.right)) {
            restore = Restore(expected, value.length, before.selected, before.position + before.selected.length,
                backspace = false, dictation = false, explicitText = true)
        }
        return true
    }

    fun apply(
        expected: Window, before: Int, value: String, after: Int = 0,
        backspace: Boolean = false, remember: Boolean = true, dictation: Boolean = false,
        explicitText: Boolean = false, wordSuggestion: Boolean = false, recheck: (() -> Window?)? = null
    ): Result {
        forget()
        if (!expected.collapsed || before !in 0..expected.left.length ||
            after !in 0..expected.right.length || expected.position < expected.left.length ||
            value.length > MAX || before + after > MAX) return Result.STALE
        val start = expected.position - before
        val end = expected.position + after
        val prefix = expected.left.dropLast(before)
        val suffix = expected.right.drop(after)
        val original = expected.left.takeLast(before) + expected.right.take(after)
        if (!value.isWellFormedUtf16() || !original.isWellFormedUtf16() ||
            !intactBoundaries(prefix, original, suffix) || !intactBoundaries(prefix, value, suffix))
            return Result.STALE

        val radius = maxOf(128, expected.left.length, expected.right.length, value.length + 64)
        fun readWindow() = if (dictation || explicitText) port.readForExplicitEdit(radius) else port.read(radius)
        val anchor = prefix.takeLast(48)
        val tail = suffix.take(48)
        val selected = Window(expected.epoch, start, anchor, tail, original)
        val result = Window(expected.epoch, start + value.length, anchor + value, tail)
        // Validate the whole word above, even when the suffix starts with a combining mark.
        val extend = wordSuggestion && before > 0 && after == 0 &&
            value.length > before && value.startsWith(original)
        val replace = start != end && !extend
        var inBatch = true
        val wrote: Boolean
        port.beginBatch()
        try {
            val current = if (recheck == null) readWindow() else recheck()
            if (!expected.matches(current)) return Result.STALE
            if (replace) {
                val requested = port.select(start, end)
                if (!requested && !wordSuggestion) return Result.STALE
                // Editors may clamp or ignore setSelection even on a true return.
                val actual = readWindow()
                if (wordSuggestion && (!requested || !selected.matches(actual))) {
                    // Some editors publish the selection only when the batch closes.
                    inBatch = false
                    port.endBatch()
                    val published = readWindow()
                    val pending = requested && expected.matches(actual)
                    if (!pending || !selected.matches(published)) {
                        // Cancel a still-pending request or release our own selection only.
                        if (selected.matches(published) || pending && expected.matches(published))
                            port.select(expected.position, expected.position)
                        return Result.STALE
                    }
                } else if (!selected.matches(actual)) {
                    if (actual?.epoch == expected.epoch && actual.position == start &&
                        actual.selected == original) port.select(expected.position, expected.position)
                    return Result.STALE
                }
            }
            wrote = port.write(if (extend) value.drop(before) else value)
        } finally {
            if (inBatch) port.endBatch()
        }
        if (!wrote && !wordSuggestion) return Result.UNCONFIRMED
        val actual = readWindow()
        if (!wrote || !result.matches(actual)) {
            if (wordSuggestion && replace && selected.matches(actual))
                port.select(expected.position, expected.position)
            return Result.UNCONFIRMED
        }
        if (remember) restore = Restore(result, value.length, original, expected.position, backspace, dictation)
        return Result.VERIFIED
    }

    fun undo(): Result {
        val edit = restore ?: return Result.STALE
        val result = apply(edit.expected, edit.inserted, edit.original, remember = false,
            dictation = edit.dictation, explicitText = edit.explicitText)
        if (result == Result.VERIFIED &&
            edit.cursor != edit.expected.position - edit.inserted + edit.original.length) {
            port.select(edit.cursor, edit.cursor)
        }
        return result
    }

    private fun intactBoundaries(prefix: String, text: String, suffix: String) =
        !splitsCluster(prefix, text + suffix) && !splitsCluster(prefix + text, suffix)

    // Guard automatic edits at common cluster boundaries. Normal Delete stays host-native.
    private fun splitsCluster(left: String, right: String): Boolean {
        if (left.lastOrNull()?.isHighSurrogate() == true ||
            right.firstOrNull()?.isLowSurrogate() == true) return true
        if (left.isEmpty() || right.isEmpty()) return false
        val prev = left.codePointBefore(left.length)
        val next = right.codePointAt(0)
        if (prev == 0x200d || next == 0x200d || prev == 0x1039 ||
            next in 0x1f3fb..0x1f3ff || next in 0xe0020..0xe007f ||
            prev == 13 && next == 10) return true
        if (next in 0x1f1e6..0x1f1ff) {
            var index = left.length
            while (index >= 2 && left.codePointBefore(index) in 0x1f1e6..0x1f1ff) index -= 2
            if ((left.length - index) % 4 != 0) return true
        }
        return when (Character.getType(next).toByte()) {
            Character.NON_SPACING_MARK, Character.COMBINING_SPACING_MARK, Character.ENCLOSING_MARK -> true
            else -> false
        }
    }

    companion object { const val MAX = 32768 }
}

internal fun String.isWellFormedUtf16(): Boolean {
    var index = 0
    while (index < length) {
        val point = codePointAt(index)
        if (point in 0xd800..0xdfff) return false
        index += Character.charCount(point)
    }
    return true
}
