package app.themis.player

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import android.app.Activity
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.DisposableEffect
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Notification centre + follow/share alerts (0.3.3).
 *
 * Root cause of "no notifications": there is no push anywhere in the
 * stack. No google-services.json / Firebase project (so no FCM), no
 * device-token endpoint or sender on the server, and the only alerts
 * that existed were local notifications for unread *messages* posted
 * by the in-app 15s poll -- nothing fired once the process died, and
 * follows and shared songs never alerted at all.
 *
 * Best possible without a Firebase project, implemented here:
 *  - a notification centre aggregating the three real server signals
 *    (unread messages /social/unread, shared songs /social/recs --
 *    new on Android, iOS already had Recs -- and new followers
 *    diffed from /social/me against a persisted seen set; first run
 *    is a silent baseline, never a spam burst),
 *  - the Inbox tab badge counts messages + new shares + new
 *    followers,
 *  - local notifications for new messages/shares/follows from both
 *    the in-app poll and a WorkManager periodic job (15 min floor,
 *    survives process death and reboot), de-duplicated by persisted
 *    ids so the two pollers never double-banner.
 *
 * FCM code landed in 0.5.3 (Push.kt: guarded token fetch +
 * POST /push/register, ThemisMessagingService banners through
 * [postAlert]); it stays inert until a Firebase project +
 * google-services.json exist (Excel's call). Until then
 * WorkManager polling is the honest ceiling -- near-instant
 * while the app lives, up-to-15-minutes when it does not.
 */

data class NotifItem(
    val id: String, val kind: String, val title: String,
    val body: String, val isNew: Boolean, val track: Track? = null,
)

object NotificationCentre {
    private const val PREFS = "themis_notif"
    const val CHANNEL = "themis_messages_v2" // HIGH; old themis_inbox was DEFAULT (no heads-up) and channel importance is immutable, so a new id is the only fix
    // 0.5.8: media notification owns 2001; messages/shares/follows
    // own 2101-2103. The old 1001 collided with Media3's default
    // media ID, so media and message banners overwrote each other
    // (no badge, no lockscreen player).
    const val ID_MESSAGES = 2101
    const val ID_SHARES = 2102
    const val ID_FOLLOWS = 2103
    const val ID_NOTE_LIKES = 2104 // bundle190 note likes

    /** New shares + new followers from the last poll (badge extra). */
    @Volatile var extraBadge: Int = 0
        private set

    private fun prefs(ctx: Context) =
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    // 10WH Win6: one poll at a time. The in-app 15s loop, the
    // notification centre screen and the 15-min worker could overlap
    // and race the seen/notified prefs (duplicate banners, a stale
    // seen set written back over markSeen).
    private val pollMutex = Mutex()

    /**
     * Poll all three signals, banner anything genuinely new (once,
     * ever, per event), refresh [extraBadge], return centre rows.
     * [bannerMessages] is false for the in-app poll, whose existing
     * showInboxNotification owns message banners; the worker passes
     * true because nothing else is alive to banner.
     *
     * 10WH Win6 dedupe: the in-app loop already fetched unread +
     * socialMe for the badge/reveal gate, then poll fetched both
     * again -- 6 requests per 15s tick, 2 of them duplicates. The
     * caller now passes those two Results in (a failed Result is
     * not refetched this tick; the next tick retries) and poll only
     * fetches recs + noteLikes itself: 4 per tick, 16/min.
     * [collectRows] false skips building centre rows the caller
     * discards (in-app loop + worker), so a huge recs/note-likes
     * payload costs no per-item allocation every 15s.
     */
    suspend fun poll(
        ctx: Context, bannerMessages: Boolean,
        prefetchedUnread: Result<UnreadInfo>? = null,
        prefetchedSocialMe: Result<SocialMe>? = null,
        collectRows: Boolean = true,
    ): List<NotifItem> = pollMutex.withLock {
        pollLocked(ctx, bannerMessages, prefetchedUnread,
            prefetchedSocialMe, collectRows)
    }

    private suspend fun pollLocked(
        ctx: Context, bannerMessages: Boolean,
        prefetchedUnread: Result<UnreadInfo>?,
        prefetchedSocialMe: Result<SocialMe>?,
        collectRows: Boolean,
    ): List<NotifItem> {
        if (!Api.hasSession()) return emptyList()
        val p = prefs(ctx)
        val baselined = p.getBoolean("baselined", false)
        val seenFollowers = p.getStringSet("seen_followers", emptySet())!!.toMutableSet()
        val seenShares = p.getStringSet("seen_shares", emptySet())!!.toMutableSet()
        val seenNoteLikes = p.getStringSet("seen_note_likes", emptySet())!!.toMutableSet()
        val noteLikesBaselined = p.getBoolean("note_likes_baselined", false)
        val notified = p.getStringSet("notified", emptySet())!!.toMutableSet()
        val rows = ArrayList<NotifItem>()
        var extra = 0

        (prefetchedUnread ?: runCatching { Api.unread() })
            .getOrNull()?.let { info ->
            for ((sender, count) in info.bySender.toSortedMap()) {
                if (count <= 0 || !collectRows) continue
                rows += NotifItem("msg-$sender", "message", sender,
                    if (count == 1) "1 unread message" else "$count unread messages",
                    isNew = true)
            }
            if (bannerMessages && info.unread > 0) {
                val key = "msg-${info.latestFrom}-${info.latestText}-${info.unread}"
                if (baselined && key !in notified) {
                    // Mark notified ONLY after a successful post: marking
                    // first burned the event forever when permission was off.
                    if (postAlert(ctx, ID_MESSAGES,
                        info.latestFrom?.ifBlank { null } ?: "THEMIS",
                        info.latestText?.ifBlank { null }
                            ?: if (info.unread == 1) "1 unread message"
                               else "${info.unread} unread messages",
                        info.unread,
                        category = NotificationCompat.CATEGORY_MESSAGE)) notified += key
                }
            }
        }

        runCatching { Api.recs() }.getOrNull()?.let { (inbox, _) ->
            for (rec in inbox) {
                val isNew = baselined && rec.id !in seenShares
                if (isNew) {
                    extra++
                    val key = "share-${rec.id}"
                    if (key !in notified) {
                        if (postAlert(ctx, ID_SHARES,
                            "${rec.fromName} shared a song",
                            "${rec.track.title} — ${rec.track.displayArtist}",
                            extra)) notified += key
                    }
                }
                if (!baselined) seenShares += rec.id
                if (collectRows) rows += NotifItem("share-${rec.id}", "share",
                    "${rec.fromName} shared a song",
                    rec.note.ifBlank {
                        "${rec.track.title} — ${rec.track.displayArtist}" },
                    isNew = isNew, track = rec.track)
            }
        }

        (prefetchedSocialMe ?: runCatching { Api.socialMe() })
            .getOrNull()?.let { me ->
            for (person in me.followersItems) {
                val key = person.handle.lowercase()
                val isNew = baselined && key !in seenFollowers
                if (isNew) {
                    extra++
                    val nkey = "follow-$key"
                    if (nkey !in notified) {
                        if (postAlert(ctx, ID_FOLLOWS, "New follower",
                            "${person.name} started following you", extra))
                            notified += nkey
                    }
                    if (collectRows) rows += NotifItem(nkey, "follow", "New follower",
                        "${person.name} started following you", isNew = true)
                }
                if (!baselined) seenFollowers += key
            }
        }

        // Bundle190: likes on my note. Own baseline flag so
        // upgrading never banners likes that already existed.
        runCatching { Api.noteLikes() }.getOrNull()?.let { likes ->
            for (like in likes) {
                val isNew = noteLikesBaselined &&
                    like.key !in seenNoteLikes
                if (isNew) {
                    extra++
                    val nkey = "notelike-${like.key}"
                    if (nkey !in notified) {
                        if (postAlert(ctx, ID_NOTE_LIKES,
                            "${like.displayName} liked your note",
                            "${like.title} — ${like.artist}", extra))
                            notified += nkey
                    }
                }
                if (!noteLikesBaselined) seenNoteLikes += like.key
                if (collectRows) rows += NotifItem("notelike-${like.key}", "note_like",
                    "${like.displayName} liked your note",
                    "${like.title} — ${like.artist}",
                    isNew = isNew)
            }
        }

        p.edit()
            .putBoolean("baselined", true)
            .putBoolean("note_likes_baselined", true)
            .putStringSet("seen_note_likes", seenNoteLikes)
            .putStringSet("seen_followers", seenFollowers)
            .putStringSet("seen_shares", seenShares)
            .putStringSet("notified", notified.toList().takeLast(300).toSet())
            .apply()
        extraBadge = extra
        return rows
    }

    /** Opening the centre marks shares/followers seen. Same mutex
     *  as poll: a concurrent tick must not write its stale seen set
     *  back over this. */
    suspend fun markSeen(ctx: Context) = pollMutex.withLock {
        markSeenLocked(ctx)
    }

    private suspend fun markSeenLocked(ctx: Context) {
        val p = prefs(ctx)
        val seenShares = p.getStringSet("seen_shares", emptySet())!!.toMutableSet()
        val seenFollowers = p.getStringSet("seen_followers", emptySet())!!.toMutableSet()
        runCatching { Api.recs() }.getOrNull()?.let { (inbox, _) ->
            seenShares += inbox.map { it.id }
        }
        runCatching { Api.socialMe() }.getOrNull()?.let { me ->
            seenFollowers += me.followersItems.map { it.handle.lowercase() }
        }
        val seenNoteLikes = p.getStringSet("seen_note_likes", emptySet())!!.toMutableSet()
        runCatching { Api.noteLikes() }.getOrNull()?.let { likes ->
            seenNoteLikes += likes.map { it.key }
        }
        p.edit().putBoolean("baselined", true)
            .putBoolean("note_likes_baselined", true)
            .putStringSet("seen_note_likes", seenNoteLikes)
            .putStringSet("seen_shares", seenShares)
            .putStringSet("seen_followers", seenFollowers).apply()
        extraBadge = 0
        ctx.getSystemService(NotificationManager::class.java)?.apply {
            cancel(ID_SHARES); cancel(ID_FOLLOWS)
            cancel(ID_NOTE_LIKES)
        }
    }

    /** True only when the banner was actually posted. Callers mark an
     *  event notified on true alone, so a permission-off moment never
     *  burns a message/share/follow that should banner after granting. */
    fun postAlert(ctx: Context, id: Int, title: String, body: String,
                  number: Int, openHandle: String? = null,
                  category: String = NotificationCompat.CATEGORY_SOCIAL): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(
                ctx, Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) return false
        val nm = ctx.getSystemService(NotificationManager::class.java)
            ?: return false
        // Retire the DEFAULT-importance channel: it never heads-up on
        // Infinix XOS and its importance cannot be raised in place.
        nm.deleteNotificationChannel("themis_inbox")
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Messages",
                    NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Messages, shared songs and new followers"
                    setShowBadge(true)
                    lockscreenVisibility =
                        android.app.Notification.VISIBILITY_PRIVATE
                })
        }
        val open = Intent(ctx, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("open_inbox", true)
            if (!openHandle.isNullOrBlank())
                putExtra("open_chat_handle", openHandle)
        }
        val pi = PendingIntent.getActivity(ctx, id, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return runCatching { nm.notify(id, NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_themis)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setNumber(number.coerceAtLeast(1))
            .setBadgeIconType(NotificationCompat.BADGE_ICON_SMALL)
            .setCategory(category)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setShowWhen(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .build()) }.isSuccess
    }

    /** 15-minute periodic poll; survives process death + reboot. */
    fun scheduleWorker(ctx: Context) {
        val request = PeriodicWorkRequestBuilder<NotificationWorker>(
            15, TimeUnit.MINUTES)
            .setConstraints(Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        WorkManager.getInstance(ctx).enqueueUniquePeriodicWork(
            "themis-notifications", ExistingPeriodicWorkPolicy.KEEP, request)
    }
}

class NotificationWorker(ctx: Context, params: WorkerParameters) :
    CoroutineWorker(ctx, params) {
    override suspend fun doWork(): Result {
        Api.init(applicationContext)
        if (!Api.hasSession()) return Result.success()
        NotificationCentre.poll(applicationContext, bannerMessages = true,
            collectRows = false)
        return Result.success()
    }
}

private val NotifDim = Color(0xFFAAAAAA) // 0.5.25 text secondary

@Composable
fun NotificationsScreen(actions: Actions, onBack: () -> Unit) {
    val ctx = LocalContext.current
    var rows by remember { mutableStateOf<List<NotifItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    // Permission state, re-checked on resume (returning from system
    // settings must flip the banner without an app restart).
    fun notifGranted() = Build.VERSION.SDK_INT < 33 ||
        ContextCompat.checkSelfPermission(ctx,
            Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    var granted by remember { mutableStateOf(notifGranted()) }
    val permLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()) { granted = it }
    DisposableEffect(ctx) {
        val act = ctx as? androidx.activity.ComponentActivity
        val obs = object : DefaultLifecycleObserver {
            override fun onResume(owner: LifecycleOwner) {
                granted = notifGranted()
            }
        }
        act?.lifecycle?.addObserver(obs)
        onDispose { act?.lifecycle?.removeObserver(obs) }
    }
    LaunchedEffect(Unit) {
        rows = NotificationCentre.poll(ctx, bannerMessages = false)
        loading = false
        NotificationCentre.markSeen(ctx)
    }
    Column(Modifier.fillMaxSize().background(Color.Black)
        .testTag("notifications_screen")) {
        ScreenTitle("Notifications", null, onBack)
        if (!granted) {
            // Denied once -> re-ask while Android allows it; permanent
            // denial -> system notification settings. Never a dead end.
            Row(verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp)
                    .clip(androidx.compose.foundation.shape.RoundedCornerShape(14.dp))
                    .background(Color(0xFF1C1C21))
                    .clickable {
                        val act = ctx as? Activity
                        if (act != null && ActivityCompat
                                .shouldShowRequestPermissionRationale(act,
                                    Manifest.permission.POST_NOTIFICATIONS)) {
                            permLauncher.launch(
                                Manifest.permission.POST_NOTIFICATIONS)
                        } else {
                            runCatching { ctx.startActivity(Intent(
                                Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE,
                                    ctx.packageName)) }
                        }
                    }
                    .padding(14.dp)
                    .testTag("notif_permission_banner")) {
                Column(Modifier.weight(1f)) {
                    Text("Notifications are off", color = Color.White,
                        fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Text("Tap to turn on message, share and follower alerts",
                        color = NotifDim, fontSize = 13.sp)
                }
                Text("Turn on", color = Color.White, fontSize = 13.sp,
                    fontWeight = FontWeight.Bold)
            }
        }
        if (!loading && rows.isEmpty()) {
            Box(Modifier.weight(1f).fillMaxWidth(),
                contentAlignment = Alignment.Center) {
                Text("Nothing yet.", color = NotifDim,
                    fontSize = 14.sp)
            }
        }
        LazyColumn(Modifier.weight(1f)) {
            items(rows, key = { it.id }) { item ->
                Row(verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.fillMaxWidth()
                        .clickable(enabled = item.track != null) {
                            item.track?.let { actions.playQueue(listOf(it), 0) }
                        }
                        .padding(horizontal = 20.dp, vertical = 10.dp)
                        .testTag("notification_${item.id}")) {
                    // Plain icon, no circle background (neat pass).
                    Box(Modifier.size(40.dp),
                        contentAlignment = Alignment.Center) {
                        if (item.kind == "note_like") {
                            androidx.compose.material3.Icon(
                                KubaiIcons.HeartFilled, null,
                                tint = Color.White,
                                modifier = Modifier.size(22.dp))
                        } else Text(when (item.kind) {
                            "message" -> "✉"; "share" -> "♪"; else -> "+"
                        }, color = Color.White, fontSize = 16.sp,
                            fontWeight = FontWeight.Bold)
                    }
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(item.title, color = Color.White, fontSize = 14.sp,
                            fontWeight = FontWeight.Medium, maxLines = 1)
                        Text(item.body, color = NotifDim, fontSize = 13.sp,
                            maxLines = 2)
                    }
                    if (item.isNew) {
                        Spacer(Modifier.width(8.dp))
                        Box(Modifier.size(8.dp).clip(CircleShape)
                            .background(Color.White))
                    }
                }
            }
            item { Spacer(Modifier.height(132.dp)) } // dock clearance
        }
    }
}
