package app.themis.player

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.drawable.AdaptiveIconDrawable
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.io.FileOutputStream

/**
 * Launcher-icon proof: the installed app icon must resolve to a real
 * adaptive icon (black background + wave foreground), never the
 * legacy PNG shrunk onto a launcher backplate. Renders the masked
 * icon the way a circle-mask launcher shows it and saves it into
 * the proof screenshots dir for visual check.
 */
@RunWith(AndroidJUnit4::class)
class IconProofTest {
    @Test
    fun testAdaptiveLauncherIcon() {
        val ctx = ApplicationProvider.getApplicationContext<Context>()
        val icon = ctx.packageManager.getApplicationIcon(ctx.packageName)
        assertTrue(
            "launcher icon is ${icon.javaClass.simpleName}, not adaptive",
            icon is AdaptiveIconDrawable,
        )
        val adaptive = icon as AdaptiveIconDrawable
        assertNotNull("adaptive background missing", adaptive.background)
        assertNotNull("adaptive foreground missing", adaptive.foreground)
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            assertNotNull("monochrome layer missing", adaptive.monochrome)
        }

        val size = 432
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        // Adaptive layers are 108dp, launchers mask the centre 72dp:
        // scale so the centre viewport fills the bitmap, then circle-mask.
        val scale = size / 288f
        canvas.scale(scale, scale)
        canvas.translate(-72f, -72f)
        adaptive.setBounds(0, 0, 432, 432)
        adaptive.draw(canvas)
        val maskPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN)
        }
        val circle = Path().apply {
            addCircle(size / 2f, size / 2f, size / 2f, Path.Direction.CW)
        }
        val maskBmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        Canvas(maskBmp).drawPath(circle, Paint(Paint.ANTI_ALIAS_FLAG))
        canvas.setMatrix(android.graphics.Matrix())
        canvas.drawBitmap(maskBmp, 0f, 0f, maskPaint)

        var white = 0
        var black = 0
        for (y in 0 until size step 4) {
            for (x in 0 until size step 4) {
                val p = bmp.getPixel(x, y)
                if (Color.alpha(p) > 200) {
                    if (Color.red(p) > 200) white++ else if (Color.red(p) < 30) black++
                }
            }
        }
        assertTrue("wave mark not visible (white=$white)", white > 200)
        assertTrue("black background not filling mask (black=$black)", black > 2000)
        assertEquals("corner outside mask must be transparent", 0, Color.alpha(bmp.getPixel(2, 2)))
        val edge = bmp.getPixel(size / 2, 6)
        assertTrue("top edge inside mask must be black, no border/backplate", Color.red(edge) < 30)

        val dir = File(ctx.getExternalFilesDir(null), "proof").apply { mkdirs() }
        FileOutputStream(File(dir, "launcher-icon.png")).use {
            bmp.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        println("PROOF_ICON_ADAPTIVE white=$white black=$black")
    }
}
