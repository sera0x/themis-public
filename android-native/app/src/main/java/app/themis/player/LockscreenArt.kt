package app.themis.player

import android.app.WallpaperManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import okhttp3.Request

/**
 * Opt-in full-screen lock art (Settings, default OFF).
 *
 * Android has no app API for iOS-style full-screen (animated) lock
 * artwork: the lock screen shows the system media card at a size
 * the OS/OEM chooses (Xiaomi/HyperOS included; Spotify and YouTube
 * Music get the same small card there). The one legit full-screen
 * route is the lock wallpaper itself: WallpaperManager FLAG_LOCK.
 * That replaces the user's lock wallpaper with a STILL cover, so
 * it only ever runs behind the explicit Settings toggle, and the
 * toggle copy says how to undo it. Animated lock art would need a
 * live-wallpaper service the user picks in the system chooser --
 * separate feature, not bundled here.
 */
object LockscreenArt {
    @Volatile private var lastMediaId: String? = null
    @Volatile private var lastWallpaperId: Int = -1

    fun applyIfEnabled(ctx: Context, artworkUri: String?, mediaId: String?) {
        if (!Api.lockArtWallpaper) return
        if (artworkUri.isNullOrBlank() || mediaId.isNullOrBlank()) return
        // Bundle200 re-assert: same track is skipped only while
        // our wallpaper is still the lock wallpaper. If the user
        // (or another app) changed it, pause/resume/metadata
        // re-asserts the cover instead of staying square/stale.
        if (mediaId == lastMediaId && lastWallpaperId >= 0 &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
            runCatching {
                WallpaperManager.getInstance(ctx)
                    .getWallpaperId(WallpaperManager.FLAG_LOCK)
            }.getOrDefault(-1) == lastWallpaperId) return
        lastMediaId = mediaId
        val appCtx = ctx.applicationContext
        Thread {
            runCatching {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return@runCatching
                val bmp = Api.client.newCall(
                    Request.Builder().url(artworkUri).build())
                    .execute().use { resp ->
                        if (!resp.isSuccessful) null
                        else resp.body?.byteStream()?.use {
                            BitmapFactory.decodeStream(it)
                        }
                    } ?: return@runCatching
                applyBitmap(appCtx, bmp, mediaId)
            }.onFailure {
                // Never let wallpaper work touch playback; allow a
                // retry on the next transition of the same track.
                lastMediaId = null
                Api.logProof("lock art wallpaper failed ${it.javaClass.simpleName}")
            }
        }.apply { isDaemon = true }.start()
    }

    /** Synchronous core (fetch path runs it on a daemon thread;
     *  LockscreenProofTest calls it directly on the API 35 /
     *  Xiaomi-shape emulator). Returns the new lock-wallpaper id,
     *  or -1 when the OS refuses. */
    fun applyBitmap(ctx: Context, bmp: Bitmap, mediaId: String): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return -1
        val dm = ctx.resources.displayMetrics
        val full = centreCropToAspect(bmp, dm.widthPixels, dm.heightPixels)
        val wm = WallpaperManager.getInstance(ctx)
        if (!wm.isWallpaperSupported || !wm.isSetWallpaperAllowed) {
            Api.logProof("lock art wallpaper not allowed")
            return -1
        }
        val id = wm.setBitmap(full, null, true, WallpaperManager.FLAG_LOCK)
        lastWallpaperId = id
        Api.logProof("lock art wallpaper set id=$id media=$mediaId")
        return id
    }

    /** Centre-crop (fill, never stretch) to the screen aspect, then
     *  cap the long edge so setBitmap stays cheap on low-end phones. */
    private fun centreCropToAspect(src: Bitmap, w: Int, h: Int): Bitmap {
        if (w <= 0 || h <= 0) return src
        val target = w.toFloat() / h.toFloat()
        val cur = src.width.toFloat() / src.height.toFloat()
        val cropped = if (cur > target) {
            val cw = (src.height * target).toInt().coerceIn(1, src.width)
            Bitmap.createBitmap(src, (src.width - cw) / 2, 0, cw, src.height)
        } else {
            val ch = (src.width / target).toInt().coerceIn(1, src.height)
            Bitmap.createBitmap(src, 0, (src.height - ch) / 2, src.width, ch)
        }
        val maxEdge = 1440
        val longEdge = maxOf(cropped.width, cropped.height)
        if (longEdge <= maxEdge) return cropped
        val scale = maxEdge.toFloat() / longEdge
        return Bitmap.createScaledBitmap(cropped,
            (cropped.width * scale).toInt().coerceAtLeast(1),
            (cropped.height * scale).toInt().coerceAtLeast(1), true)
    }
}
