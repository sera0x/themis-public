package app.themis.player

// Bundle178 prep (2026-12-25): Circle + Blend API additions.
// Drop-in NEW file for android-native/app/src/main/java/app/themis/player/
// next to Api.kt. Extension functions on the existing Api object, so
// Api.kt itself needs ZERO edits and bundle176/177 stay untouched.
// Server contract copied EXACTLY from iOS API.swift
// (build212) in 0.5.56 -- the old Android shapes diverged
// and Blend/Circle silently failed:
//   POST circle/create {} | join {code} | leave {code}
//   POST circle/state {code, queue[minimal], queue_index,
//        position_ms, playing, track?}
//   POST circle/suggest {code, track:minimal}
//   POST blend/invite {} | accept {code}
//   POST blend/{id}/leave {}   GET blend/list, blend/{id}
//   Blend partner is nested partner{username,display_name}.
// All parsing is defensive (opt*): a missing field degrades to an
// honest empty state, never a crash and never an invented number.
// Phone-proven: 0. Server routes do not exist yet (bundle178 server).

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

// ---------------------------------------------------------------- models

data class CircleMember(
    val handle: String,
    val name: String,
    val isHost: Boolean,
    val avatarUrl: String?,
)

data class CircleSuggestion(
    val id: String,
    val track: Track,
    val fromHandle: String,
)

/** One Circle room snapshot. positionMs is the host position at
 *  serverNowMs; guests extrapolate locally (see circleExpectedMs). */
data class CircleRoom(
    val code: String,
    val hostHandle: String,
    val isHost: Boolean,
    val ended: Boolean,
    val track: Track?,
    val queue: List<Track>,
    val positionMs: Long,
    val playing: Boolean,
    /** Epoch ms when positionMs was true (iOS started_at_ms,
     *  server-stamped on host post). 0 = server did not send
     *  it; expected-position maths then falls back to the
     *  local receipt stamp. Lane A Dec30: Android used to
     *  parse a non-existent server_now_ms and extrapolate
     *  from receipt, so the guest target lagged the host by
     *  up to the host heartbeat and drift-seek pulled the
     *  guest backwards. */
    val startedAtMs: Long = 0L,
    val serverNowMs: Long = 0L,
    val members: List<CircleMember>,
    val suggestions: List<CircleSuggestion>,
    val likedByMe: Boolean,
    val queueIndex: Int = 0,
) {
    val shareUrl: String get() = "${ShareLinks.SHARE_BASE}/c/$code"

    companion object {
        fun from(o: JSONObject): CircleRoom {
            val members = ArrayList<CircleMember>()
            o.optJSONArray("members")?.let { arr ->
                for (i in 0 until arr.length()) {
                    val m = arr.optJSONObject(i) ?: continue
                    // Server sends username/display_name (iOS
                    // contract) and, since sec-dec27, handle/name
                    // too. Bundle191: read every spelling -- the
                    // old handle/name-only parse showed blank
                    // member chips when only username landed.
                    val handle = m.optStr("handle")
                        .ifBlank { m.optStr("username") }
                    members += CircleMember(
                        handle = handle,
                        name = m.optStr("display_name")
                            .ifBlank { m.optStr("name") }
                            .ifBlank { handle },
                        isHost = m.optBoolean("is_host") ||
                            (handle.isNotBlank() &&
                                handle == o.optStr("host")),
                        avatarUrl = m.optStr("avatar_url")
                            .ifBlank { null },
                    )
                }
            }
            val suggestions = ArrayList<CircleSuggestion>()
            o.optJSONArray("suggestions")?.let { arr ->
                for (i in 0 until arr.length()) {
                    val s = arr.optJSONObject(i) ?: continue
                    val t = s.optJSONObject("track") ?: continue
                    suggestions += CircleSuggestion(
                        id = s.optStr("id"),
                        track = Track.from(t),
                        fromHandle = s.optStr("from_name")
                            .ifBlank { s.optStr("from_username") }
                            .ifBlank { s.optStr("from") },
                    )
                }
            }
            return CircleRoom(
                code = o.optStr("code"),
                hostHandle = o.optStr("host"),
                isHost = o.optBoolean("is_host"),
                ended = o.optBoolean("ended"),
                track = o.optJSONObject("track")?.let { Track.from(it) },
                queue = o.optJSONArray("queue").tracks(),
                positionMs = o.optLong("position_ms", 0L),
                playing = o.optBoolean("playing"),
                startedAtMs = o.optLong("started_at_ms", 0L),
                serverNowMs = o.optLong("server_now_ms", 0L),
                members = members,
                suggestions = suggestions,
                likedByMe = o.optBoolean("liked_by_me"),
                queueIndex = o.optInt("queue_index", 0),
            )
        }
    }
}

/** Where a Blend row came from. Server sends "you" | "partner" |
 *  "both"; anything else is shown untagged, never guessed. */
enum class BlendTag { YOU, PARTNER, BOTH, UNKNOWN }

data class BlendTrack(val track: Track, val tag: BlendTag)

data class BlendSummary(
    val id: String,
    val partnerHandle: String,
    val partnerName: String,
    /** Null = still learning (<10 signals a side). Never invented. */
    val matchPercent: Int?,
    val matchDelta: Int?,
    val trackCount: Int,
    val pending: Boolean,
    val inviteUrl: String?,
    /** Invite code for manual accept; server sends it, was dropped. */
    val code: String = "",
) {
    companion object {
        fun from(o: JSONObject): BlendSummary {
            // iOS/server shape: partner{username,
            // display_name} nested. Flat partner_handle /
            // partner_name kept as fallback only -- reading
            // flat alone showed blank names (0.5.55 bug).
            val partner = o.optJSONObject("partner")
            val handle = partner?.optStr("username")
                ?.ifBlank { null }
                ?: o.optStr("partner_handle")
            val name = partner?.optStr("display_name")
                ?.ifBlank { null }
                ?: o.optStr("partner_name").ifBlank { handle }
            return BlendSummary(
            id = o.optStr("id"),
            partnerHandle = handle,
            partnerName = name,
            matchPercent = if (o.has("match_percent") &&
                !o.isNull("match_percent"))
                o.optInt("match_percent") else null,
            matchDelta = if (o.has("match_delta") &&
                !o.isNull("match_delta"))
                o.optInt("match_delta") else null,
            trackCount = o.optInt("track_count", 0),
            pending = o.optBoolean("pending"),
            // Lane A Dec30: blend/invite answers the iOS
            // CollabInvite shape {code, url, name} -- the URL
            // field is "url", not "invite_url" (that read was
            // always blank, only the /b/<code> fallback saved
            // the share). Accept both, normalise relative and
            // old-host URLs onto the canonical share base
            // (iOS ShareLinks.publicURL).
            inviteUrl = blendInviteUrl(
                o.optStr("url").ifBlank {
                    o.optStr("invite_url") }),
            code = o.optStr("code"),
            )
        }
    }
}

/** Pending Blend invite (iOS BlendPendingInvite). */
data class BlendPendingInvite(
    val code: String,
    val fromHandle: String,
    val fromName: String,
) {
    companion object {
        fun from(o: JSONObject): BlendPendingInvite {
            val handle = o.optStr("from_username")
            return BlendPendingInvite(
                code = o.optStr("code"),
                fromHandle = handle,
                fromName = o.optStr("from_name")
                    .ifBlank { handle },
            )
        }
    }
}

/** GET blend/list payload (iOS BlendListPayload). */
data class BlendListPayload(
    val blends: List<BlendSummary>,
    val pending: List<BlendPendingInvite>,
)

data class BlendDetail(
    val summary: BlendSummary,
    /** Exactly 50 = 25 + 25 interleaved when both sides are full;
     *  fewer is the honest count, never padded (SPEC section 3). */
    val tracks: List<BlendTrack>,
    val yourCount: Int,
    val partnerCount: Int,
    val updatedLabel: String,
) {
    companion object {
        fun from(o: JSONObject): BlendDetail {
            val rows = ArrayList<BlendTrack>()
            o.optJSONArray("tracks")?.let { arr ->
                for (i in 0 until arr.length()) {
                    val row = arr.optJSONObject(i) ?: continue
                    // Row is either {track:{...}, from:"you"} or a
                    // flat track object carrying "from".
                    val tObj = row.optJSONObject("track") ?: row
                    // Lane A Dec30: server/iOS row key is
                    // "source" (BlendTrack.source), not "from"
                    // -- reading "from" made every tag UNKNOWN
                    // and your/partner counts always 0.
                    val tag = when (row.optStr("source")
                        .ifBlank { row.optStr("from") }) {
                        "you" -> BlendTag.YOU
                        "partner" -> BlendTag.PARTNER
                        "both" -> BlendTag.BOTH
                        else -> BlendTag.UNKNOWN
                    }
                    val t = Track.from(tObj)
                    if (t.playable) rows += BlendTrack(t, tag)
                }
            }
            val parsedSummary = BlendSummary.from(o)
            return BlendDetail(
                // Detail payload carries no track_count (iOS
                // BlendDetail); the honest count is the rows.
                summary = if (parsedSummary.trackCount > 0)
                    parsedSummary
                else parsedSummary.copy(trackCount = rows.size),
                tracks = rows,
                yourCount = o.optInt("your_count",
                    rows.count { it.tag == BlendTag.YOU ||
                        it.tag == BlendTag.BOTH }),
                partnerCount = o.optInt("partner_count",
                    rows.count { it.tag == BlendTag.PARTNER ||
                        it.tag == BlendTag.BOTH }),
                updatedLabel = o.optStr("updated_label")
                    .ifBlank { o.optStr("generated_for") },
            )
        }
    }
}

// ---------------------------------------------------------------- circle

/** iOS circleTrackBody: minimal dict, no nulls, no extra
 *  fields -- the server echoes it to guests as-is. */
fun Track.circleBody(): JSONObject {
    val body = JSONObject()
        .put("id", id)
        .put("video_id", videoId ?: "")
        .put("title", title)
        .put("artist", artist)
    if (!album.isNullOrBlank()) body.put("album", album)
    durationMs?.let { body.put("duration_ms", it) }
    if (!thumbnail.isNullOrBlank()) body.put("thumbnail", thumbnail)
    return body
}

/** Host creates a room: iOS sends {} exactly; the track/
 *  queue land via the first circle/state push. */
suspend fun Api.circleCreate(): CircleRoom =
    CircleRoom.from(post("circle/create", JSONObject()))

suspend fun Api.circleJoin(code: String): CircleRoom =
    CircleRoom.from(post("circle/join",
        JSONObject().put("code", code.trim().uppercase())))

suspend fun Api.circleLeave(code: String) {
    post("circle/leave", JSONObject().put("code", code))
}

/** Guest/host poll. Server may long-poll; client also ticks 2s. */
suspend fun Api.circleState(code: String): CircleRoom =
    CircleRoom.from(get("circle/state", mapOf("code" to code)))

/** Host-only state push, iOS circlePostState exact:
 *  {code, queue[minimal x50], queue_index, position_ms,
 *  playing, track?}. queue_index was missing on Android,
 *  so guests could not tell where in the queue the host was.
 *  Lane A Dec30: iOS decodes this reply as EmptyReply -- it
 *  is NOT a room. Android parsed it as CircleRoom and
 *  applyRoom adopted the blank-code result, wiping the real
 *  room (code/members/queue) right after create and on every
 *  host heartbeat. Return Unit; the stream/poll is the room
 *  truth. */
suspend fun Api.circlePushState(
    code: String,
    track: Track?,
    queue: List<Track>,
    queueIndex: Int,
    positionMs: Long,
    playing: Boolean,
) {
    val arr = JSONArray()
    queue.take(50).forEach { arr.put(it.circleBody()) }
    val body = JSONObject()
        .put("code", code)
        .put("queue", arr)
        .put("queue_index", queueIndex)
        .put("position_ms", positionMs)
        .put("playing", playing)
    track?.let { body.put("track", it.circleBody()) }
    post("circle/state", body)
}

/** Guest suggests a song; host approves it into the queue. */
suspend fun Api.circleSuggest(code: String, track: Track) {
    post("circle/suggest", JSONObject()
        .put("code", code).put("track", track.circleBody()))
}

suspend fun Api.circleApprove(
    code: String, suggestionId: String, approve: Boolean,
): CircleRoom = CircleRoom.from(post("circle/approve", JSONObject()
    .put("code", code)
    .put("suggestion_id", suggestionId)
    .put("approve", approve)))

/** Guest/host like on the room's current track. */
suspend fun Api.circleLike(code: String): Boolean =
    post("circle/like", JSONObject().put("code", code))
        .optBoolean("liked")

// ---------------------------------------------------------------- blend

/** Invite by handle, or handle=null for a share-link invite. */
suspend fun Api.blendInvite(handle: String?): BlendSummary {
    val body = JSONObject()
    if (!handle.isNullOrBlank()) body.put("handle", handle.trim())
    return BlendSummary.from(post("blend/invite", body))
}

/** iOS blendAccept: {code}, never {id}. The code is
 *  normalised first (pasted invite link works, iOS accept). */
suspend fun Api.blendAccept(code: String): BlendSummary =
    BlendSummary.from(post("blend/accept",
        JSONObject().put("code", normalizeBlendCode(code))))

/** iOS BlendView.accept code extraction exact: a short code,
 *  an old long code, or a whole pasted invite link
 *  (.../b/<code> or ...?code=<code>) all accept. Lane A
 *  Dec30: Android sent the raw paste, so pasting the invite
 *  link the app itself shares always failed. Pure. */
fun normalizeBlendCode(raw: String): String {
    var code = raw.trim()
    val bIdx = code.indexOf("/b/")
    if (bIdx >= 0) {
        code = code.substring(bIdx + 3)
            .split('/', '?', '#', '&', ' ', '\n', '\t')
            .firstOrNull { it.isNotBlank() } ?: code
    } else {
        val cIdx = code.indexOf("code=")
        if (cIdx >= 0) {
            code = code.substring(cIdx + 5)
                .split('&', '\n', ' ', '\t', '#')
                .firstOrNull { it.isNotBlank() } ?: code
        }
    }
    return code.trim()
}

/** Normalise a server invite URL onto the canonical share
 *  base: relative paths gain the base, the old dkit host is
 *  rewritten, blank stays null. Pure. */
fun blendInviteUrl(raw: String?): String? {
    val url = raw?.trim().orEmpty()
    if (url.isBlank()) return null
    return when {
        url.startsWith("/") -> ShareLinks.SHARE_BASE + url
        url.startsWith("https://themis.dkit.name.ng") ->
            ShareLinks.SHARE_BASE +
                url.removePrefix("https://themis.dkit.name.ng")
        else -> url
    }
}

/** Full list payload: blends + pending invites (hub). */
suspend fun Api.blendListPayload(): BlendListPayload {
    val o = get("blend/list")
    val blends = ArrayList<BlendSummary>()
    (o.optJSONArray("blends") ?: o.optJSONArray("items"))
        ?.let { arr ->
            for (i in 0 until arr.length()) {
                arr.optJSONObject(i)?.let {
                    blends += BlendSummary.from(it) }
            }
        }
    val pending = ArrayList<BlendPendingInvite>()
    o.optJSONArray("pending")?.let { arr ->
        for (i in 0 until arr.length()) {
            arr.optJSONObject(i)?.let {
                pending += BlendPendingInvite.from(it) }
        }
    }
    return BlendListPayload(blends, pending)
}

suspend fun Api.blendList(): List<BlendSummary> =
    blendListPayload().blends

suspend fun Api.blendDetail(id: String): BlendDetail =
    BlendDetail.from(get("blend/" + id.trim()))

/** iOS blendLeave: POST blend/{id}/leave {}. */
suspend fun Api.blendLeave(id: String) {
    post("blend/${id.trim()}/leave", JSONObject())
}

// ---------------------------------------------------------------- sync math

/** Expected host position now, iOS livePositionSeconds
 *  exact: position_ms was true at started_at_ms (server
 *  stamp on host post); while playing, extrapolate from
 *  that stamp. Lane A Dec30 fix: the old receipt-stamp
 *  maths assumed the server extrapolated position_ms to
 *  response time -- it does not (iOS would double-count),
 *  so guests lagged by up to the host heartbeat and
 *  drift-seek pulled them backwards. Receipt stamp is
 *  only the fallback when started_at_ms is absent.
 *  Pure function so the drift rule is unit-testable. */
fun circleExpectedMs(
    room: CircleRoom, receivedAtMs: Long, nowMs: Long,
): Long {
    if (!room.playing) return room.positionMs
    val anchor = if (room.startedAtMs > 0L) room.startedAtMs
        else receivedAtMs
    val elapsed = (nowMs - anchor).coerceAtLeast(0L)
    return room.positionMs + elapsed
}

/** SPEC drift rule: seek only when |local - server| > 2.5s, and the
 *  caller must not seek-loop (one correction per poll, then wait).
 *  Returns the seek target, or null to leave playback alone. */
fun circleDriftSeekMs(
    room: CircleRoom, localPositionMs: Long,
    receivedAtMs: Long, nowMs: Long,
): Long? {
    val expected = circleExpectedMs(room, receivedAtMs, nowMs)
    return if (kotlin.math.abs(localPositionMs - expected) > 2_500L)
        expected else null
}

/** Honest failure text (2026-12-26: a server 422 hid behind a
 *  generic message). Rate limit says wait, sign-in says sign in,
 *  server detail (ApiException message) is shown as-is. */
fun circleErrorText(e: Throwable, fallback: String): String {
    val api = e as? ApiException ?: return fallback
    return when {
        api.code == 429 ->
            "You have started a lot of Circles. Wait a bit, then try again."
        api.code == 401 -> "Sign in again, then start your Circle."
        !api.message.isNullOrBlank() &&
            !api.message!!.startsWith("Server returned") -> api.message!!
        else -> "$fallback (server ${api.code})"
    }
}

// ---------------------------------------------------------------- SSE

/** One parsed server-sent event. Pure parser below so the
 *  wire shape is testable without a socket. */
data class CircleSseEvent(val name: String, val data: String)

/** Incremental SSE line parser (iOS streamEvents shape:
 *  `event: state|ended`, `data: {json}` lines, blank line
 *  ends an event; `:` comments/heartbeats ignored).
 *  Multi-line data joins with newline per SSE spec. */
class CircleSseParser {
    private var eventName = "state"
    private val dataLines = ArrayList<String>()

    /** Feed one line; returns the completed event on the
     *  blank-line terminator, else null. */
    fun feed(line: String): CircleSseEvent? {
        when {
            line.isEmpty() -> {
                if (dataLines.isEmpty()) {
                    eventName = "state"
                    return null
                }
                val event = CircleSseEvent(
                    eventName, dataLines.joinToString("\n"))
                eventName = "state"
                dataLines.clear()
                return event
            }
            line.startsWith(":") -> Unit // heartbeat comment
            line.startsWith("event:") ->
                eventName = line.removePrefix("event:").trim()
                    .ifBlank { "state" }
            line.startsWith("data:") ->
                dataLines += line.removePrefix("data:")
                    .removePrefix(" ")
            // id:/retry:/unknown fields: ignored, iOS parity.
        }
        return null
    }
}

/** Thrown when the stream says the room is gone
 *  (404/410 or event: ended) -- terminal, never retried. */
class CircleEndedException : IOException("Circle ended")

/** Canonical room stream, iOS streamEvents exact:
 *  GET circle/stream?code=CODE, Accept text/event-stream,
 *  session cookie rides the shared Api client jar.
 *  Lane A Dec30: replaces the 2s GET circle/state poll --
 *  that route shape is not in the iOS contract (iOS never
 *  GETs state; the stream's first state event is the
 *  resync), and polling added up to 2s of sync lag plus a
 *  request every 2s per phone in the room.
 *  Suspends until cancelled or the room ends; transport
 *  failures throw IOException for the caller's backoff.
 *  onState is called on the IO dispatcher -- callers hop
 *  to main for UI/player work. */
suspend fun Api.circleStream(
    code: String,
    onState: (CircleRoom) -> Unit,
) {
    val encoded = URLEncoder.encode(code, "UTF-8")
    // No read timeout: a quiet room sends only heartbeats.
    // Call timeout stays off; cancellation cancels the call.
    val streamClient = client.newBuilder()
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .callTimeout(0, TimeUnit.MILLISECONDS)
        .build()
    val request = Request.Builder()
        .url("$BASE/circle/stream?code=$encoded")
        .header("Accept", "text/event-stream")
        .build()
    val call = streamClient.newCall(request)
    val ctx = currentCoroutineContext()
    val cancelHandle = ctx[kotlinx.coroutines.Job]
        ?.invokeOnCompletion { call.cancel() }
    try {
        withContext(Dispatchers.IO) {
            call.execute().use { resp ->
                if (resp.code == 404 || resp.code == 410) {
                    throw CircleEndedException()
                }
                if (!resp.isSuccessful) {
                    if (resp.code == 401) onUnauthorized()
                    throw ApiException(resp.code,
                        "Server returned ${resp.code}")
                }
                val source = resp.body?.source()
                    ?: throw IOException("Empty stream body")
                val parser = CircleSseParser()
                while (true) {
                    ctx.ensureActive()
                    val line = source.readUtf8Line()
                        ?: throw IOException("Stream closed")
                    val event = parser.feed(line) ?: continue
                    when (event.name) {
                        "ended" -> throw CircleEndedException()
                        "state" -> {
                            val room = runCatching {
                                CircleRoom.from(
                                    JSONObject(event.data))
                            }.getOrNull() ?: continue
                            if (room.ended) {
                                throw CircleEndedException()
                            }
                            if (room.code.isNotBlank()) {
                                onState(room)
                            }
                        }
                        // Unknown events ignored, iOS parity.
                    }
                }
            }
        }
    } finally {
        cancelHandle?.dispose()
    }
}

/** Blend hub live stream, copied from the Circle SSE
 *  client above (circleStream): GET blend/stream,
 *  Accept text/event-stream, session cookie rides the
 *  shared Api client jar, no read/call timeout (a quiet
 *  hub sends only heartbeats), cancellation cancels the
 *  call. The hub only polls blend/list every 20s, so a
 *  partner joining/accepting lagged up to 20s; any
 *  parsed event now means "reload the list instantly"
 *  (payload shape is not trusted -- blend/list stays
 *  the truth, same resync idea as Circle's first state
 *  event). Heartbeat comments and data-less events are
 *  swallowed by CircleSseParser, so they never reload.
 *  Suspends until cancelled; every failure (incl. 404
 *  while the server route rolls out) throws for the
 *  caller's backoff -- never terminal, the 20s poll
 *  fallback covers the gap. onEvent is called on the
 *  IO dispatcher -- callers hop to main for UI work. */
suspend fun Api.blendStream(onEvent: () -> Unit) {
    // No read timeout: a quiet hub sends only heartbeats.
    // Call timeout stays off; cancellation cancels the call.
    val streamClient = client.newBuilder()
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .callTimeout(0, TimeUnit.MILLISECONDS)
        .build()
    val request = Request.Builder()
        .url("$BASE/blend/stream")
        .header("Accept", "text/event-stream")
        .build()
    val call = streamClient.newCall(request)
    val ctx = currentCoroutineContext()
    val cancelHandle = ctx[kotlinx.coroutines.Job]
        ?.invokeOnCompletion { call.cancel() }
    try {
        withContext(Dispatchers.IO) {
            call.execute().use { resp ->
                if (!resp.isSuccessful) {
                    if (resp.code == 401) onUnauthorized()
                    throw ApiException(resp.code,
                        "Server returned ${resp.code}")
                }
                val source = resp.body?.source()
                    ?: throw IOException("Empty stream body")
                val parser = CircleSseParser()
                while (true) {
                    ctx.ensureActive()
                    val line = source.readUtf8Line()
                        ?: throw IOException("Stream closed")
                    parser.feed(line) ?: continue
                    onEvent()
                }
            }
        }
    } finally {
        cancelHandle?.dispose()
    }
}
