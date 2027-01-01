package app.themis.player

// Bundle198 Android parity (0.5.44): private session, hide song,
// equalizer presets, fuzzy search ranking, cold-start cache,
// Release Radar / Daylist / Rediscover home rows, artist similar
// fallback, offline refill (auto_download:false only -- the
// downloads-auto route is deliberately never called), and a
// user-triggered diagnostics send. Server routes verified live
// 2026-12-28 (401 unauthenticated = route exists):
// personal/release-radar, personal/daylist, offline/refill,
// search/fuzzy, similar.

import android.content.Context
import android.media.audiofx.Equalizer
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

private val BDim = Color(0xFFAAAAAA)

private const val BOOT_DEFER_PARITY_MS = 2_500L

/** Shared bundle198 state, persisted in the same "themis" prefs. */
object Parity198 {
    var privateSession by mutableStateOf(false)
    var hiddenIds by mutableStateOf<Set<String>>(emptySet())
    var eqPreset by mutableStateOf("Flat")
    private var equalizer: Equalizer? = null
    private var eqSessionId: Int = 0

    val eqPresets = listOf("Flat", "Bass", "Vocal", "Treble", "Loud")

    fun init(ctx: Context) {
        val p = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
        privateSession = p.getBoolean("private_session", false)
        hiddenIds = p.getStringSet("hidden_songs", emptySet())
            ?.toSet() ?: emptySet()
        eqPreset = p.getString("eq_preset", "Flat") ?: "Flat"
    }

    fun setPrivate(ctx: Context, on: Boolean) {
        privateSession = on
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .edit().putBoolean("private_session", on).apply()
    }

    fun hide(ctx: Context, track: Track) {
        val vid = track.videoId ?: return
        hiddenIds = hiddenIds + vid
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .edit().putStringSet("hidden_songs", hiddenIds).apply()
    }

    fun unhideAll(ctx: Context) {
        hiddenIds = emptySet()
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .edit().putStringSet("hidden_songs", emptySet()).apply()
    }

    fun isHidden(track: Track): Boolean =
        track.videoId != null && track.videoId in hiddenIds

    fun filterHidden(tracks: List<Track>): List<Track> =
        if (hiddenIds.isEmpty()) tracks
        else tracks.filter { !isHidden(it) }

    fun setEqPreset(ctx: Context, preset: String) {
        eqPreset = preset
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .edit().putString("eq_preset", preset).apply()
        applyEq()
    }

    /** Real Equalizer on the playing session (same session the
     *  visualizer / loudness enhancer use). Preset gains are
     *  5-point curves interpolated across however many bands
     *  the device exposes, clamped to its band level range.
     *  Flat disables the effect. Never throws. */
    fun applyEq() {
        runCatching {
            val session = ParityAudio.audioSessionId
            if (session == 0) return
            if (equalizer == null || eqSessionId != session) {
                runCatching { equalizer?.release() }
                equalizer = Equalizer(0, session)
                eqSessionId = session
            }
            val eq = equalizer ?: return
            val curve = when (eqPreset) {
                "Bass" -> listOf(6f, 4f, 1f, 0f, 0f)
                "Vocal" -> listOf(-2f, 1f, 5f, 4f, 1f)
                "Treble" -> listOf(0f, 0f, 1f, 4f, 6f)
                "Loud" -> listOf(5f, 3f, 2f, 3f, 5f)
                else -> listOf(0f, 0f, 0f, 0f, 0f)
            }
            val bands = eq.numberOfBands.toInt().coerceAtLeast(1)
            val range = eq.bandLevelRange
            val lo = if (range.isNotEmpty()) range[0].toInt() else -1500
            val hi = if (range.size > 1) range[1].toInt() else 1500
            for (b in 0 until bands) {
                val pos = if (bands == 1) 0f
                    else b.toFloat() / (bands - 1) * (curve.size - 1)
                val i = pos.toInt().coerceIn(0, curve.size - 2)
                val frac = pos - i
                val db = curve[i] * (1f - frac) + curve[i + 1] * frac
                val mb = (db * 100).toInt().coerceIn(lo, hi)
                eq.setBandLevel(b.toShort(), mb.toShort())
            }
            eq.enabled = eqPreset != "Flat"
        }
    }
}

// ---------------------------------------------------------------- fuzzy

/** Levenshtein-based fuzzy score 0..1 (1 = exact). Subsequence
 *  and prefix matches score above pure edit distance so
 *  "burna" still ranks "Burna Boy" first on a typo query. */
fun fuzzyScore(query: String, text: String): Double {
    val q = query.lowercase().trim()
    val t = text.lowercase().trim()
    if (q.isEmpty() || t.isEmpty()) return 0.0
    if (t == q) return 1.0
    if (t.startsWith(q)) return 0.95
    if (t.contains(q)) return 0.9
    // Best per-word edit similarity.
    var best = 0.0
    for (word in t.split(Regex("[^a-z0-9]+"))) {
        if (word.isEmpty()) continue
        val d = levenshtein(q, word)
        val sim = 1.0 - d.toDouble() / maxOf(q.length, word.length)
        if (sim > best) best = sim
    }
    // Subsequence bonus.
    var qi = 0
    for (c in t) if (qi < q.length && c == q[qi]) qi++
    if (qi == q.length) best = maxOf(best, 0.7)
    return best
}

private fun levenshtein(a: String, b: String): Int {
    if (a == b) return 0
    if (a.isEmpty()) return b.length
    if (b.isEmpty()) return a.length
    var prev = IntArray(b.length + 1) { it }
    var cur = IntArray(b.length + 1)
    for (i in 1..a.length) {
        cur[0] = i
        for (j in 1..b.length) {
            val cost = if (a[i - 1] == b[j - 1]) 0 else 1
            cur[j] = minOf(prev[j] + 1, cur[j - 1] + 1,
                prev[j - 1] + cost)
        }
        val tmp = prev; prev = cur; cur = tmp
    }
    return prev[b.length]
}

/** Rank tracks by fuzzy title/artist match, best first. */
fun fuzzyRank(query: String, tracks: List<Track>): List<Track> =
    tracks.map { t ->
        t to maxOf(fuzzyScore(query, t.title),
            fuzzyScore(query, t.displayArtist),
            fuzzyScore(query, "${t.title} ${t.displayArtist}"))
    }.filter { it.second >= 0.45 }
        .sortedByDescending { it.second }
        .map { it.first }

/** Server fuzzy search (search/fuzzy), merged by the caller.
 *  Any failure returns empty -- fuzzy is additive, never fatal. */
suspend fun fuzzySearch(query: String): List<Track> = runCatching {
    val o = Api.get("search/fuzzy", mapOf("q" to query))
    (o.optJSONArray("results").tracks() +
        o.optJSONArray("items").tracks() +
        o.optJSONArray("tracks").tracks())
        .filter { it.playable }
        .distinctBy { it.videoId }
}.getOrDefault(emptyList())

// ---------------------------------------------------------------- cold cache

/** Cold-start cache: last good Home shelves + last search
 *  results persist on disk so a cold open paints instantly
 *  instead of skeletons, then the live fetch replaces them.
 *  Stale-but-real beats blank; failures never clear it. */
object ColdCache {
    private fun prefs(ctx: Context) =
        ctx.getSharedPreferences("themis_cold", Context.MODE_PRIVATE)

    fun saveHome(ctx: Context, shelves: List<Shelf>) {
        runCatching {
            val arr = JSONArray()
            for (s in shelves.take(12)) {
                val items = JSONArray()
                s.items.take(20).forEach { items.put(it.toJson()) }
                arr.put(JSONObject()
                    .put("id", s.id).put("title", s.title)
                    .put("subtitle", s.subtitle ?: JSONObject.NULL)
                    .put("kind", s.kind ?: JSONObject.NULL)
                    .put("artist", s.artist ?: JSONObject.NULL)
                    .put("items", items))
            }
            prefs(ctx).edit().putString("home_shelves", arr.toString())
                .putLong("home_at", System.currentTimeMillis()).apply()
        }
    }

    fun loadHome(ctx: Context): List<Shelf> = runCatching {
        val raw = prefs(ctx).getString("home_shelves", null)
            ?: return emptyList()
        val arr = JSONArray(raw)
        val out = mutableListOf<Shelf>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val items = o.optJSONArray("items").tracks()
            if (items.isEmpty()) continue
            out += Shelf(
                id = o.optStr("id").ifBlank { "cold_$i" },
                title = o.optStr("title"),
                subtitle = o.optStr("subtitle").ifBlank { null },
                kind = o.optStr("kind").ifBlank { null },
                artist = o.optStr("artist").ifBlank { null },
                items = items, artists = emptyList())
        }
        out
    }.getOrDefault(emptyList())

    fun saveSearch(ctx: Context, query: String, results: List<Track>) {
        runCatching {
            val arr = JSONArray()
            results.take(30).forEach { arr.put(it.toJson()) }
            prefs(ctx).edit().putString("search_q", query)
                .putString("search_results", arr.toString()).apply()
        }
    }

    fun loadSearch(ctx: Context): Pair<String, List<Track>> =
        runCatching {
            val p = prefs(ctx)
            val q = p.getString("search_q", "") ?: ""
            val raw = p.getString("search_results", null)
            q to (raw?.let { JSONArray(it).tracks() } ?: emptyList())
        }.getOrDefault("" to emptyList())
}

// ---------------------------------------------------------------- home rows

private fun tracksFrom(o: JSONObject): List<Track> =
    (o.optJSONArray("items").tracks() +
        o.optJSONArray("tracks").tracks() +
        o.optJSONArray("results").tracks())
        .filter { it.playable }
        .distinctBy { it.videoId }

/** Release Radar + Daylist rows (personal routes) and the
 *  Rediscover fallback (smart/rediscover, then listening
 *  history) when Home shelves do not already carry them.
 *  Additive: a failed/empty fetch renders nothing. */
@Composable
fun Parity198HomeRows(actions: Actions, refreshKey: Int,
                      existingTitles: Set<String>) {
    var radar by remember { mutableStateOf<List<Track>>(emptyList()) }
    var daylist by remember { mutableStateOf<List<Track>>(emptyList()) }
    var rediscover by remember { mutableStateOf<List<Track>>(emptyList()) }
    var firstLoad by remember { mutableStateOf(true) }
    LaunchedEffect(refreshKey) {
        // Boot: these rows sit below Blend/charts and render
        // nothing until loaded, so they wait behind first
        // paint (pull-to-refresh loads at once). The three
        // rows fetch in parallel -- serially, an empty row's
        // fallback made the next row wait out two round trips
        // on a slow network. Fallback per row stays sequential
        // (only fired when its primary is empty).
        if (firstLoad) {
            firstLoad = false
            delay(BOOT_DEFER_PARITY_MS)
        }
        suspend fun row(primary: String, fallback: String): List<Track> {
            val first = runCatching {
                Parity198.filterHidden(tracksFrom(Api.get(primary)))
            }.getOrDefault(emptyList())
            if (first.isNotEmpty()) return first
            return runCatching {
                Parity198.filterHidden(tracksFrom(Api.get(fallback)))
            }.getOrDefault(emptyList())
        }
        coroutineScope {
            val radarJob = async {
                if ("release radar" in existingTitles) emptyList()
                else row("personal/release-radar", "smart/release-radar")
            }
            val daylistJob = async {
                if ("daylist" in existingTitles) emptyList()
                else row("personal/daylist", "smart/daylist")
            }
            val rediscoverJob = async {
                if ("rediscover" in existingTitles) emptyList()
                else {
                    val first = runCatching {
                        Parity198.filterHidden(
                            tracksFrom(Api.get("smart/rediscover")))
                    }.getOrDefault(emptyList())
                    if (first.isNotEmpty()) first
                    else runCatching {
                        // Fallback: songs from listening history
                        // not played recently, oldest first.
                        Parity198.filterHidden(
                            tracksFrom(Api.get("history")))
                            .reversed().take(20)
                    }.getOrDefault(emptyList())
                }
            }
            radar = radarJob.await()
            daylist = daylistJob.await()
            rediscover = rediscoverJob.await()
        }
    }
    Column {
        Parity198Row("Release Radar",
            "New music from artists you follow", radar, actions,
            "home_release_radar")
        Parity198Row("Daylist",
            "Your day, in songs", daylist, actions, "home_daylist")
        Parity198Row("Rediscover",
            "Songs you loved, back again", rediscover, actions,
            "home_rediscover")
    }
}

@Composable
private fun Parity198Row(title: String, sub: String,
                         tracks: List<Track>, actions: Actions,
                         tag: String) {
    if (tracks.isEmpty()) return
    Column(Modifier.padding(bottom = 24.dp).testTag(tag)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(title, color = Color.White, fontSize = 22.sp,
                    lineHeight = 26.sp, fontWeight = FontWeight.Bold,
                    letterSpacing = (-0.3).sp, maxLines = 1)
                Text(sub, color = BDim, fontSize = 13.5.sp,
                    lineHeight = 17.sp, maxLines = 1)
            }
            CoverPlayButton(title, size = 36) {
                actions.playQueue(tracks, 0)
            }
        }
        Spacer(Modifier.height(12.dp))
        LazyRow(Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(horizontal = 18.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            itemsIndexed(tracks) { i, t ->
                Column(Modifier.width(150.dp)
                    .clickable { actions.playQueue(tracks, i) }
                    .testTag("${tag}_${t.videoId ?: t.id}")) {
                    Cover(t.art(480), Modifier.size(150.dp), radius = 6,
                        desc = t.title, border = false,
                        fallbacks = t.artFallbacks())
                    CardTextStack(type = "Song", title = t.title,
                        sub = t.displayArtist)
                }
            }
        }
    }
}

// ---------------------------------------------------------------- artist similar

/** Similar-artists fallback when the artist payload carries
 *  none: similar route first, then artists behind search
 *  similar/results. Never includes the artist themself. */
suspend fun similarArtistsFallback(
    name: String): List<Pair<String, String?>> {
    val fromRoute = runCatching {
        val o = Api.get("similar", mapOf("artist" to name))
        val out = mutableListOf<Pair<String, String?>>()
        for (key in listOf("artists", "similar", "similar_artists",
                           "items", "related")) {
            val arr = o.optJSONArray(key) ?: continue
            for (i in 0 until arr.length()) {
                val e = arr.optJSONObject(i)
                val n = cleanArtistName(
                    e?.optStr("name") ?: arr.optStr(i))
                if (n.isNotBlank() &&
                    !n.equals(name, ignoreCase = true)) {
                    val img = e?.let {
                        listOf("thumbnail", "image", "cover", "artwork")
                            .firstNotNullOfOrNull { k ->
                                it.optStr(k).ifBlank { null } }
                    }
                    out += n to Api.mediaUrl(
                        img?.let { Track.hiResExternal(it, 480) })
                }
            }
            if (out.isNotEmpty()) break
        }
        out.distinctBy { it.first.lowercase() }
    }.getOrDefault(emptyList())
    if (fromRoute.isNotEmpty()) return fromRoute.take(12)
    return runCatching {
        val o = Api.search(name)
        val seen = linkedMapOf<String, String?>()
        for (key in listOf("similar", "results", "artist_tracks")) {
            o.optJSONArray(key).tracks().forEach { t ->
                val a = t.displayArtist
                if (a.isNotBlank() && a != "Unknown Artist" &&
                    !a.equals(name, ignoreCase = true))
                    seen.putIfAbsent(a, t.art(480))
            }
        }
        seen.entries.map { it.key to it.value }.take(12)
    }.getOrDefault(emptyList())
}

// ---------------------------------------------------------------- offline + diagnostics

/** Offline refill suggestions. auto_download is ALWAYS false:
 *  the server may suggest, only the user downloads. The
 *  downloads-auto route is never called from Android. */
suspend fun offlineRefill(): List<Track> = runCatching {
    val o = Api.post("offline/refill", JSONObject()
        .put("auto_download", false)
        .put("limit", 20))
    Parity198.filterHidden(tracksFrom(o))
}.getOrDefault(emptyList())

/** User-triggered diagnostics send via the existing events
 *  route: versions/counts only, no song, no URL, no identity
 *  beyond the session. True only when the server accepted. */
suspend fun sendDiagnostics(ctx: Context): Boolean = runCatching {
    val version = runCatching {
        ctx.packageManager.getPackageInfo(ctx.packageName, 0)
            .versionName
    }.getOrNull() ?: "unknown"
    val meta = JSONObject()
        .put("app_version", version)
        .put("platform", "android")
        .put("android_release", Build.VERSION.RELEASE.orEmpty())
        .put("device", themisDeviceLabel())
        .put("private_session", Parity198.privateSession)
        .put("hidden_count", Parity198.hiddenIds.size)
        .put("eq_preset", Parity198.eqPreset)
        .put("normalise", ParityAudio.normaliseOn)
        .put("quality", Api.quality)
    Api.post("events", JSONObject()
        .put("kind", "diagnostics")
        .put("event_type", "diagnostics")
        .put("metadata", meta))
    true
}.getOrDefault(false)

// ---------------------------------------------------------------- settings

/** Bundle198 Settings surface: private session, equalizer
 *  presets (normalise toggle sits directly above in
 *  ParityAudioSettings), offline refill suggestions,
 *  diagnostics send, hidden-song reset. */
@Composable
fun Parity198Settings(actions: Actions) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var busy by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    Column(Modifier.testTag("settings_bundle198")) {
        Row(verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(vertical = 10.dp)) {
            Column(Modifier.weight(1f)) {
                Text("Private session", color = Color.White,
                    fontWeight = FontWeight.Medium)
                Text("Listening is not recorded or used for " +
                    "recommendations while this is on",
                    color = BDim, fontSize = 13.sp)
            }
            androidx.compose.material3.Switch(
                checked = Parity198.privateSession,
                onCheckedChange = { Parity198.setPrivate(ctx, it) },
                modifier = Modifier.testTag("settings_private_session"))
        }
        Spacer(Modifier.height(8.dp))
        Text("Equalizer", color = Color.White,
            fontWeight = FontWeight.Medium)
        Text("Preset: ${Parity198.eqPreset}", color = BDim,
            fontSize = 13.sp)
        Spacer(Modifier.height(8.dp))
        Row(Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Parity198.eqPresets.forEach { preset ->
                val selected = Parity198.eqPreset == preset
                Box2Chip(preset, selected, "settings_eq_$preset") {
                    Parity198.setEqPreset(ctx, preset)
                }
            }
        }
        Spacer(Modifier.height(16.dp))
        PillBtn(if (busy == "offline") "Checking…" else
                "Offline refill suggestions",
            modifier = Modifier.fillMaxWidth()
                .testTag("settings_offline_refill")) {
            if (busy.isNotEmpty()) return@PillBtn
            busy = "offline"; note = ""
            scope.launch {
                val picks = offlineRefill()
                busy = ""
                note = if (picks.isEmpty())
                    "No refill suggestions right now."
                else "${picks.size} songs suggested for offline. " +
                    "Nothing was downloaded automatically."
                if (picks.isNotEmpty())
                    actions.openDest(Dest.TrackList(
                        "Offline refill", picks))
            }
        }
        Spacer(Modifier.height(10.dp))
        PillBtn(if (busy == "diag") "Sending…" else
                "Send diagnostics",
            modifier = Modifier.fillMaxWidth()
                .testTag("settings_send_diagnostics")) {
            if (busy.isNotEmpty()) return@PillBtn
            busy = "diag"; note = ""
            scope.launch {
                val ok = sendDiagnostics(ctx)
                busy = ""
                note = if (ok) "Diagnostics sent. Thank you."
                    else "Could not send diagnostics. Try again."
            }
        }
        if (Parity198.hiddenIds.isNotEmpty()) {
            Spacer(Modifier.height(10.dp))
            PillBtn("Unhide ${Parity198.hiddenIds.size} hidden " +
                    if (Parity198.hiddenIds.size == 1) "song" else "songs",
                modifier = Modifier.fillMaxWidth()
                    .testTag("settings_unhide_all")) {
                Parity198.unhideAll(ctx)
                note = "Hidden songs are back."
            }
        }
        if (note.isNotBlank()) {
            Spacer(Modifier.height(8.dp))
            Text(note, color = BDim, fontSize = 13.sp,
                modifier = Modifier.testTag("settings_bundle198_note"))
        }
    }
}

@Composable
private fun Box2Chip(label: String, selected: Boolean, tag: String,
                     onClick: () -> Unit) {
    androidx.compose.foundation.layout.Box(
        Modifier.clip(RoundedCornerShape(99.dp))
            .background(if (selected) Color.White
                else Color(0xFF242424))
            .clickable { onClick() }
            .padding(horizontal = 13.dp, vertical = 8.dp)
            .testTag(tag)) {
        Text(label, color = if (selected) Color.Black else Color.White,
            fontSize = 13.sp,
            fontWeight = if (selected) FontWeight.Bold
                else FontWeight.Medium, maxLines = 1)
    }
}
