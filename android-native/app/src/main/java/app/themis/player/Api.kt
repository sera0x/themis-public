package app.themis.player

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

// Bundle185: playthemis.xyz is the primary API host, the old
// dkit host stays as fallback (same server). Every BASE template
// (artwork, audio, motion art, updater APK, Google auth) moves to
// the primary; Api.get/post/patch retry once on the fallback.
const val BASE = "https://playthemis.xyz"
const val FALLBACK_BASE = "https://themis.dkit.name.ng"
const val PRIMARY_HOST = "playthemis.xyz"
const val FALLBACK_HOST = "themis.dkit.name.ng"

/** Central artist-name cleanup: YouTube channel names leak into the
 *  catalogue as "datfootdive - Topic" / "X - VEVO" / "XVEVO". Strip
 *  those suffixes (repeatedly, any dash) everywhere an artist name is
 *  parsed or shown, so search, player, queue and the artist page all
 *  read the real artist. Returns "" for blank/Topic-only input. */

/** org.json optString returns the literal string "null" for a
 *  JSON null -- iOS Codable String? decodes it as nil. That one
 *  difference shipped "For fans of null" shelf headers and grey
 *  placeholder covers (thumbnail "null" -> mediaUrl BASE+"/null"
 *  won over the /artwork fallback) on Android 0.5.58. optStr is
 *  the only string reader: missing / JSON-null / "null" -> "". */
fun JSONObject.optStr(key: String): String =
    if (isNull(key)) "" else optString(key)
        .takeUnless { it.trim().equals("null", true) ||
            it.trim().equals("undefined", true) }.orEmpty()
fun JSONObject.optStr(key: String, fallback: String): String =
    optStr(key).ifBlank { fallback }
fun JSONArray.optStr(index: Int): String =
    if (isNull(index)) "" else optString(index)
        .takeUnless { it.trim().equals("null", true) ||
            it.trim().equals("undefined", true) }.orEmpty()

fun cleanArtistName(raw: String?): String {
    var name = raw?.trim().orEmpty()
    if (name.equals("null", ignoreCase = true) ||
        name.equals("undefined", ignoreCase = true)) return ""
    while (name.isNotEmpty()) {
        val stripped = name
            .replace(Regex("(?i)\\s*[-\u2013\u2014]\\s*(topic|vevo)\\s*$"), "")
            .replace(Regex("(?i)\\s+(topic|vevo)\\s*$"), "")
            .let { if (it.length > 6 && it.endsWith("VEVO")) it.dropLast(4) else it }
            .trim().trim('-', '\u2013', '\u2014').trim()
        if (stripped == name) break
        name = stripped
    }
    return name
}

/** Primary artist identity: featured credit stays on track display,
 *  artist pages/follows/queries use lead only. Duo & names intact. */
fun primaryArtistName(raw: String?): String {
    var name = cleanArtistName(raw)
    name = name.replace(Regex("(?i)[\\(\\[]\\s*(feat\\.?|ft\\.?|featuring)\\b[^\\]\\)]*[\\)\\]]"), "")
    name = name.replace(Regex("(?i)\\s+(feat\\.?|ft\\.?|featuring)\\s+.+$"), "")
    name = name.trim().trim('-', '\u2013', '\u2014', ',').trim()
    return name.ifBlank { cleanArtistName(raw) }
}

/** A refill/radio candidate artist worth seeding or queueing: real
 *  name after cleanup, never empty / Unknown. */
fun isUsableArtistName(raw: String?): Boolean {
    val name = cleanArtistName(raw)
    return name.isNotBlank() && !name.equals("Unknown Artist", true) &&
        !name.equals("Unknown", true)
}


/** Excel algo gate (client guard, server mirrors): a refill
 *  candidate must be BPM-close to the current/seed song, a similar
 *  artist, and genre same/close -- or it is rejected. So Bout It
 *  (qkreign) -> SIR PART (Abukar) style jumps never enter the queue.
 *  Unknown BPM/genre cannot prove similarity, so a different artist
 *  with no metadata is rejected; same artist always passes. */
private val GENRE_FAMILIES = listOf(
    setOf("afrobeats", "afropop", "afrobeat", "afro-soul", "alte", "amapiano"),
    setOf("hip-hop", "hip hop", "rap", "trap", "drill", "grime"),
    setOf("r&b", "rnb", "soul", "neo-soul"),
    setOf("pop", "dance-pop", "electropop"),
    setOf("dancehall", "reggae", "afro-dancehall"),
    setOf("gospel", "christian", "worship"),
    setOf("electronic", "dance", "house", "edm", "techno"),
    setOf("rock", "alternative", "indie", "punk", "metal"),
    setOf("jazz", "blues", "funk"),
    setOf("country", "folk", "americana"),
    setOf("latin", "reggaeton", "urbano"),
    setOf("classical", "orchestral", "soundtrack"),
)

fun genreClose(a: String?, b: String?): Boolean {
    val x = a?.trim()?.lowercase().orEmpty()
    val y = b?.trim()?.lowercase().orEmpty()
    if (x.isBlank() || y.isBlank()) return false
    if (x == y || x.contains(y) || y.contains(x)) return true
    return GENRE_FAMILIES.any { fam ->
        fam.any { x.contains(it) } && fam.any { y.contains(it) }
    }
}

/** BPM distance with half/double-time equivalence (70 ~ 140). */
fun bpmDistance(a: Int?, b: Int?): Int? {
    if (a == null || b == null) return null
    return minOf(
        kotlin.math.abs(a - b),
        kotlin.math.abs(a * 2 - b),
        kotlin.math.abs(a - b * 2),
    )
}

/** 15 version: derivative uploads that are never a refill pick
 *  unless the seed itself is that kind of version. */
val DERIVATIVE_MARKERS = listOf(
    "sped up", "slowed", "nightcore", "daycore", "reverb", "8d audio",
    "karaoke", "instrumental", "mashup", "cover version", "pitched",
    "chopped", "lo-fi version", "lofi version",
)
fun isDerivativeVersion(t: Track): Boolean {
    val title = t.title.lowercase()
    return DERIVATIVE_MARKERS.any { title.contains(it) }
}
fun isSoftDerivative(t: Track): Boolean {
    val title = t.title.lowercase()
    return listOf("remix", "live version", "(live)", "[live]", "acoustic version")
        .any { title.contains(it) }
}

/** 9 key: Camelot compatibility (same, relative major/minor,
 *  +/-1 same letter). Unknown key is neutral (0). */
fun camelotScore(a: String?, b: String?): Int {
    fun parse(s: String?): Pair<Int, Char>? {
        val m = Regex("^(1[0-2]|[1-9])([AB])$", RegexOption.IGNORE_CASE)
            .find(s?.trim().orEmpty()) ?: return null
        return m.groupValues[1].toInt() to m.groupValues[2].uppercase()[0]
    }
    val x = parse(a); val y = parse(b)
    if (x == null || y == null) return 0
    if (x == y) return 18
    if (x.first == y.first) return 14
    val step = minOf(kotlin.math.abs(x.first - y.first),
        12 - kotlin.math.abs(x.first - y.first))
    return if (x.second == y.second && step == 1) 12 else -10
}

/** Higher is closer. Null = reject.
 *  8 energy, 9 key, 11 context, 14 explicit, 15 language/version
 *  are scored against the seed/context track; unknown metadata is
 *  neutral, never invented. Hard rejects stay narrow: wrong-version
 *  derivative, or an extreme energy jump from a different artist. */
fun algoScore(seed: Track?, contextArtist: String, cand: Track): Int? {
    val sameArtist = isUsableArtistName(contextArtist) &&
        cand.displayArtist.equals(cleanArtistName(contextArtist), true)
    val seedGenre = seed?.genre ?: seed?.genreFamily
    val candGenre = cand.genre ?: cand.genreFamily
    val genreKnown = !seedGenre.isNullOrBlank() && !candGenre.isNullOrBlank()
    val genreOk = genreClose(seedGenre, candGenre) ||
        (!seedGenre.isNullOrBlank() && seedGenre.equals(candGenre, true))
    val dist = bpmDistance(seed?.bpm, cand.bpm)
    if (!sameArtist && cand.gate.isNullOrBlank()) {
        // Similar artist must be proven: genre same/close AND
        // (BPM close when both known). Anything else is rejected.
        // Server-gated rows already carry that verdict (iOS parity).
        if (!genreOk) return null
        if (dist != null && dist > 16) return null
        if (dist == null && genreKnown && !genreOk) return null
    }
    // 15 version: a derivative upload never refills a normal seed.
    if (isDerivativeVersion(cand) && (seed == null || !isDerivativeVersion(seed))) {
        return null
    }
    // 8 energy: extreme jump from a different artist is a reject;
    // anything closer is ranked, not gated.
    val seedEnergy = seed?.energy
    val candEnergy = cand.energy
    val energyDiff = if (seedEnergy != null && candEnergy != null)
        kotlin.math.abs(seedEnergy - candEnergy) else null
    if (!sameArtist && energyDiff != null && energyDiff > 0.6) return null
    var score = 0
    if (sameArtist) score += 100          // 11 context artist
    if (genreOk) score += 40
    if (dist != null) score += (32 - dist).coerceAtLeast(0) * 2
    if (energyDiff != null) {              // 8 energy closeness
        score += ((1.0 - energyDiff) * 20).toInt()
        if (energyDiff > 0.45) score -= 25
    }
    score += camelotScore(seed?.camelot, cand.camelot)  // 9 key
    val seedKey = seed?.musicalKey
    val candKey = cand.musicalKey
    if (seed?.camelot == null && cand.camelot == null &&
        !seedKey.isNullOrBlank() && !candKey.isNullOrBlank()) {
        score += if (seedKey.equals(candKey, true)) 12 else -4
    }
    // 14 explicit: match the seed's context. A clean seed strongly
    // prefers clean; an explicit seed only mildly prefers explicit.
    val seedExplicit = seed?.explicit
    val candExplicit = cand.explicit
    if (seedExplicit != null && candExplicit != null) {
        score += when {
            seedExplicit == candExplicit -> 6
            seedExplicit == false -> -30
            else -> -6
        }
    }
    // 15 language: same language as the seed wins; unknown neutral.
    val seedLanguage = seed?.language
    val candLanguage = cand.language
    if (!seedLanguage.isNullOrBlank() && !candLanguage.isNullOrBlank()) {
        score += if (seedLanguage.equals(candLanguage, true)) 14 else -18
    }
    if (isSoftDerivative(cand) && (seed == null || !isSoftDerivative(seed))) {
        score -= 15
    }
    if (cand.familiar == true || (cand.playCount ?: 0) > 0) score += 10
    return score
}

// decode=true: response arrived but did not parse (0.5.23 parity
// with iOS APIError.decoding). A bad payload shape fails identically
// on retry, so Api.get must never retry it.
class ApiException(val code: Int, message: String,
                   val decode: Boolean = false) : Exception(message)

/** One playable catalogue row. Mirrors the iOS Track model: every field
 *  except title/artist may be missing on an imported upload. */
data class Track(
    val id: String,
    val videoId: String?,
    val title: String,
    val artist: String,
    val album: String? = null,
    val durationMs: Long? = null,
    val thumbnail: String? = null,
    val thumbnailHd: String? = null,
    val reason: String? = null,
    val bpm: Int? = null,
    val genre: String? = null,
    // Server match confidence 0..1, only when the server sent it.
    // Never invented client-side (honest reason display).
    val confidence: Double? = null,
    // Algo 8-15, optional/server-sent only; unknown is neutral.
    val energy: Double? = null,
    val camelot: String? = null,
    val musicalKey: String? = null,
    val explicit: Boolean? = null,
    val language: String? = null,
    val familiar: Boolean? = null,
    val playCount: Int? = null,
    val lastPlayedAt: Double? = null,
    val gate: String? = null,
    val genreFamily: String? = null,
    // Official music-video id when the server knows it: the muted
    // Discover video layer prefers it over the audio-upload id.
    val omvVideoId: String? = null,
) {
    // Junk rows (0:01 clips/shorts) are never playable songs.
    // Imported local files are the one exception: validated on
    // import (audio-only, 1s..4h), so a short local song plays
    // while the catalogue 15s floor stays exactly as it was.
    val playable get() = !videoId.isNullOrBlank() &&
        if (LocalImports.isLocal(videoId))
            (durationMs ?: 0) >= 1_000
        else (durationMs == null || durationMs >= 15_000)

    /** Artist as shown everywhere (search, player, queue, artist
     *  page): " - Topic"/VEVO channel suffixes stripped centrally,
     *  even for tracks built by hand instead of via [from]. */
    val displayArtist: String
        get() = cleanArtistName(artist).ifBlank { "Unknown Artist" }
    /** Cover art, iPhone Track.artURL contract. Original album
     *  art (YTM/Apple square CDN) beats any video frame, rewritten
     *  to the size the view asked for -- the payload often carries
     *  a tiny rendition (=w120-h120, 100x100bb) and returning it
     *  as-is stretched 120px over full screens (blurry art).
     *  Server /artwork thumbnail URLs are NOT preferred: the
     *  payload's thumbnail_hd is the 1280 sleeve, and pulling it
     *  for every row timed out in bulk and left blank covers.
     *  Otherwise build /artwork at the requested size (trimmed
     *  square; raw ytimg frames carry baked-in bars). */
    fun art(size: Int = 480): String? {
        for (t in listOf(thumbnailHd, thumbnail)) {
            if (!t.isNullOrBlank() && !t.contains("i.ytimg.com") &&
                !t.contains("/artwork?")) {
                Api.mediaUrl(hiResExternal(t, size))?.let { return it }
            }
        }
        val vid = videoId?.removePrefix("yt:")?.removePrefix("ytm:")
        if (!vid.isNullOrBlank() &&
            vid.matches(Regex("[A-Za-z0-9_-]{6,64}"))) {
            val px = when {
                size >= 1000 -> 1280; size >= 560 -> 640
                size >= 360 -> 480; else -> 240
            }
            return "$BASE/artwork?video_id=$vid&size=$px&v=vevo1"
        }
        return Api.mediaUrl(thumbnailHd ?: thumbnail)
    }

    /** Covers to try when the primary has none / fails (iPhone
     *  artFallbacks): fast CDN frame first, then the payload
     *  thumbnails. */
    fun artFallbacks(): List<String?> {
        val vid = videoId?.removePrefix("yt:")?.removePrefix("ytm:")
        return listOf(
            // Bundle186 Vevo discard: never fall back to the raw
            // ytimg frame (Vevo logo); server /artwork serves the
            // official cover, v=vevo1 busts cached Vevo JPEGs.
            vid?.takeIf { it.matches(Regex("[A-Za-z0-9_-]{6,64}")) }
                ?.let { "$BASE/artwork?video_id=$it&size=480&v=vevo1" },
            Api.mediaUrl(thumbnail),
            Api.mediaUrl(thumbnailHd),
        )
    }

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id); put("video_id", videoId ?: JSONObject.NULL)
        put("title", title); put("artist", displayArtist)
        put("album", album ?: JSONObject.NULL)
        put("duration_ms", durationMs ?: JSONObject.NULL)
        put("thumbnail", thumbnail ?: JSONObject.NULL)
        put("thumbnail_hd", thumbnailHd ?: JSONObject.NULL)
        put("bpm", bpm ?: JSONObject.NULL)
        put("genre", genre ?: JSONObject.NULL)
        put("reason", reason ?: JSONObject.NULL)
        put("confidence", confidence ?: JSONObject.NULL)
        put("energy", energy ?: JSONObject.NULL)
        put("camelot", camelot ?: JSONObject.NULL)
        put("musical_key", musicalKey ?: JSONObject.NULL)
        put("explicit", explicit ?: JSONObject.NULL)
        put("language", language ?: JSONObject.NULL)
        put("familiar", familiar ?: JSONObject.NULL)
        put("play_count", playCount ?: JSONObject.NULL)
        put("last_played_at", lastPlayedAt ?: JSONObject.NULL)
        put("gate", gate ?: JSONObject.NULL)
        put("genre_family", genreFamily ?: JSONObject.NULL)
    }
    companion object {
        /** External square CDNs encode the rendition in the URL;
         *  rewrite to the wanted size (capped at the 3000px
         *  master), iPhone hiResExternal. */
        fun hiResExternal(t: String, size: Int): String {
            val want = size.coerceIn(64, 3000)
            var out = t
            out = out.replace(Regex("=w\\d+-h\\d+"), "=w$want-h$want")
            out = out.replace(Regex("=s\\d+"), "=s$want")
            out = out.replace(Regex("/\\d+x\\d+bb"), "/${want}x${want}bb")
            return out
        }

        fun from(o: JSONObject): Track {
            val vid = o.optStr("video_id").ifBlank { null }
            return Track(
                id = o.optStr("id").ifBlank { vid ?: o.optStr("title") },
                videoId = vid,
                title = o.optStr("title").ifBlank { "Unknown" },
                artist = cleanArtistName(
                    o.optStr("artist").ifBlank { o.optStr("artist_name") })
                    .ifBlank { "Unknown Artist" },
                // Album metadata under any of the payload keys
                // in use; Library Albums groups liked tracks by
                // this, so a missed key empties that tab.
                album = o.optStr("album")
                    .ifBlank { o.optStr("album_name") }
                    .ifBlank { o.optStr("album_title") }
                    .ifBlank { null },
                durationMs = when {
                    o.has("duration_ms") && !o.isNull("duration_ms") -> {
                        val v = o.optLong("duration_ms")
                        // Some sources send seconds in duration_ms
                        // (187 = 3:07), but 2000 is 2s of junk, not
                        // 2000 seconds: only sub-1000 values are
                        // seconds. 15s floor (0.5.8): a tiny bogus
                        // catalogue duration (Tems ~2s) capped
                        // playback into a 0-2s loop; below-floor =
                        // unknown, never truth.
                        (if (v in 1..999) v * 1000 else v)
                            .takeIf { it >= if (LocalImports
                                .isLocal(vid)) 1_000 else 15_000 }
                    }
                    o.has("duration_s") && !o.isNull("duration_s") -> {
                        val v = o.optDouble("duration_s")
                        // Some sources send ms in duration_s.
                        (if (v > 10_000) v else v * 1000).toLong()
                            .takeIf { it >= if (LocalImports
                                .isLocal(vid)) 1_000 else 15_000 }
                    }
                    else -> null
                },
                thumbnail = o.optStr("thumbnail").ifBlank { null },
                thumbnailHd = o.optStr("thumbnail_hd").ifBlank { null },
                reason = o.optStr("reason").ifBlank { null },
                bpm = listOf("bpm", "tempo").firstNotNullOfOrNull { k ->
                    o.optDouble(k).takeIf { it in 40.0..240.0 }?.toInt()
                },
                genre = o.optStr("genre").ifBlank {
                    o.optJSONArray("genres")?.optStr(0).orEmpty()
                }.ifBlank { null },
                // Accept 0..1 or 0..100 from the server; store 0..1.
                confidence = if (o.has("confidence") && !o.isNull("confidence")) {
                    val v = o.optDouble("confidence", -1.0)
                    when {
                        v in 0.0..1.0 -> v
                        v in 1.0..100.0 -> v / 100.0
                        else -> null
                    }
                } else null,
                energy = o.optDouble("energy", -1.0).takeIf { it in 0.0..1.0 }
                    ?: o.optDouble("energy", -1.0).takeIf { it in 1.0..100.0 }?.div(100.0),
                camelot = o.optStr("camelot").ifBlank { null },
                musicalKey = o.optStr("musical_key")
                    .ifBlank { o.optStr("key") }.ifBlank { null },
                explicit = when {
                    o.has("explicit") && !o.isNull("explicit") -> o.optBoolean("explicit")
                    o.has("is_explicit") && !o.isNull("is_explicit") ->
                        o.optBoolean("is_explicit")
                    else -> null
                },
                language = o.optStr("language").ifBlank { null },
                familiar = when {
                    o.has("familiar") && !o.isNull("familiar") -> o.optBoolean("familiar")
                    o.has("is_familiar") && !o.isNull("is_familiar") ->
                        o.optBoolean("is_familiar")
                    else -> null
                },
                playCount = if (o.has("play_count") && !o.isNull("play_count"))
                    o.optInt("play_count") else null,
                lastPlayedAt = if (o.has("last_played_at") && !o.isNull("last_played_at")) {
                    val v = o.optDouble("last_played_at")
                    if (v > 10_000_000_000.0) v / 1000.0 else v
                } else null,
                gate = o.optStr("gate").ifBlank { null },
                genreFamily = o.optStr("genre_family").ifBlank { null },
                omvVideoId = o.optStr("omv_video_id").ifBlank { null },
            )
        }
    }
}

fun JSONArray?.tracks(): List<Track> {
    if (this == null) return emptyList()
    val out = ArrayList<Track>(length())
    for (i in 0 until length()) optJSONObject(i)?.let { out += Track.from(it) }
    return out.filter { it.playable }
}

data class Shelf(
    val id: String, val title: String, val subtitle: String?,
    val kind: String?, val artist: String?,
    val items: List<Track>, val artists: List<Pair<String, String?>>,
)

/** GET /trending?limit=20 {items:[{video_id,title,artist,thumbnail,
 *  duration_s,rank,delta,plays_24h,likes_24h}]}. delta = rank movement
 *  vs previous window (positive = climbed); may be null for new entries. */
data class TrendingItem(
    val track: Track, val rank: Int, val delta: Int?,
    val plays24h: Long, val likes24h: Long,
) {
    companion object {
        fun from(o: JSONObject, index: Int): TrendingItem? {
            val track = Track.from(o)
            if (!track.playable) return null
            val delta = if (o.has("delta") && !o.isNull("delta"))
                o.optInt("delta") else null
            return TrendingItem(
                track = track,
                rank = o.optInt("rank").takeIf { it > 0 } ?: (index + 1),
                delta = delta,
                plays24h = o.optLong("plays_24h").coerceAtLeast(0),
                likes24h = o.optLong("likes_24h").coerceAtLeast(0),
            )
        }
    }
}

/** One chart entry from GET /charts/home. Unlike /trending, global
 *  and country chart items may carry no video_id (external chart
 *  data): those stay unplayable here and the UI resolves them via
 *  search on tap. Cover/artist keys vary by chart source, so parse
 *  the common spellings defensively. */
data class ChartItem(
    val track: Track, val rank: Int, val delta: Int?,
    val plays24h: Long, val likes24h: Long,
) {
    companion object {
        fun from(o: JSONObject, index: Int): ChartItem? {
            var track = Track.from(o)
            if (track.title == "Unknown") {
                val name = o.optStr("name").ifBlank { o.optStr("song") }
                if (name.isNotBlank()) track = track.copy(title = name)
            }
            if (track.title == "Unknown") return null
            if (track.artist == "Unknown Artist") {
                val arr = o.optJSONArray("artists")
                val first = arr?.optJSONObject(0)?.optStr("name")
                    ?: arr?.optStr(0)
                if (!first.isNullOrBlank()) track = track.copy(artist = cleanArtistName(first))
            }
            if (track.thumbnail.isNullOrBlank() && track.thumbnailHd.isNullOrBlank()) {
                val cover = listOf("cover", "image", "artwork", "album_art",
                    "cover_url", "image_url")
                    .firstNotNullOfOrNull { o.optStr(it).ifBlank { null } }
                if (cover != null) track = track.copy(thumbnail = cover)
            }
            val delta = if (o.has("delta") && !o.isNull("delta"))
                o.optInt("delta") else null
            return ChartItem(
                track = track,
                rank = o.optInt("rank").takeIf { it > 0 } ?: (index + 1),
                delta = delta,
                plays24h = o.optLong("plays_24h").coerceAtLeast(0),
                likes24h = o.optLong("likes_24h").coerceAtLeast(0),
            )
        }
    }
}

/** One Home chart row. [key] is themis / global / country; [title]
 *  is the server title, never invented client-side when present. */
data class ChartRow(val key: String, val title: String, val items: List<ChartItem>)

data class ChartsHome(
    val country: String, val countryName: String, val rows: List<ChartRow>,
)

data class PlaylistSummary(
    val id: String, val name: String, val count: Int,
    val cover: String?, val collab: Boolean, val owner: Boolean,
    // Built-in cover preset chosen on another client (sunset/ocean/…),
    // if any. An uploaded photo arrives in [cover] instead.
    val preset: String? = null,
) {
    companion object {
        fun from(o: JSONObject) = PlaylistSummary(
            id = o.optStr("id"), name = o.optStr("name").ifBlank { "Playlist" },
            count = o.optInt("count"), cover = Api.mediaUrl(o.optStr("cover").ifBlank { null }),
            collab = o.optBoolean("collab"), owner = o.optBoolean("owner", true),
            preset = o.optStr("preset").ifBlank { null },
        )
    }
}

/** GET /smart {lists:[{key,name,sub,count,cover}]} — the smart mixes
 *  iOS shows in Library. Tap opens GET /smart/{key} {items:[tracks]}. */
data class SmartSummary(
    val key: String, val name: String, val sub: String?,
    val count: Int, val cover: String?,
) {
    companion object {
        fun from(o: JSONObject) = SmartSummary(
            key = o.optStr("key"),
            name = o.optStr("name").ifBlank { "Smart playlist" },
            sub = o.optStr("sub").ifBlank { null },
            count = o.optInt("count"),
            cover = Api.mediaUrl(o.optStr("cover").ifBlank { null }),
        )
    }
}

fun JSONArray?.smartLists(): List<SmartSummary> {
    if (this == null) return emptyList()
    val out = ArrayList<SmartSummary>(length())
    for (i in 0 until length()) optJSONObject(i)?.let { out += SmartSummary.from(it) }
    return out.filter { it.key.isNotBlank() }
}

fun JSONArray?.playlists(): List<PlaylistSummary> {
    if (this == null) return emptyList()
    val out = ArrayList<PlaylistSummary>(length())
    for (i in 0 until length()) optJSONObject(i)?.let { out += PlaylistSummary.from(it) }
    return out
}

/** /social/me. social_revealed is the server truth: inbox hidden
 *  until the user follows someone new OR receives a first incoming
 *  message. Sending/co-sign/rec never reveal. Following someone is
 *  the fallback signal for older servers. */
/** One row of a followers/following list. Artists are merged into
 *  Following server-side: type "artist" rows carry the artist name
 *  (in name/display_name, handle may be absent) and open the artist
 *  screen; type "user" rows open that user's profile. */
data class SocialPerson(
    val type: String, val handle: String, val name: String, val picture: String?,
) {
    val isArtist: Boolean get() = type == "artist"
    companion object {
        fun from(o: JSONObject): SocialPerson {
            val type = o.optStr("type").ifBlank { "user" }
            val rawName = o.optStr("display_name").ifBlank { o.optStr("name") }
            val name = if (type == "artist") cleanArtistName(rawName) else rawName
            return SocialPerson(
                type = type,
                handle = o.optStr("handle").ifBlank { name },
                name = name.ifBlank { o.optStr("handle") },
                picture = Api.mediaUrl(
                    o.optStr("picture").ifBlank { o.optStr("image") }.ifBlank { null }),
            )
        }
        fun list(arr: JSONArray?): List<SocialPerson> {
            if (arr == null) return emptyList()
            val out = ArrayList<SocialPerson>(arr.length())
            for (i in 0 until arr.length()) arr.optJSONObject(i)?.let { out += from(it) }
            return out.filter { it.handle.isNotBlank() || it.name.isNotBlank() }
                .distinctBy { it.type + ":" + it.handle.lowercase() }
        }
    }
}

data class SocialMe(
    val handle: String, val displayName: String, val picture: String?,
    val followersCount: Int, val followingCount: Int, val revealed: Boolean,
    val followersItems: List<SocialPerson> = emptyList(),
    val followingItems: List<SocialPerson> = emptyList(),
) {
    companion object {
        fun from(o: JSONObject): SocialMe {
            val following = o.optInt("following_count")
            return SocialMe(
                handle = o.optStr("handle"),
                displayName = o.optStr("display_name").ifBlank { o.optStr("handle") },
                picture = Api.mediaUrl(o.optStr("picture").ifBlank { null }),
                followersCount = o.optInt("followers_count"),
                followingCount = following,
                revealed = if (o.has("social_revealed") && !o.isNull("social_revealed"))
                    o.optBoolean("social_revealed") else following > 0,
                followersItems = SocialPerson.list(o.optJSONArray("followers_items")),
                // following_count includes followed artists; the items
                // list is the merged users+artists truth.
                followingItems = SocialPerson.list(o.optJSONArray("following_items")),
            )
        }
    }
}

/** One inbox note bubble (GET /social/notes, yours first server-side).
 *  Server sends flat {handle, display_name, picture, text, title,
 *  artist, video_id, is_self} (+ kind: a set 24h note or a live
 *  current-song note; following-visible is decided server-side, the
 *  client never filters by kind or mutuals). Same field names the
 *  iPhone client decodes. A note can carry a song, text, or both —
 *  the tray must show whichever real content arrived, never a blank
 *  bubble with only a music glyph. */
data class FriendNote(
    val handle: String, val displayName: String, val picture: String?,
    val text: String, val title: String, val artist: String,
    val videoId: String, val isSelf: Boolean,
    val thumbnail: String? = null,
    val kind: String = "",
    // Bundle190 chosen clip (max 30s) + note likes. 0 = old
    // whole-song note (hook/full preview as before).
    val clipStartMs: Long = 0L,
    val clipDurationMs: Long = 0L,
    val likeCount: Int = 0,
    val likedByMe: Boolean = false,
) {
    val isSong: Boolean get() = title.isNotBlank() || videoId.isNotBlank()
    /** Real note text; legacy glyph-only placeholders are no text. */
    val noteText: String get() =
        text.trim().takeIf { it !in setOf("", "\u266a", "\ud83c\udfb5") } ?: ""
    /** Anything readable for the bubble (song title and/or text). */
    val hasContent: Boolean get() = title.isNotBlank() || noteText.isNotBlank()
    /** Bubble headline: song title, else the note text itself. */
    val bubbleTitle: String get() =
        title.ifBlank { noteText }.ifBlank { "Song" }
    /** Bubble second line: artist, else text riding with a song. */
    val bubbleSub: String get() =
        artist.ifBlank { if (title.isNotBlank()) noteText else "" }
    val bubble: String get() =
        if (title.isNotBlank() && artist.isNotBlank()) "$title \u00b7 $artist"
        else bubbleTitle
    companion object {
        /** First non-blank string among [keys] on [o] then [nested]. */
        private fun str(o: JSONObject?, nested: JSONObject?,
                        vararg keys: String): String {
            for (src in listOf(o, nested)) {
                if (src == null) continue
                for (k in keys) {
                    val v = src.opt(k)
                    if (v is String && v.isNotBlank()) return v
                }
            }
            return ""
        }
        fun from(o: JSONObject): FriendNote {
            // Flat fields are the contract; a nested song/track object
            // or song_* aliases are read defensively (same pattern as
            // ChatMessage) so a live-note payload shape change can
            // never blank the bubble again.
            val song = o.optJSONObject("song") ?: o.optJSONObject("track")
            // "id" only inside a nested song: a flat note id is not a video.
            val videoId = str(o, null, "video_id", "videoId")
                .ifBlank { str(song, null, "video_id", "videoId", "id") }
            return FriendNote(
                handle = o.optStr("handle"),
                displayName = o.optStr("display_name")
                    .ifBlank { o.optStr("handle") },
                picture = Api.mediaUrl(o.optStr("picture").ifBlank { null }),
                text = str(o, null, "text", "note"),
                title = str(o, song, "title", "song_title"),
                artist = cleanArtistName(
                    str(o, song, "artist", "song_artist")),
                videoId = videoId,
                isSelf = o.optBoolean("is_self"),
                // Server notes carry no cover; derive it from the video.
                thumbnail = Api.mediaUrl(
                    str(o, song, "thumbnail", "cover").ifBlank { null })
                    ?: videoId.takeIf { it.isNotBlank() }
                        ?.let { "$BASE/artwork?video_id=$it&size=240" },
                kind = o.optStr("kind"),
                clipStartMs = o.optLong("clip_start_ms")
                    .coerceAtLeast(0L),
                clipDurationMs = o.optLong("clip_duration_ms")
                    .let { if (it <= 0L) 0L
                           else it.coerceIn(3_000L, 30_000L) },
                likeCount = o.optInt("like_count").coerceAtLeast(0),
                likedByMe = o.optBoolean("liked_by_me"),
            )
        }
    }
}

/** One like on MY current note (GET /social/note-likes,
 *  bundle190) — bell diff source, newest first server-side. */
data class NoteLike(
    val handle: String, val displayName: String,
    val picture: String?, val at: String,
    val title: String, val artist: String, val videoId: String,
) {
    /** Stable diff key: one row per liker per note song. */
    val key: String get() = handle.lowercase() + "|" + videoId
    companion object {
        fun from(o: JSONObject) = NoteLike(
            handle = o.optStr("handle"),
            displayName = o.optStr("display_name")
                .ifBlank { o.optStr("handle") },
            picture = Api.mediaUrl(
                o.optStr("picture").ifBlank { null }),
            at = o.optStr("at"),
            title = o.optStr("title"),
            artist = cleanArtistName(o.optStr("artist")),
            videoId = o.optStr("video_id"),
        )
    }
}

/**
 * One chat message. Server truth today is {from, text, ts} (+ directed
 * sends carry "to"); reply/song/display fields are parsed defensively
 * under every plausible key so the thread UI lights up the moment the
 * server sends them, and stays correct until then.
 */
data class ChatMessage(
    val from: String, val text: String, val ts: String,
    val to: String = "",
    val displayName: String = "", val picture: String? = null,
    val replyToText: String = "", val replyToFrom: String = "",
    val replyToDisplayName: String = "",
    val songTitle: String = "", val songArtist: String = "",
    val songVideoId: String = "", val songThumbnail: String? = null,
    // Server message id when sent (report message_id); "" = unknown.
    val serverId: String = "",
) {
    val isSong: Boolean get() = songTitle.isNotBlank() || songVideoId.isNotBlank()
    companion object {
        /** First non-blank string value among [keys] (objects/arrays
         *  under a key are ignored, never stringified). */
        private fun str(o: JSONObject?, vararg keys: String): String {
            if (o == null) return ""
            for (k in keys) {
                val v = o.opt(k)
                if (v is String && v.isNotBlank()) return v
            }
            return ""
        }
        fun from(o: JSONObject): ChatMessage {
            val song = o.optJSONObject("song") ?: o.optJSONObject("track")
            val reply = o.optJSONObject("reply_to") ?: o.optJSONObject("reply")
                ?: o.optJSONObject("quoted")
            val videoId = str(song, "video_id", "videoId", "id")
                .ifBlank { str(o, "song_video_id", "track_video_id", "video_id") }
            return ChatMessage(
                from = str(o, "from", "from_handle", "sender_handle", "sender"),
                text = str(o, "text", "body", "message"),
                ts = str(o, "ts", "created_at", "timestamp", "time"),
                to = str(o, "to", "to_handle", "recipient", "recipient_handle"),
                displayName = str(o, "display_name", "from_display_name",
                    "sender_display_name"),
                picture = Api.mediaUrl(str(o, "picture", "from_picture",
                    "sender_picture", "avatar").ifBlank { null }),
                replyToText = str(reply, "text", "body")
                    .ifBlank { str(o, "reply_to_text", "reply_text", "quoted_text") },
                replyToFrom = str(reply, "from", "handle", "from_handle")
                    .ifBlank { str(o, "reply_to_from", "reply_from", "quoted_from") },
                replyToDisplayName = str(reply, "display_name", "name")
                    .ifBlank { str(o, "reply_to_display_name",
                        "reply_display_name") },
                songTitle = str(song, "title", "name")
                    .ifBlank { str(o, "song_title", "track_title") }
                    .ifBlank { if (videoId.isNotBlank()) str(o, "title") else "" },
                songArtist = cleanArtistName(str(song, "artist")
                    .ifBlank { str(o, "song_artist", "track_artist") }
                    .ifBlank { if (videoId.isNotBlank()) str(o, "artist") else "" }),
                songVideoId = videoId,
                serverId = str(o, "message_id", "id"),
                songThumbnail = Api.mediaUrl(
                    str(song, "thumbnail", "thumbnail_hd", "cover", "artwork")
                        .ifBlank { str(o, "song_thumbnail", "track_thumbnail",
                            "thumbnail", "cover") }
                        .ifBlank { null }),
            )
        }
    }
}

/** GET /social/unread {unread, by_sender, latest}. Parsed defensively:
 *  by_sender may be a {handle: count} object or [{handle,count}] list,
 *  latest an object {from,text,ts}, a bare string, or null. */
data class UnreadInfo(
    val unread: Int,
    val bySender: Map<String, Int>,
    val latestFrom: String?,
    val latestText: String?,
) {
    companion object {
        fun from(o: JSONObject): UnreadInfo {
            val by = linkedMapOf<String, Int>()
            o.optJSONObject("by_sender")?.let { m ->
                val keys = m.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    val v = m.optInt(k)
                    if (k.isNotBlank() && v > 0) by[k] = v
                }
            }
            o.optJSONArray("by_sender")?.let { a ->
                for (i in 0 until a.length()) {
                    val e = a.optJSONObject(i) ?: continue
                    val k = e.optStr("handle").ifBlank { e.optStr("from") }
                    val v = e.optInt("count").takeIf { it > 0 } ?: e.optInt("unread")
                    if (k.isNotBlank() && v > 0) by[k] = v
                }
            }
            val latest = o.optJSONObject("latest")
            return UnreadInfo(
                unread = o.optInt("unread").coerceAtLeast(0),
                bySender = by,
                latestFrom = latest?.optStr("from")?.ifBlank { null }
                    ?: latest?.optStr("handle")?.ifBlank { null },
                latestText = latest?.optStr("text")?.ifBlank { null }
                    ?: o.optStr("latest").ifBlank { null },
            )
        }
    }
}

/** One shared song (GET /social/recs row). */
data class RecItem(
    val id: String, val fromName: String, val toName: String,
    val note: String, val state: String, val track: Track,
)

/** Cookie jar persisted in SharedPreferences so the session survives
 *  process death and reboot. This is THE client: API calls and
 *  ExoPlayer (via OkHttpDataSource.Factory) share it, so the session
 *  cookie reaches /audio. */
class PersistentCookieJar(private val prefs: SharedPreferences) : CookieJar {
    private val cookies = mutableListOf<Cookie>()

    init { load(); mirrorSession() }

    // Bundle185 session migration: the session cookie was issued
    // host-only for themis.dkit.name.ng, so a bare BASE swap would
    // send no cookie to playthemis.xyz and silently log the user
    // out. The token itself is host-agnostic (same server), so the
    // jar mirrors themis_session onto BOTH hosts: whichever host
    // issued or refreshed it, the other host carries the same
    // value and expiry. No re-login, no token change.
    @Synchronized
    private fun mirrorSession(preferHost: String? = null) {
        // Source of truth: the host that just set the cookie, else
        // the copy with the latest expiry. Never let a stale
        // fallback copy overwrite a fresh primary refresh.
        val live = cookies.filter {
            it.name == "themis_session" && it.value.isNotBlank() &&
                it.expiresAt > System.currentTimeMillis() }
        val src = live.firstOrNull { it.domain == preferHost }
            ?: live.maxByOrNull { it.expiresAt } ?: return
        var changed = false
        for (host in listOf(PRIMARY_HOST, FALLBACK_HOST)) {
            val existing = cookies.firstOrNull {
                it.name == "themis_session" && it.domain == host }
            if (existing?.value != src.value) {
                cookies.removeAll {
                    it.name == "themis_session" && it.domain == host }
                cookies += Cookie.Builder()
                    .name("themis_session").value(src.value)
                    .hostOnlyDomain(host).path("/")
                    .expiresAt(src.expiresAt)
                    .secure().httpOnly().build()
                changed = true
            }
        }
        if (changed) persist()
    }

    @Synchronized
    private fun load() {
        cookies.clear()
        val raw = prefs.getString("cookies", null) ?: return
        runCatching {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val b = Cookie.Builder()
                    .name(o.getString("name")).value(o.getString("value"))
                    .path(o.optStr("path", "/"))
                    .expiresAt(o.optLong("expires", Long.MAX_VALUE))
                if (o.optBoolean("hostOnly")) b.hostOnlyDomain(o.getString("domain"))
                else b.domain(o.getString("domain"))
                if (o.optBoolean("secure")) b.secure()
                if (o.optBoolean("httpOnly")) b.httpOnly()
                val c = b.build()
                if (c.expiresAt > System.currentTimeMillis()) cookies += c
            }
        }
    }

    @Synchronized
    private fun persist() {
        val arr = JSONArray()
        for (c in cookies) {
            arr.put(JSONObject().apply {
                put("name", c.name); put("value", c.value); put("domain", c.domain)
                put("path", c.path); put("expires", c.expiresAt)
                put("secure", c.secure); put("httpOnly", c.httpOnly)
                put("hostOnly", c.hostOnly)
            })
        }
        prefs.edit().putString("cookies", arr.toString()).apply()
    }

    @Synchronized
    override fun saveFromResponse(url: HttpUrl, newCookies: List<Cookie>) {
        for (c in newCookies) {
            cookies.removeAll { it.name == c.name && it.domain == c.domain && it.path == c.path }
            if (c.expiresAt > System.currentTimeMillis()) cookies += c
        }
        // A session refresh (or logout expiry) on one host must
        // reach the other, or the fallback would resurrect a
        // stale token. Expired session = drop both copies.
        val session = newCookies.firstOrNull { it.name == "themis_session" }
        if (session != null &&
            session.expiresAt <= System.currentTimeMillis()) {
            cookies.removeAll { it.name == "themis_session" }
            persist()
        } else {
            persist(); mirrorSession(url.host)
        }
    }

    @Synchronized
    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val now = System.currentTimeMillis()
        val live = cookies.filter { it.expiresAt > now }
        if (live.size != cookies.size) { cookies.clear(); cookies += live; persist() }
        return live.filter { it.matches(url) }
    }

    @Synchronized
    fun sessionToken(): String? =
        cookies.firstOrNull { it.name == "themis_session" && it.value.isNotBlank() }
            ?.value?.trim('"')

    @Synchronized
    fun adoptToken(token: String) {
        cookies.removeAll { it.name == "themis_session" }
        // Both hosts from the start (bundle185): Google/native
        // sign-in lands on the primary, fallback stays signed in.
        for (host in listOf(PRIMARY_HOST, FALLBACK_HOST)) {
            cookies += Cookie.Builder()
                .name("themis_session").value(token.trim('"'))
                .hostOnlyDomain(host).path("/")
                .expiresAt(System.currentTimeMillis() + 30L * 24 * 3600 * 1000)
                .secure().httpOnly().build()
        }
        persist()
    }

    @Synchronized
    fun clear() { cookies.clear(); persist() }
}

data class SongBubble(
    val handle: String, val displayName: String, val picture: String?,
    val kind: String, val text: String,
)

/** Concurrent calls with the same key share one execution and
 *  one result; the entry clears on completion (success or
 *  failure), so the next call fetches fresh. Pure logic, unit
 *  tested; Api.get is the production user. */
internal class InflightDedupe<T> {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val inflight = HashMap<String, Deferred<T>>()

    suspend fun run(key: String, block: suspend () -> T): T {
        val deferred = synchronized(inflight) {
            inflight[key] ?: scope.async {
                try {
                    block()
                } finally {
                    synchronized(inflight) { inflight.remove(key) }
                }
            }.also { inflight[key] = it }
        }
        return deferred.await()
    }
}

object Api {
    private lateinit var jar: PersistentCookieJar
    lateinit var prefs: SharedPreferences
        private set
    lateinit var client: OkHttpClient
        private set

    /** Flips true on any 401 so the UI can route back to login. */
    val sessionExpired = MutableStateFlow(false)

    /** Audio quality tier, persisted: "high" (itag 140 AAC
     *  ~128 kbps), "balanced" (itag 250 Opus ~70 kbps), "low"
     *  Data saver (itag 139 AAC ~48 kbps). Read live at every
     *  track resolve, so a change applies from the next song. */
    var quality: String
        get() = prefs.getString("quality", "high") ?: "high"
        set(v) { prefs.edit().putString("quality", v).apply() }

    var animatedArt: Boolean
        get() = prefs.getBoolean("animatedArt", true)
        set(v) { prefs.edit().putBoolean("animatedArt", v).apply() }

    /** Opt-in full-screen lock art (default OFF): set each track's
     *  cover as the LOCK wallpaper. Android/Xiaomi cap the media
     *  card itself (no app API for iOS-style full-screen animated
     *  lock art), so this is the only legit full-screen route and
     *  it replaces the user's lock wallpaper -- never default. */
    var lockArtWallpaper: Boolean
        get() = prefs.getBoolean("lockArtWallpaper", false)
        set(v) { prefs.edit().putBoolean("lockArtWallpaper", v).apply() }

    /** Muted low-res video over the Discover cover (0.5.3). */
    var discoverVideo: Boolean
        get() = prefs.getBoolean("discoverVideo", true)
        set(v) { prefs.edit().putBoolean("discoverVideo", v).apply() }

    /** Sing vocal level (Settings, moved off the player 2026-12-16):
     *  1 = original vocals, lower = pulled down. */
    var singVocalLevel: Float
        get() = prefs.getFloat("singVocalLevel", 1f)
        set(v) { prefs.edit().putFloat("singVocalLevel", v).apply() }

    /** AutoMix: default ON when unset (bundle191, iOS parity);
     *  an explicit choice always wins. No crossfade setting
     *  gates it on Android (that was the iOS silent-kill). */
    var autoMixOn: Boolean
        get() = prefs.getBoolean("autoMixOn", true)
        set(v) { prefs.edit().putBoolean("autoMixOn", v).apply() }

    /** FlowMix (queue refill): default ON when unset
     *  (bundle191); explicit choice wins. */
    var flowMixOn: Boolean
        get() = prefs.getBoolean("flowMixOn", true)
        set(v) { prefs.edit().putBoolean("flowMixOn", v).apply() }

    /** DJ talk amount (Settings): "normal" = commentary before
     *  every mini-set, "less" = every second set (1, 3, 5...),
     *  "off" = DJ never talks. Default normal. */
    var djTalkMode: String
        get() = prefs.getString("djTalkMode", "normal") ?: "normal"
        set(v) { prefs.edit().putString("djTalkMode", v).apply() }

    fun init(context: Context) {
        if (::client.isInitialized) return
        prefs = context.getSharedPreferences("themis", Context.MODE_PRIVATE)
        jar = PersistentCookieJar(context.getSharedPreferences("themis_cookies", Context.MODE_PRIVATE))
        client = OkHttpClient.Builder()
            .cookieJar(jar)
            .connectTimeout(20, TimeUnit.SECONDS)
            .readTimeout(90, TimeUnit.SECONDS)
            .writeTimeout(30, TimeUnit.SECONDS)
            .retryOnConnectionFailure(true)
            .build()
        // No media-token prefetch here: audio/token only serves
        // animated art in the player, and boot already fires
        // enough requests. motionArtUrl() prefetches on demand
        // and falls back to the session token until it lands.
    }

    fun hasSession() = jar.sessionToken() != null

    /** Current session token, for saving this account (multi-account). */
    fun currentToken(): String? = jar.sessionToken()

    /** Server-measured per-track gain (iPhone loudness): factor to
     *  multiply volume by so masters match. Null when not measured. */
    suspend fun loudnessFactor(videoId: String): Double? {
        val o = runCatching {
            get("loudness", mapOf("video_id" to videoId))
        }.getOrNull() ?: return null
        if (!o.optBoolean("ready")) return null
        val f = o.optDouble("factor", Double.NaN)
        return if (f.isFinite() && f > 0) f else null
    }
    fun adoptToken(token: String) { jar.adoptToken(token); sessionExpired.value = false; mediaToken = null }
    fun clearSession() {
        jar.clear(); trendingCache = emptyList(); trendingCacheAt = 0
        chartsCache = null; chartsCacheAt = 0
        val ed = prefs.edit()
        prefs.all.keys.filter { it.startsWith("homeCache_") }
            .forEach { ed.remove(it) }
        ed.apply()
    }
    fun onUnauthorized() { sessionExpired.value = true }

    fun mediaUrl(path: String?): String? {
        if (path.isNullOrBlank() ||
            path.trim().equals("null", true) ||
            path.trim().equals("undefined", true) ||
            path.startsWith("preset:")) return null
        // Imported local cover art lives on this phone only.
        if (path.startsWith("file://")) return path
        // Any raw YouTube thumbnail (playlist/artist covers included)
        // goes through the square-trimming /artwork endpoint.
        Regex("""i\.ytimg\.com/vi/([A-Za-z0-9_-]{6,64})/""").find(path)?.let {
            return "$BASE/artwork?video_id=${it.groupValues[1]}&size=640"
        }
        return if (path.startsWith("http://") || path.startsWith("https://")) path
        else BASE + if (path.startsWith("/")) path else "/$path"
    }

    /** What ExoPlayer loads. kind=m4a (AAC) like iOS; the session token
     *  rides as ?t= AND the cookie jar sends the cookie — either alone
     *  authenticates, both together survive a jar/domain hiccup.
     *  Balanced proxy fallback: the server has no "balanced" tier, but
     *  kind=opus&quality=low is its Opus-capped-<=96 rendition (itag
     *  250, ~70 kbps) -- exactly the Balanced stream, no server change.
     *  (On-device resolve is the primary path and picks itag 250
     *  directly; this URL is only the fallback/download proxy.) */
    fun audioUrl(videoId: String): String {
        val t = jar.sessionToken()
        val kindQ = if (quality == "balanced") "opus&quality=low"
            else "m4a&quality=$quality"
        val sb = StringBuilder("$BASE/audio?video_id=${enc(videoId)}&kind=$kindQ")
        if (t != null) sb.append("&t=").append(enc(t))
        return sb.toString()
    }

    // Scoped 15-min media token (GET /audio/token), prefetched so the
    // synchronous motionArtUrl can append it: VideoView sends no cookies,
    // which was the Android animated-art 401. Falls back to the session
    // token (server transition) until the first prefetch lands.
    @Volatile private var mediaToken: String? = null
    @Volatile private var mediaTokenExp: Long = 0

    fun prefetchMediaToken() {
        if (!::client.isInitialized || jar.sessionToken() == null) return
        if (mediaToken != null && System.currentTimeMillis() < mediaTokenExp - 60_000) return
        Thread {
            runCatching {
                val req = Request.Builder().url("$BASE/audio/token").build()
                client.newCall(req).execute().use { resp ->
                    if (resp.isSuccessful) {
                        val o = JSONObject(resp.body?.string() ?: "{}")
                        val tok = o.optStr("token")
                        if (tok.isNotBlank()) {
                            mediaToken = tok
                            mediaTokenExp = System.currentTimeMillis() +
                                o.optLong("expires_in", 900) * 1000
                        }
                    }
                }
            }
        }.apply { isDaemon = true }.start()
    }

    /** Square (1:1) animated art for the square player stage, token
     *  in query. iOS parity: MotionCache picks payload.square in-app;
     *  the tall 3:4 asset is only for the iOS lock-screen keys
     *  (MPNowPlaying 3x4), which Android has no equivalent of.
     *  Asking for tall here put a portrait 810x1080 video in a square
     *  box (Gratitude/Asake, 2026-12-21). Server falls back to tall
     *  only when a release has no square asset; the player layer
     *  centre-crops that case. Static cover stays underneath. */
    fun motionArtUrl(track: Track): String {
        prefetchMediaToken()
        val t = mediaToken?.takeIf { System.currentTimeMillis() < mediaTokenExp }
            ?: jar.sessionToken()
        val sb = StringBuilder(
            "$BASE/motion-art.mp4?variant=square&artist=${enc(track.displayArtist)}" +
                "&album=${enc(track.album ?: "")}&title=${enc(track.title)}")
        if (t != null) sb.append("&t=").append(enc(t))
        return sb.toString()
    }

    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")

    private fun url(path: String, query: Map<String, String> = emptyMap(),
                    base: String = BASE): String {
        if (query.isEmpty()) return "$base/$path"
        return "$base/$path?" + query.entries.joinToString("&") { "${enc(it.key)}=${enc(it.value)}" }
    }

    // Bundle185 host fallback: primary playthemis.xyz first; on a
    // network failure or gateway 502-504, retry the same request
    // once on themis.dkit.name.ng. Writes (post/patch) only fall
    // back on gateway codes, never on IOException, so a request
    // that may already have reached the server is not replayed.
    // A 401 from the primary is real (session mirrored to both
    // hosts) and never falls back.
    private fun execute(build: (String) -> Request, path: String,
                        write: Boolean): JSONObject {
        try {
            return client.newCall(build(BASE)).execute()
                .use { parse(it, path) }
        } catch (e: ApiException) {
            if (e.decode || e.code !in 502..504) throw e
            return client.newCall(build(FALLBACK_BASE)).execute()
                .use { parse(it, path) }
        } catch (e: IOException) {
            if (write) throw e
            return client.newCall(build(FALLBACK_BASE)).execute()
                .use { parse(it, path) }
        }
    }

    private fun parse(resp: Response, path: String): JSONObject {
        val text = resp.body?.string() ?: ""
        if (!resp.isSuccessful) {
            // Only app 4xx detail is user-facing. A 5xx detail is
            // Cloudflare/origin internals ("The origin web server
            // returned an invalid or incomplete response...") --
            // never show that raw (2026-12-21 Android Home).
            val detail = if (resp.code < 500) {
                runCatching { JSONObject(text).optStr("detail") }.getOrNull()
                    ?.takeIf { it.isNotBlank() && it.length < 200 }
            } else null
            if (resp.code == 401 && !path.startsWith("auth/")) sessionExpired.value = true
            throw ApiException(resp.code, detail ?: if (resp.code >= 500)
                "Server hiccup — try again in a moment."
            else "Server returned ${resp.code}")
        }
        if (text.isBlank()) return JSONObject()
        return runCatching { JSONObject(text) }.getOrElse {
            // A few endpoints answer a bare array; wrap it.
            runCatching { JSONObject().put("items", JSONArray(text)) }
                .getOrElse { throw ApiException(resp.code, "Bad payload from $path", decode = true) }
        }
    }

    // In-flight GET dedupe: boot alone asked for social/unread
    // three times, social/me twice and charts/home twice, all
    // concurrently, each a real request on a slow network.
    // Concurrent identical GETs now share one call and one
    // result. Keyed by session token too, so an account switch
    // can never join the previous account's in-flight request.
    // Only in-flight sharing, no TTL cache: the next poll tick
    // still fetches fresh. Callers must not mutate the result.
    private val inflightGets = InflightDedupe<JSONObject>()

    suspend fun get(path: String, query: Map<String, String> = emptyMap()): JSONObject {
        val key = (jar.sessionToken()?.hashCode() ?: 0).toString() + "|" +
            path + "?" + query.entries.sortedBy { it.key }
                .joinToString("&") { "${it.key}=${it.value}" }
        return inflightGets.run(key) { getOnce(path, query) }
    }

    private suspend fun getOnce(path: String, query: Map<String, String>): JSONObject =
        withContext(Dispatchers.IO) {
            fun once(): JSONObject = execute({ base ->
                Request.Builder().url(url(path, query, base))
                    .header("Accept", "application/json").build()
            }, path, write = false)
            try {
                once()
            } catch (e: ApiException) {
                // One retry rides out a server restart window
                // (deploy = ~45s origin gap) instead of erroring.
                // Never retry a decode error (0.5.23): the payload
                // shape will not change 2s later. (Bad payloads
                // already carried code 200, outside 502..504; the
                // explicit flag keeps that guarantee if codes move.)
                if (e.decode || e.code !in 502..504) throw e
                Thread.sleep(2_000)
                once()
            }
        }

    suspend fun post(path: String, body: JSONObject = JSONObject(),
                     timeoutMs: Long = 0L): JSONObject =
        withContext(Dispatchers.IO) {
            if (timeoutMs <= 0L) {
                execute({ base ->
                    Request.Builder().url(url(path, base = base))
                        .header("Accept", "application/json")
                        .post(body.toString().toRequestBody("application/json".toMediaType())).build()
                }, path, write = true)
            } else {
                // Bounded call (artist playlist, bundle191): a
                // server flap must fail at 20s, not spin to the
                // 90s read timeout. No host fallback replay: the
                // write may already have landed.
                val bounded = client.newBuilder()
                    .callTimeout(timeoutMs, TimeUnit.MILLISECONDS)
                    .build()
                bounded.newCall(Request.Builder().url(url(path))
                    .header("Accept", "application/json")
                    .post(body.toString().toRequestBody("application/json".toMediaType()))
                    .build()).execute().use { parse(it, path) }
            }
        }

    /** Artist playlist (Rema case, bundle191): one bounded
     *  server call instead of 50 sequential track posts. */
    suspend fun playlistFromArtist(artist: String): JSONObject =
        post("playlists/from-artist",
            JSONObject().put("artist", artist).put("limit", 20), timeoutMs = 20_000L)

    suspend fun patch(path: String, body: JSONObject): JSONObject =
        withContext(Dispatchers.IO) {
            execute({ base ->
                Request.Builder().url(url(path, base = base))
                    .header("Accept", "application/json")
                    .patch(body.toString().toRequestBody("application/json".toMediaType())).build()
            }, path, write = true)
        }

    /** Legacy username/password form (POST /login). Sets the session
     *  cookie on a 303; do not follow the redirect, the jar keeps it. */
    suspend fun legacyLogin(username: String, password: String): Boolean =
        withContext(Dispatchers.IO) {
            val noFollow = client.newBuilder()
                .followRedirects(false).followSslRedirects(false).build()
            fun attempt(base: String): Boolean {
                val form = FormBody.Builder()
                    .add("username", username).add("password", password).build()
                val req = Request.Builder().url("$base/login").post(form).build()
                return noFollow.newCall(req).execute().use { resp ->
                    resp.code in 300..399 && hasSession()
                }
            }
            // Primary first, dkit fallback only when the primary
            // cannot be reached at all (bundle185).
            runCatching { attempt(BASE) }
                .getOrElse { attempt(FALLBACK_BASE) }
        }

    /** Resolve-only warm for the next track (iOS prepare()). Fire and forget. */
    /** Awaited resolve warm: true when the server accepted the
     *  prepare (stream resolvable), false on error/timeout. Discover
     *  Play uses this so a tap visibly resolves before playing. */
    suspend fun prepareAwait(videoId: String): Boolean {
        // Local imports never touch the server.
        if (LocalImports.isLocal(videoId)) return true
        return kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching {
                val req = Request.Builder()
                    .url("$BASE/audio/prepare?video_id=${enc(videoId)}&kind=m4a")
                    .build()
                client.newCall(req).execute().use { it.isSuccessful }
            }.getOrDefault(false)
        }
    }

    fun prepare(videoId: String) {
        if (LocalImports.isLocal(videoId)) return
        val req = Request.Builder()
            .url("$BASE/audio/prepare?video_id=${enc(videoId)}&kind=m4a").build()
        client.newCall(req).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {}
            override fun onResponse(call: Call, response: Response) { response.close() }
        })
    }

    /** Download warm (iOS prepare(download: true)): download=1 makes
     *  the server fetch the audio to its own disk in parallel, so the
     *  phone's GET is served from a finished file instead of waiting
     *  behind a cold resolve -- the cold GET is what answered 502 /
     *  non-audio and failed the download on the first try. Fire and
     *  forget; the download itself is the proof. */
    fun prepareDownload(videoId: String) {
        if (LocalImports.isLocal(videoId)) return
        val req = Request.Builder()
            .url("$BASE/audio/prepare?video_id=${enc(videoId)}" +
                "&kind=m4a&download=1").build()
        client.newCall(req).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {}
            override fun onResponse(call: Call, response: Response) { response.close() }
        })
    }

    fun event(track: Track, type: String, msPlayed: Long,
              source: String? = null) {
        val vid = track.videoId ?: return
        // Local listening is not catalogue taste; never report it.
        if (LocalImports.isLocal(vid)) return
        // Bundle198 private session: listening is not recorded.
        if (::prefs.isInitialized &&
            prefs.getBoolean("private_session", false)) return
        val body = JSONObject().apply {
            put("track_id", track.id); put("video_id", vid)
            put("event_type", type); put("ms_played", msPlayed)
            put("title", track.title); put("artist", track.displayArtist)
            // Catalogue duration only; stream length is never reported.
            put("duration_ms", track.durationMs ?: 0)
            // A user skip is an explicit NEGATIVE signal, a full
            // listen positive. Tag it so the server model cannot
            // read a skip as neutral engagement.
            val meta = JSONObject()
            when (type) {
                "skip" -> { meta.put("signal", "negative"); meta.put("weight", -1) }
                "full_listen" -> { meta.put("signal", "positive"); meta.put("weight", 1) }
                "like" -> { meta.put("signal", "positive"); meta.put("weight", 1) }
            }
            if (source != null) meta.put("advance_source", source)
            if (meta.length() > 0) put("metadata", meta)
        }
        val req = Request.Builder().url("$BASE/events")
            .post(body.toString().toRequestBody("application/json".toMediaType())).build()
        client.newCall(req).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {}
            override fun onResponse(call: Call, response: Response) { response.close() }
        })
    }

    // ---- Typed calls used across the UI ----

    /** Native Google sign-in: Credential Manager ID token -> server
     *  verifies it (audience = web client) and returns a session token. */
    suspend fun googleNative(idToken: String): JSONObject {
        val r = post("auth/google/native", JSONObject().put("id_token", idToken))
        val t = r.optStr("token")
        if (t.isBlank()) throw ApiException(401, "Google sign-in did not finish. Try again.")
        adoptToken(t)
        return r
    }

    suspend fun me(): JSONObject = get("me")

    /** Home failsoft: last good /personal/home JSON kept on disk;
     *  a server flap (restart window, Cloudflare 502) serves the
     *  cached shelves instead of an error wall. */
    suspend fun home(userId: String): List<Shelf> {
        val key = "homeCache_$userId"
        return try {
            val o = get("personal/home", mapOf("user_id" to userId, "k" to "20"))
            if (o.optJSONArray("shelves")?.length()?.let { it > 0 } == true) {
                prefs.edit().putString(key, o.toString()).apply()
            }
            parseShelves(o.optJSONArray("shelves"))
        } catch (e: Exception) {
            val cached = prefs.getString(key, null)
                ?.let { runCatching { JSONObject(it) }.getOrNull() }
            val shelves = cached?.let { parseShelves(it.optJSONArray("shelves")) }
            if (!shelves.isNullOrEmpty()) shelves else throw e
        }
    }

    suspend fun homeMore(userId: String, offset: Int): Pair<List<Shelf>, Boolean> {
        val o = get("personal/home/more",
            mapOf("user_id" to userId, "offset" to offset.toString(), "k" to "3"))
        return parseShelves(o.optJSONArray("shelves")) to o.optBoolean("has_more")
    }

    private fun parseShelves(arr: JSONArray?): List<Shelf> {
        if (arr == null) return emptyList()
        val out = mutableListOf<Shelf>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val artists = mutableListOf<Pair<String, String?>>()
            o.optJSONArray("artists")?.let { a ->
                for (j in 0 until a.length()) {
                    val ao = a.optJSONObject(j) ?: continue
                    val name = cleanArtistName(ao.optStr("name"))
                    if (name.isNotBlank()) artists += name to ao.optStr("video_id").ifBlank { null }
                }
            }
            val items = o.optJSONArray("items").tracks()
            if (items.isEmpty() && artists.isEmpty()) continue
            out += Shelf(
                id = o.optStr("id").ifBlank { "shelf$i" },
                title = o.optStr("title"),
                subtitle = o.optStr("subtitle").ifBlank { null },
                kind = o.optStr("kind").ifBlank { null },
                artist = cleanArtistName(o.optStr("artist")).ifBlank { null },
                items = items, artists = artists,
            )
        }
        return out
    }

    // Trending is shared by Home (row) and Discover (rank badge);
    // a short in-memory cache keeps both on the same chart with one
    // request. Failures are the caller's to swallow (row/badge hide).
    @Volatile private var trendingCache: List<TrendingItem> = emptyList()
    @Volatile private var trendingCacheAt: Long = 0

    suspend fun trending(limit: Int = 20): List<TrendingItem> {
        val now = System.currentTimeMillis()
        if (trendingCache.isNotEmpty() && now - trendingCacheAt < 60_000) {
            return trendingCache
        }
        val arr = get("trending", mapOf("limit" to limit.toString()))
            .optJSONArray("items") ?: return emptyList()
        val out = ArrayList<TrendingItem>(arr.length())
        for (i in 0 until arr.length()) {
            arr.optJSONObject(i)?.let { TrendingItem.from(it, i)?.let(out::add) }
        }
        // Bundle195: dedupe Trending duplicates (same video
        // charting twice) -- first/best rank wins.
        val sorted = out.sortedBy { it.rank }
            .distinctBy { it.track.videoId ?: it.track.id }
        if (sorted.isNotEmpty()) { trendingCache = sorted; trendingCacheAt = now }
        return sorted
    }

    // Home charts: GET /charts/home?limit=20 ->
    // {country, country_name, themis:{title,items}, global:{title,items},
    //  country_chart:{title,items}}. Row order is fixed: THEMIS chart,
    // global chart, country chart. Empty rows are dropped here so the
    // UI simply renders what it gets. 60s cache like trending; a
    // country override change invalidates it.
    @Volatile private var chartsCache: ChartsHome? = null
    @Volatile private var chartsCacheAt: Long = 0

    suspend fun chartsHome(limit: Int = 20): ChartsHome {
        val now = System.currentTimeMillis()
        chartsCache?.let {
            if (now - chartsCacheAt < 60_000) return it
        }
        val o = try {
            get("charts/home", mapOf("limit" to limit.toString()))
        } catch (e: Exception) {
            // Stale charts beat missing rows during a server flap.
            chartsCache?.let { return it }
            throw e
        }
        val country = o.optStr("country")
        val countryName = o.optStr("country_name").ifBlank { country }
        fun row(key: String, field: String, fallbackTitle: String): ChartRow? {
            val section = o.optJSONObject(field) ?: return null
            val arr = section.optJSONArray("items") ?: return null
            val items = ArrayList<ChartItem>(arr.length())
            for (i in 0 until arr.length()) {
                arr.optJSONObject(i)?.let { ChartItem.from(it, i)?.let(items::add) }
            }
            if (items.isEmpty()) return null
            return ChartRow(
                key = key,
                title = section.optStr("title").ifBlank { fallbackTitle },
                // Bundle196: duplicate uploads have different
                // video ids; identity = canonical title+lead
                // artist (brackets/upload noise stripped).
                items = items.sortedBy { it.rank }
                    .distinctBy {
                        fun canon(raw: String) = raw.lowercase()
                            .replace(Regex("\\([^)]*\\)"), " ")
                            .replace(Regex("\\[[^]]*\\]"), " ")
                            .replace(Regex("\\b(official|video|audio|lyrics?|visualizer|hd|hq|mv)\\b"), " ")
                            .filter { c -> c.isLetterOrDigit() }
                        canon(it.track.title) + "|" +
                            canon(it.track.artist.substringBefore(","))
                    },
            )
        }
        val rows = listOfNotNull(
            row("themis", "themis", "Trending now on THEMIS"),
            row("global", "global", "Trending now"),
            row("country", "country_chart",
                if (countryName.isNotBlank()) "Top $countryName hits" else "Top hits"),
        )
        val out = ChartsHome(country, countryName, rows)
        if (rows.isNotEmpty()) { chartsCache = out; chartsCacheAt = now }
        return out
    }

    /** Country override for the country chart. Empty code = back to
     *  auto-detect. Invalidates the charts cache either way. */
    suspend fun setCountry(code: String): JSONObject {
        val out = patch("account", JSONObject().put("country", code))
        chartsCache = null; chartsCacheAt = 0
        return out
    }

    /** Generic same-feel radio. Refill candidates with an empty /
     *  Unknown artist are rejected here so they can never land in
     *  the queue (the datfootdive -> unrelated jump). */
    suspend fun flow(seedVideoId: String, userId: String, exclude: List<String>): List<Track> =
        get("personal/flow", mapOf(
            "seed" to seedVideoId, "user_id" to userId, "k" to "30",
            "exclude" to exclude.joinToString(","),
        )).optJSONArray("items").tracks().filter { isUsableArtistName(it.artist) }

    /** Artist-context radio: the refill seed of first resort, so a
     *  queue stays with its artist instead of drifting generic. */
    suspend fun artistRadio(artist: String, userId: String, exclude: List<String>): List<Track> =
        get("personal/artist_radio", mapOf(
            "artist" to cleanArtistName(artist), "user_id" to userId, "k" to "30",
            "exclude" to exclude.joinToString(","),
        )).optJSONArray("items").tracks().filter { isUsableArtistName(it.artist) }

    /** Artist page first paint: fast payload (header + top songs),
     *  never the whole catalogue wait that stuck the skeleton. */
    suspend fun artistFast(name: String): JSONObject =
        get("artist", mapOf("name" to primaryArtistName(name), "fast" to "1"))

    /** Artist page second paint: bio/releases/similar merged in
     *  after [artistFast] is already on screen. */
    suspend fun artistExtras(name: String): JSONObject =
        get("artist/extras", mapOf("name" to primaryArtistName(name)))

    /** Legacy full artist payload, timeout-bounded fallback only. */
    suspend fun artistFull(name: String): JSONObject =
        get("artist", mapOf("name" to primaryArtistName(name)))

    suspend fun search(q: String): JSONObject =
        get("search", mapOf("q" to q, "k" to "30",
            "similar" to "12", "live" to "0"))

    /** One track's current catalogue metadata (duration confirm):
     *  the server row wins over a cached queue row. */
    suspend fun track(id: String): Track = Track.from(get("tracks/" + enc(id)))

    suspend fun suggest(q: String): List<String> {
        val arr = get("suggest", mapOf("q" to q)).optJSONArray("suggestions") ?: return emptyList()
        val out = mutableListOf<String>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i)
            val text = o?.optStr("text") ?: arr.optStr(i)
            if (text.isNotBlank()) out += text
        }
        return out
    }

    /** Liked Songs, newest first (Excel 2026-12-22): the server
     *  returns likes oldest-first (new likes appended at the end),
     *  so every client surface reversed here once -- Library Liked
     *  Songs, share picker, liked-id set -- instead of per screen. */
    suspend fun likedTracks(): List<Track> =
        get("likes").optJSONArray("items").tracks().reversed()

    suspend fun toggleLike(track: Track): Boolean {
        if (LocalImports.isLocal(track.videoId)) return false
        val body = JSONObject().apply {
            put("video_id", track.videoId ?: ""); put("title", track.title)
            put("artist", track.displayArtist)
            track.album?.let { put("album", it) }
            track.durationMs?.let { put("duration_ms", it) }
        }
        return post("likes", body).optBoolean("liked", true)
    }

    suspend fun toggleFollow(name: String): Boolean =
        post("follows/toggle", JSONObject().put("name", primaryArtistName(name))).optBoolean("following")

    suspend fun socialMe(): SocialMe = SocialMe.from(get("social/me"))

    /** People/username search. Tries the social search routes, then an
     *  exact-handle profile lookup so "@name" always resolves. */
    suspend fun searchPeople(qRaw: String): List<SocialPerson> {
        val q = qRaw.trim().removePrefix("@")
        if (q.length < 2) return emptyList()
        for (path in listOf("social/people", "social/search", "social/users", "people/search")) {
            val found = runCatching {
                val o = get(path, mapOf("q" to q))
                val arr = o.optJSONArray("items") ?: o.optJSONArray("users")
                    ?: o.optJSONArray("people") ?: o.optJSONArray("results")
                SocialPerson.list(arr).filter { !it.isArtist }
            }.getOrDefault(emptyList())
            if (found.isNotEmpty()) return found
        }
        if (!q.contains(" ")) {
            val exact = runCatching { get("social/users/" + java.net.URLEncoder.encode(q, "UTF-8")) }
                .getOrNull()
            if (exact != null && exact.optStr("handle").isNotBlank()) {
                return listOf(SocialPerson(
                    type = "user",
                    handle = exact.optStr("handle"),
                    name = exact.optStr("display_name")
                        .ifBlank { exact.optStr("name") }
                        .ifBlank { exact.optStr("handle") },
                    picture = mediaUrl(exact.optStr("picture")
                        .ifBlank { exact.optStr("image") }.ifBlank { null }),
                ))
            }
        }
        return emptyList()
    }

    /** Friends who liked/co-signed/are playing a track (/song/bubbles). */
    suspend fun songBubbles(videoId: String): List<SongBubble> {
        val arr = get("song/bubbles", mapOf("video_id" to videoId))
            .optJSONArray("bubbles") ?: return emptyList()
        val out = ArrayList<SongBubble>(arr.length())
        for (i in 0 until arr.length()) arr.optJSONObject(i)?.let {
            out += SongBubble(
                handle = it.optStr("handle"),
                displayName = it.optStr("display_name"),
                picture = mediaUrl(it.optStr("picture").ifBlank { null }),
                kind = it.optStr("kind"), text = it.optStr("text"))
        }
        return out
    }

    suspend fun friendNotes(): List<FriendNote> {
        val arr = get("social/notes").optJSONArray("items") ?: return emptyList()
        val out = ArrayList<FriendNote>(arr.length())
        for (i in 0 until arr.length()) arr.optJSONObject(i)?.let { out += FriendNote.from(it) }
        // Server already sorts yours first; keep that guarantee client-side
        // too. Dedupe: same friend + same song appears once everywhere
        // (tray, Discover bubbles, friend activity).
        return out.distinctBy {
            (if (it.isSelf) "self" else it.handle.lowercase()) +
                "|" + it.videoId
        }.sortedByDescending { it.isSelf }
    }

    /** POST /social/notes {text,title,artist,video_id} — 24h note.
     *  Bundle190: optional chosen clip, duration clamped
     *  3..30s client-side (server clamps again). Absent clip =
     *  old whole-song note. A new note resets likes server-side. */
    suspend fun setNote(text: String, title: String = "", artist: String = "",
                        videoId: String = "",
                        thumbnail: String? = null,
                        clipStartMs: Long = 0L,
                        clipDurationMs: Long = 0L): JSONObject =
        post("social/notes", JSONObject().apply {
            put("text", text.trim().take(80)); put("title", title)
            put("artist", artist); put("video_id", videoId)
            if (!thumbnail.isNullOrBlank()) {
                put("thumbnail", thumbnail); put("cover", thumbnail)
            }
            if (clipDurationMs > 0L) {
                put("clip_start_ms", clipStartMs.coerceAtLeast(0L))
                put("clip_duration_ms",
                    clipDurationMs.coerceIn(3_000L, 30_000L))
            }
        })

    /** POST /social/notes/like {handle, like} — like the NOTE
     *  (not the song in your library). Returns server truth
     *  {like_count, liked_by_me} for reconciliation. */
    suspend fun likeNote(handle: String, like: Boolean): JSONObject =
        post("social/notes/like", JSONObject()
            .put("handle", handle).put("like", like))

    /** GET /social/note-likes — likes on my current note. */
    suspend fun noteLikes(): List<NoteLike> {
        val arr = get("social/note-likes").optJSONArray("items")
            ?: return emptyList()
        val out = ArrayList<NoteLike>(arr.length())
        for (i in 0 until arr.length())
            arr.optJSONObject(i)?.let { out += NoteLike.from(it) }
        return out
    }

    /** POST /social/notes {clear:true} — removes the set note.
     *  Server tombstones the live fallback so the playing song
     *  does not instantly resurface as your note. */
    suspend fun clearNote(): JSONObject =
        post("social/notes", JSONObject().put("clear", true))

    /** POST /social/block {handle, unblock} -> {blocked: [...]}.
     *  The endpoint exists server-side (iPhone uses it from chat,
     *  profile and Privacy); Android simply never wired it, and a
     *  stale comment claimed no endpoint existed. Returns the
     *  full blocked list after the change. */
    suspend fun block(handle: String, unblock: Boolean): List<String> {
        val o = post("social/block", JSONObject()
            .put("handle", handle).put("unblock", unblock))
        val arr = o.optJSONArray("blocked") ?: return emptyList()
        return (0 until arr.length()).mapNotNull {
            arr.optStr(it).ifBlank { null }
        }
    }

    /** GET /social/privacy -> {privacy: {...}, blocked: [...]}. */
    suspend fun blockedHandles(): List<String> {
        val arr = get("social/privacy").optJSONArray("blocked")
            ?: return emptyList()
        return (0 until arr.length()).mapNotNull {
            arr.optStr(it).ifBlank { null }
        }
    }

    suspend fun chatMessages(k: Int = 200): List<ChatMessage> {
        val arr = get("chat/messages", mapOf("k" to k.toString()))
            .optJSONArray("items") ?: return emptyList()
        val out = ArrayList<ChatMessage>(arr.length())
        for (i in 0 until arr.length()) arr.optJSONObject(i)?.let { out += ChatMessage.from(it) }
        return out
    }

    /** Directed when [toHandle] set: reveals recipient's inbox only,
     *  never the sender's. Reply context rides as extra keys (flat +
     *  nested aliases); a server that doesn't know them ignores them. */
    suspend fun sendChat(text: String, toHandle: String? = null,
                         replyTo: ChatMessage? = null): JSONObject =
        post("chat/messages", JSONObject().apply {
            put("text", text.trim().take(500))
            if (!toHandle.isNullOrBlank()) put("to", toHandle)
            if (replyTo != null) {
                put("reply_to_text", replyTo.text.take(500))
                put("reply_text", replyTo.text.take(500))
                put("reply_to_from", replyTo.from)
                put("reply_from", replyTo.from)
                if (replyTo.displayName.isNotBlank())
                    put("reply_to_display_name", replyTo.displayName)
                put("reply_to", JSONObject().apply {
                    put("text", replyTo.text.take(500))
                    put("from", replyTo.from)
                    if (replyTo.displayName.isNotBlank())
                        put("display_name", replyTo.displayName)
                })
            }
        })

    private fun trackJson(track: Track): JSONObject = JSONObject().apply {
        put("video_id", track.videoId ?: "")
        put("title", track.title)
        put("artist", track.displayArtist)
        track.album?.let { put("album", it) }
        track.durationMs?.let { put("duration_ms", it) }
        put("thumbnail", track.thumbnail ?: "")
        put("thumbnail_hd", track.thumbnailHd ?: "")
    }

    /** Share a song into a chat thread: card + optional note text.
     *  Renders with like + double-tap-to-like, tap plays. */
    suspend fun sendChatSong(track: Track, toHandle: String,
                             note: String = ""): JSONObject =
        post("chat/messages", JSONObject().apply {
            put("text", note.trim().take(500))
            put("to", toHandle)
            put("song", trackJson(track))
        })

    /** Send-to-a-friend rec (iOS parity; Android had no sender).
     *  The caller also drops the song into the chat thread. */
    suspend fun sendRec(track: Track, toHandle: String,
                        note: String = ""): JSONObject =
        post("social/recs", JSONObject().apply {
            put("to", toHandle)
            put("track", trackJson(track))
            put("note", note.trim().take(140))
        })

    /** Unread inbox count for the tab badge + local notification. */
    suspend fun unread(): UnreadInfo = UnreadInfo.from(get("social/unread"))

    /** Opening the inbox marks everything read server-side. */
    suspend fun markRead(): JSONObject = post("social/read")

    /** Shared songs (GET /social/recs): inbox = sent to you. Android
     *  had no recs surface at all; the notification centre is its
     *  first reader (iOS RecsView is the fuller one). */
    suspend fun recs(): Pair<List<RecItem>, List<RecItem>> {
        val o = get("social/recs")
        fun parse(arr: JSONArray?): List<RecItem> {
            val out = ArrayList<RecItem>()
            if (arr != null) for (i in 0 until arr.length()) {
                arr.optJSONObject(i)?.let { r ->
                    val t = r.optJSONObject("track")?.let { Track.from(it) }
                        ?: return@let
                    out += RecItem(
                        id = r.optStr("id"),
                        fromName = r.optStr("from_name")
                            .ifBlank { r.optStr("from_handle") },
                        toName = r.optStr("to_name")
                            .ifBlank { r.optStr("to_handle") },
                        note = r.optStr("note"),
                        state = r.optStr("state"), track = t)
                }
            }
            return out.filter { it.id.isNotBlank() }
        }
        return parse(o.optJSONArray("inbox")) to parse(o.optJSONArray("sent"))
    }

    /** POST /social/report {handle, message_id?, reason, block?}:
     *  report a listener (optionally one message, optionally also
     *  block them in the same call). Throws on failure so the UI
     *  can toast honestly instead of claiming it sent. */
    suspend fun report(handle: String, messageId: String?,
                       reason: String, block: Boolean) {
        post("social/report", JSONObject().apply {
            put("handle", handle)
            if (!messageId.isNullOrBlank()) put("message_id", messageId)
            put("reason", reason)
            put("block", block)
        })
    }

    /** POST /push/register {token, platform}: FCM token for the
     *  server sender (server lane building it). Failure is
     *  swallowed by design: no endpoint / no session / offline
     *  must never surface in the UI. */
    suspend fun registerPushToken(token: String, platform: String) {
        runCatching {
            post("push/register",
                JSONObject().put("token", token).put("platform", platform))
        }
    }

    fun logProof(msg: String) { Log.i("THEMIS_PROOF", msg) }

    /** Bundle190 diag upload: route/count totals only (no song,
     *  no URL, no identity beyond the session) via the existing
     *  events route, fire-and-forget. [onDone] true only when
     *  the server accepted it, so upload counts stay honest. */
    fun uploadPlaybackDiag(counts: JSONObject,
                           onDone: (Boolean) -> Unit) {
        if (!hasSession()) { onDone(false); return }
        val body = JSONObject()
            .put("kind", "playback_diag")
            .put("event_type", "playback_diag")
            .put("metadata", counts)
        val req = Request.Builder().url("$BASE/events")
            .post(body.toString()
                .toRequestBody("application/json".toMediaType()))
            .build()
        client.newCall(req).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                onDone(false)
            }
            override fun onResponse(call: Call,
                                    response: Response) {
                val ok = response.isSuccessful
                response.close(); onDone(ok)
            }
        })
    }
}
