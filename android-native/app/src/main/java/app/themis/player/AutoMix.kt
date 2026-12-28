package app.themis.player

import kotlin.math.abs

/**
 * Bundle195 AutoMix (Android): real dual-deck crossfade,
 * Metrolist shape (second ExoPlayer prepared early, queue
 * copy, session swap, hard-cut fallback), own code, patterns
 * only -- no GPL copy. Fade duration ports the iOS AutoMix
 * math (itself the SimpMusic formula): BPM target, BPM-gap
 * and Camelot key-gap factors, beat-count quantisation,
 * clamped 15-45s. Meta comes from the track_json extras
 * already in the queue (bpm / camelot); when either BPM is
 * missing the fade is a plain 12s equal-power crossfade
 * (Excel 2026-12-28), never the old 6s volume dip.
 */
object AutoMixState {
    /** True while a fade ramp is running. The UI duration cap
     *  and the service end watchdog stand down: the outgoing
     *  deck is supposed to reach its end under the blend. */
    @Volatile var active: Boolean = false
}

object AutoMixMath {
    const val FALLBACK_MS = 12_000L
    const val MIN_MS = 15_000L
    const val MAX_MS = 45_000L
    private val beatCounts = listOf(8, 16, 24, 32, 40, 48, 64, 80, 96)

    private fun targetMs(bpm: Int): Double {
        val clamped = bpm.coerceIn(70, 170)
        return 30_000.0 - (clamped - 70) * 230.0
    }

    private fun bpmGapFactor(cur: Int, next: Int): Double {
        if (cur <= 0 || next <= 0) return 1.0
        var ratio = next.toDouble() / cur
        while (ratio > 1.5) ratio /= 2
        while (ratio < 0.67) ratio *= 2
        return 1.0 + abs(1.0 - ratio) * 2.0
    }

    /** Camelot distance from codes like "8A"/"11B"; null when
     *  either code is missing/unparseable. */
    private fun camelotDistance(a: String?, b: String?): Int? {
        fun parse(code: String?): Pair<Int, Boolean>? {
            val c = code?.trim()?.uppercase() ?: return null
            if (c.length < 2) return null
            val minor = when (c.last()) {
                'A' -> true
                'B' -> false
                else -> return null
            }
            val n = c.dropLast(1).toIntOrNull() ?: return null
            if (n !in 1..12) return null
            return n to minor
        }
        val ca = parse(a) ?: return null
        val cb = parse(b) ?: return null
        val diff = abs(ca.first - cb.first)
        return minOf(diff, 12 - diff) + if (ca.second != cb.second) 1 else 0
    }

    private fun keyGapFactor(curCamelot: String?,
                             nextCamelot: String?): Double =
        when (val d = camelotDistance(curCamelot, nextCamelot)) {
            null -> 1.25
            0, 1 -> 1.0
            2 -> 1.1
            3, 4 -> 1.25
            else -> 1.4
        }

    /** Fade length for cur -> next. Both BPMs known: iOS math.
     *  Otherwise the 12s equal-power fallback. */
    fun durationMs(curBpm: Int?, nextBpm: Int?,
                   curCamelot: String?,
                   nextCamelot: String?): Long {
        if (curBpm == null || nextBpm == null ||
            curBpm <= 0 || nextBpm <= 0) return FALLBACK_MS
        val beatMs = 60_000.0 / curBpm
        val adjusted = targetMs(curBpm) *
            bpmGapFactor(curBpm, nextBpm) *
            keyGapFactor(curCamelot, nextCamelot)
        val best = beatCounts.minByOrNull {
            abs(it * beatMs - adjusted)
        } ?: 32
        return (best * beatMs).toLong().coerceIn(MIN_MS, MAX_MS)
    }
}
