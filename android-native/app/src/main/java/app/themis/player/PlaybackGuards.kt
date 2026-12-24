package app.themis.player

/**
 * 0.5.21 parity guards (Excel Dec 24 phone reports, iPhone twins):
 * pure decision logic for the three intermittent classes, kept
 * free of Android/Media3 types so the proof test can drive every
 * branch deterministically. PlaybackService / MainActivity own
 * the side effects; these classes own the verdicts.
 *
 * 1. Cold start: ONE 35 s deadline from the tap / advance owns
 *    resolve + recovery + proxy. The old stack (20 s resolve
 *    + 10 s alt-copy beyond it, a 30 s stall watchdog starting a
 *    second 12 s recovery while the first resolve still ran,
 *    ExoPlayer retries behind that) could sit at 0:00 past 90 s
 *    and the late loser could poison the negative cache. Now:
 *    one recovery attempt inside the same deadline, losers are
 *    cancelled by generation (OnDeviceResolver), expiry is one
 *    honest skip/toast. The explicit tap's claim stays fresh
 *    while its load is in flight: yielding to other audio only
 *    happens when that audio STARTED after the tap.
 * 2. Track end: an end watchdog independent of the UI poll.
 *    The catalogue cap needed stream > catalogue + 3 s AND
 *    isPlaying, so an equal/shorter/unknown stream or a rate
 *    drop at the tail never fired it, and STATE_ENDED with a
 *    refill-appended next was only handled while the UI lived.
 *    Now position + frozen + intent decides, in the service.
 * 3. Animated art: release-level cache key, definitive-vs-
 *    transient failure split, and no downgrade once a cover has
 *    played. The old layer re-fetched the mp4 on every open
 *    (no cache, token-frozen URL), one transient error meant
 *    still for the whole song, and an error AFTER ready removed
 *    the animated layer entirely.
 */

object ColdPolicy {
    /** Single cold-start deadline, tap to playing or honest skip. */
    val TOTAL_MS = 35_000L
    /** One recovery re-resolve inside the same deadline. The
     *  first chain (20 s resolve, alt-copy capped by the cold
     *  deadline, proxy bounded by what remains) gets until here;
     *  recovery then runs on whatever of the 35 s is left. */
    val RECOVER_AT_MS = 22_000L
}

enum class ColdAction { NONE, RECOVER, EXPIRE }

class ColdStartGuard {
    var coldId: String? = null
        private set
    var startedAtMs: Long = 0L
        private set
    private var recoverFired = false
    private var expireFired = false

    // Explicit-tap claim: fresh while its load is in flight.
    var claimId: String? = null
        private set
    var claimAtMs: Long = 0L
        private set
    var claimExplicit: Boolean = false
        private set
    private var musicActiveAtClaim = false
    var userPausedAfterClaim: Boolean = false
        private set

    val active: Boolean get() = coldId != null
    fun deadlineAtMs(): Long =
        if (active) startedAtMs + ColdPolicy.TOTAL_MS else 0L
    fun ageMs(now: Long): Long =
        if (active) now - startedAtMs else 0L
    fun claimAgeMs(now: Long): Long =
        if (claimId != null) now - claimAtMs else 0L

    /** Record an explicit play tap (or a non-explicit advance
     *  claim). [musicActive] is whether OTHER audio was already
     *  sounding at claim time, sampled before our own stream. */
    fun claim(id: String?, now: Long, explicit: Boolean,
              musicActive: Boolean) {
        if (id.isNullOrBlank()) return
        claimId = id
        claimAtMs = now
        claimExplicit = explicit
        musicActiveAtClaim = musicActive
        userPausedAfterClaim = false
    }

    fun userPaused() {
        if (claimId != null) userPausedAfterClaim = true
    }

    /** Start the single deadline for a cold load of [id].
     *  Returns true when this call started it (diag / resolver
     *  deadline wiring), false when it was already running. */
    fun beginCold(id: String?, now: Long): Boolean {
        if (id.isNullOrBlank()) return false
        if (coldId == id) return false
        coldId = id
        startedAtMs = now
        recoverFired = false
        expireFired = false
        return true
    }

    /** Cold load finished (READY / playing / track gone).
     *  Returns the cold duration for diag, or -1 if none ran. */
    fun finishCold(now: Long): Long {
        if (!active) return -1L
        val ms = now - startedAtMs
        coldId = null
        startedAtMs = 0L
        recoverFired = false
        expireFired = false
        return ms
    }

    fun clearClaim() {
        claimId = null
        claimAtMs = 0L
        claimExplicit = false
        userPausedAfterClaim = false
    }

    /** Verdict for a still-cold load. RECOVER once at
     *  [ColdPolicy.RECOVER_AT_MS], EXPIRE once at the deadline;
     *  expiry wins when a tick jumps past both. */
    fun action(now: Long, stillCold: Boolean): ColdAction {
        if (!active || !stillCold) return ColdAction.NONE
        val age = now - startedAtMs
        if (age >= ColdPolicy.TOTAL_MS && !expireFired) {
            expireFired = true
            return ColdAction.EXPIRE
        }
        if (age >= ColdPolicy.RECOVER_AT_MS && !recoverFired &&
            !expireFired) {
            recoverFired = true
            return ColdAction.RECOVER
        }
        return ColdAction.NONE
    }

    val recoverWasFired: Boolean get() = recoverFired

    /** The explicit claim is fresh while its own load is still
     *  in flight inside the cold deadline and the user has not
     *  paused since tapping. It does NOT expire at a fixed age
     *  while loading -- that expiry was the pause+play bug. */
    fun claimFresh(now: Long, currentId: String?,
                   loadInFlight: Boolean): Boolean =
        claimExplicit && !userPausedAfterClaim && loadInFlight &&
            claimId != null && claimId == currentId &&
            now - claimAtMs <= ColdPolicy.TOTAL_MS

    /** Yielding to other audio is allowed unless a fresh
     *  explicit claim is in flight AND that audio was already
     *  sounding at tap time (the tap was a deliberate takeover
     *  of an already-playing app). Audio that STARTED after the
     *  tap always wins. */
    fun yieldAllowed(now: Long, currentId: String?,
                     loadInFlight: Boolean,
                     musicActiveNow: Boolean): Boolean {
        if (!claimFresh(now, currentId, loadInFlight)) return true
        val startedAfterTap = musicActiveNow && !musicActiveAtClaim
        return startedAfterTap
    }
}

enum class EndAction { NONE, NEXT, RESTART, WRAP, PAUSE }

object EndPolicy {
    // Player playback-state values, mirrored so this file stays
    // pure (asserted against Media3 in the proof test).
    const val STATE_IDLE = 1
    const val STATE_BUFFERING = 2
    const val STATE_READY = 3
    const val STATE_ENDED = 4
    const val REPEAT_OFF = 0
    const val REPEAT_ONE = 1
    const val REPEAT_ALL = 2

    /** Frozen at the end this long = advance (report spec). */
    val FROZEN_MS = 3_000L
    /** Position this close to the end counts as at the end. */
    val END_WINDOW_MS = 1_000L
}

class EndWatchdog {
    private var frozenSinceMs = -1L
    private var frozenPosMs = -1L
    private var guardKey: String? = null
    private var guardCount = -1

    fun reset() {
        frozenSinceMs = -1L
        frozenPosMs = -1L
        guardKey = null
        guardCount = -1
    }

    private fun advanceAction(repeatMode: Int, hasNext: Boolean,
                              count: Int,
                              ended: Boolean): EndAction = when {
        repeatMode == EndPolicy.REPEAT_ONE -> EndAction.RESTART
        hasNext -> EndAction.NEXT
        repeatMode == EndPolicy.REPEAT_ALL && count > 0 ->
            EndAction.WRAP
        // STATE_ENDED at a truly finished queue: nothing to
        // advance to, completion reporting owns it. A frozen /
        // capped tail with intent still on pauses honestly
        // instead of sitting on a pause icon forever.
        ended -> EndAction.NONE
        else -> EndAction.PAUSE
    }

    /**
     * One watchdog tick. [catDurMs] is catalogue truth (0 when
     * unknown), [streamDurMs] the player's duration (<=0 when
     * unknown). Fires at most once per track/index/queue-count;
     * the guard clears when the position leaves the end zone
     * (seek back / repeat restart), the track changes, or a
     * refill append changes the queue count -- a swallowed
     * advance can never wedge the next one.
     */
    fun evaluate(now: Long, id: String?, index: Int, count: Int,
                 posMs: Long, catDurMs: Long, streamDurMs: Long,
                 isPlaying: Boolean, playWhenReady: Boolean,
                 state: Int, repeatMode: Int,
                 hasNext: Boolean): EndAction {
        if (!playWhenReady || count <= 0 || id.isNullOrBlank()) {
            frozenSinceMs = -1L
            frozenPosMs = -1L
            return EndAction.NONE
        }
        if (count != guardCount) {
            // Refill append / queue edit: a previous advance
            // verdict must not swallow the next track's end.
            guardKey = null
            guardCount = count
        }
        val key = "$id|$index|$count"
        if (state == EndPolicy.STATE_ENDED) {
            if (guardKey == key) return EndAction.NONE
            val action = advanceAction(repeatMode, hasNext, count,
                ended = true)
            if (action != EndAction.NONE) guardKey = key
            return action
        }
        val endMs = when {
            catDurMs >= 15_000 -> catDurMs
            streamDurMs > 0 -> streamDurMs
            else -> 0L
        }
        if (endMs <= 0L) return EndAction.NONE
        if (posMs < endMs - 5_000) {
            // Away from the end (playing, seek back, repeat
            // restart): clear freeze + guard for the next end.
            frozenSinceMs = -1L
            frozenPosMs = -1L
            if (guardKey == key) guardKey = null
            return EndAction.NONE
        }
        // Catalogue cap while still playing: the stream tail
        // past the catalogue end never plays. (The UI poll does
        // this at 500 ms; the service is the independent backup
        // and, unlike the old cap, the frozen path below does
        // not require isPlaying.)
        val capDue = catDurMs >= 15_000 &&
            streamDurMs > catDurMs + 3_000 &&
            posMs >= catDurMs - 250 && isPlaying
        if (capDue) {
            if (guardKey == key) return EndAction.NONE
            guardKey = key
            return advanceAction(repeatMode, hasNext, count,
                ended = false)
        }
        // Frozen at the end: at/near the end, not playing, but
        // intent still on and the player waiting (READY paused
        // at tail / BUFFERING a tail that never arrives). This
        // is the 3:20/3:21 pause-icon class: equal/shorter/
        // unknown stream, rate dropped, DidPlayToEnd never
        // fired. Position must actually be frozen.
        val atEnd = posMs >= endMs - EndPolicy.END_WINDOW_MS
        val waiting = state == EndPolicy.STATE_READY ||
            state == EndPolicy.STATE_BUFFERING
        if (!atEnd || isPlaying || !waiting) {
            if (isPlaying) {
                frozenSinceMs = -1L
                frozenPosMs = -1L
            }
            return EndAction.NONE
        }
        if (frozenSinceMs < 0L ||
            kotlin.math.abs(posMs - frozenPosMs) > 250) {
            frozenSinceMs = now
            frozenPosMs = posMs
            return EndAction.NONE
        }
        if (now - frozenSinceMs < EndPolicy.FROZEN_MS)
            return EndAction.NONE
        if (guardKey == key) return EndAction.NONE
        guardKey = key
        frozenSinceMs = -1L
        frozenPosMs = -1L
        return advanceAction(repeatMode, hasNext, count,
            ended = false)
    }
}

object MotionArtPolicy {
    /** Pre-ready transient retries (iOS MotionCache fetch
     *  parity: 3 attempts, a failed fetch is not "no cover"). */
    const val MAX_ATTEMPTS = 3
    val RETRY_DELAY_MS = 5_000L
    /** After a cover has played, recovery retries are quicker
     *  and the layer is never removed (no downgrade). */
    val RECOVER_DELAY_MS = 2_000L
    const val MAX_RECOVER_ATTEMPTS = 3
    /** Definitive no-art memory: re-ask after this, a release
     *  can gain an animated cover later. */
    val NO_ART_TTL_MS = 6L * 60 * 60 * 1000

    enum class Failure { DEFINITIVE, TRANSIENT }

    /** Release-level key (artist|album|title), never the
     *  token-bearing URL: tokens rotate every ~15 min and a
     *  URL-keyed cache misses -- and downgrades to still --
     *  on every rotation. Same-album tracks share one entry,
     *  so one track's animated cover and the next track's
     *  still can no longer disagree. */
    fun key(artist: String, album: String?, title: String): String =
        listOf(artist, album ?: "", title)
            .joinToString("|") { it.trim().lowercase() }

    /** 404 = the release has no animated cover (definitive).
     *  202 still converting, 401 stale token, 5xx, timeouts and
     *  everything else are transient: retry, never remember as
     *  no-art. */
    fun classify(httpCode: Int?): Failure =
        if (httpCode == 404) Failure.DEFINITIVE
        else Failure.TRANSIENT

    fun shouldRetry(attempt: Int, failure: Failure,
                    wasReady: Boolean): Boolean =
        if (wasReady) attempt < MAX_RECOVER_ATTEMPTS
        else failure == Failure.TRANSIENT && attempt < MAX_ATTEMPTS
}

/** Session memory for animated art: which releases are known to
 *  have a cover (never downgrade those on a transient error)
 *  and which definitively do not (don't re-fetch every open). */
class MotionArtMemory {
    private val known = mutableSetOf<String>()
    private val noArtUntil = mutableMapOf<String, Long>()

    @Synchronized fun markReady(key: String) {
        known += key
        noArtUntil.remove(key)
    }

    @Synchronized fun markNoArt(key: String, now: Long) {
        // A release that once played animated is never
        // reclassified as no-art by a later error.
        if (key in known) return
        noArtUntil[key] = now + MotionArtPolicy.NO_ART_TTL_MS
    }

    @Synchronized fun isKnown(key: String): Boolean = key in known

    @Synchronized fun isNoArt(key: String, now: Long): Boolean {
        val until = noArtUntil[key] ?: return false
        if (now >= until) {
            noArtUntil.remove(key)
            return false
        }
        return true
    }

    @Synchronized fun clear() {
        known.clear()
        noArtUntil.clear()
    }
}

/** Process-wide motion-art memory (survives player open/close
 *  and track changes; the disk cache survives process death). */
object MotionArtState {
    val memory = MotionArtMemory()
}

/**
 * Force-close resume (Excel Dec 24: playing, force-close, reopen
 * frozen, then ~10 s later restart from the start, position
 * lost). Three stacked causes, all fixed against this policy:
 *  1. Position persisted with SharedPreferences.apply() -- async
 *     disk write, lost when the process is force-closed, so the
 *     last flushed position could be the track transition (~0).
 *     Position snapshots now commit().
 *  2. Restore seeked a progressive stream before READY; the
 *     seek error hit the service's seek-into-stream fallback,
 *     which seeked to 0. Restore now prepares at 0, seeks after
 *     READY, verifies the landing, and re-seeks (never 0) on
 *     failure.
 *  3. While restore sat at 0 buffering, the position ticker
 *     overwrote the saved position with 0. A pending resume
 *     seek protects the saved position until it lands.
 */
object ResumePolicy {
    /** Landing within this of the target counts as landed. */
    val SEEK_TOLERANCE_MS = 2_000L
    /** Actual position this far behind target = seek missed. */
    val RESEEK_IF_BEHIND_MS = 5_000L
    const val MAX_SEEK_ATTEMPTS = 2
    /** Below this, restoring from 0 is the same song start. */
    val MIN_RESUME_POS_MS = 3_000L

    /** Saved position to restore: neighbour steps start at 0;
     *  a track that had effectively finished restarts. */
    fun targetPos(savedPosMs: Long, durationMs: Long,
                  indexDelta: Int): Long {
        if (indexDelta != 0) return 0L
        val pos = savedPosMs.coerceAtLeast(0L)
        if (durationMs > 0 && pos >= durationMs - 2_000) return 0L
        return pos
    }

    fun seekLanded(actualMs: Long, targetMs: Long): Boolean =
        actualMs >= targetMs - SEEK_TOLERANCE_MS

    fun shouldReseek(actualMs: Long, targetMs: Long,
                     attempts: Int): Boolean =
        attempts < MAX_SEEK_ATTEMPTS &&
            actualMs < targetMs - RESEEK_IF_BEHIND_MS

    /** A position snapshot must not overwrite the saved resume
     *  position while its seek is still pending and the player
     *  has not reached the target yet. */
    fun protectsSavedPos(pendingTargetMs: Long?,
                         playerPosMs: Long): Boolean =
        pendingTargetMs != null &&
            playerPosMs < pendingTargetMs - RESEEK_IF_BEHIND_MS
}

class PendingResumeSeek(
    val id: String,
    val targetPosMs: Long,
    val playIntent: Boolean,
    val registeredAtMs: Long,
) {
    var attempts: Int = 0
    var seekIssued: Boolean = false
}

/** Process-wide pending resume seek: registered by
 *  NowPlayingWidget.restoreSaved (widget tap or app open),
 *  applied and verified by PlaybackService on READY / ticker. */
object ResumeSeekState {
    @Volatile var pending: PendingResumeSeek? = null

    fun register(id: String, targetPosMs: Long, playIntent: Boolean,
                 now: Long): PendingResumeSeek? {
        if (id.isBlank() ||
            targetPosMs <= ResumePolicy.MIN_RESUME_POS_MS) {
            pending = null
            return null
        }
        return PendingResumeSeek(id, targetPosMs, playIntent, now)
            .also { pending = it }
    }

    fun clear(id: String? = null) {
        if (id == null || pending?.id == id) pending = null
    }
}

/** Explicit-tap claim handoff: the UI / widget registers the
 *  tap (with whether other audio was already sounding) before
 *  swapping media items; PlaybackService consumes it on the
 *  transition so an explicit tap is told apart from an
 *  auto-advance, which must never block yielding. */
object ExplicitClaimState {
    @Volatile var id: String? = null
        private set
    @Volatile var atMs: Long = 0L
        private set
    @Volatile var musicActiveAtTap: Boolean = false
        private set

    fun register(id: String?, musicActiveAtTap: Boolean,
                 now: Long) {
        if (id.isNullOrBlank()) return
        this.id = id
        this.atMs = now
        this.musicActiveAtTap = musicActiveAtTap
    }

    /** True (once) when a fresh explicit tap targeted [id]. */
    fun consume(id: String?, now: Long): Boolean {
        val hit = id != null && this.id == id &&
            now - atMs <= 10_000
        if (hit) this.id = null
        return hit
    }
}
