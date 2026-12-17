package app.themis.player

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.os.Build
import android.util.Log
import android.util.SizeF
import android.widget.RemoteViews
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.MoreExecutors
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream

/**
 * Home-screen Now Playing widget — the Android mirror of the iOS
 * THEMISNowPlayingWidget (small + medium): cover, title, artist and
 * previous / play-pause / next, black background, white accent.
 *
 * State channel: PlaybackService publishes a snapshot (title, artist,
 * artwork URL, isPlaying) into SharedPreferences plus the cover JPEG
 * into filesDir on every track transition and play/pause flip, then
 * calls updateAll(). The widget itself only reads that snapshot, so
 * it renders instantly and keeps showing the last track after the
 * service dies — same contract as the iOS keychain snapshot.
 *
 * Controls: the buttons broadcast back here; we connect a
 * MediaController to PlaybackService's MediaSession and drive the
 * real player. That works with the app UI dead (the bind starts the
 * service); with an empty queue there is nothing to control, so a
 * tap opens the app instead of doing nothing.
 */
class NowPlayingWidget : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context))
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val action = intent.action ?: return
        if (action != ACTION_TOGGLE && action != ACTION_NEXT && action != ACTION_PREV) return
        val pending = goAsync()
        val appCtx = context.applicationContext
        val token = SessionToken(appCtx, ComponentName(appCtx, PlaybackService::class.java))
        val future = MediaController.Builder(appCtx, token).buildAsync()
        future.addListener({
            try {
                val controller = future.get()
                if (controller.mediaItemCount == 0) {
                    // Nothing loaded (fresh boot / service was killed):
                    // open the app so the tap still does something.
                    appCtx.startActivity(
                        Intent(appCtx, MainActivity::class.java)
                            .addFlags(
                                Intent.FLAG_ACTIVITY_NEW_TASK or
                                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                                    Intent.FLAG_ACTIVITY_CLEAR_TOP
                            )
                    )
                } else {
                    when (action) {
                        ACTION_TOGGLE ->
                            if (controller.isPlaying) controller.pause()
                            else controller.play()
                        ACTION_NEXT -> controller.seekToNextMediaItem()
                        ACTION_PREV ->
                            if (controller.currentPosition > 3_000) controller.seekTo(0)
                            else controller.seekToPreviousMediaItem()
                    }
                    // Optimistic snapshot so the glyph flips on tap;
                    // the service listener republishes the truth.
                    publish(appCtx, controller)
                }
                runCatching { MediaController.releaseFuture(future) }
            } catch (t: Throwable) {
                Log.w(TAG, "widget control $action failed", t)
            } finally {
                pending.finish()
            }
        }, MoreExecutors.directExecutor())
    }

    companion object {
        private const val TAG = "THEMIS_WIDGET"
        const val ACTION_TOGGLE = "app.themis.player.widget.TOGGLE"
        const val ACTION_NEXT = "app.themis.player.widget.NEXT"
        const val ACTION_PREV = "app.themis.player.widget.PREV"

        private const val PREFS = "themis_widget"
        private const val KEY_TITLE = "title"
        private const val KEY_ARTIST = "artist"
        private const val KEY_PLAYING = "playing"
        private const val KEY_ARTWORK_URL = "artwork_url"
        private const val COVER_FILE = "widget_cover.jpg"

        /** Snapshot the player into prefs + refresh every widget.
         *  Called by PlaybackService on transition / play-pause, and
         *  by the control path above. Safe from any thread. */
        fun publish(context: Context, player: Player, playingOverride: Boolean? = null) {
            val item = player.currentMediaItem
            val meta = item?.mediaMetadata
            val title = meta?.title?.toString()?.takeIf { it.isNotBlank() }
            val artist = cleanArtistName(meta?.artist?.toString())
                .takeIf { it.isNotBlank() }
            val artworkUrl = meta?.artworkUri?.toString()
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val prevUrl = prefs.getString(KEY_ARTWORK_URL, null)
            val edit = prefs.edit().putBoolean(KEY_PLAYING, playingOverride ?: player.isPlaying)
            // Keep the last snapshot when the queue empties (service
            // teardown) instead of blanking the widget.
            if (title != null) {
                edit.putString(KEY_TITLE, title)
                    .putString(KEY_ARTIST, artist ?: "")
                    .putString(KEY_ARTWORK_URL, artworkUrl)
            }
            edit.apply()
            updateAll(context)
            if (title != null && artworkUrl != null && artworkUrl != prevUrl) {
                fetchCover(context.applicationContext, artworkUrl)
            }
        }

        /** Seed a snapshot directly (proof host / preview). */
        fun publishSnapshot(
            context: Context,
            title: String,
            artist: String,
            isPlaying: Boolean,
            cover: Bitmap?,
        ) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString(KEY_TITLE, title)
                .putString(KEY_ARTIST, artist)
                .putBoolean(KEY_PLAYING, isPlaying)
                .putString(KEY_ARTWORK_URL, null)
                .apply()
            if (cover != null) {
                runCatching {
                    FileOutputStream(File(context.filesDir, COVER_FILE)).use {
                        cover.compress(Bitmap.CompressFormat.JPEG, 90, it)
                    }
                }
            }
            updateAll(context)
        }

        fun updateAll(context: Context) {
            val mgr = AppWidgetManager.getInstance(context)
            val ids = mgr.getAppWidgetIds(
                ComponentName(context, NowPlayingWidget::class.java)
            )
            if (ids.isEmpty()) return
            val views = buildViews(context)
            for (id in ids) mgr.updateAppWidget(id, views)
        }

        /** Cover rides through the same OkHttp client (cookie jar) as
         *  the API layer; /artwork may need the session. Downscaled
         *  to 480px so the RemoteViews bitmap stays well under the
         *  Binder transaction limit. */
        private fun fetchCover(context: Context, url: String) {
            Thread {
                runCatching {
                    Api.init(context)
                    val req = Request.Builder().url(url).build()
                    Api.client.newCall(req).execute().use { resp ->
                        if (!resp.isSuccessful) return@use
                        val bytes = resp.body?.bytes() ?: return@use
                        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                            ?: return@use
                        val scaled = scaleTo(bmp, 480)
                        FileOutputStream(File(context.filesDir, COVER_FILE)).use {
                            scaled.compress(Bitmap.CompressFormat.JPEG, 88, it)
                        }
                        // Only refresh if this is still the current track.
                        val now = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                            .getString(KEY_ARTWORK_URL, null)
                        if (now == url) updateAll(context)
                    }
                }.onFailure { Log.w(TAG, "cover fetch failed", it) }
            }.start()
        }

        private fun scaleTo(bmp: Bitmap, maxPx: Int): Bitmap {
            val m = maxOf(bmp.width, bmp.height)
            if (m <= maxPx) return bmp
            val r = maxPx.toFloat() / m
            return Bitmap.createScaledBitmap(
                bmp, (bmp.width * r).toInt(), (bmp.height * r).toInt(), true
            )
        }

        private fun loadCover(context: Context): Bitmap? {
            val f = File(context.filesDir, COVER_FILE)
            if (!f.exists()) return null
            return runCatching { BitmapFactory.decodeFile(f.absolutePath) }.getOrNull()
        }

        /** Rounded-corner copy: RemoteViews ImageViews cannot clip. */
        private fun rounded(bmp: Bitmap, radiusPx: Float): Bitmap {
            val out = Bitmap.createBitmap(bmp.width, bmp.height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(out)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            val rect = RectF(0f, 0f, bmp.width.toFloat(), bmp.height.toFloat())
            canvas.clipPath(Path().apply { addRoundRect(rect, radiusPx, radiusPx, Path.Direction.CW) })
            canvas.drawBitmap(bmp, 0f, 0f, paint)
            return out
        }

        // Glyphs are drawn, not vector resources: RemoteViews vector
        // support is OEM-flaky, a bitmap always renders.
        private fun glyph(context: Context, kind: String, color: Int, sizeDp: Float): Bitmap {
            val density = context.resources.displayMetrics.density
            val s = (sizeDp * density).toInt().coerceAtLeast(8)
            val bmp = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                this.color = color
                style = Paint.Style.FILL
            }
            val u = s / 24f // 24-unit grid, Material icon proportions
            fun triangle(x0: Float, x1: Float) {
                canvas.drawPath(Path().apply {
                    moveTo(x0 * u, 5f * u); lineTo(x1 * u, 12f * u); lineTo(x0 * u, 19f * u)
                    close()
                }, paint)
            }
            fun bar(x: Float) = canvas.drawRect(x * u, 5f * u, (x + 3.2f) * u, 19f * u, paint)
            when (kind) {
                "play" -> triangle(7f, 19f)
                "pause" -> { bar(6.2f); bar(14.6f) }
                "next" -> { triangle(5f, 15f); bar(16.4f) }
                "prev" -> {
                    bar(4.4f)
                    canvas.drawPath(Path().apply {
                        moveTo(19f * u, 5f * u); lineTo(9f * u, 12f * u); lineTo(19f * u, 19f * u)
                        close()
                    }, paint)
                }
            }
            return bmp
        }

        private fun controlIntent(context: Context, action: String, requestCode: Int): PendingIntent {
            val intent = Intent(context, NowPlayingWidget::class.java).setAction(action)
            return PendingIntent.getBroadcast(
                context, requestCode, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun openAppIntent(context: Context): PendingIntent {
            val intent = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            return PendingIntent.getActivity(
                context, 10, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /** One size's RemoteViews. [small] = iOS systemSmall (cover as
         *  background, text + controls over a bottom gradient);
         *  otherwise iOS systemMedium (cover left, PLAYING/PAUSED,
         *  title, artist, controls). */
        fun buildViews(context: Context, small: Boolean): RemoteViews {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val title = prefs.getString(KEY_TITLE, null)?.takeIf { it.isNotBlank() }
                ?: "Nothing playing"
            val artist = prefs.getString(KEY_ARTIST, null)?.takeIf { it.isNotBlank() }
                ?: "Open THEMIS"
            val playing = prefs.getBoolean(KEY_PLAYING, false)
            val cover = loadCover(context)
            val density = context.resources.displayMetrics.density

            val views = RemoteViews(
                context.packageName,
                if (small) R.layout.widget_now_playing_small else R.layout.widget_now_playing,
            )
            views.setTextViewText(R.id.widget_title, title)
            views.setTextViewText(R.id.widget_artist, artist)
            if (!small) {
                views.setTextViewText(
                    R.id.widget_status, if (playing) "PLAYING" else "PAUSED"
                )
            }
            if (cover != null) {
                val shown = if (small) cover else rounded(cover, 12f * density)
                views.setImageViewBitmap(R.id.widget_cover, shown)
            }
            views.setImageViewBitmap(
                R.id.widget_prev, glyph(context, "prev", Color.WHITE, if (small) 20f else 24f)
            )
            views.setImageViewBitmap(
                R.id.widget_next, glyph(context, "next", Color.WHITE, if (small) 20f else 24f)
            )
            views.setImageViewBitmap(
                R.id.widget_play,
                glyph(context, if (playing) "pause" else "play", Color.BLACK, if (small) 16f else 20f),
            )
            views.setOnClickPendingIntent(R.id.widget_prev, controlIntent(context, ACTION_PREV, 1))
            views.setOnClickPendingIntent(R.id.widget_play, controlIntent(context, ACTION_TOGGLE, 2))
            views.setOnClickPendingIntent(R.id.widget_next, controlIntent(context, ACTION_NEXT, 3))
            views.setOnClickPendingIntent(R.id.widget_root, openAppIntent(context))
            return views
        }

        /** Size-aware views: launchers pick small under ~200dp wide,
         *  medium above. Pre-API-31 gets the medium layout (the
         *  min size in the provider info keeps it usable). */
        fun buildViews(context: Context): RemoteViews {
            return if (Build.VERSION.SDK_INT >= 31) {
                RemoteViews(
                    mapOf(
                        SizeF(110f, 110f) to buildViews(context, small = true),
                        SizeF(250f, 110f) to buildViews(context, small = false),
                    )
                )
            } else {
                buildViews(context, small = false)
            }
        }
    }
}
