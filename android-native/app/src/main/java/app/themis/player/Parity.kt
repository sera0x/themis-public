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
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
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
import androidx.compose.ui.graphics.Color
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
import kotlin.math.min
import kotlin.math.sqrt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

private val PCard = Color(0xFF101012)
private val PCardRaised = Color(0xFF1A1A1C)
private val PHighlight = Color(0xFF222224)
private val PToggleOn = Color(0xFF5C5C66)
private val PDim = Color(0xFF9A9AA3)
private val PHairline = Color(0xFF232327)

// ---------------------------------------------------------------- audio state

/** Shared parity audio state: sleep timer, crossfeed/normalise/
 *  visualizer toggles (persisted), live visualizer levels. */
object ParityAudio {
    var sleepUntilMs by mutableLongStateOf(0L)
    var sleepAtTrackEnd by mutableStateOf(false)
    var sleepLabel by mutableStateOf("")
    var crossfeedOn by mutableStateOf(false)
    var normaliseOn by mutableStateOf(true)
    var visualizerOn by mutableStateOf(false)
    var levels by mutableStateOf(FloatArray(24))
    var audioSessionId: Int = 0
    private var visualizer: Visualizer? = null

    fun init(ctx: Context) {
        val p = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
        crossfeedOn = p.getBoolean("parity_crossfeed", false)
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
            Text(title, color = Color.White, fontWeight = FontWeight.SemiBold)
            Text(sub, color = PDim, fontSize = 13.sp)
        }
        Switch(checked = checked, onCheckedChange = onChange,
            colors = SwitchDefaults.colors(
                checkedTrackColor = PToggleOn,
                checkedThumbColor = Color.White,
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
                fontWeight = FontWeight.SemiBold)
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
        .background(PCardRaised)
        .border(1.dp, PHairline, RoundedCornerShape(14.dp))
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
    }
}

/** Sleep timer picker (iPhone: 15/30/45/60 + end of track + off). */
@Composable
fun SleepTimerDialog(onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = PCardRaised,
        title = { Text("Sleep timer", color = Color.White,
            fontWeight = FontWeight.Bold) },
        text = {
            Column(Modifier.testTag("sleep_timer_sheet")) {
                for (m in listOf(15, 30, 45, 60)) {
                    Text("$m minutes", color = Color.White, fontSize = 16.sp,
                        modifier = Modifier.fillMaxWidth()
                            .clickable {
                                ParityAudio.setSleepMinutes(m); onDismiss()
                            }
                            .padding(vertical = 12.dp)
                            .testTag("sleep_$m"))
                }
                Text("End of track", color = Color.White, fontSize = 16.sp,
                    modifier = Modifier.fillMaxWidth()
                        .clickable {
                            ParityAudio.setSleepAtTrackEnd(); onDismiss()
                        }
                        .padding(vertical = 12.dp)
                        .testTag("sleep_track_end"))
                if (ParityAudio.sleepUntilMs > 0 ||
                    ParityAudio.sleepAtTrackEnd) {
                    Text("Turn off", color = PDim, fontSize = 16.sp,
                        modifier = Modifier.fillMaxWidth()
                            .clickable {
                                ParityAudio.clearSleep(); onDismiss()
                            }
                            .padding(vertical = 12.dp)
                            .testTag("sleep_off"))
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
            fontWeight = FontWeight.SemiBold,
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
            .padding(horizontal = 20.dp)) {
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
            .padding(horizontal = 20.dp)) {
            Column(Modifier.clip(RoundedCornerShape(16.dp))
                .background(PCard).padding(18.dp)) {
                Text("Your code", color = PDim, fontSize = 13.sp)
                Text(myCode.ifBlank { "…" }, color = Color.White,
                    fontSize = 28.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.testTag("blend_my_code"))
                Spacer(Modifier.height(10.dp))
                PillBtn("Share my blend link", active = true,
                    modifier = Modifier.testTag("blend_share")) {
                    shareText(ctx, "Blend with me on THEMIS: " +
                        myUrl.ifBlank { "$BASE/s/taste?code=$myCode" })
                }
            }
            Spacer(Modifier.height(20.dp))
            Text("Got a friend's code?", color = Color.White,
                fontWeight = FontWeight.SemiBold)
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
                        fontWeight = FontWeight.SemiBold)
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
                            fontWeight = FontWeight.SemiBold)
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
            .padding(horizontal = 20.dp)) {
            Text("Enter an invite code", color = Color.White,
                fontWeight = FontWeight.SemiBold)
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
            Text("To invite friends to your own playlist, open it in " +
                "Library and tap Invite. Everyone who joins can add songs.",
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
                    modifier = Modifier.padding(horizontal = 20.dp))
                error.isNotBlank() -> Text(error, color = PDim,
                    modifier = Modifier.padding(horizontal = 20.dp))
                received.isEmpty() && sent.isEmpty() -> Text(
                    "Nothing yet. Send a song to a friend from any " +
                        "song's menu and it shows up here.",
                    color = PDim, fontSize = 14.sp,
                    modifier = Modifier.padding(horizontal = 20.dp)
                        .testTag("recs_empty"))
            }
            if (received.isNotEmpty()) {
                Text("Sent to you", color = Color.White, fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 20.dp,
                        vertical = 10.dp))
                received.forEachIndexed { i, rec ->
                    Column(Modifier.padding(horizontal = 20.dp)
                        .testTag("rec_received_${rec.id}")) {
                        Text("From ${rec.fromName}", color = PDim,
                            fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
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
                    modifier = Modifier.padding(horizontal = 20.dp,
                        vertical = 10.dp))
                sent.forEachIndexed { i, rec ->
                    Column(Modifier.padding(horizontal = 20.dp)
                        .testTag("rec_sent_${rec.id}")) {
                        Text("To ${rec.toName}" +
                            if (rec.state.isNotBlank())
                                " · ${rec.state}" else "",
                            color = PDim, fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold)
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

// ---------------------------------------------------------------- share card

/** Share card (iPhone ShareExport): B/W 1080x1350 card with art,
 *  title, artist; share sheet, save to Pictures, copy link. */
@Composable
fun ShareCardScreen(track: Track, actions: Actions, onBack: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var card by remember { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(track.videoId, track.title) {
        card = withContext(Dispatchers.IO) {
            runCatching { renderShareCard(track) }.getOrNull()
        }
    }
    Column(Modifier.fillMaxSize().testTag("share_card_screen")) {
        ScreenTitle("Share card", track.title, onBack)
        Column(Modifier.verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            val bmp = card
            if (bmp != null) {
                Image(bmp.asImageBitmap(), "Share card",
                    Modifier.fillMaxWidth().aspectRatio(1080f / 1350f)
                        .clip(RoundedCornerShape(20.dp))
                        .border(1.dp, PHairline, RoundedCornerShape(20.dp))
                        .testTag("share_card_preview"),
                    contentScale = ContentScale.Crop)
            } else {
                Box(Modifier.fillMaxWidth().aspectRatio(1080f / 1350f)
                    .clip(RoundedCornerShape(20.dp)).background(PCard),
                    Alignment.Center) {
                    Text("Making your card…", color = PDim)
                }
            }
            Spacer(Modifier.height(20.dp))
            PillBtn("Share card", active = true,
                modifier = Modifier.fillMaxWidth().testTag("share_card_send")) {
                val b = card ?: return@PillBtn
                scope.launch {
                    runCatching {
                        val file = withContext(Dispatchers.IO) {
                            val dir = File(ctx.cacheDir, "share")
                                .apply { mkdirs() }
                            File(dir, "themis-card.png").apply {
                                FileOutputStream(this).use {
                                    b.compress(Bitmap.CompressFormat.PNG,
                                        100, it)
                                }
                            }
                        }
                        val uri = FileProvider.getUriForFile(ctx,
                            ctx.packageName + ".fileprovider", file)
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "image/png"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            putExtra(Intent.EXTRA_TEXT,
                                "${track.title} — ${track.displayArtist}\n" +
                                    ShareLinks.track(track))
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        ctx.startActivity(
                            Intent.createChooser(intent, "Share card"))
                    }.onFailure { actions.toast("Could not share card") }
                }
            }
            Spacer(Modifier.height(12.dp))
            PillBtn("Save to photos",
                modifier = Modifier.fillMaxWidth().testTag("share_card_save")) {
                val b = card ?: return@PillBtn
                scope.launch {
                    val ok = withContext(Dispatchers.IO) {
                        runCatching { saveCardToPictures(ctx, b) }
                            .getOrDefault(false)
                    }
                    actions.toast(if (ok) "Saved to Pictures/THEMIS"
                        else "Could not save card")
                }
            }
            Spacer(Modifier.height(12.dp))
            PillBtn("Copy song link",
                modifier = Modifier.fillMaxWidth().testTag("share_card_copy")) {
                val cm = ctx.getSystemService(
                    android.content.ClipboardManager::class.java)
                cm?.setPrimaryClip(android.content.ClipData.newPlainText(
                    "THEMIS song", ShareLinks.track(track)))
                actions.toast("Link copied")
            }
            Spacer(Modifier.height(32.dp))
        }
    }
}

private fun renderShareCard(track: Track): Bitmap {
    val w = 1080; val h = 1350
    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bmp)
    canvas.drawColor(android.graphics.Color.BLACK)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    // Art block.
    val artUrl = track.art(720)
    val art = artUrl?.let {
        runCatching {
            URL(it).openStream().use { s -> BitmapFactory.decodeStream(s) }
        }.getOrNull()
    }
    val artRect = RectF(90f, 90f, w - 90f, 90f + (w - 180f))
    if (art != null) {
        val side = min(art.width, art.height)
        val src = android.graphics.Rect(
            (art.width - side) / 2, (art.height - side) / 2,
            (art.width + side) / 2, (art.height + side) / 2)
        canvas.drawBitmap(art, src, artRect, paint)
    } else {
        paint.color = android.graphics.Color.rgb(26, 26, 28)
        canvas.drawRoundRect(artRect, 36f, 36f, paint)
        paint.color = android.graphics.Color.WHITE
        paint.textSize = 220f
        paint.textAlign = Paint.Align.CENTER
        canvas.drawText("♪", w / 2f, artRect.centerY() + 76f, paint)
    }
    paint.textAlign = Paint.Align.LEFT
    paint.color = android.graphics.Color.WHITE
    paint.typeface = android.graphics.Typeface.DEFAULT_BOLD
    paint.textSize = 64f
    val title = ellipsize(track.title, paint, w - 180f)
    canvas.drawText(title, 90f, artRect.bottom + 110f, paint)
    paint.typeface = android.graphics.Typeface.DEFAULT
    paint.color = android.graphics.Color.rgb(154, 154, 163)
    paint.textSize = 46f
    canvas.drawText(ellipsize(track.displayArtist, paint, w - 180f),
        90f, artRect.bottom + 180f, paint)
    paint.color = android.graphics.Color.WHITE
    paint.typeface = android.graphics.Typeface.DEFAULT_BOLD
    paint.textSize = 40f
    canvas.drawText("THEMIS", 90f, h - 80f, paint)
    paint.typeface = android.graphics.Typeface.DEFAULT
    paint.color = android.graphics.Color.rgb(154, 154, 163)
    paint.textSize = 34f
    paint.textAlign = Paint.Align.RIGHT
    canvas.drawText("Your chief music officer", w - 90f, h - 80f, paint)
    return bmp
}

private fun ellipsize(text: String, paint: Paint, maxWidth: Float): String {
    if (paint.measureText(text) <= maxWidth) return text
    var t = text
    while (t.isNotEmpty() && paint.measureText(t + "…") > maxWidth)
        t = t.dropLast(1)
    return t.trimEnd() + "…"
}

private fun saveCardToPictures(ctx: Context, bmp: Bitmap): Boolean {
    val name = "themis-card-${System.currentTimeMillis()}.png"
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

/** Avatar upload: photo picker, centre-crop square, compress,
 *  POST profile/avatar (iPhone ProfileView). Uploaded photo wins
 *  over any Google picture because the server returns it as
 *  `picture` and we also cache it locally per account. */
@Composable
fun AvatarScreen(me: JSONObject, actions: Actions, onBack: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val username = me.optString("username")
    var pic by remember {
        mutableStateOf(
            ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                .getString("avatar_url_$username", null)
                ?: Api.mediaUrl(me.optString("picture").ifBlank { null }))
    }
    var busy by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(
        ActivityResultContracts.PickVisualMedia()) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        busy = true
        scope.launch {
            val result = withContext(Dispatchers.IO) {
                runCatching {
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
                    Base64.encodeToString(out.toByteArray(),
                        Base64.NO_WRAP)
                }
            }
            val encoded = result.getOrNull()
            if (encoded == null) {
                busy = false
                actions.toast("Could not read that photo")
                return@launch
            }
            runCatching {
                Api.post("profile/avatar",
                    JSONObject().put("image", encoded))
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
                actions.toast("Profile photo updated")
            }.onFailure { actions.toast("Upload failed — try again") }
            busy = false
        }
    }
    Column(Modifier.fillMaxSize().testTag("avatar_screen")) {
        ScreenTitle("Profile photo", "Shown on your profile and notes",
            onBack)
        Column(Modifier.padding(horizontal = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Spacer(Modifier.height(16.dp))
            if (pic != null) {
                Cover(pic, Modifier.size(160.dp).testTag("avatar_current"),
                    radius = 99, desc = username)
            } else {
                Box(Modifier.size(160.dp).clip(CircleShape)
                    .background(PHighlight).testTag("avatar_current"),
                    Alignment.Center) {
                    Text(username.take(1).uppercase().ifBlank { "T" },
                        color = Color.White, fontSize = 56.sp,
                        fontWeight = FontWeight.Bold)
                }
            }
            Spacer(Modifier.height(28.dp))
            PillBtn(if (busy) "Uploading…" else "Choose photo",
                active = true,
                modifier = Modifier.fillMaxWidth().testTag("avatar_choose")) {
                if (!busy) picker.launch(PickVisualMediaRequest(
                    ActivityResultContracts.PickVisualMedia.ImageOnly))
            }
            Spacer(Modifier.height(12.dp))
            Text("Square crop, resized before upload. Your uploaded " +
                "photo replaces any Google picture everywhere in THEMIS.",
                color = PDim, fontSize = 13.sp)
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
            .padding(horizontal = 20.dp)) {
            Column(Modifier.clip(RoundedCornerShape(16.dp))
                .background(PCard)) {
                val rows = saved.ifEmpty {
                    listOf(Accounts.Saved(current, ""))
                }
                rows.forEachIndexed { i, acct ->
                    if (i > 0) ParityDivider()
                    Row(verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth()
                            .padding(horizontal = 18.dp, vertical = 14.dp)
                            .testTag("account_${acct.username}")) {
                        Box(Modifier.size(44.dp).clip(CircleShape)
                            .background(PHighlight), Alignment.Center) {
                            Text(acct.username.take(1).uppercase()
                                .ifBlank { "T" }, color = Color.White,
                                fontWeight = FontWeight.Bold)
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(acct.username, color = Color.White,
                                fontWeight = FontWeight.SemiBold)
                            Text(if (acct.username == current)
                                    "Signed in now" else "Tap Switch to use",
                                color = PDim, fontSize = 13.sp)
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
            Text("Adding an account keeps this one saved here. " +
                "Removing an account signs only that account out " +
                "on this phone.",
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
        ScreenTitle("Quick actions",
            "Long-press the THEMIS icon on your home screen", onBack)
        Column(Modifier.padding(horizontal = 20.dp)) {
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
            Spacer(Modifier.height(16.dp))
            Text("The like action always names the song that is " +
                "playing and flips between Add and Remove.",
                color = PDim, fontSize = 13.sp)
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
