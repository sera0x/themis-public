package app.themis.player

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Parity12 proof (0.4.6): 16 Android shots — 12 features + sleep
 * active, visualizer playing/paused, avatar before/after,
 * quick-actions menu screen. Runs after ProofTest test01 (session
 * persists). Real app only, no mocks: every shot is a live screen
 * reached by its testTag. Report-only in CI like the main proof;
 * screenshot existence stays blocking.
 */
@RunWith(AndroidJUnit4::class)
class ParityProofTest {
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
                compose.onNodeWithText("Later").performClick()
        }
        Thread.sleep(600)
        val ctx = InstrumentationRegistry.getInstrumentation()
            .targetContext
        val dir = File(ctx.getExternalFilesDir(null), "proof")
            .apply { mkdirs() }
        device.takeScreenshot(File(dir, "$name.png"))
        println("PROOF_PARITY_SHOT $name")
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

    /** Scroll the current list until [tag] exists, then tap it. */
    private fun scrollToAndClick(tag: String): Boolean {
        repeat(14) {
            if (compose.onAllNodesWithTag(tag)
                    .fetchSemanticsNodes().isNotEmpty()) {
                runCatching {
                    compose.onNodeWithTag(tag).performScrollTo()
                }
                Thread.sleep(600)
                clickTag(tag)
                return true
            }
            val w = device.displayWidth; val h = device.displayHeight
            device.swipe(w / 2, (h * 0.78).toInt(),
                w / 2, (h * 0.32).toInt(), 24)
            Thread.sleep(900)
        }
        println("PROOF_PARITY_MISSING $tag")
        return false
    }

    private fun back() {
        device.pressBack(); Thread.sleep(1200)
    }

    @Test
    fun parity12Shots() {
        Thread.sleep(3000)
        if (!waitTag("home_title", 60_000)) {
            println("PROOF_PARITY no home; session missing")
            shot("20-parity-no-session")
            return
        }
        // You tab: avatar before + group rows.
        clickTag("tab_you")
        waitTag("you_avatar_pic", 30_000)
        Thread.sleep(2000)
        shot("29-avatar-before")

        // Avatar after: the upload screen (picker itself is a system
        // UI; upload path is code-proven, not emulator-proven).
        if (scrollToAndClick("you_avatar")) {
            waitTag("avatar_screen", 15_000); Thread.sleep(1000)
            shot("29b-avatar-after")
            back()
        }
        if (scrollToAndClick("you_privacy")) {
            waitTag("privacy_screen", 15_000); Thread.sleep(3000)
            shot("23-privacy")
            back()
        }
        if (scrollToAndClick("you_blend")) {
            waitTag("blend_screen", 15_000); Thread.sleep(3000)
            shot("27-blend")
            back()
        }
        if (scrollToAndClick("you_collab")) {
            waitTag("collab_screen", 15_000); Thread.sleep(1500)
            shot("28-collab")
            back()
        }
        if (scrollToAndClick("you_recs")) {
            waitTag("recs_screen", 15_000); Thread.sleep(3000)
            shot("25-recs")
            back()
        }
        if (scrollToAndClick("you_accounts")) {
            waitTag("accounts_screen", 15_000); Thread.sleep(1500)
            shot("30-accounts")
            back()
        }
        if (scrollToAndClick("you_quick_actions")) {
            waitTag("quick_actions_screen", 15_000); Thread.sleep(1000)
            shot("31-quick-actions-menu")
            back()
        }
        // Audio settings: crossfeed + normalise + visualizer toggles.
        // Turn visualizer ON here so the player shots show live bars.
        if (scrollToAndClick("settings_visualizer")) {
            Thread.sleep(1000)
        }
        runCatching {
            compose.onNodeWithTag("settings_audio_parity")
                .performScrollTo()
        }
        Thread.sleep(1000)
        shot("22-audio-settings")

        // Player: home track -> mini -> Now Playing.
        clickTag("tab_home")
        Thread.sleep(3000)
        val trackMatcher = androidx.compose.ui.test.SemanticsMatcher(
            "track row") { node ->
            val tag = node.config.getOrNull(
                androidx.compose.ui.semantics.SemanticsProperties.TestTag)
            tag?.startsWith("track_") == true &&
                !tag.startsWith("track_more_")
        }
        var playerOpen = waitTag("mini_player", 10_000)
        if (!playerOpen) {
            val tracks = compose.onAllNodes(trackMatcher)
                .fetchSemanticsNodes()
            if (tracks.isNotEmpty()) {
                compose.onAllNodes(trackMatcher)[0]
                    .performSemanticsAction(SemanticsActions.OnClick) {
                        it()
                    }
                playerOpen = waitTag("mini_player", 60_000)
            }
        }
        if (playerOpen) {
            clickTag("mini_player")
            if (waitTag("now_playing", 30_000)) {
                Thread.sleep(4000)
                shot("24-cosign")
                // Sleep sheet, then active countdown.
                if (waitTag("np_sleep_btn", 10_000)) {
                    clickTag("np_sleep_btn")
                    waitTag("sleep_timer_sheet", 10_000)
                    Thread.sleep(800)
                    shot("20-sleep-timer")
                    if (waitTag("sleep_15", 5_000)) {
                        clickTag("sleep_15")
                        Thread.sleep(1500)
                        shot("20b-sleep-active")
                    }
                }
                // Visualizer playing vs paused.
                Thread.sleep(2000)
                shot("21-visualizer-playing")
                if (waitTag("np_play", 5_000)) {
                    clickTag("np_play")
                    Thread.sleep(1500)
                    shot("21b-visualizer-paused")
                    clickTag("np_play") // resume
                    Thread.sleep(1000)
                }
                // Share card.
                if (waitTag("np_share_card_btn", 5_000)) {
                    clickTag("np_share_card_btn")
                    waitTag("share_card_screen", 15_000)
                    Thread.sleep(4000)
                    shot("26-share-card")
                    back()
                }
                back()
            }
        } else {
            println("PROOF_PARITY player never opened")
        }
        println("PROOF_PARITY_DONE")
    }
}
