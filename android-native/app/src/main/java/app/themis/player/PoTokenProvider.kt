package app.themis.player

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.WebView
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.locks.ReentrantLock

/**
 * PO token via BotGuard in a hidden WebView -- the
 * SimpMusic/NewPipe pattern, iOS PoTokenProvider parity
 * (bundle 189). Android had NO mint at all: its WEB_REMIX
 * tiers sent no poToken and answered UNPLAYABLE "The page
 * needs to be reloaded" (VM-proven Dec 27), so once the
 * plain tiers refused, every Android fallback was dead.
 *
 * TWO tokens, like iOS/yt-dlp: the PLAYER token bound to
 * the videoId (serviceIntegrityDimensions) and the GVS
 * token bound to the session visitorData (pot= on the
 * stream URL). One token in both slots reads as no token.
 *
 * Blocking: call off-main. Mints are serialized with a
 * deadline-bounded lock wait (a background mint must never
 * hold a foreground stage past its deadline), cached 6 h,
 * and behind a breaker: 2 consecutive failures skip
 * minting for 30 min (cached tokens still serve).
 */
object PoTokenProvider {
    private const val SAFARI_UA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
            "AppleWebKit/605.1.15 (KHTML, like Gecko) " +
            "Version/15.5 Safari/605.1.15"
    private const val WEB_REMIX_VERSION = "1.20260114.03.00"

    private val http = OkHttpClient.Builder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()
    private val mintLock = ReentrantLock()
    private val cache = mutableMapOf<String, Pair<String, Long>>()
    @Volatile private var failureStreak = 0
    @Volatile private var breakerUntilMs = 0L
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

    /**
     * Token bound to [identifier] (videoId for the player
     * slot, visitorData for GVS). [deadlineMs] is the
     * caller's stage deadline; minting never runs past it.
     * [allowMint] false = cache only (small budgets).
     */
    fun token(ctx: Context, identifier: String,
              visitorData: String?, deadlineMs: Long,
              allowMint: Boolean): String? {
        if (Looper.myLooper() == Looper.getMainLooper()) return null
        val key = "WEB_REMIX|$identifier"
        synchronized(cache) {
            cache[key]?.let { (token, expires) ->
                if (expires > System.currentTimeMillis() + 120_000) {
                    return token
                }
            }
        }
        if (!allowMint) return null
        if (breakerUntilMs > System.currentTimeMillis()) {
            PlaybackDiag.potBreakerSkip++
            return null
        }
        val waitMs = deadlineMs - System.currentTimeMillis() - 500
        if (waitMs <= 0) return null
        val locked = try {
            mintLock.tryLock(waitMs, TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        if (!locked) return null
        try {
            // Another mint may have filled this key (or
            // opened the breaker) while we waited.
            synchronized(cache) {
                cache[key]?.let { (token, expires) ->
                    if (expires > System.currentTimeMillis() + 120_000) {
                        return token
                    }
                }
            }
            if (breakerUntilMs > System.currentTimeMillis()) return null
            if (deadlineMs - System.currentTimeMillis() < 1_000) {
                return null
            }
            val minted = mint(ctx, identifier, visitorData, deadlineMs)
            if (minted != null) {
                synchronized(cache) {
                    cache[key] = minted to
                        (System.currentTimeMillis() + 6 * 3_600_000L)
                }
                failureStreak = 0
                PlaybackDiag.potMintOk++
                Api.logProof("pot mint ok binding=" +
                    if (identifier == visitorData) "session" else "video")
                return minted
            }
            failureStreak++
            PlaybackDiag.potMintFail++
            Api.logProof("pot mint fail streak=$failureStreak")
            if (failureStreak >= 2) {
                breakerUntilMs =
                    System.currentTimeMillis() + 30 * 60_000L
                Api.logProof("pot breaker open 30m")
            }
            return null
        } finally {
            mintLock.unlock()
        }
    }

    /** Drop cached tokens (visitor rotation). */
    fun clear() {
        synchronized(cache) { cache.clear() }
    }

    private fun remainMs(deadlineMs: Long): Long =
        deadlineMs - System.currentTimeMillis()

    private fun mint(ctx: Context, identifier: String,
                     visitorData: String?,
                     deadlineMs: Long): String? {
        // 1. BotGuard challenge.
        val client = JSONObject()
            .put("clientName", "WEB_REMIX")
            .put("clientVersion", WEB_REMIX_VERSION)
            .put("hl", "en").put("gl", "US")
        visitorData?.let { client.put("visitorData", it) }
        val attBody = JSONObject()
            .put("engagementType", "ENGAGEMENT_TYPE_UNBOUND")
            .put("context", JSONObject().put("client", client))
        val attBuilder = Request.Builder()
            .url("https://www.youtube.com/youtubei/v1/att/get" +
                "?prettyPrint=false")
            .post(attBody.toString()
                .toRequestBody("application/json".toMediaType()))
            .header("Content-Type", "application/json")
            .header("User-Agent", SAFARI_UA)
        visitorData?.let {
            attBuilder.header("X-Goog-Visitor-Id", it)
        }
        val challenge: JSONObject = try {
            val call = http.newCall(attBuilder.build())
            call.timeout().timeout(
                minOf(6_000L, maxOf(1_000L, remainMs(deadlineMs))),
                TimeUnit.MILLISECONDS)
            call.execute().use { resp ->
                if (!resp.isSuccessful) {
                    Api.logProof("pot att HTTP ${resp.code}")
                    return null
                }
                JSONObject(resp.body?.string().orEmpty())
                    .optJSONObject("bgChallenge") ?: return null
            }
        } catch (e: Exception) {
            Api.logProof("pot att failed ${e.javaClass.simpleName}")
            return null
        }
        val interpreter = challenge.optJSONObject("interpreterUrl")
            ?: return null
        val jsUrl = interpreter.optString(
            "privateDoNotAccessOrElseSafeScriptWrappedValue")
            .ifBlank {
                interpreter.optString(
                    "privateDoNotAccessOrElseTrustedResourceUrlWrappedValue")
            }
        val program = challenge.optString("program")
        val globalName = challenge.optString("globalName")
        if (jsUrl.isBlank() || program.isBlank() ||
            globalName.isBlank()) {
            Api.logProof("pot att challenge incomplete")
            return null
        }
        // 2. BotGuard snapshot in a hidden WebView.
        if (remainMs(deadlineMs) < 1_000) return null
        val snapshot = runBotGuard(ctx, jsUrl, globalName,
            program, identifier, deadlineMs) ?: return null
        // 3. Mint at GenerateIT (BgUtils request key).
        if (remainMs(deadlineMs) < 500) return null
        val genBody = JSONArray()
            .put("O43z0dpjhgX20SCx4KAo").put(snapshot)
        val gen = Request.Builder()
            .url("https://jnn-pa.googleapis.com/" +
                "\$rpc/google.internal.waa.v1.Waa/GenerateIT")
            .post(genBody.toString().toRequestBody(
                "application/json+protobuf".toMediaType()))
            .header("Content-Type", "application/json+protobuf")
            .header("Origin", "https://www.youtube.com")
            .header("User-Agent", SAFARI_UA)
            .build()
        return try {
            val call = http.newCall(gen)
            call.timeout().timeout(
                minOf(6_000L, maxOf(1_000L, remainMs(deadlineMs))),
                TimeUnit.MILLISECONDS)
            call.execute().use { resp ->
                if (!resp.isSuccessful) {
                    Api.logProof("pot generate HTTP ${resp.code}")
                    return null
                }
                JSONArray(resp.body?.string().orEmpty())
                    .optString(0).takeIf { it.isNotBlank() }
            }
        } catch (e: Exception) {
            Api.logProof(
                "pot generate failed ${e.javaClass.simpleName}")
            null
        }
    }

    private class Bridge(
        private val latch: CountDownLatch,
        private val box: AtomicReference<String?>,
    ) {
        @JavascriptInterface
        fun postMessage(value: String?) {
            box.set(value)
            latch.countDown()
        }
    }

    private fun runBotGuard(ctx: Context, jsUrl: String,
                            globalName: String, program: String,
                            identifier: String,
                            deadlineMs: Long): String? {
        val latch = CountDownLatch(1)
        val box = AtomicReference<String?>(null)
        val webViewRef = AtomicReference<WebView?>(null)
        val html = """
            <html><head><script src="$jsUrl"></script></head>
            <body><script>
            (async () => {
              try {
                const bg = window[${JSONObject.quote(globalName)}];
                if (!bg) throw new Error("botguard global missing");
                const vm = await bg.a(${JSONObject.quote(program)},
                  () => {}, true, undefined, () => {}, [[], []]);
                const snapshot = await new Promise(res =>
                  vm.a({contentBinding: {c: ${JSONObject.quote(identifier)}, e: 2}}, res, 2000));
                window.themisBg.postMessage(snapshot);
              } catch (e) {
                window.themisBg.postMessage(
                  "ERR:" + String(e && e.message || e));
              }
            })();
            </script></body></html>
            """.trimIndent()
        val appCtx = ctx.applicationContext
        val posted = mainHandler.post {
            runCatching {
                val wv = WebView(appCtx)
                wv.settings.javaScriptEnabled = true
                wv.settings.domStorageEnabled = true
                wv.settings.userAgentString = SAFARI_UA
                wv.addJavascriptInterface(
                    Bridge(latch, box), "themisBg")
                webViewRef.set(wv)
                wv.loadDataWithBaseURL(
                    "https://www.youtube.com", html,
                    "text/html", "utf-8", null)
            }.onFailure { latch.countDown() }
        }
        if (!posted) return null
        val waitMs = minOf(12_000L, remainMs(deadlineMs))
        val done = try {
            waitMs > 0 && latch.await(waitMs, TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        mainHandler.post {
            runCatching {
                webViewRef.get()?.let {
                    it.stopLoading()
                    it.destroy()
                }
            }
        }
        if (!done) {
            Api.logProof("pot botguard timeout")
            return null
        }
        val value = box.get()
        if (value.isNullOrBlank() || value.startsWith("ERR:")) {
            Api.logProof("pot botguard JS $value")
            return null
        }
        return value
    }

    /** Append the GVS pot= to a stream URL (once). */
    fun withGvsToken(url: String, gvsToken: String?): String {
        if (gvsToken.isNullOrBlank() || url.contains("pot=")) {
            return url
        }
        val sep = if (url.contains("?")) "&" else "?"
        return url + sep + "pot=" +
            URLEncoder.encode(gvsToken, "UTF-8")
    }
}
