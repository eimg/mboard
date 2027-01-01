package org.eimg.mboard.engine

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** MBP1 has sorted, tab-separated UTF-8 rows with a final sentinel offset.
 * The dictionary worker maps the uncompressed asset and decodes only matching rows. */
internal class PrefixTable(buffer: ByteBuffer) {
    private val data = buffer.slice().order(ByteOrder.LITTLE_ENDIAN)
    private val count = if (data.limit() in 12..1_048_576 && data.getInt(0) == 0x3150424d)
        data.getInt(4) else 0

    fun words(context: String): List<String> {
        if (count !in 1..(data.limit() - 12) / 4 || data.getInt(8) != 12 + count * 4 ||
            data.getInt(8 + count * 4) != data.limit()) return emptyList()
        val key = context.toByteArray()
        var low = 0
        var high = count
        while (low < high) {
            val mid = (low + high) / 2
            val start = data.getInt(8 + mid * 4)
            val end = data.getInt(12 + mid * 4)
            if (start < 12 + count * 4 || end > data.limit() || end <= start || end - start > 1024)
                return emptyList()
            var i = start
            while (i < end && i - start < key.size && data[i] == key[i - start]) i++
            if (i == end) return emptyList()
            val byte = data[i].toInt() and 255
            if (i - start == key.size && byte == 9) {
                val row = ByteArray(end - i - 1)
                data.duplicate().apply { position(i + 1); get(row) }
                return String(row, Charsets.UTF_8).split('\t').take(8)
            }
            if (i - start < key.size && byte < (key[i - start].toInt() and 255)) low = mid + 1
            else high = mid
        }
        return emptyList()
    }
}
