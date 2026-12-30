package app.themis.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.graphics.Bitmap
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.widget.RemoteViews
import androidx.core.app.NotificationCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.media3.common.Player
import androidx.media3.common.util.BitmapLoader
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaNotification
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaStyleNotificationHelper
import com.google.common.collect.ImmutableList
import java.util.concurrent.Executors

/**
 * 0.5.56 custom media notification (was Media3's
 * DefaultMediaNotificationProvider = Android default
 * module). THEMIS owns the layout: dark colorized surface,
 * cover art, THEMIS wordmark row, title/artist, and
 * prev / play-pause / next / heart actions wired to the
 * session (heart = the bundle203 LIKE custom command,
 * filled when liked).
 *
 * Honest ceiling: Android 13+ renders lockscreen media
 * controls from the MediaSession itself, so no app can
 * ship a fully custom lockscreen player; the custom
 * provider + custom RemoteViews (pre-13 / shade) +
 * session actions/art is the maximum the platform allows.
 * The home widget is already fully custom.
 */
@UnstableApi
class ThemisMediaNotificationProvider(
    private val ctx: Context,
    private val bitmapLoader: BitmapLoader,
    private val likeAction: String,
    private val onLike: () -> Unit,
) : MediaNotification.Provider {

    // Main-thread confined (createNotification + the art
    // callback's posted rebuild): session.player / ActionFactory
    // throw IllegalStateException off the application looper --
    // that was the 0.5.57 force-close on play, when the art
    // future completed on artExecutor and build() read the
    // player there. The executor now only scales the bitmap;
    // every player/session read happens on main.
    private var cachedArtUri: String? = null
    private var cachedArt: Bitmap? = null
    private var loadingArtUri: String? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    // One executor for art scaling (was a new single-thread
    // executor per track change, never shut down: thread leak).
    private val artExecutor = Executors.newSingleThreadExecutor()

    init {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        if (nm?.getNotificationChannel(CHANNEL_ID) == null) {
            nm?.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID, "Playback",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Now playing controls"
                    lockscreenVisibility =
                        Notification.VISIBILITY_PUBLIC
                    setShowBadge(false)
                },
            )
        }
    }

    override fun createNotification(
        session: MediaSession,
        customLayout: ImmutableList<CommandButton>,
        actionFactory: MediaNotification.ActionFactory,
        onNotificationChangedCallback:
            MediaNotification.Provider.Callback,
    ): MediaNotification {
        val metadata = session.player.mediaMetadata
        val artUri = metadata.artworkUri
        val art = if (artUri?.toString() == cachedArtUri) {
            cachedArt
        } else {
            null
        }
        // Load art async through the authenticated loader;
        // when it lands, re-post the same notification id
        // with the bitmap (Default provider pattern).
        if (artUri != null && art == null &&
            loadingArtUri != artUri.toString()
        ) {
            loadingArtUri = artUri.toString()
            runCatching {
                val future = bitmapLoader.loadBitmap(artUri)
                future.addListener(
                    Runnable {
                        // Executor thread: bitmap work only.
                        // Never touch session/player/ActionFactory
                        // here (IllegalStateException = force
                        // close). Scale, then rebuild on main.
                        val scaled = runCatching { future.get() }
                            .getOrNull()
                            ?.let { notificationArt(it) }
                        mainHandler.post {
                            // Failure must clear loadingArtUri or
                            // this track's art never retries.
                            if (loadingArtUri ==
                                artUri.toString()) {
                                loadingArtUri = null
                            }
                            if (scaled == null) {
                                return@post
                            }
                            // Stale-art guard: the track moved on
                            // while art loaded -- caching/reposting
                            // now would stamp the old cover (and
                            // old title state) over the new track.
                            val currentUri = session.player
                                .mediaMetadata.artworkUri
                                ?.toString()
                            if (currentUri != artUri.toString()) {
                                return@post
                            }
                            cachedArt = scaled
                            cachedArtUri = artUri.toString()
                            // Targeted guard: a rebuild failure
                            // keeps the previous notification
                            // instead of crashing playback; the
                            // next createNotification reposts.
                            runCatching {
                                onNotificationChangedCallback
                                    .onNotificationChanged(
                                        build(
                                            session, customLayout,
                                            actionFactory, cachedArt,
                                        ),
                                    )
                            }.onFailure {
                                Api.logProof(
                                    "notif art rebuild failed " +
                                        it.javaClass.simpleName)
                            }
                        }
                    },
                    artExecutor,
                )
            }.onFailure { loadingArtUri = null }
        }
        return build(session, customLayout, actionFactory, art)
    }

    override fun handleCustomCommand(
        session: MediaSession,
        action: String,
        extras: Bundle,
    ): Boolean {
        if (action == likeAction) {
            onLike()
            return true
        }
        return false
    }

    private fun build(
        session: MediaSession,
        customLayout: ImmutableList<CommandButton>,
        actionFactory: MediaNotification.ActionFactory,
        art: Bitmap?,
    ): MediaNotification {
        val player = session.player
        val metadata = player.mediaMetadata
        val title = metadata.title?.toString()
            ?.takeIf { it.isNotBlank() } ?: "THEMIS"
        val artist = metadata.artist?.toString()
            ?.takeIf { it.isNotBlank() } ?: ""
        val playing = player.isPlaying

        fun mediaAction(
            iconRes: Int,
            label: String,
            command: Int,
        ): NotificationCompat.Action =
            actionFactory.createMediaAction(
                session,
                IconCompat.createWithResource(ctx, iconRes),
                label,
                command,
            )

        val builder = NotificationCompat.Builder(ctx, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_themis)
            .setContentTitle(title)
            .setContentText(artist)
            .setSubText("THEMIS")
            .setLargeIcon(art)
            .setContentIntent(session.sessionActivity)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setOngoing(playing)
            .setShowWhen(false)
            .setColor(0xFF121212.toInt())
            .setColorized(true)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
            .setStyle(
                MediaStyleNotificationHelper.MediaStyle(session)
                    .setShowActionsInCompactView(0, 1, 2),
            )

        // prev / play-pause / next, then the heart from the
        // session custom layout (filled when liked).
        builder.addAction(
            mediaAction(
                R.drawable.ic_notif_prev, "Previous",
                Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            ),
        )
        builder.addAction(
            if (playing) {
                mediaAction(
                    R.drawable.ic_notif_pause, "Pause",
                    Player.COMMAND_PLAY_PAUSE,
                )
            } else {
                mediaAction(
                    R.drawable.ic_notif_play, "Play",
                    Player.COMMAND_PLAY_PAUSE,
                )
            },
        )
        builder.addAction(
            mediaAction(
                R.drawable.ic_notif_next, "Next",
                Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
            ),
        )
        val likeButton = customLayout.firstOrNull {
            it.sessionCommand?.customAction == likeAction
        }
        if (likeButton != null) {
            builder.addAction(
                actionFactory.createCustomAction(
                    session,
                    IconCompat.createWithResource(
                        ctx,
                        if (likeButton.iconResId != 0) {
                            likeButton.iconResId
                        } else {
                            R.drawable.ic_heart
                        },
                    ),
                    likeButton.displayName,
                    likeAction,
                    Bundle.EMPTY,
                ),
            )
        }

        // Custom THEMIS layout for the shade / pre-13
        // lockscreen (13+ system media controls take over
        // from the session; see class doc).
        val compact = RemoteViews(
            ctx.packageName, R.layout.notification_themis,
        ).apply {
            setTextViewText(R.id.notif_title, title)
            setTextViewText(R.id.notif_artist, artist)
            if (art != null) {
                setImageViewBitmap(R.id.notif_cover, art)
            }
            setImageViewResource(
                R.id.notif_play,
                if (playing) R.drawable.ic_notif_pause
                else R.drawable.ic_notif_play,
            )
            setOnClickPendingIntent(
                R.id.notif_prev,
                actionFactory.createMediaActionPendingIntent(
                    session,
                    Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM.toLong(),
                ),
            )
            setOnClickPendingIntent(
                R.id.notif_play,
                actionFactory.createMediaActionPendingIntent(
                    session, Player.COMMAND_PLAY_PAUSE.toLong(),
                ),
            )
            setOnClickPendingIntent(
                R.id.notif_next,
                actionFactory.createMediaActionPendingIntent(
                    session,
                    Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM.toLong(),
                ),
            )
            if (likeButton != null) {
                setImageViewResource(
                    R.id.notif_like,
                    if (likeButton.iconResId != 0) {
                        likeButton.iconResId
                    } else {
                        R.drawable.ic_heart
                    },
                )
                // Media3 1.5 ActionFactory has no custom
                // PendingIntent factory; reuse the custom
                // action's intent (routes to handleCustomCommand).
                setOnClickPendingIntent(
                    R.id.notif_like,
                    actionFactory.createCustomAction(
                        session,
                        IconCompat.createWithResource(
                            ctx, R.drawable.ic_heart),
                        "Like", likeAction, Bundle.EMPTY,
                    ).actionIntent,
                )
            }
        }
        builder.setCustomContentView(compact)
        builder.setCustomBigContentView(compact)

        return MediaNotification(NOTIFICATION_ID, builder.build())
    }

    companion object {
        const val NOTIFICATION_ID = 2001
        const val CHANNEL_ID = "themis_playback"

        /** Notification art cap. The session bitmap is the tall
         *  960x1280 lockscreen crop (~4.9MB as ARGB); parcelling
         *  that into RemoteViews risks TransactionTooLarge and
         *  wastes binder/memory for a 56dp thumb. Android 13+
         *  lockscreen still gets the full bitmap from the
         *  session itself; only this notification copy shrinks. */
        const val ART_MAX_PX = 256

        internal fun scaledSize(w: Int, h: Int, maxPx: Int): Pair<Int, Int> {
            val m = maxOf(w, h)
            if (m <= maxPx || m <= 0) return w to h
            val r = maxPx.toFloat() / m
            return (w * r).toInt().coerceAtLeast(1) to
                (h * r).toInt().coerceAtLeast(1)
        }

        internal fun notificationArt(src: Bitmap): Bitmap {
            val (w, h) = scaledSize(src.width, src.height, ART_MAX_PX)
            return if (w == src.width && h == src.height) src
            else Bitmap.createScaledBitmap(src, w, h, true)
        }
    }
}
