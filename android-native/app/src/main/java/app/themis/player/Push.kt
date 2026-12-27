package app.themis.player

import android.content.Context
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/**
 * FCM, ready but not configured (0.5.3).
 *
 * There is NO Firebase project and NO google-services.json yet --
 * creating one is Excel's call (account risk), so this file must
 * be a no-op until the config lands:
 *  - [PushRegistration.refresh] checks for an initialised
 *    FirebaseApp first and returns silently when there is none;
 *  - every Firebase call sits in runCatching, so a missing /
 *    broken config can never crash launch, login or playback;
 *  - token registration POSTs /push/register {token,
 *    platform:"android"} and swallows every failure (endpoint
 *    absent, signed out, offline);
 *  - the WorkManager poll in Notifications.kt stays the live
 *    alert path until push actually delivers.
 *
 * Remaining steps when Excel creates the Firebase project:
 *  1. Firebase console -> new project -> add Android app
 *     app.themis.player -> download google-services.json into
 *     android-native/app/.
 *  2. Add the google-services Gradle plugin (root classpath +
 *     apply in app/build.gradle.kts) so the config is compiled
 *     in -- or keep it out and initialise FirebaseOptions by
 *     hand; the plugin is the standard route.
 *  3. Server: store /push/register tokens per user and send via
 *     FCM HTTP v1 with a service-account key; data payload keys
 *     title/body/handle (handle opens that chat on tap).
 *  4. Rebuild, install, send a test push from the console.
 * Nothing in this file needs to change for steps 1-4.
 */

/** Chat handle a tapped push asked to open, consumed by the
 *  inbox once it composes (tap may land before login/tab switch). */
object PushNav {
    @Volatile var pendingHandle: String? = null
}

object PushRegistration {
    /** Fetch + register the FCM token if Firebase is configured.
     *  Safe to call on every launch; silent no-op otherwise. */
    fun refresh(ctx: Context) {
        runCatching {
            if (FirebaseApp.getApps(ctx).isEmpty()) {
                Api.logProof("push init configured=false")
                return
            }
            Api.logProof("push init configured=true")
            FirebaseMessaging.getInstance().token
                .addOnCompleteListener { task ->
                    runCatching {
                        val token = task.result
                        if (task.isSuccessful && !token.isNullOrBlank()) {
                            register(ctx, token)
                        }
                    }
                }
        }
    }

    fun register(ctx: Context, token: String) {
        runCatching {
            Api.init(ctx.applicationContext)
            CoroutineScope(Dispatchers.IO).launch {
                runCatching { Api.registerPushToken(token, "android") }
            }
        }
    }
}

/** Incoming push -> the existing HIGH-importance channel; tap
 *  opens the inbox, or that chat when the payload names a handle.
 *  Only ever instantiated by FCM, which only exists once a real
 *  google-services.json is compiled in. */
class ThemisMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        runCatching { PushRegistration.register(this, token) }
    }

    override fun onMessageReceived(message: RemoteMessage) {
        runCatching {
            val data = message.data
            val title = message.notification?.title
                ?: data["title"]?.ifBlank { null }
                ?: data["from"]?.ifBlank { null }?.let { "@$it" }
                ?: "THEMIS"
            val body = message.notification?.body
                ?: data["body"]?.ifBlank { null }
                ?: data["text"]?.ifBlank { null }
                ?: "New message"
            val handle = data["handle"]?.ifBlank { null }
                ?: data["from"]?.ifBlank { null }
                ?: data["sender"]?.ifBlank { null }
            // Bundle190: note-like push (themis=note_like)
            // banners on its own id, tap opens inbox/bell.
            val noteLike = data["themis"] == "note_like" ||
                data["kind"] == "note_like"
            NotificationCentre.postAlert(
                this,
                if (noteLike) NotificationCentre.ID_NOTE_LIKES
                else NotificationCentre.ID_MESSAGES,
                title, body, 1, if (noteLike) null else handle)
        }
    }
}
