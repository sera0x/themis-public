package app.themis.player

import android.net.Uri
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.roundToLong

private val NoteDim = Color(0xFFAAAAAA)

/**
 * Bundle190 note clips: choose the part (max 30s), preview
 * exactly that part, lyrics beneath. One clip player shared
 * by the composer picker and the note sheet: separate
 * ExoPlayer (main queue/current never replaced), direct-first
 * resolve like Discover preview, proxy only on resolve/open
 * failure, stops at clip end and hands the previous song back.
 */
class NoteClipController internal constructor(
    private val player: ExoPlayer,
    private val start: (Track, Long, Long) -> Unit,
    private val stopFn: (Boolean) -> Unit,
    val playingState: () -> Boolean,
    val positionState: () -> Long,
    val videoIdState: () -> String?,
) {
    val playing: Boolean get() = playingState()
    val positionMs: Long get() = positionState()
    val videoId: String? get() = videoIdState()
    fun play(track: Track, startMs: Long, durationMs: Long) =
        start(track, startMs, durationMs)
    fun stop(resumePrevious: Boolean = true) = stopFn(resumePrevious)
    internal fun release() { player.stop(); player.release() }
}

@Composable
fun rememberNoteClipPlayer(actions: Actions?): NoteClipController {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val player = remember { ExoPlayer.Builder(ctx).build() }
    var playing by remember { mutableStateOf(false) }
    var positionMs by remember { mutableLongStateOf(0L) }
    var videoId by remember { mutableStateOf<String?>(null) }
    var clipStart by remember { mutableLongStateOf(0L) }
    var clipEnd by remember { mutableLongStateOf(0L) }
    var route by remember { mutableStateOf("") }
    var snapWasPlaying by remember { mutableStateOf(false) }
    var snapVideoId by remember { mutableStateOf<String?>(null) }
    var snapTaken by remember { mutableStateOf(false) }
    val latestActions by rememberUpdatedState(actions)

    fun stop(resumePrevious: Boolean) {
        player.stop(); player.clearMediaItems()
        playing = false; videoId = null; route = ""
        val acts = latestActions
        if (resumePrevious && snapTaken && snapWasPlaying &&
            acts != null && acts.currentVideoId == snapVideoId &&
            !acts.playerPlaying) acts.togglePlayer()
        snapTaken = false; snapWasPlaying = false; snapVideoId = null
    }

    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onPlayerError(
                error: androidx.media3.common.PlaybackException) {
                val vid = videoId ?: return
                Api.logProof("note clip error route=$route " +
                    "code=${error.errorCode} vid=$vid")
                if (route == "direct") {
                    route = "proxy"
                    player.setMediaItem(MediaItem.Builder()
                        .setUri(Uri.parse(Api.audioUrl(vid))).build())
                    player.prepare()
                    if (clipStart > 0) player.seekTo(clipStart)
                    player.play(); playing = true
                } else stop(resumePrevious = true)
            }
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (videoId != null) playing = isPlaying
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }
    // Clip clock: publish position, stop exactly at clip end.
    LaunchedEffect(videoId, clipEnd) {
        while (videoId != null) {
            positionMs = player.currentPosition.coerceAtLeast(0L)
            if (clipEnd > 0 && positionMs >= clipEnd &&
                player.playbackState != Player.STATE_IDLE) {
                stop(resumePrevious = true)
                break
            }
            delay(250)
        }
    }
    DisposableEffect(Unit) {
        onDispose {
            val acts = latestActions
            val resume = snapTaken && snapWasPlaying &&
                acts != null &&
                acts.currentVideoId == snapVideoId &&
                !acts.playerPlaying
            player.stop(); player.release()
            if (resume) acts?.togglePlayer()
        }
    }

    fun start(track: Track, startMs: Long, durationMs: Long) {
        val vid = track.videoId?.takeIf { it.isNotBlank() } ?: return
        val acts = latestActions
        if (!snapTaken) {
            snapTaken = true
            snapWasPlaying = acts?.playerPlaying == true
            snapVideoId = acts?.currentVideoId
        }
        if (acts?.playerPlaying == true) acts.togglePlayer()
        clipStart = startMs.coerceAtLeast(0L)
        clipEnd = clipStart +
            durationMs.coerceIn(3_000L, 30_000L)
        positionMs = clipStart
        videoId = vid
        val local = Downloads.localFile(vid)
        if (local != null) {
            route = "local"
            player.setMediaItem(MediaItem.Builder()
                .setUri(Uri.fromFile(local)).build())
            player.prepare()
            if (clipStart > 0) player.seekTo(clipStart)
            player.play(); playing = true
            return
        }
        route = "resolving"
        scope.launch(Dispatchers.IO) {
            val r = runCatching {
                OnDeviceResolver.resolveBlocking(ctx, vid, Api.quality)
            }.getOrNull()
            withContext(Dispatchers.Main) {
                if (videoId != vid) return@withContext
                if (r != null) {
                    route = "direct"
                    val http = DefaultHttpDataSource.Factory()
                        .setDefaultRequestProperties(r.headers)
                        .setConnectTimeoutMs(8_000)
                        .setReadTimeoutMs(15_000)
                    player.setMediaSource(
                        ProgressiveMediaSource.Factory(http)
                            .createMediaSource(
                                MediaItem.fromUri(r.url)))
                } else {
                    route = "proxy"
                    player.setMediaItem(MediaItem.Builder()
                        .setUri(Uri.parse(Api.audioUrl(vid)))
                        .build())
                }
                player.prepare()
                if (clipStart > 0) player.seekTo(clipStart)
                player.play(); playing = true
                Api.logProof("note clip $route vid=$vid " +
                    "start=$clipStart end=$clipEnd")
            }
        }
    }

    return remember(player) {
        NoteClipController(player, ::start, ::stop,
            { playing }, { positionMs }, { videoId })
    }
}

/**
 * Composer clip picker (neat pass): timeline with lyric ticks
 * + filled draggable window (no border), Length 5..30s,
 * Preview plain row, lyric lines in the window beneath —
 * tap a line to start there, active line bold while
 * previewing. No-lyrics track: picker still works.
 */
@Composable
fun NoteClipPicker(
    track: Track,
    clipStartMs: Long,
    clipDurationMs: Long,
    onClipChange: (Long, Long) -> Unit,
    clipPlayer: NoteClipController,
) {
    val totalMs = (track.durationMs ?: 0L).takeIf { it > 0 }
        ?: 240_000L
    var entry by remember(track.videoId) {
        mutableStateOf<LyricsCache.Entry?>(null)
    }
    LaunchedEffect(track.videoId) {
        entry = LyricsCache.load(track)
    }
    val lines = entry?.lines.orEmpty()
        .filter { it.second.isNotBlank() }
    val maxStart = (totalMs - clipDurationMs).coerceAtLeast(0L)
    val start = clipStartMs.coerceIn(0L, maxStart)
    var widthPx by remember { mutableStateOf(1) }
    val previewing = clipPlayer.playing &&
        clipPlayer.videoId == track.videoId
    val pos = if (previewing || clipPlayer.videoId == track.videoId)
        clipPlayer.positionMs else start

    Column(Modifier.fillMaxWidth().testTag("note_clip_picker")) {
        Row(Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically) {
            Text("Choose the part", color = Color.White,
                fontSize = 15.sp, fontWeight = FontWeight.Medium,
                modifier = Modifier.weight(1f))
            Text("${fmtTime(start)} · ${clipDurationMs / 1000}s",
                color = NoteDim, fontSize = 13.sp,
                modifier = Modifier.testTag("note_clip_range"))
        }
        Spacer(Modifier.height(10.dp))
        // Bundle195 waveform picker: bars across the whole
        // track (deterministic per song, lyric-density shaped
        // where lines exist), the chosen window in the THEMIS
        // accent, lyrics beneath. Drag/tap moves the window.
        Box(Modifier.fillMaxWidth().height(56.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(Color(0xFF1C1C21))
            .onSizeChanged { widthPx = it.width.coerceAtLeast(1) }
            .pointerInput(totalMs, clipDurationMs) {
                detectTapGestures { off ->
                    val frac = (off.x / size.width).coerceIn(0f, 1f)
                    val centre = (frac * totalMs).roundToLong()
                    onClipChange(
                        (centre - clipDurationMs / 2)
                            .coerceIn(0L, maxStart),
                        clipDurationMs)
                }
            }
            .pointerInput(totalMs, clipDurationMs) {
                detectDragGestures { change, drag ->
                    change.consume()
                    val delta = (drag.x / size.width * totalMs)
                        .roundToLong()
                    onClipChange(
                        (start + delta).coerceIn(0L, maxStart),
                        clipDurationMs)
                }
            }
            .testTag("note_clip_timeline")) {
            val leftFrac = start.toFloat() / totalMs
            val widthFrac =
                (clipDurationMs.toFloat() / totalMs).coerceIn(0.02f, 1f)
            Canvas(Modifier.fillMaxWidth().fillMaxHeight()
                .testTag("note_clip_waveform")) {
                // ~72 bars; height from a stable per-song hash
                // shaped by nearby lyric lines (denser singing
                // = taller), never random per recompose.
                val bars = 72
                val seedBase = (track.videoId ?: track.id)
                    .hashCode()
                val barW = size.width / bars
                for (i in 0 until bars) {
                    val frac = (i + 0.5f) / bars
                    val atMs = (frac * totalMs).toLong()
                    val nearLines = lines.count {
                        kotlin.math.abs(it.first - atMs) <
                            totalMs / bars * 2 }
                    val hash = kotlin.math.abs(
                        (seedBase * 31 + i * 2654435761L.toInt())
                            % 100) / 100f
                    val hFrac = (0.22f + hash * 0.45f +
                        minOf(nearLines, 3) * 0.11f)
                        .coerceIn(0.15f, 0.95f)
                    val inWindow = frac >= leftFrac &&
                        frac <= leftFrac + widthFrac
                    // THEMIS accent selection: accent bars in
                    // the window, dim bars outside.
                    drawLine(
                        if (inWindow) Color(0xFFF5F5F7)
                        else Color.White.copy(alpha = 0.28f),
                        Offset(barW * (i + 0.5f),
                            size.height * (0.5f - hFrac / 2)),
                        Offset(barW * (i + 0.5f),
                            size.height * (0.5f + hFrac / 2)),
                        strokeWidth = barW * 0.55f,
                        cap = androidx.compose.ui.graphics
                            .StrokeCap.Round)
                }
            }
            Box(Modifier.fillMaxHeight()
                .offset { IntOffset(
                    (leftFrac * widthPx).toInt(), 0) }
                .fillMaxWidth(widthFrac)
                .background(Color(0xFFF5F5F7).copy(alpha = 0.10f))
                .testTag("note_clip_window"))
            // Playhead while previewing.
            if (clipPlayer.videoId == track.videoId) {
                val pf = (pos.toFloat() / totalMs).coerceIn(0f, 1f)
                Box(Modifier.fillMaxHeight().width(2.dp)
                    .offset { IntOffset((pf * widthPx).toInt(), 0) }
                    .background(Color.White))
            }
        }
        Spacer(Modifier.height(6.dp))
        Row(Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically) {
            Text("Length", color = NoteDim, fontSize = 13.sp,
                modifier = Modifier.width(52.dp))
            Slider(
                value = (clipDurationMs / 1000f).coerceIn(5f, 30f),
                onValueChange = { v ->
                    val dur = (v.roundToLong() * 1000L)
                        .coerceIn(5_000L, 30_000L)
                    onClipChange(
                        start.coerceIn(0L,
                            (totalMs - dur).coerceAtLeast(0L)), dur)
                },
                valueRange = 5f..30f, steps = 24,
                colors = SliderDefaults.colors(
                    thumbColor = Color(0xFFF5F5F7),
                    activeTrackColor = Color(0xFFF5F5F7),
                    inactiveTrackColor = Color(0xFF2A2A2E)),
                modifier = Modifier.weight(1f)
                    .testTag("note_clip_length"))
            Text("${clipDurationMs / 1000}s", color = Color.White,
                fontSize = 13.sp,
                modifier = Modifier.width(36.dp))
        }
        // Preview plain row, 44dp thumb target, no pill.
        Box(Modifier.fillMaxWidth().heightIn(min = 44.dp)
            .clickable {
                if (previewing) clipPlayer.stop()
                else clipPlayer.play(track, start, clipDurationMs)
            }
            .testTag("note_clip_preview"),
            contentAlignment = Alignment.CenterStart) {
            Text(if (previewing) "Stop preview"
                 else "Preview clip",
                color = Color.White, fontSize = 15.sp,
                fontWeight = FontWeight.Medium)
        }
        // Lyrics in the window, beneath. Tap = start there.
        val inWindow = lines.filter {
            it.first in start until (start + clipDurationMs)
        }
        if (inWindow.isNotEmpty()) {
            Column(Modifier.fillMaxWidth().heightIn(max = 170.dp)
                .verticalScroll(rememberScrollState())
                .testTag("note_clip_lyrics")) {
                inWindow.forEach { (at, text) ->
                    val active = previewing && pos >= at &&
                        (lines.firstOrNull { it.first > at }
                            ?.first ?: Long.MAX_VALUE) > pos
                    Box(Modifier.fillMaxWidth()
                        .heightIn(min = 34.dp)
                        .clickable {
                            onClipChange(
                                at.coerceIn(0L, maxStart),
                                clipDurationMs)
                        }
                        .padding(vertical = 5.dp),
                        contentAlignment = Alignment.CenterStart) {
                        Text(text,
                            color = if (active) Color.White else NoteDim,
                            fontSize = 14.sp,
                            fontWeight = if (active)
                                FontWeight.Bold
                            else FontWeight.Normal,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
