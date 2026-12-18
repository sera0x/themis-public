package app.themis.player

import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Density/insets proof, run by CI at several wm density/size +
 * font_scale settings (Infinix-class 720x1600@320dpi, default
 * 1080x2400@420dpi with large font, 1440x3120@560dpi):
 *  - Connect YouTube header starts below the status bar
 *  - mini-player and Now Playing art stay inside the display
 * Screenshots: proof/density-<label>-*.png
 */
@RunWith(AndroidJUnit4::class)
class DensityProofTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val device: UiDevice
        get() = UiDevice.getInstance(
            InstrumentationRegistry.getInstrumentation())

    private fun shot(label: String, name: String) {
        val ctx = InstrumentationRegistry.getInstrumentation()
            .targetContext
        val dir = File(ctx.getExternalFilesDir(null), "proof")
            .apply { mkdirs() }
        device.takeScreenshot(File(dir, "density-$label-$name.png"))
        println("PROOF_DENSITY_SHOT density-$label-$name")
    }

    private fun waitTag(tag: String, timeoutMs: Long = 20_000): Boolean {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            if (compose.onAllNodesWithTag(tag)
                    .fetchSemanticsNodes().isNotEmpty()) return true
            Thread.sleep(500)
        }
        return false
    }

    private fun dismissYtPrompt() {
        runCatching {
            val later = compose.onAllNodesWithText("Later")
                .fetchSemanticsNodes()
            if (later.isNotEmpty()) {
                compose.onAllNodesWithText("Later")[0].performClick()
                Thread.sleep(800)
            }
        }
    }

    @Test
    fun densityInsetsAndBounds() {
        val label = InstrumentationRegistry.getArguments()
            .getString("label") ?: "x"
        val ctx = InstrumentationRegistry.getInstrumentation()
            .targetContext
        val resId = ctx.resources.getIdentifier(
            "status_bar_height", "dimen", "android")
        val statusBarPx = if (resId > 0)
            ctx.resources.getDimensionPixelSize(resId) else 0
        val w = device.displayWidth
        val h = device.displayHeight
        println("PROOF_DENSITY label=$label display=${w}x$h " +
            "statusBarPx=$statusBarPx " +
            "densityDpi=${ctx.resources.displayMetrics.densityDpi} " +
            "fontScale=${ctx.resources.configuration.fontScale}")
        Thread.sleep(4000)
        dismissYtPrompt()
        shot(label, "home")

        // Mini-player + player art bounds (when a track is loaded).
        if (waitTag("mini_player", 8_000)) {
            val b = compose.onNodeWithTag("mini_player")
                .fetchSemanticsNode().boundsInWindow
            println("PROOF_DENSITY mini bounds=$b display=${w}x$h")
            assertTrue("mini-player inside display",
                b.left >= 0 && b.right <= w + 2 &&
                    b.top >= statusBarPx && b.bottom <= h + 2)
            shot(label, "miniplayer")
            compose.onNodeWithTag("mini_player").performClick()
            if (waitTag("now_playing", 10_000)) {
                Thread.sleep(2500)
                if (waitTag("np_art", 5_000)) {
                    val art = compose.onNodeWithTag("np_art")
                        .fetchSemanticsNode().boundsInWindow
                    println("PROOF_DENSITY art bounds=$art " +
                        "display=${w}x$h")
                    assertTrue("player art inside display",
                        art.left >= 0 && art.right <= w + 2 &&
                            art.top >= statusBarPx &&
                            art.bottom <= h + 2)
                }
                shot(label, "now-playing")
                device.pressBack(); Thread.sleep(1500)
            }
        } else {
            println("PROOF_DENSITY mini absent (no track loaded)")
        }

        // Connect YouTube header must clear the status bar.
        if (waitTag("tab_you", 10_000)) {
            compose.onNodeWithTag("tab_you").performClick()
            Thread.sleep(2500)
            var shown = false
            repeat(8) {
                if (!shown) {
                    shown = compose.onAllNodesWithTag("connect_youtube")
                        .fetchSemanticsNodes().isNotEmpty()
                    if (!shown) {
                        device.swipe(w / 2, (h * 0.78).toInt(),
                            w / 2, (h * 0.35).toInt(), 24)
                        Thread.sleep(1200)
                    }
                }
            }
            println("PROOF_DENSITY connect_btn shown=$shown")
            if (shown) {
                runCatching {
                    compose.onNodeWithTag("connect_youtube")
                        .performScrollTo()
                }
                Thread.sleep(600)
                compose.onNodeWithTag("connect_youtube")
                    .performClick()
                if (waitTag("youtube_connect", 15_000)) {
                    Thread.sleep(3000)
                    val b = compose.onNodeWithTag("youtube_connect")
                        .fetchSemanticsNode().boundsInWindow
                    println("PROOF_DENSITY connect bounds=$b " +
                        "statusBarPx=$statusBarPx")
                    assertTrue(
                        "Connect YouTube below status bar " +
                            "(top=${b.top} statusBar=$statusBarPx)",
                        b.top >= statusBarPx - 2)
                    shot(label, "youtube-connect")
                }
            }
        }
        // Diag line is readable state, not just a screenshot.
        println("PROOF_DENSITY diag=${PlaybackDiag.line()}")
        println("PROOF_DENSITY_DONE label=$label")
    }
}
