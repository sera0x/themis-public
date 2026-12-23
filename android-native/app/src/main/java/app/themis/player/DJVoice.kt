package app.themis.player

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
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
 * DJ voice: server Edge voice first (Brian live server-side
 * since 2026-12-21; the client only asks GET /dj/voice and the
 * server picks the voice). Pregen/cache hits are instant; cold
 * dynamic lines synth server-side then cache.
 * FALLBACK (Claude DJ spec; Excel confirmed KEEP 2026-12-22
 * 22:29 WAT, reversing the 2026-12-20 no-substitute rule): if
 * the server voice fails or has not landed within
 * [SERVER_WAIT_MS], on-device TextToSpeech speaks the line --
 * the DJ is never silent. Balanced focus (2026-12-22) applies
 * to BOTH paths: matched USAGE_MEDIA+speech attributes, line
 * skipped if focus is not granted (call/other app wins), voice
 * stops on focus loss, stop() abandons focus immediately.
 * GET /dj/voice?text=<line>&wait=25 via Api.client + ?t= token.
 */
class DJVoice(private val context: Context) {
    companion object {
        // Every live voice instance (DJ screen, Switch, set
        // watcher each remember their own). An explicit play
        // outside DJ must silence whichever one is talking.
        private val live = java.util.Collections.synchronizedSet(
            java.util.Collections.newSetFromMap(
                java.util.WeakHashMap<DJVoice, Boolean>()))

        fun stopAll() {
            synchronized(live) { live.toList() }.forEach { it.stop() }
        }
    }

    init { live += this }

    private var player: MediaPlayer? = null
    private val scope = kotlinx.coroutines.CoroutineScope(
        kotlinx.coroutines.SupervisorJob() + Dispatchers.IO)
    private val cache = java.util.concurrent.ConcurrentHashMap<String, File>()
    private val inFlight =
        java.util.concurrent.ConcurrentHashMap<String,
            kotlinx.coroutines.Deferred<File?>>()

    private val audioManager =
        context.getSystemService(AudioManager::class.java)

    // Balanced focus (Excel 2026-12-22): the request attributes
    // must match the MediaPlayer attributes below (USAGE_MEDIA +
    // speech). The old USAGE_ASSISTANCE_ACCESSIBILITY request
    // mismatched the USAGE_MEDIA playback, so ducking/routing
    // behaved like an accessibility prompt fighting the music.
    // MAY_DUCK + willPauseWhenDucked=false: THEMIS music ducks
    // (Media3's own duck) while Brian talks, never pauses; if
    // something stronger takes focus (call), the voice stops
    // instead of talking over it.
    private val voiceAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private val focusRequest =
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(voiceAttributes)
            .setWillPauseWhenDucked(false)
            .setOnAudioFocusChangeListener { change ->
                if (change == AudioManager.AUDIOFOCUS_LOSS ||
                    change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                    stop()
                }
            }
            .build()

    // Bumped by stop() so a late-arriving line (cold synth) can
    // never start talking after the DJ was switched off, and a
    // late server file never double-talks over the TTS fallback.
    @Volatile private var generation = 0
    @Volatile private var tts: TextToSpeech? = null
    @Volatile private var ttsReady = false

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

    /** Speak one line: server voice if it lands within
     *  [SERVER_WAIT_MS] (cached/pregen lines are instant), else
     *  on-device TTS. A server failure (null) falls back at
     *  once; a slow synth falls back at the timeout and its
     *  late file is dropped (generation guard), never double
     *  talk. Callers pause music under the line, so the wait is
     *  bounded silence at worst, then the DJ talks either way.
     *  Focus-denied (call/other app) skips BOTH paths. */
    suspend fun speak(line: String) {
        stop()
        val gen = generation
        val job = fetchAsync(line)
        val file = withTimeoutOrNull(SERVER_WAIT_MS) { job.await() }
        if (gen != generation) return
        if (file != null && playFile(file, gen)) return
        if (gen != generation) return
        Api.logProof("dj-voice: server voice " +
            (if (file == null) "failed/timed out" else "unplayable") +
            ", TTS fallback")
        speakTts(line, gen)
    }

    fun stop() {
        generation++
        runCatching { player?.stop() }
        runCatching { player?.release() }
        player = null
        // Abandon NOW, not in playFile's finally: releasing the
        // MediaPlayer fires no completion, so that finally can
        // sit until the duration cap (up to 25s) with the music
        // still ducked after the DJ was switched off.
        runCatching { tts?.stop() }
        runCatching {
            audioManager?.abandonAudioFocusRequest(focusRequest)
        }
    }

    private fun ensureTts(): TextToSpeech? {
        tts?.let { return it }
        val created = runCatching {
            TextToSpeech(context.applicationContext) { status ->
                ttsReady = status == TextToSpeech.SUCCESS
                if (ttsReady) runCatching {
                    tts?.language = java.util.Locale.US
                    tts?.setAudioAttributes(voiceAttributes)
                }
            }
        }.getOrNull()
        tts = created
        return created
    }

    /** On-device TTS for one line; suspends until the utterance
     *  finishes/errors or [TTS_CAP_MS] passes. Engine init is
     *  async, so a cold engine gets a short ready-wait first.
     *  Same balanced-focus rules as the server voice: skipped
     *  if focus is not granted, stops on focus loss via the
     *  shared listener -> stop() -> tts.stop(). */
    private suspend fun speakTts(line: String, gen: Int) {
        val engine = ensureTts() ?: return
        var waited = 0L
        while (!ttsReady && waited < 3_000 && gen == generation) {
            kotlinx.coroutines.delay(100)
            waited += 100
        }
        if (!ttsReady || gen != generation) {
            Api.logProof("dj-voice: TTS engine not ready, line dropped")
            return
        }
        val granted = audioManager?.requestAudioFocus(focusRequest)
        if (granted != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            Api.logProof("dj-voice: TTS focus not granted=$granted, skipping")
            return
        }
        try {
            if (gen != generation) return
            val id = "dj_tts_$gen"
            val done = withTimeoutOrNull(TTS_CAP_MS) {
                suspendCancellableCoroutine<Boolean> { cont ->
                    engine.setOnUtteranceProgressListener(
                        object : UtteranceProgressListener() {
                            override fun onStart(utteranceId: String?) {}
                            override fun onDone(utteranceId: String?) {
                                if (utteranceId == id && cont.isActive) {
                                    cont.resume(true)
                                }
                            }
                            override fun onError(utteranceId: String?) {
                                if (utteranceId == id && cont.isActive) {
                                    cont.resume(false)
                                }
                            }
                            override fun onError(
                                utteranceId: String?, errorCode: Int) {
                                if (utteranceId == id && cont.isActive) {
                                    cont.resume(false)
                                }
                            }
                        })
                    cont.invokeOnCancellation {
                        runCatching { engine.stop() }
                    }
                    val params = Bundle().apply {
                        putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 1f)
                    }
                    val rc = engine.speak(line,
                        TextToSpeech.QUEUE_FLUSH, params, id)
                    if (rc != TextToSpeech.SUCCESS && cont.isActive) {
                        cont.resume(false)
                    }
                }
            }
            Api.logProof("dj-voice: TTS done=$done")
        } finally {
            // Generation-owned abandon, same as playFile.
            if (gen == generation) {
                audioManager?.abandonAudioFocusRequest(focusRequest)
            }
        }
    }

    companion object {
        /** Server-voice wait before TTS fallback. Pregen lines
         *  land in ~0.1s; 4s covers a warm synth without leaving
         *  paused music silent for a cold ~10s synth. */
        const val SERVER_WAIT_MS = 4_000L
        const val TTS_CAP_MS = 25_000L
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

    private suspend fun playFile(file: File, gen: Int): Boolean {
        if (gen != generation) return false
        // Never talk over a call/other app: if focus is not
        // granted, skip the line (music was never ducked).
        val granted = audioManager?.requestAudioFocus(focusRequest)
        if (granted != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            Api.logProof("dj-voice: focus not granted=$granted, skipping")
            return false
        }
        try {
            if (gen != generation) return false
            val mp = MediaPlayer()
            player = mp
            val prepared = runCatching {
                mp.setAudioAttributes(voiceAttributes)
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
            // Only the current generation owns the focus request;
            // a stale line finishing late must not abandon the
            // duck a newer line just requested (same request
            // object). stop() already abandoned for stale gens.
            if (gen == generation) {
                audioManager?.abandonAudioFocusRequest(focusRequest)
            }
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

    /** Locally generated mini-set commentary, used only when
     *  the server feed carries no per-set commentary. */
    fun setCommentary(artists: List<String>, setNumber: Int,
                      seed: Int): String {
        val a = artists.firstOrNull()?.let { say(it) }
        val b = if (artists.size > 1) say(artists[1]) else null
        val lines = when {
            a != null && b != null -> listOf(
                "Next set. $a, then $b. Keeping it locked.",
                "Alright, new set. Starting with $a, $b after that.",
                "Set $setNumber. $a first, then $b. Same energy.",
            )
            a != null -> listOf(
                "Next set. $a coming up.",
                "Alright, new set. $a, let's go.",
            )
            else -> listOf(
                "Next set. Same scene, keeping it rolling.",
                "Alright, new set. Let's go.",
            )
        }
        return lines[((seed + setNumber) % lines.size + lines.size) %
            lines.size]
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
