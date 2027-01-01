package app.themis.player

import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

/** Win4 boot dedupe: concurrent identical GETs share one call. */
class BootDedupeTest {

    @Test
    fun concurrentSameKeyRunsOnce() = runBlocking {
        val dedupe = InflightDedupe<Int>()
        val calls = AtomicInteger(0)
        val a = async {
            dedupe.run("social/unread") {
                calls.incrementAndGet(); delay(50); 7
            }
        }
        val b = async {
            dedupe.run("social/unread") {
                calls.incrementAndGet(); delay(50); 9
            }
        }
        assertEquals(7, a.await())
        assertEquals(7, b.await())
        assertEquals(1, calls.get())
    }

    @Test
    fun differentKeysRunSeparately() = runBlocking {
        val dedupe = InflightDedupe<Int>()
        val calls = AtomicInteger(0)
        val a = async {
            dedupe.run("a") { calls.incrementAndGet(); delay(20); 1 }
        }
        val b = async {
            dedupe.run("b") { calls.incrementAndGet(); delay(20); 2 }
        }
        assertEquals(1, a.await())
        assertEquals(2, b.await())
        assertEquals(2, calls.get())
    }

    @Test
    fun failureClearsEntrySoNextCallRetries() = runBlocking {
        val dedupe = InflightDedupe<Int>()
        val calls = AtomicInteger(0)
        val first = runCatching {
            dedupe.run("me") {
                calls.incrementAndGet()
                throw IllegalStateException("offline")
            }
        }
        assertTrue(first.isFailure)
        val second = dedupe.run("me") {
            calls.incrementAndGet(); 3
        }
        assertEquals(3, second)
        assertEquals(2, calls.get())
    }

    @Test
    fun completedEntryDoesNotServeStale() = runBlocking {
        val dedupe = InflightDedupe<Int>()
        val calls = AtomicInteger(0)
        assertEquals(1, dedupe.run("charts/home") {
            calls.incrementAndGet()
        })
        assertEquals(2, dedupe.run("charts/home") {
            calls.incrementAndGet()
        })
    }
}
