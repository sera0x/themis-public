package app.themis.player

import android.content.Context
import android.os.Build
import android.webkit.CookieManager
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Playback diagnostics, persisted so Settings can show the last
 *  resolve client/itag/error and the last ExoPlayer error code even
 *  after a restart. */
object PlaybackDiag {
    @Volatile var lastClient: String = ""
    @Volatile var lastItag: Int = 0
    @Volatile var lastError: String = ""
    @Volatile var lastVideoId: String = ""
    @Volatile var lastExoError: String = ""
    @Volatile var resolveOk: Int = 0
    @Volatile var resolveFail: Int = 0
    @Volatile var signedIn: Boolean = false
    @Volatile var lastAttempts: String = ""
    // Song cache (0.5.11): chunk hits/misses + MB on disk, so
    // Settings proves caching instead of Excel guessing.
    @Volatile var cacheHits: Int = 0
    @Volatile var cacheMisses: Int = 0
    @Volatile var cacheMb: Long = 0

    fun init(ctx: Context) {
        val p = ctx.getSharedPreferences("themis_diag", Context.MODE_PRIVATE)
        lastClient = p.getString("client", "") ?: ""
        lastItag = p.getInt("itag", 0)
        lastError = p.getString("error", "") ?: ""
        lastVideoId = p.getString("video", "") ?: ""
        lastExoError = p.getString("exo", "") ?: ""
        resolveOk = p.getInt("ok", 0)
        resolveFail = p.getInt("fail", 0)
        signedIn = p.getBoolean("signedIn", false)
        lastAttempts = p.getString("attempts", "") ?: ""
        cacheHits = p.getInt("cacheHits", 0)
        cacheMisses = p.getInt("cacheMisses", 0)
        cacheMb = PlayerCache.diskBytes(ctx) / (1024 * 1024)
    }

    fun save(ctx: Context) {
        ctx.getSharedPreferences("themis_diag", Context.MODE_PRIVATE).edit()
            .putString("client", lastClient).putInt("itag", lastItag)
            .putString("error", lastError).putString("video", lastVideoId)
            .putString("exo", lastExoError).putInt("ok", resolveOk)
            .putInt("fail", resolveFail)
            .putBoolean("signedIn", signedIn)
            .putString("attempts", lastAttempts)
            .putInt("cacheHits", cacheHits)
            .putInt("cacheMisses", cacheMisses).apply()
    }

    fun line(): String {
        val client = lastClient.ifBlank { "none yet" }
        val itag = if (lastItag > 0) " itag $lastItag" else ""
        val auth = if (signedIn) " signed-in" else " anonymous"
        val err = when {
            lastExoError.isNotBlank() -> " · player: $lastExoError"
            lastError.isNotBlank() -> " · $lastError"
            else -> ""
        }
        val attempts = if (lastAttempts.isNotBlank())
            " · $lastAttempts" else ""
        return "Resolve: $client$itag$auth · ok $resolveOk / fail $resolveFail$err$attempts" +
            " · song cache $cacheMb MB · hits $cacheHits"
    }
}

/**
 * Device-first YouTube resolve, exact iPhone parity
 * (native/THEMIS/OnDeviceResolver.swift): ANDROID_VR 1.65.10 and
 * VISIONOS 1.02 race, first plain googlevideo URL that passes the
 * ShadeTube middle-probe wins (iPhone build 64). Neither
 * client needs a PO token. playbackContext html5Preference=
 * HTML5_PREF_WANTS is required (else SABR-only).
 * SimpMusic-Android comparison (2026-12-18, patterns reimplemented,
 * no GPL code copied): its Android resolve is WEB_REMIX metadata +
 * PipePipe/NewPipe decipher tiers, and web cookies/SAPISIDHASH go
 * ONLY to web clients (music.youtube.com origin) and the extractor
 * token store — native/plain clients (VISIONOS on iOS, ANDROID for
 * live) are sent NO cookie, NO Origin/Referer, and an anonymous
 * visitorData; SimpMusic notes ANDROID_VR is refused
 * LOGIN_REQUIRED with the signed-in session's visitor id and
 * ANDROID_MUSIC refuses the web cookie outright. THEMIS did the
 * opposite: signed race first (web cookie + SAPISIDHASH on
 * VR/VISIONOS/TV-embed, Origin youtube.com), visitorData harvested
 * from signed responses and reused anonymous, Origin/Referer on
 * the googlevideo fetch. That is the signed-in-only failure class:
 * connecting made resolve worse, urls/probes refused, ExoPlayer
 * 2004. Fix: plain clients always anonymous, anonymous-only
 * visitorData, UA-only stream headers. TVHTML5_SIMPLY_EMBEDDED_
 * PLAYER is the third plain-URL client. Server /audio proxy stays
 * the last fallback.
 */
object OnDeviceResolver {
    data class Resolved(val url: String, val headers: Map<String, String>,
                        val client: String, val itag: Int)

    private const val VR_VERSION = "1.65.10"
    private const val VR_UA =
        "com.google.android.apps.youtube.vr.oculus/1.65.10 " +
        "(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
    private const val VISION_VERSION = "1.02"
    private const val VISION_UA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private const val SAFARI_UA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"

    private val http = OkHttpClient.Builder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()
    private val pool = Executors.newFixedThreadPool(3)
    // Sentinel wantItag for the video-low pick (see attempt).
    private const val WANT_VIDEO_LOW = -133
    private val cache = mutableMapOf<String, Pair<Resolved, Long>>()
    // Negative cache: a 403 (datacenter/bot-check) must not re-block
    // every ExoPlayer retry for 8-10s each. Fail fast to proxy.
    private val failCache = mutableMapOf<String, Long>()
    // Client whose URL ExoPlayer was refused (403/404/410) for a key:
    // the next resolve for that key must use the other client, not
    // re-race and possibly re-pick the refused one. Consumed by the
    // next resolveBlocking for the key.
    private val bannedClient = mutableMapOf<String, String>()

    /** Evict the cached URL for a track after the player was refused
     *  it, and ban its client for the next resolve of that track.
     *  Returns the evicted client tag, or null if nothing was cached. */
    fun evict(videoId: String, quality: String): String? {
        val key = "$videoId|$quality"
        synchronized(cache) {
            val evicted = cache.remove(key)?.first
            // Always clear the negative cache too: when resolve
            // failed and the server proxy was the URL ExoPlayer got
            // refused (403/2004), nothing is cached here and the
            // failCache entry would otherwise block re-resolve for
            // minutes, sending every retry back to the dead proxy.
            failCache.remove(key)
            if (evicted != null) bannedClient[key] = evicted.client
            return evicted?.client
        }
    }

    /** Drop every cached/negative entry (e.g. after Connect
     *  YouTube changes the auth state resolve depends on). */
    fun clearCaches() {
        synchronized(cache) {
            cache.clear(); failCache.clear(); bannedClient.clear()
        }
    }

    @Volatile private var visitorData: String? = null

    fun init(ctx: Context) {
        PlaybackDiag.init(ctx)
        visitorData = ctx.getSharedPreferences("themis_diag",
            Context.MODE_PRIVATE).getString("anonVisitorData", null)
    }

    private fun rememberVisitor(ctx: Context, vd: String) {
        if (vd.isBlank() || vd == visitorData) return
        visitorData = vd
        ctx.getSharedPreferences("themis_diag", Context.MODE_PRIVATE)
            .edit().putString("anonVisitorData", vd).apply()
    }

    /** Signed-in cookies harvested from the connect WebView store.
     *  Full auth set (not just the classic five): modern Google
     *  sessions also carry __Secure-1/3PSID + __Secure-1/3PAPISID,
     *  and YouTube can LOGIN_REQUIRED a request whose cookie set
     *  is a partial subset of the session. Both youtube.com and
     *  music.youtube.com stores are read and merged. */
    private fun authCookies(): Map<String, String> {
        val wanted = setOf(
            "SID", "HSID", "SSID", "APISID", "SAPISID",
            "__Secure-1PSID", "__Secure-3PSID",
            "__Secure-1PAPISID", "__Secure-3PAPISID",
            "__Secure-1PSIDTS", "__Secure-3PSIDTS",
            "LOGIN_INFO", "PREF", "SOCS",
        )
        val out = mutableMapOf<String, String>()
        for (host in listOf("https://www.youtube.com",
                            "https://music.youtube.com")) {
            val raw = runCatching {
                CookieManager.getInstance().getCookie(host)
            }.getOrNull().orEmpty()
            for (part in raw.split(";")) {
                val kv = part.trim().split("=", limit = 2)
                if (kv.size == 2 && kv[0] in wanted &&
                    kv[1].isNotBlank()) out[kv[0]] = kv[1]
            }
        }
        return out
    }

    fun hasAuthCookies(): Boolean {
        val c = authCookies()
        return c.containsKey("SAPISID") ||
            c.containsKey("__Secure-3PAPISID")
    }

    /** Blocking resolve (called from ExoPlayer's loader thread). */
    fun resolveBlocking(ctx: Context, videoId: String,
                        quality: String): Resolved? {
        val key = "$videoId|$quality"
        synchronized(cache) {
            cache[key]?.let { (r, exp) ->
                if (exp > System.currentTimeMillis()) return r
            }
            failCache[key]?.let { until ->
                if (until > System.currentTimeMillis()) return null
            }
        }
        // Balanced = itag 250 Opus ~70 kbps, the real middle tier
        // (AAC has no middle: 139 ~48k, 140 ~128k). Opus decode is
        // Android 10+ (API 29); older phones fall back to High AAC
        // rather than a stream they cannot play.
        val wantItag = when {
            quality == "low" -> 139
            quality == "balanced" &&
                Build.VERSION.SDK_INT >= 29 -> 250
            else -> 140
        }
        val exclude = synchronized(cache) { bannedClient.remove(key) }
        val errors = mutableListOf<String>()
        // Signed-in state is diagnostics/label truth only: plain
        // clients never carry the web session (see class doc).
        PlaybackDiag.signedIn = hasAuthCookies()
        var result = race(ctx, videoId, wantItag, exclude,
            errors = errors)
        if (result == null && visitorData == null) {
            fetchVisitorData(ctx)
            if (visitorData != null) {
                result = race(ctx, videoId, wantItag, exclude,
                    errors = errors)
            }
        }
        PlaybackDiag.lastAttempts = errors.distinct()
            .joinToString("; ").take(240)
        PlaybackDiag.lastVideoId = videoId
        if (result != null) {
            PlaybackDiag.resolveOk++
            PlaybackDiag.lastClient = result.client
            PlaybackDiag.lastItag = result.itag
            PlaybackDiag.lastError = ""
            PlaybackDiag.lastExoError = ""
            synchronized(cache) {
                cache[key] = result to expiryMs(result.url)
            }
        } else {
            PlaybackDiag.resolveFail++
            PlaybackDiag.lastError =
                errors.distinct().joinToString("; ").take(240)
            synchronized(cache) {
                // Short negative cache only: auth state / IP bot
                // flags change, and a 5-minute block sent every
                // retry to the server proxy (the 403/2004 loop).
                failCache[key] = System.currentTimeMillis() + 30_000
            }
        }
        PlaybackDiag.save(ctx)
        Api.logProof("resolve ${if (result != null) "ok" else "fail"} " +
            "id=$videoId client=${result?.client} itag=${result?.itag} " +
            "err=${PlaybackDiag.lastError}")
        return result
    }

    /** Muted Discover video layer (0.5.3): same anonymous
     *  plain-client player request, video/mp4 pick instead of
     *  audio -- itag 133 (240p video-only) preferred, else the
     *  lowest video/mp4 at/under 360p. Never itag 18 (muxed:
     *  duplicates the audio bytes the preview already streams),
     *  never WebM/VP9, never ciphered. Cached under
     *  "videoId|video-low" with the URL's own expiry; failure is
     *  null and the cover simply stays. Blocking: call off-main. */
    fun resolveVideoLowBlocking(ctx: Context, videoId: String): Resolved? {
        val key = "$videoId|video-low"
        synchronized(cache) {
            cache[key]?.let { (r, exp) ->
                if (exp > System.currentTimeMillis()) return r
            }
            failCache[key]?.let { until ->
                if (until > System.currentTimeMillis()) return null
            }
        }
        val errors = mutableListOf<String>()
        var result = race(ctx, videoId, WANT_VIDEO_LOW, null,
            errors = errors)
        if (result == null && visitorData == null) {
            fetchVisitorData(ctx)
            if (visitorData != null) {
                result = race(ctx, videoId, WANT_VIDEO_LOW, null,
                    errors = errors)
            }
        }
        if (result != null) {
            synchronized(cache) {
                cache[key] = result to expiryMs(result.url)
            }
        } else {
            synchronized(cache) {
                failCache[key] = System.currentTimeMillis() + 30_000
            }
        }
        Api.logProof("discover video resolve " +
            (if (result != null) "ok itag=${result.itag}" else "fail") +
            " id=$videoId")
        return result
    }

    private fun expiryMs(url: String): Long {
        val m = Regex("[?&]expire=(\\d+)").find(url)
        val exp = m?.groupValues?.get(1)?.toLongOrNull()
        return if (exp != null) (exp - 600) * 1000
        else System.currentTimeMillis() + 3_600_000
    }

    private enum class Client(val tag: String) {
        VR("ANDROID_VR"), VISION("VISIONOS"),
        TV_EMBED("TVHTML5_SIMPLY_EMBEDDED_PLAYER"),
    }

    private fun race(ctx: Context, videoId: String,
                     wantItag: Int,
                     excludeClient: String? = null,
                     errors: MutableList<String> = mutableListOf(),
                     ): Resolved? {
        val clients = Client.values().filter { it.tag != excludeClient }
        val futures = clients.map { client ->
            pool.submit(Callable {
                attempt(ctx, videoId, wantItag, client, errors)
            })
        }
        // iPhone races both; first answer that passes the probe wins.
        // (build 64, ShadeTube probe-before-play) A resolved URL is
        // not proven until a 1 KB range from its middle answers.
        // Refused URLs never reach ExoPlayer, where they used to be
        // retried from cache unchanged.
        val checked = mutableSetOf<Int>()
        val deadline = System.currentTimeMillis() + 12_000
        while (true) {
            for ((i, f) in futures.withIndex()) {
                if (i in checked || !f.isDone) continue
                checked.add(i)
                val r = runCatching { f.get() }.getOrNull()
                if (r != null && probe(r, errors)) {
                    futures.forEach { it.cancel(true) }
                    return r
                }
            }
            if (futures.all { it.isDone } &&
                checked.size == futures.size) return null
            // A probe can eat most of the deadline; a candidate that
            // already answered still gets its probe after it.
            val pendingAnswer = futures.withIndex().any { (i, f) ->
                i !in checked && f.isDone
            }
            if (System.currentTimeMillis() >= deadline &&
                !pendingAnswer) break
            Thread.sleep(60)
        }
        futures.forEach { it.cancel(true) }
        return null
    }

    /** ShadeTube's probe, exact iPhone port
     *  (native/THEMIS/OnDeviceResolver.swift probe()): 1 KB from the
     *  middle of the stream (range=<clen/2>-<clen/2+1023> when
     *  clen > 8192, else 0-1023), winning client's headers, 6 s
     *  timeout. YouTube enforcement refuses some URLs only past the
     *  first MB, so a head request proves nothing. Network trouble
     *  (no answer) hands the URL on anyway; a refusal
     *  (403/404/410) rejects it here. */
    private fun probe(r: Resolved,
                      errors: MutableList<String>): Boolean {
        val httpUrl = r.url.toHttpUrlOrNull() ?: return true
        val length = httpUrl.queryParameter("clen")?.toLongOrNull() ?: 0L
        val at = if (length > 8192) length / 2 else 0L
        val url = httpUrl.newBuilder()
            .addQueryParameter("range", "$at-${at + 1023}")
            .build()
        val builder = Request.Builder().url(url)
        for ((k, v) in r.headers) builder.header(k, v)
        val call = http.newCall(builder.build())
        call.timeout().timeout(6, TimeUnit.SECONDS)
        return try {
            call.execute().use { resp ->
                val code = resp.code
                if (code == 403 || code == 404 || code == 410) {
                    synchronized(errors) {
                        errors += "${r.client} PROBE HTTP $code"
                    }
                    PlaybackDiag.lastError = "PROBE refused HTTP $code"
                    Api.logProof("probe refused HTTP $code " +
                        "client=${r.client} itag=${r.itag}")
                    false
                } else true
            }
        } catch (e: Exception) {
            // iPhone: only cancellation rejects; no-answer passes.
            !Thread.currentThread().isInterrupted
        }
    }

    private fun fetchVisitorData(ctx: Context) {
        runCatching {
            val req = Request.Builder()
                .url("https://www.youtube.com/watch?v=aqz-KE-bpKQ" +
                    "&bpctr=9999999999&has_verified=1")
                .header("User-Agent", SAFARI_UA)
                .header("Cookie", "PREF=hl=en&tz=UTC; SOCS=CAI")
                .build()
            http.newCall(req).execute().use { resp ->
                val body = resp.body?.string().orEmpty()
                val marker = "\"visitorData\":\""
                val start = body.indexOf(marker)
                if (start >= 0) {
                    val rest = body.substring(start + marker.length)
                    val end = rest.indexOf('"')
                    if (end > 0) rememberVisitor(ctx, rest.substring(0, end))
                }
            }
        }
    }

    private fun attempt(ctx: Context, videoId: String, wantItag: Int,
                        which: Client,
                        errors: MutableList<String>): Resolved? {
        val tag = which.tag
        fun fail(msg: String): Resolved? {
            synchronized(errors) { errors += "$tag $msg" }
            PlaybackDiag.lastError = "$tag $msg"
            return null
        }
        val client = JSONObject()
        val userAgent: String
        val clientName: String
        val clientVersion: String
        when (which) {
            Client.VR -> {
                client.put("clientName", "ANDROID_VR")
                    .put("clientVersion", VR_VERSION)
                    .put("deviceMake", "Oculus")
                    .put("deviceModel", "Quest 3")
                    .put("osName", "Android").put("osVersion", "12L")
                    .put("androidSdkVersion", 32)
                userAgent = VR_UA; clientName = "28"
                clientVersion = VR_VERSION
            }
            Client.VISION -> {
                client.put("clientName", "VISIONOS")
                    .put("clientVersion", VISION_VERSION)
                    .put("deviceMake", "Apple")
                    .put("deviceModel", "Vision Pro")
                    .put("osName", "iOS").put("osVersion", "26.0")
                userAgent = VISION_UA; clientName = "101"
                clientVersion = VISION_VERSION
            }
            Client.TV_EMBED -> {
                // Plain-URL embedded TV client; needs the embed
                // third-party context or it 403s.
                client.put("clientName",
                        "TVHTML5_SIMPLY_EMBEDDED_PLAYER")
                    .put("clientVersion", "2.0")
                userAgent = "Mozilla/5.0 (ChromiumStylePlatform) " +
                    "Cobalt/Version"
                clientName = "85"; clientVersion = "2.0"
            }
        }
        client.put("hl", "en").put("gl", "US")
        visitorData?.let { client.put("visitorData", it) }
        val context = JSONObject().put("client", client)
        if (which == Client.TV_EMBED) {
            context.put("thirdParty", JSONObject()
                .put("embedUrl", "https://www.youtube.com/"))
        }
        val cpn = (1..16).map {
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"[
                kotlin.random.Random.nextInt(64)]
        }.joinToString("")
        val body = JSONObject()
            .put("videoId", videoId)
            .put("cpn", cpn)
            .put("context", context)
            .put("playbackContext", JSONObject().put(
                "contentPlaybackContext", JSONObject()
                    .put("html5Preference", "HTML5_PREF_WANTS")))
            .put("racyCheckOk", true)
            .put("contentCheckOk", true)

        // Anonymous plain-client request, SimpMusic nativePlayer
        // shape: UA + client name/version (+ anonymous visitor id).
        // No Cookie, no Authorization, no Origin/Referer — those
        // belong to web clients only.
        val builder = Request.Builder()
            .url("https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
            .post(body.toString()
                .toRequestBody("application/json".toMediaType()))
            .header("Content-Type", "application/json")
            .header("X-Youtube-Client-Name", clientName)
            .header("X-Youtube-Client-Version", clientVersion)
            .header("User-Agent", userAgent)
        visitorData?.let { builder.header("X-Goog-Visitor-Id", it) }

        val payload: String
        try {
            http.newCall(builder.build()).execute().use { resp ->
                if (!resp.isSuccessful) {
                    return fail("HTTP ${resp.code}")
                }
                payload = resp.body?.string().orEmpty()
            }
        } catch (e: Exception) {
            return fail("${e.javaClass.simpleName}: ${e.message}")
        }
        val json = runCatching { JSONObject(payload) }.getOrNull()
            ?: return fail("unreadable answer")
        val playability = json.optJSONObject("playabilityStatus")
        val status = playability?.optString("status").orEmpty()
        if (status.isNotBlank() && status != "OK") {
            return fail("$status " +
                playability?.optString("reason").orEmpty())
        }
        val formats: JSONArray = json.optJSONObject("streamingData")
            ?.optJSONArray("adaptiveFormats")
            ?: return fail("no streamingData")
        val all = (0 until formats.length())
            .mapNotNull { formats.optJSONObject(it) }
        val pick: JSONObject?
        if (wantItag == WANT_VIDEO_LOW) {
            // Video-only MP4: 133 (240p) first, else lowest
            // at/under 360p by height then bitrate. itag 18 is
            // muxed (in formats, not adaptiveFormats) and never
            // picked; WebM/VP9 never picked.
            val video = all.filter {
                it.optString("mimeType").contains("video/mp4") &&
                    it.optString("url").isNotBlank()
            }
            pick = video.firstOrNull { it.optInt("itag") == 133 }
                ?: video.filter {
                    val h = it.optInt("height")
                    h in 1..360
                }.minWithOrNull(compareBy(
                    { it.optInt("height") },
                    { it.optInt("bitrate") }))
            if (pick == null) return fail("no low video/mp4 format")
        } else if (wantItag == 250) {
            // Balanced: Opus-in-WebM itag 250 (~70 kbps). If a track
            // has no 250, fall UP to High AAC 140 (same philosophy as
            // Data saver falling up when 139 is missing: never worse
            // than asked), then 139, then Opus 249 (~50 kbps).
            val opus = all.filter {
                it.optString("mimeType").contains("audio/webm")
            }
            val aac = all.filter {
                it.optString("mimeType").contains("audio/mp4")
            }
            pick = opus.firstOrNull { it.optInt("itag") == 250 }
                ?: aac.firstOrNull { it.optInt("itag") == 140 }
                ?: aac.firstOrNull { it.optInt("itag") == 139 }
                ?: opus.firstOrNull { it.optInt("itag") == 249 }
                ?: aac.firstOrNull() ?: opus.firstOrNull()
            if (pick == null) return fail("no balanced format")
        } else {
            // AAC only (iPhone parity; ExoPlayer also handles it
            // best here).
            val audio = all.filter {
                it.optString("mimeType").contains("audio/mp4")
            }
            // High = best AAC by bitrate, iPhone parity exactly
            // (141 ~256k > 140 ~128k > 139 ~48k). The old order
            // forced 140 first and only fell to 141 last, so
            // Android played 128k while iPhone played 256k on
            // the same signed-in track. Low keeps 139 first.
            fun kbps(f: JSONObject) =
                maxOf(f.optInt("averageBitrate"), f.optInt("bitrate")) / 1000
            pick = if (wantItag == 139) {
                audio.firstOrNull { it.optInt("itag") == 139 }
                    ?: audio.filter { kbps(it) in 1..96 }
                        .minByOrNull { kbps(it) }
                    ?: audio.firstOrNull { it.optInt("itag") == 140 }
                    ?: audio.firstOrNull()
            } else {
                audio.maxByOrNull { kbps(it) }
                    ?: audio.firstOrNull { it.optInt("itag") == 140 }
            }
            if (pick == null) return fail("no AAC format")
        }
        val link = pick.optString("url")
        if (link.isBlank()) return fail("ciphered (no plain url)")
        return Resolved(
            url = link,
            // UA only: SimpMusic fetches googlevideo with no
            // Origin/Referer; adding web headers to a native-client
            // URL is a refusal trigger.
            headers = mapOf("User-Agent" to userAgent),
            client = which.tag,
            itag = pick.optInt("itag"),
        )
    }
}
