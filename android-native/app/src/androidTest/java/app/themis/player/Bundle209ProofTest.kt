package app.themis.player

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.view.View
import android.view.ViewGroup
import androidx.core.content.ContextCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileOutputStream

/**
 * Bundle209 proof (Android209 0.5.55/code87, iOS209 parity):
 *  1. Home widget (both sizes): previous-track button present,
 *     NO heart/like control anywhere in the widget tree.
 *     (Miniplayer heart is in-app Compose, untouched by design.)
 *  2. Lockscreen/notification small icon (ic_stat_themis, the
 *     drawable PlaybackService + Notifications set as smallIcon):
 *     renders as a circular THEMIS logo disc with the wave
 *     knocked out -- corners transparent, disc edge opaque,
 *     wave cut-out transparent inside. Never a square glyph.
 * Screenshots: proof/widget209-*.png, proof/stat-icon209.png.
 */
@RunWith(AndroidJUnit4::class)
class Bundle209ProofTest {

    private val ctx: Context
        get() = InstrumentationRegistry.getInstrumentation().targetContext

    private fun idsIn(root: View, out: MutableList<Int> = mutableListOf()): List<Int> {
        if (root.id != View.NO_ID) out += root.id
        if (root is ViewGroup) {
            for (i in 0 until root.childCount) idsIn(root.getChildAt(i), out)
        }
        return out
    }

    private fun renderWidget(small: Boolean, name: String): View {
        val density = ctx.resources.displayMetrics.density
        val w = ((if (small) 170 else 340) * density).toInt()
        val h = ((if (small) 170 else 120) * density).toInt()
        var root: View? = null
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            val parent = android.widget.FrameLayout(ctx)
            val view = NowPlayingWidget.buildViews(ctx, small).apply(ctx, parent)
            view.measure(
                View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY),
            )
            view.layout(0, 0, w, h)
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bmp))
            val dir = File(ctx.getExternalFilesDir(null), "proof").apply { mkdirs() }
            FileOutputStream(File(dir, "$name.png")).use {
                bmp.compress(Bitmap.CompressFormat.PNG, 100, it)
            }
            root = view
        }
        println("PROOF_209_SHOT $name")
        return root!!
    }

    @Test
    fun widgetHasPrevNoHeartAndStatIconCircular() {
        NowPlayingWidget.publishSnapshot(
            ctx, "Midnight City Lights", "THEMIS Proof Ensemble",
            isPlaying = true, cover = null,
        )
        for ((small, name) in listOf(false to "widget209-medium", true to "widget209-small")) {
            val ids = idsIn(renderWidget(small, name))
            assertTrue("$name: previous-track button missing",
                R.id.widget_prev in ids)
            assertTrue("$name: play button missing", R.id.widget_play in ids)
            assertTrue("$name: next button missing", R.id.widget_next in ids)
            val heartIds = ids.filter {
                runCatching {
                    ctx.resources.getResourceEntryName(it)
                }.getOrNull()?.contains("heart", ignoreCase = true) == true ||
                    runCatching {
                        ctx.resources.getResourceEntryName(it)
                    }.getOrNull()?.contains("like", ignoreCase = true) == true
            }
            assertEquals("$name: heart/like control present $heartIds",
                0, heartIds.size)
            println("PROOF_209_WIDGET $name prev=1 play=1 next=1 heart=0")
        }

        // Small icon alpha mask at 240px.
        val icon = ContextCompat.getDrawable(ctx, R.drawable.ic_stat_themis)
        assertTrue("ic_stat_themis missing", icon != null)
        val size = 240
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        icon!!.setBounds(0, 0, size, size)
        icon.draw(Canvas(bmp))
        fun alpha(x: Int, y: Int) = Color.alpha(bmp.getPixel(x, y))
        // Corners transparent => circular, not square.
        for ((x, y) in listOf(2 to 2, size - 3 to 2, 2 to size - 3,
            size - 3 to size - 3)) {
            assertTrue("corner ($x,$y) opaque alpha=${alpha(x, y)}: square icon",
                alpha(x, y) < 40)
        }
        // Disc edge midpoints opaque.
        for ((x, y) in listOf(size / 2 to 14, size / 2 to size - 15,
            14 to size / 2, size - 15 to size / 2)) {
            assertTrue("disc edge ($x,$y) transparent alpha=${alpha(x, y)}",
                alpha(x, y) > 200)
        }
        // Wave knock-out: transparent pixels inside the disc centre
        // band, and opaque disc pixels around them.
        var clearInside = 0
        var opaqueInside = 0
        for (y in size / 3 until 2 * size / 3) {
            for (x in size / 4 until 3 * size / 4) {
                if (alpha(x, y) < 40) clearInside++ else if (alpha(x, y) > 200) opaqueInside++
            }
        }
        assertTrue("wave cut-out missing clear=$clearInside", clearInside > 400)
        assertTrue("disc fill missing opaque=$opaqueInside", opaqueInside > 400)
        println("PROOF_209_STAT_ICON circular=1 clearInside=$clearInside opaqueInside=$opaqueInside")

        // Visual: icon white-on-dark + black-on-light side by side.
        val shot = Bitmap.createBitmap(720, 360, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(shot)
        canvas.drawRect(0f, 0f, 360f, 360f,
            android.graphics.Paint().apply { color = Color.rgb(0x12, 0x12, 0x12) })
        canvas.drawRect(360f, 0f, 720f, 360f,
            android.graphics.Paint().apply { color = Color.WHITE })
        icon.setBounds(60, 60, 300, 300)
        icon.draw(canvas)
        val black = ContextCompat.getDrawable(ctx, R.drawable.ic_stat_themis)!!
        black.setTint(Color.BLACK)
        black.setBounds(420, 60, 660, 300)
        black.draw(canvas)
        val dir = File(ctx.getExternalFilesDir(null), "proof").apply { mkdirs() }
        FileOutputStream(File(dir, "stat-icon209.png")).use {
            shot.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        println("PROOF_209_SHOT stat-icon209")
        println("PROOF_209_DONE")
    }
}
