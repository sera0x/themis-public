package app.themis.player

// Android parity12 (0.4.6): iPhone behaviour reference, Android B Depth
// Dock design, Kubai icons, B/W. Sleep timer, visualizer, crossfeed +
// normalise, privacy, co-sign, rec inbox, share card, blend, collab,
// avatar upload, multi-account, quick actions. No Spotify connect or
// history anywhere: pasted-link import only, unchanged.

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.Icon
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.Visualizer
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.app.ActivityCompat
import androidx.core.content.FileProvider
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.net.URL
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.min
import kotlin.math.sqrt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

// 0.5.25 tokens, same central values as MainActivity (black C,
// text #FFF/#AAA/#8A8A8A). Parity keeps its own prefixed copies.
private val PBg = Color(0xFF121212)
private val PCard = Color(0xFF1A1A1A)
private val PCardRaised = Color(0xFF242424)
private val PHighlight = Color(0xFF242424)
private val PToggleOn = Color(0xFF9A9A9A)
private val PDim = Color(0xFFAAAAAA)
private val PFaint = Color(0xFF8A8A8A)
private val PHairline = Color(0xFF242424)

// ---------------------------------------------------------------- audio state

/** Shared parity audio state: sleep timer, crossfeed/normalise/
 *  visualizer toggles (persisted), live visualizer levels. */
object ParityAudio {
    var sleepUntilMs by mutableLongStateOf(0L)
    var sleepAtTrackEnd by mutableStateOf(false)
    var sleepLabel by mutableStateOf("")
    var crossfeedOn by mutableStateOf(false)
    var normaliseOn by mutableStateOf(false)
    var visualizerOn by mutableStateOf(false)
    var levels by mutableStateOf(FloatArray(24))
    var audioSessionId: Int = 0
    private var visualizer: Visualizer? = null
    private var loudnessEnhancer: LoudnessEnhancer? = null
    private var enhancerSessionId: Int = 0

    /** Real boost for quiet masters, iPhone loudness parity.
     *  Media3 player volume caps at 1 (attenuate only), so the
     *  >1 part of the server factor goes through
     *  LoudnessEnhancer on the playing session: target gain in
     *  millibels = 20*log10(factor)*100, clamped to the server
     *  +9 dB cap. factor <= 1 clears the boost (attenuation is
     *  the caller's player-volume job). Never throws. */
    fun applyLoudnessBoost(factor: Float) {
        runCatching {
            if (audioSessionId == 0) return
            if (loudnessEnhancer == null ||
                enhancerSessionId != audioSessionId) {
                runCatching { loudnessEnhancer?.release() }
                loudnessEnhancer = LoudnessEnhancer(audioSessionId)
                enhancerSessionId = audioSessionId
            }
            val boostDb = if (factor > 1f)
                (20.0 * log10(factor.toDouble())).coerceIn(0.0, 9.0)
            else 0.0
            loudnessEnhancer?.setTargetGain((boostDb * 100).toInt())
            loudnessEnhancer?.enabled = boostDb > 0.0
        }
    }

    fun init(ctx: Context) {
        val p = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
        crossfeedOn = p.getBoolean("parity_crossfeed", false)
        // iPhone parity: normalise ON by default. Real boost now
        // exists (LoudnessEnhancer below), so the 0.5.8
        // attenuate-only default-OFF migration is superseded:
        // v3 turns it back on once; Settings toggle still wins
        // after that.
        if (!p.getBoolean("parity_normalise_v3", false)) {
            p.edit().putBoolean("parity_normalise", true)
                .putBoolean("parity_normalise_v3", true).apply()
        }
        normaliseOn = p.getBoolean("parity_normalise", true)
        visualizerOn = p.getBoolean("parity_visualizer", false)
    }

    fun persist(ctx: Context) {
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE).edit()
            .putBoolean("parity_crossfeed", crossfeedOn)
            .putBoolean("parity_normalise", normaliseOn)
            .putBoolean("parity_visualizer", visualizerOn)
            .apply()
    }

    fun setSleepMinutes(minutes: Int) {
        sleepAtTrackEnd = false
        sleepUntilMs = if (minutes <= 0) 0L
            else System.currentTimeMillis() + minutes * 60_000L
        sleepLabel = if (minutes <= 0) "" else "Sleep in ${minutes}m"
    }

    fun setSleepAtTrackEnd() {
        sleepUntilMs = 0L
        sleepAtTrackEnd = true
        sleepLabel = "Sleep at end of track"
    }

    fun clearSleep() {
        sleepUntilMs = 0L
        sleepAtTrackEnd = false
        sleepLabel = ""
    }

    /** Real FFT levels from the playing session (RECORD_AUDIO). Falls
     *  back silently to flat bars when permission/session missing. */
    fun startVisualizer(ctx: Context) {
        stopVisualizer()
        if (audioSessionId == 0) return
        if (ActivityCompat.checkSelfPermission(ctx,
                Manifest.permission.RECORD_AUDIO) !=
            PackageManager.PERMISSION_GRANTED) return
        runCatching {
            val v = Visualizer(audioSessionId)
            v.captureSize = Visualizer.getCaptureSizeRange()[1]
            v.setDataCaptureListener(object :
                Visualizer.OnDataCaptureListener {
                override fun onWaveFormDataCapture(
                    visualizer: Visualizer?, waveform: ByteArray?,
                    samplingRate: Int) {}
                override fun onFftDataCapture(
                    visualizer: Visualizer?, fft: ByteArray?,
                    samplingRate: Int) {
                    if (fft == null || fft.size < 4) return
                    val bars = FloatArray(24)
                    val bins = fft.size / 2
                    for (b in bars.indices) {
                        // Log-spaced bands, bass left like iPhone.
                        val start = (Math.pow(bins.toDouble(),
                            b / 24.0)).toInt().coerceIn(1, bins - 1)
                        val end = (Math.pow(bins.toDouble(),
                            (b + 1) / 24.0)).toInt().coerceIn(start + 1, bins)
                        var peak = 0f
                        for (i in start until end) {
                            val re = fft[2 * i].toFloat()
                            val im = fft[2 * i + 1].toFloat()
                            peak = maxOf(peak, sqrt(re * re + im * im))
                        }
                        val target = (peak / 90f).coerceIn(0f, 1f)
                        val prev = levels.getOrElse(b) { 0f }
                        // iPhone attack .55 / release .12.
                        bars[b] = if (target > prev)
                            prev + (target - prev) * 0.55f
                        else prev + (target - prev) * 0.12f
                    }
                    levels = bars
                }
            }, Visualizer.getMaxCaptureRate() / 2, false, true)
            v.enabled = true
            visualizer = v
        }
    }

    fun stopVisualizer() {
        runCatching { visualizer?.enabled = false; visualizer?.release() }
        visualizer = null
        levels = FloatArray(24)
    }
}

/** Crossfeed DSP: a little of the other channel, 1ms late, amount 0.3
 *  (iPhone AudioEffects). 16-bit stereo only; anything else passes
 *  through untouched. Live flag check per buffer, so the toggle works
 *  mid-track. */
@UnstableApi
class CrossfeedProcessor : BaseAudioProcessor() {
    private var delayL = ShortArray(0)
    private var delayR = ShortArray(0)
    private var delayPos = 0
    private var stereo16 = false

    override fun onConfigure(
        inputAudioFormat: AudioProcessor.AudioFormat,
    ): AudioProcessor.AudioFormat {
        stereo16 = inputAudioFormat.channelCount == 2 &&
            inputAudioFormat.encoding == C.ENCODING_PCM_16BIT
        if (!stereo16) return AudioProcessor.AudioFormat.NOT_SET
        val frames = maxOf(1, inputAudioFormat.sampleRate / 1000)
        delayL = ShortArray(frames)
        delayR = ShortArray(frames)
        delayPos = 0
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        val out = replaceOutputBuffer(remaining)
        if (!ParityAudio.crossfeedOn || !stereo16) {
            out.put(inputBuffer)
        } else {
            val order = inputBuffer.order()
            inputBuffer.order(ByteOrder.LITTLE_ENDIAN)
            out.order(ByteOrder.LITTLE_ENDIAN)
            while (inputBuffer.remaining() >= 4) {
                val l = inputBuffer.short.toInt()
                val r = inputBuffer.short.toInt()
                val dl = delayL[delayPos].toInt()
                val dr = delayR[delayPos].toInt()
                delayL[delayPos] = l.toShort()
                delayR[delayPos] = r.toShort()
                delayPos = (delayPos + 1) % delayL.size
                val a = 0.3f
                out.putShort(((l + dr * a) / (1f + a)).toInt()
                    .coerceIn(-32768, 32767).toShort())
                out.putShort(((r + dl * a) / (1f + a)).toInt()
                    .coerceIn(-32768, 32767).toShort())
            }
            inputBuffer.order(order)
        }
        out.flip()
    }

    override fun onQueueEndOfStream() { flush() }
    override fun onReset() {
        delayL = ShortArray(0); delayR = ShortArray(0); delayPos = 0
    }
}

@UnstableApi
class ParityRenderersFactory(ctx: Context) : DefaultRenderersFactory(ctx) {
    override fun buildAudioSink(
        context: Context, enableFloatOutput: Boolean,
        enableAudioTrackPlaybackParams: Boolean,
    ): AudioSink = DefaultAudioSink.Builder()
        .setAudioProcessors(arrayOf(CrossfeedProcessor()))
        .setEnableFloatOutput(false)
        .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
        .build()
}

// ---------------------------------------------------------------- quick actions

/** Home-screen long-press actions, iPhone Shortcuts.swift shape:
 *  Play / Add-or-Remove current / Search / Liked Songs. Dynamic
 *  shortcuts rebuilt on track + like change. */
object QuickActions {
    fun update(ctx: Context, track: Track?, liked: Boolean) {
        if (Build.VERSION.SDK_INT < 25) return
        runCatching {
            val sm = ctx.getSystemService(ShortcutManager::class.java)
                ?: return
            fun intent(kind: String) = Intent(ctx, MainActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .putExtra("shortcut_kind", kind)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP)
            fun shortcut(id: String, label: String, kind: String,
                         longLabel: String = label) =
                ShortcutInfo.Builder(ctx, id)
                    .setShortLabel(label)
                    .setLongLabel(longLabel)
                    .setIcon(Icon.createWithResource(
                        ctx, R.mipmap.ic_launcher))
                    .setIntent(intent(kind))
                    .build()
            val items = mutableListOf(
                shortcut("play", "Play", "play"))
            if (track != null) {
                val label = if (liked) "Remove from Liked Songs"
                    else "Add to Liked Songs"
                items += shortcut("like", label, "like",
                    "$label — ${track.title}")
            }
            items += shortcut("search", "Search", "search")
            items += shortcut("liked", "Liked Songs", "liked")
            sm.dynamicShortcuts = items
        }
    }
}

// ---------------------------------------------------------------- accounts

/** Saved accounts: username + session token each. Switching adopts
 *  that account's token into the cookie jar (per-account session
 *  isolation); other cookies are shared and harmless. */
object Accounts {
    data class Saved(val username: String, val token: String)

    fun list(ctx: Context): List<Saved> {
        val raw = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
            .getString("saved_accounts", null) ?: return emptyList()
        val arr = runCatching { JSONArray(raw) }.getOrNull()
            ?: return emptyList()
        return (0 until arr.length()).mapNotNull { i ->
            arr.optJSONObject(i)?.let {
                Saved(it.optString("username"), it.optString("token"))
            }?.takeIf { it.username.isNotBlank() && it.token.isNotBlank() }
        }
    }

    fun save(ctx: Context, username: String, token: String) {
        if (username.isBlank() || token.isBlank()) return
        val next = list(ctx).filter { it.username != username } +
            Saved(username, token)
        write(ctx, next)
    }

    fun remove(ctx: Context, username: String) =
        write(ctx, list(ctx).filter { it.username != username })

    private fun write(ctx: Context, items: List<Saved>) {
        val arr = JSONArray()
        items.forEach {
            arr.put(JSONObject().put("username", it.username)
                .put("token", it.token))
        }
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE).edit()
            .putString("saved_accounts", arr.toString()).apply()
    }
}

// ---------------------------------------------------------------- shared UI

@Composable
fun ParitySwitchRow(title: String, sub: String, checked: Boolean,
                    tag: String, onChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(vertical = 10.dp)) {
        Column(Modifier.weight(1f)) {
            Text(title, color = Color.White, fontWeight = FontWeight.Medium)
            Text(sub, color = PDim, fontSize = 13.sp)
        }
        Switch(checked = checked, onCheckedChange = onChange,
            colors = SwitchDefaults.colors(
                checkedTrackColor = PToggleOn,
                checkedThumbColor = Color.Black,
                uncheckedTrackColor = PHighlight,
                uncheckedThumbColor = PDim,
                uncheckedBorderColor = Color.Transparent),
            modifier = Modifier.testTag(tag))
    }
}

@Composable
fun ParityNavRow(label: String, sub: String, tag: String,
                 onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable { onClick() }
        .padding(horizontal = 18.dp, vertical = 16.dp)
        .testTag(tag),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(label, color = Color.White, fontSize = 16.sp,
                fontWeight = FontWeight.Medium)
            Text(sub, color = PDim, fontSize = 13.sp)
        }
        Text("›", color = PDim, fontSize = 22.sp)
    }
}

@Composable
fun ParityDivider() {
    Box(Modifier.fillMaxWidth().padding(horizontal = 18.dp).height(1.dp)
        .background(PHairline))
}

@Composable
fun ParityCodeField(value: String, hint: String, tag: String,
                    onChange: (String) -> Unit) {
    Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
        .themisSurface(RoundedCornerShape(14.dp), PCardRaised,
            alpha = 0.62f, lighten = 0.22f,
            classicBorder = PHairline)
        .padding(horizontal = 16.dp, vertical = 14.dp)) {
        if (value.isEmpty()) Text(hint, color = PDim, fontSize = 15.sp)
        BasicTextField(value = value, onValueChange = onChange,
            singleLine = true,
            textStyle = TextStyle(color = Color.White, fontSize = 15.sp),
            cursorBrush = SolidColor(Color.White),
            modifier = Modifier.fillMaxWidth().testTag(tag))
    }
}

/** Audio toggles for Settings: crossfeed, normalise, visualizer. */
@Composable
fun ParityAudioSettings() {
    val ctx = LocalContext.current
    val permLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) ParityAudio.startVisualizer(ctx)
    }
    Column(Modifier.testTag("settings_audio_parity")) {
        ParitySwitchRow("Crossfeed",
            "A little of each channel in the other ear, like speakers",
            ParityAudio.crossfeedOn, "settings_crossfeed") {
            ParityAudio.crossfeedOn = it; ParityAudio.persist(ctx)
        }
        ParitySwitchRow("Normalise volume",
            "Quiet and loud songs play at the same level",
            ParityAudio.normaliseOn, "settings_normalise") {
            ParityAudio.normaliseOn = it; ParityAudio.persist(ctx)
        }
        ParitySwitchRow("Visualizer",
            "Live bars in the player that move with the music",
            ParityAudio.visualizerOn, "settings_visualizer") {
            ParityAudio.visualizerOn = it; ParityAudio.persist(ctx)
            if (it) {
                if (ActivityCompat.checkSelfPermission(ctx,
                        Manifest.permission.RECORD_AUDIO) ==
                    PackageManager.PERMISSION_GRANTED)
                    ParityAudio.startVisualizer(ctx)
                else permLauncher.launch(Manifest.permission.RECORD_AUDIO)
            } else ParityAudio.stopVisualizer()
        }
        // Sleep timer lives in Settings (iPhone), not as a player
        // pill (0.5.8). Player overflow menu opens the same dialog.
        var showSleep by remember { mutableStateOf(false) }
        Row(verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth()
                .clickable { showSleep = true }
                .padding(vertical = 10.dp)
                .testTag("settings_sleep")) {
            Column(Modifier.weight(1f)) {
                Text("Sleep timer", color = Color.White,
                    fontWeight = FontWeight.Medium)
                Text(if (ParityAudio.sleepUntilMs > 0 ||
                        ParityAudio.sleepAtTrackEnd)
                        ParityAudio.sleepLabel.ifBlank { "On" }
                    else "Pause playback after a while",
                    color = PDim, fontSize = 13.sp)
            }
            Text("›", color = PDim, fontSize = 22.sp)
        }
        SleepCountdownText()
        if (showSleep) SleepTimerDialog { showSleep = false }
    }
}

/** Sleep timer picker (iPhone: 15/30/45/60 + end of track + off). */
@OptIn(androidx.compose.foundation.layout
    .ExperimentalLayoutApi::class)
@Composable
fun SleepTimerDialog(onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = ThemisAppearance.sheetFill(PCardRaised),
        title = { Text("Sleep timer", color = Color.White,
            fontWeight = FontWeight.Bold) },
        text = {
            // Bundle198 sleep chips: one-tap durations.
            androidx.compose.foundation.layout.FlowRow(
                Modifier.testTag("sleep_timer_sheet"),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (m in listOf(5, 10, 15, 30, 45, 60)) {
                    val selected = ParityAudio.sleepLabel ==
                        "Sleep in ${m}m"
                    Box(Modifier.clip(RoundedCornerShape(99.dp))
                        .background(if (selected) Color.White
                            else PHighlight)
                        .clickable {
                            ParityAudio.setSleepMinutes(m); onDismiss()
                        }
                        .padding(horizontal = 16.dp, vertical = 10.dp)
                        .testTag("sleep_$m")) {
                        Text("${m}m",
                            color = if (selected) Color.Black
                                else Color.White,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium)
                    }
                }
                Box(Modifier.clip(RoundedCornerShape(99.dp))
                    .background(if (ParityAudio.sleepAtTrackEnd)
                        Color.White else PHighlight)
                    .clickable {
                        ParityAudio.setSleepAtTrackEnd(); onDismiss()
                    }
                    .padding(horizontal = 16.dp, vertical = 10.dp)
                    .testTag("sleep_track_end")) {
                    Text("End of track",
                        color = if (ParityAudio.sleepAtTrackEnd)
                            Color.Black else Color.White,
                        fontSize = 15.sp, fontWeight = FontWeight.Medium)
                }
                if (ParityAudio.sleepUntilMs > 0 ||
                    ParityAudio.sleepAtTrackEnd) {
                    Box(Modifier.clip(RoundedCornerShape(99.dp))
                        .background(PHighlight)
                        .clickable {
                            ParityAudio.clearSleep(); onDismiss()
                        }
                        .padding(horizontal = 16.dp, vertical = 10.dp)
                        .testTag("sleep_off")) {
                        Text("Turn off", color = PDim, fontSize = 15.sp,
                            fontWeight = FontWeight.Medium)
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("Done") }
        },
    )
}

/** Live countdown line; recomposes every second while armed. */
@Composable
fun SleepCountdownText() {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(ParityAudio.sleepUntilMs, ParityAudio.sleepAtTrackEnd) {
        while (ParityAudio.sleepUntilMs > System.currentTimeMillis()) {
            now = System.currentTimeMillis(); delay(1000)
        }
        now = System.currentTimeMillis()
    }
    val text = when {
        ParityAudio.sleepAtTrackEnd -> "Pausing at end of track"
        ParityAudio.sleepUntilMs > now -> {
            val s = (ParityAudio.sleepUntilMs - now) / 1000
            "Pausing in %d:%02d".format(s / 60, s % 60)
        }
        else -> ""
    }
    if (text.isNotBlank()) {
        Text(text, color = PDim, fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            modifier = Modifier.testTag("sleep_countdown"))
    }
}

/** B/W visualizer bars; flat when paused, live FFT when playing. */
@Composable
fun VisualizerBars(playing: Boolean, modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    LaunchedEffect(playing, ParityAudio.visualizerOn) {
        if (playing && ParityAudio.visualizerOn)
            ParityAudio.startVisualizer(ctx)
        else ParityAudio.stopVisualizer()
    }
    DisposableEffect(Unit) { onDispose { ParityAudio.stopVisualizer() } }
    val levels = ParityAudio.levels
    Canvas(modifier.fillMaxWidth().height(56.dp)
        .testTag("np_visualizer")) {
        val bars = levels.size
        val slot = size.width / bars
        for (i in 0 until bars) {
            val frac = if (playing) levels[i].coerceIn(0.04f, 1f) else 0.04f
            val h = size.height * frac
            drawRoundRect(
                color = Color.White.copy(alpha = 0.9f),
                topLeft = Offset(i * slot + slot * 0.22f,
                    (size.height - h) / 2f),
                size = Size(slot * 0.56f, h),
                cornerRadius = CornerRadius(slot * 0.28f, slot * 0.28f),
            )
        }
    }
}

// ---------------------------------------------------------------- privacy

/** Privacy settings: visibility toggles from GET /social/privacy
 *  (boolean keys rendered generically so new server keys appear
 *  without an app update) + blocked list with unblock. */
@Composable
fun PrivacyScreen(actions: Actions, onBack: () -> Unit) {
    val scope = rememberCoroutineScope()
    var privacy by remember { mutableStateOf<JSONObject?>(null) }
    var blocked by remember { mutableStateOf<List<String>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching { Api.get("social/privacy") }
                .onSuccess { o ->
                    privacy = o.optJSONObject("privacy") ?: JSONObject()
                    val arr = o.optJSONArray("blocked")
                    blocked = if (arr == null) emptyList()
                        else (0 until arr.length())
                            .mapNotNull { arr.optString(it).ifBlank { null } }
                }
                .onFailure { error = "Could not load privacy settings." }
            loading = false
        }
    }
    LaunchedEffect(Unit) { load() }
    Column(Modifier.fillMaxSize().testTag("privacy_screen")) {
        ScreenTitle("Privacy", "Who can see you on THEMIS", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)) {
            when {
                loading -> Text("Loading…", color = PDim)
                error.isNotBlank() -> {
                    Text(error, color = PDim)
                    Spacer(Modifier.height(12.dp))
                    PillBtn("Retry", active = true) { load() }
                }
                else -> {
                    val p = privacy ?: JSONObject()
                    val boolKeys = p.keys().asSequence()
                        .filter { p.opt(it) is Boolean }.toList()
                    if (boolKeys.isEmpty()) {
                        Text("Your listening stays private until you " +
                            "follow someone or share a song.",
                            color = PDim, fontSize = 14.sp)
                    }
                    Column(Modifier.clip(RoundedCornerShape(16.dp))
                        .background(PCard).padding(horizontal = 18.dp)) {
                        for (key in boolKeys) {
                            var on by remember(key, p.optBoolean(key)) {
                                mutableStateOf(p.optBoolean(key))
                            }
                            ParitySwitchRow(
                                key.replace('_', ' ')
                                    .replaceFirstChar { it.uppercase() },
                                "Visibility setting",
                                on, "privacy_$key") { v ->
                                on = v
                                scope.launch {
                                    runCatching {
                                        Api.post("social/privacy",
                                            JSONObject().put(key, v))
                                    }.onFailure {
                                        on = !v
                                        actions.toast(
                                            "Could not save that setting")
                                    }
                                }
                            }
                        }
                    }
                    Spacer(Modifier.height(24.dp))
                    Text("Blocked", color = Color.White, fontSize = 18.sp,
                        fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(8.dp))
                    if (blocked.isEmpty()) {
                        Text("Nobody blocked.", color = PDim, fontSize = 14.sp,
                            modifier = Modifier.testTag("privacy_blocked_empty"))
                    }
                    for (handle in blocked) {
                        Row(verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.fillMaxWidth()
                                .padding(vertical = 8.dp)) {
                            Text("@$handle", color = Color.White,
                                modifier = Modifier.weight(1f))
                            PillBtn("Unblock", compact = true,
                                modifier = Modifier.testTag("unblock_$handle")) {
                                scope.launch {
                                    runCatching { Api.block(handle, true) }
                                        .onSuccess { blocked = it }
                                        .onFailure {
                                            actions.toast("Could not unblock")
                                        }
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(32.dp))
        }
    }
}

// ---------------------------------------------------------------- blend

/** Blend / taste match: my code + share, enter a friend's code,
 *  overlap-only result (iPhone TasteMatchView). */
@Composable
fun BlendScreen(initialCode: String, actions: Actions, onBack: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var myCode by remember { mutableStateOf("") }
    var myUrl by remember { mutableStateOf("") }
    var codeInput by remember { mutableStateOf(initialCode) }
    var match by remember { mutableStateOf<JSONObject?>(null) }
    var busy by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf("") }
    fun compare(code: String) {
        if (code.isBlank() || busy) return
        busy = true; notice = ""
        scope.launch {
            runCatching { Api.get("taste/" + code.trim()) }
                .onSuccess { match = it }
                .onFailure { notice = "That code did not match anyone." }
            busy = false
        }
    }
    LaunchedEffect(Unit) {
        runCatching { Api.post("taste/link") }.onSuccess {
            myCode = it.optString("code"); myUrl = it.optString("url")
        }
        if (initialCode.isNotBlank()) compare(initialCode)
    }
    Column(Modifier.fillMaxSize().testTag("blend_screen")) {
        ScreenTitle("Blend", "Compare taste with a friend", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)) {
            Column(Modifier.clip(RoundedCornerShape(16.dp))
                .background(PCard).padding(18.dp)) {
                Text("Your code", color = PDim, fontSize = 13.sp)
                Text(myCode.ifBlank { "…" }.let { if (it.length > 12) it.take(8) + "\u2026" else it }, color = Color.White,
                    fontSize = 28.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.testTag("blend_my_code"))
                Spacer(Modifier.height(10.dp))
                PillBtn("Share my blend link", active = true,
                    modifier = Modifier.testTag("blend_share")) {
                    shareText(ctx, "Blend with me on THEMIS: " +
                        myUrl.ifBlank { "$BASE/s/taste?code=$myCode" } +
                        "\nInvite code: $myCode")
                }
            }
            Spacer(Modifier.height(20.dp))
            Text("Got a friend's code?", color = Color.White,
                fontWeight = FontWeight.Medium)
            Spacer(Modifier.height(10.dp))
            ParityCodeField(codeInput, "Enter code", "blend_code_input") {
                codeInput = it
            }
            Spacer(Modifier.height(12.dp))
            PillBtn(if (busy) "Comparing…" else "Compare taste",
                active = true, modifier = Modifier.testTag("blend_compare")) {
                compare(codeInput)
            }
            if (notice.isNotBlank()) {
                Spacer(Modifier.height(10.dp))
                Text(notice, color = PDim, fontSize = 14.sp)
            }
            match?.let { m ->
                Spacer(Modifier.height(24.dp))
                Column(Modifier.clip(RoundedCornerShape(16.dp))
                    .background(PCard).padding(18.dp)
                    .testTag("blend_result")) {
                    val score = m.optInt("score", -1)
                    if (score >= 0) Text("$score%", color = Color.White,
                        fontSize = 44.sp, fontWeight = FontWeight.Bold)
                    Text(m.optString("label").ifBlank { "Taste match" },
                        color = Color.White, fontSize = 17.sp,
                        fontWeight = FontWeight.Medium)
                    Text("with " + m.optString("with"), color = PDim,
                        fontSize = 14.sp)
                    Spacer(Modifier.height(12.dp))
                    Text("${m.optInt("shared_artist_count")} shared artists" +
                        " · ${m.optInt("shared_track_count")} shared songs",
                        color = PDim, fontSize = 14.sp)
                    val artists = m.optJSONArray("shared_artists")
                    if (artists != null && artists.length() > 0) {
                        Spacer(Modifier.height(12.dp))
                        Text("You both listen to", color = Color.White,
                            fontWeight = FontWeight.Medium)
                        for (i in 0 until min(artists.length(), 8)) {
                            Text(artists.optString(i), color = PDim,
                                fontSize = 14.sp,
                                modifier = Modifier.padding(top = 4.dp))
                        }
                    }
                }
                val shared = m.optJSONArray("shared_tracks").tracks()
                if (shared.isNotEmpty()) {
                    Spacer(Modifier.height(16.dp))
                    Text("Songs you both love", color = Color.White,
                        fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    shared.take(10).forEachIndexed { i, t ->
                        TrackRow(t, actions,
                            onClick = { actions.playQueue(shared, i) })
                    }
                }
            }
            Spacer(Modifier.height(32.dp))
        }
    }
}

// ---------------------------------------------------------------- collab

/** Collab playlist join-by-code (iPhone CollabJoinView): preview,
 *  join, then it lands in Library where members add songs. Invite
 *  sharing lives on the playlist screen. */
@Composable
fun CollabScreen(initialCode: String, actions: Actions, onBack: () -> Unit) {
    val scope = rememberCoroutineScope()
    var codeInput by remember { mutableStateOf(initialCode) }
    var preview by remember { mutableStateOf<JSONObject?>(null) }
    var busy by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf("") }
    fun look(code: String) {
        if (code.isBlank() || busy) return
        busy = true; notice = ""
        scope.launch {
            runCatching { Api.get("collab/" + code.trim()) }
                .onSuccess { preview = it }
                .onFailure { notice = "No collab playlist with that code." }
            busy = false
        }
    }
    LaunchedEffect(Unit) { if (initialCode.isNotBlank()) look(initialCode) }
    Column(Modifier.fillMaxSize().testTag("collab_screen")) {
        ScreenTitle("Collab playlist", "Build a playlist together", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)) {
            Text("Enter an invite code", color = Color.White,
                fontWeight = FontWeight.Medium)
            Spacer(Modifier.height(10.dp))
            ParityCodeField(codeInput, "Invite code", "collab_code_input") {
                codeInput = it
            }
            Spacer(Modifier.height(12.dp))
            PillBtn(if (busy) "Looking…" else "Find playlist", active = true,
                modifier = Modifier.testTag("collab_find")) {
                look(codeInput)
            }
            if (notice.isNotBlank()) {
                Spacer(Modifier.height(10.dp))
                Text(notice, color = PDim, fontSize = 14.sp)
            }
            preview?.let { p ->
                Spacer(Modifier.height(24.dp))
                Column(Modifier.clip(RoundedCornerShape(16.dp))
                    .background(PCard).padding(18.dp)
                    .testTag("collab_preview")) {
                    Text(p.optString("name").ifBlank { "Collab playlist" },
                        color = Color.White, fontSize = 22.sp,
                        fontWeight = FontWeight.Bold)
                    Text("${p.optInt("count")} songs · by " +
                        p.optString("curator"), color = PDim, fontSize = 14.sp)
                    Spacer(Modifier.height(14.dp))
                    if (p.optBoolean("joined")) {
                        Text("You are already in. Find it in your Library.",
                            color = PDim, fontSize = 14.sp)
                    } else {
                        PillBtn("Join playlist", active = true,
                            modifier = Modifier.testTag("collab_join")) {
                            scope.launch {
                                runCatching {
                                    Api.post("collab/join", JSONObject()
                                        .put("code", codeInput.trim()))
                                }.onSuccess {
                                    actions.toast("Joined — find it in Library")
                                    onBack()
                                }.onFailure {
                                    actions.toast("Could not join")
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(20.dp))
            Text("Everyone who joins can add songs.",
                color = PDim, fontSize = 14.sp)
            Spacer(Modifier.height(32.dp))
        }
    }
}

// ---------------------------------------------------------------- rec inbox

/** Recommendations inbox: songs friends sent you (with their note),
 *  like + play in place; sent list below. Send side shipped 0.4.5. */
@Composable
fun RecsScreen(actions: Actions, onBack: () -> Unit) {
    var received by remember { mutableStateOf<List<RecItem>>(emptyList()) }
    var sent by remember { mutableStateOf<List<RecItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    fun load() {
        loading = true; error = ""
    }
    LaunchedEffect(Unit) {
        runCatching { Api.recs() }
            .onSuccess { received = it.first; sent = it.second }
            .onFailure { error = "Could not load recommendations." }
        loading = false
    }
    Column(Modifier.fillMaxSize().testTag("recs_screen")) {
        ScreenTitle("Recommendations", "Songs friends sent you", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())) {
            when {
                loading -> Text("Loading…", color = PDim,
                    modifier = Modifier.padding(horizontal = 16.dp))
                error.isNotBlank() -> Text(error, color = PDim,
                    modifier = Modifier.padding(horizontal = 16.dp))
                received.isEmpty() && sent.isEmpty() -> Text(
                    "Nothing yet.",
                    color = PDim, fontSize = 14.sp,
                    modifier = Modifier.padding(horizontal = 16.dp)
                        .testTag("recs_empty"))
            }
            if (received.isNotEmpty()) {
                Text("Sent to you", color = Color.White, fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 16.dp,
                        vertical = 10.dp))
                received.forEachIndexed { i, rec ->
                    Column(Modifier.padding(horizontal = 16.dp)
                        .testTag("rec_received_${rec.id}")) {
                        Text("From ${rec.fromName}", color = PDim,
                            fontSize = 13.sp, fontWeight = FontWeight.Medium)
                        if (rec.note.isNotBlank()) Text(
                            "“${rec.note}”", color = Color.White,
                            fontSize = 14.sp)
                    }
                    TrackRow(rec.track, actions, onClick = {
                        actions.playQueue(received.map { it.track }, i)
                    })
                }
            }
            if (sent.isNotEmpty()) {
                Text("You sent", color = Color.White, fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 16.dp,
                        vertical = 10.dp))
                sent.forEachIndexed { i, rec ->
                    Column(Modifier.padding(horizontal = 16.dp)
                        .testTag("rec_sent_${rec.id}")) {
                        Text("To ${rec.toName}" +
                            if (rec.state.isNotBlank())
                                " · ${rec.state}" else "",
                            color = PDim, fontSize = 13.sp,
                            fontWeight = FontWeight.Medium)
                        if (rec.note.isNotBlank()) Text(
                            "“${rec.note}”", color = Color.White,
                            fontSize = 14.sp)
                    }
                    TrackRow(rec.track, actions, onClick = {
                        actions.playQueue(sent.map { it.track }, i)
                    })
                }
            }
            Spacer(Modifier.height(32.dp))
        }
    }
}

// ---------------------------------------------------------------- share sheet

/** Track sheet (prepared, unshipped): the iPhone TrackActionSheet
 *  rows exactly -- same order, labels and subtitles as
 *  native/THEMIS/TrackActions.swift -- inside the Android sheet
 *  container (ModalBottomSheet, PCardRaised following
 *  Appearance Glass/Classic, B Depth Dock identity).
 *  Excel, 0.5.8: "Why is it different from iPhone". The old Android
 *  sheet was a share-only subset with trailing Save labels, theme
 *  circles + "Black" in the sheet, a "Share" header word and a
 *  co-sign footer row; none of that is on iPhone, so none of it is
 *  here. Export themes + Save live behind the Share artwork /
 *  story / lyrics tap, in the card preview -- the iPhone shape
 *  (ShareCenter preview: card first, recolour dots, Save or Share).
 *
 *  Rows wired to existing Android actions: queue / play next /
 *  like (Actions), add to playlist (AddToPlaylistSheet), download
 *  (Downloads, same states as DownloadMenuItem), don't recommend
 *  (POST events dont_recommend, as in Discover), go to artist
 *  (Actions.openArtist), co-sign (POST social/cosign, the iPhone
 *  endpoint; Android's old co-sign was only a like), send to a
 *  friend (SendToFriendSheet), artwork / story / lyrics exports
 *  (existing renderers), copy link (ShareLinks + copyLink).
 *  Known gaps, not faked: Song page has no Android destination
 *  (no SongPageView equivalent; only songBubbles data exists), and
 *  Bundle193: Translate lyrics moved to Settings (toggle +
 *  language there, LyricsPanel reads the prefs); it is no
 *  longer in this ... menu. Meanings stays here. */

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun ShareSheet(track: Track, actions: Actions,
               startAtPoster: Boolean = false,
               // Bundle189: lines picked in the lyrics panel;
               // non-empty opens straight on the lyrics poster
               // rendered from exactly those lines.
               lyricLines: List<String> = emptyList(),
               onDismiss: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var sendToFriend by remember { mutableStateOf(false) }
    var addToPlaylist by remember { mutableStateOf(false) }
    // Export preview behind the artwork / story / lyrics tap
    // (iPhone SharePreview), never theme circles in the sheet.
    // Bundle187: null = track actions, "poster"/"lyrics" =
    // full-bleed share poster (swipe between them).
    // Bundle188: explicit Share entries start at the poster
    // (one tap, iOS parity); menu entries start at null.
    // Keyed on track + start stage so a reopened sheet never
    // inherits the last stage.
    var exportKind by remember(track.videoId, startAtPoster,
        lyricLines) {
        mutableStateOf<String?>(
            if (lyricLines.isNotEmpty()) "lyrics"
            else if (startAtPoster) "poster" else null)
    }
    var previewBmp by remember { mutableStateOf<Bitmap?>(null) }
    var exportBusy by remember { mutableStateOf(false) }
    // Save-image feedback, same shape as copy link: tick + "Saved" 2s.
    var imageSaved by remember { mutableStateOf(false) }
    // iOS linkCopied: target flips to checkmark + "Copied".
    var linkCopied by remember { mutableStateOf(false) }
    LaunchedEffect(linkCopied) {
        if (linkCopied) {
            kotlinx.coroutines.delay(2000)
            linkCopied = false
        }
    }
    LaunchedEffect(imageSaved) {
        if (imageSaved) {
            kotlinx.coroutines.delay(2000)
            imageSaved = false
        }
    }

    // Lyrics rows consult real availability (iPhone
    // LyricsAvailability): unknown = shown disabled "Checking for
    // lyrics…", no lyrics = hidden entirely, has lyrics = live.
    // A failed fetch stays unknown, never a wrong "no lyrics".
    var lyricsState by remember(track.videoId) {
        mutableStateOf(
            if (track.videoId.isNullOrBlank()) "none" else "unknown")
    }
    LaunchedEffect(track.videoId) {
        if (lyricsState != "unknown") return@LaunchedEffect
        val entry = LyricsCache.load(track) ?: return@LaunchedEffect
        lyricsState = if (entry.lines.isNotEmpty() ||
            !entry.plain.isNullOrBlank()) "has" else "none"
    }

    // Meanings switch (iPhone LyricsSettings): on by
    // default. Bundle193: Translate lyrics is in Settings
    // now, not this menu.
    val prefs = remember {
        ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
    }
    var meaningsOn by remember {
        mutableStateOf(prefs.getBoolean("lyricsMeaningsOn", true))
    }

    val liked = track.videoId != null && track.videoId in actions.likedIds
    val downloadRecords by Downloads.records.collectAsState()
    val download = downloadRecords.firstOrNull { it.key == track.videoId }
    val downloaded = Downloads.isDownloaded(track.videoId)
    // iPhone download row disables offline ("needs internet").
    val offline = remember {
        runCatching {
            val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE)
                as android.net.ConnectivityManager
            cm.activeNetwork == null
        }.getOrDefault(false)
    }

    // Render the export preview when a kind is picked (and re-render
    // the lyrics card when its theme dot changes, iPhone
    // recolourPreview). Artwork/story keep their fixed Spine/black
    // render; only the lyrics card is themed on Android.
    LaunchedEffect(exportKind) {
        if (exportKind == null) {
            previewBmp = null; return@LaunchedEffect
        }
        val kind = exportKind!!
        exportBusy = true
        previewBmp = withContext(Dispatchers.IO) {
            runCatching {
                if (kind == "lyrics")
                    renderLyricsPoster(ctx, track, lyricLines)
                else renderSongPoster(ctx, track)
            }.getOrNull()
        }
        exportBusy = false
        if (previewBmp == null)
            actions.toast("Could not make that image. Try again.")
    }

    fun shareToTarget(target: String) {
        val bmp = previewBmp ?: return
        scope.launch {
            val ok = withContext(Dispatchers.IO) {
                runCatching {
                    sharePosterToTarget(ctx, bmp,
                        "${cleanShareTitle(track.title)} — " +
                            track.displayArtist,
                        ShareLinks.track(track), target)
                }.getOrDefault(false)
            }
            when {
                target == "copy" && ok -> {
                    linkCopied = true
                    actions.toast("Link copied.")
                }
                target == "save" && ok -> {
                    imageSaved = true
                    actions.toast("Saved to Pictures/THEMIS")
                }
                !ok -> actions.toast("Could not share that image")
            }
        }
    }

    val sheetState = androidx.compose.material3.rememberModalBottomSheetState(
        skipPartiallyExpanded = true)
    androidx.compose.material3.ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        // Bundle188: poster stage is a plain sheet (solid
        // #121212, Glass and Classic, no glass fill/border).
        // Bundle193: the actions (... menu) stage uses the
        // exact menu glass material (menuFill #1A1A1A@0.82
        // in Glass, solid in Classic) -- was sheetFill
        // black opaque, mismatching the glass rows/menus.
        containerColor = if (exportKind == null)
            ThemisAppearance.menuFill(PCardRaised) else PBg,
        contentColor = Color.White,
        scrimColor = Color.Black.copy(alpha = 0.62f),
        dragHandle = {
            Box(Modifier.padding(top = 10.dp)
                .size(width = 36.dp, height = 4.dp)
                .clip(RoundedCornerShape(99.dp))
                .background(Color.White.copy(alpha = 0.25f)))
        },
        modifier = Modifier.testTag("share_sheet"),
    ) {
        // Bundle189: track-actions stage carries the sheet
        // dock footer (mini + tab row, nav inset inside the
        // tab bar); poster/lyrics share stages keep the plain
        // navigation pad and stay dock-free (share exception).
        Column(Modifier.fillMaxWidth().then(
            if (exportKind == null) Modifier
            else Modifier.navigationBarsPadding())) {
            // Header: cover + title + artist, no "Share" word
            // (iPhone TrackActionSheet header).
            // Bundle187: header is its own glass row (Classic flat
            // #1a1a1a), clean title.
            // Bundle188: menu stage only -- the plain share
            // sheet has no glass header row (iOS parity).
            // Bundle193: header row = exact same menu glass
            // material as the panel/dropdowns (menuFill +
            // white 0.08 hairline); themisSurface had gone
            // solid black opaque in bundle192.
            if (exportKind == null) Row(Modifier.fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(top = 14.dp, bottom = 10.dp)
                .clip(RoundedCornerShape(16.dp))
                .background(ThemisAppearance.menuFill(PCard))
                .border(1.dp, ThemisAppearance.menuBorder(),
                    RoundedCornerShape(16.dp))
                .padding(horizontal = 12.dp, vertical = 10.dp)
                .testTag("track_sheet_header"),
                verticalAlignment = Alignment.CenterVertically) {
                Cover(track.art(240), Modifier.size(46.dp), radius = 6,
                    desc = track.title, border = false)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(cleanShareTitle(track.title),
                        color = Color.White, fontSize = 16.sp,
                        fontWeight = FontWeight.Medium, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Text(track.displayArtist, color = PDim,
                        fontSize = 13.sp, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                }
            }

            // iPhone row(): 55 tall, 18 icon in a 24 slot, 15 medium
            // title, 11.5 dim subtitle, checkmark when checked,
            // disabled dimmed. Kubai icons are the equivalents.
            @Composable
            fun TrackRow(
                icon: androidx.compose.ui.graphics.vector.ImageVector,
                title: String, subtitle: String?, tag: String,
                checked: Boolean = false, disabled: Boolean = false,
                onTap: () -> Unit,
            ) {
                Row(Modifier.fillMaxWidth().height(55.dp)
                    .clickable(enabled = !disabled) { onTap() }
                    .padding(horizontal = 16.dp)
                    .testTag(tag),
                    verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.width(24.dp),
                        contentAlignment = Alignment.Center) {
                        androidx.compose.material3.Icon(icon, null,
                            tint = if (disabled) PDim else Color.White,
                            modifier = Modifier.size(18.dp))
                    }
                    Spacer(Modifier.width(14.dp))
                    Column(Modifier.weight(1f)) {
                        Text(title,
                            color = if (disabled) PDim else Color.White,
                            fontSize = 15.sp, fontWeight = FontWeight.Medium,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (!subtitle.isNullOrEmpty()) {
                            Text(subtitle, color = PDim, fontSize = 12.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                        }
                    }
                    if (checked) {
                        Spacer(Modifier.width(8.dp))
                        androidx.compose.material3.Icon(KubaiIcons.Check,
                            null, tint = Color.White,
                            modifier = Modifier.size(18.dp))
                    }
                }
            }

            Column(Modifier.fillMaxWidth()
                .heightIn(max = if (exportKind == null) 440.dp else 560.dp)
                .verticalScroll(rememberScrollState())) {
                if (exportKind == null) {
                    // Bundle187: single Share row first; artwork /
                    // lyrics / copy live inside the share sheet.
                    TrackRow(KubaiIcons.Share, "Share",
                        null, "track_share") {
                        exportKind = "poster"
                    }
                    TrackRow(KubaiIcons.Plus, "Add to queue",
                        "end of queue", "track_add_queue") {
                        actions.addToQueue(track); onDismiss()
                    }
                    TrackRow(KubaiIcons.SkipForward, "Play next",
                        "up next", "track_play_next") {
                        actions.playNext(track); onDismiss()
                    }
                    TrackRow(
                        if (liked) KubaiIcons.HeartFilled
                        else KubaiIcons.Heart,
                        if (liked) "Remove from Liked Songs" else "Like",
                        null, "track_like") {
                        actions.toggleLike(track)
                    }
                    TrackRow(KubaiIcons.CirclePlus, "Add to playlist",
                        null, "track_add_playlist") {
                        addToPlaylist = true
                    }
                    if (downloaded || download?.status ==
                        DownloadStatus.DONE) {
                        val bytes = download?.bytesDownloaded?.takeIf { it > 0 }
                            ?: Downloads.localFile(track.videoId)
                                ?.length() ?: 0L
                        TrackRow(KubaiIcons.Download, "Remove download",
                            fmtBytes(bytes), "track_remove_download") {
                            track.videoId?.let { Downloads.remove(it) }
                            actions.toast("Download removed.")
                        }
                    } else {
                        // iPhone menuLabel(for:) wording; the tap keeps
                        // Android DownloadMenuItem semantics
                        // (pause / resume / retry by state).
                        val label = when (download?.status) {
                            DownloadStatus.QUEUED -> "Queued for download"
                            DownloadStatus.DOWNLOADING ->
                                if (download.percent > 0)
                                    "Downloading… ${download.percent}%"
                                else "Preparing download…"
                            DownloadStatus.PAUSED -> "Resume download"
                            DownloadStatus.ERROR -> "Retry download"
                            else -> "Download"
                        }
                        TrackRow(KubaiIcons.Download, label,
                            if (offline) "needs internet"
                            else "keep offline",
                            "track_download", disabled = offline) {
                            val key = track.videoId
                            when (download?.status) {
                                null -> {
                                    Downloads.enqueue(track)
                                    actions.toast("Downloading…")
                                    onDismiss()
                                }
                                DownloadStatus.QUEUED,
                                DownloadStatus.DOWNLOADING -> {
                                    if (key != null) Downloads.pause(key)
                                    actions.toast("Download paused")
                                }
                                DownloadStatus.PAUSED,
                                DownloadStatus.ERROR -> {
                                    if (key != null) Downloads.resume(key)
                                    actions.toast("Downloading…")
                                    onDismiss()
                                }
                                DownloadStatus.DONE -> Unit
                            }
                        }
                    }
                    TrackRow(KubaiIcons.X, "Don't recommend this song",
                        null, "track_dont_recommend") {
                        // Same POST Discover's Don't recommend sends.
                        // iPhone also drops the song from the local
                        // queue; Android has no queue-edit action in
                        // Actions, so that part is a listed gap.
                        scope.launch {
                            runCatching {
                                Api.post("events", JSONObject()
                                    .put("video_id", track.videoId)
                                    .put("kind", "dont_recommend"))
                            }
                        }
                        actions.toast("Won't recommend this song")
                        onDismiss()
                    }
                    // Song page row removed 0.5.13: no Android
                    // destination exists, and a disabled row in
                    // the sheet read as broken. Re-add wired
                    // when a Dest.SongPage lands.
                    TrackRow(KubaiIcons.UserRound, "Go to artist",
                        null, "track_go_artist") {
                        actions.openArtist(track.displayArtist)
                        onDismiss()
                    }
                    TrackRow(KubaiIcons.Flame, "Co-sign",
                        "put it on your people's radar",
                        "track_cosign") {
                        // The iPhone endpoint (POST social/cosign),
                        // not the old Android like-only co-sign.
                        scope.launch {
                            runCatching {
                                Api.post("social/cosign", JSONObject()
                                    .put("track", JSONObject()
                                        .put("video_id", track.videoId ?: "")
                                        .put("title", track.title)
                                        .put("artist", track.displayArtist)
                                        .put("album", track.album ?: "")
                                        .put("duration_ms",
                                            track.durationMs ?: 0L)
                                        .put("thumbnail",
                                            track.thumbnail ?: "")
                                        .put("thumbnail_hd",
                                            track.thumbnailHd ?: ""))
                                    .put("reason", "on repeat"))
                            }.onSuccess { actions.toast("Co-signed") }
                                .onFailure {
                                    actions.toast(
                                        "Could not co-sign. Try again.")
                                }
                        }
                        onDismiss()
                    }
                    TrackRow(KubaiIcons.MessageCircle,
                        "Send to a friend", null, "share_send_friend") {
                        sendToFriend = true
                    }
                    if (lyricsState != "none") {
                        val checking = lyricsState != "has"
                        // Bundle193: no Translate lyrics
                        // row here -- Settings owns the
                        // toggle + language select.
                        TrackRow(KubaiIcons.Flame, "Meanings",
                            when {
                                checking -> "Checking for lyrics…"
                                meaningsOn -> "AI-generated · On"
                                else -> "AI-generated line meanings"
                            },
                            "share_meanings", checked = meaningsOn,
                            disabled = checking) {
                            meaningsOn = !meaningsOn
                            prefs.edit()
                                .putBoolean("lyricsMeaningsOn", meaningsOn)
                                .apply()
                        }
                    }
                } else {
                    // Bundle187 share sheet: full-bleed poster
                    // preview sharp-edged, swipe left = lyrics
                    // poster / right = song poster, ONLY a small
                    // dim swipe hint under the card (no pill, no
                    // dots, no Song/Lyrics labels), 6 targets.
                    val kind = exportKind!!
                    Column(Modifier.fillMaxWidth()
                        .padding(horizontal = 16.dp)
                        .testTag("export_preview")) {
                        val bmp = previewBmp
                        // iOS card frame height 330, sharp
                        // edges, centred (was full-width tall).
                        Box(Modifier.height(330.dp)
                            .aspectRatio(1080f / 1350f)
                            .align(Alignment.CenterHorizontally)
                            .pointerInput(kind, lyricsState) {
                                val threshold = 40.dp.toPx()
                                var totalX = 0f
                                detectHorizontalDragGestures(
                                    onDragStart = { totalX = 0f },
                                    onDragEnd = {
                                        when {
                                            totalX < -threshold &&
                                                kind == "poster" -> {
                                                if (lyricsState == "has")
                                                    exportKind =
                                                        "lyrics"
                                                else actions.toast(
                                                    "No lyrics for " +
                                                        "this song yet")
                                            }
                                            totalX > threshold &&
                                                kind == "lyrics" ->
                                                exportKind = "poster"
                                        }
                                        totalX = 0f
                                    },
                                    onDragCancel = { totalX = 0f },
                                ) { change, amount ->
                                    change.consume()
                                    totalX += amount
                                }
                            }
                            .testTag("share_poster")) {
                            if (bmp != null) {
                                Image(bmp.asImageBitmap(),
                                    contentDescription =
                                        "Share poster",
                                    modifier = Modifier.fillMaxSize(),
                                    contentScale = ContentScale.Crop)
                            } else {
                                Box(Modifier.fillMaxSize()
                                    .background(PHighlight),
                                    Alignment.Center) {
                                    Text(if (exportBusy) "Making…"
                                        else "Could not make " +
                                            "that image.",
                                        color = PDim, fontSize = 14.sp)
                                }
                            }
                        }
                        Text(if (kind == "lyrics")
                                "Swipe for song"
                            else "Swipe for lyrics",
                            color = PDim, fontSize = 12.5.sp,
                            modifier = Modifier.padding(top = 14.dp)
                                .align(Alignment.CenterHorizontally)
                                .testTag("share_swipe_hint"))
                        // iOS caption: title 17 semibold,
                        // artist 13.5 dim, centred.
                        Text(cleanShareTitle(track.title),
                            color = Color.White, fontSize = 17.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(top = 12.dp)
                                .padding(horizontal = 16.dp)
                                .align(Alignment.CenterHorizontally)
                                .testTag("share_caption_title"))
                        Text(track.displayArtist, color = PDim,
                            fontSize = 13.5.sp, maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(top = 2.dp)
                                .align(Alignment.CenterHorizontally)
                                .testTag("share_caption_sub"))
                        Spacer(Modifier.height(18.dp))
                        PosterTargets(imageSaved, bmp != null,
                            copied = linkCopied) {
                            shareToTarget(it)
                        }
                        // Bundle188: no Back button -- Close
                        // only, menu does not stay underneath.
                    }
                }

                // Close button (iPhone): full-width surface button
                // at the end of the scroll, never a header word.
                Box(Modifier.fillMaxWidth()
                    .padding(horizontal = 16.dp)
                    .padding(top = if (exportKind == null) 14.dp
                        else 6.dp, bottom = 20.dp)
                    .height(50.dp)
                    .then(if (exportKind == null)
                        Modifier.clip(RoundedCornerShape(14.dp))
                            .background(PHighlight)
                        else Modifier)
                    .clickable { onDismiss() }
                    .testTag("track_sheet_close"),
                    Alignment.Center) {
                    Text("Close", color = Color.White, fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold)
                }
            }
            if (exportKind == null) SheetDockFooter(actions, onDismiss)
        }
    }
    if (sendToFriend) SendToFriendSheet(track, actions) {
        sendToFriend = false
    }
    if (addToPlaylist) AddToPlaylistSheet(track, actions) {
        // Back to the track sheet (iPhone picker Done). GAP:
        // AddToPlaylistSheet dismisses the same way after a
        // successful add, and Android cannot tell added from
        // closed, so after adding the track sheet stays up where
        // iPhone closes both -- noted in REPORT.md.
        addToPlaylist = false
    }
}


/** Authenticated cover fetch for export renders (Api.client carries
 *  the session cookie; a bare URL stream 401s on /artwork). */
private fun fetchArt(track: Track, size: Int = 1080): Bitmap? {
    val url = track.art(size) ?: return null
    return runCatching {
        Api.client.newCall(
            okhttp3.Request.Builder().url(url).build()).execute().use { resp ->
            if (!resp.isSuccessful) null
            else resp.body?.byteStream()?.use { BitmapFactory.decodeStream(it) }
        }
    }.getOrNull()
}

/** Bundle187 clean share title: strip "- Official Video" and
 *  bracketed official/video/audio/lyric tags (Hello rule). */
fun cleanShareTitle(t: String): String {
    var s = t.replace(
        Regex("""\s*[-–—]\s*(official\s+)?(music\s+)?(video|audio|lyric(s)?\s+video|visualizer)\s*$""",
            RegexOption.IGNORE_CASE), "")
    s = cleanTitle(s)
    return s.trim().ifBlank { t }
}

private fun posterFonts(ctx: Context):
        Triple<android.graphics.Typeface, android.graphics.Typeface,
            android.graphics.Typeface> {
    fun font(res: Int, fallback: android.graphics.Typeface) =
        runCatching { ctx.resources.getFont(res) }.getOrDefault(fallback)
    return Triple(
        font(R.font.figtree_bold, android.graphics.Typeface.DEFAULT_BOLD),
        font(R.font.figtree_medium, android.graphics.Typeface.DEFAULT),
        font(R.font.figtree_regular, android.graphics.Typeface.DEFAULT))
}

/** Full-bleed poster base 1080x1350 (Excel pick A): HD cover
 *  crop-fills the whole card (1280 fetch, decoded <768 skipped),
 *  black gradient [gradH] tall alpha to 245 pow-1.5, THEMIS
 *  top-left (64,56) 36 bold with shadow, playthemis.xyz
 *  bottom-left. No inset card, no colour field, sharp edges. */
private fun posterBase(ctx: Context, art: Bitmap?,
                       gradH: Int): Pair<Bitmap, AndroidCanvas> {
    val w = 1080; val h = 1350
    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bmp)
    canvas.drawColor(android.graphics.Color.rgb(5, 5, 5))
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    paint.isFilterBitmap = true
    if (art != null && min(art.width, art.height) >= 768) {
        val targetAspect = w.toFloat() / h
        val srcW: Int; val srcH: Int
        if (art.width.toFloat() / art.height > targetAspect) {
            srcH = art.height; srcW = (srcH * targetAspect).toInt()
        } else {
            srcW = art.width; srcH = (srcW / targetAspect).toInt()
        }
        val src = android.graphics.Rect(
            (art.width - srcW) / 2, (art.height - srcH) / 2,
            (art.width + srcW) / 2, (art.height + srcH) / 2)
        canvas.drawBitmap(art, src,
            RectF(0f, 0f, w.toFloat(), h.toFloat()), paint)
    }
    // Gradient alpha 245*(y/gradH)^1.5 approximated with stops.
    val stops = floatArrayOf(0f, 0.25f, 0.5f, 0.75f, 1f)
    val colors = stops.map { f ->
        val a = (245 * Math.pow(f.toDouble(), 1.5)).toInt()
        android.graphics.Color.argb(a, 5, 5, 5)
    }.toIntArray()
    paint.shader = android.graphics.LinearGradient(
        0f, (h - gradH).toFloat(), 0f, h.toFloat(),
        colors, stops, android.graphics.Shader.TileMode.CLAMP)
    canvas.drawRect(0f, (h - gradH).toFloat(), w.toFloat(),
        h.toFloat(), paint)
    paint.shader = null
    val (bold, medium, _) = posterFonts(ctx)
    paint.color = android.graphics.Color.WHITE
    paint.typeface = bold
    paint.textSize = 36f
    paint.setShadowLayer(6f, 2f, 2f,
        android.graphics.Color.argb(200, 0, 0, 0))
    canvas.drawText("T H E M I S", 64f,
        56f - paint.fontMetrics.ascent, paint)
    paint.clearShadowLayer()
    paint.typeface = medium
    paint.textSize = 32f
    paint.color = android.graphics.Color.rgb(167, 167, 167)
    canvas.drawText("playthemis.xyz", 64f,
        (h - 72) - paint.fontMetrics.ascent, paint)
    return bmp to canvas
}

private fun wrapPoster(paint: Paint, text: String, maxW: Float,
                       startSize: Float, maxLines: Int):
        Pair<Float, List<String>> {
    var size = startSize
    while (size > 40f) {
        paint.textSize = size
        val lines = mutableListOf<String>()
        var cur = ""
        for (word in text.split(Regex("\\s+")).filter {
            it.isNotBlank() }) {
            val t = if (cur.isEmpty()) word else "$cur $word"
            if (paint.measureText(t) <= maxW || cur.isEmpty()) cur = t
            else { lines += cur; cur = word }
        }
        if (cur.isNotEmpty()) lines += cur
        if (lines.size <= maxLines) return size to lines
        size -= 6f
    }
    paint.textSize = size
    return size to listOf(ellipsize(text, paint, maxW))
}

private fun drawPosterLines(canvas: AndroidCanvas, paint: Paint,
                            lines: List<String>, x: Float,
                            top: Float, gap: Float = 4f,
                            centered: Boolean = false): Float {
    var y = top
    for (line in lines) {
        paint.setShadowLayer(6f, 0f, 2f,
            android.graphics.Color.argb(200, 0, 0, 0))
        // Bundle189: lyrics block is centered on the 1080 card.
        val lx = if (centered)
            (1080f - paint.measureText(line)) / 2f else x
        canvas.drawText(line, lx, y - paint.fontMetrics.ascent, paint)
        paint.clearShadowLayer()
        y += paint.textSize * 1.08f + gap
    }
    return y - gap
}

/** Song poster 1080x1350: clean title Figtree Bold from 104
 *  shrink max 3 lines in 952, artist Medium 46 under. */
fun renderSongPoster(ctx: Context, track: Track): Bitmap {
    val (bmp, canvas) = posterBase(ctx, fetchArt(track, 1280), 620)
    val (bold, medium, _) = posterFonts(ctx)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    paint.color = android.graphics.Color.WHITE
    paint.typeface = bold
    val title = cleanShareTitle(track.title)
    val (size, lines) = wrapPoster(paint, title, 952f, 104f, 3)
    paint.textSize = size
    val titleH = lines.size * (size * 1.08f + 4f) - 4f
    val top = 1350f - 150f - titleH - 84f
    val bottom = drawPosterLines(canvas, paint, lines, 64f, top)
    paint.typeface = medium
    paint.textSize = 46f
    paint.color = android.graphics.Color.rgb(220, 220, 220)
    canvas.drawText(ellipsize(track.displayArtist, paint, 952f),
        64f, bottom + 22f - paint.fontMetrics.ascent, paint)
    return bmp
}

/** Lyrics export inverted B (Android205, Excel approved;
 *  measured from lyrics-b-inverted.png 1080x1350): black
 *  #0A0A0C / white, THEMIS top-left (72,64) 36 bold, lyrics
 *  top from y186 Bold 76 pitch 1.21x wrap 936 shrink to fit
 *  above the footer, small square cover bottom-left
 *  (72,1110) 168px radius 18 white hairline, title 46 bold +
 *  artist 40 medium beside it. Replaces the classic
 *  full-bleed lyrics poster; the classic song poster stays
 *  the other swipe. [chosen] = lines picked in the lyrics
 *  panel (max 4 consecutive); empty = first 4 (swipe path). */
suspend fun renderLyricsPoster(ctx: Context, track: Track,
        chosen: List<String> = emptyList()): Bitmap {
    val entry = if (chosen.isEmpty())
        LyricsCache.load(track) else null
    val lines = chosen.filter { it.isNotBlank() }.take(4)
        .ifEmpty {
            (entry?.lines?.map { it.second }
                ?.filter { it.isNotBlank() }
                ?: entry?.plain?.lines()
                    ?.filter { it.isNotBlank() }
                ?: emptyList()).take(4)
        }
    val w = 1080; val h = 1350
    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bmp)
    canvas.drawColor(android.graphics.Color.rgb(10, 10, 12))
    val (bold, medium, _) = posterFonts(ctx)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    paint.isFilterBitmap = true
    paint.color = android.graphics.Color.WHITE
    paint.typeface = bold
    paint.textSize = 36f
    canvas.drawText("T H E M I S", 72f,
        64f - paint.fontMetrics.ascent, paint)
    // Lyrics top: wrap each picked line at one common size,
    // shrinking until the block fits 186..1050 (footer 1110).
    val shown = lines.ifEmpty { listOf(cleanShareTitle(track.title)) }
    var size = 76f
    var rows: List<String> = shown
    while (size > 36f) {
        paint.textSize = size
        rows = shown.flatMap { line ->
            val out = mutableListOf<String>()
            var cur = ""
            for (word in line.split(Regex("\\s+"))
                .filter { it.isNotBlank() }) {
                val t = if (cur.isEmpty()) word else "$cur $word"
                if (paint.measureText(t) <= 936f ||
                    cur.isEmpty()) cur = t
                else { out += cur; cur = word }
            }
            if (cur.isNotEmpty()) out += cur
            out.ifEmpty { listOf(line) }
        }
        if (rows.size * size * 1.21f <= 864f) break
        size -= 4f
    }
    paint.textSize = size
    var y = 186f
    for (row in rows) {
        canvas.drawText(row, 72f, y - paint.fontMetrics.ascent, paint)
        y += size * 1.21f
    }
    // Footer: square cover bottom-left, title/artist beside.
    val thumb = 168f; val tx = 72f; val ty = h - 72f - thumb
    val art = fetchArt(track, 480)
    val clip = android.graphics.Path().apply {
        addRoundRect(RectF(tx, ty, tx + thumb, ty + thumb),
            18f, 18f, android.graphics.Path.Direction.CW)
    }
    canvas.save()
    canvas.clipPath(clip)
    if (art != null) {
        val side = min(art.width, art.height)
        val src = android.graphics.Rect(
            (art.width - side) / 2, (art.height - side) / 2,
            (art.width + side) / 2, (art.height + side) / 2)
        canvas.drawBitmap(art, src,
            RectF(tx, ty, tx + thumb, ty + thumb), paint)
    } else {
        paint.color = android.graphics.Color.rgb(26, 26, 30)
        canvas.drawRect(tx, ty, tx + thumb, ty + thumb, paint)
        paint.color = android.graphics.Color.WHITE
    }
    canvas.restore()
    paint.style = Paint.Style.STROKE
    paint.strokeWidth = 2f
    paint.color = android.graphics.Color.argb(200, 255, 255, 255)
    canvas.drawPath(clip, paint)
    paint.style = Paint.Style.FILL
    paint.color = android.graphics.Color.WHITE
    paint.typeface = bold
    paint.textSize = 46f
    val metaX = tx + thumb + 38f
    val metaW = w - metaX - 72f
    canvas.drawText(
        ellipsize(cleanShareTitle(track.title), paint, metaW),
        metaX, ty + 42f - paint.fontMetrics.ascent, paint)
    paint.typeface = medium
    paint.textSize = 40f
    paint.color = android.graphics.Color.rgb(167, 167, 167)
    canvas.drawText(ellipsize(track.displayArtist, paint, metaW),
        metaX, ty + 104f - paint.fontMetrics.ascent, paint)
    return bmp
}

/** Artist poster: same full-bleed language, name + ON THEMIS. */
fun renderArtistPoster(ctx: Context, name: String,
                       artTrack: Track?): Bitmap {
    val (bmp, canvas) = posterBase(ctx,
        artTrack?.let { fetchArt(it, 1280) }, 620)
    val (bold, medium, _) = posterFonts(ctx)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    paint.color = android.graphics.Color.WHITE
    paint.typeface = bold
    val (size, lines) = wrapPoster(paint, name, 952f, 104f, 3)
    paint.textSize = size
    val titleH = lines.size * (size * 1.08f + 4f) - 4f
    val bottom = drawPosterLines(canvas, paint, lines, 64f,
        1350f - 150f - titleH - 84f)
    paint.typeface = medium
    paint.textSize = 40f
    paint.color = android.graphics.Color.rgb(220, 220, 220)
    canvas.drawText("ON THEMIS", 64f,
        bottom + 22f - paint.fontMetrics.ascent, paint)
    return bmp
}

/** Bundle187 share targets. Status is image-only (no caption);
 *  WhatsApp/Stories/Messages carry card+link where the package
 *  exists, else the system chooser. Returns false on failure. */
fun sharePosterToTarget(ctx: Context, bmp: Bitmap, caption: String,
                        link: String, target: String): Boolean {
    if (target == "copy") { copyLink(ctx, link); return true }
    if (target == "save") return saveCardToPictures(ctx, bmp)
    val dir = File(ctx.cacheDir, "share").apply { mkdirs() }
    val file = File(dir, "themis-share.png")
    FileOutputStream(file).use {
        bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
    val uri = FileProvider.getUriForFile(ctx,
        ctx.packageName + ".fileprovider", file)
    fun installed(pkg: String) = runCatching {
        ctx.packageManager.getPackageInfo(pkg, 0); true
    }.getOrDefault(false)
    val pkg = when (target) {
        "whatsapp", "status" -> when {
            installed("com.whatsapp") -> "com.whatsapp"
            installed("com.whatsapp.w4b") -> "com.whatsapp.w4b"
            else -> null
        }
        "stories" -> if (installed("com.instagram.android"))
            "com.instagram.android" else null
        "messages" -> runCatching {
            android.provider.Telephony.Sms
                .getDefaultSmsPackage(ctx)
        }.getOrNull()
        else -> null
    }
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = "image/png"
        putExtra(Intent.EXTRA_STREAM, uri)
        if (target != "status") {
            // Bundle201: image AND link together -- text,
            // subject and ClipData all carry the link so
            // WhatsApp keeps the caption with the poster.
            val text = listOf(caption, link)
                .filter { it.isNotBlank() }.joinToString("\n")
            putExtra(Intent.EXTRA_TEXT, text)
            putExtra(Intent.EXTRA_SUBJECT, text)
            clipData = android.content.ClipData.newUri(
                ctx.contentResolver, "THEMIS share", uri)
        }
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        if (pkg != null) setPackage(pkg)
    }
    // Bundle195: WhatsApp (and the other named targets) open
    // DIRECTLY. The old resolveActivity gate fell back to a
    // chooser wrapping the package-restricted intent, which
    // read as "WhatsApp share opens the share sheet". Try the
    // direct intent first (explicit URI grant for the target
    // package); only a real failure falls back to a chooser
    // with the package restriction cleared.
    if (pkg != null) {
        runCatching {
            ctx.grantUriPermission(pkg, uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val direct = runCatching { ctx.startActivity(intent) }
        if (direct.isSuccess) return true
        intent.setPackage(null)
    }
    return runCatching {
        ctx.startActivity(Intent.createChooser(intent, "Share"))
        true
    }.getOrDefault(false)
}

/** Six targets under the card: Copy link / Save image /
 *  WhatsApp / Stories / Messages / Status. */
@Composable
fun PosterTargets(saved: Boolean, enabled: Boolean,
                  copied: Boolean = false,
                  onTarget: (String) -> Unit) {
    // iOS SharePreviewView targets exact: ONE row of six,
    // 48 circle + 22 glyph + 10.5 medium label, spacing 8,
    // column spacing 6. Copy/Save on Theme.surface #1A1A1A,
    // WhatsApp/Status brand green rgb(.145,.827,.400),
    // Stories the real Instagram gradient, Messages green
    // rgb(.204,.780,.349). Brand glyphs are the same real
    // assets iOS ships (Assets.xcassets @3x), white-tinted.
    // Was 2 rows of text rectangles (lesser Android look).
    data class T(val key: String, val label: String)
    val targets = listOf(
        T("copy", if (copied) "Copied" else "Copy link"),
        T("save", if (saved) "Saved" else "Save"),
        T("whatsapp", "WhatsApp"), T("stories", "Stories"),
        T("messages", "Messages"), T("status", "Status"))
    Row(Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        targets.forEach { t ->
            Column(Modifier.weight(1f)
                .clickable(enabled = enabled) { onTarget(t.key) }
                .testTag("share_target_${t.key}"),
                horizontalAlignment =
                    Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(48.dp).clip(CircleShape)
                    .then(when (t.key) {
                        "whatsapp", "status" -> Modifier.background(
                            Color(0.145f, 0.827f, 0.400f))
                        "messages" -> Modifier.background(
                            Color(0.204f, 0.780f, 0.349f))
                        "stories" -> Modifier.background(
                            Brush.linearGradient(listOf(
                                Color(0.980f, 0.851f, 0.459f),
                                Color(0.980f, 0.494f, 0.118f),
                                Color(0.839f, 0.161f, 0.463f),
                                Color(0.588f, 0.184f, 0.749f),
                                Color(0.310f, 0.357f, 0.839f))))
                        else -> Modifier.background(PCard)
                    }),
                    Alignment.Center) {
                    when (t.key) {
                        "whatsapp", "status" -> Image(
                            bitmap = ShareGlyphs.whatsapp,
                            contentDescription = null,
                            modifier = Modifier.size(22.dp),
                            colorFilter = ColorFilter.tint(
                                Color.White))
                        "stories" -> Image(
                            bitmap = ShareGlyphs.instagram,
                            contentDescription = null,
                            modifier = Modifier.size(22.dp),
                            colorFilter = ColorFilter.tint(
                                Color.White))
                        else -> androidx.compose.material3.Icon(
                            when (t.key) {
                                "copy" -> if (copied)
                                    KubaiIcons.Check
                                    else KubaiIcons.Share2
                                "save" -> if (saved)
                                    KubaiIcons.Check
                                    else KubaiIcons.Download
                                else -> KubaiIcons.MessageCircle
                            }, null, tint = Color.White,
                            modifier = Modifier.size(22.dp))
                    }
                }
                Text(t.label, color = Color.White,
                    fontSize = 10.5.sp,
                    fontWeight = FontWeight.Medium, maxLines = 1)
            }
        }
    }
}

/** Playlist share sheet (bundle187): glass/Classic panel, v4
 *  card preview sharp, same 6 targets, copy = playlist link.
 *  No recolour row. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun PlaylistShareSheet(name: String, tracks: List<Track>,
                       link: String, owner: String?,
                       actions: Actions, onDismiss: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var bmp by remember { mutableStateOf<Bitmap?>(null) }
    var saved by remember { mutableStateOf(false) }
    LaunchedEffect(name, tracks) {
        bmp = withContext(Dispatchers.IO) {
            runCatching { renderPlaylistCard(ctx, name, tracks, owner) }
                .getOrNull()
        }
        if (bmp == null)
            actions.toast("Could not make that image. Try again.")
    }
    androidx.compose.material3.ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = androidx.compose.material3
            .rememberModalBottomSheetState(
                skipPartiallyExpanded = true),
        // Bundle188: plain sheet, solid #121212, no glass.
        containerColor = PBg,
        contentColor = Color.White,
        scrimColor = Color.Black.copy(alpha = 0.62f),
        modifier = Modifier.testTag("playlist_share_sheet"),
    ) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding()
            .padding(horizontal = 16.dp)
            .padding(bottom = 20.dp)) {
            val card = bmp
            if (card != null) {
                Image(card.asImageBitmap(),
                    contentDescription = "Playlist share card",
                    modifier = Modifier.fillMaxWidth()
                        .aspectRatio(1080f / 1920f)
                        .heightIn(max = 520.dp),
                    contentScale = ContentScale.Crop)
            } else {
                Box(Modifier.fillMaxWidth().height(320.dp)
                    .background(PHighlight), Alignment.Center) {
                    Text("Making…", color = PDim, fontSize = 14.sp)
                }
            }
            Spacer(Modifier.height(16.dp))
            PosterTargets(saved, card != null) { target ->
                val b = card ?: return@PosterTargets
                scope.launch {
                    val ok = withContext(Dispatchers.IO) {
                        runCatching {
                            sharePosterToTarget(ctx, b,
                                "$name\nPlaylist · playthemis.xyz",
                                link, target)
                        }.getOrDefault(false)
                    }
                    when {
                        target == "copy" && ok ->
                            actions.toast("Link copied.")
                        target == "save" && ok -> {
                            saved = true
                            actions.toast("Saved to Pictures/THEMIS")
                        }
                        !ok -> actions.toast(
                            "Could not share that image")
                    }
                }
            }
        }
    }
}

/** Artist share sheet: full-bleed artist poster + 6 targets. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun ArtistShareSheet(name: String, artTrack: Track?, link: String,
                     actions: Actions, onDismiss: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var bmp by remember { mutableStateOf<Bitmap?>(null) }
    var saved by remember { mutableStateOf(false) }
    LaunchedEffect(name) {
        bmp = withContext(Dispatchers.IO) {
            runCatching { renderArtistPoster(ctx, name, artTrack) }
                .getOrNull()
        }
        if (bmp == null)
            actions.toast("Could not make that image. Try again.")
    }
    androidx.compose.material3.ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = androidx.compose.material3
            .rememberModalBottomSheetState(
                skipPartiallyExpanded = true),
        // Bundle188: plain sheet, solid #121212, no glass.
        containerColor = PBg,
        contentColor = Color.White,
        scrimColor = Color.Black.copy(alpha = 0.62f),
        modifier = Modifier.testTag("artist_share_sheet"),
    ) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding()
            .padding(horizontal = 16.dp)
            .padding(bottom = 20.dp)) {
            val card = bmp
            if (card != null) {
                Image(card.asImageBitmap(),
                    contentDescription = "Artist share card",
                    modifier = Modifier.fillMaxWidth()
                        .aspectRatio(1080f / 1350f),
                    contentScale = ContentScale.Crop)
            } else {
                Box(Modifier.fillMaxWidth().height(320.dp)
                    .background(PHighlight), Alignment.Center) {
                    Text("Making…", color = PDim, fontSize = 14.sp)
                }
            }
            Spacer(Modifier.height(16.dp))
            PosterTargets(saved, card != null) { target ->
                val b = card ?: return@PosterTargets
                scope.launch {
                    val ok = withContext(Dispatchers.IO) {
                        runCatching {
                            sharePosterToTarget(ctx, b,
                                "$name on THEMIS", link, target)
                        }.getOrDefault(false)
                    }
                    when {
                        target == "copy" && ok ->
                            actions.toast("Link copied.")
                        target == "save" && ok -> {
                            saved = true
                            actions.toast("Saved to Pictures/THEMIS")
                        }
                        !ok -> actions.toast(
                            "Could not share that image")
                    }
                }
            }
        }
    }
}


/** Playlist share art v4 (Excel Dec 27: v3 copied Spotify exact;
 *  THEMIS own single export, proof-playlist-share-v4-*-MOCK.jpg,
 *  generator make_playlist_share_v4.py). 1080x1920: full-bleed
 *  single cover top half (crop-fill, fade to black), black lower
 *  half, huge left playlist name overlapping the fade,
 *  "Playlist by <owner> \u00B7 N songs \u00B7 duration" grey (owner
 *  omitted when unknown), top-4 numbered 01-04 title white /
 *  artist grey with hairlines, vertical letterspaced THEMIS on
 *  the right edge, playthemis.xyz bottom-left. HD rule: fetch
 *  1280, skip art decoded <768px, downscale only. */
fun renderPlaylistCard(ctx: Context, name: String,
                       tracks: List<Track>,
                       owner: String? = null): Bitmap {
    // Figtree (mock weights 700/500/400); system fallback if the
    // build-fetched res/font is unavailable.
    fun font(res: Int, fallback: android.graphics.Typeface) =
        runCatching { ctx.resources.getFont(res) }.getOrDefault(fallback)
    val bold = font(R.font.figtree_bold,
        android.graphics.Typeface.DEFAULT_BOLD)
    val medium = font(R.font.figtree_medium,
        android.graphics.Typeface.DEFAULT)
    val regular = font(R.font.figtree_regular,
        android.graphics.Typeface.DEFAULT)
    val w = 1080; val h = 1920
    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bmp)
    val black = android.graphics.Color.rgb(5, 5, 5)
    canvas.drawColor(black)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    paint.isFilterBitmap = true
    // Single cover: first distinct 1280 art decoded >=768px.
    var cover: Bitmap? = null
    for (track in tracks.distinctBy { it.art(1280) }.take(8)) {
        val art = fetchArt(track, 1280) ?: continue
        if (min(art.width, art.height) >= 768) { cover = art; break }
    }
    val art = cover
    if (art != null) {
        // Crop-fill exactly the top half (1080x960, aspect 1.125).
        val targetAspect = w.toFloat() / 960f
        val srcW: Int; val srcH: Int
        if (art.width.toFloat() / art.height > targetAspect) {
            srcH = art.height; srcW = (srcH * targetAspect).toInt()
        } else {
            srcW = art.width; srcH = (srcW / targetAspect).toInt()
        }
        val src = android.graphics.Rect(
            (art.width - srcW) / 2, (art.height - srcH) / 2,
            (art.width + srcW) / 2, (art.height + srcH) / 2)
        canvas.drawBitmap(art, src,
            RectF(0f, 0f, w.toFloat(), 960f), paint)
    } else {
        paint.color = android.graphics.Color.rgb(26, 26, 28)
        canvas.drawRect(0f, 0f, w.toFloat(), 960f, paint)
        paint.color = android.graphics.Color.WHITE
        paint.typeface = bold
        paint.textSize = 320f
        paint.textAlign = Paint.Align.CENTER
        canvas.drawText(name.trim().firstOrNull { it.isLetterOrDigit() }
                ?.uppercase() ?: "T",
            w / 2f, 480f - (paint.fontMetrics.ascent +
                paint.fontMetrics.descent) / 2f, paint)
        paint.textAlign = Paint.Align.LEFT
    }
    // Fade the cover into the black lower half (y 720..960,
    // alpha (y/239)^1.6 in the mock generator).
    paint.shader = android.graphics.LinearGradient(
        0f, 720f, 0f, 960f,
        intArrayOf(
            android.graphics.Color.argb(0, 5, 5, 5),
            android.graphics.Color.argb(28, 5, 5, 5),
            android.graphics.Color.argb(84, 5, 5, 5),
            android.graphics.Color.argb(161, 5, 5, 5),
            android.graphics.Color.argb(255, 5, 5, 5)),
        floatArrayOf(0f, 0.25f, 0.5f, 0.75f, 1f),
        android.graphics.Shader.TileMode.CLAMP)
    canvas.drawRect(0f, 720f, w.toFloat(), 960f, paint)
    paint.shader = null
    val grey = android.graphics.Color.rgb(167, 167, 167)
    val dim = android.graphics.Color.rgb(110, 110, 110)
    val x = 64f
    fun drawTop(text: String, tx: Float, top: Float) {
        canvas.drawText(text, tx, top - paint.fontMetrics.ascent, paint)
    }
    // Huge name, left aligned, overlapping the fade; shrink to fit.
    paint.color = android.graphics.Color.WHITE
    paint.typeface = bold
    var nameSize = if (name.length <= 4) 190f else 150f
    paint.textSize = nameSize
    while (nameSize > 40f && paint.measureText(name) > 900f) {
        nameSize -= 6f; paint.textSize = nameSize
    }
    val shownName = ellipsize(name, paint, 900f)
    drawTop(shownName, x, 900f)
    val nameBounds = android.graphics.Rect()
    paint.getTextBounds(shownName, 0, shownName.length, nameBounds)
    val metaY = 900f + nameBounds.height() + 18f
    val minutes = tracks.sumOf { (it.durationMs ?: 0).toLong() } / 60000
    val metaParts = mutableListOf<String>()
    owner?.trim()?.takeIf { it.isNotEmpty() }
        ?.let { metaParts += "Playlist by $it" }
    metaParts += if (tracks.size == 1) "1 song"
                 else "${tracks.size} songs"
    if (minutes >= 60) metaParts += "${minutes / 60}h ${minutes % 60}m"
    else if (minutes > 0) metaParts += "${minutes}m"
    paint.typeface = medium
    paint.color = grey
    paint.textSize = 38f
    drawTop(ellipsize(metaParts.joinToString("  \u00B7  "), paint, 900f),
        x, metaY)
    // Numbered top tracks, text only, hairline dividers.
    var y = metaY + 112f
    val top4 = tracks.take(4)
    for ((i, track) in top4.withIndex()) {
        paint.typeface = medium
        paint.color = dim
        paint.textSize = 34f
        drawTop("%02d".format(i + 1), x, y)
        paint.typeface = bold
        paint.color = android.graphics.Color.WHITE
        var titleSize = 46f
        paint.textSize = titleSize
        while (titleSize > 40f &&
            paint.measureText(track.title) > 760f) {
            titleSize -= 6f; paint.textSize = titleSize
        }
        drawTop(ellipsize(track.title, paint, 760f), x + 92f, y - 8f)
        paint.typeface = regular
        paint.color = grey
        paint.textSize = 34f
        drawTop(ellipsize(track.displayArtist, paint, 760f),
            x + 92f, y + 48f)
        y += 128f
        if (i < top4.lastIndex) {
            paint.color = android.graphics.Color.rgb(42, 42, 42)
            paint.strokeWidth = 2f
            canvas.drawLine(x + 92f, y - 18f, w - 120f, y - 18f, paint)
        }
    }
    // Footer left; vertical letterspaced wordmark, right edge,
    // reading bottom-to-top (mock rotate 90).
    paint.typeface = medium
    paint.color = grey
    paint.textSize = 34f
    drawTop("playthemis.xyz", x, h - 92f)
    paint.typeface = bold
    paint.color = android.graphics.Color.argb(235, 255, 255, 255)
    paint.textSize = 40f
    canvas.save()
    canvas.translate(w - 26f, 1080f)
    canvas.rotate(-90f)
    canvas.drawText("T H E M I S", 0f, 0f, paint)
    canvas.restore()
    return bmp
}

fun savePlaylistCard(ctx: Context, name: String, tracks: List<Track>,
                     owner: String? = null): Boolean =
    saveCardToPictures(ctx, renderPlaylistCard(ctx, name, tracks, owner))

fun sharePlaylistCard(ctx: Context, name: String, tracks: List<Track>, link: String,
                      owner: String? = null) {
    val bmp = renderPlaylistCard(ctx, name, tracks, owner)
    val dir = File(ctx.cacheDir, "share").apply { mkdirs() }
    val file = File(dir, "themis-playlist.png")
    FileOutputStream(file).use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
    val uri = androidx.core.content.FileProvider.getUriForFile(
        ctx, ctx.packageName + ".fileprovider", file)
    val intent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
        type = "image/png"
        putExtra(android.content.Intent.EXTRA_STREAM, uri)
        putExtra(android.content.Intent.EXTRA_TEXT, link)
        addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    ctx.startActivity(android.content.Intent.createChooser(intent, "Share playlist art"))
}

private fun ellipsize(text: String, paint: Paint, maxWidth: Float): String {
    if (paint.measureText(text) <= maxWidth) return text
    var t = text
    while (t.isNotEmpty() && paint.measureText(t + "…") > maxWidth)
        t = t.dropLast(1)
    return t.trimEnd() + "…"
}

private fun saveCardToPictures(ctx: Context, bmp: Bitmap): Boolean {
    val name = "themis-share-${System.currentTimeMillis()}.png"
    return if (Build.VERSION.SDK_INT >= 29) {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/THEMIS")
        }
        val uri = ctx.contentResolver.insert(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: return false
        ctx.contentResolver.openOutputStream(uri)?.use {
            bmp.compress(Bitmap.CompressFormat.PNG, 100, it)
        } != null
    } else {
        val dir = File(
            android.os.Environment.getExternalStoragePublicDirectory(
                android.os.Environment.DIRECTORY_PICTURES), "THEMIS")
            .apply { mkdirs() }
        FileOutputStream(File(dir, name)).use {
            bmp.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        true
    }
}

// ---------------------------------------------------------------- avatar

/** Bundle 185: profile image editable ONLY in Settings.
 *  Edit opens a popup: Photo Library, Files, or Camera (native
 *  pickers, no CAMERA permission for the intent). Centre-crop
 *  square, 512px JPEG, POST profile/avatar (auth, own account). */
@Composable
fun SettingsAvatarEdit(me: JSONObject, actions: Actions) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val username = me.optString("username")
    var pic by remember {
        mutableStateOf(
            ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                .getString("avatar_url_$username", null)
                ?: Api.mediaUrl(me.optString("picture").ifBlank { null }))
    }
    var preview by remember { mutableStateOf<Bitmap?>(null) }
    var busy by remember { mutableStateOf(false) }
    var showSource by remember { mutableStateOf(false) }

    fun upload(uri: Uri) {
        if (busy) return
        busy = true
        scope.launch {
            val prepared = withContext(Dispatchers.IO) {
                runCatching {
                    val type = ctx.contentResolver.getType(uri)
                    require(type == null || type.startsWith("image/")) {
                        "not an image" }
                    val raw = ctx.contentResolver.openInputStream(uri)
                        ?.use { BitmapFactory.decodeStream(it) }
                        ?: error("unreadable")
                    val side = min(raw.width, raw.height)
                    val cropped = Bitmap.createBitmap(raw,
                        (raw.width - side) / 2, (raw.height - side) / 2,
                        side, side)
                    val scaled = Bitmap.createScaledBitmap(
                        cropped, 512, 512, true)
                    val out = ByteArrayOutputStream()
                    scaled.compress(Bitmap.CompressFormat.JPEG, 85, out)
                    require(out.size() <= 2_000_000) { "too large" }
                    scaled to Base64.encodeToString(
                        out.toByteArray(), Base64.NO_WRAP)
                }
            }
            val pair = prepared.getOrNull()
            if (pair == null) {
                busy = false
                actions.toast("Could not read that photo")
                return@launch
            }
            preview = pair.first
            runCatching {
                Api.post("profile/avatar",
                    JSONObject().put("image", pair.second))
            }.onSuccess { o ->
                val url = Api.mediaUrl(
                    o.optString("picture").ifBlank { null })
                if (url != null) {
                    pic = url
                    me.put("picture", o.optString("picture"))
                    ctx.getSharedPreferences("themis",
                        Context.MODE_PRIVATE).edit()
                        .putString("avatar_url_$username", url).apply()
                }
                actions.toast("Saved. Profile photo updated")
            }.onFailure {
                preview = null
                actions.toast("Could not save that photo. Try again")
            }
            busy = false
        }
    }

    val library = rememberLauncherForActivityResult(
        ActivityResultContracts.PickVisualMedia()) { uri: Uri? ->
        if (uri != null) upload(uri)
    }
    val files = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()) { uri: Uri? ->
        if (uri != null) upload(uri)
    }
    var cameraUri by remember { mutableStateOf<Uri?>(null) }
    val camera = rememberLauncherForActivityResult(
        ActivityResultContracts.TakePicture()) { ok ->
        val uri = cameraUri
        if (ok && uri != null) upload(uri)
    }

    if (showSource) {
        AlertDialog(
            onDismissRequest = { showSource = false },
            containerColor = ThemisAppearance.sheetFill(PCardRaised),
            title = { Text("Profile photo") },
            text = {
                Column {
                    Text("Choose where the photo comes from.",
                        color = PDim, fontSize = 13.sp)
                    Spacer(Modifier.height(8.dp))
                    TextButton(onClick = {
                        showSource = false
                        library.launch(PickVisualMediaRequest(
                            ActivityResultContracts.PickVisualMedia.ImageOnly))
                    }, modifier = Modifier.fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .testTag("avatar_source_library")) {
                        Text("Photo Library", color = Color.White)
                    }
                    TextButton(onClick = {
                        showSource = false
                        files.launch(arrayOf("image/*"))
                    }, modifier = Modifier.fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .testTag("avatar_source_files")) {
                        Text("Files", color = Color.White)
                    }
                    TextButton(onClick = {
                        showSource = false
                        val dir = java.io.File(ctx.cacheDir, "share")
                            .apply { mkdirs() }
                        val file = java.io.File(dir, "avatar-camera.jpg")
                        val uri = FileProvider.getUriForFile(ctx,
                            ctx.packageName + ".fileprovider", file)
                        cameraUri = uri
                        camera.launch(uri)
                    }, modifier = Modifier.fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .testTag("avatar_source_camera")) {
                        Text("Camera", color = Color.White)
                    }
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { showSource = false }) {
                    Text("Cancel")
                }
            },
        )
    }

    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(56.dp)) {
            val bmp = preview
            when {
                bmp != null -> Image(bmp.asImageBitmap(), "Profile photo",
                    Modifier.size(56.dp).clip(CircleShape)
                        .testTag("settings_avatar_pic"))
                pic != null -> Cover(pic, Modifier.size(56.dp)
                    .testTag("settings_avatar_pic"), radius = 99,
                    desc = username)
                else -> Box(Modifier.size(56.dp).clip(CircleShape)
                    .background(PHighlight)
                    .testTag("settings_avatar_pic"), Alignment.Center) {
                    Text(username.take(1).uppercase().ifBlank { "T" },
                        color = Color.White, fontSize = 22.sp,
                        fontWeight = FontWeight.Bold)
                }
            }
        }
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text("Profile photo", color = Color.White, fontSize = 16.sp,
                fontWeight = FontWeight.Medium)
            Text(if (busy) "Saving…" else "Shown on your profile and notes",
                color = PDim, fontSize = 13.sp)
        }
        TextButton(onClick = { if (!busy) showSource = true },
            modifier = Modifier.heightIn(min = 48.dp)
                .testTag("settings_avatar_edit")) {
            Text(if (busy) "Saving…" else "Edit", color = Color.White,
                fontWeight = FontWeight.SemiBold)
        }
    }
}

// ---------------------------------------------------------------- accounts UI

/** Multi-account: saved accounts, switch, add another, sign out one.
 *  Switching adopts that account's session token, then the root
 *  refreshes `me` (onSwitchAccount). Add-another keeps the current
 *  account saved and drops to login. */
@Composable
fun AccountsScreen(me: JSONObject, actions: Actions,
                   onSwitchAccount: () -> Unit,
                   onAddAccount: () -> Unit,
                   onBack: () -> Unit) {
    val ctx = LocalContext.current
    var saved by remember { mutableStateOf(Accounts.list(ctx)) }
    val current = me.optString("username")
    Column(Modifier.fillMaxSize().testTag("accounts_screen")) {
        ScreenTitle("Accounts", "Switch without signing out", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp)) {
            Column(Modifier.clip(RoundedCornerShape(16.dp))
                .background(PCard)) {
                val rows = saved.ifEmpty {
                    listOf(Accounts.Saved(current, ""))
                }
                rows.forEachIndexed { i, acct ->
                    if (i > 0) ParityDivider()
                    // Android207: show display name / @handle,
                    // not the raw sign-in email. acct.username
                    // stays the identity key (switch/remove/tags).
                    val acctHandle = if (acct.username == current)
                        me.optString("handle") else
                        ctx.getSharedPreferences("themis",
                            Context.MODE_PRIVATE)
                            .getString("social_handle_${acct.username}",
                                null).orEmpty()
                    val acctTitle = (if (acct.username == current)
                        me.optString("display_name") else "")
                        .ifBlank {
                            if (acctHandle.isBlank()) ""
                            else "@$acctHandle"
                        }.ifBlank { acct.username }
                    Row(verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth()
                            .padding(horizontal = 18.dp, vertical = 14.dp)
                            .testTag("account_${acct.username}")) {
                        Box(Modifier.size(44.dp).clip(CircleShape)
                            .background(PHighlight), Alignment.Center) {
                            Text(acctTitle.removePrefix("@")
                                .take(1).uppercase()
                                .ifBlank { "T" }, color = Color.White,
                                fontWeight = FontWeight.Bold)
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(acctTitle, color = Color.White,
                                fontWeight = FontWeight.Medium)
                            Text(when {
                                    acct.username == current &&
                                        acctHandle.isNotBlank() &&
                                        acctTitle != "@$acctHandle" ->
                                        "@$acctHandle · Signed in now"
                                    acct.username == current ->
                                        "Signed in now"
                                    else -> "Tap Switch to use"
                                }, color = PDim, fontSize = 13.sp)
                        }
                        if (acct.username != current &&
                            acct.token.isNotBlank()) {
                            PillBtn("Switch", compact = true,
                                modifier = Modifier.testTag(
                                    "account_switch_${acct.username}")) {
                                Api.adoptToken(acct.token)
                                onSwitchAccount()
                            }
                            Spacer(Modifier.width(8.dp))
                        }
                        if (acct.username != current) {
                            PillBtn("Remove", compact = true,
                                modifier = Modifier.testTag(
                                    "account_remove_${acct.username}")) {
                                Accounts.remove(ctx, acct.username)
                                saved = Accounts.list(ctx)
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(20.dp))
            PillBtn("Add another account", active = true,
                modifier = Modifier.fillMaxWidth().testTag("account_add")) {
                onAddAccount()
            }
            Spacer(Modifier.height(12.dp))
            Text("Removing an account signs only that account out.",
                color = PDim, fontSize = 13.sp)
            Spacer(Modifier.height(32.dp))
        }
    }
}

// ---------------------------------------------------------------- quick actions UI

/** In-app view of the home-screen quick actions (long-press the
 *  THEMIS icon). Lists exactly what the launcher menu carries. */
@Composable
fun QuickActionsScreen(actions: Actions, onBack: () -> Unit) {
    val track = actions.currentTrack
    val liked = track?.videoId != null &&
        track.videoId in actions.likedIds
    Column(Modifier.fillMaxSize().testTag("quick_actions_screen")) {
        ScreenTitle("Quick actions", onBack = onBack)
        Column(Modifier.padding(horizontal = 16.dp)) {
            Column(Modifier.clip(RoundedCornerShape(16.dp))
                .background(PCard)) {
                ParityNavRow("Play", "Resume what's queued",
                    "quick_action_play") { actions.togglePlayer() }
                ParityDivider()
                ParityNavRow(
                    if (liked) "Remove from Liked Songs"
                    else "Add to Liked Songs",
                    track?.let { "${it.title} · ${it.displayArtist}" }
                        ?: "Play a song first",
                    "quick_action_like") {
                    track?.let { actions.toggleLike(it) }
                }
                ParityDivider()
                ParityNavRow("Search", "Find a song, artist or person",
                    "quick_action_search") { onBack() }
                ParityDivider()
                ParityNavRow("Liked Songs", "Everything you have liked",
                    "quick_action_liked") {
                    actions.openDest(Dest.Smart("liked", "Liked Songs"))
                }
            }
        }
    }
}

// ---------------------------------------------------------------- co-sign

/** Co-sign row for Now Playing: friends who liked / co-signed / are
 *  playing this song (bubbles), plus your own co-sign. Co-signing is
 *  the like that feeds the bubble server-side; state is honest —
 *  button reads Co-signed only when you have liked the song. */
@Composable
fun CoSignRow(track: Track, actions: Actions) {
    var bubbles by remember(track.videoId) {
        mutableStateOf<List<SongBubble>>(emptyList())
    }
    LaunchedEffect(track.videoId) {
        val vid = track.videoId ?: return@LaunchedEffect
        bubbles = runCatching { Api.songBubbles(vid) }
            .getOrDefault(emptyList())
    }
    val liked = track.videoId != null && track.videoId in actions.likedIds
    Row(verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().testTag("cosign_row")) {
        if (bubbles.isNotEmpty()) {
            Row {
                bubbles.take(3).forEach { b ->
                    Box(Modifier.size(30.dp).clip(CircleShape)
                        .background(PHighlight)
                        .border(1.dp, PHairline, CircleShape),
                        Alignment.Center) {
                        if (b.picture != null) {
                            Cover(b.picture, Modifier.size(30.dp),
                                radius = 99, desc = b.displayName)
                        } else {
                            Text(b.displayName.take(1).uppercase()
                                .ifBlank { "?" }, color = Color.White,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Bold)
                        }
                    }
                    Spacer(Modifier.width(4.dp))
                }
            }
            Spacer(Modifier.width(8.dp))
            Text(
                bubbles.first().let {
                    it.displayName.ifBlank { it.handle }
                } + when (bubbles.first().kind) {
                    "playing" -> " is playing this"
                    "cosign", "co-sign", "co_signed" -> " co-signed this"
                    else -> " liked this"
                } + if (bubbles.size > 1)
                    " · +${bubbles.size - 1}" else "",
                color = PDim, fontSize = 13.sp, maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f))
        } else {
            Text("Be the first to co-sign this song", color = PDim,
                fontSize = 13.sp, modifier = Modifier.weight(1f))
        }
        PillBtn(if (liked) "Co-signed" else "Co-sign", active = liked,
            compact = true, modifier = Modifier.testTag("cosign_btn")) {
            actions.toggleLike(track)
        }
    }
}

/** Wrapped export designs (0.5.45), gradient-first cycle:
 *  Mesh Bloom+, Signal Waves, Heat, Liquid, Receipt, Ink last.
 *  Default index 0 is a saturated gradient, never a plain card.
 *  Receipt is Wrapped-only; the song export / app design is
 *  untouched. Own drawing code throughout. */
val WrappedDesignNames: List<String> = listOf(
    "Mesh Bloom+", "Signal Waves", "Heat", "Liquid",
    "Receipt", "Ink")

/** Swatch / preview colours per design, same order. */
val WrappedGradients: List<Pair<Int, Int>> = listOf(
    android.graphics.Color.rgb(0x7C, 0x3A, 0xED) to
        android.graphics.Color.rgb(0xF5, 0x9E, 0x0B),
    android.graphics.Color.rgb(0x0E, 0x2A, 0x5C) to
        android.graphics.Color.rgb(0x22, 0xD3, 0xEE),
    android.graphics.Color.rgb(0xEC, 0x48, 0x99) to
        android.graphics.Color.rgb(0xF9, 0x73, 0x16),
    android.graphics.Color.rgb(0x14, 0xB8, 0xA6) to
        android.graphics.Color.rgb(0xA8, 0x55, 0xF7),
    android.graphics.Color.rgb(0xF7, 0xF0, 0xDC) to
        android.graphics.Color.rgb(0xE8, 0xDD, 0xC4),
    android.graphics.Color.rgb(0x0A, 0x0A, 0x0A) to
        android.graphics.Color.rgb(0x2A, 0x2A, 0x2E),
)

private fun wrappedLinear(canvas: AndroidCanvas, paint: Paint,
                          w: Int, h: Int, colors: IntArray) {
    paint.shader = android.graphics.LinearGradient(
        0f, 0f, w.toFloat(), h.toFloat(), colors, null,
        android.graphics.Shader.TileMode.CLAMP)
    paint.style = Paint.Style.FILL
    canvas.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)
    paint.shader = null
}

private fun wrappedBloom(canvas: AndroidCanvas, paint: Paint,
                         cx: Float, cy: Float, radius: Float,
                         color: Int) {
    val fade = android.graphics.Color.argb(0,
        android.graphics.Color.red(color),
        android.graphics.Color.green(color),
        android.graphics.Color.blue(color))
    paint.shader = android.graphics.RadialGradient(
        cx, cy, radius, intArrayOf(color, fade), null,
        android.graphics.Shader.TileMode.CLAMP)
    paint.style = Paint.Style.FILL
    canvas.drawCircle(cx, cy, radius, paint)
    paint.shader = null
}

private fun wrappedGrain(canvas: AndroidCanvas, paint: Paint,
                         w: Int, h: Int) {
    // Deterministic speckle so every export of the same card
    // looks identical; no random state.
    paint.style = Paint.Style.FILL
    var seed = 0x2545F491
    for (i in 0 until 900) {
        seed = seed * 1103515245 + 12345
        val x = ((seed ushr 8) and 0xFFFF) / 65535f * w
        seed = seed * 1103515245 + 12345
        val y = ((seed ushr 8) and 0xFFFF) / 65535f * h
        paint.color = android.graphics.Color.argb(
            if (i % 2 == 0) 26 else 16, 255, 255, 255)
        canvas.drawCircle(x, y, 1.6f, paint)
    }
}

private fun wrappedGround(canvas: AndroidCanvas, paint: Paint,
                          w: Int, h: Int, design: Int) {
    val rgb = { r: Int, g: Int, b: Int ->
        android.graphics.Color.rgb(r, g, b) }
    when (design) {
        1 -> {
            // Signal Waves: deep navy, warped contour bands
            // radiating from the top-right corner.
            canvas.drawColor(rgb(0x07, 0x14, 0x33))
            paint.style = Paint.Style.STROKE
            val bandColors = intArrayOf(
                rgb(0x22, 0xD3, 0xEE), rgb(0x38, 0xBD, 0xF8),
                rgb(0x81, 0x8C, 0xF8), rgb(0xE8, 0x79, 0xF9),
                rgb(0xFB, 0x71, 0x85))
            for (i in 0 until 26) {
                val base = 90f + i * 62f
                paint.color = bandColors[i % bandColors.size]
                paint.alpha = 150 - (i * 3).coerceAtMost(90)
                paint.strokeWidth = 16f
                val path = android.graphics.Path()
                var step = 0
                while (step <= 48) {
                    val t = step / 48f
                    val ang = Math.PI * (0.5 + t)
                    val warp = 26f * kotlin.math.sin(
                        t * 9.0 + i * 0.7).toFloat()
                    val r = base + warp
                    val x = w + (r * kotlin.math.cos(ang)).toFloat()
                    val y = (r * kotlin.math.sin(ang)).toFloat()
                    if (step == 0) path.moveTo(x, y)
                    else path.lineTo(x, y)
                    step++
                }
                canvas.drawPath(path, paint)
            }
            paint.alpha = 255
            paint.style = Paint.Style.FILL
        }
        2 -> {
            // Heat: pink -> coral -> orange -> amber.
            wrappedLinear(canvas, paint, w, h, intArrayOf(
                rgb(0xDB, 0x27, 0x77), rgb(0xF4, 0x3F, 0x5E),
                rgb(0xF9, 0x73, 0x16), rgb(0xFB, 0xBF, 0x24)))
            wrappedBloom(canvas, paint, w * 0.85f, h * 0.12f,
                560f, android.graphics.Color.argb(
                    150, 0xFF, 0xE0, 0x8A))
            wrappedBloom(canvas, paint, w * 0.05f, h * 0.95f,
                520f, android.graphics.Color.argb(
                    130, 0x9D, 0x17, 0x4D))
        }
        3 -> {
            // Liquid: iridescent teal / violet / pink fluid.
            wrappedLinear(canvas, paint, w, h, intArrayOf(
                rgb(0x0F, 0x76, 0x6E), rgb(0x14, 0xB8, 0xA6),
                rgb(0x63, 0x66, 0xF1), rgb(0xD9, 0x46, 0xEF),
                rgb(0xF4, 0x72, 0xB6)))
            wrappedBloom(canvas, paint, w * 0.2f, h * 0.18f,
                620f, android.graphics.Color.argb(
                    170, 0x5E, 0xEA, 0xD4))
            wrappedBloom(canvas, paint, w * 0.9f, h * 0.55f,
                580f, android.graphics.Color.argb(
                    160, 0xC0, 0x84, 0xFC))
            wrappedBloom(canvas, paint, w * 0.35f, h * 1.02f,
                560f, android.graphics.Color.argb(
                    150, 0xFB, 0x71, 0x85))
            // Holographic sheen band.
            paint.shader = android.graphics.LinearGradient(
                0f, h * 0.3f, w.toFloat(), h * 0.62f,
                intArrayOf(
                    android.graphics.Color.argb(0, 255, 255, 255),
                    android.graphics.Color.argb(70, 255, 255, 255),
                    android.graphics.Color.argb(0, 255, 255, 255)),
                null, android.graphics.Shader.TileMode.CLAMP)
            paint.style = Paint.Style.FILL
            canvas.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)
            paint.shader = null
        }
        5 -> {
            // Ink: plain black, last in the cycle.
            canvas.drawColor(rgb(0x05, 0x05, 0x05))
        }
        else -> {
            // Mesh Bloom+ (default): saturated multi-stop mesh,
            // three radial blooms, grain.
            wrappedLinear(canvas, paint, w, h, intArrayOf(
                rgb(0x4C, 0x1D, 0x95), rgb(0x7C, 0x3A, 0xED),
                rgb(0xDB, 0x27, 0x77), rgb(0xF5, 0x9E, 0x0B)))
            wrappedBloom(canvas, paint, w * 0.88f, h * 0.1f,
                600f, android.graphics.Color.argb(
                    190, 0xFB, 0x92, 0x3C))
            wrappedBloom(canvas, paint, w * 0.08f, h * 0.42f,
                540f, android.graphics.Color.argb(
                    170, 0xEC, 0x48, 0x99))
            wrappedBloom(canvas, paint, w * 0.75f, h * 1.0f,
                620f, android.graphics.Color.argb(
                    160, 0x0E, 0xA5, 0xE9))
        }
    }
    if (design != 5) wrappedGrain(canvas, paint, w, h)
    // Quiet dark centre so the lists stay legible over colour.
    paint.shader = android.graphics.LinearGradient(
        0f, h * 0.42f, 0f, h.toFloat(),
        intArrayOf(android.graphics.Color.TRANSPARENT,
            android.graphics.Color.argb(205, 5, 5, 8)),
        null, android.graphics.Shader.TileMode.CLAMP)
    paint.style = Paint.Style.FILL
    canvas.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)
    paint.shader = null
}

/** Receipt Wrapped (own code, receipt pattern): cream paper,
 *  torn zigzag edges, monospace, items with plays as the
 *  amount, dashed rules, TOTAL minutes, barcode. */
private fun renderWrappedReceipt(ctx: Context, title: String,
                                 periodLabel: String,
                                 minutes: Int, plays: Int,
                                 artists: List<Pair<String, Int>>,
                                 tracks: List<Pair<String, Int>>):
        Bitmap {
    val w = 1080; val h = 1350
    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bmp)
    canvas.drawColor(android.graphics.Color.rgb(0x11, 0x11, 0x13))
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    val left = 110f; val right = w - 110f
    val top = 70f; val bottom = h - 70f
    // Paper with zigzag torn top/bottom edges.
    val paper = android.graphics.Path()
    val tooth = 26f
    paper.moveTo(left, top + tooth)
    var x = left
    var up = true
    while (x < right) {
        x = (x + tooth).coerceAtMost(right)
        paper.lineTo(x, if (up) top else top + tooth)
        up = !up
    }
    paper.lineTo(right, bottom - tooth)
    x = right; up = true
    while (x > left) {
        x = (x - tooth).coerceAtLeast(left)
        paper.lineTo(x, if (up) bottom else bottom - tooth)
        up = !up
    }
    paper.close()
    paint.style = Paint.Style.FILL
    paint.color = android.graphics.Color.rgb(0xF7, 0xF0, 0xDC)
    canvas.drawPath(paper, paint)
    val ink = android.graphics.Color.rgb(0x1A, 0x17, 0x12)
    val mono = android.graphics.Typeface.MONOSPACE
    val monoBold = android.graphics.Typeface.create(
        mono, android.graphics.Typeface.BOLD)
    paint.color = ink
    paint.textAlign = Paint.Align.CENTER
    paint.typeface = monoBold
    paint.textSize = 64f
    canvas.drawText("THEMIS", w / 2f,
        190f - paint.fontMetrics.ascent, paint)
    paint.typeface = mono
    paint.textSize = 34f
    canvas.drawText(title.uppercase(), w / 2f,
        252f - paint.fontMetrics.ascent, paint)
    if (periodLabel.isNotBlank()) {
        paint.textSize = 30f
        canvas.drawText(periodLabel.uppercase(), w / 2f,
            300f - paint.fontMetrics.ascent, paint)
    }
    val cal = java.util.Calendar.getInstance()
    val months = arrayOf("JAN", "FEB", "MAR", "APR", "MAY",
        "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC")
    val date = "%02d %s %d".format(
        cal.get(java.util.Calendar.DAY_OF_MONTH),
        months[cal.get(java.util.Calendar.MONTH)],
        cal.get(java.util.Calendar.YEAR))
    paint.textSize = 30f
    canvas.drawText("$date  ·  ORDER #${1000 + (plays % 9000)}",
        w / 2f, 348f - paint.fontMetrics.ascent, paint)
    fun dashed(y: Float) {
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 3f
        paint.pathEffect = android.graphics.DashPathEffect(
            floatArrayOf(14f, 10f), 0f)
        canvas.drawLine(left + 56f, y, right - 56f, y, paint)
        paint.pathEffect = null
        paint.style = Paint.Style.FILL
    }
    fun itemRow(y: Float, label: String, amount: String) {
        paint.textAlign = Paint.Align.LEFT
        paint.typeface = mono
        paint.textSize = 36f
        val amountWidth = paint.measureText(amount)
        canvas.drawText(
            ellipsize(label, paint,
                right - left - 112f - amountWidth - 24f),
            left + 56f, y - paint.fontMetrics.ascent, paint)
        paint.textAlign = Paint.Align.RIGHT
        canvas.drawText(amount, right - 56f,
            y - paint.fontMetrics.ascent, paint)
        paint.textAlign = Paint.Align.CENTER
    }
    var y = 400f
    dashed(y); y += 34f
    paint.typeface = monoBold
    paint.textSize = 32f
    paint.textAlign = Paint.Align.LEFT
    canvas.drawText("TOP TRACKS", left + 56f,
        y - paint.fontMetrics.ascent, paint)
    paint.textAlign = Paint.Align.RIGHT
    canvas.drawText("PLAYS", right - 56f,
        y - paint.fontMetrics.ascent, paint)
    paint.textAlign = Paint.Align.CENTER
    y += 58f
    for ((name, count) in tracks.take(5)) {
        itemRow(y, name.uppercase(), count.toString()); y += 54f
    }
    if (tracks.isEmpty()) { itemRow(y, "NO PLAYS YET", "0"); y += 54f }
    y += 10f; dashed(y); y += 34f
    paint.typeface = monoBold
    paint.textSize = 32f
    paint.textAlign = Paint.Align.LEFT
    canvas.drawText("TOP ARTISTS", left + 56f,
        y - paint.fontMetrics.ascent, paint)
    paint.textAlign = Paint.Align.CENTER
    y += 58f
    for ((name, count) in artists.take(5)) {
        itemRow(y, name.uppercase(), count.toString()); y += 54f
    }
    if (artists.isEmpty()) { itemRow(y, "NO PLAYS YET", "0"); y += 54f }
    y += 10f; dashed(y); y += 40f
    paint.typeface = monoBold
    paint.textSize = 46f
    paint.textAlign = Paint.Align.LEFT
    canvas.drawText("TOTAL", left + 56f,
        y - paint.fontMetrics.ascent, paint)
    paint.textAlign = Paint.Align.RIGHT
    canvas.drawText("$minutes MIN", right - 56f,
        y - paint.fontMetrics.ascent, paint)
    paint.textAlign = Paint.Align.CENTER
    y += 62f
    paint.typeface = mono
    paint.textSize = 32f
    canvas.drawText("$plays plays", w / 2f,
        y - paint.fontMetrics.ascent, paint)
    y += 52f
    // Barcode: deterministic bar widths from the totals.
    var bx = w / 2f - 230f
    var seed = minutes * 31 + plays * 7 + 17
    paint.color = ink
    while (bx < w / 2f + 220f) {
        seed = seed * 1103515245 + 12345
        val bw = 3f + ((seed ushr 9) and 0x7).toFloat()
        if (((seed ushr 5) and 1) == 0)
            canvas.drawRect(bx, y, bx + bw, y + 92f, paint)
        bx += bw + 4f
    }
    y += 140f
    paint.textSize = 34f
    canvas.drawText("thank you for listening", w / 2f,
        y - paint.fontMetrics.ascent, paint)
    paint.textSize = 30f
    canvas.drawText("playthemis.xyz", w / 2f,
        y + 52f - paint.fontMetrics.ascent, paint)
    return bmp
}

/** Wrapped export card 1080x1350. [title] is the period name
 *  (Daily/Weekly/Monthly/Yearly Wrapped) and is used as-is on
 *  every design, Receipt included. [gradientIndex] selects the
 *  design in [WrappedDesignNames] order. */
fun renderWrappedCard(ctx: Context, title: String,
                      minutes: Int, plays: Int,
                      topArtist: String, topTrack: String,
                      gradientIndex: Int,
                      periodLabel: String = "",
                      topArtists: List<Pair<String, Int>> =
                          emptyList(),
                      topTracks: List<Pair<String, Int>> =
                          emptyList()): Bitmap {
    val design = gradientIndex.mod(WrappedDesignNames.size)
    val artists = topArtists.ifEmpty {
        if (topArtist.isBlank()) emptyList()
        else listOf(topArtist to plays) }
    val tracks = topTracks.ifEmpty {
        if (topTrack.isBlank()) emptyList()
        else listOf(topTrack to plays) }
    if (design == 4) return renderWrappedReceipt(
        ctx, title, periodLabel, minutes, plays, artists, tracks)
    val w = 1080; val h = 1350
    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bmp)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    wrappedGround(canvas, paint, w, h, design)
    val (bold, medium, _) = posterFonts(ctx)
    paint.style = Paint.Style.FILL
    paint.color = android.graphics.Color.WHITE
    paint.typeface = bold
    paint.textSize = 36f
    canvas.drawText("T H E M I S", 64f,
        64f - paint.fontMetrics.ascent, paint)
    paint.textSize = 76f
    canvas.drawText(
        ellipsize(title.uppercase(), paint, 952f), 64f,
        150f - paint.fontMetrics.ascent, paint)
    if (periodLabel.isNotBlank()) {
        paint.typeface = medium
        paint.textSize = 36f
        paint.color = android.graphics.Color.argb(220, 255, 255, 255)
        canvas.drawText(periodLabel.uppercase(), 64f,
            222f - paint.fontMetrics.ascent, paint)
    }
    // Minutes hero: biggest on Heat, large everywhere.
    paint.typeface = bold
    paint.color = android.graphics.Color.WHITE
    paint.textSize = if (design == 2) 300f else 210f
    canvas.drawText("$minutes", 60f,
        (if (design == 2) 330f else 350f) -
            paint.fontMetrics.ascent, paint)
    paint.typeface = medium
    paint.textSize = 44f
    canvas.drawText("minutes listened · $plays plays", 64f,
        (if (design == 2) 700f else 640f) -
            paint.fontMetrics.ascent, paint)
    var y = if (design == 2) 790f else 730f
    fun listBlock(heading: String,
                  rows: List<Pair<String, Int>>) {
        if (rows.isEmpty()) return
        paint.typeface = medium
        paint.textSize = 32f
        paint.color = android.graphics.Color.argb(205, 255, 255, 255)
        canvas.drawText(heading, 64f,
            y - paint.fontMetrics.ascent, paint)
        y += 56f
        for ((name, count) in rows.take(5)) {
            paint.typeface = bold
            paint.textSize = 44f
            paint.color = android.graphics.Color.WHITE
            val countText = count.toString()
            val countWidth = paint.measureText(countText)
            canvas.drawText(
                ellipsize(name, paint, 952f - countWidth - 28f),
                64f, y - paint.fontMetrics.ascent, paint)
            paint.typeface = medium
            paint.color =
                android.graphics.Color.argb(215, 255, 255, 255)
            canvas.drawText(countText, 1016f - countWidth,
                y - paint.fontMetrics.ascent, paint)
            y += 62f
        }
        y += 26f
    }
    listBlock("TOP ARTISTS", artists)
    listBlock("TOP SONGS", tracks)
    paint.typeface = medium
    paint.textSize = 32f
    paint.color = android.graphics.Color.argb(215, 255, 255, 255)
    canvas.drawText("playthemis.xyz", 64f,
        (h - 64) - paint.fontMetrics.ascent, paint)
    return bmp
}
