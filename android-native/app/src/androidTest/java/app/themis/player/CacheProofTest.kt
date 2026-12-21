package app.themis.player

import android.net.Uri
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.IOException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Song-cache proof (0.5.11): a played chunk is written once and
 * replayed from disk with an upstream that throws if touched --
 * the offline-replay claim, without needing a live resolve.
 * Also: key stability across signed URLs, quality separation,
 * final-chunk detection, and LRU eviction under the cap.
 */
@OptIn(UnstableApi::class)
class CacheProofTest {

    private class BytesDataSource(
        private val bytes: ByteArray,
    ) : DataSource {
        private var pos = 0L
        private var remaining = 0L
        override fun addTransferListener(
            transferListener: TransferListener,
        ) = Unit
        override fun open(dataSpec: DataSpec): Long {
            pos = dataSpec.position
            val available = (bytes.size - pos).coerceAtLeast(0L)
            remaining = if (dataSpec.length < 0L) available
                else minOf(dataSpec.length, available)
            return remaining
        }
        override fun read(
            buffer: ByteArray, offset: Int, length: Int,
        ): Int {
            if (remaining <= 0L) return -1
            val n = minOf(length.toLong(), remaining).toInt()
            System.arraycopy(bytes, pos.toInt(), buffer, offset, n)
            pos += n; remaining -= n
            return n
        }
        override fun getUri(): Uri? = null
        override fun getResponseHeaders():
            Map<String, List<String>> = emptyMap()
        override fun close() = Unit
    }

    private fun spec(position: Long, length: Long): DataSpec =
        DataSpec.Builder()
            .setUri(Uri.parse(
                "https://themis.dkit.name.ng/audio?video_id=proof"))
            .setPosition(position)
            .setLength(length)
            .build()

    private fun readAll(source: DataSource, spec: DataSpec): ByteArray {
        val opened = source.open(spec)
        val out = ByteArray(opened.toInt())
        var done = 0
        while (done < out.size) {
            val n = source.read(out, done, out.size - done)
            if (n == -1) break
            done += n
        }
        source.close()
        return out.copyOf(done)
    }

    @Test
    fun cacheHitServesWithoutNetwork() {
        val ctx = InstrumentationRegistry
            .getInstrumentation().targetContext
        val dir = File(ctx.cacheDir,
            "cache-proof-" + System.nanoTime())
        val cache = PlayerCache.create(dir, 10L * 1024 * 1024, ctx)
        try {
            val bytes = ByteArray(300_000) { (it % 251).toByte() }
            val key = PlayerCache.key("proofVideo1", "high")
            // Key truth: stable, no signed URL / token / expiry in it.
            assertEquals("themis-audio:proofVideo1:high", key)
            assertFalse(key.contains("expire"))
            assertFalse(key.contains("googlevideo"))
            assertFalse(PlayerCache.isChunkCached(
                cache, key, 0L, bytes.size.toLong()))

            // First play: upstream bytes are written to the cache.
            val first = PlayerCache.dataSource(
                cache, key, DataSource.Factory {
                    BytesDataSource(bytes)
                })
            assertArrayEquals(bytes,
                readAll(first, spec(0L, bytes.size.toLong())))
            assertTrue(PlayerCache.isChunkCached(
                cache, key, 0L, bytes.size.toLong()))
            // Quality separation: same song, other tier = miss.
            assertFalse(PlayerCache.isChunkCached(cache,
                PlayerCache.key("proofVideo1", "low"),
                0L, bytes.size.toLong()))

            // Replay: upstream throws if touched, bytes still play.
            val replay = PlayerCache.dataSource(
                cache, key, DataSource.Factory {
                    NoNetworkDataSource()
                })
            assertArrayEquals(bytes,
                readAll(replay, spec(0L, bytes.size.toLong())))

            // Seek into the cached song, also network-free.
            val seek = PlayerCache.dataSource(
                cache, key, DataSource.Factory {
                    NoNetworkDataSource()
                })
            assertArrayEquals(bytes.copyOfRange(100_000, 150_000),
                readAll(seek, spec(100_000L, 50_000L)))

            // Final chunk: remembered total makes a 5 MiB request
            // at the tail a hit, not a resolve.
            PlayerCache.rememberTotal(cache, key, bytes.size.toLong())
            assertTrue(PlayerCache.isChunkCached(cache, key,
                bytes.size - 10L, PlayerCache.CHUNK_BYTES))
            println("PROOF_CACHE hit_replay_seek_final ok " +
                "bytes=${cache.cacheSpace}")
        } finally {
            cache.release()
            dir.deleteRecursively()
        }
    }

    @Test
    fun lruEvictsOldestUnderCap() {
        val ctx = InstrumentationRegistry
            .getInstrumentation().targetContext
        val dir = File(ctx.cacheDir,
            "cache-proof-lru-" + System.nanoTime())
        // 300 KB cap, three 200 KB songs: oldest must go.
        val cache = PlayerCache.create(dir, 300_000L, ctx)
        try {
            val bytes = ByteArray(200_000) { (it % 241).toByte() }
            for (id in listOf("lruA", "lruB", "lruC")) {
                val key = PlayerCache.key(id, "high")
                val source = PlayerCache.dataSource(
                    cache, key, DataSource.Factory {
                        BytesDataSource(bytes)
                    })
                readAll(source, spec(0L, bytes.size.toLong()))
            }
            assertTrue("cacheSpace=${cache.cacheSpace}",
                cache.cacheSpace <= 400_000L)
            assertTrue(PlayerCache.isChunkCached(cache,
                PlayerCache.key("lruC", "high"),
                0L, bytes.size.toLong()))
            assertFalse(PlayerCache.isChunkCached(cache,
                PlayerCache.key("lruA", "high"),
                0L, bytes.size.toLong()))
            println("PROOF_CACHE lru ok bytes=${cache.cacheSpace}")
        } finally {
            cache.release()
            dir.deleteRecursively()
        }
    }

    @Test
    fun totalFromContentRange() {
        assertEquals(3_700_000L, PlayerCache.totalFromHeaders(
            mapOf("Content-Range" to
                listOf("bytes 0-5242879/3700000"))))
        assertEquals(null, PlayerCache.totalFromHeaders(emptyMap()))
        println("PROOF_CACHE content_range ok")
    }
}
