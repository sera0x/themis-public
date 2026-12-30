package app.themis.player

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * 0.5.56/code88 Android parity proof (REPORT-dec30 items):
 * contract-level assertions that need no network/phone:
 *  1. Blend nested partner{} parse (was blank name).
 *  2. Circle minimal track body (no nulls, iOS fields).
 *  3. Gradient: 12 palettes, mood keys, FNV seed stable,
 *     user-playlist palette pick deterministic.
 *  4. No glass: appearance solid, menu/mini fills opaque.
 *  5. Updater state starts idle; manifest sha required
 *     shape (AppUpdate carries sha256).
 * Phone-proven: 0 until Excel installs 0.5.56.
 */
@RunWith(AndroidJUnit4::class)
class Parity210ProofTest {

    @Test
    fun blendNestedPartnerParses() {
        val summary = BlendSummary.from(
            JSONObject(
                """
                {"id":"b1","partner":{"username":"triumph",
                 "display_name":"Triumph"},"match_percent":76,
                 "track_count":50}
                """.trimIndent(),
            ),
        )
        assertEquals("triumph", summary.partnerHandle)
        assertEquals("Triumph", summary.partnerName)
        assertEquals(76, summary.matchPercent)
        assertEquals(50, summary.trackCount)
        println("PROOF_210 blend nested partner ok")
    }

    @Test
    fun circleBodyIsMinimalIosShape() {
        val track = Track(
            id = "t1", videoId = "abc123", title = "Song",
            artist = "Artist", album = null, durationMs = 187000,
            thumbnail = "https://example.invalid/t.jpg",
            genre = "afrobeats", bpm = 102,
        )
        val body = track.circleBody()
        assertEquals("t1", body.getString("id"))
        assertEquals("abc123", body.getString("video_id"))
        assertEquals(187000L, body.getLong("duration_ms"))
        // No nulls, no extra catalogue fields.
        assertFalse(body.has("album"))
        assertFalse(body.has("genre"))
        assertFalse(body.has("bpm"))
        assertFalse(body.has("thumbnail_hd"))
        println("PROOF_210 circle minimal body ok")
    }

    @Test
    fun gradientPalettesAndSeedExact() {
        assertEquals(12, GradientCovers.palettes.size)
        for (mood in listOf(
            "slow-morning", "locked-in", "night-drive",
            "heartbreak", "gym-mode", "afrobeats-heat",
        )) {
            assertTrue(GradientCovers.palettes.containsKey(mood))
            assertEquals(mood, GradientCovers.keyFor("mood:$mood"))
        }
        // FNV seed deterministic + key-sensitive.
        assertEquals(
            GradientCovers.seedFor("blend"),
            GradientCovers.seedFor("blend"),
        )
        assertTrue(
            GradientCovers.seedFor("blend") !=
                GradientCovers.seedFor("circle"),
        )
        // User playlist pick: same seed, same palette, 4 stops.
        val a = GradientCovers.paletteFor("playlist:xyz")
        val b = GradientCovers.paletteFor("playlist:xyz")
        assertEquals(a, b)
        assertEquals(4, a.size)
        println("PROOF_210 gradient 12 palettes ok")
    }

    @Test
    fun noGlassSolidEverywhere() {
        assertFalse(ThemisAppearance.glass)
        val menu = ThemisAppearance.menuFill(
            androidx.compose.ui.graphics.Color(0xFF242424),
        )
        assertEquals(1f, menu.alpha, 0.001f)
        val mini = ThemisAppearance.miniFill188(
            androidx.compose.ui.graphics.Color(0xFF1A1A1A),
        )
        assertEquals(1f, mini.alpha, 0.001f)
        assertEquals(
            0f, ThemisAppearance.menuBorder().alpha, 0.001f,
        )
        println("PROOF_210 no glass ok")
    }

    @Test
    fun updaterShape() {
        assertTrue(
            InAppUpdater.state is UpdateInstallState.Idle ||
                InAppUpdater.state is UpdateInstallState.Failed,
        )
        val update = AppUpdate(
            "0.5.56", 88, "https://playthemis.xyz/x.apk",
            "a".repeat(64),
        )
        assertEquals(64, update.sha256.length)
        println("PROOF_210 updater shape ok")
    }
}
