package app.themis.player

import android.content.Intent
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Opening-animation proof, run by ci-emulator-proof.sh before the
 * main proof: a frozen mid-frame must show, tap must skip it, and
 * the reduced-motion static frame must fade away on its own.
 */
@RunWith(AndroidJUnit4::class)
class SplashProofTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private fun launch(extras: Intent.() -> Unit): ActivityScenario<MainActivity> {
        val intent = Intent(
            ApplicationProvider.getApplicationContext(),
            MainActivity::class.java,
        ).apply(extras)
        return ActivityScenario.launch(intent)
    }

    private fun splashGone(timeoutMs: Long = 5_000): Boolean {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            if (compose.onAllNodesWithTag("opening_splash")
                    .fetchSemanticsNodes().isEmpty()
            ) return true
            Thread.sleep(200)
        }
        return false
    }

    @Test
    fun testSplashShowsAndTapSkips() {
        launch { putExtra("splash_proof_progress", 0.52f) }.use {
            compose.onNodeWithTag("opening_splash").assertIsDisplayed()
            println("PROOF_SPLASH_SHOWN")
            compose.onNodeWithTag("opening_splash").performClick()
            assertTrue("tap did not skip splash", splashGone())
            println("PROOF_SPLASH_TAP_SKIP")
        }
    }

    @Test
    fun testSplashReducedMotionFades() {
        launch { putExtra("splash_proof_reduced", true) }.use {
            compose.onNodeWithTag("opening_splash").assertIsDisplayed()
            println("PROOF_SPLASH_REDUCED_SHOWN")
            assertTrue("reduced-motion splash never faded", splashGone())
            println("PROOF_SPLASH_REDUCED_FADES")
        }
    }
}
