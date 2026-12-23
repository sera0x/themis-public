package app.themis.player

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * DJ mini-sets (Claude DJ spec, Android parity lane): server
 * GET /dj/feed?sets=4&talk=normal|less|off returns
 * sets[] {n, items, counts, diagnostic, commentary, speak}
 * plus flat items carrying dj_pool/dj_set and a top-level
 * diagnostics list. The parser also tolerates older shapes:
 * per-set commentary + pool diagnostics
 * (familiar/forgotten/new, 24h block). Everything here degrades
 * gracefully: no server metadata = flat feed chunked into
 * mini-sets of [SET_SIZE] with locally generated commentary, so
 * the DJ still talks before every set. Pool mixing itself
 * (40/20/40, spacing, 24h block) is server-side; the client only
 * consumes commentary/diagnostic metadata when provided.
 */
enum class DjTalkMode { OFF, LESS, NORMAL }

data class DjSetInfo(
    val number: Int,
    val startVideoId: String?,
    val commentary: String?,
    val diagnostic: String?,
    // Server sets[].speak (talk=normal|less|off applied
    // server-side); true when the server sent no flag.
    val speak: Boolean = true,
)

data class DjFeedPlan(
    val tracks: List<Track>,
    val sets: List<DjSetInfo>,
)

object DjPools {
    const val SET_SIZE = 5

    /** True while a DJ set plan is armed for the live queue. */
    var armed by mutableStateOf(false)
        private set
    /** Latest server diagnostic line, shown on the DJ screen. */
    var diagnostic by mutableStateOf<String?>(null)
        private set
    var currentSetNumber by mutableStateOf(0)
        private set
    /** True while boundary commentary is being spoken. */
    var announcing by mutableStateOf(false)
        private set

    /** Bumped on arm/disarm: async DJ work (Switch commentary,
     *  DJ-screen fetch) captures it and must not install/seek
     *  after an explicit play ended the session (2026-12-23). */
    var sessionGeneration = 0
        private set

    private var boundaries: Map<String, DjSetInfo> = emptyMap()
    private val announced = mutableSetOf<String>()

    fun talkMode(): DjTalkMode = when (Api.djTalkMode) {
        "off" -> DjTalkMode.OFF
        "less" -> DjTalkMode.LESS
        else -> DjTalkMode.NORMAL
    }

    /** Less = talk on sets 1, 3, 5... (the DJ still introduces
     *  the first set, then every second set after that). */
    fun shouldTalk(setNumber: Int): Boolean = when (talkMode()) {
        DjTalkMode.OFF -> false
        DjTalkMode.LESS -> setNumber % 2 == 1
        DjTalkMode.NORMAL -> true
    }

    /**
     * Arm [plan] against the live queue. [firstSetAnnounced] is
     * true on cold entry (set 1 commentary is spoken before the
     * first track plays) and false on mid-song entry (set 1
     * commentary waits until the current song finishes and the
     * first DJ track starts). Returns every set commentary so the
     * caller can prefetch voice files before boundaries hit.
     */
    fun arm(plan: DjFeedPlan, firstSetAnnounced: Boolean, seed: Int): List<String> {
        sessionGeneration++
        val byId = plan.tracks.associateBy { it.videoId }
        val filled = plan.sets.map { set ->
            val startIdx = plan.tracks.indexOfFirst {
                it.videoId != null && it.videoId == set.startVideoId
            }
            val artists = if (startIdx >= 0) plan.tracks
                .drop(startIdx).take(SET_SIZE)
                .map { it.displayArtist }
                .distinctBy { it.lowercase() }.take(2)
            else listOfNotNull(set.startVideoId?.let { byId[it]?.displayArtist })
            set.copy(commentary = set.commentary?.takeIf { it.isNotBlank() }
                ?: DJLines.setCommentary(artists, set.number, seed))
        }
        boundaries = filled.mapNotNull { set ->
            set.startVideoId?.let { it to set }
        }.toMap()
        announced.clear()
        if (firstSetAnnounced) filled.firstOrNull()?.startVideoId
            ?.let { announced += it }
        currentSetNumber = if (firstSetAnnounced) 1 else 0
        diagnostic = filled.firstOrNull()?.diagnostic
        armed = boundaries.isNotEmpty()
        for (set in filled) {
            set.diagnostic?.let { Api.logProof("dj $it") }
        }
        Api.logProof("dj pools armed sets=${filled.size} " +
            "tracks=${plan.tracks.size} firstAnnounced=$firstSetAnnounced")
        return filled.mapNotNull { it.commentary }
    }

    fun disarm() {
        sessionGeneration++
        armed = false
        announcing = false
        boundaries = emptyMap()
        announced.clear()
        currentSetNumber = 0
        diagnostic = null
    }

    /** Set starting at [videoId] that has not been announced yet. */
    fun pendingBoundary(videoId: String?): DjSetInfo? {
        if (!armed || videoId.isNullOrBlank()) return null
        if (videoId in announced) return null
        return boundaries[videoId]
    }

    fun markAnnounced(set: DjSetInfo) {
        set.startVideoId?.let { announced += it }
        currentSetNumber = set.number
        if (set.diagnostic != null) diagnostic = set.diagnostic
    }

    /** Next mini-set after [queueIndex], as queue index + info.
     *  Null when no plan is armed or no later set exists; Switch
     *  then degrades to the old plain-next behaviour. */
    fun nextSet(queue: List<Track>, queueIndex: Int): Pair<Int, DjSetInfo>? {
        if (!armed) return null
        for (i in (queueIndex + 1) until queue.size) {
            val vid = queue[i].videoId ?: continue
            val set = boundaries[vid] ?: continue
            if (set.number > currentSetNumber) return i to set
        }
        return null
    }

    internal fun setAnnouncing(v: Boolean) { announcing = v }

    // -------------------------------------------------- parsing

    private fun JSONObject.str(vararg keys: String): String? {
        for (k in keys) {
            val v = optString(k).trim()
            if (v.isNotBlank() && v != "null") return v
        }
        return null
    }

    private fun JSONObject.count(vararg keys: String): Int? {
        for (k in keys) if (has(k) && !isNull(k)) {
            val v = optInt(k, -1)
            if (v >= 0) return v
        }
        return null
    }

    /** "set N: familiar a / forgotten b / new c, blocked-24h d"
     *  from a server diagnostic string verbatim, else built from
     *  whichever counts the server actually sent (never invented:
     *  a missing count omits its segment). */
    private fun diagnosticOf(o: JSONObject, number: Int): String? {
        o.str("diagnostic", "diag")?.let { return it }
        val counts = o.optJSONObject("counts") ?: o
        val familiar = counts.count("familiar")
        val forgotten = counts.count("forgotten")
        val newCount = counts.count("new", "new_count", "discovery")
        val blocked = counts.count("blocked_24h", "blocked24h",
            "blocked", "blocked_24")
        if (familiar == null && forgotten == null && newCount == null) {
            return null
        }
        val parts = mutableListOf<String>()
        if (familiar != null) parts += "familiar $familiar"
        if (forgotten != null) parts += "forgotten $forgotten"
        if (newCount != null) parts += "new $newCount"
        var line = "set $number: " + parts.joinToString(" / ")
        if (blocked != null) line += ", blocked-24h $blocked"
        return line
    }

    private fun commentaryOf(o: JSONObject): String? =
        o.str("commentary", "dj_commentary", "intro", "line", "text")

    /**
     * Tolerant parse of the DJ feed. Accepted shapes, in order:
     * 1. {dj:{sets:[{commentary,diagnostic|counts,items|tracks}]}}
     *    (also top-level sets / dj_sets)
     * 2. flat {items:[...]} where rows may carry dj_set/set_index
     *    and/or dj_pool/pool (familiar|forgotten|new) plus a
     *    top-level commentary for set 1
     * 3. plain flat feed (today's shape): chunked by [SET_SIZE]
     */
    fun parseFeed(o: JSONObject): DjFeedPlan {
        val dj = o.optJSONObject("dj") ?: o
        val setsArr = dj.optJSONArray("sets")
            ?: o.optJSONArray("dj_sets") ?: o.optJSONArray("sets")
        if (setsArr != null && setsArr.length() > 0) {
            val tracks = mutableListOf<Track>()
            val sets = mutableListOf<DjSetInfo>()
            for (i in 0 until setsArr.length()) {
                val s = setsArr.optJSONObject(i) ?: continue
                val rows = (s.optJSONArray("items")
                    ?: s.optJSONArray("tracks")).tracks()
                    .filter { !it.videoId.isNullOrBlank() }
                if (rows.isEmpty()) continue
                val number = s.count("n", "set", "number", "index")
                    ?.takeIf { it > 0 } ?: (sets.size + 1)
                sets += DjSetInfo(number, rows.first().videoId,
                    commentaryOf(s), diagnosticOf(s, number),
                    speak = if (s.has("speak") && !s.isNull("speak"))
                        s.optBoolean("speak", true) else true)
                tracks += rows
            }
            if (tracks.isNotEmpty()) return DjFeedPlan(tracks, sets)
        }
        val raw: JSONArray? = o.optJSONArray("items")
            ?: dj.optJSONArray("items")
        val rows = raw.tracks().filter { !it.videoId.isNullOrBlank() }
        // Top-level diagnostics is a list of per-set lines on
        // the real /dj/feed shape; diagnosticOf covers the rest.
        val topDiag = (o.optJSONArray("diagnostics")
            ?: dj.optJSONArray("diagnostics"))
            ?.optString(0)?.takeIf { it.isNotBlank() }
        return planFromFlat(rows, raw, commentaryOf(dj) ?: commentaryOf(o),
            topDiag ?: diagnosticOf(dj, 1))
    }

    /** Chunk an already-known track list (existing queue fallback
     *  when the DJ feed fetch fails mid-song). */
    fun planFromTracks(tracks: List<Track>): DjFeedPlan =
        planFromFlat(tracks.filter { !it.videoId.isNullOrBlank() },
            null, null, null)

    private fun planFromFlat(
        rows: List<Track>,
        raw: JSONArray?,
        firstCommentary: String?,
        firstDiagnostic: String?,
    ): DjFeedPlan {
        if (rows.isEmpty()) return DjFeedPlan(emptyList(), emptyList())
        // Raw rows parallel to parsed tracks only when lengths
        // match (tracks() drops unplayable rows); pool/set fields
        // are read positionally and ignored on any mismatch.
        val rawRows: List<JSONObject?> =
            if (raw != null && raw.length() == rows.size)
                (0 until raw.length()).map { raw.optJSONObject(it) }
            else List(rows.size) { null }
        val setKeys = rawRows.map { r ->
            r?.count("dj_set", "set_index", "set")
        }
        val groups: List<List<Int>> = if (setKeys.any { it != null }) {
            val out = mutableListOf<MutableList<Int>>()
            var lastKey: Int? = null
            for (i in rows.indices) {
                val k = setKeys[i]
                if (out.isEmpty() || (k != null && k != lastKey)) {
                    out.add(mutableListOf<Int>())
                    if (k != null) lastKey = k
                }
                out.last().add(i)
            }
            out
        } else rows.indices.chunked(SET_SIZE)
        val sets = groups.mapIndexed { gi, idxs ->
            val number = gi + 1
            val firstRaw = rawRows[idxs.first()]
            var diagnostic: String? = null
            val pools = idxs.mapNotNull { i ->
                rawRows[i]?.str("dj_pool", "pool")?.lowercase()
            }
            if (pools.isNotEmpty()) {
                diagnostic = "set $number: " +
                    "familiar ${pools.count { it == "familiar" }} / " +
                    "forgotten ${pools.count { it == "forgotten" }} / " +
                    "new ${pools.count { it == "new" }}"
                firstRaw?.count("blocked_24h", "blocked24h", "blocked")
                    ?.let { diagnostic += ", blocked-24h $it" }
            }
            DjSetInfo(
                number = number,
                startVideoId = rows[idxs.first()].videoId,
                commentary = if (gi == 0) firstCommentary
                    else firstRaw?.let { commentaryOf(it) },
                diagnostic = if (gi == 0 && firstDiagnostic != null)
                    firstDiagnostic else diagnostic,
            )
        }
        return DjFeedPlan(rows, sets)
    }
}

/**
 * Root-level set-boundary watcher: when playback reaches the
 * first track of the next mini-set, pause under the set
 * commentary, speak it (talk-mode gated), then resume. Lives at
 * the root so commentary still lands after the DJ screen is
 * closed mid-song-entry; the DJ screen disarms on close when it
 * restores the pre-DJ queue, so in practice this fires while the
 * DJ session owns the queue. A track may start for a beat before
 * the pause lands (position poll), then the commentary plays
 * before the set really gets going.
 */
@Composable
fun DjSetWatcher(
    currentVideoId: String?,
    playing: Boolean,
    pause: () -> Unit,
    play: () -> Unit,
) {
    val ctx = LocalContext.current
    val djVoice = remember { DJVoice(ctx.applicationContext) }
    DisposableEffect(Unit) { onDispose { djVoice.stop() } }
    val playingNow by rememberUpdatedState(playing)
    val pauseNow by rememberUpdatedState(pause)
    val playNow by rememberUpdatedState(play)
    LaunchedEffect(currentVideoId) {
        val set = DjPools.pendingBoundary(currentVideoId)
            ?: return@LaunchedEffect
        if (DjSession.switching || DjPools.announcing) {
            return@LaunchedEffect
        }
        DjPools.markAnnounced(set)
        set.diagnostic?.let { Api.logProof("dj $it") }
        if (!set.speak || !DjPools.shouldTalk(set.number)) {
            Api.logProof("dj set ${set.number} commentary skipped " +
                "talk=${Api.djTalkMode}")
            return@LaunchedEffect
        }
        val line = set.commentary ?: return@LaunchedEffect
        DjPools.setAnnouncing(true)
        try {
            val gen = DjPools.sessionGeneration
            val wasPlaying = playingNow
            if (wasPlaying) pauseNow()
            djVoice.speak(line)
            // Explicit play outside DJ during the line ended the
            // session: do not re-unlock the pill or resume over
            // the user's pick.
            if (gen == DjPools.sessionGeneration) {
                // DJ actually talked this session: the player
                // pill / miniplayer wave may show (0.5.14 rule).
                DjSession.pillUnlocked = true
                if (wasPlaying) playNow()
            }
        } finally {
            DjPools.setAnnouncing(false)
        }
    }
}
