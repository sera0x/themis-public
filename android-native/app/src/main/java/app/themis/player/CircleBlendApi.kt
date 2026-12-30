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

import org.json.JSONArray
import org.json.JSONObject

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
    val serverNowMs: Long,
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
                    val handle = m.optString("handle")
                        .ifBlank { m.optString("username") }
                    members += CircleMember(
                        handle = handle,
                        name = m.optString("display_name")
                            .ifBlank { m.optString("name") }
                            .ifBlank { handle },
                        isHost = m.optBoolean("is_host") ||
                            (handle.isNotBlank() &&
                                handle == o.optString("host")),
                        avatarUrl = m.optString("avatar_url")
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
                        id = s.optString("id"),
                        track = Track.from(t),
                        fromHandle = s.optString("from_name")
                            .ifBlank { s.optString("from_username") }
                            .ifBlank { s.optString("from") },
                    )
                }
            }
            return CircleRoom(
                code = o.optString("code"),
                hostHandle = o.optString("host"),
                isHost = o.optBoolean("is_host"),
                ended = o.optBoolean("ended"),
                track = o.optJSONObject("track")?.let { Track.from(it) },
                queue = o.optJSONArray("queue").tracks(),
                positionMs = o.optLong("position_ms", 0L),
                playing = o.optBoolean("playing"),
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
            val handle = partner?.optString("username")
                ?.ifBlank { null }
                ?: o.optString("partner_handle")
            val name = partner?.optString("display_name")
                ?.ifBlank { null }
                ?: o.optString("partner_name").ifBlank { handle }
            return BlendSummary(
            id = o.optString("id"),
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
            inviteUrl = o.optString("invite_url").ifBlank { null }
                ?.replace("https://themis.dkit.name.ng", ShareLinks.SHARE_BASE),
            code = o.optString("code"),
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
            val handle = o.optString("from_username")
            return BlendPendingInvite(
                code = o.optString("code"),
                fromHandle = handle,
                fromName = o.optString("from_name")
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
                    val tag = when (row.optString("from")) {
                        "you" -> BlendTag.YOU
                        "partner" -> BlendTag.PARTNER
                        "both" -> BlendTag.BOTH
                        else -> BlendTag.UNKNOWN
                    }
                    val t = Track.from(tObj)
                    if (t.playable) rows += BlendTrack(t, tag)
                }
            }
            return BlendDetail(
                summary = BlendSummary.from(o),
                tracks = rows,
                yourCount = o.optInt("your_count",
                    rows.count { it.tag == BlendTag.YOU ||
                        it.tag == BlendTag.BOTH }),
                partnerCount = o.optInt("partner_count",
                    rows.count { it.tag == BlendTag.PARTNER ||
                        it.tag == BlendTag.BOTH }),
                updatedLabel = o.optString("updated_label"),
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
 *  so guests could not tell where in the queue the host was. */
suspend fun Api.circlePushState(
    code: String,
    track: Track?,
    queue: List<Track>,
    queueIndex: Int,
    positionMs: Long,
    playing: Boolean,
): CircleRoom {
    val arr = JSONArray()
    queue.take(50).forEach { arr.put(it.circleBody()) }
    val body = JSONObject()
        .put("code", code)
        .put("queue", arr)
        .put("queue_index", queueIndex)
        .put("position_ms", positionMs)
        .put("playing", playing)
    track?.let { body.put("track", it.circleBody()) }
    return CircleRoom.from(post("circle/state", body))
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

/** iOS blendAccept: {code}, never {id}. */
suspend fun Api.blendAccept(code: String): BlendSummary =
    BlendSummary.from(post("blend/accept",
        JSONObject().put("code", code.trim())))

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

/** Expected host position now. Contract: the server extrapolates
 *  position_ms to response time, and the client stamps receipt on
 *  its own clock (receivedAtMs) -- so no server/client clock-skew
 *  maths. server_now_ms stays in the payload for diagnostics only.
 *  Pure function so the drift rule is unit-testable without a room. */
fun circleExpectedMs(
    room: CircleRoom, receivedAtMs: Long, nowMs: Long,
): Long {
    if (!room.playing) return room.positionMs
    val elapsed = (nowMs - receivedAtMs).coerceAtLeast(0L)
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
