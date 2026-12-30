package app.themis.player

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Lane A Dec30 CORE proof: Circle/Blend existing-data
 * contract + queue reorder maths. No network/phone:
 * payloads are the iOS contract shapes (CircleView.swift /
 * BlendView.swift / API.swift on the native branch).
 * Phone-proven: 0 until Excel installs the integrator build.
 */
@RunWith(AndroidJUnit4::class)
class LaneACoreProofTest {

    private fun room(
        positionMs: Long = 60_000L,
        startedAtMs: Long = 1_000_000L,
        playing: Boolean = true,
    ) = CircleRoom(
        code = "K7M2X9", hostHandle = "excel", isHost = false,
        ended = false, track = null, queue = emptyList(),
        positionMs = positionMs, playing = playing,
        startedAtMs = startedAtMs, members = emptyList(),
        suggestions = emptyList(), likedByMe = false,
        queueIndex = 0,
    )

    @Test
    fun circleStartedAtParsesAndExtrapolates() {
        val parsed = CircleRoom.from(JSONObject(
            """{"code":"K7M2X9","host":"excel","members":[],
               "queue":[],"queue_index":2,"position_ms":60000,
               "started_at_ms":1000000,"playing":true,
               "suggestions":[],"ended":false}"""))
        assertEquals(1_000_000L, parsed.startedAtMs)
        assertEquals(2, parsed.queueIndex)
        // 4s after the stamp, host is at 64s -- even though
        // this phone received it just now. The old
        // receipt-stamp maths answered 60s (guest lagged by
        // the heartbeat and got seeked backwards).
        assertEquals(64_000L, circleExpectedMs(
            parsed, receivedAtMs = 1_004_000L,
            nowMs = 1_004_000L))
        println("PROOF_LANE_A circle started_at ok")
    }

    @Test
    fun circleExpectedPausedAndFallback() {
        // Paused: position is frozen wherever the stamp is.
        assertEquals(60_000L, circleExpectedMs(
            room(playing = false), 2_000_000L, 2_000_000L))
        // No stamp (old server): receipt fallback still works.
        assertEquals(63_000L, circleExpectedMs(
            room(startedAtMs = 0L), 1_000_000L, 1_003_000L))
        // Drift gate: 2.5s exactly = no seek, past = seek.
        assertNull(circleDriftSeekMs(
            room(), localPositionMs = 61_500L,
            receivedAtMs = 1_004_000L, nowMs = 1_004_000L))
        assertEquals(64_000L, circleDriftSeekMs(
            room(), localPositionMs = 61_499L,
            receivedAtMs = 1_004_000L, nowMs = 1_004_000L))
        println("PROOF_LANE_A circle drift ok")
    }

    @Test
    fun blendDetailSourceTagsParse() {
        val detail = BlendDetail.from(JSONObject(
            """{"id":"b1","partner":{"username":"triumph",
               "display_name":"Triumph"},"match_percent":76,
               "generated_for":"2026-12-30","tracks":[
               {"track":{"id":"t1","video_id":"v1",
                 "title":"A","artist":"X","duration_ms":200000},
                "source":"you"},
               {"track":{"id":"t2","video_id":"v2",
                 "title":"B","artist":"Y","duration_ms":200000},
                "source":"partner"},
               {"track":{"id":"t3","video_id":"v3",
                 "title":"C","artist":"Z","duration_ms":200000},
                "source":"both"}]}"""))
        assertEquals("Triumph", detail.summary.partnerName)
        assertEquals(76, detail.summary.matchPercent)
        // Detail has no track_count: honest row count.
        assertEquals(3, detail.summary.trackCount)
        assertEquals("2026-12-30", detail.updatedLabel)
        assertEquals(
            listOf(BlendTag.YOU, BlendTag.PARTNER, BlendTag.BOTH),
            detail.tracks.map { it.tag })
        assertEquals(2, detail.yourCount)
        assertEquals(2, detail.partnerCount)
        println("PROOF_LANE_A blend source tags ok")
    }

    @Test
    fun blendInviteUrlShapeParses() {
        // CollabInvite {code,url,name}: relative + old host.
        val rel = BlendSummary.from(JSONObject(
            """{"code":"abc123","url":"/b/abc123","name":null}"""))
        assertEquals("abc123", rel.code)
        assertEquals("https://playthemis.xyz/b/abc123",
            rel.inviteUrl)
        val old = BlendSummary.from(JSONObject(
            """{"code":"abc123",
               "url":"https://themis.dkit.name.ng/b/abc123"}"""))
        assertEquals("https://playthemis.xyz/b/abc123",
            old.inviteUrl)
        assertNull(blendInviteUrl(""))
        assertNull(blendInviteUrl(null))
        println("PROOF_LANE_A blend invite url ok")
    }

    @Test
    fun blendCodeNormalisation() {
        assertEquals("abc123", normalizeBlendCode(" abc123 "))
        assertEquals("abc123", normalizeBlendCode(
            "https://playthemis.xyz/b/abc123"))
        assertEquals("abc123", normalizeBlendCode(
            "Blend with me: https://playthemis.xyz/b/abc123?x=1"))
        assertEquals("abc123", normalizeBlendCode(
            "themis://blend?code=abc123&y=2"))
        println("PROOF_LANE_A blend code ok")
    }

    @Test
    fun sseParserStateEndedHeartbeat() {
        val parser = CircleSseParser()
        assertNull(parser.feed(": heartbeat"))
        assertNull(parser.feed("event: state"))
        assertNull(parser.feed("""data: {"code":"K7M2X9"}"""))
        val state = parser.feed("")
        assertEquals("state", state?.name)
        assertEquals("""{"code":"K7M2X9"}""", state?.data)
        // Blank lines with no data are not events.
        assertNull(parser.feed(""))
        assertNull(parser.feed("event: ended"))
        assertNull(parser.feed("data: {}"))
        assertEquals("ended", parser.feed("")?.name)
        // Multi-line data joins; default event is state.
        assertNull(parser.feed("data: {"))
        assertNull(parser.feed("data: }"))
        val joined = parser.feed("")
        assertEquals("state", joined?.name)
        assertEquals("{\n}", joined?.data)
        println("PROOF_LANE_A sse parser ok")
    }

    @Test
    fun queueDragFastCrossesManyRows() {
        // 56px rows, drag from index 2 down 200px in ONE
        // event: crosses half of row3 (28) then whole rows.
        val result = evaluateQueueDrag(
            dragIndex = 2, offsetY = 200f,
            firstMovableIndex = 1, queueSize = 10,
            heightAt = { 56f })
        assertEquals(
            listOf(2 to 3, 3 to 4, 4 to 5, 5 to 6),
            result.swaps)
        assertEquals(6, result.dragIndex)
        assertEquals(200f - 4 * 56f, result.residualOffsetY, 0.01f)
        println("PROOF_LANE_A queue fast drag ok")
    }

    @Test
    fun queueDragBoundsAndThreshold() {
        // Half-height exactly: no swap (must cross half).
        assertTrue(evaluateQueueDrag(
            2, 28f, 1, 10) { 56f }.swaps.isEmpty())
        assertEquals(1, evaluateQueueDrag(
            2, 29f, 1, 10) { 56f }.swaps.size)
        // Up-drag stops at first movable (after current).
        val up = evaluateQueueDrag(
            dragIndex = 3, offsetY = -500f,
            firstMovableIndex = 1, queueSize = 10,
            heightAt = { 56f })
        assertEquals(listOf(3 to 2, 2 to 1), up.swaps)
        assertEquals(1, up.dragIndex)
        // Down-drag stops at the last row.
        val down = evaluateQueueDrag(
            dragIndex = 8, offsetY = 500f,
            firstMovableIndex = 1, queueSize = 10,
            heightAt = { 56f })
        assertEquals(listOf(8 to 9), down.swaps)
        assertEquals(9, down.dragIndex)
        // Variable heights: tall neighbour needs more travel.
        val heights = mapOf(3 to 120f, 4 to 40f)
        val variable = evaluateQueueDrag(
            dragIndex = 2, offsetY = 100f,
            firstMovableIndex = 1, queueSize = 10,
            heightAt = { heights[it] ?: 56f })
        assertEquals(listOf(2 to 3), variable.swaps)
        assertEquals(-20f, variable.residualOffsetY, 0.01f)
        println("PROOF_LANE_A queue bounds ok")
    }

    @Test
    fun queueOccurrenceKeysUniqueForDuplicates() {
        val a = Track(id = "t1", videoId = "v1",
            title = "Song", artist = "X")
        val sameSongOtherInstance = Track(id = "t1",
            videoId = "v1", title = "Song", artist = "X")
        // Same instance twice + same song other instance:
        // three distinct keys, stable across a reorder that
        // keeps relative order of identical instances.
        val keys = queueOccurrenceKeys(
            listOf(a, a, sameSongOtherInstance))
        assertEquals(3, keys.toSet().size)
        val reordered = queueOccurrenceKeys(
            listOf(sameSongOtherInstance, a, a))
        assertEquals(keys[2], reordered[0])
        assertEquals(keys[0], reordered[1])
        assertEquals(keys[1], reordered[2])
        println("PROOF_LANE_A queue keys ok")
    }
}
