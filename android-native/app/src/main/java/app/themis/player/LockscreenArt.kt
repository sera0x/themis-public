package app.themis.player

import android.app.WallpaperManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream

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
 *
 * Persistence rule (Excel Dec 30): the art wallpaper persists
 * while a song is loaded (paused included); when there is NO
 * song (queue cleared/ended, service destroyed, toggle off) the
 * user's original lock wallpaper is restored. The original is
 * captured to app-private storage before the first overwrite and
 * ownership is persisted, so restore still works after process
 * death. If the user changed the lock wallpaper themselves since
 * (id no longer ours), restore never stomps their choice.
 */
object LockscreenArt {
    @Volatile private var lastMediaId: String? = null
    @Volatile private var lastWallpaperId: Int = -1

    private fun prefs(ctx: Context) =
        ctx.applicationContext.getSharedPreferences(
            "themis_lock_art", Context.MODE_PRIVATE)

    private fun originalFile(ctx: Context) =
        File(ctx.applicationContext.filesDir,
            "lock_wallpaper_original.png")

    /** Capture the user's lock wallpaper before our first
     *  overwrite. No-op when we already own the lock wallpaper
     *  (original already saved) or capture is impossible. */
    private fun captureOriginal(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        val pr = prefs(ctx)
        if (pr.getBoolean("owns", false) &&
            originalFile(ctx).exists()) return
        runCatching {
            val wm = WallpaperManager.getInstance(ctx)
            var bmp: Bitmap? = null
            // FLAG_LOCK file first; home drawable as fallback
            // (many OEMs mirror lock = home).
            wm.getWallpaperFile(WallpaperManager.FLAG_LOCK)?.use { pfd ->
                bmp = BitmapFactory.decodeFileDescriptor(
                    pfd.fileDescriptor)
            }
            if (bmp == null) {
                val d = wm.drawable
                if (d != null && d.intrinsicWidth > 0 &&
                    d.intrinsicHeight > 0) {
                    bmp = Bitmap.createBitmap(d.intrinsicWidth,
                        d.intrinsicHeight, Bitmap.Config.ARGB_8888)
                    val canvas = android.graphics.Canvas(bmp!!)
                    d.setBounds(0, 0, canvas.width, canvas.height)
                    d.draw(canvas)
                }
            }
            val b = bmp ?: return@runCatching
            FileOutputStream(originalFile(ctx)).use { out ->
                b.compress(Bitmap.CompressFormat.PNG, 100, out)
            }
            Api.logProof("lock art original captured " +
                "${b.width}x${b.height}")
        }.onFailure {
            Api.logProof("lock art capture failed " +
                it.javaClass.simpleName)
        }
    }

    /** No song / toggle off / service gone: put the user's own
     *  lock wallpaper back. Only when the current lock wallpaper
     *  is still ours -- a manual change by the user wins. */
    fun restoreOriginal(ctx: Context, reason: String) {
        val appCtx = ctx.applicationContext
        Thread {
            runCatching {
                if (Build.VERSION.SDK_INT <
                    Build.VERSION_CODES.N) return@runCatching
                val pr = prefs(appCtx)
                val oursId = pr.getInt("wallpaper_id", -1)
                if (!pr.getBoolean("owns", false)) return@runCatching
                val wm = WallpaperManager.getInstance(appCtx)
                val currentId = runCatching {
                    wm.getWallpaperId(WallpaperManager.FLAG_LOCK)
                }.getOrDefault(-1)
                if (oursId >= 0 && currentId >= 0 &&
                    currentId != oursId) {
                    // User changed it themselves: drop ownership,
                    // never stomp their pick.
                    pr.edit().putBoolean("owns", false)
                        .remove("wallpaper_id").apply()
                    lastMediaId = null
                    lastWallpaperId = -1
                    Api.logProof("lock art restore skipped " +
                        "($reason): user wallpaper wins")
                    return@runCatching
                }
                val f = originalFile(appCtx)
                val bmp = if (f.exists())
                    BitmapFactory.decodeFile(f.absolutePath)
                else null
                if (bmp != null && wm.isSetWallpaperAllowed) {
                    wm.setBitmap(bmp, null, true,
                        WallpaperManager.FLAG_LOCK)
                    Api.logProof("lock art original restored ($reason)")
                } else {
                    // No captured original: clear lock override
                    // back to the home wallpaper.
                    runCatching { wm.clear(WallpaperManager.FLAG_LOCK) }
                    Api.logProof("lock art cleared to home ($reason)")
                }
                pr.edit().putBoolean("owns", false)
                    .remove("wallpaper_id").apply()
                lastMediaId = null
                lastWallpaperId = -1
            }.onFailure {
                Api.logProof("lock art restore failed " +
                    it.javaClass.simpleName)
            }
        }.apply { isDaemon = true }.start()
    }

    fun applyIfEnabled(ctx: Context, artworkUri: String?, mediaId: String?) {
        if (!Api.lockArtWallpaper) return
        if (mediaId.isNullOrBlank()) {
            // No song: art must not persist -- restore original.
            restoreOriginal(ctx, "no-song")
            return
        }
        if (artworkUri.isNullOrBlank()) return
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
        captureOriginal(ctx)
        val id = wm.setBitmap(full, null, true, WallpaperManager.FLAG_LOCK)
        lastWallpaperId = id
        prefs(ctx).edit().putBoolean("owns", true)
            .putInt("wallpaper_id", id).apply()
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
