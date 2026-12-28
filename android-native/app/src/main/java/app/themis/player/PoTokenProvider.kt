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
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.locks.ReentrantLock

/**
 * PO token via BotGuard in a hidden WebView -- BgUtils flow,
 * iOS PoTokenProvider.swift parity (bundle192; the bundle189
 * Android mint had the identical bug the iOS root-cause hunt
 * proved 2026-12-27, and bundle191 removed the mint whole):
 *
 * 1. The old JS called `vm.a({contentBinding}, cb, 2000)` on
 *    the return value of `bg.a(program, ...)`. That value is
 *    an ARRAY ([syncSnapshotFunction, ...]), not an object --
 *    "vm.a is not a function". Every mint died there.
 * 2. GenerateIT without `x-goog-api-key` = HTTP 403; with the
 *    BgUtils headers (api-key + grpc-web-javascript/0.1) = 200.
 * 3. GenerateIT returns an INTEGRITY token, not a PO token.
 *    The final token is minted locally by the WebPO minter
 *    (webPoSignalOutput[0]) bound to each identifier.
 *
 * Correct flow (LuanRT/BgUtils BotGuardClient + WebPoMinter):
 * att/get -> interpreter JS, `bg.a(program, setupCb, true,
 * undefined, telemetry, [[],[]], undefined, false, logger)`,
 * setupCb receives asyncSnapshotFunction -> asyncSnapshot(cb,
 * [undefined, undefined, webPoSignalOutput, undefined]) ->
 * GenerateIT [requestKey, snapshot] with headers ->
 * mintCallback = signal[0](integrityBytes), kept alive in
 * the WebView; player (videoId) and GVS/session (visitorData,
 * pot= on the stream URL) tokens then mint locally in ms.
 *
 * One integrity setup (prewarmed in background at init and
 * in parallel at resolve start), refreshed at its ttl;
 * visitor rotation clears all. Breaker (bundle193):
 * 2 setup failures -> 5 min skip, not 30 -- the 192
 * breaker (mint ok1/fail14) locked playback out long
 * after a fresh guest could mint; cached tokens still
 * serve. Blocking: call off-main;
 * every wait is bounded by the caller's deadline.
 * allowMint=false means no fresh setup -- cache or a local
 * mint from an already-ready minter only.
 */
object PoTokenProvider {
    private const val SAFARI_UA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
            "AppleWebKit/605.1.15 (KHTML, like Gecko) " +
            "Version/15.5 Safari/605.1.15"
    private const val WEB_REMIX_VERSION = "1.20260114.03.00"
    // BgUtils GOOG_API_KEY (public web-client key, same for
    // every YouTube web session; not a user credential).
    private const val GOOG_API_KEY =
        "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"
    private const val REQUEST_KEY = "O43z0dpjhgX20SCx4KAo"

    private val http = OkHttpClient.Builder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()
    private val setupLock = ReentrantLock()
    private val cache = mutableMapOf<String, Pair<String, Long>>()
    @Volatile private var minterReady = false
    @Volatile private var integrityExpiresMs = 0L
    @Volatile private var failureStreak = 0
    @Volatile private var breakerUntilMs = 0L
    @Volatile private var webView: WebView? = null
    private val prewarmInFlight = AtomicBoolean(false)
    private val nextId = AtomicInteger(0)
    private val pending =
        mutableMapOf<String, Pair<CountDownLatch, AtomicReference<String?>>>()
    @Volatile private var snapshotLatch: CountDownLatch? = null
    @Volatile private var snapshotBox =
        AtomicReference<String?>(null)
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

    private fun remainMs(deadlineMs: Long): Long =
        deadlineMs - System.currentTimeMillis()

    private fun cached(identifier: String): String? {
        synchronized(cache) {
            cache["WEB_REMIX|$identifier"]?.let { (token, expires) ->
                if (expires > System.currentTimeMillis() + 120_000) {
                    return token
                }
            }
        }
        return null
    }

    /**
     * Token bound to [identifier] (videoId for the player
     * slot, visitorData for GVS/session pot=). Never runs
     * past [deadlineMs]. [allowMint] false = cache/local
     * mint only, never a fresh integrity setup.
     */
    fun token(ctx: Context, identifier: String,
              visitorData: String?, deadlineMs: Long,
              allowMint: Boolean): String? {
        if (Looper.myLooper() == Looper.getMainLooper()) return null
        cached(identifier)?.let { return it }
        if (!minterReady ||
            integrityExpiresMs <= System.currentTimeMillis()) {
            if (!allowMint) return null
            if (breakerUntilMs > System.currentTimeMillis()) {
                PlaybackDiag.potBreakerSkip++
                return null
            }
            if (!ensureMinter(ctx, visitorData, deadlineMs)) {
                return null
            }
            cached(identifier)?.let { return it }
        }
        val minted = mintLocal(identifier, deadlineMs)
        if (minted == null) {
            PlaybackDiag.potMintFail++
            Api.logProof("pot mint fail (local minter)")
            minterReady = false
            return null
        }
        synchronized(cache) {
            cache["WEB_REMIX|$identifier"] = minted to
                minOf(integrityExpiresMs,
                    System.currentTimeMillis() + 6 * 3_600_000L)
        }
        PlaybackDiag.potMintOk++
        Api.logProof("pot mint ok binding=" +
            if (identifier == visitorData) "session" else "video")
        return minted
    }

    /**
     * Background integrity setup (+ session token cache when
     * [visitorData] is known) so the first resolve mints
     * locally instead of paying setup inside its deadline.
     * Deduped and breaker-aware; safe to call from main.
     */
    fun prewarm(ctx: Context, visitorData: String?) {
        if (minterReady &&
            integrityExpiresMs > System.currentTimeMillis()) return
        if (breakerUntilMs > System.currentTimeMillis()) return
        if (!prewarmInFlight.compareAndSet(false, true)) return
        val appCtx = ctx.applicationContext
        Thread {
            try {
                val deadline =
                    System.currentTimeMillis() + 25_000
                if (visitorData != null) {
                    token(appCtx, visitorData, visitorData,
                        deadline, allowMint = true)
                } else {
                    ensureMinter(appCtx, null, deadline)
                }
            } catch (e: Exception) {
                Api.logProof("pot prewarm failed " +
                    e.javaClass.simpleName)
            } finally {
                prewarmInFlight.set(false)
            }
        }.apply { isDaemon = true; name = "themis-pot-prewarm" }
            .start()
    }

    /** Visitor rotation: tokens + minter bound to the old
     *  session must never ride the new one. Bundle193:
     *  the failure streak/breaker reset too, so the
     *  fresh guest's prewarm is not blocked by failures
     *  minted against the flagged identity. */
    fun clear() {
        synchronized(cache) { cache.clear() }
        minterReady = false
        integrityExpiresMs = 0L
        failureStreak = 0
        breakerUntilMs = 0L
        destroyWebView()
    }

    private fun ensureMinter(ctx: Context, visitorData: String?,
                             deadlineMs: Long): Boolean {
        if (minterReady &&
            integrityExpiresMs > System.currentTimeMillis()) {
            return true
        }
        val waitMs = remainMs(deadlineMs) - 500
        if (waitMs <= 0) return false
        val locked = try {
            setupLock.tryLock(waitMs, TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        if (!locked) return false
        try {
            // A prewarm may have finished while we waited.
            if (minterReady &&
                integrityExpiresMs > System.currentTimeMillis()) {
                return true
            }
            if (breakerUntilMs > System.currentTimeMillis()) {
                PlaybackDiag.potBreakerSkip++
                return false
            }
            if (remainMs(deadlineMs) < 1_000) return false
            val ok = setup(ctx, visitorData, deadlineMs)
            if (ok) {
                failureStreak = 0
            } else {
                failureStreak++
                PlaybackDiag.potMintFail++
                Api.logProof("pot setup fail streak=$failureStreak")
                if (failureStreak >= 2) {
                    breakerUntilMs =
                        System.currentTimeMillis() + 5 * 60_000L
                    Api.logProof("pot breaker open 5m")
                }
            }
            return ok
        } finally {
            setupLock.unlock()
        }
    }

    private fun setup(ctx: Context, visitorData: String?,
                      deadlineMs: Long): Boolean {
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
                    return false
                }
                JSONObject(resp.body?.string().orEmpty())
                    .optJSONObject("bgChallenge") ?: return false
            }
        } catch (e: Exception) {
            Api.logProof("pot att failed ${e.javaClass.simpleName}")
            return false
        }
        val interpreter = challenge.optJSONObject("interpreterUrl")
            ?: return false
        var jsUrl = interpreter.optString(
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
            return false
        }
        if (jsUrl.startsWith("//")) jsUrl = "https:$jsUrl"

        // 2+3. Interpreter + asyncSnapshot in a kept-alive
        // WebView (the minter lives there after setup).
        if (remainMs(deadlineMs) < 1_000) return false
        val snapshot = runBotGuard(ctx, jsUrl, globalName,
            program, deadlineMs)
        if (snapshot == null) {
            destroyWebView()
            return false
        }

        // 4. GenerateIT -> integrity token. The BgUtils
        // headers are load-bearing: without x-goog-api-key
        // this is a proven HTTP 403.
        if (remainMs(deadlineMs) < 500) {
            destroyWebView()
            return false
        }
        val genBody = JSONArray().put(REQUEST_KEY).put(snapshot)
        val gen = Request.Builder()
            .url("https://jnn-pa.googleapis.com/" +
                "\$rpc/google.internal.waa.v1.Waa/GenerateIT")
            .post(genBody.toString().toRequestBody(
                "application/json+protobuf".toMediaType()))
            .header("Content-Type", "application/json+protobuf")
            .header("x-goog-api-key", GOOG_API_KEY)
            .header("x-user-agent", "grpc-web-javascript/0.1")
            .header("Origin", "https://www.youtube.com")
            .header("User-Agent", SAFARI_UA)
            .build()
        var ttlMs = 6 * 3_600_000L
        val integrity: String = try {
            val call = http.newCall(gen)
            call.timeout().timeout(
                minOf(6_000L, maxOf(1_000L, remainMs(deadlineMs))),
                TimeUnit.MILLISECONDS)
            call.execute().use { resp ->
                if (!resp.isSuccessful) {
                    Api.logProof("pot generate HTTP ${resp.code}")
                    destroyWebView()
                    return false
                }
                val arr = JSONArray(resp.body?.string().orEmpty())
                val secs = arr.optLong(1, 0L)
                if (secs > 0) {
                    ttlMs = minOf(maxOf((secs - 300) * 1000,
                        600_000L), 12 * 3_600_000L)
                }
                arr.optString(0)
            }
        } catch (e: Exception) {
            Api.logProof(
                "pot generate failed ${e.javaClass.simpleName}")
            destroyWebView()
            return false
        }
        if (integrity.isBlank()) {
            Api.logProof("pot generate empty integrity")
            destroyWebView()
            return false
        }

        // 5. Hand integrity to the kept-alive WebPO minter.
        val init = callJs("__themisSetIntegrityBridge",
            integrity, deadlineMs)
        if (init != "function") {
            Api.logProof("pot minter init returned $init")
            destroyWebView()
            return false
        }
        integrityExpiresMs = System.currentTimeMillis() + ttlMs
        minterReady = true
        Api.logProof("pot minter ready ttl=${ttlMs / 1000}s")
        return true
    }

    private class Bridge {
        @JavascriptInterface
        fun postMessage(value: String?) {
            snapshotBox.set(value)
            snapshotLatch?.countDown()
        }

        @JavascriptInterface
        fun postResult(id: String?, value: String?) {
            if (id == null) return
            val entry = synchronized(pending) { pending.remove(id) }
            entry?.second?.set(value)
            entry?.first?.countDown()
        }
    }

    private fun runBotGuard(ctx: Context, jsUrl: String,
                            globalName: String, program: String,
                            deadlineMs: Long): String? {
        val latch = CountDownLatch(1)
        snapshotBox = AtomicReference<String?>(null)
        snapshotLatch = latch
        val html = """
            <html><head><script src="$jsUrl"></script></head>
            <body><script>
            window.__themisSignal = [];
            window.__themisMintCallback = null;
            window.__themisSetIntegrity = async (integrity) => {
              const b64 = integrity.replace(/-/g, '+')
                .replace(/_/g, '/').replace(/\./g, '=');
              const raw = atob(b64);
              const bytes = new Uint8Array(raw.length);
              for (let i = 0; i < raw.length; i++)
                bytes[i] = raw.charCodeAt(i);
              window.__themisMintCallback =
                await window.__themisSignal[0](bytes);
              return typeof window.__themisMintCallback;
            };
            window.__themisMint = async (identifier) => {
              const out = await window.__themisMintCallback(
                new TextEncoder().encode(identifier));
              let s = '';
              for (let i = 0; i < out.length; i += 8192) {
                s += String.fromCharCode.apply(
                  null, out.subarray(i, i + 8192));
              }
              return btoa(s).replace(/\+/g, '-')
                .replace(/\//g, '_');
            };
            window.__themisSetIntegrityBridge =
              async (integrity, id) => {
                try {
                  const r =
                    await window.__themisSetIntegrity(integrity);
                  window.themisBg.postResult(id, r);
                } catch (e) {
                  window.themisBg.postResult(id,
                    "ERR:" + String(e && e.message || e));
                }
              };
            window.__themisMintBridge = async (identifier, id) => {
              try {
                const r = await window.__themisMint(identifier);
                window.themisBg.postResult(id, r);
              } catch (e) {
                window.themisBg.postResult(id,
                  "ERR:" + String(e && e.message || e));
              }
            };
            (async () => {
              try {
                const bg = window[${JSONObject.quote(globalName)}];
                if (!bg || !bg.a)
                  throw new Error("botguard global missing");
                let asyncSnapshot = null;
                const setup = (a) => { asyncSnapshot = a; };
                await bg.a(${JSONObject.quote(program)}, setup,
                  true, undefined, () => {}, [[], []],
                  undefined, false, []);
                if (!asyncSnapshot)
                  throw new Error("asyncSnapshot missing");
                const snapshot = await new Promise(res =>
                  asyncSnapshot(res, [undefined, undefined,
                    window.__themisSignal, undefined]));
                if (!snapshot) throw new Error("snapshot empty");
                if (typeof window.__themisSignal[0] !== 'function')
                  throw new Error("webPoSignalOutput empty");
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
                destroyWebViewNow()
                val wv = WebView(appCtx)
                wv.settings.javaScriptEnabled = true
                wv.settings.domStorageEnabled = true
                wv.settings.userAgentString = SAFARI_UA
                wv.addJavascriptInterface(Bridge(), "themisBg")
                webView = wv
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
        if (!done) {
            Api.logProof("pot botguard timeout")
            return null
        }
        val value = snapshotBox.get()
        if (value.isNullOrBlank() || value.startsWith("ERR:")) {
            Api.logProof("pot botguard JS $value")
            return null
        }
        return value
    }

    /** Local mint from the kept-alive minter (ms once ready). */
    private fun mintLocal(identifier: String,
                          deadlineMs: Long): String? {
        val value = callJs("__themisMintBridge", identifier,
            deadlineMs)
        return value?.takeIf {
            it.isNotBlank() && !it.startsWith("ERR:")
        }
    }

    private fun callJs(fn: String, arg: String,
                       deadlineMs: Long): String? {
        val wv = webView ?: return null
        val id = nextId.incrementAndGet().toString()
        val latch = CountDownLatch(1)
        val box = AtomicReference<String?>(null)
        synchronized(pending) { pending[id] = latch to box }
        val script = "window.$fn(${JSONObject.quote(arg)}, " +
            "${JSONObject.quote(id)});"
        val posted = mainHandler.post {
            runCatching { wv.evaluateJavascript(script, null) }
                .onFailure { latch.countDown() }
        }
        if (!posted) {
            synchronized(pending) { pending.remove(id) }
            return null
        }
        val waitMs = minOf(5_000L, remainMs(deadlineMs))
        val done = try {
            waitMs > 0 && latch.await(waitMs, TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        synchronized(pending) { pending.remove(id) }
        if (!done) {
            Api.logProof("pot JS $fn timeout")
            return null
        }
        return box.get()
    }

    private fun destroyWebViewNow() {
        // Main thread only.
        webView?.let {
            runCatching {
                it.stopLoading()
                it.destroy()
            }
        }
        webView = null
    }

    private fun destroyWebView() {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            destroyWebViewNow()
        } else {
            mainHandler.post { destroyWebViewNow() }
        }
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
