package app.themis.player

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * 0.5.15 resolver proof (Excel 2026-12-22): deterministic tier
 * order + near-end probe offset asserts (no network verdict --
 * the datacenter emulator gets LOGIN_REQUIRED regardless, so a
 * live resolve here proves nothing about Excel's phone), plus a
 * report-only live resolve attempt whose diag line is logged.
 * (0.5.18 added a signed WEB_REMIX refused tier; BotGuard
 * PoToken/decipherer are still absent -- see Resolver018ProofTest.)
 */
@RunWith(AndroidJUnit4::class)
class Resolver015ProofTest {
    @Test
    fun tierOrderAndNearEndProbe() {
        val tags = OnDeviceResolver.tierOrder.map { it.tag }
        println("PROOF_015_RESOLVER tiers=$tags")
        assertEquals(
            listOf("VISIONOS", "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
                "ANDROID_VR"), tags)
        // Near-end: 1 KB probe starts 8 KB before stream end.
        assertEquals(3_000_000L - 8_192L,
            OnDeviceResolver.probeOffset(3_000_000L))
        assertTrue("probe must be past the middle",
            OnDeviceResolver.probeOffset(3_000_000L) > 1_500_000L)
        assertEquals(0L, OnDeviceResolver.probeOffset(8_192L))
        assertEquals(0L, OnDeviceResolver.probeOffset(0L))
        println("PROOF_015_RESOLVER order_probe ok")

        // Report-only live attempt (datacenter class expected):
        // logs which tier answered/refused, never asserts success.
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        OnDeviceResolver.init(ctx)
        val r = runCatching {
            OnDeviceResolver.resolveBlocking(ctx, "aqz-KE-bpKQ", "high")
        }.getOrNull()
        println("PROOF_015_RESOLVER live client=${r?.client} " +
            "itag=${r?.itag} diag=${PlaybackDiag.line()}")
        println("PROOF_015_RESOLVER_DONE")
    }
}
