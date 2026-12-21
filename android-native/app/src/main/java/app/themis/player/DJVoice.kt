package app.themis.player

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import java.io.File
import java.net.URLEncoder
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Request

/**
 * DJ voice: server Edge Andrew only (Excel pick 2026-12-20,
 * option 5 en-US-AndrewNeural -5%, same as iPhone build155).
 * NO system-TTS fallback, no substitute voice ever: if synth is
 * late, heartbeat + music start and Andrew joins over ducked
 * music when ready. Pregen/cache hits are instant (~0.02s);
 * cold dynamic lines synth server-side (~10s) then cache.
 * GET /dj/voice?text=<line>&wait=25 via Api.client + ?t= token.
 */
class DJVoice(private val context: Context) {
    private var player: MediaPlayer? = null
    private val scope = kotlinx.coroutines.CoroutineScope(
        kotlinx.coroutines.SupervisorJob() + Dispatchers.IO)
    private val cache = java.util.concurrent.ConcurrentHashMap<String, File>()
    private val inFlight =
        java.util.concurrent.ConcurrentHashMap<String,
            kotlinx.coroutines.Deferred<File?>>()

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

    /** Warm the cache for a likely line (pivot/failed/opening). */
    fun prefetch(line: String) { fetchAsync(line) }

    private fun fetchAsync(line: String):
            kotlinx.coroutines.Deferred<File?> {
        cache[line]?.let {
            return kotlinx.coroutines.CompletableDeferred(it)
        }
        return inFlight.computeIfAbsent(line) {
            scope.async {
                val f = fetchVoiceFile(line)
                if (f != null) cache[line] = f
                inFlight.remove(line)
                f
            }
        }
    }

    /** Speak one line in Andrew's voice. Grace 2.2s over the
     *  heartbeat: cached/pregen lines play before music; a cold
     *  line returns after grace so music starts, then Andrew
     *  joins ducked. Never blocks music, never substitutes. */
    suspend fun speak(line: String) {
        stop()
        val job = fetchAsync(line)
        val file = withTimeoutOrNull(2_200) { job.await() }
        if (file != null) {
            playFile(file)
        } else {
            scope.launch {
                val late = runCatching { job.await() }.getOrNull()
                if (late != null) playFile(late)
            }
        }
    }

    fun stop() {
        runCatching { player?.stop() }
        runCatching { player?.release() }
        player = null
    }

    private fun fetchVoiceFile(line: String): File? = runCatching {
        val enc = URLEncoder.encode(line, "UTF-8")
        val token = Api.currentToken()
        val url = "$BASE/dj/voice?text=$enc&wait=25" +
            if (!token.isNullOrBlank()) "&t=${URLEncoder.encode(token, "UTF-8")}" else ""
        val req = Request.Builder().url(url).apply {
            if (!token.isNullOrBlank()) header("Cookie", "themis_session=$token")
        }.build()
        val client = Api.client.newBuilder()
            .callTimeout(30, TimeUnit.SECONDS).build()
        client.newCall(req).execute().use { resp ->
            if (resp.code != 200) return@use null
            val bytes = resp.body?.bytes() ?: return@use null
            if (bytes.size <= 2_000) return@use null
            val f = File(context.cacheDir,
                "dj_voice_${line.hashCode()}.mp3")
            f.writeBytes(bytes)
            f
        }
    }.getOrNull()

    private suspend fun playFile(file: File): Boolean {
        audioManager?.requestAudioFocus(focusRequest)
        try {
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
            return done != false
        } finally {
            audioManager?.abandonAudioFocusRequest(focusRequest)
        }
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
