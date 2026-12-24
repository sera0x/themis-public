package app.themis.player

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * 0.5.18 parity proof (Excel 2026-12-24): deterministic asserts
 * only -- total resolve deadline 20 s / recovery 12 s, anonymous
 * tier order unchanged (signed WEB_REMIX is refused-only, never
 * in the anonymous chain), SAPISIDHASH family shape. No network
 * verdict: the datacenter emulator is LOGIN_REQUIRED regardless
 * and has no signed-in session, so the signed tier itself is a
 * phone test (diag signed a/w/r + ciphered counters).
 */
@RunWith(AndroidJUnit4::class)
class Resolver018ProofTest {
    @Test
    fun budgetsTierOrderAndSapisidShape() {
        assertEquals(20_000L, OnDeviceResolver.RESOLVE_BUDGET_MS)
        assertEquals(12_000L, OnDeviceResolver.RECOVERY_BUDGET_MS)
        assertEquals(
            listOf("VISIONOS", "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
                "ANDROID_VR"),
            OnDeviceResolver.tierOrder.map { it.tag })
        val auth = OnDeviceResolver.sapisidAuth(
            mapOf("SAPISID" to "test-sapisid",
                "__Secure-3PAPISID" to "test-3p"), 1_700_000_000L)
        println("PROOF_018_RESOLVER auth=$auth")
        assertTrue(auth!!.startsWith("SAPISIDHASH 1700000000_"))
        assertTrue(auth.contains(" SAPISID3PHASH 1700000000_"))
        // 40 hex chars of SHA-1 after the timestamp underscore.
        val hex = auth.substringAfter("_").substringBefore(" ")
        assertEquals(40, hex.length)
        assertTrue(hex.all { it in "0123456789abcdef" })
        assertNull(OnDeviceResolver.sapisidAuth(emptyMap(), 1L))
        println("PROOF_018_RESOLVER budgets_tiers_hash ok")
        println("PROOF_018_RESOLVER_DONE")
    }
}
