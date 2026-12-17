package app.themis.player

import android.content.Context
import android.webkit.CookieManager
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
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

    fun init(ctx: Context) {
        val p = ctx.getSharedPreferences("themis_diag", Context.MODE_PRIVATE)
        lastClient = p.getString("client", "") ?: ""
        lastItag = p.getInt("itag", 0)
        lastError = p.getString("error", "") ?: ""
        lastVideoId = p.getString("video", "") ?: ""
        lastExoError = p.getString("exo", "") ?: ""
        resolveOk = p.getInt("ok", 0)
        resolveFail = p.getInt("fail", 0)
    }

    fun save(ctx: Context) {
        ctx.getSharedPreferences("themis_diag", Context.MODE_PRIVATE).edit()
            .putString("client", lastClient).putInt("itag", lastItag)
            .putString("error", lastError).putString("video", lastVideoId)
            .putString("exo", lastExoError).putInt("ok", resolveOk)
            .putInt("fail", resolveFail).apply()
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
        return "Resolve: $client$itag$auth · ok $resolveOk / fail $resolveFail$err"
    }
}

/**
 * Device-first YouTube resolve, exact iPhone parity
 * (native/THEMIS/OnDeviceResolver.swift): ANDROID_VR 1.65.10 and
 * VISIONOS 1.02 race, first plain googlevideo URL wins. Neither
 * client needs a PO token. playbackContext html5Preference=
 * HTML5_PREF_WANTS is required (else SABR-only). Signed-in cookies
 * (SID/HSID/SSID/APISID/SAPISID from the connect WebView) +
 * SAPISIDHASH go on the player request; the stream request carries
 * the winning client's UA + Origin + Referer. Server /audio proxy
 * stays the fallback when both clients fail.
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
    private val pool = Executors.newFixedThreadPool(2)
    private val cache = mutableMapOf<String, Pair<Resolved, Long>>()
    // Negative cache: a 403 (datacenter/bot-check) must not re-block
    // every ExoPlayer retry for 8-10s each. Fail fast to proxy.
    private val failCache = mutableMapOf<String, Long>()

    @Volatile private var visitorData: String? = null

    fun init(ctx: Context) {
        PlaybackDiag.init(ctx)
        visitorData = ctx.getSharedPreferences("themis_diag",
            Context.MODE_PRIVATE).getString("visitorData", null)
    }

    private fun rememberVisitor(ctx: Context, vd: String) {
        if (vd.isBlank() || vd == visitorData) return
        visitorData = vd
        ctx.getSharedPreferences("themis_diag", Context.MODE_PRIVATE)
            .edit().putString("visitorData", vd).apply()
    }

    /** Signed-in cookies harvested from the connect WebView store. */
    private fun authCookies(): Map<String, String> {
        val raw = runCatching {
            CookieManager.getInstance().getCookie("https://www.youtube.com")
        }.getOrNull().orEmpty()
        val wanted = setOf("SID", "HSID", "SSID", "APISID", "SAPISID")
        val out = mutableMapOf<String, String>()
        for (part in raw.split(";")) {
            val kv = part.trim().split("=", limit = 2)
            if (kv.size == 2 && kv[0] in wanted) out[kv[0]] = kv[1]
        }
        return out
    }

    private fun authorization(sapisid: String): String {
        // Exact iPhone: SHA1("<timestamp> <SAPISID>").
        val ts = System.currentTimeMillis() / 1000
        val digest = MessageDigest.getInstance("SHA-1")
            .digest("$ts $sapisid".toByteArray(Charsets.UTF_8))
        val hex = digest.joinToString("") { "%02x".format(it) }
        return "SAPISIDHASH ${ts}_$hex"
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
        val wantItag = if (quality == "low") 139 else 140
        var result = race(ctx, videoId, wantItag)
        if (result == null && visitorData == null) {
            fetchVisitorData(ctx)
            if (visitorData != null) result = race(ctx, videoId, wantItag)
        }
        PlaybackDiag.lastVideoId = videoId
        if (result != null) {
            PlaybackDiag.resolveOk++
            PlaybackDiag.lastClient = result.client
            PlaybackDiag.lastItag = result.itag
            PlaybackDiag.lastError = ""
            synchronized(cache) {
                cache[key] = result to expiryMs(result.url)
            }
        } else {
            PlaybackDiag.resolveFail++
            synchronized(cache) {
                failCache[key] = System.currentTimeMillis() + 300_000
            }
        }
        PlaybackDiag.save(ctx)
        Api.logProof("resolve ${if (result != null) "ok" else "fail"} " +
            "id=$videoId client=${result?.client} itag=${result?.itag} " +
            "err=${PlaybackDiag.lastError}")
        return result
    }

    private fun expiryMs(url: String): Long {
        val m = Regex("[?&]expire=(\\d+)").find(url)
        val exp = m?.groupValues?.get(1)?.toLongOrNull()
        return if (exp != null) (exp - 600) * 1000
        else System.currentTimeMillis() + 3_600_000
    }

    private fun race(ctx: Context, videoId: String,
                     wantItag: Int): Resolved? {
        val futures = listOf(true, false).map { vr ->
            pool.submit(Callable { attempt(ctx, videoId, wantItag, vr) })
        }
        // iPhone races both; first good answer wins.
        val deadline = System.currentTimeMillis() + 12_000
        while (System.currentTimeMillis() < deadline) {
            for (f in futures) {
                if (f.isDone) {
                    val r = runCatching { f.get() }.getOrNull()
                    if (r != null) {
                        futures.forEach { it.cancel(true) }
                        return r
                    }
                }
            }
            if (futures.all { it.isDone }) return null
            Thread.sleep(60)
        }
        futures.forEach { it.cancel(true) }
        return null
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
                        vr: Boolean): Resolved? {
        val tag = if (vr) "ANDROID_VR" else "VISIONOS"
        val client = JSONObject()
        val userAgent: String
        val clientName: String
        val clientVersion: String
        if (vr) {
            client.put("clientName", "ANDROID_VR")
                .put("clientVersion", VR_VERSION)
                .put("deviceMake", "Oculus").put("deviceModel", "Quest 3")
                .put("osName", "Android").put("osVersion", "12L")
                .put("androidSdkVersion", 32)
            userAgent = VR_UA; clientName = "28"; clientVersion = VR_VERSION
        } else {
            client.put("clientName", "VISIONOS")
                .put("clientVersion", VISION_VERSION)
                .put("deviceMake", "Apple").put("deviceModel", "Vision Pro")
                .put("osName", "iOS").put("osVersion", "26.0")
            userAgent = VISION_UA; clientName = "101"
            clientVersion = VISION_VERSION
        }
        client.put("hl", "en").put("gl", "US")
        visitorData?.let { client.put("visitorData", it) }
        val body = JSONObject()
            .put("videoId", videoId)
            .put("context", JSONObject().put("client", client))
            .put("playbackContext", JSONObject().put(
                "contentPlaybackContext", JSONObject()
                    .put("html5Preference", "HTML5_PREF_WANTS")))
            .put("racyCheckOk", true)
            .put("contentCheckOk", true)

        val cookies = authCookies()
        val signedIn = cookies.containsKey("SAPISID")
        PlaybackDiag.signedIn = signedIn
        val builder = Request.Builder()
            .url("https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
            .post(body.toString()
                .toRequestBody("application/json".toMediaType()))
            .header("Content-Type", "application/json")
            .header("X-Youtube-Client-Name", clientName)
            .header("X-Youtube-Client-Version", clientVersion)
            .header("Origin", "https://www.youtube.com")
            .header("User-Agent", userAgent)
        visitorData?.let { builder.header("X-Goog-Visitor-Id", it) }
        if (signedIn) {
            val cookieHeader = cookies.entries
                .joinToString("; ") { "${it.key}=${it.value}" } +
                "; PREF=hl=en&tz=UTC; SOCS=CAI"
            builder.header("Cookie", cookieHeader)
            builder.header("Authorization",
                authorization(cookies.getValue("SAPISID")))
            builder.header("X-Goog-AuthUser", "0")
        } else {
            builder.header("Cookie", "PREF=hl=en&tz=UTC; SOCS=CAI")
        }

        val payload: String
        try {
            http.newCall(builder.build()).execute().use { resp ->
                if (!resp.isSuccessful) {
                    PlaybackDiag.lastError = "$tag HTTP ${resp.code}"
                    return null
                }
                payload = resp.body?.string().orEmpty()
            }
        } catch (e: Exception) {
            PlaybackDiag.lastError = "$tag ${e.javaClass.simpleName}: ${e.message}"
            return null
        }
        val json = runCatching { JSONObject(payload) }.getOrNull()
            ?: run {
                PlaybackDiag.lastError = "$tag unreadable answer"
                return null
            }
        json.optJSONObject("responseContext")
            ?.optString("visitorData")?.takeIf { it.isNotBlank() }
            ?.let { rememberVisitor(ctx, it) }
        val playability = json.optJSONObject("playabilityStatus")
        val status = playability?.optString("status").orEmpty()
        if (status.isNotBlank() && status != "OK") {
            PlaybackDiag.lastError =
                "$tag $status ${playability?.optString("reason").orEmpty()}"
                    .trim()
            return null
        }
        val formats: JSONArray = json.optJSONObject("streamingData")
            ?.optJSONArray("adaptiveFormats") ?: run {
            PlaybackDiag.lastError = "$tag no streamingData"
            return null
        }
        // AAC only (iPhone parity; ExoPlayer also handles it best here).
        val audio = (0 until formats.length())
            .mapNotNull { formats.optJSONObject(it) }
            .filter { it.optString("mimeType").contains("audio/mp4") }
        val pick = audio.firstOrNull { it.optInt("itag") == wantItag }
            ?: audio.firstOrNull { it.optInt("itag") == 140 }
            ?: audio.firstOrNull { it.optInt("itag") == 139 }
            ?: audio.firstOrNull { it.optInt("itag") == 141 }
            ?: audio.firstOrNull()
        if (pick == null) {
            PlaybackDiag.lastError = "$tag no AAC format"
            return null
        }
        val link = pick.optString("url")
        if (link.isBlank()) {
            PlaybackDiag.lastError = "$tag ciphered (no plain url)"
            return null
        }
        return Resolved(
            url = link,
            headers = mapOf(
                "User-Agent" to userAgent,
                "Origin" to "https://www.youtube.com",
                "Referer" to "https://www.youtube.com/",
            ),
            client = tag,
            itag = pick.optInt("itag"),
        )
    }
}
