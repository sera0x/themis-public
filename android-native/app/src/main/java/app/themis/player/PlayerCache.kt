package app.themis.player

import android.content.Context
import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.StandaloneDatabaseProvider
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.ContentMetadataMutations
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import java.io.File
import java.io.IOException

/**
 * Played-song audio cache (Excel 2026-12-21: "Android version
 * doesn't cache?"). Android had NO audio cache at all: the only
 * cache was OnDeviceResolver's in-memory signed-URL map, so every
 * replay / seek-back / app restart re-resolved and re-downloaded
 * the whole song, and a replay while the server proxy was in its
 * 503 bot-wave failed outright. The 2026-12-18 SimpMusic compare
 * listed its CacheDataSource player cache as "later"; it never
 * landed. iPhone has StreamCache (500 MB, LRU, lookup before
 * resolve); this is the Android equivalent, built on Media3's
 * SimpleCache the way SimpMusic does (patterns only, no GPL code):
 *
 * - One process-wide SimpleCache in filesDir/stream-cache (iPhone:
 *   Application Support, not Caches; explicit Downloads stay in
 *   filesDir/downloads and are never evicted by this).
 * - 500 MB LeastRecentlyUsedCacheEvictor, same cap as iPhone
 *   StreamCache.maxBytes (~135 songs at itag 140).
 * - Cache key is videoId + quality tier, NEVER the signed
 *   googlevideo URL or the /audio session token: signed URLs
 *   expire (~6h) and tokens rotate, and a URL-keyed cache would
 *   miss on every replay after expiry. Quality is in the key so
 *   itag 140 / 250 / 139 bytes can never mix in one entry.
 * - Only device-resolved googlevideo bytes are written. The
 *   server-proxy fallback bypasses the cache entirely: the proxy
 *   can serve a different rendition (high file for low quality,
 *   a live duplicate, mp3), and mixing those bytes into a
 *   googlevideo entry at chunk offsets would corrupt the song.
 * - Requests stay capped at the existing 5 MiB chunk. A bounded
 *   request also stops CacheDataSource recording a truncated
 *   KEY_CONTENT_LENGTH at the chunk boundary; the true total is
 *   remembered from the googlevideo Content-Range instead.
 */
@OptIn(UnstableApi::class)
object PlayerCache {
    /** Same cap as iPhone StreamCache.maxBytes. */
    const val MAX_BYTES: Long = 500L * 1024 * 1024

    /** Existing SimpMusic chunk cap per open (PlaybackService). */
    const val CHUNK_BYTES: Long = 5L * 1024 * 1024

    @Volatile
    private var instance: SimpleCache? = null

    /**
     * The one SimpleCache for the process. Media3 allows a single
     * SimpleCache per directory; PlaybackService is created and
     * destroyed repeatedly, so the cache must outlive it and must
     * never be released/recreated while the process lives.
     */
    @Synchronized
    fun get(ctx: Context): SimpleCache =
        instance ?: create(
            File(ctx.applicationContext.filesDir, "stream-cache"),
            MAX_BYTES, ctx.applicationContext,
        ).also { instance = it }

    /** Visible for the emulator proof test (small cap, temp dir). */
    fun create(dir: File, maxBytes: Long, ctx: Context): SimpleCache {
        dir.mkdirs()
        return SimpleCache(
            dir,
            LeastRecentlyUsedCacheEvictor(maxBytes),
            StandaloneDatabaseProvider(ctx.applicationContext),
        )
    }

    /** Stable across signed-URL expiry and token rotation. */
    fun key(videoId: String, quality: String): String =
        "themis-audio:$videoId:$quality"

    /** Bytes on disk right now, for Settings diagnostics. */
    fun diskBytes(ctx: Context): Long = runCatching {
        File(ctx.applicationContext.filesDir, "stream-cache")
            .walkTopDown().filter { it.isFile }.sumOf { it.length() }
    }.getOrDefault(0L)

    /** The 5 MiB chunk cap, applied to every player open. */
    fun chunkLength(spec: DataSpec): Long =
        if (spec.length == C.LENGTH_UNSET.toLong()) CHUNK_BYTES
        else minOf(spec.length, CHUNK_BYTES)

    /**
     * True when this whole chunk is already on disk, so playback
     * needs no resolve and no network (offline replay, weak net).
     * The final chunk is shorter than 5 MiB, so the remembered
     * total length bounds what "whole chunk" means there.
     */
    fun isChunkCached(
        cache: Cache, key: String, position: Long, length: Long,
    ): Boolean {
        if (length <= 0L || position < 0L) return false
        val total = ContentMetadata.getContentLength(
            cache.getContentMetadata(key))
        if (total > 0L && position >= total) return false
        val need = if (total > 0L) minOf(length, total - position)
            else length
        return need > 0L && cache.isCached(key, position, need)
    }

    /** Remember the true file length (final-chunk detection). */
    fun rememberTotal(cache: Cache, key: String, total: Long) {
        if (total <= 0L) return
        runCatching {
            cache.applyContentMetadataMutations(
                key,
                ContentMetadataMutations.setContentLength(
                    ContentMetadataMutations(), total),
            )
        }
    }

    /** Total from a googlevideo "Content-Range: bytes a-b/total". */
    fun totalFromHeaders(
        headers: Map<String, List<String>>,
    ): Long? {
        val range = headers.entries.firstOrNull {
            it.key.equals("Content-Range", ignoreCase = true)
        }?.value?.firstOrNull() ?: return null
        return range.substringAfterLast('/', "")
            .toLongOrNull()?.takeIf { it > 0L }
    }

    fun dataSource(
        cache: Cache, key: String, upstream: DataSource.Factory,
    ): CacheDataSource = CacheDataSource.Factory()
        .setCache(cache)
        .setUpstreamDataSourceFactory(upstream)
        .setCacheKeyFactory { key }
        // SimpMusic pattern: a cache error must never kill a song
        // that the network could still play.
        .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        .createDataSource()
}

/**
 * Upstream for a chunk already proven fully cached: it must never
 * be opened. If LRU eviction removed the spans between the check
 * and the read, failing here lets the player's bounded retry
 * re-open, miss the cache check, and resolve normally instead of
 * silently hitting the network under a cache-hit claim.
 */
@OptIn(UnstableApi::class)
class NoNetworkDataSource : DataSource {
    override fun addTransferListener(
        transferListener: TransferListener,
    ) = Unit

    override fun open(dataSpec: DataSpec): Long =
        throw IOException("song cache evicted mid-open")

    override fun read(
        buffer: ByteArray, offset: Int, length: Int,
    ): Int = throw IOException("song cache evicted mid-open")

    override fun getUri(): Uri? = null

    override fun getResponseHeaders(): Map<String, List<String>> =
        emptyMap()

    override fun close() = Unit
}
