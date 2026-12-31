package org.eimg.mboard.pro

import android.os.SystemClock
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.format.ResolverStyle
import java.util.Locale

/** Process-local UTC. elapsedRealtime includes sleep and ignores system clock edits. */
internal class ProSigningClock {
    private val httpDate = DateTimeFormatter.ofPattern("EEE, dd MMM uuuu HH:mm:ss 'GMT'", Locale.US)
        .withResolverStyle(ResolverStyle.STRICT)
    private var seconds = 0L
    private var receivedAt = 0L

    @Synchronized
    fun time(now: Long = SystemClock.elapsedRealtime()): Long? {
        val age = now - receivedAt
        if (seconds == 0L || age !in 0L until 21_600_000L) return null
        return seconds + age / 1000
    }

    // Only called with dates from the fixed, non-redirecting Pro HTTPS connection.
    @Synchronized
    fun observe(date: String?, started: Long, received: Long = SystemClock.elapsedRealtime()): Long? {
        if (date?.length != 29 || received < receivedAt || received - started !in 0L..120_000L) return null
        val instant = try {
            LocalDateTime.parse(date, httpDate).toEpochSecond(ZoneOffset.UTC)
        } catch (_: DateTimeParseException) {
            return null
        }
        if (instant <= 0) return null
        seconds = instant
        receivedAt = received
        return instant
    }

    fun clockRejected(status: Int, stamp: Long, server: Long?) =
        status == 401 && server != null && kotlin.math.abs(server - stamp) > 600
}
