package app.themis.player

import android.app.WallpaperManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Opt-in full-screen lock art (Settings, default OFF).
 *
 * Android has no app API for iOS-style full-screen (animated) lock
 * artwork: the lock screen shows the system media card at a size
 * the OS/OEM chooses (Xiaomi/HyperOS included; Spotify and YouTube
 * Music get the same small card there). The one legit full-screen
 * route is the lock wallpaper itself: WallpaperManager FLAG_LOCK.
 * That replaces the user's lock wallpaper with a STILL cover, so
 * it only ever runs behind the explicit Settings toggle.
 *
 * STOP-LOSS (0.5.58, Excel Dec 30): the old path captured the
 * original best-effort (runCatching, home-drawable fallback) and
 * overwrote anyway; on Android 13+ getWallpaperFile/drawable
 * need a storage permission that no longer exists, so capture
 * silently failed, the original was destroyed, and restore
 * clear()ed to the default/home wallpaper. Now:
 *  - apply ABORTS unless the original lock wallpaper is
 *    verifiably captured first (FLAG_LOCK file decoded, written
 *    to app storage, re-decoded from disk). The home drawable
 *    is NOT a valid capture (lock may differ from home).
 *  - On Android 13+ that capture is normally impossible, so
 *    apply effectively refuses there rather than destroy the
 *    user's wallpaper. That is deliberate; the Settings copy
 *    says so plainly.
 *  - Live wallpaper active -> refuse (never replace it).
 *  - Restore only ever setBitmap(captured original); never
 *    clear()/default. No verified original -> leave as-is.
 *  - Apply/restore/reconcile are serialized on one executor.
 *  - Restore on playback ended, queue cleared, toggle off,
 *    service destroy; reconcile ownership on app start.
 *  - If the user changed the lock wallpaper themselves since
 *    (id no longer ours), restore never stomps their choice.
 */
object LockscreenArt {
    @Volatile private var lastMediaId: String? = null
    @Volatile private var lastWallpaperId: Int = -1

    // Serializes every wallpaper mutation (apply/restore/
    // reconcile raced on separate daemon threads before).
    private val queue = Executors.newSingleThreadExecutor { r ->
        Thread(r, "themis-lock-art").apply { isDaemon = true }
    }

    private fun prefs(ctx: Context) =
        ctx.applicationContext.getSharedPreferences(
            "themis_lock_art", Context.MODE_PRIVATE)

    private fun originalFile(ctx: Context) =
        File(ctx.applicationContext.filesDir,
            "lock_wallpaper_original.png")

    /** The captured original, only if it verifiably exists and
     *  decodes. Null = no safe restore point. */
    private fun verifiedOriginal(ctx: Context): Bitmap? {
        val f = originalFile(ctx)
        if (!f.exists() || f.length() == 0L) return null
        val bmp = runCatching {
            BitmapFactory.decodeFile(f.absolutePath)
        }.getOrNull() ?: return null
        return if (bmp.width > 0 && bmp.height > 0) bmp else null
    }

    /** Capture the user's lock wallpaper before our first
     *  overwrite. Returns true only when a verified original is
     *  on disk afterwards. Already-owning with a verified
     *  original counts (re-apply keeps the same restore point). */
    private fun captureOriginal(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
            return false
        }
        val pr = prefs(ctx)
        if (pr.getBoolean("owns", false) &&
            verifiedOriginal(ctx) != null) return true
        val captured = runCatching {
            val wm = WallpaperManager.getInstance(ctx)
            // FLAG_LOCK file only. No home-drawable fallback:
            // restoring the home image over a different lock
            // image would itself destroy the user's pick.
            var bmp: Bitmap? = null
            wm.getWallpaperFile(WallpaperManager.FLAG_LOCK)
                ?.use { pfd ->
                    bmp = BitmapFactory.decodeFileDescriptor(
                        pfd.fileDescriptor)
                }
            val b = bmp ?: return@runCatching false
            if (b.width <= 0 || b.height <= 0) {
                return@runCatching false
            }
            FileOutputStream(originalFile(ctx)).use { out ->
                b.compress(Bitmap.CompressFormat.PNG, 100, out)
            }
            // Verifiable = re-decodes from our own storage.
            verifiedOriginal(ctx) != null
        }.getOrDefault(false)
        Api.logProof("lock art capture verified=$captured")
        return captured
    }

    /** No song / toggle off / service gone: put the user's own
     *  lock wallpaper back. Only when the current lock wallpaper
     *  is still ours -- a manual change by the user wins. Never
     *  clear()/default: without a verified original we leave
     *  the wallpaper exactly as it is. */
    fun restoreOriginal(ctx: Context, reason: String) {
        val appCtx = ctx.applicationContext
        queue.execute {
            runCatching {
                if (Build.VERSION.SDK_INT <
                    Build.VERSION_CODES.N) return@runCatching
                val pr = prefs(appCtx)
                if (!pr.getBoolean("owns", false)) {
                    return@runCatching
                }
                val wm = WallpaperManager.getInstance(appCtx)
                val oursId = pr.getInt("wallpaper_id", -1)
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
                val bmp = verifiedOriginal(appCtx)
                if (bmp == null) {
                    // Old-build damage or corrupt capture. Do
                    // NOT clear to default/home (that was the
                    // bug); leave the current wallpaper alone
                    // and keep ownership so reconcile can retry.
                    Api.logProof("lock art restore ABORTED " +
                        "($reason): no verified original, " +
                        "wallpaper left untouched")
                    return@runCatching
                }
                if (!wm.isSetWallpaperAllowed) {
                    Api.logProof("lock art restore ABORTED " +
                        "($reason): set not allowed")
                    return@runCatching
                }
                wm.setBitmap(bmp, null, true,
                    WallpaperManager.FLAG_LOCK)
                pr.edit().putBoolean("owns", false)
                    .remove("wallpaper_id").apply()
                lastMediaId = null
                lastWallpaperId = -1
                Api.logProof("lock art original restored ($reason)")
            }.onFailure {
                Api.logProof("lock art restore failed " +
                    it.javaClass.simpleName)
            }
        }
    }

    /** App-start reconcile: drop stale ownership when the user
     *  replaced our wallpaper themselves; restore when the
     *  toggle is off but we still own the lock wallpaper
     *  (process died before toggle-off restore ran). A loaded/
     *  paused song keeps its art -- playback paths own that. */
    fun reconcile(ctx: Context) {
        val appCtx = ctx.applicationContext
        queue.execute {
            runCatching {
                if (Build.VERSION.SDK_INT <
                    Build.VERSION_CODES.N) return@runCatching
                val pr = prefs(appCtx)
                if (!pr.getBoolean("owns", false)) {
                    return@runCatching
                }
                val wm = WallpaperManager.getInstance(appCtx)
                val oursId = pr.getInt("wallpaper_id", -1)
                val currentId = runCatching {
                    wm.getWallpaperId(WallpaperManager.FLAG_LOCK)
                }.getOrDefault(-1)
                if (oursId >= 0 && currentId >= 0 &&
                    currentId != oursId) {
                    pr.edit().putBoolean("owns", false)
                        .remove("wallpaper_id").apply()
                    lastMediaId = null
                    lastWallpaperId = -1
                    Api.logProof("lock art reconcile: user " +
                        "wallpaper wins, ownership dropped")
                    return@runCatching
                }
                if (!Api.lockArtWallpaper) {
                    restoreOriginal(appCtx, "reconcile-toggle-off")
                }
            }.onFailure {
                Api.logProof("lock art reconcile failed " +
                    it.javaClass.simpleName)
            }
        }
    }

    fun applyIfEnabled(ctx: Context, artworkUri: String?, mediaId: String?) {
        if (!Api.lockArtWallpaper) return
        if (mediaId.isNullOrBlank()) {
            // No song: art must not persist -- restore original.
            restoreOriginal(ctx, "no-song")
            return
        }
        if (artworkUri.isNullOrBlank()) return
        // Same track skipped only while our wallpaper is still
        // the lock wallpaper. If the user (or another app)
        // changed it, pause/resume/metadata re-asserts the
        // cover instead of staying stale.
        if (mediaId == lastMediaId && lastWallpaperId >= 0 &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
            runCatching {
                WallpaperManager.getInstance(ctx)
                    .getWallpaperId(WallpaperManager.FLAG_LOCK)
            }.getOrDefault(-1) == lastWallpaperId) return
        lastMediaId = mediaId
        val appCtx = ctx.applicationContext
        queue.execute {
            runCatching {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) {
                    return@runCatching
                }
                val bmp = Api.client.newCall(
                    Request.Builder().url(artworkUri).build())
                    .execute().use { resp ->
                        if (!resp.isSuccessful) null
                        else resp.body?.byteStream()?.use {
                            BitmapFactory.decodeStream(it)
                        }
                    } ?: return@runCatching
                if (applyBitmap(appCtx, bmp, mediaId) < 0) {
                    // Refused (no verified capture / live
                    // wallpaper): allow a retry on the next
                    // transition instead of pinning lastMediaId.
                    lastMediaId = null
                }
            }.onFailure {
                // Never let wallpaper work touch playback; allow a
                // retry on the next transition of the same track.
                lastMediaId = null
                Api.logProof("lock art wallpaper failed ${it.javaClass.simpleName}")
            }
        }
    }

    /** Synchronous core (fetch path runs it on the serial queue;
     *  LockscreenProofTest calls it directly). Returns the new
     *  lock-wallpaper id, or -1 when refused: wallpaper not
     *  allowed, live wallpaper active, or the original could
     *  not be verifiably captured first (normal on Android
     *  13+, where capture needs a dead permission). */
    fun applyBitmap(ctx: Context, bmp: Bitmap, mediaId: String): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return -1
        val wm = WallpaperManager.getInstance(ctx)
        if (!wm.isWallpaperSupported || !wm.isSetWallpaperAllowed) {
            Api.logProof("lock art wallpaper not allowed")
            return -1
        }
        if (runCatching { wm.wallpaperInfo }.getOrNull() != null) {
            Api.logProof("lock art REFUSED: live wallpaper active")
            return -1
        }
        if (!captureOriginal(ctx)) {
            Api.logProof("lock art REFUSED: original not " +
                "verifiably captured, wallpaper untouched")
            return -1
        }
        val dm = ctx.resources.displayMetrics
        val full = centreCropToAspect(bmp, dm.widthPixels, dm.heightPixels)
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
