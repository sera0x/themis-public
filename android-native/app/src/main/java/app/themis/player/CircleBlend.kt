package app.themis.player

// Bundle178 prep (2026-12-25): Circle + Blend Compose screens.
// Drop-in NEW file for android-native/app/src/main/java/app/themis/player/
// Style copied from Parity.kt / MainActivity.kt 0.5.25 tokens:
// black C #121212/#1A1A1A/#242424, text #FFF/#AAA/#8A8A8A,
// weights 400/500/700, margin 16-20, radius 16 cards, PillBtn,
// ScreenTitle, TrackRow, ParityCodeField, Kubai icons only.
// Android keeps its OWN B/W design (no iPhone clone;
// Glass/Classic Appearance from Appearance.kt).
//
// Wiring (patches/03-wiring-circle-blend.patch):
//   Dest.Circle(code) / Dest.BlendPlaylist(id) + routes,
//   Home mood-row first card = CircleCard (replaces DJ card),
//   Your Blends shelf = BlendHomeShelf, miniplayer CircleChip.
// Bundle179 wiring: Actions.playerPositionMs/seekToPositionMs
// landed, host pushes state 2s, guest drift-seeks >2.5s.
// Server deployed live; phone-proven: 0 (2-phone gate owed).

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// iOS Theme tokens exact (Theme.swift, classic/solid):
// bg #121212, surface #1A1A1A, surfaceHi #242424,
// text #FFFFFF, dim #AAAAAA, faint #8A8A8A, margin 16,
// cardRadius 10, artRadius 6, fieldRadius 12,
// chip 32 tall radius 8. No glass on Android.
private val CBg = Color(0xFF121212)
private val CCard = Color(0xFF1A1A1A)
private val CCardRaised = Color(0xFF242424)
private val CDim = Color(0xFFAAAAAA)
private val CFaint = Color(0xFF8A8A8A)
private val CHairline = Color(0xFF242424)

private const val BOOT_DEFER_BLEND_MS = 1_200L

// ---------------------------------------------------------------- home card

/** Home mood-row FIRST card, replacing the DJ card (mock A).
 *  Same square footprint as mood cards; caller passes size via
 *  modifier. No fake member counts: copy is the feature, plain. */
@Composable
fun CircleHomeCard(modifier: Modifier = Modifier,
                   refreshKey: Int = 0, onClick: () -> Unit) {
    // Lane A Dec30: iOS Home reads the local CircleStore
    // only. Android polled GET circle/state with no code
    // every 60s and parsed an invented {room:{members}}
    // shape that is in neither contract -- the count could
    // never land. CircleSession is the same truth the
    // miniplayer chip reads. refreshKey kept for callers.
    val members = CircleSession.room?.members?.size ?: 0
    val circleSub = if (members > 0) "$members listening now"
        else "listen together, live" 
    Column(modifier.clickable { onClick() }.testTag("home_circle_button")) {
        Box(
            Modifier.fillMaxWidth().aspectRatio(1f)
                .clip(RoundedCornerShape(6.dp)),
        ) {
            // Bundle190 gradient A (Circle Mesh Bloom).
            GradientCover(coverKey = "circle", seed = "circle",
                modifier = Modifier.fillMaxSize())
            // Overlapping rings: two listeners, one song. Plain
            // shapes, no hand-drawn art asset needed.
            Box(Modifier.align(Alignment.Center)
                .padding(end = 34.dp).size(64.dp)
                .border(2.dp, Color.White, CircleShape))
            Box(Modifier.align(Alignment.Center)
                .padding(start = 34.dp).size(64.dp)
                .border(2.dp, CFaint, CircleShape))
        }
        CardTextStack(type = "Room", title = "Circle",
            sub = circleSub)
    }
}

/** Miniplayer chip while in a room: rings + count, tap = leave.
 *  Caller shows it only when CircleSession.room != null. */
@Composable
fun CircleChip(memberCount: Int, onLeave: () -> Unit) {
    Row(
        Modifier.clip(RoundedCornerShape(99.dp))
            .themisSurface(RoundedCornerShape(99.dp), CCardRaised,
                alpha = 0.72f, lighten = 0.14f)
            .clickable { onLeave() }
            .padding(horizontal = 12.dp, vertical = 6.dp)
            .testTag("mini_circle_chip"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Bundle 184 (Excel Dec 26): rings + count only, no
        // "Circle" text -- same overlapping rings as home card.
        Box(Modifier.width(22.dp).height(14.dp)) {
            Box(Modifier.align(Alignment.CenterStart).size(14.dp)
                .border(1.5.dp, Color.White, CircleShape))
            Box(Modifier.align(Alignment.CenterEnd).size(14.dp)
                .border(1.5.dp, CFaint, CircleShape))
        }
        Spacer(Modifier.width(6.dp))
        Text("$memberCount", color = Color.White,
            fontSize = 12.sp, fontWeight = FontWeight.Medium)
    }
}

/** Live room holder so the miniplayer chip + Now Playing profile
 *  opt-in read one truth. In-memory only; process death = left. */
object CircleSession {
    var room by mutableStateOf<CircleRoom?>(null)
    var receivedAtMs by mutableLongStateOf(0L)
    fun update(r: CircleRoom?) {
        room = if (r?.ended == true) null else r
        receivedAtMs = System.currentTimeMillis()
    }
}

// ---------------------------------------------------------------- circle

/** Circle landing + room (mock B/C). Host-only control: guests
 *  suggest, like, leave. onSync(track, positionMs, playing) is the
 *  guest playback hook; default plays the track from 0 (drift-seek
 *  needs the Actions seek callback named in the header). */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun CircleScreen(
    actions: Actions,
    initialCode: String = "",
    onBack: () -> Unit,
    onSync: (Track, Long, Boolean) -> Unit = { t, _, _ ->
        actions.playQueue(listOf(t), 0)
    },
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var room by remember { mutableStateOf(CircleSession.room) }
    var codeInput by remember { mutableStateOf(initialCode) }
    var busy by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf("") }
    var lastSyncedTrackId by remember { mutableStateOf("") }
    // Bundle191 data-load root cause: the server room carries
    // host=<handle>, not a reliable is_host flag (iOS derives
    // host == me). Android trusted is_host alone, so the host
    // phone treated itself as a guest: host push never ran,
    // track/queue never landed, guests saw an empty room.
    // Remember who created this room on THIS phone, and match
    // the host handle against our own id as a second signal.
    var createdCode by remember { mutableStateOf("") }
    var suggestQuery by remember { mutableStateOf("") }
    var suggestResults by remember {
        mutableStateOf<List<Track>>(emptyList()) }
    var codeCopied by remember { mutableStateOf(false) }
    var refreshing by remember { mutableStateOf(false) }
    // iOS store.reconnecting / searching loading states.
    var reconnecting by remember { mutableStateOf(false) }
    // Pull-refresh restarts the stream (iOS refresh: guest
    // restarts events, first state event resyncs).
    var streamEpoch by remember { mutableStateOf(0) }
    var searching by remember { mutableStateOf(false) }
    val autoApproved = remember { mutableSetOf<String>() }
    fun isHostRoom(r: CircleRoom): Boolean = r.isHost ||
        (createdCode.isNotBlank() && r.code == createdCode) ||
        (r.hostHandle.isNotBlank() && (r.hostHandle == actions.userId ||
            r.hostHandle == actions.userId.substringBefore("@")))
    var lastSeekAtMs by remember { mutableLongStateOf(0L) }
    // Actions is rebuilt every recomposition with fresh player
    // truth; effects must read the latest, not capture stale.
    val liveActions by rememberUpdatedState(actions)

    fun applyRoom(r: CircleRoom) {
        // Lane A Dec30: never adopt a blank-code room. The
        // old circlePushState parsed the EmptyReply as a
        // room and this wiped code/members/queue; the guard
        // keeps any future empty payload from doing it again.
        if (r.code.isBlank() && !r.ended) return
        room = r
        CircleSession.update(r)
        if (r.ended) {
            notice = "Circle ended. Your song keeps playing."
            room = null
            return
        }
        // Guest follow: new track = play here + seek to host
        // position once resolved; same track = drift-seek only
        // past 2.5s (5s cooldown, never seek-loop); play/pause
        // mirrors the host (guest transport lock).
        // Bundle203: host auto-approves suggestions the
        // moment they land -- no approval UI, guest song
        // plays next (same playNext the old Add tap ran).
        if (isHostRoom(r) && r.suggestions.isNotEmpty()) {
            r.suggestions.forEach { s ->
                if (autoApproved.add(s.id)) {
                    scope.launch {
                        runCatching {
                            Api.circleApprove(r.code, s.id, true)
                        }.onSuccess {
                            liveActions.playNext(s.track)
                            applyRoom(it)
                        }
                    }
                }
            }
        }
        val t = r.track
        if (!isHostRoom(r) && t != null) {
            val nowMs = System.currentTimeMillis()
            if (t.id != lastSyncedTrackId) {
                lastSyncedTrackId = t.id
                val expected = circleExpectedMs(r, nowMs, nowMs)
                // Lane A Dec30, iOS applyGuestState exact:
                // play the ROOM QUEUE at the host index (was
                // a single-track queue via onSync, so guest
                // Up Next was one song and every host skip
                // restarted playback from a 1-song queue).
                val queue = r.queue.ifEmpty { listOf(t) }
                val start = queue.indexOfFirst { it.id == t.id }
                    .takeIf { it >= 0 }
                    ?: r.queueIndex.coerceIn(0, queue.size - 1)
                liveActions.playQueue(queue, start)
                if (!r.playing) {
                    liveActions.setPlayerPlaying(false)
                }
                scope.launch {
                    delay(1_500)
                    if (lastSyncedTrackId == t.id) {
                        // Land at the live host position (the
                        // resolve ate ~1.5s; expected was true
                        // at receipt, so add it back while
                        // playing) and re-assert transport --
                        // a paused host must not leave the
                        // guest playing after resolve.
                        val target = if (r.playing)
                            expected + 1_500 else expected
                        if (target > 3_000) {
                            liveActions.seekToPositionMs(target)
                            lastSeekAtMs =
                                System.currentTimeMillis()
                        }
                        liveActions.setPlayerPlaying(r.playing)
                    }
                }
            } else {
                val seek = circleDriftSeekMs(
                    r, liveActions.playerPositionMs, nowMs, nowMs)
                // iOS: drift-correct past 2.5s, at most once
                // per 3s, paused rooms included (a paused
                // guest at the wrong spot still seeks).
                if (seek != null &&
                    nowMs - lastSeekAtMs > 3_000) {
                    liveActions.seekToPositionMs(seek)
                    lastSeekAtMs = nowMs
                }
                // Explicit set, never blind toggle: during
                // resolve/buffering playerPlaying reads false
                // and toggle inverted the intended state.
                if (r.playing != liveActions.playerPlaying) {
                    liveActions.setPlayerPlaying(r.playing)
                }
            }
        }
    }
    fun create() {
        if (busy) return
        busy = true; notice = ""
        scope.launch {
            // iOS contract: create {} then immediately push
            // state (track + queue + queue_index) so guests
            // land on the song, not an empty room.
            runCatching {
                val created = Api.circleCreate()
                createdCode = created.code
                // Push is EmptyReply (iOS); the created room
                // stays the adopted truth, stream resyncs.
                runCatching {
                    Api.circlePushState(
                        created.code, actions.currentTrack,
                        actions.queue, actions.queueIndex,
                        actions.playerPositionMs,
                        actions.playerPlaying)
                }
                created
            }.onSuccess { createdCode = it.code; applyRoom(it) }
                .onFailure { notice = circleErrorText(it,
                    "Could not start a Circle. Try again.") }
            busy = false
        }
    }
    fun join(code: String) {
        if (busy || code.isBlank()) return
        busy = true; notice = ""
        scope.launch {
            runCatching { Api.circleJoin(code) }
                .onSuccess { applyRoom(it) }
                .onFailure {
                    notice = if ((it as? ApiException)?.code == 404)
                        "No Circle with that code, or it ended."
                    else circleErrorText(it,
                        "Could not join that Circle. Check the code.")
                }
            busy = false
        }
    }
    LaunchedEffect(Unit) {
        if (initialCode.isNotBlank() && room == null) join(initialCode)
    }
    // Lane A Dec30: canonical SSE stream (iOS
    // streamEvents), replacing the 2s GET circle/state
    // poll -- that GET shape is not in the iOS contract
    // and polling lagged sync by up to 2s. Reconnect with
    // iOS backoff 2s doubling to 15s; ended is terminal.
    LaunchedEffect(room?.code, streamEpoch) {
        val code = room?.code ?: return@LaunchedEffect
        var backoffMs = 2_000L
        while (true) {
            try {
                Api.circleStream(code) { r ->
                    // Stream reads on IO; player/UI on main.
                    scope.launch {
                        reconnecting = false
                        applyRoom(r)
                    }
                }
                // Clean close without ended: reconnect.
                reconnecting = true
            } catch (e: CircleEndedException) {
                notice = "Circle ended. Your song keeps playing."
                CircleSession.update(null)
                room = null
                return@LaunchedEffect
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                reconnecting = true
            }
            delay(backoffMs)
            backoffMs = minOf(backoffMs * 2, 15_000L)
        }
    }
    // Host push: track/play/pause/skip/queue changes land
    // within 1s (iOS host sync tick); 5s heartbeat (iOS
    // postHostState) keeps the room alive against the
    // 30-min host-silence death and re-stamps started_at.
    LaunchedEffect(room?.code, room?.let { isHostRoom(it) }) {
        val r = room ?: return@LaunchedEffect
        if (!isHostRoom(r)) return@LaunchedEffect
        var lastKey = ""
        var lastPushMs = 0L
        while (true) {
            val a = liveActions
            val key = listOf(
                a.currentTrack?.id ?: "", a.playerPlaying.toString(),
                a.queueIndex.toString(),
                a.queue.joinToString(",") { it.id }).joinToString("|")
            val nowMs = System.currentTimeMillis()
            if (key != lastKey || nowMs - lastPushMs > 5_000) {
                lastKey = key
                lastPushMs = nowMs
                // EmptyReply: never applyRoom the push result
                // (Lane A Dec30 blank-room wipe). Members /
                // suggestions arrive over the stream.
                runCatching {
                    Api.circlePushState(
                        r.code, a.currentTrack, a.queue,
                        a.queueIndex,
                        a.playerPositionMs, a.playerPlaying)
                }
            }
            delay(1_000)
        }
    }

    LaunchedEffect(suggestQuery) {
        val q = suggestQuery.trim()
        if (q.length < 2) {
            suggestResults = emptyList()
            searching = false
            return@LaunchedEffect
        }
        searching = true
        delay(300)
        suggestResults = runCatching {
            Api.search(q).optJSONArray("results").tracks()
        }.getOrDefault(emptyList()).take(6)
        searching = false
    }
    Column(Modifier.fillMaxSize().background(CBg)
        .testTag("circle_screen")) {
        ScreenTitle("Circle",
            room?.let { "Code ${it.code} \u00b7 ${it.members.size} listening" },
            onBack)
        val r = room
        if (r == null) {
            // Bundle189 (Excel Dec 27, "too high up"): no-room is
            // a centered invite flow in the thumb zone -- big
            // title, short explanation, Start pill, join-by-code
            // below as the secondary path. Title/back stay pinned
            // top; the root bottom pad already reserves the dock,
            // so centering here clears miniplayer + tab bar.
            // imePadding lifts the block over the keyboard so
            // Join is never buried; spacers compress first.
            Column(Modifier.fillMaxSize().imePadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp)
                .testTag("circle_empty"),
                horizontalAlignment = Alignment.CenterHorizontally) {
                Spacer(Modifier.height(72.dp))
                Text("Listen together", color = Color.White,
                    fontSize = 32.sp, fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.testTag("circle_empty_title"))
                Spacer(Modifier.height(12.dp))
                Text("Start a Circle and friends hear the same " +
                    "song at the same time. Anyone can add " +
                    "songs to the queue.",
                    color = CDim, fontSize = 15.sp,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(horizontal = 12.dp))
                Spacer(Modifier.height(24.dp))
                PillBtn(if (busy) "Starting..." else "Start a Circle",
                    active = true,
                    modifier = Modifier.testTag("circle_create")) {
                    create()
                }
                Spacer(Modifier.height(32.dp))
                Text("Join with a code", color = CDim,
                    fontSize = 13.sp, fontWeight = FontWeight.Medium)
                Spacer(Modifier.height(10.dp))
                Row(Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) {
                        ParityCodeField(codeInput, "K7M2X9",
                            "circle_code_input") {
                            codeInput = it.uppercase()
                                .filter { ch -> ch.isLetterOrDigit() }
                                .take(6)
                        }
                    }
                    // iOS: Join stays "Join", disabled while
                    // connecting (busy guards the tap).
                    PillBtn("Join",
                        modifier = Modifier.testTag("circle_join")) {
                        join(codeInput)
                    }
                }
                if (notice.isNotBlank()) {
                    Spacer(Modifier.height(12.dp))
                    Text(notice, color = CDim, fontSize = 14.sp,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.testTag("circle_notice"))
                }
                Spacer(Modifier.height(72.dp))
            }
        } else {
        // Bundle203 pull-to-refresh, iOS refresh shape:
        // host re-posts state at once; guest restarts the
        // stream (first state event resyncs). Lane A Dec30:
        // was a GET circle/state refetch, a shape iOS never
        // uses. Bounded wait so the spinner always settles.
        androidx.compose.material3.pulltorefresh.PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = {
                refreshing = true
                scope.launch {
                    if (isHostRoom(r)) {
                        val a = liveActions
                        runCatching {
                            Api.circlePushState(
                                r.code, a.currentTrack, a.queue,
                                a.queueIndex,
                                a.playerPositionMs,
                                a.playerPlaying)
                        }
                    } else {
                        streamEpoch++
                    }
                    delay(700)
                    refreshing = false
                }
            },
            modifier = Modifier.fillMaxSize(),
            // iOS themisPullRefresh: one white WavyLoader,
            // no Material spinner.
            indicator = {
                if (refreshing) Box(
                    Modifier.align(Alignment.TopCenter)
                        .padding(top = 14.dp)
                        .testTag("circle_refresh_loader")) {
                    Box(Modifier.clip(RoundedCornerShape(99.dp))
                        .background(CCard)
                        .padding(horizontal = 16.dp, vertical = 9.dp)) {
                        WavyLoader()
                    }
                }
            },
        ) {
        Column(Modifier.fillMaxSize().imePadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)
            .testTag("circle_room")) {
            Spacer(Modifier.height(20.dp))
            if (notice.isNotBlank()) {
                Text(notice, color = CDim, fontSize = 14.sp,
                    modifier = Modifier.testTag("circle_notice"))
                Spacer(Modifier.height(14.dp))
            }
                // Bundle191 iOS parity: code big, Share + copy,
                // member chips (was: code only in the subtitle,
                // small avatar letters at the very top).
                Row(verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.fillMaxWidth()) {
                    Text(r.code, color = Color.White, fontSize = 30.sp,
                        fontWeight = FontWeight.Bold, letterSpacing = 4.sp,
                        modifier = Modifier.testTag("circle_code_big"))
                    Spacer(Modifier.weight(1f))
                    PillBtn("Share", compact = true,
                        modifier = Modifier.testTag("circle_share")) {
                        shareText(ctx, "Join my Circle on THEMIS: " +
                            "${r.shareUrl}\nInvite code: ${r.code}")
                    }
                    Spacer(Modifier.width(8.dp))
                    PillBtn(if (codeCopied) "Copied" else "Copy",
                        compact = true,
                        modifier = Modifier.testTag("circle_copy_code")) {
                        copyLink(ctx, r.code); codeCopied = true
                        actions.toast("Code copied")
                    }
                }
                Spacer(Modifier.height(14.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.testTag("circle_members")) {
                    r.members.take(10).forEach { m ->
                        Box(Modifier.height(32.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(CCardRaised)
                            .padding(horizontal = 12.dp),
                            Alignment.Center) {
                            Text(if (m.isHost || m.handle == r.hostHandle)
                                    "${m.name} \u00b7 host" else m.name,
                                color = Color.White, fontSize = 12.sp,
                                fontWeight = FontWeight.Medium, maxLines = 1)
                        }
                    }
                    if (r.members.isEmpty()) Text("Just you so far",
                        color = CDim, fontSize = 13.sp)
                }
                if (reconnecting) {
                    Spacer(Modifier.height(8.dp))
                    Text("Reconnecting...", color = CDim,
                        fontSize = 12.sp,
                        modifier = Modifier.testTag(
                            "circle_reconnecting"))
                }
                Spacer(Modifier.height(18.dp))
                // Now-playing card with art; host falls back to
                // the phone's current track before the first
                // push lands (iOS room.track ?? player.current).
                val npTrack = r.track ?: actions.currentTrack
                if (npTrack != null) {
                    Row(Modifier.fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(CCard).padding(14.dp)
                        .testTag("circle_now_playing"),
                        verticalAlignment = Alignment.CenterVertically) {
                        Cover(npTrack.art(480), Modifier.size(72.dp),
                            radius = 6, desc = npTrack.title,
                            fallbacks = npTrack.artFallbacks())
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(npTrack.title, color = Color.White,
                                fontSize = 17.sp,
                                fontWeight = FontWeight.Bold, maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.testTag(
                                    "circle_now_title"))
                            Text(npTrack.displayArtist, color = CDim,
                                fontSize = 14.sp, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                        }
                    }
                    Spacer(Modifier.height(14.dp))
                } else {
                    Text("Nothing playing \u2014 play a song and it " +
                        "lands here for everyone.", color = CDim,
                        fontSize = 14.sp)
                    Spacer(Modifier.height(14.dp))
                }
                if (isHostRoom(r)) {
                    // iOS host transport exact: bare prev/next
                    // 48 (icon 26), white circle 60 with black
                    // play/pause icon 24, spacing 28.
                    Row(Modifier.fillMaxWidth(),
                        horizontalArrangement =
                            Arrangement.spacedBy(28.dp,
                                Alignment.CenterHorizontally),
                        verticalAlignment =
                            Alignment.CenterVertically) {
                        SolidCircleButton(
                            KubaiIcons.SkipBackFilled, "Previous",
                            size = 48, iconSize = 26, bare = true,
                            modifier = Modifier.testTag(
                                "circle_prev")) {
                            actions.prevPlayer()
                        }
                        Box(Modifier.size(60.dp)
                            .clip(CircleShape)
                            .background(Color.White)
                            .clickable { actions.togglePlayer() }
                            .testTag("circle_play"),
                            Alignment.Center) {
                            Icon(
                                if (actions.playerPlaying)
                                    KubaiIcons.PauseFilled
                                else KubaiIcons.PlayFilled,
                                if (actions.playerPlaying)
                                    "Pause" else "Play",
                                tint = Color.Black,
                                modifier = Modifier.size(24.dp))
                        }
                        SolidCircleButton(
                            KubaiIcons.SkipForwardFilled, "Next",
                            size = 48, iconSize = 26, bare = true,
                            modifier = Modifier.testTag(
                                "circle_skip")) {
                            actions.nextPlayer()
                        }
                    }
                    // Bundle203: no approval visible --
                    // suggestions auto-add (applyRoom), the
                    // host never sees Add/No.
                } else {
                    Row(horizontalArrangement =
                        Arrangement.spacedBy(10.dp)) {
                        PillBtn(if (r.likedByMe) "Liked" else "Like",
                            active = r.likedByMe,
                            modifier = Modifier.testTag("circle_like")) {
                            scope.launch {
                                runCatching { Api.circleLike(r.code) }
                                // Resync liked_by_me over the
                                // stream (first state event),
                                // not the uncontracted GET.
                                streamEpoch++
                            }
                        }
                        actions.currentTrack?.let { cur ->
                            PillBtn("Suggest this song",
                                modifier = Modifier.testTag(
                                    "circle_suggest")) {
                                scope.launch {
                                    runCatching {
                                        Api.circleSuggest(r.code, cur)
                                    }.onSuccess {
                                        actions.toast(
                                            "Added to the Circle")
                                    }.onFailure {
                                        actions.toast(
                                            "Could not suggest")
                                    }
                                }
                            }
                        }
                    }
                }
                if (!isHostRoom(r)) {
                    Spacer(Modifier.height(20.dp))
                    Text("Suggest a song", color = Color.White,
                        fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(10.dp))
                    ParityCodeField(suggestQuery, "Search songs",
                        "circle_suggest_search") { suggestQuery = it }
                    if (searching) {
                        Spacer(Modifier.height(10.dp))
                        Row(verticalAlignment =
                                Alignment.CenterVertically) {
                            WavyLoader(
                                Modifier.testTag(
                                    "circle_search_loader"))
                            Spacer(Modifier.width(10.dp))
                            Text("...", color = CDim,
                                fontSize = 14.sp)
                        }
                    }
                    suggestResults.forEach { t ->
                        Row(verticalAlignment =
                            Alignment.CenterVertically,
                            modifier = Modifier.fillMaxWidth()
                                .clickable {
                                    scope.launch {
                                        runCatching {
                                            Api.circleSuggest(r.code, t)
                                        }.onSuccess {
                                            actions.toast(
                                                "Added to the Circle")
                                            suggestQuery = ""
                                        }.onFailure {
                                            actions.toast(
                                                "Could not suggest")
                                        }
                                    }
                                }.padding(vertical = 8.dp)
                                .testTag("circle_suggest_result")) {
                            Cover(t.art(240), Modifier.size(44.dp),
                                radius = 6, desc = t.title,
                                fallbacks = t.artFallbacks())
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(t.title, color = Color.White,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                                Text(t.displayArtist, color = CDim,
                                    fontSize = 13.sp, maxLines = 1)
                            }
                            Text("Add", color = Color.White,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Medium)
                        }
                    }
                }
                if (r.queue.isNotEmpty()) {
                    Spacer(Modifier.height(20.dp))
                    Text("Up next", color = Color.White, fontSize = 18.sp,
                        fontWeight = FontWeight.Bold)
                    r.queue.take(20).forEachIndexed { i, t ->
                        TrackRow(t, actions, onClick = {
                            if (isHostRoom(r)) actions.playQueue(r.queue, i)
                        })
                    }
                }
                Spacer(Modifier.height(24.dp))
                // iOS leave: full-width surface (#1A1A1A)
                // capsule, height 50, text 15 bold white.
                Box(Modifier.fillMaxWidth().height(50.dp)
                    .clip(RoundedCornerShape(99.dp))
                    .background(CCard)
                    .clickable {
                        scope.launch {
                            runCatching { Api.circleLeave(r.code) }
                            CircleSession.update(null)
                            room = null
                            onBack()
                        }
                    }
                    .testTag("circle_leave"),
                    Alignment.Center) {
                    Text(if (isHostRoom(r)) "End Circle"
                        else "Leave Circle",
                        color = Color.White, fontSize = 15.sp,
                        fontWeight = FontWeight.Bold)
                }
            Spacer(Modifier.height(32.dp))
        }
        }
        }
    }
}

/** Blend logo, option C "Merging bars" (Excel pick
 *  2026-12-26): white playlist rows + grey rows meeting at
 *  a centre dot -- two lists becoming one. Vector shapes,
 *  no image asset; readable at 16/24/48dp. Circle rings
 *  are a different mark and stay untouched. */
@Composable
fun BlendMark(size: androidx.compose.ui.unit.Dp = 24.dp) {
    Canvas(Modifier.size(size).testTag("blend_mark")) {
        val s = minOf(this.size.width, this.size.height)
        val rows = listOf(0.22f, 0.42f, 0.62f, 0.82f)
        val gaps = listOf(0.16f, 0.07f, 0.07f, 0.16f)
        val h = maxOf(1.2f, s * 0.075f)
        rows.forEachIndexed { i, y ->
            val yy = s * y - h / 2
            val gap = s * gaps[i]
            val w = s * 0.40f - gap / 2
            drawRoundRect(Color.White, Offset(s * 0.10f, yy),
                Size(w, h), CornerRadius(h / 2, h / 2))
            drawRoundRect(Color(0xFFA7A7A7),
                Offset(s / 2 + gap / 2, yy),
                Size(w, h), CornerRadius(h / 2, h / 2))
        }
        drawCircle(Color.White, radius = s * 0.055f,
            center = Offset(s / 2, s / 2))
    }
}

private val BlendDetailCache =
    mutableMapOf<String, BlendDetail>()

// ---------------------------------------------------------------- blend

/** Your Blends shelf (mock A). Renders nothing while loading or
 *  when empty-and-no-invite, so Home never shows a dead shelf;
 *  the invite entry lives in You/Blend screen instead. */
@Composable
fun BlendHomeShelf(
    refreshKey: Int = 0,
    onOpenBlend: (String) -> Unit,
    onInvite: () -> Unit,
) {
    var blends by remember { mutableStateOf<List<BlendSummary>>(emptyList()) }
    var loaded by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    // Bundle195: refresh on appear (every composition entry,
    // e.g. scrolling back / returning to Home) and on Home
    // pull-to-refresh (refreshKey bump). A refresh failure
    // keeps the last good list instead of lying empty.
    var firstLoad by remember { mutableStateOf(true) }
    LaunchedEffect(refreshKey) {
        // Boot: shelf sits below the mood row and renders
        // nothing until loaded either way, so its request
        // waits behind first paint. Pull-to-refresh
        // (refreshKey bump) loads at once.
        if (firstLoad) {
            firstLoad = false
            kotlinx.coroutines.delay(BOOT_DEFER_BLEND_MS)
        }
        // A failed load is not "No Blends yet" (2026-12-26: every
        // Blend load 422ed server-side and this shelf lied empty).
        // Bundle198: also re-check every 60s while the row is
        // on screen, so a partner accepting / daily refresh
        // lands without leaving Home.
        while (true) {
            runCatching { Api.blendList() }
                .onSuccess { blends = it; failed = false }
                .onFailure { if (blends.isEmpty()) failed = true }
            loaded = true
            kotlinx.coroutines.delay(60_000)
        }
    }
    if (!loaded) return
    Column(Modifier.padding(horizontal = 18.dp)
        .testTag("blend_shelf")) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("Your Blends", color = Color.White, fontSize = 22.sp,
                    lineHeight = 26.sp, fontWeight = FontWeight.Bold,
                    letterSpacing = (-0.3).sp)
            }
            PillBtn("Invite", compact = true,
                modifier = Modifier.testTag("blend_shelf_invite")) {
                onInvite()
            }
        }
        Spacer(Modifier.height(12.dp))
        if (blends.isEmpty()) {
            // Bundle185: empty state is the Blend C mark invite
            // card, never a person-add icon or bare text.
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
                    .background(CCard)
                    .clickable { onInvite() }
                    .padding(16.dp)
                    .testTag("blend_shelf_empty"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.size(48.dp)
                    .clip(RoundedCornerShape(8.dp)),
                    Alignment.Center) {
                    GradientCover(coverKey = "blend",
                        seed = "blend",
                        modifier = Modifier.fillMaxSize())
                    BlendMark(28.dp)
                }
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("Blend with a friend", color = Color.White,
                        fontWeight = FontWeight.Medium, maxLines = 1)
                    Text(if (failed) "Could not load your Blends."
                         else "No Blends yet. Make your first one.",
                        color = CDim, fontSize = 13.sp)
                }
            }
            Spacer(Modifier.height(10.dp))
        }
        blends.forEach { b ->
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
                    .background(CCard)
                    .clickable { if (!b.pending) onOpenBlend(b.id) }
                    .padding(16.dp)
                    .testTag("blend_card_${b.id}"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.size(48.dp)
                    .clip(RoundedCornerShape(8.dp)),
                    Alignment.Center) {
                    GradientCover(coverKey = "blend",
                        seed = "blend",
                        modifier = Modifier.fillMaxSize())
                    BlendMark(28.dp)
                }
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("You + ${b.partnerName}",
                        color = Color.White, fontWeight = FontWeight.Medium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(when {
                        b.pending -> "Waiting for them to accept"
                        b.matchPercent != null ->
                            "${b.matchPercent}% taste match · " +
                                "${b.trackCount} songs"
                        else -> "${b.trackCount} songs"
                    }, color = CDim, fontSize = 13.sp)
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

/** Blend playlist page (mock D): taste match %, honest 25+25,
 *  row tags from you / from {partner} / both of you, daily refresh
 *  label, leave deletes for both. Supersedes the taste-only
 *  BlendScreen in Parity.kt once BLEND_ENABLED flips; that screen
 *  stays as the invite/code entry until then. */
@Composable
fun BlendPlaylistScreen(
    actions: Actions,
    blendId: String,
    onBack: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    // Cache = first paint on re-entry only. Lane A Dec30:
    // the old cache pinned the first fetch for the whole
    // session, so accepting a Blend whose 50 landed a beat
    // later showed an empty Blend forever, and the daily
    // refresh never arrived. iOS BlendView silent-refreshes
    // on appear + every 20s while open; do the same, keep
    // last good rows on a failed refresh.
    var detail by remember(blendId) {
        mutableStateOf(BlendDetailCache[blendId]) }
    var error by remember { mutableStateOf("") }
    var confirmLeave by remember { mutableStateOf(false) }
    var reload by remember { mutableStateOf(0) }
    LaunchedEffect(blendId, reload) {
        while (true) {
            runCatching { Api.blendDetail(blendId) }
                .onSuccess {
                    detail = it
                    BlendDetailCache[blendId] = it
                    error = ""
                }
                .onFailure {
                    // Honest error only when nothing is on
                    // screen; a silent-refresh failure keeps
                    // the last good Blend (iOS load(silent:)).
                    if (detail == null) {
                        val why = it.message?.take(160).orEmpty()
                        error = if (why.isBlank())
                            "Could not load this Blend."
                        else "Could not load this Blend. $why"
                    }
                }
            delay(20_000)
        }
    }
    Column(Modifier.fillMaxSize().background(CBg)
        .testTag("blend_playlist_screen")) {
        ScreenTitle(
            detail?.let { "You + ${it.summary.partnerName}" }
                ?: "Blend",
            onBack = onBack)
        Column(Modifier.verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)) {
            when {
                error.isNotBlank() -> {
                    Text(error, color = CDim, fontSize = 14.sp)
                    Spacer(Modifier.height(12.dp))
                    PillBtn("Try again", active = true,
                        modifier = Modifier.testTag("blend_retry")) {
                        reload++
                    }
                }
                detail == null ->
                    WavyLoader()
                else -> {
                    val d = detail!!
                    Column(Modifier.clip(RoundedCornerShape(16.dp))
                        .background(CCard).padding(18.dp)
                        .testTag("blend_match_card")) {
                        BlendMark(32.dp)
                        Spacer(Modifier.height(10.dp))
                        if (d.summary.matchPercent != null) {
                            Row(verticalAlignment =
                                Alignment.CenterVertically) {
                                Text("${d.summary.matchPercent}%",
                                    color = Color.White, fontSize = 44.sp,
                                    fontWeight = FontWeight.Bold,
                                    modifier = Modifier.testTag(
                                        "blend_match_percent"))
                                d.summary.matchDelta
                                    ?.takeIf { kotlin.math.abs(it) >= 2 }
                                    ?.let { delta ->
                                        Spacer(Modifier.width(10.dp))
                                        Text(
                                            if (delta > 0) "+$delta"
                                            else "$delta",
                                            color = CDim, fontSize = 14.sp)
                                    }
                            }
                            Text("taste match", color = CDim,
                                fontSize = 14.sp)
                        }
                        if (d.summary.matchPercent != null)
                            Spacer(Modifier.height(10.dp))
                        Text("${d.tracks.size} songs",
                            color = CDim, fontSize = 13.sp,
                            modifier = Modifier.testTag("blend_counts"))
                    }
                    Spacer(Modifier.height(16.dp))
                    if (d.tracks.isNotEmpty()) {
                        PillBtn("Play Blend", active = true,
                            modifier = Modifier.testTag("blend_play")) {
                            actions.playQueue(
                                d.tracks.map { it.track }, 0)
                        }
                        Spacer(Modifier.height(8.dp))
                    }
                    d.tracks.forEachIndexed { i, row ->
                        val tag = when (row.tag) {
                            BlendTag.YOU -> "from you"
                            BlendTag.PARTNER ->
                                "from ${d.summary.partnerName}"
                            BlendTag.BOTH -> "both of you"
                            BlendTag.UNKNOWN -> null
                        }
                        TrackRow(row.track, actions,
                            onClick = {
                                actions.playQueue(
                                    d.tracks.map { it.track }, i)
                            },
                            subtitle = tag)
                    }
                    Spacer(Modifier.height(24.dp))
                    if (!confirmLeave) {
                        PillBtn("Leave Blend",
                            modifier = Modifier.testTag("blend_leave")) {
                            confirmLeave = true
                        }
                    } else {
                        Text("Leaving deletes this Blend for both " +
                            "of you.", color = CDim, fontSize = 14.sp)
                        Spacer(Modifier.height(10.dp))
                        Row(horizontalArrangement =
                            Arrangement.spacedBy(10.dp)) {
                            PillBtn("Delete Blend", active = true,
                                modifier = Modifier.testTag(
                                    "blend_leave_confirm")) {
                                scope.launch {
                                    runCatching {
                                        Api.blendLeave(blendId)
                                    }.onSuccess {
                                        // Dead Blend must not
                                        // repaint from cache.
                                        BlendDetailCache.remove(blendId)
                                        actions.toast("Blend deleted")
                                        onBack()
                                    }.onFailure {
                                        actions.toast(
                                            "Could not leave Blend")
                                    }
                                }
                            }
                            PillBtn("Keep it") { confirmLeave = false }
                        }
                    }
                }
            }
            Spacer(Modifier.height(32.dp))
        }
    }
}

/** Blend invite/accept entry (profile + share link + code).
 *  Bundle189 (Excel Dec 27): centered invite flow, same
 *  language as Circle -- mark, big title, one short
 *  explanation (50 songs a day, 25 + 25, 2-user truth), one
 *  Invite pill that makes the link if needed and opens the
 *  system share chooser in the same tap (shareText =
 *  ACTION_SEND text/plain; no make-then-share two-step).
 *  Second tap reopens the chooser instantly from the cached
 *  link; Copy link stays secondary once a link exists.
 *  Accept-by-code below, secondary. Invite-by-@handle kept
 *  behind a tertiary toggle so no function is lost. */
@Composable
fun BlendInviteScreen(
    actions: Actions,
    initialCode: String = "",
    onOpenBlend: (String) -> Unit,
    onBack: () -> Unit,
) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var handle by remember { mutableStateOf("") }
    var showHandle by remember { mutableStateOf(false) }
    var codeInput by remember { mutableStateOf(initialCode) }
    var inviteUrl by remember { mutableStateOf<String?>(null) }
    var inviteCode by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf("") }
    // 0.5.56 Blend hub (iOS BlendView shape): this screen
    // lists existing Blends + pending invites FIRST. The
    // old invite-only screen never called blendList, so an
    // existing Blend (You + partner, 76%, 50 songs) was
    // unreachable from You. Invite/accept stay below.
    var hub by remember {
        mutableStateOf<BlendListPayload?>(null) }
    var hubFailed by remember { mutableStateOf(false) }
    // One reload path for poll + stream: a failed reload
    // keeps the last good hub, never lies empty.
    suspend fun reloadHub() {
        runCatching { Api.blendListPayload() }
            .onSuccess { hub = it; hubFailed = false }
            .onFailure { if (hub == null) hubFailed = true }
    }
    LaunchedEffect(Unit) {
        // Load on appear, then every 20s while open (iOS
        // hub poll: partner accepting lands without
        // leaving). Kept as the fallback if the stream
        // route is down or still rolling out.
        while (true) {
            reloadHub()
            delay(20_000)
        }
    }
    // Instant hub: subscribe blend/stream while open
    // (Circle SSE pattern, Api.blendStream); any event
    // reloads the list at once instead of waiting out
    // the 20s poll. Reconnect with Circle's backoff 2s
    // doubling to 15s; leaving the screen cancels the
    // effect, which cancels the call.
    LaunchedEffect(Unit) {
        var backoffMs = 2_000L
        while (true) {
            try {
                Api.blendStream {
                    // Stream reads on IO; UI on main.
                    scope.launch { reloadHub() }
                }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                // Poll fallback covers the gap.
            }
            delay(backoffMs)
            backoffMs = minOf(backoffMs * 2, 15_000L)
        }
    }

    fun invite() {
        if (busy) return
        inviteUrl?.let { url ->
            shareText(ctx, "Blend with me on THEMIS: $url" +
                "\nInvite code: $inviteCode")
            return
        }
        busy = true; notice = ""
        scope.launch {
            runCatching { Api.blendInvite(null) }
                .onSuccess { inv ->
                    // Fallback was $BASE/blend/<id>: no such
                    // landing/intent (canonical is /b/<code>).
                    val url = inv.inviteUrl ?: "$BASE/b/${inv.code}"
                    inviteUrl = url
                    inviteCode = inv.code
                    shareText(ctx, "Blend with me on THEMIS: $url" +
                        "\nInvite code: ${inv.code}")
                }.onFailure {
                    notice = "Could not make an invite link."
                }
            busy = false
        }
    }
    fun accept(code: String = codeInput,
               pendingInvite: BlendPendingInvite? = null) {
        if (busy || code.isBlank()) return
        // Optimistic pending-row removal: the invite row
        // leaves at once; the pre-tap hub snapshot rolls
        // back whole if the accept fails, so the row
        // returns exactly as it was. Code-entry accept
        // has no row and skips this.
        val snapshot = hub
        if (pendingInvite != null && snapshot != null) {
            hub = snapshot.copy(pending = snapshot.pending
                .filterNot { it.code == pendingInvite.code })
        }
        busy = true; notice = ""
        scope.launch {
            runCatching { Api.blendAccept(code) }
                .onSuccess { onOpenBlend(it.id) }
                .onFailure {
                    if (pendingInvite != null) hub = snapshot
                    notice = "That invite did not work."
                }
            busy = false
        }
    }
    fun inviteHandle() {
        if (busy || handle.isBlank()) return
        busy = true; notice = ""
        scope.launch {
            runCatching {
                Api.blendInvite(handle.removePrefix("@"))
            }.onSuccess { notice = "Invite sent." }
                .onFailure { notice = "Could not send that invite." }
            busy = false
        }
    }

    Column(Modifier.fillMaxSize().background(CBg)
        .testTag("blend_invite_screen")) {
        ScreenTitle("Blend", onBack = onBack)
        // Thumb-zone centering: title pinned top, actions
        // centered in the space above the dock (root bottom
        // pad reserves it), imePadding keeps Accept and the
        // handle Send above the keyboard.
        Column(Modifier.fillMaxSize().imePadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 24.dp)
            .testTag("blend_empty"),
            horizontalAlignment = Alignment.CenterHorizontally) {
            val hubNow = hub
            if (hubNow != null &&
                (hubNow.blends.isNotEmpty() ||
                    hubNow.pending.isNotEmpty())) {
                Spacer(Modifier.height(8.dp))
                if (hubNow.pending.isNotEmpty()) {
                    Text("Invites for you", color = Color.White,
                        fontSize = 17.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.fillMaxWidth()
                            .testTag("blend_hub_pending_title"))
                    Spacer(Modifier.height(10.dp))
                    hubNow.pending.forEach { invite ->
                        Row(
                            Modifier.fillMaxWidth()
                                .clip(RoundedCornerShape(16.dp))
                                .background(CCard)
                                .padding(16.dp)
                                .testTag(
                                    "blend_pending_${invite.code}"),
                            verticalAlignment =
                                Alignment.CenterVertically,
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(invite.fromName,
                                    color = Color.White,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 1,
                                    overflow =
                                        TextOverflow.Ellipsis)
                                Text("wants to Blend with you",
                                    color = CDim, fontSize = 12.sp)
                            }
                            PillBtn("Accept", active = true,
                                compact = true,
                                modifier = Modifier.testTag(
                                    "blend_pending_accept")) {
                                accept(invite.code, invite)
                            }
                        }
                        Spacer(Modifier.height(10.dp))
                    }
                }
                if (hubNow.blends.isNotEmpty()) {
                    Text("Your Blends", color = Color.White,
                        fontSize = 17.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.fillMaxWidth()
                            .testTag("blend_hub_title"))
                    Spacer(Modifier.height(10.dp))
                    hubNow.blends.forEach { b ->
                        Row(
                            Modifier.fillMaxWidth()
                                .clip(RoundedCornerShape(16.dp))
                                .background(CCard)
                                .clickable { onOpenBlend(b.id) }
                                .padding(16.dp)
                                .testTag("blend_hub_${b.id}"),
                            verticalAlignment =
                                Alignment.CenterVertically,
                        ) {
                            Box(Modifier.size(48.dp)
                                .clip(RoundedCornerShape(8.dp)),
                                Alignment.Center) {
                                GradientCover(coverKey = "blend",
                                    seed = "blend",
                                    modifier =
                                        Modifier.fillMaxSize())
                                BlendMark(28.dp)
                            }
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text("You + ${b.partnerName}",
                                    color = Color.White,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 1,
                                    overflow =
                                        TextOverflow.Ellipsis)
                                Text(
                                    (b.matchPercent?.let {
                                        "$it% taste match"
                                    } ?: "taste match still " +
                                        "learning") +
                                        " \u00b7 ${b.trackCount} songs",
                                    color = CDim, fontSize = 13.sp)
                            }
                            Text("\u203a", color = CFaint,
                                fontSize = 22.sp)
                        }
                        Spacer(Modifier.height(10.dp))
                    }
                }
                Spacer(Modifier.height(24.dp))
                Text("Blend with a friend", color = Color.White,
                    fontSize = 17.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.fillMaxWidth())
                Spacer(Modifier.height(16.dp))
            } else {
                if (hubFailed) {
                    Spacer(Modifier.height(16.dp))
                    Text("Could not load your Blends.",
                        color = CDim, fontSize = 14.sp,
                        modifier = Modifier.testTag(
                            "blend_hub_failed"))
                }
                Spacer(Modifier.height(72.dp))
            }
            BlendMark(44.dp)
            Spacer(Modifier.height(16.dp))
            Text("Blend with one person", color = Color.White,
                fontSize = 32.sp, fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
                modifier = Modifier.testTag("blend_empty_title"))
            Spacer(Modifier.height(12.dp))
            Text("50 songs a day \u2014 25 from your listening, " +
                "25 from theirs. You both see how close your " +
                "tastes match.",
                color = CDim, fontSize = 15.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(horizontal = 12.dp)
                    .testTag("blend_empty_body"))
            Spacer(Modifier.height(24.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically) {
                PillBtn(if (busy) "Making link\u2026" else "Invite",
                    active = true,
                    modifier = Modifier.testTag("blend_invite_share")) {
                    invite()
                }
                inviteUrl?.let { url ->
                    PillBtn("Copy link + code", compact = true,
                        modifier = Modifier.testTag("blend_invite_copy")) {
                        copyLink(ctx, "Blend with me on THEMIS: $url" +
                            "\nInvite code: $inviteCode")
                    }
                }
            }
            if (inviteCode.isNotBlank()) {
                Spacer(Modifier.height(14.dp))
                // Bundle201: shorter code UI -- display is
                // truncated/grouped, tap copies full link+code.
                val shortCode = if (inviteCode.length > 12)
                    inviteCode.take(8) + "\u2026" else inviteCode
                Box(Modifier.clip(RoundedCornerShape(99.dp))
                    .background(CCard)
                    .clickable {
                        inviteUrl?.let { url ->
                            copyLink(ctx,
                                "Blend with me on THEMIS: $url" +
                                "\nInvite code: $inviteCode")
                        }
                    }
                    .padding(horizontal = 16.dp, vertical = 9.dp)
                    .testTag("blend_invite_code_short")) {
                    Text("Code  $shortCode", color = Color.White,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Medium, maxLines = 1)
                }
            }
            Spacer(Modifier.height(32.dp))
            Text("Got an invite code?", color = CDim,
                fontSize = 13.sp, fontWeight = FontWeight.Medium)
            Spacer(Modifier.height(10.dp))
            Row(Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) {
                    ParityCodeField(codeInput, "Invite code",
                        "blend_accept_input") { codeInput = it }
                }
                PillBtn(if (busy) "Accepting\u2026" else "Accept",
                    active = true,
                    modifier = Modifier.testTag("blend_accept")) {
                    accept()
                }
            }
            Spacer(Modifier.height(20.dp))
            if (!showHandle) {
                Text("Invite by @handle", color = CFaint,
                    fontSize = 13.sp, fontWeight = FontWeight.Medium,
                    modifier = Modifier.clickable { showHandle = true }
                        .padding(vertical = 6.dp)
                        .testTag("blend_invite_handle_toggle"))
            } else {
                Row(Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) {
                        ParityCodeField(handle, "Friend's @handle",
                            "blend_invite_handle") { handle = it }
                    }
                    PillBtn(if (busy) "Sending\u2026" else "Send",
                        modifier = Modifier.testTag("blend_invite_send")) {
                        inviteHandle()
                    }
                }
            }
            if (notice.isNotBlank()) {
                Spacer(Modifier.height(12.dp))
                Text(notice, color = CDim, fontSize = 14.sp,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.testTag("blend_invite_notice"))
            }
            Spacer(Modifier.height(72.dp))
        }
    }
}
