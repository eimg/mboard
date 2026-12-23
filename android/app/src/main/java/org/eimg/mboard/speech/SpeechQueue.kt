package org.eimg.mboard.speech

import kotlinx.coroutines.channels.Channel
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicBoolean

internal typealias Sentence = List<ShortArray>

/** Single producer, single player. Queue and replay share immutable PCM windows. */
internal class SpeechQueue(val text: String, private val fast: Boolean, replay: Replay? = null,
                           following: List<String> = emptyList(), private val reader: Boolean = false) {
    class Replay(val sentences: List<Sentence>, val phrases: Int, val complete: Boolean)
    val resumeAt = replay?.phrases ?: 0
    private var replayRemaining = replay?.sentences?.size ?: 0
    // Only the main thread advances the text. A replay key covers one passage only.
    val remaining = following.iterator()
    val cancelled = AtomicBoolean()
    // Wait for Play or room in the queue without parking the shared model
    // thread. A single wakeup suffices because the producer rechecks state.
    private val wake = Channel<Unit>(Channel.CONFLATED)
    @Volatile var started = false
        private set
    private val sentences = LinkedBlockingQueue<Sentence>()
    // Count audio time instead of sentences. Several short sentences should
    // not stall the worker. A single long sentence can use the entire budget.
    private val budget = (if (fast) 60 else 15) * RATE
    private val space = Semaphore(budget)

    // Playback offsets belong to the main thread.
    var windowIndex = 0
    var offset = 0
    var written = 0L
    @Volatile var finished = false
        private set
    @Volatile private var generated = 0L
    val hasAudio get() = generated > 0
    @Volatile private var firstCost = 1.0
    private val maxSamples = when {
        reader && fast -> 32 * 1024 * 1024 / 2
        reader -> 8 * 1024 * 1024 / 2
        fast -> 10 * 1024 * 1024 / 2
        else -> 0
    }
    private var recording = if (maxSamples > 0 && following.isEmpty()) mutableListOf<Sentence>() else null
    private var phrases = resumeAt
    private var safePhrases = resumeAt
    private var safeSentences = replayRemaining
    private var pending = mutableListOf<ShortArray>()
    private var pendingSamples = 0

    init {
        if (replay != null) {
            sentences.addAll(replay.sentences)
            recording?.addAll(replay.sentences)
            generated = replay.sentences.sumOf { sentence -> sentence.sumOf { it.size.toLong() } }
            finished = replay.complete
        }
    }

    fun start() {
        started = true
        wake.trySend(Unit)
    }

    fun cancel() {
        cancelled.set(true)
        wake.close()
    }

    fun peek(): Sentence? = sentences.peek()

    fun consumed() {
        val sentence = sentences.remove()
        // Cached sentences never acquired permits for the new producer.
        if (replayRemaining > 0) { replayRemaining--; return }
        space.release(minOf(budget, sentence.sumOf { it.size }))
        wake.trySend(Unit)
    }

    fun ready(speed: Float): Boolean {
        if (!started || peek() == null) return false
        if (finished || replayRemaining > 0) return true
        // A fast renderer can start after one window. Keep the established
        // two-window head start on slower devices or at a higher playback rate.
        val seconds = if (fast && firstCost * speed < 0.60) 2.2 else 4.4
        return generated >= RATE * seconds * speed
    }

    // Only the worker appends. Preview stops at the first safe boundary.
    suspend fun append(samples: ShortArray, phraseEnd: Boolean, sentenceEnd: Boolean, elapsedMillis: Long) {
        check(!cancelled.get())
        if (phraseEnd) phrases++
        pending.add(samples)
        pendingSamples += samples.size
        generated += samples.size
        if (!sentenceEnd && !(phraseEnd && pendingSamples >= 12 * RATE) && pendingSamples < 20 * RATE) return
        if (generated == pendingSamples.toLong()) firstCost = elapsedMillis * 24.0 / generated
        // A forced split can land inside a model phrase. Only publish a
        // restart point when the player and the model share a boundary.
        synchronized(this) {
            if (generated > maxSamples) recording = null
            recording?.let {
                it.add(pending)
                if (phraseEnd) {
                    safePhrases = phrases
                    safeSentences = it.size
                }
            }
        }
        while (!space.tryAcquire(minOf(budget, pendingSamples))) wake.receive()
        check(!cancelled.get())
        sentences.add(pending)
        pending = mutableListOf()
        pendingSamples = 0
        while (!started) wake.receive()
        check(!cancelled.get())
    }

    fun finish() {
        check(pending.isEmpty())
        finished = true
    }

    @Synchronized fun recorded(): Replay? {
        val audio = recording ?: return null
        if (finished) return Replay(audio, phrases, true)
        if (!reader || safeSentences == 0) return null
        return Replay(audio.take(safeSentences), safePhrases, false)
    }

    companion object {
        private const val RATE = 24000
    }
}
