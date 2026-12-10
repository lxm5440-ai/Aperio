package app.operit

import android.content.Context
import java.io.File
import org.json.JSONObject

/**
 * Voice latency timestamps (埋点): wake, firstPartial, speechEnd,
 * requestSent, firstToken, firstAudio. Stored as JSON lines (ring,
 * last 50 sessions worth of marks) so the diagnostics page can show
 * per-segment durations. Marks are cheap file appends off the hot path
 * callers already run on; failures never break the voice flow.
 */
object VoiceTiming {
    private const val FILE_NAME = "voice_timing.jsonl"
    private const val MAX_LINES = 300

    @Synchronized
    fun mark(context: Context, event: String) {
        try {
            val file = File(context.filesDir, FILE_NAME)
            val line = JSONObject()
                .put("event", event)
                .put("atMs", System.currentTimeMillis())
                .toString()
            file.appendText(line + "\n")
            val lines = file.readLines()
            if (lines.size > MAX_LINES) {
                file.writeText(lines.takeLast(MAX_LINES).joinToString("\n") + "\n")
            }
        } catch (_: Exception) {
        }
    }

    /** Latest session segment durations in ms, for diagnostics UI. */
    fun latestSegments(context: Context): Map<String, Long> {
        val marks = linkedMapOf<String, Long>()
        try {
            val file = File(context.filesDir, FILE_NAME)
            if (!file.exists()) return emptyMap()
            for (line in file.readLines().asReversed()) {
                val json = JSONObject(line)
                val event = json.optString("event")
                if (event.isNotEmpty() && event !in marks) {
                    marks[event] = json.optLong("atMs")
                }
                if (event == "wake") break
            }
        } catch (_: Exception) {
            return emptyMap()
        }
        val order = listOf("wake", "firstPartial", "speechEnd", "requestSent", "firstToken", "firstAudio")
        val segments = linkedMapOf<String, Long>()
        var prev: String? = null
        for (event in order) {
            val at = marks[event] ?: continue
            val p = prev
            if (p != null) segments["$p->$event"] = at - (marks[p] ?: at)
            prev = event
        }
        return segments
    }
}
