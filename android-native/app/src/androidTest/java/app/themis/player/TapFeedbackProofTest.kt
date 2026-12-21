package app.themis.player

import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileOutputStream

/**
 * Tap-feel proof (0.5.10-prepared): holding a finger on a pill and
 * on a plain clickable row must visibly change the pixels (soft
 * shrink only, no glow/box, PressFeedbackIndication / pressFeedback), and
 * releasing must still deliver exactly one click -- the press
 * observer never consumes the tap. Rest/pressed PNGs land in
 * externalFiles/proof for eyeballing beside the assert counts.
 */
@RunWith(AndroidJUnit4::class)
class TapFeedbackProofTest {
    @get:Rule
    val compose = createComposeRule()

    private fun save(name: String, bmp: android.graphics.Bitmap) {
        runCatching {
            val ctx = InstrumentationRegistry.getInstrumentation()
                .targetContext
            val dir = File(ctx.getExternalFilesDir(null), "proof")
                .apply { mkdirs() }
            FileOutputStream(File(dir, "$name.png")).use {
                bmp.compress(android.graphics.Bitmap.CompressFormat.PNG,
                    100, it)
            }
            println("PROOF_TAP_SHOT $name")
        }
    }

    private fun diffPixels(
        a: android.graphics.Bitmap,
        b: android.graphics.Bitmap,
    ): Int {
        // Shrink changes captured bounds (212->204 in CI): compare overlap.
        val w = minOf(a.width, b.width)
        val h = minOf(a.height, b.height)
        var diff = kotlin.math.abs(a.width - b.width) * h +
            kotlin.math.abs(a.height - b.height) * w
        for (y in 0 until h) {
            for (x in 0 until w) {
                val pa = a.getPixel(x, y)
                val pb = b.getPixel(x, y)
                val d = maxOf(
                    kotlin.math.abs(
                        android.graphics.Color.red(pa) -
                            android.graphics.Color.red(pb)),
                    kotlin.math.abs(
                        android.graphics.Color.green(pa) -
                            android.graphics.Color.green(pb)),
                    kotlin.math.abs(
                        android.graphics.Color.blue(pa) -
                            android.graphics.Color.blue(pb)),
                )
                if (d > 8) diff++
            }
        }
        return diff
    }

    @Test
    fun pressHoldChangesPixelsAndClickStillLands() {
        var pillClicks = 0
        var rowClicks = 0
        compose.setContent {
            CompositionLocalProvider(
                LocalIndication provides PressFeedbackIndication,
            ) {
                Box(
                    Modifier.background(Color.Black).padding(24.dp),
                ) {
                    Column {
                        PillBtn(
                            "Play all",
                            modifier = Modifier.testTag("tap_pill"),
                        ) { pillClicks++ }
                        Box(
                            Modifier.fillMaxWidth().height(56.dp)
                                .background(Color.Black)
                                .clickable { rowClicks++ }
                                .testTag("tap_row")
                                .padding(horizontal = 4.dp),
                        ) {
                            Text("Song row", color = Color.White)
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false

        // Pill: rest -> held -> released.
        val pill = compose.onNodeWithTag("tap_pill")
        val pillRest = pill.captureToImage().asAndroidBitmap()
        save("tap-pill-rest", pillRest)
        pill.performTouchInput { down(center) }
        compose.mainClock.advanceTimeBy(400)
        val pillHeld = pill.captureToImage().asAndroidBitmap()
        save("tap-pill-held", pillHeld)
        val pillDiff = diffPixels(pillRest, pillHeld)
        println("PROOF_TAP pill_diff_pixels=$pillDiff")
        assertTrue(
            "held pill must visibly change (shrink+haptic), diff=$pillDiff",
            pillDiff > 50,
        )
        pill.performTouchInput { up() }
        compose.mainClock.advanceTimeBy(500)
        assertEquals("pill click delivered exactly once", 1, pillClicks)

        // Row: indication alone (no pressFeedback) must shrink (no glow).
        val row = compose.onNodeWithTag("tap_row")
        val rowRest = row.captureToImage().asAndroidBitmap()
        save("tap-row-rest", rowRest)
        row.performTouchInput { down(center) }
        compose.mainClock.advanceTimeBy(400)
        val rowHeld = row.captureToImage().asAndroidBitmap()
        save("tap-row-held", rowHeld)
        val rowDiff = diffPixels(rowRest, rowHeld)
        println("PROOF_TAP row_diff_pixels=$rowDiff")
        assertTrue(
            "held row must visibly change (shrink), diff=$rowDiff",
            rowDiff > 200,
        )
        row.performTouchInput { up() }
        compose.mainClock.advanceTimeBy(500)
        assertEquals("row click delivered exactly once", 1, rowClicks)
        println("PROOF_TAP ok")
    }
}
