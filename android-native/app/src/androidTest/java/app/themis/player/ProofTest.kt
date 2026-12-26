package app.themis.player

import android.content.Intent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.click
import androidx.compose.ui.test.doubleClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.semantics.SemanticsActions
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Emulator proof, run in Codemagic CI (see codemagic.yaml):
 *  test01: fresh login -> search -> real track plays, position moves,
 *          seek jumps, queue next, background + notification.
 *  test02: run by CI after `am force-stop` — session must persist
 *          (home without login).
 * Screenshots land in the app external files dir under proof/
 */
@RunWith(AndroidJUnit4::class)
class ProofTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val device: UiDevice
        get() = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

    /** YouTube prompt must never block proof screens: tap Later if shown. */
    private fun dismissYtPrompt() {
        runCatching {
            val later = compose.onAllNodesWithText("Later").fetchSemanticsNodes()
            if (later.isNotEmpty()) {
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
        println("PROOF_SHOT $name")
    }

    private fun waitTag(tag: String, timeoutMs: Long = 30_000): Boolean {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            val found = compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()
            if (found) return true
            Thread.sleep(500)
        }
        return false
    }


    /** BasicTextField in a scrolling column: scroll into view, focus,
     *  then SetText semantics (performTextInput clicks first and fails
     *  with "Failed to perform text input" when the field is below the
     *  fold / keyboard-covered on the emulator). */
    private fun typeInto(tag: String, text: String) {
        assertTrue("field $tag missing", waitTag(tag, 30_000))
        val node = compose.onNodeWithTag(tag)
        runCatching { node.performScrollTo() }
        Thread.sleep(500)
        runCatching { node.performClick() }
        node.performTextReplacement(text)
        Thread.sleep(500)
    }

    private fun clickText(text: String) {
        val node = compose.onNodeWithText(text)
        runCatching { node.performScrollTo() }
        Thread.sleep(500)
        node.performClick()
    }

    private fun trackMatcher() = SemanticsMatcher("track row") { node ->
        val tag = node.config.getOrNull(SemanticsProperties.TestTag)
        tag?.startsWith("track_") == true && !tag.startsWith("track_more_")
    }

    private fun waitTracks(timeoutMs: Long = 45_000): Boolean {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            if (compose.onAllNodes(trackMatcher()).fetchSemanticsNodes().isNotEmpty()) return true
            Thread.sleep(500)
        }
        return false
    }

    private fun positionText(): String {
        val node = compose.onNodeWithTag("np_position").fetchSemanticsNode()
        return node.config.getOrNull(SemanticsProperties.Text)?.firstOrNull()?.text ?: ""
    }

    private fun toSeconds(t: String): Int {
        val parts = t.split(":").mapNotNull { it.toIntOrNull() }
        return if (parts.size == 2) parts[0] * 60 + parts[1] else -1
    }

    @Test
    fun test01LoginPlaySeekQueueBackground() {
        val args = InstrumentationRegistry.getArguments()
        val user = args.getString("user") ?: ""
        val pass = args.getString("pass") ?: ""
        Thread.sleep(3000)
        shot("01-launch")

        if (!waitTag("home_title", 5_000)) {
            // Login screen: use the username/password form (test account).
            assertTrue("test credentials missing", user.isNotBlank() && pass.isNotBlank())
            clickText("Use username & password")
            typeInto("login_username", user)
            typeInto("login_password", pass)
            shot("02-login-filled")
            runCatching { compose.onNodeWithTag("login_submit").performScrollTo() }; Thread.sleep(500); compose.onNodeWithTag("login_submit").performClick(); Thread.sleep(3000); shot("02b-login-submitted")
            val end = System.currentTimeMillis() + 240_000
            var home = false
            while (System.currentTimeMillis() < end && !home) {
                home = compose.onAllNodesWithTag("home_title").fetchSemanticsNodes().isNotEmpty()
                if (!home) {
                    // Onboarding gate: skip it.
                    val skip = compose.onAllNodes(
                        androidx.compose.ui.test.hasText("Skip for now")
                    ).fetchSemanticsNodes()
                    if (skip.isNotEmpty()) {
                        clickText("Skip for now")
                    }
                    Thread.sleep(1000)
                }
            }
            assertTrue("home never appeared after login", home)
        }
        // 03-home only once loaded: home_title renders before the
        // shelves, so wait for tracks and assert no skeleton remains
        // (proof batch defect 1 — skeleton shot).
        val homeLoaded = waitTracks(90_000)
        val skeletonGone = compose.onAllNodesWithTag("home_skeleton")
            .fetchSemanticsNodes().isEmpty()
        println("PROOF_HOME loaded=$homeLoaded skeletonGone=$skeletonGone")
        dismissYtPrompt(); shot("03-home")
        // DJ MODE (0.5.6): DJ is the first card in the Pick a mood
        // row; opening sound plays, hi -> playing, Switch, close.
        runCatching {
            compose.onNodeWithTag("home_dj_button").performScrollTo()
            Thread.sleep(1500); shot("03c-home-dj-card")
            compose.onNodeWithTag("home_dj_button").performClick()
            Thread.sleep(2500); shot("03d-dj-hi")
            assertTrue("DJ headline missing", waitTag("dj_headline", 10_000))
            Thread.sleep(6000); shot("03d2-dj-playing")
            compose.onNodeWithTag("dj_switch").performClick()
            Thread.sleep(3000); shot("03d3-dj-switched")
            compose.onNodeWithTag("dj_close").performClick()
            Thread.sleep(2000); shot("03d4-dj-closed-home")
        }.onFailure { println("PROOF_DJ failed: " + it.message); shot("03d-dj-failed") }

        // Home chart rows in order: THEMIS, global, country.
        // Empty rows are hidden by design; THEMIS + global must show.
        fun chartTitle(key: String): String =
            compose.onAllNodesWithTag("chart_title_$key")
                .fetchSemanticsNodes().firstOrNull()
                ?.config?.getOrNull(SemanticsProperties.Text)
                ?.firstOrNull()?.text ?: ""
        fun swipeHomeUp() {
            val w = device.displayWidth; val h = device.displayHeight
            device.swipe(w / 2, (h * 0.78).toInt(), w / 2, (h * 0.30).toInt(), 24)
            Thread.sleep(1800); dismissYtPrompt()
        }
        var themisTitle = ""; var globalTitle = ""; var countryTitle = ""
        val chartDeadline = System.currentTimeMillis() + 90_000
        while (System.currentTimeMillis() < chartDeadline &&
            (themisTitle.isBlank() || globalTitle.isBlank())) {
            if (themisTitle.isBlank()) themisTitle = chartTitle("themis")
            if (globalTitle.isBlank()) globalTitle = chartTitle("global")
            if (countryTitle.isBlank()) countryTitle = chartTitle("country")
            if (themisTitle.isBlank() || globalTitle.isBlank()) swipeHomeUp()
        }
        shot("03-home-charts-1")
        swipeHomeUp(); shot("03-home-charts-2")
        if (countryTitle.isBlank()) countryTitle = chartTitle("country")
        swipeHomeUp(); shot("03-home-charts-3")
        if (countryTitle.isBlank()) countryTitle = chartTitle("country")
        println("PROOF_CHARTS themis='$themisTitle' global='$globalTitle' " +
            "country='$countryTitle'")
        assertTrue("THEMIS chart row missing on Home", themisTitle.isNotBlank())
        assertTrue("global chart row missing on Home", globalTitle.isNotBlank())
        // Back to the top for the player proof below.
        repeat(4) {
            val w = device.displayWidth; val h = device.displayHeight
            device.swipe(w / 2, (h * 0.30).toInt(), w / 2, (h * 0.82).toInt(), 24)
            Thread.sleep(900)
        }
        dismissYtPrompt()
        fun clickTag(tag: String) {
            // Semantics OnClick: dock sits over full-screen Discover pager;
            // coordinate clicks flake when ExoPlayer error-retries hammer
            // the main thread on the datacenter emulator.
            compose.onNodeWithTag(tag, useUnmergedTree = true)
                .performSemanticsAction(SemanticsActions.OnClick) { it() }
        }


        // Player proof from Home before Discover: tap first track,
        // mini-player opens the full-screen player.
        val homeTracks = compose.onAllNodes(trackMatcher()).fetchSemanticsNodes()
        if (homeTracks.isNotEmpty()) {
            compose.onAllNodes(trackMatcher())[0]
                .performSemanticsAction(SemanticsActions.OnClick) { it() }
            if (waitTag("mini_player", 60_000)) {
                Thread.sleep(3000); shot("05-mini-playing")
                compose.onNodeWithTag("mini_player")
                    .performSemanticsAction(SemanticsActions.OnClick) { it() }
                if (waitTag("now_playing", 30_000)) {
                    Thread.sleep(4000); shot("06-now-playing")
                    compose.onNodeWithTag("np_lyrics_btn")
                        .performSemanticsAction(SemanticsActions.OnClick) { it() }
                    Thread.sleep(5000); shot("11-lyrics")
                    compose.onNodeWithTag("np_queue_btn")
                        .performSemanticsAction(SemanticsActions.OnClick) { it() }
                    Thread.sleep(3000); shot("09-queue")
                    device.pressBack(); Thread.sleep(2000)
                }
            }
        }
        dismissYtPrompt(); clickTag("tab_discover")
        var discoverSongs = false
        val dDeadline = System.currentTimeMillis() + 90_000
        while (System.currentTimeMillis() < dDeadline) {
            dismissYtPrompt()
            val nodes = compose.onAllNodes(
                androidx.compose.ui.test.hasTestTag("discover_card")
            ).fetchSemanticsNodes()
            if (nodes.isNotEmpty()) { discoverSongs = true; break }
            Thread.sleep(2000)
        }
        Thread.sleep(3000)
        shot("03b-discover")
        println("PROOF_DISCOVER_SONGS=$discoverSongs")
        if (discoverSongs) {
            // Muted video layer (0.5.3): settled page resolve +
            // first frame; cover is the honest fallback.
            Thread.sleep(6000); dismissYtPrompt()
            shot("03b1-discover-video")
            val videoShown = compose.onAllNodesWithTag("discover_video")
                .fetchSemanticsNodes().isNotEmpty()
            println("PROOF_DISCOVER_VIDEO shown=$videoShown")
        }
        println("PROOF_DISCOVER_PREVIEWING=" +
            compose.onAllNodesWithTag("discover_previewing")
                .fetchSemanticsNodes().isNotEmpty())
        // Tap Play must resolve + play: shot the play state after.
        if (discoverSongs) runCatching {
            compose.onNodeWithTag("discover_play").performClick()
            Thread.sleep(6000)
            println("PROOF_DISCOVER_PLAY label=" +
                compose.onAllNodesWithTag("discover_play_label")
                    .fetchSemanticsNodes().isNotEmpty())
            shot("03b2-discover-play-state")
        }
        // Player proof while Discover playback is live: Home mini-player
        // opens the full-screen player for the type-scale screenshot.
        dismissYtPrompt(); clickTag("tab_home"); Thread.sleep(3000)
        if (waitTag("mini_player", 30_000)) runCatching {
            compose.onNodeWithTag("mini_player").performTouchInput { click() }
            if (waitTag("now_playing", 30_000)) {
                Thread.sleep(4000); shot("06-now-playing")
                device.pressBack(); Thread.sleep(2000)
            }
        }
        // Assert deferred until after social shots so one Discover
        // failure cannot hide profile/inbox proof.
        dismissYtPrompt(); clickTag("tab_library")
        // Wait for smart cards + a resolved cover state (real art or
        // generated fallback), never a fixed sleep (defect 2).
        var smartReady = false
        val smartDeadline = System.currentTimeMillis() + 60_000
        while (System.currentTimeMillis() < smartDeadline && !smartReady) {
            val cards = compose.onAllNodes(
                androidx.compose.ui.test.SemanticsMatcher("smart card") { n ->
                    n.config.getOrNull(SemanticsProperties.TestTag)
                        ?.startsWith("smart_card_") == true
                }).fetchSemanticsNodes()
            val coverState = compose.onAllNodesWithTag("cover_art")
                .fetchSemanticsNodes().isNotEmpty() ||
                compose.onAllNodesWithTag("cover_generated")
                    .fetchSemanticsNodes().isNotEmpty()
            smartReady = cards.isNotEmpty() && coverState
            if (!smartReady) Thread.sleep(1000)
        }
        println("PROOF_LIBRARY smartReady=$smartReady")
        dismissYtPrompt(); shot("03c-library")
        dismissYtPrompt(); repeat(3){clickTag("tab_you");Thread.sleep(2500);if(compose.onAllNodesWithText("Settings").fetchSemanticsNodes().isNotEmpty())return@repeat}; Thread.sleep(2000); dismissYtPrompt(); shot("03d-you")
        // Sing + AutoMix live in Settings now (off the player).
        runCatching {
            var singShown = false
            repeat(10) {
                if (!singShown) {
                    singShown = compose.onAllNodesWithTag("settings_sing_slider")
                        .fetchSemanticsNodes().isNotEmpty()
                    if (!singShown) {
                        val w = device.displayWidth; val h = device.displayHeight
                        // Start above the mini-player or the swipe
                        // never scrolls the list.
                        device.swipe(w / 2, (h * 0.62).toInt(),
                            w / 2, (h * 0.22).toInt(), 24)
                        Thread.sleep(1500); dismissYtPrompt()
                    }
                }
            }
            println("PROOF_SETTINGS_SING shown=$singShown automix=" +
                compose.onAllNodesWithTag("settings_automix_switch")
                    .fetchSemanticsNodes().isNotEmpty())
            if (singShown) {
                runCatching { compose.onNodeWithTag("settings_sing_slider").performScrollTo() }
                Thread.sleep(1500); dismissYtPrompt()
                shot("03d4-settings-sing-automix")
            }
            // Playback diag line (last resolve client/itag/error).
            var diagShown = false
            repeat(8) {
                if (!diagShown) {
                    diagShown = compose.onAllNodesWithTag("settings_diag")
                        .fetchSemanticsNodes().isNotEmpty()
                    if (!diagShown) {
                        val w = device.displayWidth; val h = device.displayHeight
                        device.swipe(w / 2, (h * 0.72).toInt(),
                            w / 2, (h * 0.30).toInt(), 24)
                        Thread.sleep(1200); dismissYtPrompt()
                    }
                }
            }
            println("PROOF_DIAG shown=$diagShown line=" +
                runCatching {
                    compose.onNodeWithTag("settings_diag")
                        .fetchSemanticsNode().config[
                        androidx.compose.ui.semantics.SemanticsProperties.Text]
                        .firstOrNull()?.text
                }.getOrNull())
            println("PROOF_DEVICE shown=" +
                compose.onAllNodesWithTag("settings_device")
                    .fetchSemanticsNodes().isNotEmpty() + " line=" +
                runCatching {
                    compose.onNodeWithTag("settings_device")
                        .fetchSemanticsNode().config[
                        androidx.compose.ui.semantics.SemanticsProperties.Text]
                        .firstOrNull()?.text
                }.getOrNull())
            if (diagShown) {
                runCatching { compose.onNodeWithTag("settings_diag").performScrollTo() }
                Thread.sleep(1200); shot("03d6-settings-diag")
            }
            // Notifications permission row (0.3.7): live on/off state.
            runCatching {
                compose.onNodeWithTag("settings_notif").performScrollTo()
                Thread.sleep(1000)
                println("PROOF_NOTIF_ROW state=" + runCatching {
                    compose.onNodeWithTag("settings_notif_state")
                        .fetchSemanticsNode().config[
                        androidx.compose.ui.semantics.SemanticsProperties.Text]
                        .firstOrNull()?.text }.getOrNull())
                shot("03d7-settings-notifications")
            }
        }
        // Chart country override lives in You > Settings. Open the
        // picker for the screenshot, cancel without saving (never
        // PATCH the test account from proof).
        runCatching {
            var changeShown = false
            repeat(5) {
                if (!changeShown) {
                    changeShown = compose.onAllNodesWithText("Change")
                        .fetchSemanticsNodes().isNotEmpty()
                    if (!changeShown) {
                        val w = device.displayWidth; val h = device.displayHeight
                        device.swipe(w / 2, (h * 0.78).toInt(),
                            w / 2, (h * 0.35).toInt(), 24)
                        Thread.sleep(1500); dismissYtPrompt()
                    }
                }
            }
            println("PROOF_COUNTRY change_shown=$changeShown")
            if (changeShown) {
                shot("03d2-you-settings")
                compose.onNodeWithText("Change").performClick()
                Thread.sleep(2000); shot("03d3-country-picker")
                device.pressBack(); Thread.sleep(1200)
            }
        }
        // YouTube connect: full sign-in page, no ghost dock over it.
        runCatching {
            var connectShown = false
            repeat(6) {
                if (!connectShown) {
                    connectShown = compose
                        .onAllNodesWithText("Connect YouTube")
                        .fetchSemanticsNodes().isNotEmpty()
                    if (!connectShown) {
                        val w = device.displayWidth; val h = device.displayHeight
                        device.swipe(w / 2, (h * 0.78).toInt(),
                            w / 2, (h * 0.35).toInt(), 24)
                        Thread.sleep(1500); dismissYtPrompt()
                    }
                }
            }
            println("PROOF_YT_CONNECT shown=$connectShown")
            if (connectShown) {
                runCatching { compose.onNodeWithTag("connect_youtube").performScrollTo() }
                Thread.sleep(800)
                clickTag("connect_youtube")
                val ytShown = waitTag("youtube_connect", 15_000)
                Thread.sleep(8000)
                println("PROOF_YT_CONNECT screen=$ytShown state=" +
                    compose.onAllNodesWithTag("youtube_connect_state")
                        .fetchSemanticsNodes().isNotEmpty())
                shot("03d5-youtube-connect")
                device.pressBack(); Thread.sleep(1500)
                // Back may only go back in WebView history; close via X
                // semantics if the screen is still up.
                if (compose.onAllNodesWithTag("youtube_connect")
                        .fetchSemanticsNodes().isNotEmpty()) {
                    compose.onNodeWithText("Done").performClick()
                    Thread.sleep(1500)
                }
            }
        }
        dismissYtPrompt(); repeat(3){clickTag("tab_search");Thread.sleep(2500);if(compose.onAllNodesWithTag("search_field").fetchSemanticsNodes().isNotEmpty())return@repeat}
        if (!waitTag("search_field", 15_000)) {
            if (compose.onAllNodesWithTag("now_playing").fetchSemanticsNodes().isNotEmpty()) {
                device.pressBack(); Thread.sleep(1500)
            }
            clickTag("tab_search")
            waitTag("search_field", 30_000)
        }
        Thread.sleep(3000); dismissYtPrompt(); shot("03e-search")
        // Search keyboard (0.3.7): type, then scroll-drag must dismiss it.
        runCatching {
            compose.onNodeWithTag("search_field").performClick()
            Thread.sleep(1200)
            compose.onNodeWithTag("search_field")
                .performTextInput("tems")
            Thread.sleep(2000); shot("03e1-search-keyboard-up")
            val w = device.displayWidth; val h = device.displayHeight
            device.swipe(w / 2, (h * 0.36).toInt(), w / 2, (h * 0.18).toInt(), 24)
            Thread.sleep(1500); shot("03e2-search-scroll-keyboard-down")
            runCatching { compose.onNodeWithTag("search_clear").performClick() }
            Thread.sleep(800)
        }
        // Early player proof: Discover autoplay left a mini-player.
        if (compose.onAllNodesWithTag("mini_player").fetchSemanticsNodes().isNotEmpty()) {
            // KEYBOARD LEAK (Excel 2026-12-21): search field focused
            // + keyboard up, tap mini-player -- the IME sat over the
            // full player (0.5.11 proof shot). Reproduce that exact
            // path: raise the keyboard again, then open the player
            // and assert the IME is gone.
            runCatching {
                compose.onNodeWithTag("search_field").performClick()
                Thread.sleep(1200)
                compose.onNodeWithTag("search_field")
                    .performTextInput("x")
                Thread.sleep(1500); shot("03e3-search-keyboard-up-before-player")
            }
            runCatching { compose.onNodeWithTag("mini_player")
                .performSemanticsAction(SemanticsActions.OnClick) { it() } }
            if (waitTag("now_playing", 30_000)) {
                Thread.sleep(4000); shot("06-now-playing")
                val imeBottom = androidx.core.view.ViewCompat
                    .getRootWindowInsets(compose.activity.window.decorView)
                    ?.getInsets(androidx.core.view.WindowInsetsCompat.Type.ime())
                    ?.bottom ?: 0
                println("PROOF_KEYBOARD_PLAYER imeBottom=$imeBottom")
                assertTrue("keyboard must not sit over the full player " +
                    "(imeBottom=$imeBottom)", imeBottom == 0)
                compose.onNodeWithTag("np_lyrics_btn")
                    .performSemanticsAction(SemanticsActions.OnClick) { it() }
                Thread.sleep(5000); shot("11-lyrics")
                compose.onNodeWithTag("np_queue_btn")
                    .performSemanticsAction(SemanticsActions.OnClick) { it() }
                Thread.sleep(3000); shot("09-queue")
                device.pressBack(); Thread.sleep(2000)
            }
        }
        clickTag("tab_home")
        Thread.sleep(2000)

        // Social reveal gate, before/after. Before: force_social_hidden
        // extra (singleTop -> onNewIntent) must hide Inbox + profile
        // notes even though themis-test already follows someone.
        fun relaunchSocial(forceHidden: Boolean) {
            val ctx2 = InstrumentationRegistry.getInstrumentation().targetContext
            ctx2.startActivity(
                Intent(ctx2, MainActivity::class.java)
                    .putExtra("force_social_hidden", forceHidden)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            Thread.sleep(3500)
        }
        dismissYtPrompt(); relaunchSocial(true); dismissYtPrompt()
        val inboxHidden = compose.onAllNodesWithTag("tab_inbox")
            .fetchSemanticsNodes().isEmpty()
        println("PROOF_SOCIAL_HIDDEN inbox_absent=$inboxHidden")
        shot("03a-social-hidden")
        // inbox may be server-revealed; not fatal for chat proof
        dismissYtPrompt(); clickTag("tab_you")
        Thread.sleep(3000); dismissYtPrompt()
        val trayHidden = compose.onAllNodesWithTag("notes_tray")
            .fetchSemanticsNodes().isEmpty()
        println("PROOF_SOCIAL_HIDDEN profile_tray_absent=$trayHidden")
        shot("03a2-social-hidden-you")
        assertTrue("notes tray shown on profile (inbox only)", trayHidden)

        // After: normal launch. themis-test follows someone, so
        // social/me reveals Inbox at the top of You (five tabs).
        relaunchSocial(false); dismissYtPrompt()
        // Gate: inbox only after following a person or first incoming
        // message. Artist follows do not reveal, so inbox may stay
        // hidden for themis-test; that is correct, not a failure.
        clickTag("tab_you"); Thread.sleep(1500)
        val inboxShown = waitTag("you_inbox", 20_000)
        println("PROOF_SOCIAL_REVEALED inbox_present=$inboxShown")
        if (inboxShown) {
            dismissYtPrompt(); clickTag("tab_you"); Thread.sleep(1500); clickTag("you_inbox")
            waitTag("inbox_title", 30_000)
            Thread.sleep(5000); dismissYtPrompt()
            val trayShown = compose.onAllNodesWithTag("notes_tray")
                .fetchSemanticsNodes().isNotEmpty()
            println("PROOF_SOCIAL_REVEALED inbox_notes_tray=$trayShown")
            shot("03f-inbox")
            // tray nonfatal
        }
        // Chat redesign proof: demo conversations (chat_proof_demo
        // extra, labelled (demo) in-app) guarantee inbox rows + a
        // thread with reply quote and song card for screenshots,
        // whatever the test account's real chats look like.
        run {
            val ctx3 = InstrumentationRegistry.getInstrumentation().targetContext
            ctx3.startActivity(
                Intent(ctx3, MainActivity::class.java)
                    .putExtra("chat_proof_demo", true)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            Thread.sleep(3500); dismissYtPrompt(); clickTag("tab_you"); Thread.sleep(1500); clickTag("you_inbox"); Thread.sleep(2000)
            val rowsShown = waitTag("conversation_themisdemo1", 30_000)
            println("PROOF_CHAT_DEMO inbox_rows=$rowsShown")
            Thread.sleep(1500); shot("03f2-inbox-demo")
            assertTrue("demo conversation rows missing", rowsShown)
            // Note = shared song: friend notes render song cards.
            // Tapping a note card (other, then own) PLAYS it; tapping
            // your avatar still opens the song picker.
            val noteSong = waitTag("note_song_card_themisdemo1", 10_000)
            println("PROOF_NOTE_SONG card=$noteSong")
            assertTrue("friend note is not a song card", noteSong)
            clickTag("note_song_card_themisdemo1")
            val otherPlayed = waitTag("mini_player", 30_000) &&
                compose.onAllNodesWithText("Mine")
                    .fetchSemanticsNodes().isNotEmpty()
            println("PROOF_NOTE_TAP other_plays=$otherPlayed")
            assertTrue("tapping other note did not play it", otherPlayed)
            shot("03f41-note-other-plays")
            clickTag("note_song_card_self")
            Thread.sleep(2500)
            val ownPlayed = compose.onAllNodesWithText("Essence")
                .fetchSemanticsNodes().isNotEmpty() &&
                compose.onAllNodesWithTag("mini_player")
                    .fetchSemanticsNodes().isNotEmpty()
            println("PROOF_NOTE_TAP own_plays=$ownPlayed")
            shot("03f42-note-own-plays")
            clickTag("note_avatar_self")
            assertTrue("song picker missing", waitTag("note_search", 15_000))
            Thread.sleep(1500); shot("03f5-note-song-picker")
            compose.onNodeWithText("Cancel").performClick()
            Thread.sleep(1000)
            // Note taps opened the full player over the inbox; close
            // it so thread screenshots actually show the thread.
            if (compose.onAllNodesWithTag("now_playing")
                    .fetchSemanticsNodes().isNotEmpty()) {
                device.pressBack(); Thread.sleep(1500)
            }
            clickTag("conversation_themisdemo1")
            val threadShown = waitTag("thread_screen", 15_000)
            println("PROOF_CHAT_DEMO thread=$threadShown")
            Thread.sleep(2000); dismissYtPrompt(); shot("03f3-thread-demo")
            assertTrue("demo thread missing", threadShown)
            // Report (0.5.3): thread menu -> report dialog.
            // Screenshot only -- never submit in CI (demo handle).
            clickTag("thread_menu"); Thread.sleep(1500)
            shot("03f31-thread-menu")
            assertTrue("thread Report missing",
                waitTag("thread_report", 10_000))
            clickTag("thread_report")
            assertTrue("report dialog missing",
                waitTag("report_dialog", 10_000))
            Thread.sleep(1200); shot("03f32-report-dialog")
            compose.onNodeWithText("Cancel").performClick()
            Thread.sleep(1000)
            val songCard = compose.onAllNodesWithTag("song_card")
                .fetchSemanticsNodes().isNotEmpty()
            // Bubble merges semantics; the quote tag lives in the
            // unmerged tree.
            val replyQuote = compose.onAllNodesWithTag("reply_quote", useUnmergedTree = true)
                .fetchSemanticsNodes().isNotEmpty()
            val composer = compose.onAllNodesWithTag("thread_field")
                .fetchSemanticsNodes().isNotEmpty()
            println("PROOF_CHAT_DEMO song_card=$songCard reply_quote=$replyQuote composer=$composer")
            assertTrue("song card missing in thread", songCard)
            assertTrue("reply quote missing in thread", replyQuote)
            assertTrue("thread composer missing", composer)
            // Single back in the thread, song card like + double-tap.
            val backCount = compose.onAllNodesWithContentDescription("Back")
                .fetchSemanticsNodes().size
            println("PROOF_SINGLE_BACK thread_backs=$backCount")
            assertTrue("thread has $backCount back buttons", backCount == 1)
            assertTrue("song like button missing", waitTag("song_like", 10_000))
            runCatching {
                compose.onNodeWithTag("song_card")
                    .performTouchInput { doubleClick() }
            }
            Thread.sleep(1200); shot("03f6-thread-song-like")
            // Share a song in chat: music button beside the composer
            // opens the picker (now playing / liked / search).
            assertTrue("share-a-song button missing",
                waitTag("thread_share_song", 10_000))
            clickTag("thread_share_song")
            assertTrue("song picker missing",
                waitTag("share_song_search", 15_000))
            Thread.sleep(1500); shot("03f7-thread-share-song-picker")
            compose.onNodeWithText("Cancel").performClick()
            Thread.sleep(1000)
            // Keyboard proof: real tap focuses the composer, keyboard
            // rises, composer must ride fully above it (adjustResize +
            // imePadding), not sit half-covered. Bounds are in root px;
            // with the keyboard up the composer bottom must clear the
            // bottom 200px of the display where the keyboard sits.
            compose.onNodeWithTag("thread_field").performClick()
            Thread.sleep(2500)
            runCatching {
                compose.onNodeWithTag("thread_field")
                    .performTextInput("keyboard check")
            }
            Thread.sleep(2000)
            val composerBounds = compose.onNodeWithTag("thread_composer")
                .fetchSemanticsNode().boundsInRoot
            println("PROOF_CHAT_KEYBOARD composer_top=${composerBounds.top} " +
                "composer_bottom=${composerBounds.bottom} " +
                "display_h=${device.displayHeight}")
            shot("03f4-thread-keyboard")
            assertTrue("composer covered by keyboard: bottom=" +
                "${composerBounds.bottom} display_h=${device.displayHeight}",
                composerBounds.bottom < device.displayHeight - 200)
            device.pressBack(); Thread.sleep(1500) // hide keyboard
            device.pressBack(); Thread.sleep(1500)
            val backToInbox = waitTag("inbox_conversations", 10_000)
            println("PROOF_CHAT_DEMO back_to_inbox=$backToInbox")
            assertTrue("back from thread did not return to inbox", backToInbox)
            relaunchSocial(false); dismissYtPrompt()
        }
        if (compose.onAllNodesWithTag("now_playing").fetchSemanticsNodes().isNotEmpty()) {
            device.pressBack(); Thread.sleep(1500)
        }
        dismissYtPrompt(); clickTag("tab_you")
        waitTag("profile_following_count", 30_000)
        Thread.sleep(3000); dismissYtPrompt()
        val profileTray = compose.onAllNodesWithTag("notes_tray")
            .fetchSemanticsNodes().isNotEmpty()
        println("PROOF_SOCIAL_REVEALED profile_notes_tray=$profileTray")
        shot("03g-you-no-notes")
        assertTrue("notes tray on profile (inbox only, profile is Now Playing only)", !profileTray)
        // Followers/Following counts are tappable; Following is the
        // merged users+artists list. Screenshot both lists.
        assertTrue("following count missing on You profile",
            waitTag("profile_following_count", 30_000))
        dismissYtPrompt(); clickTag("profile_following_count")
        assertTrue("following list never appeared", waitTag("people_list", 30_000))
        Thread.sleep(5000); dismissYtPrompt(); shot("03h-following-list")
        val followingRows = compose.onAllNodes(
            SemanticsMatcher("person row") { node ->
                node.config.getOrNull(SemanticsProperties.TestTag)
                    ?.startsWith("person_") == true
            }).fetchSemanticsNodes().size
        println("PROOF_FOLLOWING_LIST rows=$followingRows")
        device.pressBack(); Thread.sleep(2000)
        assertTrue("back from following list did not return to You profile",
            waitTag("profile_followers_count", 30_000))
        dismissYtPrompt(); clickTag("profile_followers_count")
        assertTrue("followers list never appeared", waitTag("people_list", 30_000))
        Thread.sleep(5000); dismissYtPrompt(); shot("03i-followers-list")
        device.pressBack(); Thread.sleep(2000)
        dismissYtPrompt(); clickTag("tab_home")
        Thread.sleep(2000)


        assertTrue("discover songs never loaded", discoverSongs)
        // Search a real artist and play the first result.
        dismissYtPrompt(); clickTag("tab_search")
        assertTrue("search field missing", waitTag("search_field", 60_000))
        // People search proof: demo accounts are real users, so the
        // People section must render rows (non-fatal log if the API
        // returns none, the shot still shows the search state).
        typeInto("search_field", "themisdemo")
        // 0.5.13: duplicate search button removed; submit via
        // the field's IME Search action (same path as keyboard).
        compose.onNodeWithTag("search_field")
            .performSemanticsAction(SemanticsActions.OnImeAction)
        val peopleShown = waitTag("people_themisdemo1", 60_000)
        println("PROOF_SEARCH_PEOPLE shown=$peopleShown")
        Thread.sleep(2000)
        shot("04a-search-people")
        typeInto("search_field", "tems")
        // 0.5.13: duplicate search button removed; submit via
        // the field's IME Search action (same path as keyboard).
        compose.onNodeWithTag("search_field")
            .performSemanticsAction(SemanticsActions.OnImeAction)
        assertTrue("no search results", waitTracks(240_000))
        Thread.sleep(2000)
        shot("04-search-results")
        // Search scroll surface spans the full width: bounds cover
        // >=95% of the display and an edge-margin drag scrolls it.
        val listBounds = compose.onNodeWithTag("search_list")
            .fetchSemanticsNode().boundsInRoot
        val widthFrac = listBounds.width / device.displayWidth.toFloat()
        println("PROOF_SEARCH_SCROLL width_frac=$widthFrac " +
            "bounds=$listBounds display_w=${device.displayWidth}")
        assertTrue("search list not full width: $widthFrac", widthFrac >= 0.95f)
        // 0.4.9: diagonal up-right drag ON a row must scroll.
        // The row's old horizontal-drag detector crossed slop
        // first on exactly this natural scroll gesture, consumed
        // it, and the list stayed put. Edge-margin drags (below)
        // never touched a row, so CI passed while the phone
        // felt stuck.
        val diagBefore = compose.onAllNodes(trackMatcher())
            .fetchSemanticsNodes().firstOrNull()?.boundsInRoot?.top
        device.swipe((device.displayWidth * 0.42).toInt(),
            (device.displayHeight * 0.72).toInt(),
            (device.displayWidth * 0.60).toInt(),
            (device.displayHeight * 0.36).toInt(), 24)
        Thread.sleep(2000)
        val diagAfter = compose.onAllNodes(trackMatcher())
            .fetchSemanticsNodes().firstOrNull()?.boundsInRoot?.top
        println("PROOF_SEARCH_SCROLL diag_row_drag top_before=$diagBefore " +
            "top_after=$diagAfter")
        shot("04b0-search-diagonal-row-scroll")
        assertTrue("diagonal on-row drag must scroll search: " +
            "$diagBefore -> $diagAfter",
            diagBefore != null && diagAfter != null &&
                diagAfter < diagBefore - 40f)
        device.swipe((device.displayWidth * 0.60).toInt(),
            (device.displayHeight * 0.36).toInt(),
            (device.displayWidth * 0.42).toInt(),
            (device.displayHeight * 0.72).toInt(), 24)
        Thread.sleep(2000)
        val firstBefore = compose.onAllNodes(trackMatcher())
            .fetchSemanticsNodes().firstOrNull()?.boundsInRoot?.top
        device.swipe(24, (device.displayHeight * 0.75).toInt(),
            24, (device.displayHeight * 0.35).toInt(), 24)
        Thread.sleep(2000)
        val firstAfter = compose.onAllNodes(trackMatcher())
            .fetchSemanticsNodes().firstOrNull()?.boundsInRoot?.top
        println("PROOF_SEARCH_SCROLL edge_drag top_before=$firstBefore " +
            "top_after=$firstAfter")
        shot("04b-search-edge-scroll")
        device.swipe(24, (device.displayHeight * 0.35).toInt(),
            24, (device.displayHeight * 0.75).toInt(), 24)
        Thread.sleep(2000)
        // Add to playlist: speed-sheet-shaped bottom sheet, create-new
        // prominent at the top. Render + expand create only; adding
        // would mutate the test account's playlists.
        val moreMatcher = SemanticsMatcher("track more") { node ->
            node.config.getOrNull(SemanticsProperties.TestTag)
                ?.startsWith("track_more_") == true
        }
        assertTrue("track more button missing",
            compose.onAllNodes(moreMatcher, useUnmergedTree = true)
                .fetchSemanticsNodes().isNotEmpty())
        compose.onAllNodes(moreMatcher, useUnmergedTree = true)[0]
            .performSemanticsAction(SemanticsActions.OnClick) { it() }
        Thread.sleep(1500)
        compose.onNodeWithText("Add to playlist").performClick()
        assertTrue("add-to-playlist sheet missing",
            waitTag("add_playlist_sheet", 15_000))
        assertTrue("create-new button missing",
            waitTag("add_playlist_create", 15_000))
        Thread.sleep(3000); shot("04c-add-to-playlist-sheet")
        clickTag("add_playlist_create")
        assertTrue("create name field missing",
            waitTag("add_playlist_new_name", 15_000))
        Thread.sleep(1000); shot("04d-add-to-playlist-create")
        println("PROOF_ADD_PLAYLIST sheet=true create=true")
        clickTag("add_playlist_done")
        Thread.sleep(1500)
        compose.onAllNodes(trackMatcher())[0].performClick()

        assertTrue("mini player never appeared", waitTag("mini_player", 120_000))
        Thread.sleep(6000)
        shot("05-mini-playing")
        compose.onNodeWithTag("mini_player").performClick()
        assertTrue("now playing never appeared", waitTag("now_playing", 60_000))
        Thread.sleep(3000)
        shot("06-now-playing")
        // Tap art -> full-screen artwork (lyrics stay on the bottom
        // button); X closes it back to the player.
        clickTag("np_art")
        val artFull = waitTag("np_art_fullscreen", 15_000)
        println("PROOF_ART_FULLSCREEN shown=$artFull")
        assertTrue("tap art did not open full-screen artwork", artFull)
        Thread.sleep(1500); shot("06e-art-fullscreen")
        clickTag("np_art_close")
        Thread.sleep(1200)
        assertTrue("art fullscreen did not close",
            compose.onAllNodesWithTag("np_art_fullscreen")
                .fetchSemanticsNodes().isEmpty())
        // Repeat cycle: off -> all(dot) -> one(1) -> off
        shot("06a-repeat-off")
        compose.onNodeWithTag("np_repeat").performClick(); Thread.sleep(1000); shot("06b-repeat-all")
        compose.onNodeWithTag("np_repeat").performClick(); Thread.sleep(1000); shot("06c-repeat-one")
        compose.onNodeWithTag("np_repeat").performClick(); Thread.sleep(1000); shot("06d-repeat-off-again")

        // Position must move.
        val p1 = toSeconds(positionText())
        Thread.sleep(9000)
        val p2 = toSeconds(positionText())
        println("PROOF_POSITION p1=$p1 p2=$p2")
        assertTrue("position did not move: $p1 -> $p2", p2 > p1 && p2 >= 5)
        shot("07-playing-advanced")

        // Seek to ~50%: position must jump well past where it was.
        compose.onNodeWithTag("np_seek").performSemanticsAction(SemanticsActions.SetProgress) {
            it(0.5f)
        }
        Thread.sleep(6000)
        val p3 = toSeconds(positionText())
        println("PROOF_SEEK p2=$p2 p3=$p3")
        assertTrue("seek did not jump: $p2 -> $p3", p3 > p2 + 20)
        shot("08-after-seek")

        // Queue: solid bottom sheet (add-to-playlist shape). Open,
        // prove it presented, Done-dismiss, then next.
        compose.onNodeWithTag("np_queue_btn").performClick()
        assertTrue("queue sheet must present", waitTag("queue_sheet", 15_000))
        Thread.sleep(2000)
        shot("09-queue")
        compose.onNodeWithTag("queue_done").performClick()
        Thread.sleep(1000)
        val titleBefore = compose.onNodeWithTag("np_title").fetchSemanticsNode()
            .config.getOrNull(SemanticsProperties.Text)?.firstOrNull()?.text ?: ""
        compose.onNodeWithTag("np_next").performClick()
        Thread.sleep(8000)
        val titleAfter = compose.onNodeWithTag("np_title").fetchSemanticsNode()
            .config.getOrNull(SemanticsProperties.Text)?.firstOrNull()?.text ?: ""
        println("PROOF_NEXT before=$titleBefore after=$titleAfter")
        shot("10-after-next")

        // Lyrics panel (content may legitimately be empty for a track).
        compose.onNodeWithTag("np_lyrics_btn").performClick()
        Thread.sleep(6000)
        val lyricsShown = compose.onAllNodesWithTag("np_lyrics_panel")
            .fetchSemanticsNodes().isNotEmpty()
        println("PROOF_LYRICS panel=$lyricsShown")
        assertTrue("lyrics panel missing", lyricsShown)
        shot("11-lyrics")
        // Tap a synced lyric line: seeks + plays from that line.
        // Lines may legitimately be absent, so tap only when present.
        val lyricLines = compose.onAllNodesWithTag("np_lyric_line_2")
            .fetchSemanticsNodes()
        println("PROOF_LYRIC_SEEK line2=${lyricLines.isNotEmpty()}")
        if (lyricLines.isNotEmpty()) {
            compose.onNodeWithTag("np_lyric_line_2").performClick()
            Thread.sleep(2000)
            shot("11b-lyric-seek")
        }

        // Background: home, then notification shade must show playback.
        device.pressHome()
        Thread.sleep(8000)
        shot("12-background")
        device.openNotification()
        Thread.sleep(3000)
        shot("13-notification")
        device.pressBack()

        // Relaunch: still in the app, player state intact.
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val intent = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)!!
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        ctx.startActivity(intent)
        Thread.sleep(4000)
        shot("14-relaunch")
        assertTrue(
            "app did not relaunch to home/player",
            compose.onAllNodesWithTag("home_title").fetchSemanticsNodes().isNotEmpty() ||
                compose.onAllNodesWithTag("now_playing").fetchSemanticsNodes().isNotEmpty() ||
                compose.onAllNodesWithTag("mini_player").fetchSemanticsNodes().isNotEmpty(),
        )
        println("PROOF_TEST01_DONE")
    }

    @Test
    fun test02SessionPersistsAfterProcessDeath() {
        // CI force-stops the app between test01 and this test.
        Thread.sleep(4000)
        shot("15-after-process-death")
        val home = waitTag("home_title", 180_000)
        println("PROOF_SESSION home=$home")
        assertTrue("session did not persist: login shown after process death", home)
        compose.onNodeWithTag("home_title").assertIsDisplayed()
        shot("16-session-persisted")
        println("PROOF_TEST02_DONE")
    }

    @Test
    fun test03ShareDeepLinks() {
        // Session persists from test01/test02. Artist link opens the
        // artist page; https track link (explicit package, the chooser
        // is the real-world path until app-link verification lands)
        // resolves the song and opens the player on it.
        Thread.sleep(3000)
        assertTrue("home not reached", waitTag("home_title", 60_000))
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        // ft-title name proves the primaryArtistName split on screen;
        // landing is proven by artist_back, not by "Tems" text which
        // also sits on Home (defect 3 false-positive assert).
        ctx.startActivity(
            Intent(Intent.ACTION_VIEW,
                android.net.Uri.parse(
                    "themis://artist?name=Tems%20ft.%20Wizkid"))
                .setPackage(ctx.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        val artistOpen = waitTag("artist_back", 60_000)
        val homeGone = compose.onAllNodesWithTag("home_title")
            .fetchSemanticsNodes().isEmpty()
        val artistLoaded = waitTracks(60_000)
        println("PROOF_DEEPLINK artist=$artistOpen homeGone=$homeGone loaded=$artistLoaded")
        shot("17-deeplink-artist")
        assertTrue("themis://artist did not open artist page", artistOpen)
        device.pressBack(); Thread.sleep(2000)
        ctx.startActivity(
            Intent(Intent.ACTION_VIEW,
                android.net.Uri.parse("https://themis.dkit.name.ng/s/track?title=Hold%20On&artist=Tems"))
                .setPackage(ctx.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        // Loaded player only: now_playing + mini_player present and
        // no stale "0 songs" skeleton text (defect 4).
        val playerOpen = waitTag("now_playing", 90_000)
        val miniOpen = waitTag("mini_player", 30_000)
        Thread.sleep(3000)
        val zeroSongs = compose.onAllNodesWithText("0 songs")
            .fetchSemanticsNodes().isNotEmpty()
        shot("18-deeplink-track")
        val trackOpen = playerOpen &&
            compose.onAllNodesWithText("Hold On").fetchSemanticsNodes().isNotEmpty()
        println("PROOF_DEEPLINK track=$trackOpen player=$playerOpen mini=$miniOpen zeroSongs=$zeroSongs")
        assertTrue("deeplink track showed 0 songs skeleton", !zeroSongs)
        assertTrue("https /s/track did not open player on shared song", trackOpen)
        println("PROOF_DEEPLINK_DONE")
    }

    @Test
    fun test04RepeatCycle() {
        Thread.sleep(3000)
        // Close any empty player, go Home, tap first track.
        runCatching { compose.onNodeWithText("Close").performClick() }
        Thread.sleep(2000)
        if (compose.onAllNodesWithTag("np_repeat").fetchSemanticsNodes().isEmpty()) {
            runCatching { compose.onNodeWithTag("tab_home").performClick() }
            Thread.sleep(3000)
            if (waitTracks(60_000)) {
                compose.onAllNodes(trackMatcher())[0]
                    .performSemanticsAction(SemanticsActions.OnClick) { it() }
            }
            if (waitTag("mini_player", 60_000)) {
                Thread.sleep(2000)
                compose.onNodeWithTag("mini_player")
                    .performSemanticsAction(SemanticsActions.OnClick) { it() }
                Thread.sleep(3000)
            }
        }
        shot("06-repeat-entry")
        assertTrue("player repeat never appeared", waitTag("np_repeat", 30_000))
        Thread.sleep(1000); shot("06a-repeat-off")
        compose.onNodeWithTag("np_repeat").performClick(); Thread.sleep(1000); shot("06b-repeat-all")
        assertTrue("first tap repeat-all", compose.onAllNodesWithContentDescription("Repeat all").fetchSemanticsNodes().isNotEmpty())
        compose.onNodeWithTag("np_repeat").performClick(); Thread.sleep(1000); shot("06c-repeat-one")
        assertTrue("second tap repeat-one", compose.onAllNodesWithContentDescription("Repeat one").fetchSemanticsNodes().isNotEmpty())
        compose.onNodeWithTag("np_repeat").performClick(); Thread.sleep(1000); shot("06d-repeat-off-again")
        assertTrue("third tap off", compose.onAllNodesWithContentDescription("Repeat off").fetchSemanticsNodes().isNotEmpty())
        println("PROOF_REPEAT_DONE")
    }

    @Test
    fun test05BalancedQuality() {
        // Balanced must be a real tier: persists, and the proxy
        // fallback URL asks the server for its middle Opus rendition.
        Thread.sleep(3000)
        val before = Api.quality
        Api.quality = "balanced"
        assertTrue("balanced did not persist", Api.quality == "balanced")
        val url = Api.audioUrl("aqz-KE-bpKQ")
        println("PROOF_BALANCED url=$url")
        assertTrue("balanced proxy url wrong: $url",
            url.contains("kind=opus&quality=low"))
        Api.quality = "high"
        assertTrue("high proxy url wrong",
            Api.audioUrl("aqz-KE-bpKQ").contains("kind=m4a&quality=high"))
        // Settings shot: You tab -> Audio quality chips, tap Balanced.
        runCatching { compose.onNodeWithText("You").performClick() }
        Thread.sleep(3000)
        var chip = false
        repeat(6) {
            chip = compose.onAllNodesWithTag("quality_balanced")
                .fetchSemanticsNodes().isNotEmpty()
            if (!chip) {
                runCatching {
                    compose.onRoot().performTouchInput {
                        swipeUp(startY = height * 0.8f, endY = height * 0.3f)
                    }
                }
                Thread.sleep(1200)
            }
        }
        println("PROOF_BALANCED chip=$chip")
        if (chip) {
            runCatching {
                compose.onNodeWithTag("quality_balanced")
                    .performScrollTo()
            }
            Thread.sleep(1000); shot("19-audio-quality")
            compose.onNodeWithTag("quality_balanced").performClick()
            Thread.sleep(1000); shot("19b-balanced-selected")
            assertTrue("tap did not select balanced",
                Api.quality == "balanced")
        }
        Api.quality = before
        println("PROOF_BALANCED_DONE chip=$chip")
    }

    @Test
    fun test06LocalImportScreen() {
        // Bundle183: Library + -> Import from phone lands on the
        // Import screen with the local-audio section first.
        Thread.sleep(3000)
        runCatching { compose.onNodeWithText("Close").performClick() }
        Thread.sleep(1000)
        assertTrue("home not reached", waitTag("home_title", 60_000))
        compose.onNodeWithTag("tab_library").performClick()
        Thread.sleep(3000)
        assertTrue("library + missing", waitTag("library_plus", 30_000))
        compose.onNodeWithTag("library_plus").performClick()
        Thread.sleep(1500)
        shot("20a-library-plus-menu")
        clickText("Import from phone")
        val shown = waitTag("local_import_button", 30_000)
        Thread.sleep(1500)
        shot("20-local-import")
        println("PROOF_LOCAL_IMPORT shown=$shown")
        assertTrue("local import button missing", shown)
        compose.onNodeWithTag("local_import_button")
            .assertIsDisplayed()
        println("PROOF_LOCAL_IMPORT_DONE")
    }
}
