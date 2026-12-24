package app.themis.player

import androidx.media3.common.Player
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * 0.5.21 parity proof (Excel Dec 24): deterministic verdicts
 * for the three intermittent classes plus force-close resume.
 * No network verdict: cold/end/anim/resume behaviour on the
 * phone is read from the diag anim/cold/end/resume counters.
 */
@RunWith(AndroidJUnit4::class)
class Parity021ProofTest {

    @Test
    fun coldSingleDeadline() {
        val g = ColdStartGuard()
        assertTrue(g.beginCold("a", 0L))
        assertFalse(g.beginCold("a", 1_000L))
        assertEquals(35_000L, g.deadlineAtMs())
        assertEquals(ColdAction.NONE,
            g.action(21_999L, stillCold = true))
        assertEquals(ColdAction.RECOVER,
            g.action(22_000L, stillCold = true))
        // Recovery fires once, inside the same deadline.
        assertEquals(ColdAction.NONE,
            g.action(30_000L, stillCold = true))
        assertEquals(ColdAction.EXPIRE,
            g.action(35_000L, stillCold = true))
        assertEquals(ColdAction.NONE,
            g.action(40_000L, stillCold = true))
        // A tick jumping past both expires, never recovers late.
        val g2 = ColdStartGuard()
        g2.beginCold("b", 0L)
        assertEquals(ColdAction.EXPIRE,
            g2.action(90_000L, stillCold = true))
        // Not cold any more: no verdicts.
        val g3 = ColdStartGuard()
        g3.beginCold("c", 0L)
        assertEquals(ColdAction.NONE,
            g3.action(40_000L, stillCold = false))
        assertEquals(12_000L, g3.finishCold(12_000L))
        println("PROOF_021_COLD_DEADLINE ok")
    }

    @Test
    fun coldClaimStaysFreshWhileLoading() {
        val g = ColdStartGuard()
        // Other audio already sounding at tap: deliberate
        // takeover, claim fresh for the whole load, no yield.
        g.claim("a", 0L, explicit = true, musicActive = true)
        g.beginCold("a", 0L)
        assertTrue(g.claimFresh(34_000L, "a", loadInFlight = true))
        assertFalse(g.yieldAllowed(34_000L, "a",
            loadInFlight = true, musicActiveNow = true))
        // Load done: claim no longer blocks yielding.
        assertTrue(g.yieldAllowed(34_000L, "a",
            loadInFlight = false, musicActiveNow = true))
        // Audio that STARTED after the tap always wins.
        val g2 = ColdStartGuard()
        g2.claim("a", 0L, explicit = true, musicActive = false)
        g2.beginCold("a", 0L)
        assertTrue(g2.yieldAllowed(5_000L, "a",
            loadInFlight = true, musicActiveNow = true))
        // Auto-advance claim never blocks yielding.
        val g3 = ColdStartGuard()
        g3.claim("a", 0L, explicit = false, musicActive = true)
        g3.beginCold("a", 0L)
        assertTrue(g3.yieldAllowed(5_000L, "a",
            loadInFlight = true, musicActiveNow = true))
        // User pause kills the claim.
        g.userPaused()
        assertFalse(g.claimFresh(5_000L, "a", loadInFlight = true))
        // Explicit claim handoff: consumed once, fresh only.
        ExplicitClaimState.register("x", true, 1_000L)
        assertTrue(ExplicitClaimState.consume("x", 2_000L))
        assertFalse(ExplicitClaimState.consume("x", 2_000L))
        ExplicitClaimState.register("y", false, 0L)
        assertFalse(ExplicitClaimState.consume("y", 20_000L))
        println("PROOF_021_COLD_CLAIM ok")
    }

    @Test
    fun resolverGenerationCancelsLosers() {
        val gen1 = OnDeviceResolver.beginGeneration("vid", "high")
        assertTrue(OnDeviceResolver.isCurrentGeneration(
            "vid", "high", gen1))
        OnDeviceResolver.cancelResolve("vid", "high")
        assertFalse(OnDeviceResolver.isCurrentGeneration(
            "vid", "high", gen1))
        val gen2 = OnDeviceResolver.beginGeneration("vid", "high")
        assertTrue(OnDeviceResolver.isCurrentGeneration(
            "vid", "high", gen2))
        // Cold deadline binds only the cold track.
        OnDeviceResolver.setColdDeadline("vid",
            System.currentTimeMillis() + 35_000L)
        assertTrue(OnDeviceResolver.coldRemainingMs("vid") > 0)
        assertEquals(-1L,
            OnDeviceResolver.coldRemainingMs("other"))
        OnDeviceResolver.clearColdDeadline("vid")
        assertEquals(-1L, OnDeviceResolver.coldRemainingMs("vid"))
        println("PROOF_021_GENERATION ok")
    }

    @Test
    fun endWatchdogFrozenAndEnded() {
        // Mirrored Media3 constants stay honest.
        assertEquals(Player.STATE_BUFFERING,
            EndPolicy.STATE_BUFFERING)
        assertEquals(Player.STATE_READY, EndPolicy.STATE_READY)
        assertEquals(Player.STATE_ENDED, EndPolicy.STATE_ENDED)
        assertEquals(Player.REPEAT_MODE_ONE,
            EndPolicy.REPEAT_ONE)

        fun frozen(w: EndWatchdog, now: Long,
                   repeat: Int = EndPolicy.REPEAT_OFF,
                   hasNext: Boolean = true,
                   count: Int = 5,
                   state: Int = EndPolicy.STATE_BUFFERING,
                   playing: Boolean = false,
                   pos: Long = 200_000L,
                   cat: Long = 201_000L,
                   stream: Long = 201_000L) = w.evaluate(
            now, "a", 1, count, pos, cat, stream, playing,
            playWhenReady = true, state = state,
            repeatMode = repeat, hasNext = hasNext)

        // 3:20/3:21 class: equal stream, rate dropped, frozen
        // 3 s at the end with intent on -> advance once.
        val w = EndWatchdog()
        assertEquals(EndAction.NONE, frozen(w, 0L))
        assertEquals(EndAction.NONE, frozen(w, 2_999L))
        assertEquals(EndAction.NEXT, frozen(w, 3_000L))
        assertEquals(EndAction.NONE, frozen(w, 9_000L))
        // Refill append (count change) clears the guard.
        assertEquals(EndAction.NONE, frozen(w, 10_000L, count = 6))
        assertEquals(EndAction.NEXT, frozen(w, 13_000L, count = 6))
        // Repeat-one restarts, repeat-all wraps, no-next pauses.
        val w1 = EndWatchdog()
        frozen(w1, 0L, repeat = EndPolicy.REPEAT_ONE)
        assertEquals(EndAction.RESTART,
            frozen(w1, 3_000L, repeat = EndPolicy.REPEAT_ONE))
        val w2 = EndWatchdog()
        frozen(w2, 0L, repeat = EndPolicy.REPEAT_ALL,
            hasNext = false)
        assertEquals(EndAction.WRAP,
            frozen(w2, 3_000L, repeat = EndPolicy.REPEAT_ALL,
                hasNext = false))
        val w3 = EndWatchdog()
        frozen(w3, 0L, hasNext = false)
        assertEquals(EndAction.PAUSE,
            frozen(w3, 3_000L, hasNext = false))
        // Still playing near the end: no frozen verdict.
        val w4 = EndWatchdog()
        assertEquals(EndAction.NONE, frozen(w4, 0L, playing = true))
        assertEquals(EndAction.NONE,
            frozen(w4, 5_000L, playing = true))
        // Position moving = not frozen.
        val w5 = EndWatchdog()
        frozen(w5, 0L, pos = 198_000L)
        assertEquals(EndAction.NONE, frozen(w5, 3_000L,
            pos = 200_000L))
        // STATE_ENDED with appended next advances immediately,
        // once; finished queue does nothing.
        val w6 = EndWatchdog()
        assertEquals(EndAction.NEXT, frozen(w6, 0L,
            state = EndPolicy.STATE_ENDED))
        assertEquals(EndAction.NONE, frozen(w6, 1_000L,
            state = EndPolicy.STATE_ENDED))
        val w7 = EndWatchdog()
        assertEquals(EndAction.NONE, frozen(w7, 0L,
            state = EndPolicy.STATE_ENDED, hasNext = false))
        // Catalogue cap while playing past a long stream tail.
        val w8 = EndWatchdog()
        assertEquals(EndAction.NEXT, frozen(w8, 0L,
            playing = true, pos = 200_900L, cat = 201_000L,
            stream = 260_000L))
        println("PROOF_021_END ok")
    }

    @Test
    fun motionArtPolicyNoDowngrade() {
        // Release key: same album tracks share, token-free.
        assertEquals(
            MotionArtPolicy.key("Asake", "Lungu Boy", "MMS"),
            MotionArtPolicy.key(" asake ", "lungu boy", "mms"))
        assertEquals(MotionArtPolicy.Failure.DEFINITIVE,
            MotionArtPolicy.classify(404))
        assertEquals(MotionArtPolicy.Failure.TRANSIENT,
            MotionArtPolicy.classify(202))
        assertEquals(MotionArtPolicy.Failure.TRANSIENT,
            MotionArtPolicy.classify(401))
        assertEquals(MotionArtPolicy.Failure.TRANSIENT,
            MotionArtPolicy.classify(null))
        // Transient retries, definitive does not, ready recovers.
        assertTrue(MotionArtPolicy.shouldRetry(1,
            MotionArtPolicy.Failure.TRANSIENT, wasReady = false))
        assertFalse(MotionArtPolicy.shouldRetry(3,
            MotionArtPolicy.Failure.TRANSIENT, wasReady = false))
        assertFalse(MotionArtPolicy.shouldRetry(1,
            MotionArtPolicy.Failure.DEFINITIVE, wasReady = false))
        assertTrue(MotionArtPolicy.shouldRetry(1,
            MotionArtPolicy.Failure.DEFINITIVE, wasReady = true))
        // Memory: known art is never reclassified as no-art;
        // no-art expires.
        val m = MotionArtMemory()
        m.markNoArt("k", 0L)
        assertTrue(m.isNoArt("k", 1_000L))
        assertFalse(m.isNoArt("k",
            MotionArtPolicy.NO_ART_TTL_MS + 1))
        m.markReady("k")
        m.markNoArt("k", 0L)
        assertTrue(m.isKnown("k"))
        assertFalse(m.isNoArt("k", 1_000L))
        println("PROOF_021_ANIM ok")
    }

    @Test
    fun resumeSeekPolicy() {
        // Saved position kept; neighbour step and finished
        // track restart; landing tolerance + re-seek bounds.
        assertEquals(120_000L,
            ResumePolicy.targetPos(120_000L, 201_000L, 0))
        assertEquals(0L,
            ResumePolicy.targetPos(120_000L, 201_000L, 1))
        assertEquals(0L,
            ResumePolicy.targetPos(200_000L, 201_000L, 0))
        assertTrue(ResumePolicy.seekLanded(119_000L, 120_000L))
        assertFalse(ResumePolicy.seekLanded(0L, 120_000L))
        assertTrue(ResumePolicy.shouldReseek(0L, 120_000L, 1))
        assertFalse(ResumePolicy.shouldReseek(0L, 120_000L, 2))
        // Restore at 0 must not overwrite the saved position.
        assertTrue(ResumePolicy.protectsSavedPos(120_000L, 0L))
        assertFalse(ResumePolicy.protectsSavedPos(120_000L,
            119_000L))
        assertFalse(ResumePolicy.protectsSavedPos(null, 0L))
        // Pending registration: tiny positions need no seek.
        assertEquals(null,
            ResumeSeekState.register("a", 1_000L, true, 0L))
        val pending = ResumeSeekState.register(
            "a", 120_000L, true, 0L)
        assertTrue(pending != null)
        ResumeSeekState.clear("a")
        assertEquals(null, ResumeSeekState.pending)
        println("PROOF_021_RESUME ok")
    }

    @Test
    fun diagLineCarriesParityCounters() {
        val line = PlaybackDiag.line()
        assertTrue(line.contains("anim ready/cache/fetched"))
        assertTrue(line.contains("cold "))
        assertTrue(line.contains("claim-age"))
        assertTrue(line.contains("end watchdog/ended/repeat"))
        assertTrue(line.contains("resume saved"))
        println("PROOF_021_DIAG ok")
    }
}
