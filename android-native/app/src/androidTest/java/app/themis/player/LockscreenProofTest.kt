package app.themis.player

import android.app.WallpaperManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Lockscreen proof (CI emulator API 35, Xiaomi-shape 1200x2670):
 * the opt-in full-screen lock art path -- LockscreenArt.applyBitmap
 * -> WallpaperManager FLAG_LOCK -- is accepted by stock Android 15
 * and the lock wallpaper id actually changes. The CI script then
 * locks the device and screenshots the lockscreen.
 *
 * Honest limit: stock Android lockscreen, NOT HyperOS. Xiaomi
 * themes/SystemUI may still override on Excel's phone; only the
 * phone proves that.
 */
class LockscreenProofTest {

    @Test
    fun lockWallpaperSetAndIdChanges() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        Api.init(ctx)
        val wm = WallpaperManager.getInstance(ctx)
        assertTrue("wallpaper supported", wm.isWallpaperSupported)
        assertTrue("set wallpaper allowed", wm.isSetWallpaperAllowed)
        val before = wm.getWallpaperId(WallpaperManager.FLAG_LOCK)

        // Distinctive cover stand-in: black, silver ring + bars
        // (DJ-card language) so the lockscreen screenshot is
        // unmistakably this bitmap, full-bleed.
        val bmp = Bitmap.createBitmap(1200, 1200, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        canvas.drawColor(Color.BLACK)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            style = Paint.Style.STROKE
            strokeWidth = 10f
        }
        canvas.drawCircle(600f, 600f, 380f, paint)
        paint.style = Paint.Style.FILL
        for (i in 0 until 13) {
            val x = 360f + i * 40f
            val h = 120f + (if (i % 2 == 0) 90f else 30f)
            canvas.drawRect(x, 600f - h, x + 16f, 600f + h, paint)
        }

        val id = LockscreenArt.applyBitmap(ctx, bmp, "proof-lockscreen")
        assertTrue("setBitmap returned id=$id", id > 0)
        val after = wm.getWallpaperId(WallpaperManager.FLAG_LOCK)
        assertTrue("lock wallpaper id changed $before -> $after",
            after > 0 && after != before)
        Api.logProof("PROOF_LOCK ok api=${android.os.Build.VERSION.SDK_INT}" +
            " id=$after display=${ctx.resources.displayMetrics.widthPixels}" +
            "x${ctx.resources.displayMetrics.heightPixels}")
    }
}
