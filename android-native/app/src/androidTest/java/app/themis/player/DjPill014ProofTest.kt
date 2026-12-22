package app.themis.player

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * 0.5.14 proof (Excel 2026-12-22): DJ pill session gate +
 * miniplayer progress back on the bottom edge.
 * CI force-stops the app before this class, so it starts from a
 * fresh process: (a) fullscreen player BEFORE any DJ has NO
 * np_dj_btn (lyrics/share still there); (b) Home DJ -> DJ talks
 * (phase 2 headline) -> close -> player HAS np_dj_btn;
 * (b2) tapping the pill is DJ Switch in-player: still on
 * now_playing, no dj_screen, track title changes;
 * (c) mini_progress bounds sit at the miniplayer bottom edge.
 * Brian's actual voice is phone-only; emulator proves the flow.
 */
@RunWith(AndroidJUnit4::class)
class DjPill014ProofTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val device: UiDevice
        get() = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

    private fun dismissYtPrompt() {
        runCatching {
            if (compose.onAllNodesWithText("Later").fetchSemanticsNodes().isNotEmpty()) {
                compose.onNodeWithText("Later").performClick()
                Thread.sleep(800)
            }
        }
    }

    private fun shot(name: String) {
        dismissYtPrompt()
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(ctx.getExternalFilesDir(null), "proof").apply { mkdirs() }
        device.takeScreenshot(File(dir, "$name.png"))
        println("PROOF_014_SHOT $name")
    }

    private fun has(tag: String) =
        compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()

    private fun waitTag(tag: String, timeoutMs: Long = 30_000): Boolean {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            if (has(tag)) return true
            Thread.sleep(500)
        }
        return false
    }

    private fun clickSemantics(tag: String) {
        compose.onNodeWithTag(tag, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.OnClick) { it() }
    }

    private fun textOf(tag: String): String =
        compose.onAllNodesWithTag(tag).fetchSemanticsNodes().firstOrNull()
            ?.config?.getOrNull(SemanticsProperties.Text)
            ?.firstOrNull()?.text ?: ""

    private fun trackMatcher() = SemanticsMatcher("track row") { node ->
        val tag = node.config.getOrNull(SemanticsProperties.TestTag)
        tag?.startsWith("track_") == true && !tag.startsWith("track_more_")
    }

    private fun ensureHome() {
        val args = InstrumentationRegistry.getArguments()
        val user = args.getString("user") ?: ""
        val pass = args.getString("pass") ?: ""
        Thread.sleep(3000)
        if (!waitTag("home_title", 8_000)) {
            assertTrue("test credentials missing", user.isNotBlank() && pass.isNotBlank())
            runCatching { compose.onNodeWithText("Use username & password").performClick() }
            Thread.sleep(1000)
            for ((tag, value) in listOf("login_username" to user, "login_password" to pass)) {
                assertTrue("field $tag missing", waitTag(tag, 30_000))
                val node = compose.onNodeWithTag(tag)
                runCatching { node.performScrollTo() }
                Thread.sleep(500)
                runCatching { node.performClick() }
                node.performTextReplacement(value)
                Thread.sleep(500)
            }
            runCatching { compose.onNodeWithTag("login_submit").performScrollTo() }
            Thread.sleep(500)
            compose.onNodeWithTag("login_submit").performClick()
            val end = System.currentTimeMillis() + 240_000
            var home = false
            while (System.currentTimeMillis() < end && !home) {
                home = has("home_title")
                if (!home) {
                    if (compose.onAllNodesWithText("Skip for now")
                            .fetchSemanticsNodes().isNotEmpty()) {
                        runCatching { compose.onNodeWithText("Skip for now").performClick() }
                    }
                    Thread.sleep(1000)
                }
            }
            assertTrue("home never appeared after login", home)
        }
        dismissYtPrompt()
    }

    private fun openPlayerFromMini() {
        assertTrue("mini_player missing", waitTag("mini_player", 60_000))
        clickSemantics("mini_player")
        assertTrue("now_playing missing", waitTag("now_playing", 30_000))
        Thread.sleep(2500)
        dismissYtPrompt()
    }

    @Test
    fun djPillSessionGateAndMiniProgressBottom() {
        ensureHome()
        // Play something from Home if nothing is loaded yet.
        // Run 51092082785: "no home tracks" after force-stop --
        // Home can sit scrolled (chat test before us) with track
        // rows uncomposed in the LazyColumn, and the feed can be
        // slow. Scroll to top, then hunt rows up/down for 180s.
        if (!has("mini_player")) {
            val w = device.displayWidth; val h = device.displayHeight
            repeat(3) {
                device.swipe(w / 2, (h * 0.30).toInt(),
                    w / 2, (h * 0.82).toInt(), 24)
                Thread.sleep(900)
            }
            dismissYtPrompt()
            val end = System.currentTimeMillis() + 180_000
            var hunt = 0
            while (System.currentTimeMillis() < end &&
                compose.onAllNodes(trackMatcher()).fetchSemanticsNodes().isEmpty()) {
                Thread.sleep(2000)
                hunt++
                if (hunt % 6 == 0) {
                    // Reveal rows below the fold, then back up.
                    device.swipe(w / 2, (h * 0.78).toInt(),
                        w / 2, (h * 0.35).toInt(), 24)
                    Thread.sleep(1500); dismissYtPrompt()
                }
                if (hunt % 12 == 0) {
                    device.swipe(w / 2, (h * 0.30).toInt(),
                        w / 2, (h * 0.82).toInt(), 24)
                    Thread.sleep(1200); dismissYtPrompt()
                }
            }
            println("PROOF_014 home_tracks=" +
                compose.onAllNodes(trackMatcher()).fetchSemanticsNodes().size)
            if (compose.onAllNodes(trackMatcher()).fetchSemanticsNodes().isEmpty()) {
                shot("014-00-no-home-tracks")
            }
            val rows = compose.onAllNodes(trackMatcher()).fetchSemanticsNodes()
            assertTrue("no home tracks to play", rows.isNotEmpty())
            compose.onAllNodes(trackMatcher())[0]
                .performSemanticsAction(SemanticsActions.OnClick) { it() }
            assertTrue("mini_player never appeared", waitTag("mini_player", 60_000))
            Thread.sleep(3000)
        }

        // (a) Fresh process, before any DJ: player has no DJ pill.
        openPlayerFromMini()
        assertTrue("np_lyrics_btn missing before DJ", has("np_lyrics_btn"))
        assertTrue("np_share_btn missing before DJ", has("np_share_btn"))
        assertTrue("np_dj_btn must be ABSENT before any DJ session",
            !has("np_dj_btn"))
        println("PROOF_014 before_dj_no_pill ok title='${textOf("np_title")}'")
        shot("014-01-player-before-dj-no-pill")

        // (c) Miniplayer progress on the BOTTOM edge.
        device.pressBack(); Thread.sleep(2000); dismissYtPrompt()
        assertTrue("mini_player missing after player close",
            waitTag("mini_player", 30_000))
        Thread.sleep(1500)
        val mini = compose.onNodeWithTag("mini_player").fetchSemanticsNode().boundsInRoot
        val prog = compose.onNodeWithTag("mini_progress").fetchSemanticsNode().boundsInRoot
        println("PROOF_014 mini_bounds top=${mini.top} bottom=${mini.bottom} " +
            "progress top=${prog.top} bottom=${prog.bottom}")
        assertTrue("mini_progress not at card bottom: prog=$prog mini=$mini",
            prog.bottom >= mini.bottom - 6f && prog.top > (mini.top + mini.bottom) / 2f)
        assertTrue("mini_dj_btn must be ABSENT before any DJ session",
            !has("mini_dj_btn"))
        println("PROOF_014 before_dj_no_mini_wave ok")
        shot("014-02-miniplayer-progress-bottom-no-wave")

        // (b) Home DJ -> talks -> close -> pill unlocked.
        // home_dj_button is the mood-row first card: it can sit
        // uncomposed below the fold in the Home LazyColumn
        // (0.5.14 run: "home_dj_button missing", exit masked).
        // Scroll to top, then hunt down the list for 120s.
        if (!has("home_dj_button")) {
            val w = device.displayWidth; val h = device.displayHeight
            repeat(3) {
                device.swipe(w / 2, (h * 0.30).toInt(),
                    w / 2, (h * 0.82).toInt(), 24)
                Thread.sleep(900); dismissYtPrompt()
            }
            val huntEnd = System.currentTimeMillis() + 120_000
            while (System.currentTimeMillis() < huntEnd &&
                !has("home_dj_button")) {
                device.swipe(w / 2, (h * 0.78).toInt(),
                    w / 2, (h * 0.35).toInt(), 24)
                Thread.sleep(1500); dismissYtPrompt()
            }
        }
        if (!has("home_dj_button")) shot("014-00-no-home-dj-button")
        assertTrue("home_dj_button missing", has("home_dj_button"))
        runCatching { compose.onNodeWithTag("home_dj_button").performScrollTo() }
        Thread.sleep(1200)
        compose.onNodeWithTag("home_dj_button").performClick()
        assertTrue("dj_screen missing", waitTag("dj_screen", 30_000))
        // 0.5.15 mid-song entry: current song finishes first,
        // headline "After this song:", DJ has NOT talked yet.
        // Cold entry talks set 1 then phase 2. Either way wait
        // for entry to settle, then Switch (next mini-set +
        // commentary) so the DJ actually talks this visit --
        // that is what unlocks the pill/wave on close.
        val entryEnd = System.currentTimeMillis() + 120_000
        var headline = ""
        while (System.currentTimeMillis() < entryEnd) {
            headline = textOf("dj_headline")
            if (headline in setOf("After this song:", "Coming up:",
                    "Playing now.", "Locked in.",
                    "Keeping it rolling.", "This one's yours.")) break
            Thread.sleep(1000)
        }
        println("PROOF_014 dj_entry headline='$headline' " +
            "diagnostic_present=${has("dj_diagnostic")}")
        assertTrue("DJ entry never settled, headline='$headline'",
            headline.isNotBlank() && headline != "Hi, I'm your DJ.")
        shot("014-03-dj-entry")
        if (headline in setOf("After this song:", "Coming up:")) {
            compose.onNodeWithTag("dj_switch").performClick()
            val talkEnd = System.currentTimeMillis() + 90_000
            var talked = false
            while (System.currentTimeMillis() < talkEnd && !talked) {
                talked = textOf("dj_headline") in setOf(
                    "Playing now.", "Locked in.",
                    "Keeping it rolling.", "This one's yours.")
                if (!talked) Thread.sleep(1000)
            }
            println("PROOF_014 dj_switch_talked=$talked " +
                "headline='${textOf("dj_headline")}'")
            assertTrue("DJ Switch never reached talked phase", talked)
            // Let the set commentary actually start speaking
            // (server voice or TTS fallback) before closing.
            Thread.sleep(6000)
        }
        shot("014-03b-dj-talked")
        compose.onNodeWithTag("dj_close").performClick()
        Thread.sleep(2500); dismissYtPrompt()
        assertTrue("dj_screen still open after close", !has("dj_screen"))

        // Miniplayer DJ wave (icon only) appears after DJ session;
        // progress still on the bottom edge, layout intact.
        assertTrue("mini_player missing after DJ close",
            waitTag("mini_player", 30_000))
        Thread.sleep(1500)
        assertTrue("mini_dj_btn must be PRESENT after DJ talked+closed",
            has("mini_dj_btn"))
        val mini2 = compose.onNodeWithTag("mini_player").fetchSemanticsNode().boundsInRoot
        val prog2 = compose.onNodeWithTag("mini_progress").fetchSemanticsNode().boundsInRoot
        assertTrue("mini_progress moved off bottom after wave: prog=$prog2 mini=$mini2",
            prog2.bottom >= mini2.bottom - 6f &&
                prog2.top > (mini2.top + mini2.bottom) / 2f)
        // Wave badge B sits CENTER (Excel final 2026-12-22:
        // white circle/black wave, center = before-edge-move
        // spot ahead of prev/play/next, not the right edge).
        val wave = compose.onNodeWithTag("mini_dj_btn").fetchSemanticsNode().boundsInRoot
        val prev = compose.onNodeWithTag("mini_prev").fetchSemanticsNode().boundsInRoot
        val next = compose.onNodeWithTag("mini_next").fetchSemanticsNode().boundsInRoot
        println("PROOF_014 mini_wave_center wave=$wave prev=$prev next=$next mini=$mini2")
        assertTrue("mini wave not center: wave=$wave prev=$prev next=$next mini=$mini2",
            wave.right <= prev.left + 2f && wave.left > mini2.left + 80f)
        println("PROOF_014 after_dj_mini_wave ok")
        shot("014-04-miniplayer-dj-wave")

        openPlayerFromMini()
        assertTrue("np_dj_btn must be PRESENT after DJ talked+closed",
            has("np_dj_btn"))
        val titleBefore = textOf("np_title")
        println("PROOF_014 after_dj_pill ok title='$titleBefore'")
        shot("014-05-player-after-dj-pill")

        // (b2) Pill tap = DJ Switch in-player: stays in player,
        // DJ screen never opens, song switches.
        clickSemantics("np_dj_btn")
        var titleAfter = titleBefore
        // Voice wait (4s) + TTS cap (25s) can precede the switch
        // in the emulator; allow 120s, retry the tap once at 45s.
        val switchStart = System.currentTimeMillis()
        val switchEnd = switchStart + 120_000
        var retried = false
        while (System.currentTimeMillis() < switchEnd) {
            if (!retried &&
                System.currentTimeMillis() - switchStart > 45_000 &&
                textOf("np_title") == titleBefore) {
                retried = true
                runCatching { clickSemantics("np_dj_btn") }
            }
            assertTrue("left now_playing during pill switch", has("now_playing"))
            assertTrue("dj_screen opened on pill tap (must not)", !has("dj_screen"))
            titleAfter = textOf("np_title")
            if (titleAfter.isNotBlank() && titleAfter != titleBefore) break
            Thread.sleep(1000)
        }
        println("PROOF_014 pill_switch title_before='$titleBefore' " +
            "title_after='$titleAfter' in_player=${has("now_playing")}")
        assertTrue("track title did not change on pill tap: '$titleBefore'",
            titleAfter.isNotBlank() && titleAfter != titleBefore)
        assertTrue("np_dj_btn gone after switch", has("np_dj_btn"))
        Thread.sleep(2000)
        shot("014-06-pill-tap-switch-stays-player")

        // Pill + mini wave stay for the session across close/reopen.
        device.pressBack(); Thread.sleep(2000); dismissYtPrompt()
        assertTrue("mini_dj_btn must stay unlocked that session",
            has("mini_dj_btn"))
        shot("014-07-miniplayer-wave-stays-session")

        // Mini wave tap = DJ Switch in place: no player opens, no
        // DJ screen, song switches (verified via player title).
        clickSemantics("mini_dj_btn")
        Thread.sleep(4000); dismissYtPrompt()
        assertTrue("mini wave tap opened DJ screen (must not)", !has("dj_screen"))
        assertTrue("mini wave tap opened player (must stay put)",
            !has("now_playing"))
        assertTrue("mini_player gone after wave tap", has("mini_player"))
        shot("014-08-mini-wave-tap-switch-stays")
        // Give the pivot line + next a moment, then check title.
        Thread.sleep(6000)
        openPlayerFromMini()
        val titleAfterMini = textOf("np_title")
        println("PROOF_014 mini_wave_switch title_before='$titleAfter' " +
            "title_after='$titleAfterMini'")
        assertTrue("track title did not change on mini wave tap",
            titleAfterMini.isNotBlank() && titleAfterMini != titleAfter)
        assertTrue("np_dj_btn must stay unlocked that session", has("np_dj_btn"))
        shot("014-09-after-mini-wave-switch-player")
        device.pressBack(); Thread.sleep(1500)
        println("PROOF_014_DONE")
    }
}
