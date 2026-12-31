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
import android.net.Uri
import android.os.Bundle
import android.widget.RemoteViews
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

/**
 * Home-screen Now Playing widget — THEMIS's own dark vinyl
 * design (bundle203, not a Spotify copy): the cover is the
 * centre label of a black vinyl disc with grooves, on the
 * #121212 THEMIS tile with the THEMIS wordmark, B/W controls
 * (play is a dark raised disc, never a white Spotify circle).
 * Small + medium share the vinyl; medium puts it left.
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
 * service).
 *
 * Resume parity (iOS THEMISResumeWidget: a tap always plays the
 * last track): publish() also persists the queue (window around the
 * current index), index and position. With an empty queue -- fresh
 * boot, process death, service killed while paused -- toggle
 * restores that queue at the saved position and plays; next/prev
 * restore at the neighbouring track. Only with nothing saved at
 * all does a tap open the app. Opening the app reloads the same
 * snapshot paused (restoreSaved), so the mini-player shows the
 * now-playing track ready to resume, never autoplay.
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

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        // Resize between small/medium re-renders immediately instead
        // of waiting for the next track transition.
        appWidgetManager.updateAppWidget(appWidgetId, buildViews(context))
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
                    // Empty queue (fresh boot / process death / killed
                    // while paused): resume the saved last queue.
                    // Toggle = saved index+position; next/prev step
                    // from the saved index. Nothing saved -> open app.
                    val resumed = restoreSaved(
                        appCtx, controller, play = true,
                        indexDelta = when (action) {
                            ACTION_NEXT -> 1
                            ACTION_PREV -> -1
                            else -> 0
                        },
                    )
                    if (resumed) {
                        publish(appCtx, controller, playingOverride = true)
                    } else {
                        appCtx.startActivity(
                            Intent(appCtx, MainActivity::class.java)
                                .addFlags(
                                    Intent.FLAG_ACTIVITY_NEW_TASK or
                                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                                        Intent.FLAG_ACTIVITY_CLEAR_TOP
                                )
                        )
                    }
                } else {
                    when (action) {
                        ACTION_TOGGLE -> when {
                            controller.isPlaying -> controller.pause()
                            // Played out: restart the last track.
                            controller.playbackState == Player.STATE_ENDED -> {
                                controller.seekTo(
                                    controller.currentMediaItemIndex, 0)
                                controller.prepare()
                                controller.play()
                            }
                            else -> controller.play()
                        }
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
        // Main executor, not directExecutor: the listener
        // drives/reads the controller (player), which is
        // main-looper confined -- 0.5.58 threading audit.
        }, androidx.core.content.ContextCompat
            .getMainExecutor(appCtx))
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
        private const val KEY_QUEUE = "queue_json"
        private const val KEY_INDEX = "queue_index"
        private const val KEY_POSITION = "position_ms"
        private const val KEY_VIDEO_ID = "video_id"
        private const val KEY_SAVED_AT = "saved_at_ms"
        private const val COVER_FILE = "widget_cover.jpg"

        /** Snapshot the player into prefs + refresh every widget.
         *  Called by PlaybackService on transition / play-pause, and
         *  by the control path above. MAIN THREAD ONLY: reads
         *  the player, which throws off the application looper
         *  (0.5.58 audit; every caller is main). */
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
            // teardown) instead of blanking the widget -- that saved
            // queue is exactly what a widget tap resumes.
            if (title != null && player.mediaItemCount > 0) {
                edit.putString(KEY_TITLE, title)
                    .putString(KEY_ARTIST, artist ?: "")
                    .putString(KEY_ARTWORK_URL, artworkUrl)
                    .putString(KEY_VIDEO_ID, item.mediaId)
                // A pending resume seek protects the saved
                // position: restore sits at 0 while loading and
                // must not overwrite where the song actually was
                // (force-close position loss, 0.5.21).
                val pending = ResumeSeekState.pending
                val pos = player.currentPosition.coerceAtLeast(0)
                if (pending?.id != item.mediaId ||
                    !ResumePolicy.protectsSavedPos(
                        pending?.targetPosMs, pos)) {
                    edit.putLong(KEY_POSITION, pos)
                }
                saveQueue(edit, player)
            }
            // commit(), not apply(): apply() is an async disk
            // write and a force-close loses it, reverting the
            // resume position to the last flushed snapshot --
            // the track transition at ~0 (0.5.21). Publish runs
            // on transitions / play-pause, never per second.
            edit.putLong(KEY_SAVED_AT, System.currentTimeMillis())
                .commit()
            if (title != null && artworkUrl.isNullOrBlank() && prevUrl != null) {
                runCatching {
                    File(context.filesDir, COVER_FILE).delete()
                }
            }
            // buildViews decodes the cover file and draws the
            // 480px vinyl (x2 sizes on API 31+): never on main,
            // where publish() runs at every transition.
            val appCtx = context.applicationContext
            Thread { updateAll(appCtx) }
                .apply { isDaemon = true }.start()
            if (title != null && artworkUrl != null && artworkUrl != prevUrl) {
                fetchCover(context.applicationContext, artworkUrl)
            }
        }

        /** Persist a window of the queue around the current index
         *  (10 back, 40 forward -- prefs stay small) with everything
         *  needed to rebuild the exact MediaItems: uri, metadata and
         *  the track_json extra the app UI rebuilds its queue from. */
        private fun saveQueue(
            edit: android.content.SharedPreferences.Editor, player: Player,
        ) {
            val count = player.mediaItemCount
            if (count == 0) return
            val idx = player.currentMediaItemIndex.coerceIn(0, count - 1)
            val from = maxOf(0, idx - 10)
            val to = minOf(count, idx + 41)
            val arr = JSONArray()
            for (i in from until to) {
                val it = player.getMediaItemAt(i)
                val m = it.mediaMetadata
                arr.put(JSONObject()
                    .put("media_id", it.mediaId)
                    .put("uri", it.localConfiguration?.uri?.toString() ?: "")
                    .put("title", m.title?.toString() ?: "")
                    .put("artist", m.artist?.toString() ?: "")
                    .put("album", m.albumTitle?.toString() ?: "")
                    .put("artwork", m.artworkUri?.toString() ?: "")
                    .put("track_json",
                        m.extras?.getString("track_json") ?: ""))
            }
            edit.putString(KEY_QUEUE, arr.toString())
                .putInt(KEY_INDEX, idx - from)
        }

        /** Position-only snapshot (service ticker / teardown): keeps
         *  resume honest without re-rendering the widget. */
        private var lastPositionCommit: Pair<String?, Long>? =
            null

        fun publishPosition(context: Context, player: Player) {
            if (player.mediaItemCount == 0) return
            val pos = player.currentPosition.coerceAtLeast(0)
            // 5s ticker calls this forever while the service
            // lives; a paused, unmoved position needs no
            // synchronous disk commit on main.
            val commitKey = player.currentMediaItem?.mediaId to pos
            if (!player.isPlaying &&
                lastPositionCommit == commitKey) return
            lastPositionCommit = commitKey
            val pending = ResumeSeekState.pending
            val id = player.currentMediaItem?.mediaId
            val edit = context.getSharedPreferences(
                PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_PLAYING, player.isPlaying)
                .putLong(KEY_SAVED_AT, System.currentTimeMillis())
            // Never overwrite the saved resume position with the
            // restore load's 0 while its seek is pending.
            if (pending?.id != id ||
                !ResumePolicy.protectsSavedPos(
                    pending?.targetPosMs, pos)) {
                edit.putLong(KEY_POSITION, pos)
            }
            // commit(): a force-close must not lose the position
            // (apply() did -- 0.5.21). Called on the 5 s ticker,
            // pause and seek, never per frame.
            edit.commit()
            PlaybackDiag.resumeSavedPosMs =
                context.getSharedPreferences(PREFS,
                    Context.MODE_PRIVATE)
                    .getLong(KEY_POSITION, 0L)
        }

        /** Reload the saved last queue into [player]. [play] true =
         *  widget tap (plays, stepping [indexDelta] from the saved
         *  index); false = app open (paused at saved position).
         *  Returns false when nothing resumable is saved. */
        fun restoreSaved(
            context: Context, player: Player, play: Boolean,
            indexDelta: Int = 0,
        ): Boolean {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_QUEUE, null) ?: return false
            val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return false
            if (arr.length() == 0) return false
            val items = ArrayList<MediaItem>(arr.length())
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                val uri = o.optStr("uri")
                if (uri.isBlank()) continue
                val trackJson = o.optStr("track_json")
                // Downloaded songs restore from disk, so the widget
                // resumes offline even if the saved proxy uri's
                // session token has aged out.
                Downloads.init(context)
                val mediaId = o.optStr("media_id")
                val local = Downloads.localFile(mediaId)
                    ?: LocalImports.localFile(mediaId)
                // Bundle187 cold restore device-first: rebuild a
                // FRESH /audio URI (fresh session token) instead
                // of the saved one. PlaybackService's
                // ResolvingDataSource intercepts /audio and
                // resolves on-device first, proxy last resort --
                // a saved stale-token/direct URI bypassed that
                // and sat dead in a bot-wall wave ("only
                // downloaded songs play"). Local files stay local;
                // a missing local import never reaches the server.
                val restoredUri = local?.let { Uri.fromFile(it) }
                    ?: if (LocalImports.isLocal(mediaId))
                        Uri.parse("file:///dev/null")
                    else if (mediaId.isNotBlank())
                        Uri.parse(Api.audioUrl(mediaId))
                    else Uri.parse(uri)
                items += MediaItem.Builder()
                    .setMediaId(mediaId)
                    .setUri(restoredUri)
                    .setMediaMetadata(MediaMetadata.Builder()
                        .setTitle(o.optStr("title"))
                        .setArtist(o.optStr("artist"))
                        .setAlbumTitle(o.optStr("album")
                            .ifBlank { null })
                        // Bundle186 Vevo discard: saved artwork URL
                        // may point at cached Vevo JPEG; bust it.
                        .setArtworkUri(o.optStr("artwork")
                            .ifBlank { null }?.let {
                                Uri.parse(if (it.contains("/artwork?") &&
                                    !it.contains("v=vevo1"))
                                    "$it&v=vevo1" else it)
                            })
                        .setExtras(Bundle().apply {
                            if (trackJson.isNotBlank())
                                putString("track_json", trackJson)
                        })
                        .build())
                    .build()
            }
            if (items.isEmpty()) return false
            val savedIdx = prefs.getInt(KEY_INDEX, 0)
            val idx = (savedIdx + indexDelta).coerceIn(0, items.size - 1)
            // Stepping to a neighbour starts it from 0; resuming the
            // same track keeps the saved position (unless it had
            // effectively finished, then restart it).
            val durMs = runCatching {
                JSONObject(arr.optJSONObject(savedIdx)
                    ?.optStr("track_json").orEmpty())
                    .optLong("duration_ms", 0L)
            }.getOrDefault(0L)
            val pos = ResumePolicy.targetPos(
                prefs.getLong(KEY_POSITION, 0L), durMs, indexDelta)
            // Prepare at 0 and seek AFTER READY (0.5.21):
            // setMediaItems(startPosition) seeked the progressive
            // stream before prepare, the seek error hit the
            // service's seek-to-0 fallback, and the song restarted
            // from the beginning after a frozen load. The pending
            // seek is applied + verified by PlaybackService; play
            // intent is held until it lands so no start blip.
            if (play) {
                // Widget tap is an explicit claim like an in-app
                // tap (0.5.21 cold-claim parity).
                ExplicitClaimState.register(
                    items[idx].mediaId, musicActiveAtTap = false,
                    System.currentTimeMillis())
            }
            val pending = ResumeSeekState.register(
                items[idx].mediaId, pos, play,
                System.currentTimeMillis())
            player.setMediaItems(items, idx, 0L)
            player.prepare()
            if (pending == null && play) player.play()
            else player.pause()
            PlaybackDiag.resumeRestored++
            PlaybackDiag.resumeSavedPosMs = pos
            PlaybackDiag.save(context)
            Log.i(TAG, "restoreSaved n=${items.size} idx=$idx " +
                "pos=$pos play=$play pendingSeek=${pending != null}")
            Api.logProof("resume restore idx=$idx pos=$pos " +
                "play=$play id=${items[idx].mediaId}")
            return true
        }

        /** Sign-out: the saved last track is account data. */
        fun clear(context: Context) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().clear().apply()
            runCatching { File(context.filesDir, COVER_FILE).delete() }
            updateAll(context)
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
                .remove(KEY_QUEUE).remove(KEY_INDEX)
                .remove(KEY_POSITION).remove(KEY_VIDEO_ID)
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
                        // Bounds-first sampled decode: never
                        // materialise 1280px art to shrink it
                        // to the 480px widget bitmap.
                        val bounds = BitmapFactory.Options()
                            .apply { inJustDecodeBounds = true }
                        BitmapFactory.decodeByteArray(
                            bytes, 0, bytes.size, bounds)
                        var sample = 1
                        while (maxOf(bounds.outWidth, bounds.outHeight) /
                            (sample * 2) >= 480
                        ) sample *= 2
                        val bmp = BitmapFactory.decodeByteArray(
                            bytes, 0, bytes.size,
                            BitmapFactory.Options()
                                .apply { inSampleSize = sample },
                        ) ?: return@use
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

        /** Bundle203 vinyl: black disc, concentric grooves, the
         *  cover as the round centre label, spindle hole, one
         *  soft highlight arc. No cover = B/W label (white disc
         *  label, black spindle). Paused dims the label. Drawn
         *  as one bitmap: RemoteViews cannot layer/clip. */
        private fun vinyl(cover: Bitmap?, playing: Boolean): Bitmap {
            val s = 480
            val out = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(out)
            val c = s / 2f
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            // Disc + rim.
            paint.color = Color.rgb(10, 10, 10)
            canvas.drawCircle(c, c, c - 2f, paint)
            paint.style = Paint.Style.STROKE
            paint.color = Color.argb(70, 255, 255, 255)
            paint.strokeWidth = 2f
            canvas.drawCircle(c, c, c - 3f, paint)
            // Grooves.
            var r = c * 0.94f
            var i = 0
            while (r > c * 0.40f) {
                paint.color = Color.argb(
                    if (i % 3 == 0) 46 else 26, 255, 255, 255)
                paint.strokeWidth = if (i % 3 == 0) 2.4f else 1.4f
                canvas.drawCircle(c, c, r, paint)
                r -= s * 0.022f; i++
            }
            // Highlight arc (light catching the vinyl).
            paint.color = Color.argb(38, 255, 255, 255)
            paint.strokeWidth = s * 0.05f
            paint.strokeCap = Paint.Cap.ROUND
            canvas.drawArc(
                RectF(c * 0.22f, c * 0.22f, c * 1.78f, c * 1.78f),
                200f, 70f, false, paint)
            paint.strokeCap = Paint.Cap.BUTT
            // Centre label = cover, circle-cropped.
            val labelR = c * 0.38f
            if (cover != null) {
                canvas.save()
                canvas.clipPath(Path().apply {
                    addCircle(c, c, labelR, Path.Direction.CW)
                })
                val side = minOf(cover.width, cover.height)
                canvas.drawBitmap(cover,
                    android.graphics.Rect(
                        (cover.width - side) / 2,
                        (cover.height - side) / 2,
                        (cover.width + side) / 2,
                        (cover.height + side) / 2),
                    RectF(c - labelR, c - labelR,
                        c + labelR, c + labelR),
                    Paint(Paint.ANTI_ALIAS_FLAG))
                canvas.restore()
                if (!playing) {
                    paint.style = Paint.Style.FILL
                    paint.color = Color.argb(90, 0, 0, 0)
                    canvas.drawCircle(c, c, labelR, paint)
                }
            } else {
                paint.style = Paint.Style.FILL
                paint.color = Color.WHITE
                canvas.drawCircle(c, c, labelR, paint)
            }
            paint.style = Paint.Style.STROKE
            paint.color = Color.argb(90, 255, 255, 255)
            paint.strokeWidth = 2f
            canvas.drawCircle(c, c, labelR, paint)
            // Spindle hole.
            paint.style = Paint.Style.FILL
            paint.color = Color.rgb(18, 18, 18)
            canvas.drawCircle(c, c, s * 0.028f, paint)
            paint.style = Paint.Style.STROKE
            paint.color = Color.argb(120, 255, 255, 255)
            canvas.drawCircle(c, c, s * 0.028f, paint)
            return out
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

        /** One size's RemoteViews. Bundle203 vinyl both sizes:
         *  small = vinyl over title/artist/controls on the dark
         *  tile; medium = vinyl left, THEMIS status, title,
         *  artist, controls right. */
        fun buildViews(context: Context, small: Boolean): RemoteViews {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val title = prefs.getString(KEY_TITLE, null)?.takeIf { it.isNotBlank() }
                ?: "Nothing playing"
            val artist = prefs.getString(KEY_ARTIST, null)?.takeIf { it.isNotBlank() }
                ?: "Open THEMIS"
            val playing = prefs.getBoolean(KEY_PLAYING, false)
            val cover = loadCover(context)

            val views = RemoteViews(
                context.packageName,
                if (small) R.layout.widget_now_playing_small else R.layout.widget_now_playing,
            )
            views.setTextViewText(R.id.widget_title, title)
            views.setTextViewText(R.id.widget_artist, artist)
            views.setTextViewText(
                R.id.widget_status,
                if (playing) "THEMIS \u00b7 PLAYING"
                else "THEMIS \u00b7 PAUSED"
            )
            // Bundle203: vinyl disc with cover label, always
            // (B/W label fallback when no cover yet).
            views.setImageViewBitmap(
                R.id.widget_cover, vinyl(cover, playing))
            views.setImageViewBitmap(
                R.id.widget_prev, glyph(context, "prev", Color.WHITE, if (small) 20f else 24f)
            )
            views.setImageViewBitmap(
                R.id.widget_next, glyph(context, "next", Color.WHITE, if (small) 20f else 24f)
            )
            views.setImageViewBitmap(
                R.id.widget_play,
                // Dark raised disc (layout bg) + white glyph:
                // ours, not the white Spotify play circle.
                glyph(context, if (playing) "pause" else "play", Color.WHITE, if (small) 16f else 20f),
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
