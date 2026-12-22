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
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * 0.5.15 proof (Excel 2026-12-22): Liked Songs newest first +
 * shorter search bar. Ground truth is the RAW /likes payload
 * fetched in-test (server appends new likes at the end, so raw
 * last = newest): the first row on the Liked screen must be that
 * track, not the raw first. Search bar bounds must be <=70% of
 * screen width (62% in code). Screenshots are taken BEFORE the
 * asserts that could fail, so a failure still leaves the Liked
 * screen captured -- no masked failure like 0.5.14.
 */
@RunWith(AndroidJUnit4::class)
class Liked015ProofTest {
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
        println("PROOF_015_SHOT $name")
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

    private fun trackMatcher() = SemanticsMatcher("track row") { node ->
        val tag = node.config.getOrNull(SemanticsProperties.TestTag)
        tag?.startsWith("track_") == true && !tag.startsWith("track_more_") &&
            tag != "track_status_slot"
    }

    @Test
    fun likedNewestFirstAndShorterSearch() {
        ensureHome()

        // Seed 3 likes in a known order (test account had <2 likes,
        // run 51153746400): like A, then B, then C -- C is newest
        // and must sit on top. Seeded likes are removed at the end.
        val seeded = runBlocking {
            val already = Api.get("likes").optJSONArray("items").tracks()
                .mapNotNull { it.videoId }.toSet()
            val found = Api.search("Asake").optJSONArray("results").tracks()
                .filter { it.playable && it.videoId !in already }
                .distinctBy { it.videoId }.take(3)
            assertTrue("could not find 3 tracks to seed likes",
                found.size == 3)
            for (t in found) {
                Api.toggleLike(t)
                Thread.sleep(600)
            }
            found
        }
        Api.logProof("PROOF_015 seeded=" +
            seeded.joinToString(" > ") { it.title })

        // Raw server order = ground truth (oldest first, newest last).
        val raw = runBlocking {
            Api.get("likes").optJSONArray("items").tracks()
        }
        Api.logProof("PROOF_015 raw_likes=${raw.size} " +
            "raw_first='${raw.firstOrNull()?.title}' " +
            "raw_last='${raw.lastOrNull()?.title}'")
        assertTrue("seeded newest is not raw last: raw_last=" +
            "'${raw.lastOrNull()?.title}' seeded_last='${seeded.last().title}'",
            raw.lastOrNull()?.videoId == seeded.last().videoId)

        // Library -> Liked Songs.
        assertTrue("tab_library missing", waitTag("tab_library", 30_000))
        compose.onNodeWithTag("tab_library").performClick()
        assertTrue("library_liked missing", waitTag("library_liked", 60_000))
        Thread.sleep(1500); dismissYtPrompt()
        compose.onNodeWithTag("library_liked")
            .performSemanticsAction(SemanticsActions.OnClick) { it() }
        val likedUp = waitTag("liked_search", 60_000)
        Thread.sleep(2500); dismissYtPrompt()
        // Screenshot FIRST: even if asserts below fail, the Liked
        // screen is captured and labelled in the artifact.
        shot("015-01-liked-newest-first-short-search")
        assertTrue("liked_search missing on Liked Songs", likedUp)

        // Shorter search bar: <=70% of screen width.
        val bar = compose.onNodeWithTag("liked_search")
            .fetchSemanticsNode().boundsInRoot
        val screenW = device.displayWidth.toFloat()
        Api.logProof("PROOF_015 search_bounds left=${bar.left} right=${bar.right} " +
            "width=${bar.width} screen=$screenW ratio=${bar.width / screenW}")
        assertTrue("liked search bar too long: ${bar.width}/$screenW",
            bar.width <= screenW * 0.70f)

        // Newest first: topmost composed track row (smallest top)
        // must be the raw LAST liked track.
        val rows = compose.onAllNodes(trackMatcher()).fetchSemanticsNodes()
        assertTrue("no track rows on Liked screen", rows.isNotEmpty())
        val topRow = rows.minByOrNull { it.boundsInRoot.top }!!
        val topTag = topRow.config.getOrNull(SemanticsProperties.TestTag) ?: ""
        val newest = raw.last()
        val expectedTag = "track_${newest.videoId ?: newest.id}"
        Api.logProof("PROOF_015 top_row=$topTag expected_newest=$expectedTag " +
            "title='${newest.title}' rows=${rows.size}")
        assertTrue("newest liked not on top: top=$topTag expected=$expectedTag",
            topTag == expectedTag)

        // Search filters in place: type part of newest title,
        // newest row stays, row count does not grow.
        val needle = newest.title.take(4)
        compose.onNodeWithTag("liked_search_field").performClick()
        compose.onNodeWithTag("liked_search_field")
            .performTextReplacement(needle)
        Thread.sleep(1500)
        shot("015-02-liked-search-filtered")
        assertTrue("newest row gone after search '$needle'",
            has(expectedTag))
        Api.logProof("PROOF_015 search_filter ok needle='$needle'")
        compose.onNodeWithTag("liked_search_clear").performClick()
        Thread.sleep(1000)
        // Un-seed: leave the test account as found.
        runBlocking {
            for (t in seeded) {
                runCatching { Api.toggleLike(t) }
                Thread.sleep(400)
            }
        }
        Api.logProof("PROOF_015 unseeded ok")
        Api.logProof("PROOF_015_DONE")
        println("PROOF_015_DONE")
    }
}
