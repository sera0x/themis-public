package app.themis.player

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.io.File
import java.net.URLEncoder
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Request

/**
 * DJ voice (Excel 2026-12-20: "The voice isnt talking" -- 0.5.6
 * shipped text + opening sound only, the voice was never wired).
 *
 * Route, in order, so the DJ ALWAYS talks and music never blocks:
 * 1. Server Kokoro voice (Excel's pick: Kokoro5 am_echo):
 *    GET https://themis.dkit.name.ng/dj/voice?text=<line>&wait=0
 *    via Api.client (session cookie jar) + ?t= token, like /audio.
 *    Live contract (2026-12-20): 200 audio/mpeg (cache hit is
 *    instant, common greetings pre-generated), 202 pending
 *    (retry after 3s), 503 busy. Synth can take ~20s under load,
 *    so: request early with wait=0, poll a 202 once after 3s, and
 *    if it is not ready by speak-time fall through to TTS.
 * 2. On-device system TTS (TextToSpeech, smooth male, rate 0.95,
 *    pitch 0.9) -- free, offline, instant.
 * speak() returns when the line finishes, or on a watchdog timeout
 * if anything wedges, so the caller can always start playback.
 */
class DJVoice(private val context: Context) {
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var ttsFailed = false
    private var player: MediaPlayer? = null

    private val audioManager =
        context.getSystemService(AudioManager::class.java)
    private val focusRequest =
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            ).build()

    /** Speak one dynamic line. Music must already be paused/ducked
     *  by the caller; playback starts when this returns. */
    suspend fun speak(line: String) {
        stop()
        audioManager?.requestAudioFocus(focusRequest)
        try {
            if (speakFromServer(line)) return
            speakOnDevice(line)
        } finally {
            audioManager?.abandonAudioFocusRequest(focusRequest)
        }
    }

    fun stop() {
        runCatching { player?.stop() }
        runCatching { player?.release() }
        player = null
        runCatching { tts?.stop() }
    }

    // ---- 1. Server Kokoro voice ----

    private suspend fun speakFromServer(line: String): Boolean {
        // wait=0: never hold the line hostage to a slow synth.
        // 200 -> play it. 202 -> poll once after retry_after (3s).
        // 503 / error / still pending -> on-device TTS speaks now;
        // the server keeps synthesising and caches for next time.
        for (attempt in 0 until 2) {
            val (file, status) = withTimeoutOrNull(5_000) {
                withContext(Dispatchers.IO) { fetchVoiceFile(line) }
            } ?: (null to 0)
            if (status == 200 && file != null) return playFile(file)
            if (status != 202 || attempt == 1) return false
            kotlinx.coroutines.delay(3_000)
        }
        return false
    }

    private fun fetchVoiceFile(line: String): Pair<File?, Int> = runCatching {
        val enc = URLEncoder.encode(line, "UTF-8")
        val token = Api.currentToken()
        val url = "$BASE/dj/voice?text=$enc&wait=0" +
            if (!token.isNullOrBlank()) "&t=${URLEncoder.encode(token, "UTF-8")}" else ""
        val req = Request.Builder().url(url).apply {
            if (!token.isNullOrBlank()) header("Cookie", "themis_session=$token")
        }.build()
        val client = Api.client.newBuilder()
            .callTimeout(5, TimeUnit.SECONDS).build()
        client.newCall(req).execute().use { resp ->
            if (resp.code != 200) return@use null to resp.code
            val bytes = resp.body?.bytes() ?: return@use null to resp.code
            if (bytes.size <= 2_000) return@use null to resp.code
            val f = File(context.cacheDir, "dj_voice.mp3")
            f.writeBytes(bytes)
            f to 200
        }
    }.getOrDefault(null to 0)

    private suspend fun playFile(file: File): Boolean {
        val mp = MediaPlayer()
        player = mp
        val prepared = runCatching {
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            mp.setDataSource(file.absolutePath)
            mp.prepare()
            mp.duration > 300
        }.getOrDefault(false)
        if (!prepared) {
            runCatching { mp.release() }
            if (player === mp) player = null
            return false
        }
        val capMs = (mp.duration + 3_000).toLong().coerceAtMost(25_000)
        val done = withTimeoutOrNull(capMs) {
            suspendCancellableCoroutine<Boolean> { cont ->
                mp.setOnCompletionListener {
                    if (cont.isActive) cont.resume(true)
                }
                mp.setOnErrorListener { _, _, _ ->
                    if (cont.isActive) cont.resume(false)
                    true
                }
                cont.invokeOnCancellation { runCatching { mp.stop() } }
                runCatching { mp.start() }
                    .onFailure { if (cont.isActive) cont.resume(false) }
            }
        }
        runCatching { mp.release() }
        if (player === mp) player = null
        // True even on watchdog timeout: the line was talking, do
        // not repeat it on TTS. False only on a real play error.
        return done != false
    }

    // ---- 2. On-device system TTS (always talks) ----

    private suspend fun speakOnDevice(line: String) {
        if (!ensureTts()) return  // no engine: never block playback
        val t = tts ?: return
        val capMs = (line.length * 100L + 3_000).coerceIn(5_000, 18_000)
        withTimeoutOrNull(capMs) {
            suspendCancellableCoroutine<Unit> { cont ->
                t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(id: String?) {}
                    override fun onDone(id: String?) {
                        if (cont.isActive) cont.resume(Unit)
                    }
                    @Deprecated("deprecated")
                    override fun onError(id: String?) {
                        if (cont.isActive) cont.resume(Unit)
                    }
                    override fun onError(id: String?, code: Int) {
                        if (cont.isActive) cont.resume(Unit)
                    }
                })
                cont.invokeOnCancellation { runCatching { t.stop() } }
                val r = t.speak(line, TextToSpeech.QUEUE_FLUSH, null, "dj-line")
                if (r == TextToSpeech.ERROR && cont.isActive) cont.resume(Unit)
            }
        }
        runCatching { t.stop() }
    }

    private suspend fun ensureTts(): Boolean {
        if (ttsReady) return true
        if (ttsFailed) return false
        val ok = withTimeoutOrNull(3_000) {
            suspendCancellableCoroutine<Boolean> { cont ->
                tts = TextToSpeech(context.applicationContext) { status ->
                    if (cont.isActive) cont.resume(status == TextToSpeech.SUCCESS)
                }
            }
        } ?: false
        if (!ok) {
            ttsFailed = true
            return false
        }
        val t = tts ?: return false
        runCatching {
            t.language = Locale.US
            // Smooth male: en voice, male name hints, highest quality.
            val male = t.voices?.filter { it.locale.language == "en" }
                ?.sortedWith(
                    compareByDescending<android.speech.tts.Voice> { it.quality }
                        .thenByDescending { v ->
                            listOf("male", "man", "david", "ryan")
                                .any { v.name.lowercase().contains(it) }
                        }
                )?.firstOrNull()
            if (male != null) t.voice = male
            t.setSpeechRate(0.95f)
            t.setPitch(0.9f)
        }
        ttsReady = true
        return true
    }
}

/** Dynamic DJ lines from the real queue (ported from dj_lines.py):
 *  real artists + count slots, rotating templates, pronunciation
 *  fixes for TTS. Display text in the UI stays the original names. */
object DJLines {
    private val pronounce = mapOf(
        "fakemink" to "fake mink", "QKReign" to "Q K Reign",
        "VIØXS" to "vee ox", "jnhygs" to "jin higgs",
        "Odetari" to "oh deh tah ree", "Asake" to "ah sah keh",
        "jutsu" to "joot soo",
    )

    fun say(name: String): String = pronounce[name] ?: name

    fun opening(artists: List<String>, count: Int, seed: Int): String {
        val hour = java.util.Calendar.getInstance()
            .get(java.util.Calendar.HOUR_OF_DAY)
        val a = artists.firstOrNull()?.let { say(it) } ?: "your next song"
        val b = if (artists.size > 1) say(artists[1]) else a
        val n = maxOf(count, artists.size)
        val lines = if (hour >= 22 || hour < 5) listOf(
            "Hi, I'm your DJ. It's late, so we're keeping it smooth. " +
                "$n songs lined up, starting with $a. Let's go.",
            "Hi, I'm your DJ. Night mode. $a first, then $b. " +
                "Tap switch if you want it faster.",
        ) else listOf(
            "Hi, I'm your DJ. We got tons of songs coming up. " +
                "Starting with $a, then $b next. Let's go.",
            "Hi, I'm your DJ. $n songs lined up, starting with $a. " +
                "If the vibe changes, just tap switch.",
            "Hi, I'm your DJ. First up $a, then $b. Same scene, same energy.",
        )
        return lines[((seed % lines.size) + lines.size) % lines.size]
    }

    fun pivot(nextArtist: String?, seed: Int): String {
        val a = nextArtist?.let { say(it) }
        val lines = if (a != null) listOf(
            "Switching it up. $a coming up.",
            "Alright, new direction. $a, let's go.",
            "Not feeling that one? $a next.",
        ) else listOf(
            "Switching it up. New direction, let's go.",
            "Alright, switching. Tons of songs coming up.",
        )
        return lines[((seed % lines.size) + lines.size) % lines.size]
    }
}
