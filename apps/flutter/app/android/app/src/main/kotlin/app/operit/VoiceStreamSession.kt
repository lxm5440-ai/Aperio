package app.operit

import kotlin.math.sqrt

/**
 * Native streaming-voice skeleton: one microphone frame stream split
 * into (a) wake-word spotting and (b) VAD-gated speech segments, plus
 * the session state machine for first turn / multi-turn continuation /
 * barge-in.
 *
 * NOT YET WIRED to a streaming recognizer: today Dart records a whole
 * WAV (LocalSpeechRecorder) and Rust/AndroidLocalInference transcribes
 * it in one shot, with the model directory/driver arriving inside that
 * request JSON. WakeWordService therefore still releases the
 * AudioRecord on a wake hit so Dart can own the microphone, and this
 * segmenter is only fed from the existing single-record frame loop
 * when a listening state is active. Wiring the last mile means:
 * passing the STT model config to this service, keeping the recorder
 * open across the wake hit, feeding [SpeechSegmenter] output into
 * OnlineRecognizer streams (reset per segment), and delivering
 * partial/final text to Dart instead of Dart opening its own recorder.
 * The manual microphone path in Dart is untouched by all of this.
 */
enum class VoiceSessionState {
    /** No wake listening, no voice session. */
    IDLE,

    /** KWS only; speech segments are not collected. */
    WAKE_LISTENING,

    /** First turn after a wake hit (or a barge-in turn). */
    LISTENING,

    /**
     * Endpoint reached and the segment was handed off; a short window
     * stays open so a follow-up sentence continues the session without
     * repeating the wake word. Timeout falls back to wake listening.
     */
    CONTINUATION_WINDOW,

    /** Segment sent, waiting for the reply. */
    PROCESSING,

    /** Reply is being spoken; barge-in may interrupt. */
    SPEAKING,

    /** User interrupted TTS and is speaking a new command. */
    BARGE_IN_LISTENING,

    /** Manual microphone fallback (Dart-owned); never set natively. */
    MANUAL_FALLBACK,
}

enum class VoiceSessionEvent {
    START_WAKE,
    STOP,
    WAKE_HIT,
    ENDPOINT,
    CONTINUATION_SPEECH,
    REPLY_PROCESSING,
    TTS_STARTED,
    TTS_DONE,
    BARGE_IN,
    SESSION_DONE,
    TIMEOUT,
}

/** Events a future streaming-ASR/Dart bridge subscribes to. */
interface VoiceStreamListener {
    fun onStateChanged(oldState: VoiceSessionState, newState: VoiceSessionState) {}
    fun onSpeechStarted(turnIndex: Int) {}
    fun onSpeechSegment(segment: SpeechSegment) {}
    fun onContinuationTimeout() {}
}

/** One endpointed utterance: PCM16 mono at [sampleRate]. */
data class SpeechSegment(
    val pcm: ShortArray,
    val sampleRate: Int,
    val startedAtMs: Long,
    val endedAtMs: Long,
    val turnIndex: Int,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is SpeechSegment) return false
        return sampleRate == other.sampleRate &&
            startedAtMs == other.startedAtMs &&
            endedAtMs == other.endedAtMs &&
            turnIndex == other.turnIndex &&
            pcm.contentEquals(other.pcm)
    }

    override fun hashCode(): Int {
        var result = pcm.contentHashCode()
        result = 31 * result + sampleRate
        result = 31 * result + startedAtMs.hashCode()
        result = 31 * result + endedAtMs.hashCode()
        result = 31 * result + turnIndex
        return result
    }
}

/**
 * Explicit session state machine. Illegal transitions are refused
 * (return false) instead of silently corrupting the session, and each
 * state carries the timeout after which the caller should fire
 * [VoiceSessionEvent.TIMEOUT] and fall back (continuation expiry
 * re-arms wake listening; a stuck processing/speaking state ends the
 * session so the microphone foreground service is never held forever).
 */
class VoiceSessionMachine(
    private val listener: VoiceStreamListener? = null,
) {
    @Volatile
    var state: VoiceSessionState = VoiceSessionState.IDLE
        private set

    @Volatile
    var stateSinceMs: Long = System.currentTimeMillis()
        private set

    /** 0 for the wake turn, +1 per continuation/barge-in turn. */
    @Volatile
    var turnIndex: Int = 0
        private set

    @Synchronized
    fun transition(event: VoiceSessionEvent): Boolean {
        val old = state
        val next: VoiceSessionState = when (event) {
            VoiceSessionEvent.STOP -> VoiceSessionState.IDLE
            VoiceSessionEvent.START_WAKE ->
                if (old == VoiceSessionState.IDLE ||
                    old == VoiceSessionState.CONTINUATION_WINDOW
                ) {
                    VoiceSessionState.WAKE_LISTENING
                } else {
                    return false
                }
            VoiceSessionEvent.WAKE_HIT ->
                if (old == VoiceSessionState.WAKE_LISTENING ||
                    old == VoiceSessionState.IDLE
                ) {
                    turnIndex = 0
                    VoiceSessionState.LISTENING
                } else {
                    return false
                }
            VoiceSessionEvent.ENDPOINT ->
                if (old == VoiceSessionState.LISTENING ||
                    old == VoiceSessionState.BARGE_IN_LISTENING
                ) {
                    VoiceSessionState.CONTINUATION_WINDOW
                } else {
                    return false
                }
            VoiceSessionEvent.CONTINUATION_SPEECH ->
                if (old == VoiceSessionState.CONTINUATION_WINDOW) {
                    turnIndex++
                    VoiceSessionState.LISTENING
                } else {
                    return false
                }
            VoiceSessionEvent.REPLY_PROCESSING ->
                if (old == VoiceSessionState.CONTINUATION_WINDOW ||
                    old == VoiceSessionState.LISTENING
                ) {
                    VoiceSessionState.PROCESSING
                } else {
                    return false
                }
            VoiceSessionEvent.TTS_STARTED ->
                if (old == VoiceSessionState.PROCESSING ||
                    old == VoiceSessionState.CONTINUATION_WINDOW
                ) {
                    VoiceSessionState.SPEAKING
                } else {
                    return false
                }
            VoiceSessionEvent.TTS_DONE ->
                if (old == VoiceSessionState.SPEAKING) {
                    // Reply read out: stay open for a follow-up turn
                    // instead of demanding the wake word again.
                    VoiceSessionState.CONTINUATION_WINDOW
                } else {
                    return false
                }
            VoiceSessionEvent.BARGE_IN ->
                if (old == VoiceSessionState.SPEAKING ||
                    old == VoiceSessionState.PROCESSING
                ) {
                    turnIndex++
                    VoiceSessionState.BARGE_IN_LISTENING
                } else {
                    return false
                }
            VoiceSessionEvent.SESSION_DONE ->
                if (old == VoiceSessionState.WAKE_LISTENING) {
                    return false
                } else {
                    VoiceSessionState.IDLE
                }
            VoiceSessionEvent.TIMEOUT -> when (old) {
                VoiceSessionState.CONTINUATION_WINDOW,
                VoiceSessionState.LISTENING,
                VoiceSessionState.BARGE_IN_LISTENING,
                -> VoiceSessionState.WAKE_LISTENING
                VoiceSessionState.PROCESSING,
                VoiceSessionState.SPEAKING,
                -> VoiceSessionState.IDLE
                else -> return false
            }
        }
        if (next == old && event != VoiceSessionEvent.STOP) return false
        state = next
        stateSinceMs = System.currentTimeMillis()
        if (old == VoiceSessionState.CONTINUATION_WINDOW &&
            event == VoiceSessionEvent.TIMEOUT
        ) {
            listener?.onContinuationTimeout()
        }
        listener?.onStateChanged(old, next)
        return true
    }

    /** Milliseconds the current state may last; null = no timeout. */
    fun timeoutMs(): Long? = when (state) {
        VoiceSessionState.IDLE,
        VoiceSessionState.WAKE_LISTENING,
        VoiceSessionState.MANUAL_FALLBACK,
        -> null
        VoiceSessionState.LISTENING,
        VoiceSessionState.BARGE_IN_LISTENING,
        -> LISTENING_TIMEOUT_MS
        VoiceSessionState.CONTINUATION_WINDOW -> CONTINUATION_WINDOW_MS
        VoiceSessionState.PROCESSING -> PROCESSING_TIMEOUT_MS
        VoiceSessionState.SPEAKING -> SPEAKING_TIMEOUT_MS
    }

    fun isTimedOut(nowMs: Long = System.currentTimeMillis()): Boolean {
        val limit = timeoutMs() ?: return false
        return nowMs - stateSinceMs >= limit
    }

    companion object {
        const val LISTENING_TIMEOUT_MS = 12_000L

        /** Follow-up window after an endpoint / after TTS finishes. */
        const val CONTINUATION_WINDOW_MS = 4_000L
        const val PROCESSING_TIMEOUT_MS = 60_000L
        const val SPEAKING_TIMEOUT_MS = 60_000L
    }
}

/**
 * VAD-gated speech segmenter fed from the one shared AudioRecord
 * stream. Frames are 16 kHz mono PCM16 (100 ms in WakeWordService).
 *
 * Endpoint rule: [endpointSilenceMs] (0.7 s) of continuous silence
 * after at least [minSpeechMs] of speech ends the segment. A pause
 * shorter than that resets the silence counter, so mid-sentence
 * pauses do not truncate the utterance; after the endpoint the
 * session machine's continuation window accepts a follow-up segment
 * as the next turn. Only the per-sentence buffers/state reset here —
 * the recorder and (once wired) the recognizer stay alive, and the
 * caller resets just the decoder stream per segment.
 */
class SpeechSegmenter(
    private val sampleRate: Int = 16_000,
    private val endpointSilenceMs: Long = 700L,
    private val minSpeechMs: Long = 250L,
    private val maxSegmentMs: Long = 20_000L,
    private val preRollFrames: Int = 3,
    private val listener: VoiceStreamListener? = null,
) {
    private val preRoll = ArrayDeque<ShortArray>()
    private val current = ArrayList<ShortArray>()
    private var noiseFloor = 120.0
    private var inSpeech = false
    private var speechMs = 0L
    private var silenceMs = 0L
    private var segmentStartedAtMs = 0L
    private var turnIndex = 0

    val isInSpeech: Boolean get() = inSpeech

    /**
     * Feeds one frame; returns a finished segment on endpoint (or on
     * the max-length cap), otherwise null. Call only while a listening
     * state is active — wake listening keeps its own KWS VAD gate.
     */
    @Synchronized
    fun feed(frame: ShortArray, nowMs: Long = System.currentTimeMillis()): SpeechSegment? {
        if (frame.isEmpty()) return null
        val frameMs = frame.size * 1000L / sampleRate
        var sumSq = 0.0
        for (v in frame) {
            val d = v.toDouble()
            sumSq += d * d
        }
        val rms = sqrt(sumSq / frame.size)
        val voiced = rms >= noiseFloor * 2.2
        if (!voiced && !inSpeech) {
            noiseFloor = noiseFloor * 0.98 + rms * 0.02
            preRoll.addLast(frame.copyOf())
            while (preRoll.size > preRollFrames) preRoll.removeFirst()
            return null
        }
        if (!inSpeech) {
            // Speech onset: keep the pre-roll so the first syllable
            // (often right after the wake word) is not clipped.
            inSpeech = true
            speechMs = 0L
            silenceMs = 0L
            segmentStartedAtMs = nowMs
            current.clear()
            current.addAll(preRoll)
            preRoll.clear()
            listener?.onSpeechStarted(turnIndex)
        }
        current.add(frame.copyOf())
        if (voiced) {
            speechMs += frameMs
            silenceMs = 0L
        } else {
            silenceMs += frameMs
        }
        val totalMs = speechMs + silenceMs
        val endpoint = silenceMs >= endpointSilenceMs && speechMs >= minSpeechMs
        if (!endpoint && totalMs < maxSegmentMs) return null
        if (speechMs < minSpeechMs && totalMs < maxSegmentMs) {
            // Click/cough-length blip: drop it, keep listening.
            resetSentence()
            return null
        }
        val pcm = mergeFrames(current)
        val segment = SpeechSegment(
            pcm = pcm,
            sampleRate = sampleRate,
            startedAtMs = segmentStartedAtMs,
            endedAtMs = nowMs,
            turnIndex = turnIndex,
        )
        turnIndex++
        resetSentence()
        listener?.onSpeechSegment(segment)
        return segment
    }

    /** Drops the in-progress sentence only; stream/recognizer survive. */
    @Synchronized
    fun resetSentence() {
        current.clear()
        preRoll.clear()
        inSpeech = false
        speechMs = 0L
        silenceMs = 0L
    }

    /** Full reset between sessions (turn counter included). */
    @Synchronized
    fun resetSession() {
        resetSentence()
        turnIndex = 0
    }

    private fun mergeFrames(frames: List<ShortArray>): ShortArray {
        var size = 0
        for (frame in frames) size += frame.size
        val out = ShortArray(size)
        var offset = 0
        for (frame in frames) {
            frame.copyInto(out, offset)
            offset += frame.size
        }
        return out
    }
}
