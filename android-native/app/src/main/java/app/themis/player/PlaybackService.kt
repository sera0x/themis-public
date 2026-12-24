package app.themis.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.Network
import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import android.net.Uri
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.common.util.BitmapLoader
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import okhttp3.Request

/**
 * Background playback. ExoPlayer reads through the SAME OkHttp client
 * (and persistent cookie jar) as the API layer via OkHttpDataSource —
 * without this the session cookie never reaches /audio and every
 * track 401s. MediaSessionService supplies the media notification
 * (foregroundServiceType=mediaPlayback in the manifest); audio focus
 * and becoming-noisy (headphones unplugged) are handled by ExoPlayer.
 */
class PlaybackService : MediaSessionService() {
    private var session: MediaSession? = null
    private var retries = 0
    private val handler = Handler(Looper.getMainLooper())
    // Offline -> online recovery: bounded error retries exhaust
    // while offline and nothing used to resume when the network
    // came back (only a Next/Previous tap revived playback).
    private var networkDown = false
    private var awaitingNetwork = false
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    // Permanent audio-focus loss (WhatsApp call / other player)
    // resume watchdog; transient loss is Media3's own handling.
    private var focusResume: AudioFocusResume? = null
    // Cold stall watchdog (0.5.18, iPhone intent parity): intent
    // is playWhenReady, NOT isPlaying (false while loading, which
    // is exactly the stuck-at-0:00 state). Cold = position < 1 s
    // still BUFFERING; patience 30 s, then one recovery
    // re-resolve on the 12 s budget. Max 2 fires per track until
    // it reaches READY / changes, so a dead track cannot loop.
    private var stallSinceMs = 0L
    private var stallId: String? = null
    private var stallFires = 0

    private val proofTicker = object : Runnable {
        override fun run() {
            session?.player?.let { p ->
                // Keep the widget resume position honest (<=5s stale)
                // without re-rendering the widget every tick.
                NowPlayingWidget.publishPosition(this@PlaybackService, p)
                // Cold stall watchdog (see stallSinceMs).
                val coldStuck = p.playWhenReady && !p.isPlaying &&
                    p.playbackState == Player.STATE_BUFFERING &&
                    p.currentPosition < 1_000 &&
                    p.mediaItemCount > 0
                if (coldStuck) {
                    val id = p.currentMediaItem?.mediaId
                    if (id != stallId) {
                        stallId = id; stallFires = 0
                        stallSinceMs = System.currentTimeMillis()
                    } else if (stallSinceMs == 0L) {
                        stallSinceMs = System.currentTimeMillis()
                    } else if (System.currentTimeMillis() -
                            stallSinceMs >= 30_000 &&
                        stallFires < 2 && !id.isNullOrBlank()) {
                        stallFires++
                        stallSinceMs = System.currentTimeMillis()
                        Api.logProof("cold stall watchdog fire " +
                            "$stallFires id=$id")
                        OnDeviceResolver.evict(id, Api.quality)
                        OnDeviceResolver.clearNegative(id, Api.quality)
                        OnDeviceResolver.markRecovery(id)
                        p.seekTo(p.currentMediaItemIndex, 0L)
                        p.prepare()
                        p.play()
                    }
                } else {
                    stallSinceMs = 0L
                    if (p.playbackState == Player.STATE_READY) {
                        stallId = null; stallFires = 0
                    }
                }
                if (p.isPlaying) {
                    Api.logProof(
                        "pos=${p.currentPosition} dur=${p.duration} " +
                            "id=${p.currentMediaItem?.mediaId} idx=${p.currentMediaItemIndex} " +
                            "queue=${p.mediaItemCount} playing=true"
                    )
                }
            }
            handler.postDelayed(this, 5000)
        }
    }

    @UnstableApi
    override fun onCreate() {
        super.onCreate()
        Api.init(this)
        // Lockscreen player (0.5.8, Media3 pattern): explicit
        // provider, ID 2001 (messages own 2101-2103; Media3's
        // default 1001 collided with them and XOS rendered
        // nothing), LOW-importance public channel, Kubai stat icon.
        runCatching {
            val nm = getSystemService(NotificationManager::class.java)
            if (nm?.getNotificationChannel("themis_playback") == null) {
                nm?.createNotificationChannel(NotificationChannel(
                    "themis_playback", "Playback",
                    NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Now playing controls"
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    setShowBadge(false)
                })
            }
        }
        val provider = DefaultMediaNotificationProvider.Builder(this)
            .setNotificationId(2001)
            .setChannelId("themis_playback")
            .setChannelName(R.string.playback_channel_name)
            .build()
        provider.setSmallIcon(R.drawable.ic_stat_themis)
        setMediaNotificationProvider(provider)
        OnDeviceResolver.init(this)
        Downloads.init(this)
        // DefaultDataSource wraps OkHttp: http(s) keeps the session
        // cookie jar, file/content URIs (downloads, proof queue) work too.
        // Device-first: /audio?video_id=… items resolve on-device
        // (ANDROID_VR/VISIONOS race, iPhone parity) and ExoPlayer
        // fetches the googlevideo URL directly with the winning
        // client's headers. Resolve failure falls back to the
        // server /audio proxy unchanged.
        val upstream = OkHttpDataSource.Factory(Api.client)
            .setUserAgent("THEMIS-Android/0.2")
        // SimpMusic pattern: googlevideo is fetched through a
        // dedicated clean OkHttp (no app session cookie jar, 30s
        // timeouts), never the API client. The server-proxy
        // fallback keeps Api.client so its session cookie reaches
        // /audio.
        val streamClient = okhttp3.OkHttpClient.Builder()
            .connectTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
            .readTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
            .build()
        val streamUpstream = OkHttpDataSource.Factory(streamClient)
        val resolvingFactory = DataSource.Factory {
            ResolvingDataSource(this@PlaybackService,
                upstream, streamUpstream)
        }
        val dataSourceFactory = DefaultDataSource.Factory(
            this, resolvingFactory)
        val player = ExoPlayer.Builder(this)
            .setRenderersFactory(ParityRenderersFactory(this))
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSourceFactory))
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .build(),
                /* handleAudioFocus = */ true,
            )
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
        // Visualizer FFT taps this session (parity12).
        ParityAudio.audioSessionId = player.audioSessionId

        player.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_READY) {
                    retries = 0
                    awaitingNetwork = false
                    // Diag must not keep showing a stale 2004 after
                    // playback recovered.
                    if (PlaybackDiag.lastExoError.isNotBlank()) {
                        PlaybackDiag.lastExoError = ""
                        PlaybackDiag.save(this@PlaybackService)
                    }
                }
                // Ready/ended flips the widget PLAYING/PAUSED truth
                // and re-saves queue+position for resume.
                if (state == Player.STATE_READY ||
                    state == Player.STATE_ENDED) {
                    NowPlayingWidget.publish(
                        this@PlaybackService, player,
                        playingOverride = if (state == Player.STATE_ENDED)
                            false else null)
                }
                Api.logProof("state=$state pos=${player.currentPosition} id=${player.currentMediaItem?.mediaId}")
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                NowPlayingWidget.publish(this@PlaybackService, player)
            }

            override fun onMediaMetadataChanged(
                metadata: androidx.media3.common.MediaMetadata,
            ) {
                // Late metadata (title/art) must reach the widget,
                // not just track transitions.
                NowPlayingWidget.publish(this@PlaybackService, player)
            }

            override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
                retries = 0
                NowPlayingWidget.publish(this@PlaybackService, player)
                // Opt-in full-screen lock art (default off): cover
                // becomes the lock wallpaper. No-op when off.
                LockscreenArt.applyIfEnabled(this@PlaybackService,
                    item?.mediaMetadata?.artworkUri?.toString(),
                    item?.mediaId)
                Api.logProof("transition reason=$reason id=${item?.mediaId} idx=${player.currentMediaItemIndex}")
                // Preload/resolve the next track while this one plays.
                val next = player.currentMediaItemIndex + 1
                if (next < player.mediaItemCount) {
                    player.getMediaItemAt(next).mediaId.takeIf { it.isNotBlank() }
                        ?.takeUnless { Downloads.isDownloaded(it) }
                        ?.let { Api.prepare(it) }
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                Api.logProof("error code=${error.errorCode} msg=${error.message}")
                // Network-class failure: if the bounded retries
                // below exhaust while still offline, connectivity
                // returning must resume this song by itself.
                if (error.errorCode in setOf(
                        PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                        PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
                        PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
                        PlaybackException.ERROR_CODE_IO_UNSPECIFIED)) {
                    awaitingNetwork = true
                }
                PlaybackDiag.lastExoError =
                    "ExoPlayer ${error.errorCode} ${error.errorCodeName}"
                PlaybackDiag.save(this@PlaybackService)
                // The HTTP refusal may be wrapped (2004
                // BAD_HTTP_STATUS with the response code in the
                // cause chain); walk the chain, not just .cause.
                var cause: Throwable? = error.cause
                while (cause != null &&
                    cause !is HttpDataSource.InvalidResponseCodeException) {
                    cause = cause.cause
                }
                if (cause is HttpDataSource.InvalidResponseCodeException &&
                    cause.responseCode == 401 &&
                    player.currentMediaItem?.localConfiguration?.uri
                        ?.host?.contains("googlevideo") != true
                ) {
                    // Session died mid-playback: stop and route to login.
                    player.pause()
                    Api.onUnauthorized()
                    return
                }
                // Refused stream URL (403/404/410): the cached
                // googlevideo URL is dead. Evict it and re-resolve
                // with the other client on the retry instead of
                // re-opening the same cached URL (the old retry
                // loop did that 3x). The probe in the resolver
                // should catch most of these before playback; this
                // covers URLs refused after the probe passed.
                if (cause is HttpDataSource.InvalidResponseCodeException &&
                    cause.responseCode in setOf(403, 404, 410) &&
                    retries < 3
                ) {
                    retries++
                    val videoId = player.currentMediaItem
                        ?.localConfiguration?.uri
                        ?.getQueryParameter("video_id")
                        ?: player.currentMediaItem?.mediaId
                    val evicted = videoId?.takeIf { it.isNotBlank() }
                        ?.let { OnDeviceResolver.evict(it, Api.quality) }
                    Api.logProof("refused HTTP ${cause.responseCode} " +
                        "evicted=$evicted id=$videoId retry=$retries")
                    val pos = player.currentPosition
                    handler.postDelayed({
                        if (session != null) {
                            player.seekTo(player.currentMediaItemIndex, pos)
                            player.prepare()
                            player.play()
                        }
                    }, 1000L * retries)
                    return
                }
                // Seek-into-stream failure (hook seek): fall back to 0
                // once so the song actually plays instead of dying at
                // a fake position.
                if (retries == 0 && player.currentPosition > 5_000) {
                    retries++
                    handler.postDelayed({
                        if (session != null) {
                            player.seekTo(player.currentMediaItemIndex, 0L)
                            player.prepare(); player.play()
                        }
                    }, 600L)
                    return
                }
                if (retries < 3) {
                    retries++
                    val pos = player.currentPosition
                    handler.postDelayed({
                        if (session != null) {
                            player.seekTo(player.currentMediaItemIndex, pos)
                            player.prepare()
                            player.play()
                        }
                    }, 3000L * retries)
                }
            }
        })

        val openApp = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java)
                .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        focusResume = AudioFocusResume(this, player).also { it.attach() }
        session = MediaSession.Builder(this, player)
            .setSessionActivity(openApp)
            // Authenticated 1280 artwork for lockscreen/full art:
            // the default loader fetches artworkUri with no session
            // cookie, so /artwork 401'd and the lockscreen was blank.
            .setBitmapLoader(ThemisBitmapLoader(this))
            .build()
        handler.postDelayed(proofTicker, 5000)
        val cm = getSystemService(ConnectivityManager::class.java)
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onLost(network: Network) { networkDown = true }
            override fun onUnavailable() { networkDown = true }
            override fun onAvailable(network: Network) {
                if (!networkDown) return
                networkDown = false
                handler.post {
                    // Failed downloads retry themselves on regain.
                    if (Downloads.records.value.any {
                            it.status == DownloadStatus.ERROR }) {
                        Downloads.retryFailed()
                    }
                    if (!awaitingNetwork) return@post
                    awaitingNetwork = false
                    retries = 0
                    if (player.mediaItemCount == 0) return@post
                    // Reload the held song at its position -- what
                    // Next/Previous was doing by hand. Play only if
                    // the listener still wants playback; a user
                    // pause (playWhenReady=false) just re-prepares.
                    val pos = player.currentPosition
                    player.seekTo(player.currentMediaItemIndex, pos)
                    player.prepare()
                    if (player.playWhenReady) player.play()
                    Api.logProof("network restored: resume idx=" +
                        "${player.currentMediaItemIndex} pos=$pos")
                }
            }
        }
        networkCallback = callback
        runCatching { cm?.registerDefaultNetworkCallback(callback) }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = session?.player
        // Paused + swiped away: service stops below, but the saved
        // queue/position lets the widget resume the last track.
        player?.let { NowPlayingWidget.publish(this, it) }
        if (player == null || !player.playWhenReady || player.mediaItemCount == 0) {
            stopSelf()
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        networkCallback?.let { cb ->
            runCatching {
                getSystemService(ConnectivityManager::class.java)
                    ?.unregisterNetworkCallback(cb)
            }
        }
        networkCallback = null
        focusResume?.detach()
        focusResume = null
        // Widget keeps the last track, paused.
        session?.player?.let { NowPlayingWidget.publish(this, it, playingOverride = false) }
        handler.removeCallbacksAndMessages(null)
        session?.run { player.release(); release() }
        session = null
        super.onDestroy()
    }
}


/** Rewrites THEMIS /audio requests to a device-resolved googlevideo
 *  URL (with client headers) when resolve succeeds; otherwise passes
 *  the original server-proxy request through untouched.
 *
 *  Song cache (0.5.11, PlayerCache): a chunk already on disk plays
 *  with NO resolve and NO network -- replay/offline/weak-net no
 *  longer re-downloads a song already heard. A chunk fetched from
 *  googlevideo is written to the cache under videoId+quality (never
 *  the signed URL, which expires). The server-proxy fallback
 *  bypasses the cache: it can serve a different rendition, and its
 *  bytes must never mix into a googlevideo cache entry. */
@UnstableApi
private class ResolvingDataSource(
    private val ctx: android.content.Context,
    private val upstreamFactory: DataSource.Factory,
    private val streamUpstreamFactory: DataSource.Factory,
) : DataSource {
    private var active: DataSource? = null
    private var pendingListener: TransferListener? = null

    override fun addTransferListener(transferListener: TransferListener) {
        pendingListener = transferListener
        active?.addTransferListener(transferListener)
    }

    private fun activate(source: DataSource): DataSource {
        pendingListener?.let { source.addTransferListener(it) }
        active = source
        return source
    }

    override fun open(dataSpec: DataSpec): Long {
        val uri = dataSpec.uri
        val videoId = uri.getQueryParameter("video_id")
        val isThemisAudio = uri.path?.endsWith("/audio") == true &&
            !videoId.isNullOrBlank()
        if (isThemisAudio && videoId != null) {
            // SimpMusic chunking: cap each open at 5 MiB so
            // ExoPlayer re-opens (and re-checks cache / re-resolves
            // from the URL cache) per chunk instead of one unbounded
            // googlevideo GET, which the CDN refuses/throttles
            // mid-stream (ExoPlayer 2004 after a passing probe).
            val chunk = PlayerCache.chunkLength(dataSpec)
            val cache = runCatching { PlayerCache.get(ctx) }.getOrNull()
            val key = PlayerCache.key(videoId, Api.quality)
            if (cache != null && PlayerCache.isChunkCached(
                    cache, key, dataSpec.position, chunk)) {
                PlaybackDiag.cacheHits++
                PlaybackDiag.cacheMb = cache.cacheSpace / (1024 * 1024)
                PlaybackDiag.save(ctx)
                Api.logProof("cache hit id=$videoId " +
                    "pos=${dataSpec.position} " +
                    "cacheBytes=${cache.cacheSpace}")
                val cached = activate(PlayerCache.dataSource(
                    cache, key,
                    DataSource.Factory { NoNetworkDataSource() }))
                return cached.open(dataSpec.buildUpon()
                    .setKey(key).setLength(chunk).build())
            }
            val resolved = runCatching {
                OnDeviceResolver.resolveBlocking(ctx, videoId, Api.quality)
            }.getOrNull()
            if (resolved != null) {
                val rewritten = dataSpec.buildUpon()
                    .setUri(Uri.parse(resolved.url))
                    .setHttpRequestHeaders(resolved.headers)
                    .setKey(key)
                    .setLength(chunk)
                    .build()
                if (cache == null) {
                    val direct = activate(
                        streamUpstreamFactory.createDataSource())
                    return direct.open(rewritten)
                }
                PlaybackDiag.cacheMisses++
                PlaybackDiag.cacheMb = cache.cacheSpace / (1024 * 1024)
                PlaybackDiag.save(ctx)
                val caching = activate(PlayerCache.dataSource(
                    cache, key, streamUpstreamFactory))
                val opened = caching.open(rewritten)
                // True total for final-chunk cache detection: from
                // Content-Range when present, else a short final
                // chunk proves EOF at position+opened.
                val total = PlayerCache.totalFromHeaders(
                    caching.responseHeaders)
                    ?: if (opened in 0 until chunk)
                        dataSpec.position + opened else null
                if (total != null) {
                    PlayerCache.rememberTotal(cache, key, total)
                }
                Api.logProof("cache miss id=$videoId " +
                    "pos=${dataSpec.position} " +
                    "cacheBytes=${cache.cacheSpace}")
                return opened
            }
            Api.logProof("resolve fallback to server proxy id=$videoId")
            // Server is last resort (0.5.15): if the proxy itself
            // refuses (bot-check 503 class -- the stuck spinner),
            // one honest on-device retry with the negative cache
            // cleared, instead of ExoPlayer retrying the dead
            // proxy. Only then surface the proxy error.
            try {
                val proxy = activate(upstreamFactory.createDataSource())
                return proxy.open(dataSpec)
            } catch (e: Exception) {
                PlaybackDiag.lastError =
                    "server proxy refused: ${e.message}".take(160)
                PlaybackDiag.save(ctx)
                Api.logProof("server proxy refused id=$videoId " +
                    "err=${e.message}; on-device retry")
                OnDeviceResolver.clearNegative(videoId, Api.quality)
                // Recovery re-resolve: 12 s budget, never a second
                // full chain (0.5.18 deadline parity).
                val retry = runCatching {
                    OnDeviceResolver.resolveBlocking(
                        ctx, videoId, Api.quality,
                        OnDeviceResolver.RECOVERY_BUDGET_MS)
                }.getOrNull() ?: throw e
                val rewritten = dataSpec.buildUpon()
                    .setUri(Uri.parse(retry.url))
                    .setHttpRequestHeaders(retry.headers)
                    .setLength(PlayerCache.chunkLength(dataSpec))
                    .build()
                val direct = activate(
                    streamUpstreamFactory.createDataSource())
                return direct.open(rewritten)
            }
        }
        val proxy = activate(upstreamFactory.createDataSource())
        return proxy.open(dataSpec)
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
        active?.read(buffer, offset, length) ?: -1

    override fun getUri(): Uri? = active?.uri

    override fun getResponseHeaders(): Map<String, List<String>> =
        active?.responseHeaders ?: emptyMap()

    override fun close() {
        active?.close()
        active = null
    }
}

/** Media3 BitmapLoader through Api's authenticated OkHttp client
 *  (session cookie jar), centre-cropped square at 1280 for the
 *  lockscreen / full-screen art. Cached by URI; launcher art is the
 *  fallback so the notification never renders icon-only. */
@UnstableApi
private class ThemisBitmapLoader(
    private val ctx: android.content.Context,
) : BitmapLoader {
    private val cache = object : android.util.LruCache<String, Bitmap>(8) {}

    override fun supportsMimeType(mimeType: String): Boolean = true

    override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> {
        val future = SettableFuture.create<Bitmap>()
        Thread {
            val bmp = runCatching {
                BitmapFactory.decodeByteArray(data, 0, data.size)
            }.getOrNull()
            if (bmp != null) future.set(square1280(bmp))
            else future.setException(
                IllegalArgumentException("undecodable artwork"))
        }.apply { isDaemon = true }.start()
        return future
    }

    override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> {
        val key = uri.toString()
        cache.get(key)?.let {
            return com.google.common.util.concurrent.Futures
                .immediateFuture(it)
        }
        val future = SettableFuture.create<Bitmap>()
        Thread {
            val bmp = runCatching {
                Api.client.newCall(Request.Builder().url(key).build())
                    .execute().use { resp ->
                        if (!resp.isSuccessful) null
                        else resp.body?.byteStream()?.use {
                            BitmapFactory.decodeStream(it)
                        }
                    }
            }.getOrNull()
            val out = bmp?.let { square1280(it) } ?: fallback()
            if (out != null) {
                cache.put(key, out)
                future.set(out)
            } else {
                future.setException(
                    IllegalStateException("artwork load failed"))
            }
        }.apply { isDaemon = true }.start()
        return future
    }

    private fun fallback(): Bitmap? = runCatching {
        BitmapFactory.decodeResource(ctx.resources, R.mipmap.ic_launcher)
            ?.let { square1280(it) }
    }.getOrNull()

    private fun square1280(src: Bitmap): Bitmap {
        val side = minOf(src.width, src.height).coerceAtLeast(1)
        val cropped = Bitmap.createBitmap(src,
            (src.width - side) / 2, (src.height - side) / 2, side, side)
        return if (side == 1280) cropped
            else Bitmap.createScaledBitmap(cropped, 1280, 1280, true)
    }
}
