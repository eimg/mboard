package org.eimg.mboard.speech

import org.eimg.mboard.translation.Passage

internal enum class ReadingLimit(val units: Int, val bytes: Int, val message: String) {
    DRAFT(Passage.MAX_UNITS, Passage.MAX_BYTES, "စာလုံးရေ ၂၀၀၀ သို့မဟုတ် 32 KiB ထက် မကျော်ရပါ။"),
    KEYBOARD(5000, 128 * 1024, "စာလုံးရေ ၅၀၀၀ သို့မဟုတ် 128 KiB ထက် မကျော်ရပါ။"),
    PRO(10_000, 128 * 1024, "စာလုံးရေ ၁၀၀၀၀ သို့မဟုတ် 128 KiB ထက် မကျော်ရပါ။"),
    READER(10000, 256 * 1024, "စာလုံးရေ ၁၀၀၀၀ သို့မဟုတ် 256 KiB ထက် မကျော်ရပါ။");

    fun validate(text: String) = Passage.validate(text, units, bytes)

    // Keep short readings eligible for exact-text replay. Only the entire
    // passage is a valid cache key, never its first section.
    fun sections(text: String): List<String> {
        val count = validate(text)
        if (count <= Passage.MAX_UNITS && text.toByteArray().size <= Passage.MAX_BYTES) return listOf(text)
        return Passage.sections(text, speech = true).filter { it.isNotBlank() }
    }
}
