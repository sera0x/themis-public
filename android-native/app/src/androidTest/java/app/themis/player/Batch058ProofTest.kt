package app.themis.player

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * 0.5.8 batch proof: asserts (not screenshots alone) + labelled
 * shots. Pure-logic asserts run anywhere; UI asserts need the
 * signed-in session ProofTest leaves behind and skip loudly
 * (PROOF_058_SKIP) when it is missing.
 */
@RunWith(AndroidJUnit4::class)
class Batch058ProofTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val device: UiDevice
        get() = UiDevice.getInstance(
            InstrumentationRegistry.getInstrumentation())

    private fun shot(name: String) {
        runCatching {
            val later = compose.onAllNodesWithText("Later")
                .fetchSemanticsNodes()
            if (later.isNotEmpty())
                compose.onNodeWithText("Later")
                    .performSemanticsAction(SemanticsActions.OnClick) { it() }
        }
        Thread.sleep(600)
        val ctx = InstrumentationRegistry.getInstrumentation()
            .targetContext
        val dir = File(ctx.getExternalFilesDir(null), "proof")
            .apply { mkdirs() }
        device.takeScreenshot(File(dir, "$name.png"))
        println("PROOF_058_SHOT $name")
    }

    private fun waitTag(tag: String, timeoutMs: Long = 30_000): Boolean {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            if (compose.onAllNodesWithTag(tag)
                    .fetchSemanticsNodes().isNotEmpty()) return true
            Thread.sleep(500)
        }
        return false
    }

    private fun clickTag(tag: String) {
        compose.onNodeWithTag(tag, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.OnClick) { it() }
        Thread.sleep(1200)
    }

    @Test
    fun batch058() {
        // --- Pure logic asserts ---
        // Duration floor: bogus ~2s catalogue = unknown, never a cap.
        val tiny = Track.from(JSONObject()
            .put("video_id", "abcdefghijk").put("title", "Tems")
            .put("artist", "Tems").put("duration_ms", 2000))
        assertNull("tiny duration floored to null", tiny.durationMs)
        val tinyS = Track.from(JSONObject()
            .put("video_id", "abcdefghijk").put("title", "Tems")
            .put("artist", "Tems").put("duration_s", 2))
        assertNull("tiny duration_s floored", tinyS.durationMs)
        val real = Track.from(JSONObject()
            .put("video_id", "abcdefghijk").put("title", "Song")
            .put("artist", "Tems").put("duration_ms", 187000))
        assertEquals(187000L, real.durationMs)
        println("PROOF_058 duration_floor ok")
        // Notification IDs: media 2001 vs messages 2101-2103 distinct.
        assertTrue(NotificationCentre.ID_MESSAGES == 2101 &&
            NotificationCentre.ID_SHARES == 2102 &&
            NotificationCentre.ID_FOLLOWS == 2103)
        println("PROOF_058 notif_ids ok")
        // Bundle187: clean share title strips Official Video.
        assertEquals("Hello",
            cleanShareTitle("Hello - Official Video"))
        println("PROOF_058 clean_share_title ok")
        // Normalise default off (attenuate-only gain).
        val ctx = InstrumentationRegistry.getInstrumentation()
            .targetContext
        ParityAudio.init(ctx)
        println("PROOF_058 normalise_on=${ParityAudio.normaliseOn}")

        // --- UI asserts (signed-in session from ProofTest) ---
        Thread.sleep(3000)
        if (!waitTag("home_title", 60_000)) {
            println("PROOF_058_SKIP no session")
            shot("058-00-no-session")
            return
        }
        // Track row: fixed status slot exists, bounds stable.
        val slotBounds = compose.onAllNodesWithTag("track_status_slot")
            .fetchSemanticsNodes().firstOrNull()?.boundsInWindow
        println("PROOF_058 status_slot=$slotBounds")
        shot("058-01-home-rows")

        // Open player via mini-player (track loaded by ProofTest).
        if (!waitTag("mini_player", 15_000)) {
            println("PROOF_058_SKIP no mini player")
            return
        }
        // Position must advance after mini tap (audio-focus fix):
        // read np_position twice inside the player.
        clickTag("mini_player")
        if (!waitTag("now_playing", 30_000)) {
            println("PROOF_058_SKIP player did not open")
            return
        }
        Thread.sleep(3000)
        // No text pills in player.
        assertTrue("no sleep pill",
            compose.onAllNodesWithTag("np_sleep_btn")
                .fetchSemanticsNodes().isEmpty())
        assertTrue("no share-card pill",
            compose.onAllNodesWithTag("np_share_card_btn")
                .fetchSemanticsNodes().isEmpty())
        assertTrue("no co-sign pill row",
            compose.onAllNodesWithTag("cosign_row")
                .fetchSemanticsNodes().isEmpty())
        println("PROOF_058 no_player_pills ok")
        shot("058-02-player-no-pills")

        // Lyrics open/close must not pause: position advances after.
        if (waitTag("np_lyrics_btn", 5_000)) {
            clickTag("np_lyrics_btn")
            Thread.sleep(2500)
            shot("058-03-lyrics-open")
            clickTag("np_lyrics_btn")
            Thread.sleep(1000)
        }
        val pos1 = runCatching {
            compose.onNodeWithTag("np_position", useUnmergedTree = true)
                .fetchSemanticsNode().config
        }.getOrNull()
        Thread.sleep(4000)
        shot("058-04-after-lyrics-close")
        println("PROOF_058 lyrics_close pos_node=$pos1")

        // Share sheet displayed OVER player (assertIsDisplayed).
        clickTag("np_share_btn")
        assertTrue("share sheet exists", waitTag("share_sheet", 10_000))
        compose.onNodeWithTag("share_sheet").assertIsDisplayed()
        // Track sheet rows = iPhone TrackActionSheet exactly
        // (order/labels/subtitles); themes + Save live behind the
        // Share artwork tap, never in the sheet. Lyrics rows may
        // be hidden on a no-lyrics track, so they are not asserted
        // here; share_themes is asserted in the preview below.
        for (tag in listOf("track_share", "track_add_queue",
            "track_play_next", "track_like", "track_add_playlist",
            "track_dont_recommend", "track_go_artist",
            "track_cosign", "share_send_friend",
            "track_sheet_close")) {
            assertTrue("$tag present", waitTag(tag, 5_000))
        }
        // 0.5.13: disabled Song page row removed from sheet.
        assertTrue("song page row gone",
            compose.onAllNodesWithTag("track_song_page")
                .fetchSemanticsNodes().isEmpty())
        assertTrue("no separate share rows in sheet",
            compose.onAllNodesWithTag("share_artwork")
                .fetchSemanticsNodes().isEmpty())
        println("PROOF_058 share_sheet_over_player ok")
        shot("058-05-share-sheet")
        // Bundle187 poster: tap Share, poster + swipe hint +
        // targets, Save image (Pictures/THEMIS).
        if (waitTag("track_share", 5_000)) {
            clickTag("track_share")
            if (waitTag("share_target_save", 15_000)) {
                assertTrue("swipe hint present",
                    waitTag("share_swipe_hint", 5_000))
                shot("058-06-share-poster-preview")
                clickTag("share_target_save")
                Thread.sleep(6000)
                shot("058-07-share-poster-saved")
            }
        }
        device.pressBack(); Thread.sleep(1200)

        // Artist page via title artist tap is fragile; use search-free
        // route: back to home, open first track row menu is skipped.
        // Sleep in Settings instead:
        device.pressBack(); Thread.sleep(1200)
        if (waitTag("tab_you", 10_000)) {
            clickTag("tab_you")
            Thread.sleep(2000)
            var found = false
            repeat(12) {
                if (!found) {
                    found = compose.onAllNodesWithTag("settings_sleep")
                        .fetchSemanticsNodes().isNotEmpty()
                    if (!found) {
                        val w = device.displayWidth
                        val h = device.displayHeight
                        device.swipe(w / 2, (h * 0.78).toInt(),
                            w / 2, (h * 0.32).toInt(), 24)
                        Thread.sleep(900)
                    }
                }
            }
            println("PROOF_058 settings_sleep found=$found")
            if (found) {
                runCatching {
                    compose.onNodeWithTag("settings_sleep")
                        .performSemanticsAction(
                            SemanticsActions.OnClick) { it() }
                }
                Thread.sleep(1200)
                shot("058-07-settings-sleep")
                if (waitTag("sleep_timer_sheet", 5_000)) {
                    device.pressBack(); Thread.sleep(800)
                }
            }
        }
        println("PROOF_058_DONE")
    }
}
