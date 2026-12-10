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
 *
 * When the final mark (firstAudio) lands, a summary line is appended
 * carrying the per-segment durations plus a `bottleneck` field naming
 * the slowest segment (e.g. "requestSent->firstToken") and its
 * `bottleneckMs`, so a glance at the log shows where the time went.
 */
object VoiceTiming {
    private const val FILE_NAME = "voice_timing.jsonl"
    private const val MAX_LINES = 300
    private val ORDER = listOf(
        "wake", "firstPartial", "speechEnd", "requestSent", "firstToken", "firstAudio",
    )

    @Synchronized
    fun mark(context: Context, event: String) {
        try {
            val file = File(context.filesDir, FILE_NAME)
            val line = JSONObject()
                .put("event", event)
                .put("atMs", System.currentTimeMillis())
                .toString()
            file.appendText(line + "\n")
            if (event == ORDER.last()) appendSummary(file)
            val lines = file.readLines()
            if (lines.size > MAX_LINES) {
                file.writeText(lines.takeLast(MAX_LINES).joinToString("\n") + "\n")
            }
        } catch (_: Exception) {
        }
    }

    /** Appends {"event":"summary","bottleneck":...,"bottleneckMs":...}. */
    private fun appendSummary(file: File) {
        val segments = segmentsFrom(file)
        if (segments.isEmpty()) return
        val (bottleneck, bottleneckMs) = bottleneckOf(segments) ?: return
        val segmentsJson = JSONObject()
        for ((name, ms) in segments) segmentsJson.put(name, ms)
        val summary = JSONObject()
            .put("event", "summary")
            .put("atMs", System.currentTimeMillis())
            .put("bottleneck", bottleneck)
            .put("bottleneckMs", bottleneckMs)
            .put("totalMs", segments.values.sum())
            .put("segments", segmentsJson)
            .toString()
        file.appendText(summary + "\n")
    }

    /** Slowest segment name to its duration, or null when none measured. */
    fun bottleneckOf(segments: Map<String, Long>): Pair<String, Long>? =
        segments.entries
            .filter { it.value >= 0 }
            .maxByOrNull { it.value }
            ?.let { it.key to it.value }

    /** Latest session segment durations in ms, for diagnostics UI. */
    fun latestSegments(context: Context): Map<String, Long> {
        return try {
            val file = File(context.filesDir, FILE_NAME)
            if (!file.exists()) emptyMap() else segmentsFrom(file)
        } catch (_: Exception) {
            emptyMap()
        }
    }

    /**
     * Latest session as one diagnostics map: segment durations plus
     * `bottleneck` / `bottleneckMs` / `totalMs`. Empty when no marks.
     */
    fun latestSummary(context: Context): Map<String, Any> {
        val segments = latestSegments(context)
        if (segments.isEmpty()) return emptyMap()
        val summary = linkedMapOf<String, Any>()
        for ((name, ms) in segments) summary[name] = ms
        bottleneckOf(segments)?.let { (name, ms) ->
            summary["bottleneck"] = name
            summary["bottleneckMs"] = ms
        }
        summary["totalMs"] = segments.values.sum()
        return summary
    }

    private fun segmentsFrom(file: File): Map<String, Long> {
        val marks = linkedMapOf<String, Long>()
        for (line in file.readLines().asReversed()) {
            val json = try {
                JSONObject(line)
            } catch (_: Exception) {
                continue
            }
            val event = json.optString("event")
            // The summary line is derived data, never a timestamp mark.
            if (event.isNotEmpty() && event != "summary" && event !in marks) {
                marks[event] = json.optLong("atMs")
            }
            if (event == "wake") break
        }
        val segments = linkedMapOf<String, Long>()
        var prev: String? = null
        for (event in ORDER) {
            val at = marks[event] ?: continue
            val p = prev
            if (p != null) segments["$p->$event"] = at - (marks[p] ?: at)
            prev = event
        }
        return segments
    }
}
