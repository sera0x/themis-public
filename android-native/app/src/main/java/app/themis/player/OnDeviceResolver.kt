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
import java.security.MessageDigest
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
    // 0.5.18 parity diag: which tier won, signed-tier
    // attempted/won/refused, ciphered-format count, resolve ms.
    @Volatile var tierWon: String = ""
    @Volatile var signedAttempted: Int = 0
    @Volatile var signedWon: Int = 0
    @Volatile var signedRefused: Int = 0
    @Volatile var ciphered: Int = 0
    // 0.5.19 cipher+n solver diag: ciphered seen (above) /
    // solved / failed, n transforms solved, alternate-copy
    // fallbacks that won. A clean extraction failure on the
    // current player shows up here, never as a faked URL.
    @Volatile var cipherSolved: Int = 0
    @Volatile var cipherFailed: Int = 0
    @Volatile var nSolved: Int = 0
    @Volatile var altCopyUsed: Int = 0
    // Bundle192 PoToken diag (BgUtils mint, iOS POT parity):
    // local mints ok/fail, breaker skips, and probe-refusal
    // re-probes with pot= appended (VISION/VR/WEB_REMIX).
    @Volatile var potMintOk: Int = 0
    @Volatile var potMintFail: Int = 0
    @Volatile var potBreakerSkip: Int = 0
    @Volatile var potReprobeOk: Int = 0
    @Volatile var potReprobeFail: Int = 0
    // Bundle193: visitor rotations (one-time fresh +
    // plain probe-refusal streak), current streak, and
    // signed-tier breaker skips (10 min).
    @Volatile var visitorRotations: Int = 0
    @Volatile var probeRefusalStreak: Int = 0
    @Volatile var signedBreakerSkip: Int = 0
    // Bundle194: fresh visitor_id per VISIONOS request.
    @Volatile var visionFreshVisitor: Int = 0
    @Volatile var lastResolveMs: Long = 0
    // Song cache (0.5.11): chunk hits/misses + MB on disk.
    @Volatile var cacheHits: Int = 0
    @Volatile var cacheMisses: Int = 0
    @Volatile var cacheMb: Long = 0
    // 0.5.21 parity diag. Anim: ready / disk-cache hit / fetched
    // / retry / still shown / downgrade prevented. Cold: last
    // cold-start ms, watchdog recoveries, recovered after
    // watchdog, deadline expiries, yields, cancelled losers,
    // last claim age. End: watchdog advances, STATE_ENDED
    // advances, repeat restarts, last queue count / item
    // duration at an end verdict.
    @Volatile var animReady: Int = 0
    @Volatile var animCacheHit: Int = 0
    @Volatile var animFetched: Int = 0
    @Volatile var animRetry: Int = 0
    @Volatile var animStill: Int = 0
    @Volatile var animNoDowngrade: Int = 0
    @Volatile var coldStartMs: Long = 0
    @Volatile var coldWatchdog: Int = 0
    @Volatile var coldRecovered: Int = 0
    @Volatile var coldExpired: Int = 0
    @Volatile var coldYielded: Int = 0
    @Volatile var coldCancelled: Int = 0
    @Volatile var claimAgeMs: Long = 0
    @Volatile var endWatchdog: Int = 0
    @Volatile var endEnded: Int = 0
    @Volatile var endRepeat: Int = 0
    @Volatile var endQueueCount: Int = 0
    @Volatile var endItemDurMs: Long = 0
    // Resume diag: saved position, restores, seek landed/failed,
    // landing error, frozen restore ms (register to landed).
    @Volatile var resumeSavedPosMs: Long = 0
    @Volatile var resumeRestored: Int = 0
    @Volatile var resumeSeekOk: Int = 0
    @Volatile var resumeSeekFail: Int = 0
    @Volatile var resumePosErrorMs: Long = 0
    @Volatile var resumeFrozenMs: Long = 0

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
        tierWon = p.getString("tierWon", "") ?: ""
        signedAttempted = p.getInt("signedAttempted", 0)
        signedWon = p.getInt("signedWon", 0)
        signedRefused = p.getInt("signedRefused", 0)
        ciphered = p.getInt("ciphered", 0)
        cipherSolved = p.getInt("cipherSolved", 0)
        cipherFailed = p.getInt("cipherFailed", 0)
        nSolved = p.getInt("nSolved", 0)
        altCopyUsed = p.getInt("altCopyUsed", 0)
        potMintOk = p.getInt("potMintOk", 0)
        potMintFail = p.getInt("potMintFail", 0)
        potBreakerSkip = p.getInt("potBreakerSkip", 0)
        potReprobeOk = p.getInt("potReprobeOk", 0)
        potReprobeFail = p.getInt("potReprobeFail", 0)
        visitorRotations = p.getInt("visitorRotations", 0)
        probeRefusalStreak = p.getInt("probeRefusalStreak", 0)
        signedBreakerSkip = p.getInt("signedBreakerSkip", 0)
        visionFreshVisitor = p.getInt("visionFreshVisitor", 0)
        lastResolveMs = p.getLong("resolveMs", 0)
        cacheHits = p.getInt("cacheHits", 0)
        cacheMisses = p.getInt("cacheMisses", 0)
        animReady = p.getInt("animReady", 0)
        animCacheHit = p.getInt("animCacheHit", 0)
        animFetched = p.getInt("animFetched", 0)
        animRetry = p.getInt("animRetry", 0)
        animStill = p.getInt("animStill", 0)
        animNoDowngrade = p.getInt("animNoDowngrade", 0)
        coldStartMs = p.getLong("coldStartMs", 0)
        coldWatchdog = p.getInt("coldWatchdog", 0)
        coldRecovered = p.getInt("coldRecovered", 0)
        coldExpired = p.getInt("coldExpired", 0)
        coldYielded = p.getInt("coldYielded", 0)
        coldCancelled = p.getInt("coldCancelled", 0)
        claimAgeMs = p.getLong("claimAgeMs", 0)
        endWatchdog = p.getInt("endWatchdog", 0)
        endEnded = p.getInt("endEnded", 0)
        endRepeat = p.getInt("endRepeat", 0)
        endQueueCount = p.getInt("endQueueCount", 0)
        endItemDurMs = p.getLong("endItemDurMs", 0)
        resumeSavedPosMs = p.getLong("resumeSavedPosMs", 0)
        resumeRestored = p.getInt("resumeRestored", 0)
        resumeSeekOk = p.getInt("resumeSeekOk", 0)
        resumeSeekFail = p.getInt("resumeSeekFail", 0)
        resumePosErrorMs = p.getLong("resumePosErrorMs", 0)
        resumeFrozenMs = p.getLong("resumeFrozenMs", 0)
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
            .putString("tierWon", tierWon)
            .putInt("signedAttempted", signedAttempted)
            .putInt("signedWon", signedWon)
            .putInt("signedRefused", signedRefused)
            .putInt("ciphered", ciphered)
            .putInt("cipherSolved", cipherSolved)
            .putInt("cipherFailed", cipherFailed)
            .putInt("nSolved", nSolved)
            .putInt("altCopyUsed", altCopyUsed)
            .putInt("potMintOk", potMintOk)
            .putInt("potMintFail", potMintFail)
            .putInt("potBreakerSkip", potBreakerSkip)
            .putInt("potReprobeOk", potReprobeOk)
            .putInt("potReprobeFail", potReprobeFail)
            .putInt("visitorRotations", visitorRotations)
            .putInt("probeRefusalStreak", probeRefusalStreak)
            .putInt("signedBreakerSkip", signedBreakerSkip)
            .putInt("visionFreshVisitor", visionFreshVisitor)
            .putLong("resolveMs", lastResolveMs)
            .putInt("cacheHits", cacheHits)
            .putInt("cacheMisses", cacheMisses)
            .putInt("animReady", animReady)
            .putInt("animCacheHit", animCacheHit)
            .putInt("animFetched", animFetched)
            .putInt("animRetry", animRetry)
            .putInt("animStill", animStill)
            .putInt("animNoDowngrade", animNoDowngrade)
            .putLong("coldStartMs", coldStartMs)
            .putInt("coldWatchdog", coldWatchdog)
            .putInt("coldRecovered", coldRecovered)
            .putInt("coldExpired", coldExpired)
            .putInt("coldYielded", coldYielded)
            .putInt("coldCancelled", coldCancelled)
            .putLong("claimAgeMs", claimAgeMs)
            .putInt("endWatchdog", endWatchdog)
            .putInt("endEnded", endEnded)
            .putInt("endRepeat", endRepeat)
            .putInt("endQueueCount", endQueueCount)
            .putLong("endItemDurMs", endItemDurMs)
            .putLong("resumeSavedPosMs", resumeSavedPosMs)
            .putInt("resumeRestored", resumeRestored)
            .putInt("resumeSeekOk", resumeSeekOk)
            .putInt("resumeSeekFail", resumeSeekFail)
            .putLong("resumePosErrorMs", resumePosErrorMs)
            .putLong("resumeFrozenMs", resumeFrozenMs).apply()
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
            " · ${lastResolveMs}ms · signed a/w/r " +
            "$signedAttempted/$signedWon/$signedRefused" +
            " · cipher seen/solved/failed " +
            "$ciphered/$cipherSolved/$cipherFailed" +
            " · n-solved $nSolved · altcopy $altCopyUsed" +
            " · POT mint ok/fail/breaker " +
            "$potMintOk/$potMintFail/$potBreakerSkip" +
            " reprobe ok/fail $potReprobeOk/$potReprobeFail" +
            " · visitor-rot $visitorRotations streak " +
            "$probeRefusalStreak signed-breaker-skip " +
            "$signedBreakerSkip vision-fresh-visitor " +
            "$visionFreshVisitor" +
            " · song cache $cacheMb MB · hits $cacheHits" +
            " · anim ready/cache/fetched/retry/still/nodown " +
            "$animReady/$animCacheHit/$animFetched/$animRetry/" +
            "$animStill/$animNoDowngrade" +
            " · cold ${coldStartMs}ms watchdog/recovered/" +
            "expired/yielded/cancelled $coldWatchdog/" +
            "$coldRecovered/$coldExpired/$coldYielded/" +
            "$coldCancelled claim-age ${claimAgeMs}ms" +
            " · end watchdog/ended/repeat $endWatchdog/" +
            "$endEnded/$endRepeat queue $endQueueCount " +
            "item-dur ${endItemDurMs}ms" +
            " · resume saved ${resumeSavedPosMs}ms restored/" +
            "seek-ok/seek-fail $resumeRestored/$resumeSeekOk/" +
            "$resumeSeekFail pos-err ${resumePosErrorMs}ms " +
            "frozen ${resumeFrozenMs}ms"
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
 *
 * 0.5.15 tier order (Excel 2026-12-22, SimpMusic pattern, GPL
 * patterns only -- no code copied): clients no longer race.
 * VISIONOS anonymous first (persistent guest visitorData, no
 * cookie), then TVHTML5_SIMPLY_EMBEDDED_PLAYER, ANDROID_VR
 * demoted last on-device (its URLs are the most PoToken-refused
 * class). Each tier must pass a NEAR-END probe (last 8 KB of the
 * stream, was middle) before ExoPlayer sees it: enforcement
 * refuses some URLs only deep into the file, and a middle probe
 * let those through to die mid-song / fall to the bot-checked
 * server proxy and stick on 503.
 * 0.5.18 parity bundle (Excel 2026-12-24, iPhone stuck-at-0:00
 * twin): ONE total resolve deadline -- 20 s across the anonymous
 * tiers (+ the signed tier below, which gets a reserved slice),
 * 12 s for a recovery re-resolve -- so a refused track falls to
 * the proxy / skips in seconds, never minutes at 0:00. Per-tier
 * request max 7 s and probe max 3 s, both deadline-capped.
 * Signed-in refused tier: the YouTube sign-in cookie IS
 * available to this resolver (authCookies, CookieManager), so
 * when every anonymous tier is REFUSED (LOGIN_REQUIRED /
 * playability / probe refusal) and the user is signed in, ONE
 * WEB_REMIX attempt carries Cookie + SAPISIDHASH family +
 * X-Goog-AuthUser + Origin https://music.youtube.com -- the web
 * client that cookie belongs to. Plain clients still never
 * carry it. Honest gaps, named: there is still NO BotGuard
 * PoToken mint (no GVS pot= is sent) and NO player-JS
 * decipherer, so WEB_REMIX signatureCipher formats cannot be
 * opened yet; a ciphered answer is counted in diag
 * (signedRefused/ciphered), not faked. A plain-URL WEB_REMIX
 * answer is probe-gated like every tier. Server /audio stays
 * last resort, with one honest on-device retry if the proxy
 * itself refuses (PlaybackService, 12 s recovery budget).
 * 0.5.19 cipher+n parity (Excel 2026-12-24): WEB_REMIX now
 * runs as TWO tiers after the plain tiers -- anonymous first,
 * then the signed-in refused tier -- and a signatureCipher
 * pick in either is deciphered by CipherSolver (player JS
 * fetched from the embed page, decipher/helper/n functions
 * extracted by regex generations incl. string-table
 * normalization, evaluated in a hidden WebView, cached per
 * player id, deadline-capped). A plain URL's n= is
 * transform-attempted; failure keeps the original URL. After
 * every tier fails, ONE alternate-copy fallback (audio only,
 * +10 s bounded) searches another upload of the same track
 * behind a strict duration/title/artist gate (live/remix/
 * sped/slowed/cover rejected unless the original is that
 * kind) and resolves that copy through the same tiers,
 * diag-labelled ALTCOPY(<tier>). Honest gap, named:
 * extraction against the current player (e03ac44d probed
 * 2026-12-24, string-table obfuscated, classic regexes match
 * 0) is UNPROVEN -- failure is a clean counted fallthrough
 * to the next tier / alt-copy / proxy, never a faked URL.
 * Bundle192: BotGuard PoToken mint restored with the
 * correct BgUtils flow (PoTokenProvider; bundle189's mint
 * had the vm.a bug, bundle191 removed it). Session pot= is
 * appended to VISIONOS/ANDROID_VR/WEB_REMIX stream URLs
 * when the minter is ready, a probe refusal on those tiers
 * re-probes once with pot=, and WEB_REMIX also carries the
 * player token (serviceIntegrityDimensions). Setup is
 * prewarmed in background; plain tiers never wait on a
 * fresh setup except on the refusal re-probe path.
 * Bundle193 (0.5.39, iOS parity): VISIONOS context/UA is
 * the exact yt-dlp visionos shape (RealityDevice17,1 /
 * visionOS 26.5.23O471 / Mac OS X 15_7_3 Safari 26.0 --
 * that client needs no PO token on a clean guest
 * identity); the persisted guest visitor is dropped ONCE
 * on upgrade (the 192 identity was probe-refused with
 * POT mint ok1/fail14) and rotated again after a streak
 * of plain-tier probe refusals, clearing POT and
 * prewarming -- auth cookies are never touched, no
 * relogin. POT prewarm starts in parallel at resolve
 * start, the refusal re-probe may mint inside the
 * deadline, WEB_REMIX minting is capped at 8 s, POT
 * breaker is 5 min, signed-tier breaker 10 min.
 */
object OnDeviceResolver {
    data class Resolved(val url: String, val headers: Map<String, String>,
                        val client: String, val itag: Int)

    private const val VR_VERSION = "1.65.10"
    private const val VR_UA =
        "com.google.android.apps.youtube.vr.oculus/1.65.10 " +
        "(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
    // Bundle194 (iOS194 phone-proven): SimpMusic/PipePipe
    // VISIONOS shapes, patterns only. PipePipe 1.02 /
    // RealityDevice14,1 / 25.6.0.23O471, gl GB, googleapis
    // host, fresh visitor per request; BravePipe 1.04 /
    // RealityDevice17,1 / 26.6.0.23O770, UA "; GB)", www.
    private const val VISION_PIPE_VERSION = "1.02"
    private const val VISION_PIPE_UA =
        "com.google.visionos.youtube/1.02(RealityDevice14,1; " +
        "U; CPU visionOS 25_6_0 like Mac OS X; )"
    private const val VISION_BRAVE_VERSION = "1.04"
    private const val VISION_BRAVE_UA =
        "com.google.visionos.youtube/1.04(RealityDevice17,1; " +
        "U; CPU visionOS 26_6_0 like Mac OS X; GB)"
    private const val SAFARI_UA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15"

    // 0.5.18 total deadlines (iPhone parity): one budget shared
    // by every tier of a resolve, recovery re-resolve shorter.
    val RESOLVE_BUDGET_MS = 20_000L
    val RECOVERY_BUDGET_MS = 12_000L
    private val WEB_REMIX_VERSION = "1.20241202.01.00"
    private val MUSIC_ORIGIN = "https://music.youtube.com"

    /** Per-resolve chain state: refusal class + one visitor
     *  rotation, shared by the anonymous tiers and the signed
     *  tier gate. */
    class ChainState {
        var refused = false
        var rotated = false
        // Track identity from any tier's videoDetails, for the
        // alternate-copy gate (0.5.19). Captured even from a
        // refused answer; alt-copy is skipped without it.
        var title: String = ""
        var author: String = ""
        var lengthSec: Long = 0
    }

    /** Capture videoDetails identity into the chain state. */
    private fun captureDetails(json: JSONObject, state: ChainState) {
        val d = json.optJSONObject("videoDetails") ?: return
        if (state.title.isBlank())
            state.title = d.optStr("title")
        if (state.author.isBlank())
            state.author = d.optStr("author")
        if (state.lengthSec <= 0)
            state.lengthSec =
                d.optStr("lengthSeconds").toLongOrNull() ?: 0
    }

    // Watchdog recovery: next resolve for this videoId runs on
    // the 12 s recovery budget (consumed once).
    private val pendingRecovery = mutableMapOf<String, Long>()
    fun markRecovery(videoId: String) {
        synchronized(cache) {
            pendingRecovery[videoId] = RECOVERY_BUDGET_MS
        }
    }

    // 0.5.21 generation cancel (cold-start losers): every
    // resolve for a key claims a generation; cancelling (cold
    // recovery / expiry / track change) bumps it, and a loser
    // that finishes late discards its result instead of writing
    // the URL cache or -- the poison case -- the negative cache
    // over the winner. Checks run between tiers, so a loser
    // also stops spending the deadline.
    private val generations = mutableMapOf<String, Int>()
    fun beginGeneration(videoId: String, quality: String): Int =
        synchronized(cache) {
            val key = "$videoId|$quality"
            val gen = (generations[key] ?: 0) + 1
            generations[key] = gen
            gen
        }
    fun cancelResolve(videoId: String, quality: String) {
        beginGeneration(videoId, quality)
    }
    fun isCurrentGeneration(videoId: String, quality: String,
                            gen: Int): Boolean =
        synchronized(cache) {
            generations["$videoId|$quality"] == gen
        }

    // Single cold deadline (0.5.21): PlaybackService owns the
    // 35 s tap-to-playing deadline and publishes it here so the
    // resolve chain, alt-copy and the server-proxy fallback all
    // share it instead of stacking past it. Only the cold
    // track is bound; next-track prefetch resolves normally.
    @Volatile var coldDeadlineId: String? = null
        private set
    @Volatile var coldDeadlineAtMs: Long = 0L
        private set
    fun setColdDeadline(videoId: String, deadlineAtMs: Long) {
        coldDeadlineId = videoId
        coldDeadlineAtMs = deadlineAtMs
    }
    fun clearColdDeadline(videoId: String? = null) {
        if (videoId == null || coldDeadlineId == videoId) {
            coldDeadlineId = null
            coldDeadlineAtMs = 0L
        }
    }
    /** Remaining cold budget for [videoId], or -1 when this
     *  track has no cold deadline running. */
    fun coldRemainingMs(videoId: String): Long =
        if (coldDeadlineId == videoId && coldDeadlineAtMs > 0)
            coldDeadlineAtMs - System.currentTimeMillis()
        else -1L

    private val http = OkHttpClient.Builder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()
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
        PoTokenProvider.clear()
    }

    /** Drop only the negative entry for a track (0.5.15 honest
     *  retry): the server proxy refused, so one fresh on-device
     *  tier pass is allowed instead of the 30 s fail-fast. */
    fun clearNegative(videoId: String, quality: String) {
        synchronized(cache) { failCache.remove("$videoId|$quality") }
    }

    @Volatile private var visitorData: String? = null

    fun init(ctx: Context) {
        PlaybackDiag.init(ctx)
        val prefs = ctx.getSharedPreferences("themis_diag",
            Context.MODE_PRIVATE)
        // Bundle193 one-time fresh guest: the visitor
        // identity persisted under 192 was probe-refused
        // (VISION/VR) with POT minting in breaker, so drop
        // it exactly once on upgrade and start clean --
        // POT cleared + prewarmed below, the next resolve
        // fetches a fresh guest. Auth cookies untouched:
        // no relogin, signed state unchanged.
        if (!prefs.getBoolean("visitor193Fresh", false)) {
            prefs.edit().remove("anonVisitorData")
                .putInt("probeRefusalStreak", 0)
                .putBoolean("visitor193Fresh", true).apply()
            visitorData = null
            PlaybackDiag.probeRefusalStreak = 0
            PlaybackDiag.visitorRotations++
            PlaybackDiag.save(ctx)
            PoTokenProvider.clear()
            Api.logProof("visitor193 one-time fresh guest " +
                "(192 identity dropped, POT cleared)")
        } else {
            visitorData = prefs.getString("anonVisitorData", null)
        }
        // Bundle192/193: integrity setup in background so
        // the first resolve mints pot= locally (deduped).
        PoTokenProvider.prewarm(ctx, visitorData)
    }

    private fun rememberVisitor(ctx: Context, vd: String) {
        if (vd.isBlank() || vd == visitorData) return
        visitorData = vd
        ctx.getSharedPreferences("themis_diag", Context.MODE_PRIVATE)
            .edit().putString("anonVisitorData", vd).apply()
    }

    /** Guest rotation (0.5.18 LOGIN_REQUIRED; bundle193
     *  plain probe-refusal streak): the persisted guest
     *  visitor id was refused, so drop it -- later tiers
     *  in this chain and the next resolve start as a
     *  fresh guest instead of re-presenting the flagged
     *  identity. POT bound to the old guest is cleared
     *  and prewarmed for the new one; auth cookies are
     *  never touched (no relogin). Once per chain. */
    private fun rotateVisitor(ctx: Context, state: ChainState,
                              reason: String = "LOGIN_REQUIRED") {
        if (state.rotated) return
        state.rotated = true
        visitorData = null
        PlaybackDiag.probeRefusalStreak = 0
        PlaybackDiag.visitorRotations++
        PoTokenProvider.clear()
        ctx.getSharedPreferences("themis_diag", Context.MODE_PRIVATE)
            .edit().remove("anonVisitorData")
            .putInt("probeRefusalStreak", 0)
            .putInt("visitorRotations",
                PlaybackDiag.visitorRotations).apply()
        PoTokenProvider.prewarm(ctx, null)
        Api.logProof("visitorData rotated on $reason " +
            "rotations=${PlaybackDiag.visitorRotations}")
    }

    /** Bundle193: a plain tier (VISIONOS/TV/VR) whose URL
     *  was probe-refused even after the pot= re-probe.
     *  Three in a row = the guest identity itself is
     *  flagged, so rotate it (clear POT + prewarm, no
     *  relogin) instead of re-presenting it every song.
     *  Any plain probe pass resets the streak. */
    private fun notePlainProbeRefusal(ctx: Context,
                                      state: ChainState) {
        PlaybackDiag.probeRefusalStreak++
        ctx.getSharedPreferences("themis_diag",
            Context.MODE_PRIVATE).edit()
            .putInt("probeRefusalStreak",
                PlaybackDiag.probeRefusalStreak).apply()
        Api.logProof("plain probe refusal streak=" +
            "${PlaybackDiag.probeRefusalStreak}")
        if (PlaybackDiag.probeRefusalStreak >= 3) {
            rotateVisitor(ctx, state,
                "plain probe-refusal streak")
        }
    }

    private fun notePlainProbePass(ctx: Context) {
        if (PlaybackDiag.probeRefusalStreak == 0) return
        PlaybackDiag.probeRefusalStreak = 0
        ctx.getSharedPreferences("themis_diag",
            Context.MODE_PRIVATE).edit()
            .putInt("probeRefusalStreak", 0).apply()
    }

    /** Bundle193 signed-tier breaker (iOS parity,
     *  persisted): 3 consecutive signed WEB_REMIX
     *  refusals skip the tier for 10 min instead of
     *  retrying song after song against the user's own
     *  session. Plain/anonymous tiers are unaffected and
     *  a signed success resets the streak. */
    private fun signedBreakerOpen(ctx: Context): Boolean {
        val until = ctx.getSharedPreferences("themis_diag",
            Context.MODE_PRIVATE)
            .getLong("signedBreakerUntilMs", 0L)
        return until > System.currentTimeMillis()
    }

    private fun openSignedBreaker(ctx: Context, why: String) {
        val prefs = ctx.getSharedPreferences("themis_diag",
            Context.MODE_PRIVATE)
        val streak = prefs.getInt("signedRefusalStreak", 0) + 1
        if (streak >= 3) {
            prefs.edit().putInt("signedRefusalStreak", 0)
                .putLong("signedBreakerUntilMs",
                    System.currentTimeMillis() + 10 * 60_000L)
                .apply()
            Api.logProof("signed breaker open 10m after " +
                "3 refusals ($why)")
        } else {
            prefs.edit()
                .putInt("signedRefusalStreak", streak).apply()
            Api.logProof("signed refusal streak=$streak ($why)")
        }
    }

    private fun closeSignedBreaker(ctx: Context) {
        ctx.getSharedPreferences("themis_diag",
            Context.MODE_PRIVATE).edit()
            .putInt("signedRefusalStreak", 0)
            .remove("signedBreakerUntilMs").apply()
    }

    /** SAPISIDHASH family for the signed WEB_REMIX tier: SHA-1
     *  of "<ts> <value> <origin>", the web client's own auth
     *  shape (pattern reimplemented, no code copied). Pure --
     *  the proof test asserts the shape without a session. */
    fun sapisidAuth(cookies: Map<String, String>,
                    ts: Long): String? {
        fun hash(name: String, value: String): String {
            val input = "$ts $value $MUSIC_ORIGIN"
            val hex = MessageDigest.getInstance("SHA-1")
                .digest(input.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }
            return "$name ${ts}_$hex"
        }
        val parts = mutableListOf<String>()
        cookies["SAPISID"]?.let { parts += hash("SAPISIDHASH", it) }
        cookies["__Secure-1PAPISID"]?.let {
            parts += hash("SAPISID1PHASH", it) }
        cookies["__Secure-3PAPISID"]?.let {
            parts += hash("SAPISID3PHASH", it) }
        return parts.takeIf { it.isNotEmpty() }
            ?.joinToString(" ")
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

    private val preloadInFlight = mutableSetOf<String>()

    /** GAPLESS preload: resolve the NEXT track on-device while
     *  the current one plays, so ExoPlayer's loader thread hits
     *  the URL cache at transition instead of paying the whole
     *  resolve chain as silence at track start. Server
     *  Api.prepare alone never warmed this cache. Deduped;
     *  cache/fail-cache hits return inside resolveBlocking. */
    fun preload(ctx: Context, videoId: String, quality: String) {
        val key = "$videoId|$quality"
        synchronized(preloadInFlight) {
            if (!preloadInFlight.add(key)) return
        }
        Thread {
            try {
                resolveBlocking(ctx.applicationContext, videoId, quality)
            } catch (_: Exception) {
            } finally {
                synchronized(preloadInFlight) { preloadInFlight.remove(key) }
            }
        }.apply { isDaemon = true; name = "themis-preload" }.start()
    }

    /** Blocking resolve (called from ExoPlayer's loader thread). */
    fun resolveBlocking(ctx: Context, videoId: String,
                        quality: String,
                        budgetMs: Long = 0L,
                        deadlineAtMs: Long = 0L): Resolved? {
        val startedAt = System.currentTimeMillis()
        // Bundle193: POT prewarm in parallel from resolve
        // start (background thread, deduped, breaker-aware)
        // so minting overlaps the plain tiers instead of
        // starting after the visitor fetch.
        PoTokenProvider.prewarm(ctx, visitorData)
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
        // One total deadline for the whole chain (0.5.18): the
        // anonymous tiers and the signed tier share it, so a
        // refused track reaches the proxy in ~20 s worst case
        // (12 s on a recovery re-resolve), never minutes.
        val budget = when {
            budgetMs > 0 -> budgetMs
            else -> synchronized(cache) {
                pendingRecovery.remove(videoId)
            } ?: RESOLVE_BUDGET_MS
        }
        // The cold deadline caps the whole chain: alt-copy no
        // longer runs +10 s past it, and a recovery re-resolve
        // gets only what is left of the 35 s.
        val coldCap = when {
            deadlineAtMs > 0 -> deadlineAtMs
            coldDeadlineId == videoId -> coldDeadlineAtMs
            else -> 0L
        }
        val deadline = if (coldCap > 0)
            minOf(startedAt + budget, coldCap)
        else startedAt + budget
        val generation = beginGeneration(videoId, quality)
        fun cancelled(): Boolean =
            !isCurrentGeneration(videoId, quality, generation)
        // Signed-in state gates ONLY the WEB_REMIX tier below:
        // plain clients never carry the web session (class doc).
        PlaybackDiag.signedIn = hasAuthCookies()
        // Persistent guest visitor ID first (0.5.15): a stable
        // anonymous identity across resolves, fetched once and
        // kept in prefs -- never the signed-in session's. The
        // fetch is deadline-capped and skipped when the budget
        // is too small to spare it (recovery).
        if (visitorData == null &&
            deadline - System.currentTimeMillis() > 12_000) {
            fetchVisitorData(ctx, minOf(6_000L,
                deadline - System.currentTimeMillis() - 10_000))
        }
        // Bundle192: keep the minter warm in parallel with
        // the plain tiers (no-op when ready/breaker open).
        PoTokenProvider.prewarm(ctx, visitorData)
        val state = ChainState()
        // Reserve a slice for the WEB_REMIX tiers (0.5.19: anon
        // then signed), so slow plain tiers cannot eat their
        // whole chance -- cipher solving needs its slice too.
        val effectiveBudget = (deadline - startedAt)
            .coerceAtLeast(0L)
        val plainDeadline = deadline -
            minOf(8_000L, effectiveBudget * 2 / 5)
        // Bundle194 WEB_REMIX supplement (iOS194): signed
        // WEB_REMIX runs in parallel with the plain hedge;
        // signed higher itag preferred, plain refusal waits
        // briefly for it. Daemon thread, own chain state.
        val supRef = java.util.concurrent.atomic
            .AtomicReference<Resolved?>(null)
        val supLatch = java.util.concurrent.CountDownLatch(1)
        val supplementStarted = PlaybackDiag.signedIn &&
            exclude != "WEB_REMIX_SIGNED" &&
            effectiveBudget >= 12_000 &&
            !signedBreakerOpen(ctx)
        if (supplementStarted) {
            val supDeadline = minOf(deadline,
                startedAt + minOf(16_500L,
                    effectiveBudget * 82 / 100))
            Thread {
                runCatching {
                    supRef.set(attemptWebRemix(ctx, videoId,
                        wantItag, supDeadline, errors,
                        ChainState(), signed = true))
                }
                supLatch.countDown()
            }.apply { isDaemon = true
                name = "themis-supplement" }.start()
        }
        var result = tiered(ctx, videoId, wantItag, exclude,
            errors = errors, deadline = plainDeadline, state = state)
        if (supplementStarted && !cancelled()) {
            if (result == null) {
                supLatch.await(4, TimeUnit.SECONDS)
                if (supLatch.count == 0L) result = supRef.get()
            } else if (result!!.itag < 141) {
                supLatch.await(1_500, TimeUnit.MILLISECONDS)
                val sup = if (supLatch.count == 0L)
                    supRef.get() else null
                if (sup != null && sup.itag > result!!.itag)
                    result = sup
            }
        }
        if (cancelled()) return cancelledResult(ctx, videoId)
        if (result == null && exclude != "WEB_REMIX" &&
            deadline - System.currentTimeMillis() >= 2_500) {
            // Anonymous WEB_REMIX first; when signed in, reserve
            // a slice for the signed tier behind it.
            val webDeadline = if (PlaybackDiag.signedIn)
                deadline - minOf(4_000L,
                    maxOf(2_500L, effectiveBudget / 5)) else deadline
            if (webDeadline - System.currentTimeMillis() >= 1_500) {
                result = attemptWebRemix(ctx, videoId, wantItag,
                    webDeadline, errors, state, signed = false)
            }
        }
        if (cancelled()) return cancelledResult(ctx, videoId)
        if (result == null && state.refused &&
            !supplementStarted &&
            PlaybackDiag.signedIn && exclude != "WEB_REMIX_SIGNED" &&
            deadline - System.currentTimeMillis() >= 2_500) {
            if (signedBreakerOpen(ctx)) {
                PlaybackDiag.signedBreakerSkip++
                errors += "WEB_REMIX_SIGNED breaker (10m)"
                Api.logProof("signed tier skipped (breaker)")
            } else {
                result = attemptWebRemix(ctx, videoId, wantItag,
                    deadline, errors, state, signed = true)
            }
        }
        if (cancelled()) return cancelledResult(ctx, videoId)
        if (result == null &&
            exclude?.startsWith("ALTCOPY") != true) {
            // Alternate copy (0.5.19, audio only): one bounded
            // +10 s beyond the resolve deadline, strict gate --
            // but never past the single cold deadline (0.5.21).
            val altDeadline = if (coldCap > 0)
                minOf(deadline + 10_000, coldCap)
            else deadline + 10_000
            if (altDeadline - System.currentTimeMillis() >= 2_500) {
                result = attemptAltCopy(ctx, videoId, wantItag,
                    altDeadline, errors, state)
            }
        }
        if (cancelled()) return cancelledResult(ctx, videoId)
        PlaybackDiag.lastResolveMs =
            System.currentTimeMillis() - startedAt
        PlaybackDiag.lastAttempts = errors.distinct()
            .joinToString("; ").take(240)
        PlaybackDiag.lastVideoId = videoId
        if (result != null) {
            PlaybackDiag.resolveOk++
            PlaybackDiag.tierWon = result.client
            PlaybackDiag.lastClient = result.client
            PlaybackDiag.lastItag = result.itag
            PlaybackDiag.lastError = ""
            PlaybackDiag.lastExoError = ""
            if (!cancelled()) synchronized(cache) {
                cache[key] = result to expiryMs(result.url)
            }
        } else {
            PlaybackDiag.resolveFail++
            PlaybackDiag.lastError =
                errors.distinct().joinToString("; ").take(240)
            if (!cancelled()) synchronized(cache) {
                // Short negative cache only: auth state / IP bot
                // flags change, and a 5-minute block sent every
                // retry to the server proxy (the 403/2004 loop).
                // A cancelled loser never writes it (0.5.21).
                failCache[key] = System.currentTimeMillis() + 30_000
            }
        }
        PlaybackDiag.save(ctx)
        Api.logProof("resolve ${if (result != null) "ok" else "fail"} " +
            "id=$videoId client=${result?.client} itag=${result?.itag} " +
            "ms=${PlaybackDiag.lastResolveMs} budget=$budget " +
            "signed a/w/r=${PlaybackDiag.signedAttempted}/" +
            "${PlaybackDiag.signedWon}/${PlaybackDiag.signedRefused} " +
            "cipher=${PlaybackDiag.ciphered}/" +
            "${PlaybackDiag.cipherSolved}/" +
            "${PlaybackDiag.cipherFailed} " +
            "n=${PlaybackDiag.nSolved} " +
            "altcopy=${PlaybackDiag.altCopyUsed} " +
            "err=${PlaybackDiag.lastError}")
        return result
    }

    /** A cancelled loser: counted, discarded, no cache writes. */
    private fun cancelledResult(ctx: Context,
                                videoId: String): Resolved? {
        PlaybackDiag.coldCancelled++
        PlaybackDiag.save(ctx)
        Api.logProof("resolve cancelled loser id=$videoId " +
            "cancelled=${PlaybackDiag.coldCancelled}")
        return null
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
        // Muted layer, anonymous only, 12 s total: a slow video
        // resolve must never hold the cover hostage.
        val deadline = System.currentTimeMillis() +
            RECOVERY_BUDGET_MS
        if (visitorData == null) fetchVisitorData(ctx, 3_000)
        val result = tiered(ctx, videoId, WANT_VIDEO_LOW, null,
            errors = errors, deadline = deadline,
            state = ChainState())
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

    enum class Client(val tag: String) {
        VR("ANDROID_VR"), VISIONPIPE("VISIONPIPE"),
        VISIONBRAVE("VISIONBRAVE"),
        TV_EMBED("TVHTML5_SIMPLY_EMBEDDED_PLAYER"),
    }

    /** Tier order (0.5.15): VISIONOS first, TV embedded second,
     *  ANDROID_VR demoted last. Internal so the proof test can
     *  assert the order without network. */
    // Bundle194: PipePipe shape first, BravePipe hedge
    // second, VR last (iOS194 plain hedge order).
    val tierOrder = listOf(
        Client.VISIONPIPE, Client.VISIONBRAVE, Client.VR)

    /** Sequential tiers, each probe-gated: first tier whose URL
     *  passes the near-end probe wins; a refused tier falls to
     *  the next instead of racing a worse client into ExoPlayer.
     *  Per-attempt call timeout (attempt) bounds worst case. */
    private fun tiered(ctx: Context, videoId: String,
                       wantItag: Int,
                       excludeClient: String? = null,
                       errors: MutableList<String> = mutableListOf(),
                       deadline: Long,
                       state: ChainState,
                       ): Resolved? {
        for (client in tierOrder) {
            if (client.tag == excludeClient) continue
            if (deadline - System.currentTimeMillis() < 1_500) {
                synchronized(errors) {
                    errors += "deadline before ${client.tag}"
                }
                break
            }
            val r = attempt(ctx, videoId, wantItag, client,
                errors, deadline, state) ?: continue
            if (probe(r, errors, deadline, state)) {
                notePlainProbePass(ctx)
                return r
            }
            // Bundle192: VISIONOS/ANDROID_VR player answers
            // can pass while the stream URL is probe-refused
            // for want of pot= (Who Said, Dec 27). One
            // re-probe with the session token appended --
            // this path may pay a fresh mint setup, bounded
            // by the tier deadline, before falling through.
            if ((client == Client.VISIONPIPE ||
                client == Client.VISIONBRAVE ||
                client == Client.VR) &&
                !r.url.contains("pot=")) {
                val withPot = withSessionPot(ctx, r, deadline,
                    allowMint = true)
                if (withPot != null) {
                    if (probe(withPot, errors, deadline, state)) {
                        PlaybackDiag.potReprobeOk++
                        notePlainProbePass(ctx)
                        Api.logProof("pot reprobe ok " +
                            "client=${r.client} itag=${r.itag}")
                        return withPot
                    }
                    PlaybackDiag.potReprobeFail++
                }
            }
            // Bundle193: this plain tier is probe-refused
            // for good (pot= re-probe included); count it
            // toward the guest-rotation streak.
            notePlainProbeRefusal(ctx, state)
        }
        return null
    }

    /** Append the session GVS pot= (bound to the guest
     *  visitorData) to a resolved URL. Null when no visitor
     *  identity or no token is available in time; the
     *  caller keeps the plain URL. allowMint=false is
     *  cache/local-mint only (proactive path, never waits
     *  on setup); true may run the integrity setup inside
     *  the deadline (refusal re-probe path). */
    private fun withSessionPot(ctx: Context, r: Resolved,
                               deadline: Long,
                               allowMint: Boolean): Resolved? {
        val vd = visitorData ?: return null
        if (r.url.contains("pot=")) return r
        val mintDeadline = if (allowMint)
            deadline - 1_500
        else minOf(deadline,
            System.currentTimeMillis() + 2_000)
        if (mintDeadline - System.currentTimeMillis() < 200) {
            return null
        }
        val pot = PoTokenProvider.token(ctx, vd, vd,
            mintDeadline, allowMint = allowMint) ?: return null
        return r.copy(url = PoTokenProvider.withGvsToken(r.url, pot))
    }

    /** Probe offset (0.5.15): 1 KB starting 8 KB before the end
     *  of the stream. Was the middle (ShadeTube/iPhone port);
     *  enforcement can refuse only deep into the file, so the
     *  near-end range is the strongest cheap proof the whole
     *  URL is playable. Internal for the proof test. */
    fun probeOffset(clen: Long): Long =
        if (clen > 16_384) clen - 8_192 else 0L

    /** Near-end probe: winning client's headers, 6 s timeout.
     *  Network trouble (no answer) hands the URL on anyway; a
     *  refusal (403/404/410) rejects the tier here, before
     *  ExoPlayer can stick on it. */
    private fun probe(r: Resolved,
                      errors: MutableList<String>,
                      deadline: Long,
                      state: ChainState): Boolean {
        val httpUrl = r.url.toHttpUrlOrNull() ?: return true
        val length = httpUrl.queryParameter("clen")?.toLongOrNull() ?: 0L
        val at = probeOffset(length)
        val url = httpUrl.newBuilder()
            .addQueryParameter("range", "$at-${at + 1023}")
            .build()
        val builder = Request.Builder().url(url)
        for ((k, v) in r.headers) builder.header(k, v)
        val call = http.newCall(builder.build())
        // Probe max 3 s, deadline-capped (iPhone parity).
        val remain = deadline - System.currentTimeMillis()
        call.timeout().timeout(
            minOf(3_000L, maxOf(1_000L, remain)),
            TimeUnit.MILLISECONDS)
        return try {
            call.execute().use { resp ->
                val code = resp.code
                if (code == 403 || code == 404 || code == 410) {
                    state.refused = true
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

    private fun fetchVisitorData(ctx: Context, timeoutMs: Long) {
        runCatching {
            val req = Request.Builder()
                .url("https://www.youtube.com/watch?v=aqz-KE-bpKQ" +
                    "&bpctr=9999999999&has_verified=1")
                .header("User-Agent", SAFARI_UA)
                .header("Cookie", "PREF=hl=en&tz=UTC; SOCS=CAI")
                .build()
            val call = http.newCall(req)
            call.timeout().timeout(
                maxOf(1_000L, timeoutMs), TimeUnit.MILLISECONDS)
            call.execute().use { resp ->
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

    /** Bundle194: cpn on every stream link, same cpn as
     *  the player body (PipePipe/SimpMusic pattern). */
    private fun withCpn(url: String, cpn: String): String {
        val u = url.toHttpUrlOrNull() ?: return url
        if (u.queryParameter("cpn") != null) return url
        return u.newBuilder().addQueryParameter("cpn", cpn)
            .build().toString()
    }

    /** Bundle194: fresh visitor id per VISIONOS request
     *  from the same host as the player call. Never
     *  persisted, never the PO-token binding. */
    private fun freshVisitorId(host: String, client: JSONObject,
                               ua: String, version: String,
                               deadline: Long): String? {
        val remain = deadline - System.currentTimeMillis()
        if (remain < 3_500) return null
        val body = JSONObject().put("context",
            JSONObject().put("client", JSONObject(client.toString())
                .apply { remove("visitorData") }))
        val req = Request.Builder()
            .url("https://$host/youtubei/v1/visitor_id?prettyPrint=false")
            .post(body.toString()
                .toRequestBody("application/json".toMediaType()))
            .header("Content-Type", "application/json")
            .header("X-Youtube-Client-Name", "101")
            .header("X-Youtube-Client-Version", version)
            .header("User-Agent", ua)
            .header("Accept-Language", "en-GB").build()
        val call = http.newCall(req)
        call.timeout().timeout(
            minOf(3_000L, remain - 3_000), TimeUnit.MILLISECONDS)
        return runCatching {
            call.execute().use { resp ->
                if (!resp.isSuccessful) return@use null
                JSONObject(resp.body?.string().orEmpty())
                    .optJSONObject("responseContext")
                    ?.optStr("visitorData")
                    ?.takeIf { it.isNotBlank() }
            }
        }.getOrNull()
    }

    private fun attempt(ctx: Context, videoId: String, wantItag: Int,
                        which: Client,
                        errors: MutableList<String>,
                        deadline: Long,
                        state: ChainState): Resolved? {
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
            Client.VISIONPIPE -> {
                client.put("clientName", "VISIONOS")
                    .put("clientVersion", VISION_PIPE_VERSION)
                    .put("deviceMake", "Apple")
                    .put("deviceModel", "RealityDevice14,1")
                    .put("osName", "visionOS")
                    .put("osVersion", "25.6.0.23O471")
                    .put("hl", "en").put("gl", "GB")
                userAgent = VISION_PIPE_UA; clientName = "101"
                clientVersion = VISION_PIPE_VERSION
            }
            Client.VISIONBRAVE -> {
                client.put("clientName", "VISIONOS")
                    .put("clientVersion", VISION_BRAVE_VERSION)
                    .put("deviceMake", "Apple")
                    .put("deviceModel", "RealityDevice17,1")
                    .put("osName", "visionOS")
                    .put("osVersion", "26.6.0.23O770")
                    .put("hl", "en-GB").put("gl", "GB")
                userAgent = VISION_BRAVE_UA; clientName = "101"
                clientVersion = VISION_BRAVE_VERSION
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
        if (!client.has("hl")) client.put("hl", "en")
            .put("gl", "US")
        val isVision = which == Client.VISIONPIPE ||
            which == Client.VISIONBRAVE
        val visionHost = if (which == Client.VISIONPIPE)
            "youtubei.googleapis.com" else "www.youtube.com"
        // Bundle194: fresh visitor per VISIONOS request,
        // persistent guest only as fallback.
        var vd = visitorData
        if (isVision) {
            val fresh = freshVisitorId(visionHost, client,
                userAgent, clientVersion, deadline)
            if (fresh != null) {
                vd = fresh
                PlaybackDiag.visionFreshVisitor++
            }
        }
        vd?.let { client.put("visitorData", it) }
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
        val playerQuery = if (isVision)
            "prettyPrint=false&t=$cpn&id=$videoId"
            else "prettyPrint=false"
        val builder = Request.Builder()
            .url("https://$visionHost/youtubei/v1/player?$playerQuery")
            .post(body.toString()
                .toRequestBody("application/json".toMediaType()))
            .header("Content-Type", "application/json")
            .header("X-Youtube-Client-Name", clientName)
            .header("X-Youtube-Client-Version", clientVersion)
            .header("User-Agent", userAgent)
        if (isVision) builder.header("Accept-Language",
            if (which == Client.VISIONPIPE) "en" else "en-GB")
        vd?.let { builder.header("X-Goog-Visitor-Id", it) }

        val payload: String
        try {
            val call = http.newCall(builder.build())
            // Per-tier max 7 s AND deadline-capped (0.5.18): the
            // tiers share one budget, they do not stack.
            val remain = deadline - System.currentTimeMillis()
            if (remain < 1_000) return fail("deadline")
            call.timeout().timeout(minOf(7_000L, remain),
                TimeUnit.MILLISECONDS)
            call.execute().use { resp ->
                if (!resp.isSuccessful) {
                    if (resp.code == 403 || resp.code == 429) {
                        state.refused = true
                    }
                    return fail("HTTP ${resp.code}")
                }
                payload = resp.body?.string().orEmpty()
            }
        } catch (e: Exception) {
            return fail("${e.javaClass.simpleName}: ${e.message}")
        }
        val json = runCatching { JSONObject(payload) }.getOrNull()
            ?: return fail("unreadable answer")
        captureDetails(json, state)
        val playability = json.optJSONObject("playabilityStatus")
        val status = playability?.optStr("status").orEmpty()
        if (status.isNotBlank() && status != "OK") {
            state.refused = true
            // A refused guest identity is dropped, never kept:
            // rotate so later tiers / the next resolve present a
            // fresh guest (0.5.18). The response's own
            // visitorData is NOT persisted on a refusal.
            if (status == "LOGIN_REQUIRED") rotateVisitor(ctx, state)
            return fail("$status " +
                playability?.optStr("reason").orEmpty())
        }
        // Keep the persistent guest identity fresh from OK
        // anonymous responses (0.5.15).
        json.optJSONObject("responseContext")
            ?.optStr("visitorData")
            ?.takeIf { it.isNotBlank() }
            ?.let { rememberVisitor(ctx, it) }
        val formats: JSONArray = json.optJSONObject("streamingData")
            ?.optJSONArray("adaptiveFormats")
            ?: return fail("no streamingData")
        val all = (0 until formats.length())
            .mapNotNull { formats.optJSONObject(it) }
        val pick = pickFormat(all, wantItag)
            ?: return fail("no format for itag $wantItag")
        val link = pick.optStr("url")
        if (link.isBlank()) {
            if (pick.optStr("signatureCipher").isNotBlank()) {
                PlaybackDiag.ciphered++
            }
            return fail("ciphered (plain tier, no solve)")
        }
        val plain = Resolved(
            url = withCpn(link, cpn),
            // UA only: SimpMusic fetches googlevideo with no
            // Origin/Referer; adding web headers to a native-client
            // URL is a refusal trigger.
            headers = mapOf("User-Agent" to userAgent),
            client = which.tag,
            itag = pick.optInt("itag"),
        )
        // Bundle192: session pot= up front on VISIONOS/VR
        // when the minter is already ready (prewarmed) --
        // cache/local mint only, so a cold minter never
        // slows the 185-era plain path; the probe-refusal
        // re-probe in tiered() is the paying path.
        if (isVision || which == Client.VR) {
            withSessionPot(ctx, plain, deadline,
                allowMint = false)?.let { return it }
        }
        return plain
    }

    /** Shared format pick for the anonymous tiers and the
     *  signed WEB_REMIX tier: same itag rules everywhere. A
     *  ciphered pick is returned as-is; callers count/refuse it
     *  (no decipherer in this build). */
    private fun pickFormat(all: List<JSONObject>,
                           wantItag: Int): JSONObject? {
        val pick: JSONObject?
        if (wantItag == WANT_VIDEO_LOW) {
            // Video-only MP4: 133 (240p) first, else lowest
            // at/under 360p by height then bitrate. itag 18 is
            // muxed (in formats, not adaptiveFormats) and never
            // picked; WebM/VP9 never picked.
            val video = all.filter {
                it.optStr("mimeType").contains("video/mp4") &&
                    it.optStr("url").isNotBlank()
            }
            pick = video.firstOrNull { it.optInt("itag") == 133 }
                ?: video.filter {
                    val h = it.optInt("height")
                    h in 1..360
                }.minWithOrNull(compareBy(
                    { it.optInt("height") },
                    { it.optInt("bitrate") }))
            
        } else if (wantItag == 250) {
            // Balanced: Opus-in-WebM itag 250 (~70 kbps). If a track
            // has no 250, fall UP to High AAC 140 (same philosophy as
            // Data saver falling up when 139 is missing: never worse
            // than asked), then 139, then Opus 249 (~50 kbps).
            val opus = all.filter {
                it.optStr("mimeType").contains("audio/webm")
            }
            val aac = all.filter {
                it.optStr("mimeType").contains("audio/mp4")
            }
            pick = opus.firstOrNull { it.optInt("itag") == 250 }
                ?: aac.firstOrNull { it.optInt("itag") == 140 }
                ?: aac.firstOrNull { it.optInt("itag") == 139 }
                ?: opus.firstOrNull { it.optInt("itag") == 249 }
                ?: aac.firstOrNull() ?: opus.firstOrNull()
            
        } else {
            // AAC only (iPhone parity; ExoPlayer also handles it
            // best here).
            val audio = all.filter {
                it.optStr("mimeType").contains("audio/mp4")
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
            
        }
        return pick
    }

    /** WEB_REMIX tiers (0.5.18 signed, 0.5.19 anonymous twin):
     *  the web client whose formats are signatureCipher'd.
     *  Anonymous runs after the plain tiers fail (guest
     *  visitorData, no cookie); signed runs only after a
     *  refusal and only with the user's own sign-in cookie --
     *  Cookie + SAPISIDHASH family + X-Goog-AuthUser + Origin
     *  music.youtube.com. Plain clients never carry the cookie,
     *  the signed request never carries the anonymous visitor
     *  id, and the googlevideo fetch carries UA only either
     *  way. A signatureCipher pick is deciphered by
     *  CipherSolver (counted seen/solved/failed); a plain
     *  pick's n= is transform-attempted, failure keeps the
     *  original URL. Probe-gated like every tier. Bundle192:
     *  player poToken (videoId) in serviceIntegrityDimensions
     *  + session GVS pot= on the URL, both from the correct
     *  BgUtils mint; a probe refusal without pot= re-probes
     *  once with it. */
    private fun attemptWebRemix(ctx: Context, videoId: String,
                                wantItag: Int, deadline: Long,
                                errors: MutableList<String>,
                                state: ChainState,
                                signed: Boolean): Resolved? {
        val tag = if (signed) "WEB_REMIX_SIGNED" else "WEB_REMIX"
        fun fail(msg: String): Resolved? {
            synchronized(errors) { errors += "$tag $msg" }
            PlaybackDiag.lastError = "$tag $msg"
            if (signed) PlaybackDiag.signedRefused++
            return null
        }
        val cookies = if (signed) authCookies() else emptyMap()
        val auth = if (signed) sapisidAuth(cookies,
            System.currentTimeMillis() / 1000) ?: return null
            else null
        if (signed) PlaybackDiag.signedAttempted++
        val client = JSONObject()
            .put("clientName", "WEB_REMIX")
            .put("clientVersion", WEB_REMIX_VERSION)
            .put("hl", "en").put("gl", "US")
        if (!signed) visitorData?.let { client.put("visitorData", it) }
        val cpn = (1..16).map {
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"[
                kotlin.random.Random.nextInt(64)]
        }.joinToString("")
        // Bundle192 TWO PoTokens (bundle189 shape, correct
        // mint now): player token bound to the videoId,
        // GVS token bound to the session visitorData.
        // Anonymous without a player token is a proven dead
        // request (UNPLAYABLE "page needs to be reloaded"),
        // so it fails here instead of burning the stage;
        // signed may still answer without one, so it
        // proceeds (named in errors).
        val remainForMint = deadline - System.currentTimeMillis()
        // Bundle193: REMIX minting capped at 8 s total
        // (player + GVS share the cap) so a slow BotGuard
        // setup cannot eat the whole tier slice; cached /
        // local mints still serve inside it.
        val mintDeadline = minOf(deadline - 2_500,
            System.currentTimeMillis() + 8_000)
        val playerPo = PoTokenProvider.token(
            ctx, videoId, visitorData,
            mintDeadline, allowMint = remainForMint > 4_000)
        if (playerPo == null && !signed) {
            return fail("player poToken mint failed")
        }
        if (playerPo == null) {
            synchronized(errors) {
                errors += "$tag no player poToken (signed, proceeding)"
            }
        }
        val gvsPo = visitorData?.let { vd ->
            PoTokenProvider.token(
                ctx, vd, vd, mintDeadline,
                allowMint = deadline - System.currentTimeMillis() > 6_000)
        }
        val body = JSONObject()
            .put("videoId", videoId)
            .put("cpn", cpn)
            .put("context", JSONObject().put("client", client))
            .put("playbackContext", JSONObject().put(
                "contentPlaybackContext", JSONObject()
                    .put("html5Preference", "HTML5_PREF_WANTS")))
            .put("racyCheckOk", true)
            .put("contentCheckOk", true)
        if (playerPo != null) {
            body.put("serviceIntegrityDimensions",
                JSONObject().put("poToken", playerPo))
        }
        val builder = Request.Builder()
            .url("$MUSIC_ORIGIN/youtubei/v1/player?prettyPrint=false")
            .post(body.toString()
                .toRequestBody("application/json".toMediaType()))
            .header("Content-Type", "application/json")
            .header("X-Youtube-Client-Name", "67")
            .header("X-Youtube-Client-Version", WEB_REMIX_VERSION)
            .header("User-Agent", SAFARI_UA)
            .header("Origin", MUSIC_ORIGIN)
            .header("Referer", "$MUSIC_ORIGIN/")
        if (signed) {
            val cookieHeader = (cookies.map {
                "${it.key}=${it.value}" } +
                listOfNotNull(
                    if ("PREF" in cookies) null
                        else "PREF=hl=en&tz=UTC",
                    if ("SOCS" in cookies) null else "SOCS=CAI"))
                .joinToString("; ")
            builder.header("Cookie", cookieHeader)
                .header("Authorization", auth!!)
                .header("X-Goog-AuthUser", "0")
        } else {
            visitorData?.let {
                builder.header("X-Goog-Visitor-Id", it) }
        }
        val payload: String
        try {
            val call = http.newCall(builder.build())
            val remain = deadline - System.currentTimeMillis()
            if (remain < 1_000) return fail("deadline")
            call.timeout().timeout(minOf(6_000L, remain),
                TimeUnit.MILLISECONDS)
            call.execute().use { resp ->
                if (!resp.isSuccessful) {
                    if (resp.code == 403 || resp.code == 429) {
                        state.refused = true
                        if (signed) openSignedBreaker(ctx,
                            "HTTP ${resp.code}")
                    }
                    return fail("HTTP ${resp.code}")
                }
                payload = resp.body?.string().orEmpty()
            }
        } catch (e: Exception) {
            return fail("${e.javaClass.simpleName}: ${e.message}")
        }
        val json = runCatching { JSONObject(payload) }.getOrNull()
            ?: return fail("unreadable answer")
        captureDetails(json, state)
        val playability = json.optJSONObject("playabilityStatus")
        val status = playability?.optStr("status").orEmpty()
        if (status.isNotBlank() && status != "OK") {
            state.refused = true
            if (!signed && status == "LOGIN_REQUIRED") {
                rotateVisitor(ctx, state)
            }
            if (signed) openSignedBreaker(ctx, status)
            return fail("$status " +
                playability?.optStr("reason").orEmpty())
        }
        if (!signed) {
            json.optJSONObject("responseContext")
                ?.optStr("visitorData")
                ?.takeIf { it.isNotBlank() }
                ?.let { rememberVisitor(ctx, it) }
        }
        val formats: JSONArray = json.optJSONObject("streamingData")
            ?.optJSONArray("adaptiveFormats")
            ?: return fail("no streamingData")
        val all = (0 until formats.length())
            .mapNotNull { formats.optJSONObject(it) }
        val pick = pickFormat(all, wantItag)
            ?: return fail("no format for itag $wantItag")
        val plain = pick.optStr("url")
        val cipher = pick.optStr("signatureCipher")
        val link: String = when {
            plain.isNotBlank() ->
                // n transform attempt; failure keeps original.
                CipherSolver.transformN(ctx, videoId, plain, deadline)
            cipher.isNotBlank() -> {
                PlaybackDiag.ciphered++
                val solved = CipherSolver.solveSignatureCipher(
                    ctx, videoId, cipher, deadline)
                if (solved == null) {
                    PlaybackDiag.cipherFailed++
                    return fail("ciphered (solve failed)")
                }
                PlaybackDiag.cipherSolved++
                solved
            }
            else -> return fail("no url")
        }
        var resolved = Resolved(
            url = PoTokenProvider.withGvsToken(withCpn(link, cpn), gvsPo),
            // UA only to googlevideo: the web cookie never
            // leaves the WEB_REMIX request.
            headers = mapOf("User-Agent" to SAFARI_UA),
            client = tag,
            itag = pick.optInt("itag"),
        )
        if (!probe(resolved, errors, deadline, state)) {
            // Bundle192 re-probe: refusal without pot= gets
            // one retry with the session token appended.
            val withPot = if (resolved.url.contains("pot=")) null
                else withSessionPot(ctx, resolved, deadline,
                    allowMint = true)
            if (withPot == null ||
                !probe(withPot, errors, deadline, state)) {
                if (withPot != null) PlaybackDiag.potReprobeFail++
                if (signed) openSignedBreaker(ctx, "probe refused")
                return fail("probe refused")
            }
            PlaybackDiag.potReprobeOk++
            resolved = withPot
        }
        if (signed) {
            PlaybackDiag.signedWon++
            closeSignedBreaker(ctx)
        }
        Api.logProof("$tag tier won id=$videoId " +
            "itag=${resolved.itag} ciphered=${cipher.isNotBlank()}")
        return resolved
    }

    /** Alternate-copy fallback (0.5.19, audio only): every
     *  tier for the original upload failed, so search another
     *  upload of the same track and resolve THAT through the
     *  same tiers. Strict gate (altCopyAccept): different
     *  video id, duration within 2 s, normalized title and
     *  artist match, and no live/remix/sped/slowed/cover-class
     *  marker the original does not itself carry. Bounded by
     *  [deadline] (resolve deadline + 10 s); at most 3 gated
     *  candidates tried. Diag-labelled ALTCOPY(<tier>) and
     *  counted in altCopyUsed. Without captured videoDetails
     *  identity the gate cannot prove sameness, so it skips. */
    private fun attemptAltCopy(ctx: Context, videoId: String,
                               wantItag: Int, deadline: Long,
                               errors: MutableList<String>,
                               state: ChainState): Resolved? {
        fun note(msg: String) {
            synchronized(errors) { errors += msg }
        }
        if (state.title.isBlank() || state.author.isBlank() ||
            state.lengthSec <= 0) {
            note("altcopy skipped (no metadata)")
            return null
        }
        if (deadline - System.currentTimeMillis() < 3_000) {
            note("altcopy skipped (deadline)")
            return null
        }
        val query = "${state.title} ${cleanArtistName(state.author)}"
        val found = searchBounded(ctx, query, deadline)
        if (found == null) {
            note("altcopy search failed")
            return null
        }
        val candidates = found.optJSONArray("results").tracks()
            .filter { altCopyAccept(state.title, state.author,
                state.lengthSec, it, videoId) }
            .take(3)
        if (candidates.isEmpty()) {
            note("altcopy no gated candidate")
            return null
        }
        for (cand in candidates) {
            val candId = cand.videoId ?: continue
            if (deadline - System.currentTimeMillis() < 2_500) break
            val sub = ChainState()
            var r = tiered(ctx, candId, wantItag, null,
                errors = errors, deadline = deadline, state = sub)
            if (r == null &&
                deadline - System.currentTimeMillis() >= 2_000) {
                r = attemptWebRemix(ctx, candId, wantItag,
                    deadline, errors, sub, signed = false)
            }
            if (r == null && sub.refused && PlaybackDiag.signedIn &&
                deadline - System.currentTimeMillis() >= 2_000) {
                if (signedBreakerOpen(ctx)) {
                    PlaybackDiag.signedBreakerSkip++
                    note("altcopy signed skipped (breaker)")
                } else {
                    r = attemptWebRemix(ctx, candId, wantItag,
                        deadline, errors, sub, signed = true)
                }
            }
            if (r != null) {
                PlaybackDiag.altCopyUsed++
                note("altcopy $candId via ${r.client}")
                Api.logProof("altcopy won orig=$videoId " +
                    "copy=$candId via=${r.client} itag=${r.itag}")
                return r.copy(client = "ALTCOPY(${r.client})")
            }
        }
        note("altcopy candidates refused")
        return null
    }

    /** Existing server search, deadline-bounded for the caller:
     *  Api.search is a suspend call whose OkHttp timeouts are
     *  far longer than the alt-copy budget, so it runs on a
     *  daemon thread and the caller stops waiting at the
     *  deadline (the abandoned call finishes or times out in
     *  the background; it cannot hang the resolve). */
    private fun searchBounded(ctx: Context, query: String,
                              deadline: Long): JSONObject? {
        val latch = java.util.concurrent.CountDownLatch(1)
        val box = java.util.concurrent.atomic
            .AtomicReference<JSONObject?>(null)
        Thread {
            runCatching {
                Api.init(ctx)
                box.set(kotlinx.coroutines.runBlocking {
                    Api.search(query)
                })
            }
            latch.countDown()
        }.apply { isDaemon = true; name = "themis-altcopy" }.start()
        val waitMs = minOf(4_000L,
            deadline - System.currentTimeMillis() - 2_000)
        if (waitMs <= 0) return null
        val done = try {
            latch.await(waitMs, TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        return if (done) box.get() else null
    }

    /** Strict same-track gate for an alternate copy. Pure;
     *  proof-tested. Rejecting is always safe: the resolve
     *  falls through to the server proxy for the original. */
    fun altCopyAccept(origTitle: String,
                               origAuthor: String,
                               origLengthSec: Long,
                               cand: Track,
                               origVideoId: String): Boolean {
        val candId = cand.videoId ?: return false
        if (candId.isBlank() || candId == origVideoId) return false
        val candDurMs = cand.durationMs ?: return false
        if (kotlin.math.abs(candDurMs - origLengthSec * 1000) >
            2_000) return false
        val origNorm = normalizeTitle(origTitle, origAuthor)
        val candNorm = normalizeTitle(cand.title, cand.artist)
        if (origNorm.isBlank() || candNorm.isBlank()) return false
        val titleOk = candNorm == origNorm ||
            candNorm.contains(" $origNorm ") ||
            candNorm.startsWith("$origNorm ") ||
            candNorm.endsWith(" $origNorm")
        if (!titleOk) return false
        val origArtist = normalizeName(origAuthor)
        val candArtist = normalizeName(cand.displayArtist)
        if (origArtist.isBlank() || candArtist.isBlank()) return false
        val artistOk = candArtist == origArtist ||
            candArtist.contains(origArtist) ||
            origArtist.contains(candArtist)
        if (!artistOk) return false
        // Derivative markers: reject any the original title
        // does not itself carry (a live original may match a
        // live copy; a studio original never matches live).
        val origLow = " ${origTitle.lowercase()} "
        val candLow = " ${cand.title.lowercase()} "
        for (marker in ALT_REJECT_MARKERS) {
            val inCand = if (marker.contains(' '))
                candLow.contains(marker)
            else Regex("""\b${Regex.escape(marker)}\b""")
                .containsMatchIn(candLow)
            if (!inCand) continue
            val inOrig = if (marker.contains(' '))
                origLow.contains(marker)
            else Regex("""\b${Regex.escape(marker)}\b""")
                .containsMatchIn(origLow)
            if (!inOrig) return false
        }
        return true
    }

    private val ALT_REJECT_MARKERS = listOf(
        "live", "remix", "sped up", "sped", "slowed", "cover",
        "nightcore", "daycore", "reverb", "karaoke",
        "instrumental", "acoustic", "mashup", "8d audio",
        "pitched", "chopped", "lo-fi", "lofi", "tribute",
        "karaoke version", "live version", "cover version",
        // Build 173 parity with server/iOS (Moody Orange live slip):
        "unplugged", "stripped", "bootleg", "concert", "session",
        "performance", "extended", "remake", "demo",
    )

    /** Title identity for the alt-copy gate: lowercase, drop
     *  bracketed segments and official-video/audio suffixes,
     *  drop a leading "Artist -", punctuation to spaces. */
    fun normalizeTitle(title: String,
                                author: String): String {
        var t = title.lowercase()
        t = t.replace(Regex("""\[[^\]]*\]|\([^)]*\)"""), " ")
        val artist = cleanArtistName(author).lowercase()
        if (artist.isNotBlank()) {
            t = t.removePrefix("$artist -")
                .removePrefix("$artist:")
        }
        t = t.replace(
            Regex("""\b(official|lyric|lyrics|music|audio|""" +
                """video|visualizer|mv|hd|4k)\b"""), " ")
        t = t.replace(Regex("""[^a-z0-9]+"""), " ")
        return t.trim().replace(Regex("""\s+"""), " ")
    }

    fun normalizeName(name: String): String =
        cleanArtistName(name).lowercase()
            .replace(Regex("""[^a-z0-9]+"""), " ")
            .trim().replace(Regex("""\s+"""), " ")
}
