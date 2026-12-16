package app.themis.player

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.widget.VideoView
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.material3.Typography
import androidx.compose.material3.LocalTextStyle
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.foundation.border
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.material3.Shapes
import androidx.compose.ui.window.Dialog
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Send
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import coil.compose.AsyncImage
import com.google.common.util.concurrent.MoreExecutors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

private val Bg = Color(0xFF121212) // Spotify-style dark base, THEMIS B/W
private val Card = Color(0xFF1F1F1F)
private val Dim = Color(0xFF9A9AA3)

// Inter (OFL, rsms/inter) — closest free match to SF/Circular.
// Bundled TTFs in res/font, no downloadable-font provider needed.
private val Inter = FontFamily(
    Font(R.font.inter_regular, FontWeight.Normal),
    Font(R.font.inter_medium, FontWeight.Medium),
    Font(R.font.inter_semibold, FontWeight.SemiBold),
    Font(R.font.inter_bold, FontWeight.Bold),
    Font(R.font.inter_extrabold, FontWeight.ExtraBold),
)
private val ThemisType = Typography(
    displayLarge = TextStyle(fontFamily = Inter, fontWeight = FontWeight.ExtraBold, fontSize = 40.sp, letterSpacing = (-0.8).sp),
    headlineLarge = TextStyle(fontFamily = Inter, fontWeight = FontWeight.ExtraBold, fontSize = 30.sp, letterSpacing = (-0.6).sp),
    headlineMedium = TextStyle(fontFamily = Inter, fontWeight = FontWeight.Bold, fontSize = 24.sp, letterSpacing = (-0.4).sp),
    titleLarge = TextStyle(fontFamily = Inter, fontWeight = FontWeight.Bold, fontSize = 20.sp, letterSpacing = (-0.3).sp),
    titleMedium = TextStyle(fontFamily = Inter, fontWeight = FontWeight.SemiBold, fontSize = 16.sp),
    bodyLarge = TextStyle(fontFamily = Inter, fontWeight = FontWeight.Normal, fontSize = 16.sp),
    bodyMedium = TextStyle(fontFamily = Inter, fontWeight = FontWeight.Normal, fontSize = 14.sp),
    bodySmall = TextStyle(fontFamily = Inter, fontWeight = FontWeight.Normal, fontSize = 12.sp),
    labelLarge = TextStyle(fontFamily = Inter, fontWeight = FontWeight.SemiBold, fontSize = 14.sp),
    labelMedium = TextStyle(fontFamily = Inter, fontWeight = FontWeight.Medium, fontSize = 12.sp),
    labelSmall = TextStyle(fontFamily = Inter, fontWeight = FontWeight.Medium, fontSize = 11.sp),
)

/** Wavy playing-bars loader. No spinners anywhere in THEMIS. */
@Composable
fun WavyLoader(modifier: Modifier = Modifier, color: Color = Color.White) {
    val t = rememberInfiniteTransition(label = "wavy")
    Row(modifier.height(22.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        listOf(0, 120, 240, 360, 480).forEach { delayMs ->
            val h by t.animateFloat(6f, 20f, infiniteRepeatable(
                tween(520, delayMillis = delayMs), RepeatMode.Reverse), label = "bar")
            Box(Modifier.width(3.dp).height(h.dp).clip(RoundedCornerShape(2.dp)).background(color))
        }
    }
}

// ---- Inbox badge / local notification ----
// No FCM/push exists: this notification is posted by the in-app 30s
// poll when unread increases. On most launchers the notification's
// setNumber is also the launcher-icon badge count (ShortcutBadger-
// free); launchers that ignore notification badges show no number,
// and nothing here can change that without push or a badger library.
private const val INBOX_CHANNEL = "themis_inbox"
private const val INBOX_NOTIF_ID = 1001

private fun ensureInboxChannel(ctx: Context) {
    val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
    if (nm.getNotificationChannel(INBOX_CHANNEL) == null) {
        nm.createNotificationChannel(
            NotificationChannel(INBOX_CHANNEL, "Messages",
                NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "New inbox messages"
                setShowBadge(true)
            })
    }
}

private fun showInboxNotification(ctx: Context, info: UnreadInfo) {
    if (info.unread <= 0) return
    if (Build.VERSION.SDK_INT >= 33 &&
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS)
        != PackageManager.PERMISSION_GRANTED) return
    ensureInboxChannel(ctx)
    val open = Intent(ctx, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        putExtra("open_inbox", true)
    }
    val pi = PendingIntent.getActivity(ctx, INBOX_NOTIF_ID, open,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    val title = info.latestFrom?.let { "@$it" } ?: "New messages"
    val text = when {
        info.unread > 1 -> "${info.unread} unread messages"
        !info.latestText.isNullOrBlank() -> info.latestText
        else -> "1 unread message"
    }
    val notif = NotificationCompat.Builder(ctx, INBOX_CHANNEL)
        .setSmallIcon(android.R.drawable.stat_notify_chat)
        .setContentTitle(title)
        .setContentText(text)
        .apply { info.latestText?.let { setStyle(NotificationCompat.BigTextStyle().bigText(it)) } }
        .setNumber(info.unread)
        .setBadgeIconType(NotificationCompat.BADGE_ICON_SMALL)
        .setCategory(NotificationCompat.CATEGORY_MESSAGE)
        .setPriority(NotificationCompat.PRIORITY_DEFAULT)
        .setAutoCancel(true)
        .setOnlyAlertOnce(false)
        .setContentIntent(pi)
        .build()
    ctx.getSystemService(NotificationManager::class.java)
        ?.notify(INBOX_NOTIF_ID, notif)
}

private fun clearInboxNotification(ctx: Context) {
    ctx.getSystemService(NotificationManager::class.java)?.cancel(INBOX_NOTIF_ID)
}

class MainActivity : ComponentActivity() {
    // Proof hook: force the social layer hidden (before-shot) even for
    // an account that already follows someone. Normal launches omit it.
    private var forceSocialHidden by mutableStateOf(false)
    // Bumped when a message notification is tapped (open_inbox extra).
    private var openInboxSignal by mutableIntStateOf(0)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Api.init(this)
        forceSocialHidden = intent?.getBooleanExtra("force_social_hidden", false) ?: false
        if (intent?.getBooleanExtra("open_inbox", false) == true) openInboxSignal = 1
        handleAuthIntent(intent)
        setContent { ThemisApp(forceSocialHidden, openInboxSignal) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        forceSocialHidden = intent.getBooleanExtra("force_social_hidden", false)
        if (intent.getBooleanExtra("open_inbox", false)) openInboxSignal++
        if (handleAuthIntent(intent)) recreate()
    }

    /** Google sign-in returns to themis://auth?t=<session token>. */
    private fun handleAuthIntent(intent: Intent?): Boolean {
        val data = intent?.data ?: return false
        if (data.scheme == "themis" && data.host == "auth") {
            val t = data.getQueryParameter("t")
            if (!t.isNullOrBlank()) { Api.adoptToken(t); return true }
        }
        return false
    }
}

@Composable
fun ThemisApp(forceSocialHidden: Boolean = false, openInboxSignal: Int = 0) {
    // THEMIS identity: black and white only. No Material You dynamic color.
    val scheme = darkColorScheme(
        primary = Color.White, onPrimary = Color.Black,
        secondary = Color.White, onSecondary = Color.Black,
        background = Bg, onBackground = Color.White,
        surface = Color(0xFF181818), onSurface = Color.White,
        surfaceVariant = Color(0xFF232323), onSurfaceVariant = Color(0xFFAAAAAA),
        outline = Color.Transparent, outlineVariant = Color.Transparent,
    )
    MaterialTheme(colorScheme = scheme, typography = ThemisType, shapes = Shapes(
        extraSmall = RoundedCornerShape(6.dp), small = RoundedCornerShape(8.dp),
        medium = RoundedCornerShape(10.dp), large = RoundedCornerShape(12.dp),
        extraLarge = RoundedCornerShape(12.dp))) {
        CompositionLocalProvider(LocalTextStyle provides TextStyle(fontFamily = Inter)) {
        Surface(Modifier.fillMaxSize(), color = Bg) {
            var me by remember { mutableStateOf<JSONObject?>(null) }
            var checking by remember { mutableStateOf(true) }
            var onboarded by remember { mutableStateOf(true) }
            val expired by Api.sessionExpired.collectAsState()
            val scope = rememberCoroutineScope()

            suspend fun refreshMe() {
                if (!Api.hasSession()) { me = null; checking = false; return }
                runCatching { Api.me() }
                    .onSuccess {
                        me = it
                        onboarded = it.optBoolean("onboarded", true)
                        Api.sessionExpired.value = false
                    }
                    .onFailure {
                        if (it is ApiException && it.code == 401) { Api.clearSession(); me = null }
                        else if (me == null) me = JSONObject().put("username", "personal")
                    }
                checking = false
            }

            LaunchedEffect(Unit) { refreshMe() }
            LaunchedEffect(expired) {
                if (expired && me != null) { Api.clearSession(); me = null; checking = false }
            }

            when {
                checking -> Box(Modifier.fillMaxSize(), Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("THEMIS", color = Color.White, fontSize = 40.sp, fontWeight = FontWeight.Black)
                        Spacer(Modifier.height(16.dp))
                        WavyLoader()
                    }
                }
                me == null -> LoginScreen { scope.launch { checking = true; refreshMe() } }
                !onboarded -> OnboardingScreen { onboarded = true }
                else -> MainScreen(me!!, forceSocialHidden, openInboxSignal) {
                    Api.clearSession(); me = null
                }
            }
        }
        }
    }
}

// ---------------------------------------------------------------- login

@Composable
fun LoginScreen(onDone: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var signup by remember { mutableStateOf(false) }
    var mode by remember { mutableStateOf("code") } // code | password | username
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var codeSent by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    val purpose = if (signup) "signup" else "login"

    fun fail(e: Throwable) {
        busy = false
        status = (e as? ApiException)?.message ?: "Could not reach THEMIS. Check your connection."
    }

    @Composable
    fun field(label: String, value: String, tag: String, secure: Boolean = false,
              keyboard: KeyboardType = KeyboardType.Text, onChange: (String) -> Unit) {
        Column {
            Text(label.uppercase(), color = Dim, fontSize = 11.sp, fontWeight = FontWeight.SemiBold,
                letterSpacing = 1.2.sp)
            Spacer(Modifier.height(6.dp))
            Box(
                Modifier.fillMaxWidth().height(48.dp)
                    .clip(RoundedCornerShape(12.dp)).background(Color(0xFF161618))
                    .border(1.dp, Color(0xFF26262A), RoundedCornerShape(12.dp))
                    .padding(horizontal = 14.dp),
                contentAlignment = Alignment.CenterStart,
            ) {
                BasicTextField(
                    value = value, onValueChange = onChange, singleLine = true,
                    textStyle = TextStyle(color = Color.White, fontSize = 16.sp),
                    cursorBrush = SolidColor(Color.White),
                    keyboardOptions = KeyboardOptions(keyboardType = keyboard),
                    visualTransformation = if (secure) PasswordVisualTransformation()
                        else androidx.compose.ui.text.input.VisualTransformation.None,
                    modifier = Modifier.fillMaxWidth().testTag(tag),
                )
            }
            Spacer(Modifier.height(14.dp))
        }
    }

    @Composable
    fun primary(title: String, tag: String, enabled: Boolean, onClick: () -> Unit) {
        Box(
            Modifier.fillMaxWidth().height(50.dp).clip(CircleShape)
                .background(Color.White.copy(alpha = if (enabled) 1f else 0.5f))
                .clickable(enabled = enabled && !busy) { onClick() }
                .testTag(tag),
            contentAlignment = Alignment.Center,
        ) {
            if (busy) WavyLoader(color = Color.Black)
            else Text(title, color = Color.Black, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        }
    }

    Column(
        Modifier.fillMaxSize().background(Bg).verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp),
    ) {
        Spacer(Modifier.height(48.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier.size(34.dp).clip(RoundedCornerShape(11.dp)).background(Color.White),
                contentAlignment = Alignment.Center,
            ) { Text("TH", color = Color.Black, fontSize = 13.sp, fontWeight = FontWeight.Black) }
            Spacer(Modifier.width(10.dp))
            Text("THEMIS · PERSONAL RADIO", color = Dim, fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Monospace,
                letterSpacing = 2.sp)
        }
        Spacer(Modifier.height(18.dp))
        Text("Your taste.\nYour frequency.", color = Color.White, fontSize = 34.sp,
            fontWeight = FontWeight.SemiBold, lineHeight = 38.sp)
        Spacer(Modifier.height(10.dp))
        Text("A private listening room that learns from what you actually play. Sign in once and your library, likes and queue follow you.",
            color = Dim, fontSize = 14.sp, lineHeight = 20.sp)
        Spacer(Modifier.height(24.dp))

        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp))
                .background(Color(0xFF0B0B0C))
                .border(1.dp, Color(0xFF1E1E22), RoundedCornerShape(8.dp))
                .padding(22.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text("ACCOUNT ACCESS", color = Dim, fontSize = 10.sp, fontWeight = FontWeight.SemiBold,
                fontFamily = FontFamily.Monospace, letterSpacing = 1.6.sp)
            Spacer(Modifier.height(16.dp))
            Row(
                Modifier.fillMaxWidth().clip(CircleShape).background(Color(0xFF161618))
                    .border(1.dp, Color(0xFF26262A), CircleShape).padding(4.dp),
            ) {
                listOf(false to "Sign in", true to "Create account").forEach { (isSignup, label) ->
                    val selected = signup == isSignup
                    Box(
                        Modifier.weight(1f).clip(CircleShape)
                            .background(if (selected) Color.White else Color.Transparent)
                            .clickable { signup = isSignup; codeSent = false; mode = "code"; status = "" }
                            .padding(vertical = 9.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(label, color = if (selected) Color.Black else Dim,
                            fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
            Spacer(Modifier.height(20.dp))
            Text(if (signup) "Create your account" else "Welcome back", color = Color.White,
                fontSize = 26.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(8.dp))
            Text(
                if (signup) "Start with a one-time code. You can pick your artists next."
                else "Sign in with a one-time code. No password to remember.",
                color = Dim, fontSize = 14.sp,
            )
            Spacer(Modifier.height(18.dp))

            // Google first, like iPhone
            Box(
                Modifier.fillMaxWidth().height(50.dp).clip(CircleShape).background(Color.White)
                    .clickable {
                        ctx.startActivity(Intent(Intent.ACTION_VIEW,
                            Uri.parse("$BASE/auth/google?native=1")))
                    },
                contentAlignment = Alignment.Center,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("G", color = Color(0xFF4285F4), fontSize = 18.sp,
                        fontWeight = FontWeight.Bold)
                    Spacer(Modifier.width(11.dp))
                    Text("Continue with Google", color = Color.Black, fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold)
                }
            }
            Spacer(Modifier.height(18.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f).height(1.dp).background(Color(0xFF26262A)))
                Text("  OR  ", color = Dim, fontSize = 10.sp, fontFamily = FontFamily.Monospace,
                    letterSpacing = 1.4.sp)
                Box(Modifier.weight(1f).height(1.dp).background(Color(0xFF26262A)))
            }
            Spacer(Modifier.height(18.dp))

            if (codeSent) {
                Text("We sent a 6-digit code to ${email.trim()}.", color = Dim, fontSize = 13.sp)
                Spacer(Modifier.height(16.dp))
                field("Verification code", code, "login_code", keyboard = KeyboardType.Number) {
                    code = it.filter { c -> c.isDigit() }.take(6)
                }
                primary("Verify", "login_verify", code.length == 6) {
                    busy = true; status = ""
                    scope.launch {
                        runCatching {
                            Api.post("auth/email/verify", JSONObject()
                                .put("email", email.trim()).put("code", code.trim())
                                .put("purpose", purpose))
                            if (Api.hasSession()) onDone()
                            else status = "Signed in, but the session was not saved. Try again."
                        }.onFailure { fail(it) }
                        busy = false
                    }
                }
                Spacer(Modifier.height(14.dp))
                Text("Codes expire in 10 minutes.", color = Dim, fontSize = 12.sp)
                TextButton(onClick = { codeSent = false; code = ""; status = "" }) {
                    Text("Back", color = Dim)
                }
            } else {
                when (mode) {
                    "username" -> {
                        field("Username", username, "login_username") { username = it }
                        field("Password", password, "login_password", secure = true) { password = it }
                    }
                    "password" -> {
                        field("Email", email, "login_email", keyboard = KeyboardType.Email) { email = it }
                        field("Password", password, "login_password", secure = true) { password = it }
                    }
                    else -> field("Email", email, "login_email", keyboard = KeyboardType.Email) { email = it }
                }
                Spacer(Modifier.height(6.dp))
                primary(
                    if (mode == "code") "Email me a code" else "Sign in", "login_submit",
                    enabled = when (mode) {
                        "username" -> username.isNotBlank() && password.isNotEmpty()
                        "password" -> email.isNotBlank() && password.isNotEmpty()
                        else -> email.contains("@")
                    },
                ) {
                    busy = true; status = ""
                    scope.launch {
                        runCatching {
                            when (mode) {
                                "username" -> {
                                    if (Api.legacyLogin(username.trim(), password)) onDone()
                                    else status = "Wrong username or password."
                                }
                                "code" -> {
                                    Api.post("auth/email/start", JSONObject()
                                        .put("email", email.trim()).put("purpose", purpose))
                                    codeSent = true
                                    status = ""
                                }
                                else -> {
                                    val r = Api.post("auth/password", JSONObject()
                                        .put("username", email.trim()).put("password", password))
                                    if (r.optBoolean("needs_code")) {
                                        codeSent = true
                                        status = "Check your email for the code."
                                    } else if (Api.hasSession()) onDone()
                                    else status = "Sign-in did not complete. Try again."
                                }
                            }
                        }.onFailure { fail(it) }
                        busy = false
                    }
                }
            }

            if (status.isNotBlank()) {
                Spacer(Modifier.height(14.dp))
                Text(status, color = Dim, fontSize = 13.sp)
            }

            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                TextButton(onClick = {
                    mode = if (mode == "code") "password" else "code"; status = ""
                }) {
                    Text(if (mode == "code") "Use password" else "Use an email code",
                        color = Dim, fontSize = 13.sp)
                }
                TextButton(onClick = {
                    mode = if (mode == "username") "code" else "username"; status = ""
                }) {
                    Text(if (mode == "username") "Use email code" else "Use username & password",
                        color = Dim, fontSize = 13.sp)
                }
            }
            Spacer(Modifier.height(8.dp))
            Text("NO ADS  ·  NO AUTOPLAY  ·  YOUR PLAYS STAY YOURS", color = Dim,
                fontSize = 10.sp, fontWeight = FontWeight.SemiBold,
                fontFamily = FontFamily.Monospace, letterSpacing = 1.1.sp)
        }
        Spacer(Modifier.height(32.dp))
    }
}

@Composable
fun OnboardingScreen(onDone: () -> Unit) {
    var artists by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    var picked by remember { mutableStateOf<Set<String>>(emptySet()) }
    var status by remember { mutableStateOf("Loading artists…") }
    var query by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    suspend fun load(q: String) {
        runCatching {
            val params = if (q.isBlank()) mapOf("limit" to "30") else mapOf("limit" to "30", "q" to q)
            val items = Api.get("explore/artists", params).optJSONArray("items")
            val out = mutableListOf<Pair<String, String>>()
            if (items != null) for (i in 0 until items.length()) {
                val o = items.optJSONObject(i) ?: continue
                val name = o.optString("name")
                if (name.isNotBlank()) out += name to o.optString("image")
            }
            artists = out
            status = if (out.isEmpty()) "No artists found." else ""
        }.onFailure { status = "Could not load artists." }
    }
    LaunchedEffect(Unit) { load("") }
    LaunchedEffect(query) {
        if (query.isNotBlank()) { kotlinx.coroutines.delay(350); load(query.trim()) }
    }
    Column(Modifier.fillMaxSize().background(Bg).padding(20.dp)) {
        Spacer(Modifier.height(24.dp))
        Text("Pick your artists", color = Color.White, fontSize = 32.sp, fontWeight = FontWeight.Black)
        Text("Pick at least three. Your home is built from these.", color = Dim)
        Spacer(Modifier.height(16.dp))
        OutlinedTextField(query, { query = it }, label = { Text("Search artists") },
            modifier = Modifier.fillMaxWidth(), singleLine = true)
        Spacer(Modifier.height(12.dp))
        if (status.isNotBlank()) Text(status, color = Dim)
        LazyVerticalGrid(
            GridCells.Fixed(3), Modifier.weight(1f),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            gridItems(artists) { (name, image) ->
                val selected = name in picked
                Column(
                    Modifier.clickable {
                        picked = if (selected) picked - name else picked + name
                    },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box {
                        AsyncImage(
                            Api.mediaUrl(image), name,
                            Modifier.size(96.dp).clip(CircleShape).background(Card),
                            contentScale = ContentScale.Crop,
                        )
                        if (selected) {
                            Box(
                                Modifier.size(96.dp).clip(CircleShape)
                                    .background(Color.White.copy(alpha = 0.35f)),
                                Alignment.Center,
                            ) { Icon(Icons.Filled.Check, null, tint = Color.Black) }
                        }
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(name, color = Color.White, maxLines = 1, fontSize = 13.sp,
                        overflow = TextOverflow.Ellipsis)
                }
            }
        }
        Button(
            onClick = {
                scope.launch {
                    runCatching {
                        Api.post("auth/onboarding",
                            JSONObject().put("artists", JSONArray(picked.toList())))
                    }
                    onDone()
                }
            },
            enabled = picked.size >= 3,
            modifier = Modifier.fillMaxWidth().height(54.dp),
        ) { Text("Start listening (${picked.size})") }
        TextButton(onClick = onDone, modifier = Modifier.fillMaxWidth()) { Text("Skip for now") }
    }
}

// ---------------------------------------------------------------- main

sealed interface Dest {
    data class Artist(val name: String) : Dest
    data class Playlist(val id: String, val name: String) : Dest
    data class TrackList(val title: String, val tracks: List<Track>) : Dest
    data class Genre(val genre: String) : Dest
    data class Smart(val key: String, val name: String) : Dest
    /** Followers/Following list. handle null = own profile (social/me),
     *  else that user's profile JSON. seed renders instantly while the
     *  fresh list loads. kind is "followers" or "following". */
    data class People(val title: String, val handle: String?, val kind: String,
                      val seed: List<SocialPerson>) : Dest
    data class UserProfile(val handle: String) : Dest
    data object Recap : Dest
    data object Import : Dest
}

class PlayerUi {
    var controller by mutableStateOf<MediaController?>(null)
    var queue by mutableStateOf<List<Track>>(emptyList())
    var index by mutableIntStateOf(-1)
    var playing by mutableStateOf(false)
    var position by mutableLongStateOf(0L)
    var duration by mutableLongStateOf(0L)
    var shuffle by mutableStateOf(false)
    var repeat by mutableIntStateOf(Player.REPEAT_MODE_OFF)
    val current: Track? get() = queue.getOrNull(index)
}

fun mediaItemOf(t: Track): MediaItem = MediaItem.Builder()
    .setMediaId(t.videoId ?: t.id)
    .setUri(Api.audioUrl(t.videoId ?: ""))
    .setMediaMetadata(
        MediaMetadata.Builder()
            .setTitle(t.title).setArtist(t.artist).setAlbumTitle(t.album)
            .setArtworkUri(t.art(720)?.let { Uri.parse(it) })
            .setExtras(Bundle().apply { putString("track_json", t.toJson().toString()) })
            .build()
    )
    .build()

fun fmtTime(ms: Long): String {
    if (ms <= 0) return "0:00"
    val s = ms / 1000
    return "%d:%02d".format(s / 60, s % 60)
}

@Composable
fun MainScreen(me: JSONObject, forceSocialHidden: Boolean = false,
               openInboxSignal: Int = 0, onSignOut: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val userId = me.optString("username").ifBlank { "personal" }
    // Explicit tab ids, never positions: Inbox appears between Library
    // and You only once social is revealed, shifting every index.
    var tab by remember { mutableStateOf("home") }
    var social by remember { mutableStateOf<SocialMe?>(null) }
    var unread by remember { mutableIntStateOf(0) }
    val socialRevealed = !forceSocialHidden && social?.revealed == true
    LaunchedEffect(Unit) {
        // Reveal check, refreshed so following/interacting elsewhere
        // surfaces Inbox without an app restart. Hidden until proven.
        while (true) {
            runCatching { Api.socialMe() }.onSuccess { social = it }
            // Unread rides the same 30s poll: tab badge + local
            // notification on increase. No push/FCM, no WorkManager
            // dependency in the build, so this only runs while the
            // app process is alive. A 404 (server not yet deployed)
            // just leaves the badge at its last value.
            val info = runCatching { Api.unread() }.getOrNull()
            if (info != null) {
                // Read fresh state, not the composition-time val:
                // this effect outlives many recompositions.
                val revealedNow = !forceSocialHidden && social?.revealed == true
                val prefs = ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                when {
                    tab == "inbox" && revealedNow -> {
                        // Looking at the inbox: new arrivals are read.
                        if (info.unread > 0) runCatching { Api.markRead() }
                        unread = 0
                        prefs.edit().putInt("inbox_last_unread", 0).apply()
                        clearInboxNotification(ctx)
                    }
                    revealedNow -> {
                        val prev = prefs.getInt("inbox_last_unread", 0)
                        unread = info.unread
                        if (info.unread > prev) showInboxNotification(ctx, info)
                        if (info.unread == 0) clearInboxNotification(ctx)
                        prefs.edit().putInt("inbox_last_unread", info.unread).apply()
                    }
                    else -> unread = info.unread
                }
            }
            delay(30_000)
        }
    }
    LaunchedEffect(socialRevealed) {
        if (!socialRevealed && tab == "inbox") tab = "home"
    }
    // Opening Inbox marks read server-side and clears the badge +
    // notification. If markRead fails, the next poll restores the
    // server-truth count (and re-marks while the tab stays open).
    LaunchedEffect(tab, socialRevealed) {
        if (tab == "inbox" && socialRevealed) {
            unread = 0
            clearInboxNotification(ctx)
            ctx.getSharedPreferences("themis", Context.MODE_PRIVATE)
                .edit().putInt("inbox_last_unread", 0).apply()
            runCatching { Api.markRead() }
        }
    }
    var destStack by remember { mutableStateOf<List<Dest>>(emptyList()) }
    val dest = destStack.lastOrNull()
    fun pushDest(d: Dest) { destStack = destStack + d }
    fun popDest() { destStack = destStack.dropLast(1) }
    var handledOpenInbox by remember { mutableIntStateOf(0) }
    LaunchedEffect(openInboxSignal, socialRevealed) {
        if (openInboxSignal > handledOpenInbox && socialRevealed) {
            handledOpenInbox = openInboxSignal
            tab = "inbox"; destStack = emptyList()
        }
    }
    var showPlayer by remember { mutableStateOf(false) }
    val player = remember { PlayerUi() }
    var likedIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var toast by remember { mutableStateOf("") }
    var showYtPrompt by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        val prefs = ctx.getSharedPreferences("themis", android.content.Context.MODE_PRIVATE)
        if (!prefs.getBoolean("yt_prompted", false)) {
            showYtPrompt = true
            prefs.edit().putBoolean("yt_prompted", true).apply()
        }
    }
    if (showYtPrompt) {
        Dialog(onDismissRequest = { showYtPrompt = false }) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Card)
                .border(1.dp, Color(0xFF2A2A2E), RoundedCornerShape(12.dp)).padding(22.dp)) {
                Text("Connect YouTube", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(8.dp))
                Text("Sign in to YouTube so playback works smoothly on your account.",
                    color = Dim, fontSize = 14.sp)
                Spacer(Modifier.height(18.dp))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = { showYtPrompt = false }) { Text("Later", color = Dim) }
                    Spacer(Modifier.width(8.dp))
                    Button(onClick = {
                        showYtPrompt = false
                        ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.youtube.com")))
                    }, colors = androidx.compose.material3.ButtonDefaults.buttonColors(
                        containerColor = Color.White, contentColor = Color.Black)) { Text("Sign in") }
                }
            }
        }
    }

    // POST_NOTIFICATIONS (Android 13+): without it the media
    // notification is hidden and background playback looks dead.
    val notifLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { }
    LaunchedEffect(Unit) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
    // Inbox revealed is when message notifications become real: ask
    // then (API 33+) if the media-playback ask above was declined.
    // Fires once per reveal transition; the system suppresses it
    // after a permanent denial.
    LaunchedEffect(socialRevealed) {
        if (socialRevealed && Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    LaunchedEffect(Unit) {
        // applicationContext: activity relaunch/recreate must not kill
        // the controller binding (Service not registered crash).
        val appCtx = ctx.applicationContext
        val token = SessionToken(appCtx, ComponentName(appCtx, PlaybackService::class.java))
        val future = MediaController.Builder(appCtx, token).buildAsync()
        future.addListener({
            runCatching { player.controller = future.get() }
        }, MoreExecutors.directExecutor())
        runCatching { likedIds = Api.likedTracks().mapNotNull { it.videoId }.toSet() }
    }

    // Poll the controller: position, index, queue truth from the service.
    LaunchedEffect(player.controller) {
        val c = player.controller ?: return@LaunchedEffect
        var lastId: String? = null
        var lastPos = 0L
        while (true) {
            player.playing = c.isPlaying
            player.position = c.currentPosition.coerceAtLeast(0)
            player.duration = c.duration.takeIf { it > 0 } ?: 0L
            player.shuffle = c.shuffleModeEnabled
            player.repeat = c.repeatMode
            val idx = c.currentMediaItemIndex
            if (idx != player.index) player.index = idx
            // Rebuild queue from the timeline if it drifted (process death,
            // notification next, queue edits from elsewhere).
            if (c.mediaItemCount != player.queue.size && c.mediaItemCount > 0) {
                val rebuilt = (0 until c.mediaItemCount).mapNotNull { i ->
                    val item = c.getMediaItemAt(i)
                    val json = item.mediaMetadata.extras?.getString("track_json")
                    if (json != null) runCatching { Track.from(JSONObject(json)) }.getOrNull()
                    else Track(
                        id = item.mediaId, videoId = item.mediaId,
                        title = item.mediaMetadata.title?.toString() ?: "Unknown",
                        artist = item.mediaMetadata.artist?.toString() ?: "",
                    )
                }
                if (rebuilt.isNotEmpty()) player.queue = rebuilt
            }
            val curId = c.currentMediaItem?.mediaId
            if (curId != null && curId != lastId) {
                player.current?.let { Api.event(it, "play", 0) }
                lastId = curId
            }
            lastPos = player.position
            delay(500)
        }
    }

    fun playQueue(tracks: List<Track>, start: Int, appendFlow: Boolean = true, startPositionMs: Long = 0L) {
        val playable = tracks.filter { it.playable }
        if (playable.isEmpty()) { toast = "Nothing playable there."; return }
        val startTrack = tracks.getOrNull(start)
        val startIdx = playable.indexOfFirst { it.videoId == startTrack?.videoId }
            .takeIf { it >= 0 } ?: 0
        val c = player.controller
        if (c == null) { toast = "Player is still starting…"; return }
        player.queue = playable
        player.index = startIdx
        // Discover passes a hook startPositionMs: Media3 lands there
        // on prepare, no label/badge, progress is normal position.
        player.position = startPositionMs
        c.setMediaItems(playable.map { mediaItemOf(it) }, startIdx, startPositionMs)
        c.prepare()
        c.play()
        playable.getOrNull(startIdx + 1)?.videoId?.let { Api.prepare(it) }
        Api.logProof("playQueue n=${playable.size} start=$startIdx id=${playable[startIdx].videoId}")
        if (appendFlow) {
            val seed = playable[startIdx]
            scope.launch {
                // Flow: same-feel radio appended after the chosen list, so
                // playback never just stops at the end of a shelf.
                val extra = runCatching {
                    Api.flow(seed.videoId!!, userId, playable.mapNotNull { it.videoId })
                }.getOrDefault(emptyList())
                val fresh = extra.filter { e -> player.queue.none { it.videoId == e.videoId } }
                if (fresh.isNotEmpty() && player.queue.any { it.videoId == seed.videoId }) {
                    player.queue = player.queue + fresh
                    player.controller?.addMediaItems(fresh.map { mediaItemOf(it) })
                    Api.logProof("flow appended=${fresh.size} queue=${player.queue.size}")
                }
            }
        }
    }

    fun toggleLike(t: Track) {
        val vid = t.videoId ?: return
        val was = vid in likedIds
        likedIds = if (was) likedIds - vid else likedIds + vid
        scope.launch {
            runCatching { Api.toggleLike(t) }
                .onSuccess { liked ->
                    likedIds = if (liked) likedIds + vid else likedIds - vid
                }
                .onFailure { likedIds = if (was) likedIds + vid else likedIds - vid }
        }
    }

    fun playNext(t: Track) {
        val c = player.controller ?: return
        if (player.queue.isEmpty()) { playQueue(listOf(t), 0); return }
        val at = (player.index + 1).coerceAtMost(player.queue.size)
        player.queue = player.queue.toMutableList().apply { add(at, t) }
        c.addMediaItem(at, mediaItemOf(t))
        toast = "Playing next: ${t.title}"
    }

    fun addToQueue(t: Track) {
        val c = player.controller ?: return
        if (player.queue.isEmpty()) { playQueue(listOf(t), 0); return }
        player.queue = player.queue + t
        c.addMediaItem(mediaItemOf(t))
        toast = "Added to queue"
    }

    BackHandler(enabled = showPlayer || dest != null) {
        if (showPlayer) showPlayer = false else popDest()
    }

    val actions = Actions(
        playQueue = { tracks, i -> playQueue(tracks, i) },
        playQueueNoFlow = { tracks, i -> playQueue(tracks, i, appendFlow = false) },
        playDiscover = { tracks, i ->
            // Land on the hook (~30% in, 20-60s) automatically.
            val durMs = tracks.getOrNull(i)?.durationMs ?: 0L
            val startMs = if (durMs > 90_000) (durMs * 3 / 10).coerceIn(20_000L, 60_000L) else 0L
            playQueue(tracks, i, startPositionMs = startMs)
        },
        openArtist = { pushDest(Dest.Artist(it)) },
        openDest = { pushDest(it) },
        toggleLike = { toggleLike(it) },
        likedIds = likedIds,
        playNext = { playNext(it) },
        addToQueue = { addToQueue(it) },
        toast = { toast = it },
        userId = userId,
        currentVideoId = player.current?.videoId,
    )

    Scaffold(
        containerColor = Bg,
        bottomBar = {
            Column {
                if (toast.isNotBlank()) {
                    Row(
                        Modifier.fillMaxWidth().background(Card).padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(toast, color = Color.White, modifier = Modifier.weight(1f), maxLines = 1)
                        IconButton(onClick = { toast = "" }, Modifier.size(28.dp)) {
                            Icon(Icons.Filled.Close, "Dismiss", tint = Dim, modifier = Modifier.size(16.dp))
                        }
                    }
                    LaunchedEffect(toast) { delay(3500); toast = "" }
                }
                player.current?.let { t ->
                    MiniPlayer(t, player.playing,
                        onOpen = { showPlayer = true },
                        onToggle = {
                            if (player.playing) player.controller?.pause()
                            else player.controller?.play()
                        },
                        onNext = { player.controller?.seekToNextMediaItem() })
                }
                Column(Modifier.fillMaxWidth().background(Color.Black)) {
                    Box(Modifier.fillMaxWidth().height(1.dp).background(Color(0xFF232327)))
                    Row(Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 10.dp)) {
                        // id, label, icon, testTag. Inbox only when revealed.
                        val tabs = buildList {
                            add(arrayOf("home", "Home", "tab_home") to Icons.Filled.Home)
                            add(arrayOf("discover", "Discover", "tab_discover") to Icons.Filled.Explore)
                            add(arrayOf("search", "Search", "tab_search") to Icons.Filled.Search)
                            add(arrayOf("library", "Library", "tab_library") to Icons.Filled.LibraryMusic)
                            if (socialRevealed)
                                add(arrayOf("inbox", "Inbox", "tab_inbox") to Icons.Filled.Email)
                            add(arrayOf("you", "You", "tab_you") to Icons.Filled.Person)
                        }
                        tabs.forEach { (meta, icon) ->
                            val (id, label, tag) = meta
                            val selected = tab == id && dest == null
                            val tint = if (selected) Color.White else Dim
                            Column(
                                Modifier.weight(1f).testTag(tag)
                                    .clickable { tab = id; destStack = emptyList() }
                                    .padding(vertical = 2.dp),
                                horizontalAlignment = Alignment.CenterHorizontally) {
                                Box {
                                    Icon(icon, label, tint = tint, modifier = Modifier.size(23.dp))
                                    if (id == "inbox" && unread > 0) {
                                        Box(
                                            Modifier.align(Alignment.TopEnd)
                                                .offset(x = 10.dp, y = (-5).dp)
                                                .defaultMinSize(minWidth = 16.dp, minHeight = 16.dp)
                                                .clip(RoundedCornerShape(8.dp))
                                                .background(Color.White)
                                                .padding(horizontal = 4.dp)
                                                .testTag("inbox_badge"),
                                            contentAlignment = Alignment.Center) {
                                            Text(if (unread > 99) "99+" else unread.toString(),
                                                color = Color.Black, fontSize = 9.sp,
                                                fontWeight = FontWeight.Bold, maxLines = 1)
                                        }
                                    }
                                }
                                Spacer(Modifier.height(3.dp))
                                Text(label, color = tint, fontSize = 10.sp, maxLines = 1,
                                    softWrap = false, overflow = TextOverflow.Ellipsis,
                                    fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal)
                            }
                        }
                    }
                }
            }
        },
    ) { pad ->
        Box(Modifier.fillMaxSize().padding(pad)) {
            val d = dest
            when {
                d is Dest.Artist -> ArtistScreen(d.name, actions) { popDest() }
                d is Dest.Playlist -> PlaylistScreen(d.id, d.name, actions) { popDest() }
                d is Dest.TrackList -> TrackListScreen(d.title, d.tracks, actions) { popDest() }
                d is Dest.Genre -> GenreScreen(d.genre, actions) { popDest() }
                d is Dest.Smart -> SmartScreen(d.key, d.name, actions) { popDest() }
                d is Dest.People -> PeopleListScreen(d, actions) { popDest() }
                d is Dest.UserProfile -> UserProfileScreen(d.handle, actions) { popDest() }
                d is Dest.Recap -> RecapScreen(actions) { popDest() }
                d is Dest.Import -> ImportScreen(actions) { popDest() }
                tab == "home" -> HomeScreen(me, actions)
                tab == "discover" -> DiscoverScreen(actions)
                tab == "search" -> SearchScreen(actions)
                tab == "library" -> LibraryScreen(actions)
                tab == "inbox" && socialRevealed -> InboxScreen(social, actions)
                else -> YouScreen(me, actions, social, socialRevealed, player, onSignOut)
            }
        }
    }

    if (showPlayer) {
        NowPlayingScreen(player, actions, onClose = { showPlayer = false })
    }
}

class Actions(
    val playQueue: (List<Track>, Int) -> Unit,
    val playQueueNoFlow: (List<Track>, Int) -> Unit,
    val playDiscover: (List<Track>, Int) -> Unit,
    val openArtist: (String) -> Unit,
    val openDest: (Dest) -> Unit,
    val toggleLike: (Track) -> Unit,
    val likedIds: Set<String>,
    val playNext: (Track) -> Unit,
    val addToQueue: (Track) -> Unit,
    val toast: (String) -> Unit,
    val userId: String,
    val currentVideoId: String?,
)

@Composable
fun MiniPlayer(t: Track, playing: Boolean, onOpen: () -> Unit, onToggle: () -> Unit, onNext: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().background(Card).clickable { onOpen() }
            .padding(horizontal = 12.dp, vertical = 8.dp).testTag("mini_player"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AsyncImage(t.art(240), null, Modifier.size(48.dp).clip(RoundedCornerShape(8.dp)).background(Bg),
            contentScale = ContentScale.Crop)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(t.title, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(t.artist, color = Dim, maxLines = 1, fontSize = 13.sp, overflow = TextOverflow.Ellipsis)
        }
        IconButton(onClick = onToggle, Modifier.testTag("mini_toggle")) {
            Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, "Play/Pause", tint = Color.White)
        }
        IconButton(onClick = onNext, Modifier.testTag("mini_next")) {
            Icon(Icons.Filled.SkipNext, "Next", tint = Color.White)
        }
    }
}

@Composable
fun TrackRow(
    t: Track, actions: Actions, onClick: () -> Unit,
    subtitle: String? = null,
) {
    val ctx = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    val isCurrent = t.videoId != null && t.videoId == actions.currentVideoId
    Row(
        Modifier.fillMaxWidth().clickable { onClick() }
            .padding(horizontal = 20.dp, vertical = 8.dp)
            .testTag("track_${t.videoId ?: t.id}"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AsyncImage(t.art(240), null,
            Modifier.size(54.dp).clip(RoundedCornerShape(10.dp)).background(Card),
            contentScale = ContentScale.Crop)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(t.title, color = if (isCurrent) Color(0xFF7EE2A0) else Color.White,
                maxLines = 1, fontWeight = FontWeight.SemiBold, overflow = TextOverflow.Ellipsis)
            Text(subtitle ?: t.artist, color = Dim, maxLines = 1, fontSize = 13.sp,
                overflow = TextOverflow.Ellipsis)
        }
        if (t.videoId in actions.likedIds) {
            Icon(Icons.Filled.Favorite, "Liked", tint = Color.White, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(4.dp))
        }
        Box {
            IconButton(onClick = { menu = true }) {
                Icon(Icons.Filled.MoreVert, "More", tint = Dim)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("Play next") }, onClick = { menu = false; actions.playNext(t) })
                DropdownMenuItem(text = { Text("Add to queue") }, onClick = { menu = false; actions.addToQueue(t) })
                DropdownMenuItem(
                    text = { Text(if (t.videoId in actions.likedIds) "Unlike" else "Like") },
                    onClick = { menu = false; actions.toggleLike(t) },
                )
                DropdownMenuItem(text = { Text("Go to artist") },
                    onClick = { menu = false; actions.openArtist(t.artist) })
                DropdownMenuItem(text = { Text("Share") }, onClick = {
                    menu = false
                    shareText(ctx, "${t.title} — ${t.artist}\n$BASE")
                })
            }
        }
    }
}

fun shareText(ctx: android.content.Context, text: String) {
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, text)
    }
    ctx.startActivity(Intent.createChooser(intent, "Share"))
}

@Composable
fun ScreenTitle(title: String, subtitle: String? = null, onBack: (() -> Unit)? = null) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (onBack != null) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White)
            }
        }
        Column(Modifier.weight(1f)) {
            Text(title, color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Black,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) Text(subtitle, color = Dim, fontSize = 14.sp)
        }
    }
}

@Composable
fun LoadingOrError(loading: Boolean, error: String, retry: () -> Unit) {
    if (loading) {
        Box(Modifier.fillMaxWidth().padding(40.dp), Alignment.Center) {
            WavyLoader()
        }
    } else if (error.isNotBlank()) {
        Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(error, color = Dim)
            Spacer(Modifier.height(12.dp))
            OutlinedButton(onClick = retry) { Text("Retry") }
        }
    }
}

// ---------------------------------------------------------------- home

@Composable
fun HomeScreen(me: JSONObject, actions: Actions) {
    var shelves by remember { mutableStateOf<List<Shelf>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var offset by remember { mutableIntStateOf(3) }
    var hasMore by remember { mutableStateOf(true) }
    var loadingMore by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val name = me.optString("display_name").ifBlank { me.optString("username") }

    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching { Api.home(actions.userId) }
                .onSuccess { shelves = it; if (it.isEmpty()) error = "Nothing here yet — like some songs and follow artists." }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load your home." }
            loading = false
        }
    }
    LaunchedEffect(Unit) { load() }

    LazyColumn(Modifier.fillMaxSize()) {
        item {
            Column(Modifier.padding(horizontal = 20.dp, vertical = 14.dp)) {
                Text("Home", color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Black,
                    modifier = Modifier.testTag("home_title"))
                if (name.isNotBlank()) Text("For $name", color = Dim)
            }
        }
        item { LoadingOrError(loading, error) { load() } }
        items(shelves, key = { it.id }) { shelf ->
            Column(Modifier.padding(bottom = 22.dp)) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(shelf.title, color = Color.White, fontSize = 19.sp,
                            fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        shelf.subtitle?.let { Text(it, color = Dim, fontSize = 13.sp, maxLines = 1) }
                    }
                    if (shelf.items.isNotEmpty()) {
                        IconButton(onClick = { actions.playQueue(shelf.items, 0) }) {
                            Icon(Icons.Filled.PlayArrow, "Play shelf", tint = Color.White)
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
                if (shelf.artists.isNotEmpty() && shelf.items.isEmpty()) {
                    LazyRow(contentPadding = PaddingValues(horizontal = 20.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        items(shelf.artists) { (artistName, vid) ->
                            Column(
                                Modifier.width(96.dp).clickable { actions.openArtist(artistName) },
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                AsyncImage(
                                    vid?.let { "https://i.ytimg.com/vi/$it/hqdefault.jpg" }, artistName,
                                    Modifier.size(88.dp).clip(CircleShape).background(Card),
                                    contentScale = ContentScale.Crop,
                                )
                                Spacer(Modifier.height(6.dp))
                                Text(artistName, color = Color.White, fontSize = 13.sp, maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                } else {
                    LazyRow(contentPadding = PaddingValues(horizontal = 20.dp),
                        horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        itemsIndexed(shelf.items) { i, t ->
                            Column(
                                Modifier.width(150.dp).clickable { actions.playQueue(shelf.items, i) }
                                    .testTag("track_${t.videoId ?: t.id}"),
                            ) {
                                AsyncImage(t.art(480), t.title,
                                    Modifier.size(150.dp).clip(RoundedCornerShape(14.dp)).background(Card),
                                    contentScale = ContentScale.Crop)
                                Spacer(Modifier.height(8.dp))
                                Text(t.title, color = Color.White, maxLines = 1,
                                    fontWeight = FontWeight.SemiBold, overflow = TextOverflow.Ellipsis)
                                Text(t.artist, color = Dim, fontSize = 13.sp, maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }
        }
        if (shelves.isNotEmpty() && hasMore) {
            item {
                Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) {
                    OutlinedButton(
                        onClick = {
                            if (loadingMore) return@OutlinedButton
                            loadingMore = true
                            scope.launch {
                                runCatching { Api.homeMore(actions.userId, offset) }
                                    .onSuccess { (more, hm) ->
                                        shelves = shelves + more
                                        hasMore = hm
                                        offset += 3
                                    }
                                    .onFailure { hasMore = false }
                                loadingMore = false
                            }
                        },
                    ) { Text(if (loadingMore) "Loading…" else "More for you") }
                }
            }
        }
    }
}

// ---------------------------------------------------------------- discover

@Composable
fun DiscoverScreen(actions: Actions) {
    var songs by remember { mutableStateOf<List<Track>>(emptyList()) }
    var genres by remember { mutableStateOf<List<Triple<String, Int, String?>>>(emptyList()) }
    var smart by remember { mutableStateOf<List<PlaylistSummary>>(emptyList()) }
    var artists by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()

    fun load() {
        loading = true; error = ""
        // Songs first and independently: one slow section (genres/smart/
        // artists) must never leave Discover on the loader with no songs.
        scope.launch {
            // Retry once, then home feed fallback: Discover must show
            // songs, never a dead error card, on a cold/slow feed build.
            var lastError: Throwable? = null
            for (section in listOf("discover", "discover", "home")) {
                val r = runCatching {
                    Api.get("feed", mapOf(
                        "user_id" to actions.userId, "section" to section, "k" to "30",
                    )).optJSONArray("items").tracks()
                }
                if (r.isSuccess && r.getOrThrow().isNotEmpty()) {
                    songs = r.getOrThrow(); lastError = null; break
                }
                lastError = r.exceptionOrNull()
                android.util.Log.w("THEMIS", "discover feed  failed", lastError)
            }
            if (songs.isEmpty()) error = "Could not load Discover songs."
            loading = false
        }
        scope.launch {
            runCatching {
                val g = Api.get("genres").optJSONArray("items")
                val gl = mutableListOf<Triple<String, Int, String?>>()
                if (g != null) for (i in 0 until g.length()) {
                    val o = g.optJSONObject(i) ?: continue
                    val name = o.optString("genre")
                    if (name.isNotBlank()) gl += Triple(name, o.optInt("count"),
                        Api.mediaUrl(o.optString("cover").ifBlank { null }))
                }
                genres = gl
            }
        }
        scope.launch {
            runCatching {
                val s = Api.get("smart").optJSONArray("lists")
                val sl = mutableListOf<PlaylistSummary>()
                if (s != null) for (i in 0 until s.length()) {
                    val o = s.optJSONObject(i) ?: continue
                    sl += PlaylistSummary(o.optString("key"), o.optString("name"),
                        o.optInt("count"), Api.mediaUrl(o.optString("cover").ifBlank { null }),
                        false, true)
                }
                smart = sl
            }
        }
        scope.launch {
            runCatching {
                val a = Api.get("explore/artists", mapOf("limit" to "20")).optJSONArray("items")
                val al = mutableListOf<Pair<String, String>>()
                if (a != null) for (i in 0 until a.length()) {
                    val o = a.optJSONObject(i) ?: continue
                    val n = o.optString("name")
                    if (n.isNotBlank()) al += n to o.optString("image")
                }
                artists = al
            }
        }
    }
    LaunchedEffect(Unit) { load() }

    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle("Discover") }
        item { LoadingOrError(loading && songs.isEmpty(), if (songs.isEmpty()) error else "") { load() } }
        if (songs.isNotEmpty()) {
            item {
                Text("Songs for you", color = Color.White, fontSize = 19.sp,
                    fontWeight = FontWeight.Bold, fontFamily = Inter,
                    modifier = Modifier.padding(horizontal = 20.dp))
                Spacer(Modifier.height(10.dp))
                LazyRow(contentPadding = PaddingValues(horizontal = 20.dp),
                    horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    items(songs.take(12)) { t ->
                        Column(Modifier.width(150.dp).clickable {
                            actions.playDiscover(songs, songs.indexOf(t))
                        }) {
                            AsyncImage(t.art(480), t.title,
                                Modifier.size(150.dp).clip(RoundedCornerShape(10.dp)).background(Card),
                                contentScale = ContentScale.Crop)
                            Spacer(Modifier.height(8.dp))
                            Text(t.title, color = Color.White, fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold, fontFamily = Inter,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(t.artist, color = Dim, fontSize = 13.sp, fontFamily = Inter,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                Spacer(Modifier.height(24.dp))
            }
            items(songs.drop(12).withIndex().toList()) { (i, t) ->
                TrackRow(t, actions, onClick = { actions.playDiscover(songs, i + 12) })
            }
            item { Spacer(Modifier.height(24.dp)) }
        }
        if (artists.isNotEmpty()) {
            item {
                Text("Artists for you", color = Color.White, fontSize = 19.sp,
                    fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 20.dp))
                Spacer(Modifier.height(10.dp))
                LazyRow(contentPadding = PaddingValues(horizontal = 20.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    items(artists) { (name, image) ->
                        Column(Modifier.width(96.dp).clickable { actions.openArtist(name) },
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            AsyncImage(Api.mediaUrl(image), name,
                                Modifier.size(88.dp).clip(CircleShape).background(Card),
                                contentScale = ContentScale.Crop)
                            Spacer(Modifier.height(6.dp))
                            Text(name, color = Color.White, fontSize = 13.sp, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                Spacer(Modifier.height(24.dp))
            }
        }
        if (smart.isNotEmpty()) {
            item {
                Text("Made for you", color = Color.White, fontSize = 19.sp,
                    fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 20.dp))
                Spacer(Modifier.height(10.dp))
            }
            items(smart) { p ->
                Row(
                    Modifier.fillMaxWidth().clickable { actions.openDest(Dest.Smart(p.id, p.name)) }
                        .padding(horizontal = 20.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    AsyncImage(p.cover, null, Modifier.size(54.dp).clip(RoundedCornerShape(10.dp)).background(Card),
                        contentScale = ContentScale.Crop)
                    Spacer(Modifier.width(14.dp))
                    Column(Modifier.weight(1f)) {
                        Text(p.name, color = Color.White, fontWeight = FontWeight.SemiBold)
                        Text("${p.count} songs", color = Dim, fontSize = 13.sp)
                    }
                    Icon(Icons.Filled.PlayArrow, null, tint = Dim)
                }
            }
            item { Spacer(Modifier.height(24.dp)) }
        }
        if (genres.isNotEmpty()) {
            item {
                Text("Genres", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(horizontal = 20.dp))
                Spacer(Modifier.height(12.dp))
            }
            // Two-column rows inside the LazyColumn (nested grids scroll badly).
            items(genres.chunked(2)) { pair ->
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    for ((name, count, cover) in pair) {
                        Box(
                            Modifier.weight(1f).aspectRatio(1.6f).clip(RoundedCornerShape(14.dp))
                                .background(Card).clickable { actions.openDest(Dest.Genre(name)) },
                        ) {
                            AsyncImage(cover, name, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                            Column(Modifier.align(Alignment.BottomStart).padding(12.dp)) {
                                Text(name, color = Color.White, fontWeight = FontWeight.Bold, maxLines = 1)
                                Text("$count songs", color = Color.White.copy(alpha = 0.8f), fontSize = 12.sp)
                            }
                        }
                    }
                    if (pair.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

// ---------------------------------------------------------------- search

@Composable
fun SearchScreen(actions: Actions) {
    var query by remember { mutableStateOf("") }
    var suggestions by remember { mutableStateOf<List<String>>(emptyList()) }
    var results by remember { mutableStateOf<List<Track>>(emptyList()) }
    var similar by remember { mutableStateOf<List<Track>>(emptyList()) }
    var artistTracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var versions by remember { mutableStateOf<List<Track>>(emptyList()) }
    var seedArtist by remember { mutableStateOf<String?>(null) }
    var searching by remember { mutableStateOf(false) }
    var searched by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()

    fun runSearch(q: String) {
        if (q.isBlank()) return
        searching = true; searched = true; error = ""; suggestions = emptyList()
        scope.launch {
            runCatching { Api.search(q) }
                .onSuccess { o ->
                    results = o.optJSONArray("results").tracks()
                    similar = o.optJSONArray("similar").tracks()
                    artistTracks = o.optJSONArray("artist_tracks").tracks()
                    versions = o.optJSONArray("versions").tracks()
                    val seed = o.optJSONObject("seed")
                    seedArtist = if (o.optBoolean("artist_match") && seed != null)
                        seed.optString("artist").ifBlank { null } else null
                }
                .onFailure { error = (it as? ApiException)?.message ?: "Search failed." }
            searching = false
        }
    }

    LaunchedEffect(query) {
        if (query.length < 2) { suggestions = emptyList(); return@LaunchedEffect }
        delay(300)
        runCatching { Api.suggest(query) }.onSuccess { suggestions = it }
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle("Search") }
        item {
            OutlinedTextField(
                query, { query = it }, label = { Text("Songs, artists…") },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp).testTag("search_field"),
                singleLine = true,
                trailingIcon = {
                    IconButton(onClick = { runSearch(query.trim()) }, Modifier.testTag("search_go")) {
                        Icon(Icons.Filled.Search, "Search")
                    }
                },
            )
            Spacer(Modifier.height(12.dp))
        }
        if (searching) item { LoadingOrError(true, "") {} }
        if (error.isNotBlank()) item { LoadingOrError(false, error) { runSearch(query.trim()) } }
        if (!searched && suggestions.isNotEmpty()) {
            items(suggestions) { s ->
                Row(
                    Modifier.fillMaxWidth().clickable { query = s; runSearch(s) }
                        .padding(horizontal = 20.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Filled.Search, null, tint = Dim, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(12.dp))
                    Text(s, color = Color.White)
                }
            }
        }
        seedArtist?.let { artist ->
            item {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp)
                        .clip(RoundedCornerShape(14.dp)).background(Card)
                        .clickable { actions.openArtist(artist) }.padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    AsyncImage(results.firstOrNull()?.art(240), artist,
                        Modifier.size(64.dp).clip(CircleShape).background(Bg),
                        contentScale = ContentScale.Crop)
                    Spacer(Modifier.width(14.dp))
                    Column {
                        Text(artist, color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                        Text("Artist", color = Dim, fontSize = 13.sp)
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
        if (results.isNotEmpty()) {
            item { SectionHeader("Songs") }
            itemsIndexed(results) { i, t ->
                TrackRow(t, actions, onClick = { actions.playQueue(results, i) })
            }
        }
        if (artistTracks.isNotEmpty()) {
            item { SectionHeader("More from ${seedArtist ?: "this artist"}") }
            itemsIndexed(artistTracks) { i, t ->
                TrackRow(t, actions, onClick = { actions.playQueue(artistTracks, i) })
            }
        }
        if (versions.isNotEmpty()) {
            item { SectionHeader("Other versions") }
            itemsIndexed(versions) { i, t ->
                TrackRow(t, actions, onClick = { actions.playQueue(versions, i) })
            }
        }
        if (similar.isNotEmpty()) {
            item { SectionHeader("Because of this") }
            itemsIndexed(similar) { i, t ->
                TrackRow(t, actions, onClick = { actions.playQueue(similar, i) })
            }
        }
        if (searched && !searching && results.isEmpty() && error.isBlank()) {
            item {
                Text("No results for \"$query\"", color = Dim,
                    modifier = Modifier.padding(24.dp))
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun SectionHeader(text: String) {
    Text(text, color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold,
        modifier = Modifier.padding(horizontal = 20.dp, vertical = 12.dp))
}

// ---------------------------------------------------------------- library

@Composable
fun LibraryScreen(actions: Actions) {
    var likedCount by remember { mutableIntStateOf(0) }
    var playlists by remember { mutableStateOf<List<PlaylistSummary>>(emptyList()) }
    var shared by remember { mutableStateOf<List<PlaylistSummary>>(emptyList()) }
    var follows by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var showCreate by remember { mutableStateOf(false) }
    var newName by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()

    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching {
                val o = Api.get("library")
                likedCount = o.optJSONObject("liked")?.optInt("count") ?: actions.likedIds.size
                playlists = o.optJSONArray("playlists").playlists()
                shared = o.optJSONArray("shared").playlists()
                val f = o.optJSONArray("follows")
                val fl = mutableListOf<Pair<String, String>>()
                if (f != null) for (i in 0 until f.length()) {
                    val fo = f.optJSONObject(i)
                    if (fo != null) {
                        val n = fo.optString("name")
                        if (n.isNotBlank()) fl += n to fo.optString("image")
                    } else {
                        val n = f.optString(i)
                        if (n.isNotBlank()) fl += n to ""
                    }
                }
                follows = fl
            }.onFailure { error = (it as? ApiException)?.message ?: "Could not load your library." }
            loading = false
        }
    }
    LaunchedEffect(Unit) { load() }

    if (showCreate) {
        AlertDialog(containerColor = Card, titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { showCreate = false },
            title = { Text("New playlist") },
            text = {
                OutlinedTextField(newName, { newName = it }, label = { Text("Name") }, singleLine = true)
            },
            confirmButton = {
                TextButton(onClick = {
                    val name = newName.trim()
                    showCreate = false; newName = ""
                    if (name.isNotBlank()) scope.launch {
                        runCatching { Api.post("playlists", JSONObject().put("name", name)) }
                            .onSuccess { load() }
                            .onFailure { actions.toast("Could not create playlist") }
                    }
                }) { Text("Create") }
            },
            dismissButton = { TextButton(onClick = { showCreate = false }) { Text("Cancel") } },
        )
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { ScreenTitle("Library") }
                IconButton(onClick = { showCreate = true }, Modifier.padding(end = 12.dp)) {
                    Icon(Icons.Filled.Add, "New playlist", tint = Color.White)
                }
            }
        }
        item { LoadingOrError(loading, error) { load() } }
        item {
            Row(
                Modifier.fillMaxWidth().clickable {
                    scope.launch {
                        runCatching { Api.likedTracks() }
                            .onSuccess { actions.openDest(Dest.TrackList("Liked Songs", it)) }
                            .onFailure { actions.toast("Could not load liked songs") }
                    }
                }.padding(horizontal = 20.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.size(54.dp).clip(RoundedCornerShape(10.dp)).background(Color.White),
                    Alignment.Center) {
                    Icon(Icons.Filled.Favorite, null, tint = Color.Black)
                }
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text("Liked Songs", color = Color.White, fontWeight = FontWeight.SemiBold)
                    Text("$likedCount songs", color = Dim, fontSize = 13.sp)
                }
            }
        }
        if (playlists.isNotEmpty()) {
            item { SectionHeader("Your playlists") }
            items(playlists) { p -> PlaylistRow(p) { actions.openDest(Dest.Playlist(p.id, p.name)) } }
        }
        if (shared.isNotEmpty()) {
            item { SectionHeader("Shared with you") }
            items(shared) { p -> PlaylistRow(p) { actions.openDest(Dest.Playlist(p.id, p.name)) } }
        }
        if (follows.isNotEmpty()) {
            item { SectionHeader("Artists you follow") }
            items(follows) { (name, image) ->
                Row(
                    Modifier.fillMaxWidth().clickable { actions.openArtist(name) }
                        .padding(horizontal = 20.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    AsyncImage(Api.mediaUrl(image), name,
                        Modifier.size(54.dp).clip(CircleShape).background(Card),
                        contentScale = ContentScale.Crop)
                    Spacer(Modifier.width(14.dp))
                    Text(name, color = Color.White, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun PlaylistRow(p: PlaylistSummary, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable { onClick() }
            .padding(horizontal = 20.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        AsyncImage(p.cover, null, Modifier.size(54.dp).clip(RoundedCornerShape(10.dp)).background(Card),
            contentScale = ContentScale.Crop)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(p.name, color = Color.White, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Text("${p.count} songs" + if (p.collab) " · shared" else "", color = Dim, fontSize = 13.sp)
        }
        Icon(Icons.Filled.PlayArrow, null, tint = Dim)
    }
}

// ---------------------------------------------------------------- detail screens

@Composable
fun TrackListScreen(title: String, tracks: List<Track>, actions: Actions, onBack: () -> Unit) {
    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle(title, "${tracks.size} songs", onBack) }
        item { PlayAllRow(tracks, actions) }
        itemsIndexed(tracks) { i, t ->
            TrackRow(t, actions, onClick = { actions.playQueue(tracks, i) })
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun PlayAllRow(tracks: List<Track>, actions: Actions) {
    if (tracks.isEmpty()) return
    Row(Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Button(onClick = { actions.playQueue(tracks, 0) }, Modifier.weight(1f).height(48.dp)) {
            Icon(Icons.Filled.PlayArrow, null); Spacer(Modifier.width(6.dp)); Text("Play")
        }
        OutlinedButton(
            onClick = { actions.playQueue(tracks.shuffled(), 0) },
            Modifier.weight(1f).height(48.dp),
        ) {
            Icon(Icons.Filled.Shuffle, null); Spacer(Modifier.width(6.dp)); Text("Shuffle")
        }
    }
}

@Composable
fun PlaylistScreen(id: String, name: String, actions: Actions, onBack: () -> Unit) {
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var title by remember { mutableStateOf(name) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching { Api.get("playlists/$id") }
                .onSuccess {
                    title = it.optString("name").ifBlank { name }
                    tracks = it.optJSONArray("items").tracks()
                }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load playlist." }
            loading = false
        }
    }
    LaunchedEffect(id) { load() }
    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle(title, "${tracks.size} songs", onBack) }
        item { LoadingOrError(loading, error) { load() } }
        item { PlayAllRow(tracks, actions) }
        item {
            Row(Modifier.padding(horizontal = 20.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = {
                    scope.launch {
                        runCatching { Api.post("playlists/$id/collab") }
                            .onSuccess {
                                val url = it.optString("url").ifBlank { "$BASE" }
                                shareText(ctx, "Join my THEMIS playlist \"$title\": $url")
                            }
                            .onFailure { actions.toast("Sharing is not available for this playlist") }
                    }
                }) {
                    Icon(Icons.Filled.Share, null, Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp)); Text("Share / invite")
                }
            }
        }
        itemsIndexed(tracks) { i, t ->
            TrackRow(t, actions, onClick = { actions.playQueue(tracks, i) })
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun GenreScreen(genre: String, actions: Actions, onBack: () -> Unit) {
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching {
                Api.get("genre/station", mapOf("genre" to genre, "limit" to "30"))
                    .optJSONArray("items").tracks()
            }.onSuccess { tracks = it }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load this genre." }
            loading = false
        }
    }
    LaunchedEffect(genre) { load() }
    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle(genre, "${tracks.size} songs", onBack) }
        item { LoadingOrError(loading, error) { load() } }
        item { PlayAllRow(tracks, actions) }
        item {
            OutlinedButton(
                onClick = {
                    scope.launch {
                        runCatching { Api.post("genre/playlist", JSONObject().put("genre", genre)) }
                            .onSuccess { actions.toast("Saved to your library") }
                            .onFailure { actions.toast("Could not save genre playlist") }
                    }
                },
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 4.dp),
            ) { Text("Save as playlist") }
        }
        itemsIndexed(tracks) { i, t ->
            TrackRow(t, actions, onClick = { actions.playQueue(tracks, i) })
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun SmartScreen(key: String, name: String, actions: Actions, onBack: () -> Unit) {
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching { Api.get("smart/$key").optJSONArray("items").tracks() }
                .onSuccess { tracks = it }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load this mix." }
            loading = false
        }
    }
    LaunchedEffect(key) { load() }
    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle(name, "${tracks.size} songs", onBack) }
        item { LoadingOrError(loading, error) { load() } }
        item { PlayAllRow(tracks, actions) }
        itemsIndexed(tracks) { i, t ->
            TrackRow(t, actions, onClick = { actions.playQueue(tracks, i) })
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

@Composable
fun ArtistScreen(name: String, actions: Actions, onBack: () -> Unit) {
    var image by remember { mutableStateOf<String?>(null) }
    var bio by remember { mutableStateOf<String?>(null) }
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var releases by remember { mutableStateOf<List<Triple<String, String, List<Track>>>>(emptyList()) }
    var similar by remember { mutableStateOf<List<Pair<String, String?>>>(emptyList()) }
    var following by remember { mutableStateOf<Boolean?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()

    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching {
                val o = Api.get("artist", mapOf("name" to name))
                image = Api.mediaUrl(o.optString("image").ifBlank { null })
                bio = o.optString("bio").ifBlank { null }
                tracks = o.optJSONArray("tracks").tracks()
                val rel = mutableListOf<Triple<String, String, List<Track>>>()
                o.optJSONArray("releases")?.let { arr ->
                    for (i in 0 until arr.length()) {
                        val r = arr.optJSONObject(i) ?: continue
                        val items = r.optJSONArray("items").tracks()
                        if (items.isNotEmpty()) {
                            val year = r.optString("year")
                            rel += Triple(
                                r.optString("name"),
                                listOf(r.optString("type"), year).filter { it.isNotBlank() }
                                    .joinToString(" · "),
                                items,
                            )
                        }
                    }
                }
                releases = rel
                val sim = mutableListOf<Pair<String, String?>>()
                o.optJSONArray("similar")?.let { arr ->
                    for (i in 0 until arr.length()) {
                        val s = arr.optJSONObject(i) ?: continue
                        val n = s.optString("name")
                        if (n.isNotBlank()) sim += n to Api.mediaUrl(s.optString("thumbnail").ifBlank { null })
                    }
                }
                similar = sim
                runCatching {
                    val f = Api.get("follows").optJSONArray("follows")
                    var found = false
                    if (f != null) for (i in 0 until f.length()) {
                        val fo = f.optJSONObject(i)
                        val n = fo?.optString("name") ?: f.optString(i)
                        if (n.equals(name, ignoreCase = true)) found = true
                    }
                    following = found
                }
            }.onFailure { error = (it as? ApiException)?.message ?: "Could not load this artist." }
            loading = false
        }
    }
    LaunchedEffect(name) { load() }

    LazyColumn(Modifier.fillMaxSize()) {
        item {
            Box(Modifier.fillMaxWidth().aspectRatio(1.4f).background(Card)) {
                AsyncImage(image, name, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                IconButton(onClick = onBack, Modifier.padding(12.dp)) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White)
                }
                Column(Modifier.align(Alignment.BottomStart).padding(20.dp)) {
                    Text(name, color = Color.White, fontSize = 36.sp, fontWeight = FontWeight.Black)
                    Text("${tracks.size} songs", color = Color.White.copy(alpha = 0.85f))
                }
            }
        }
        item { LoadingOrError(loading, error) { load() } }
        item {
            Row(
                Modifier.padding(horizontal = 20.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Button(
                    onClick = { if (tracks.isNotEmpty()) actions.playQueue(tracks, 0) },
                    Modifier.weight(1f).height(48.dp),
                ) {
                    Icon(Icons.Filled.PlayArrow, null); Spacer(Modifier.width(6.dp)); Text("Play")
                }
                OutlinedButton(
                    onClick = {
                        scope.launch {
                            // Artist radio: endless, leaves the catalogue behind.
                            val radio = runCatching {
                                Api.artistRadio(name, actions.userId, emptyList())
                            }.getOrDefault(emptyList())
                            if (radio.isNotEmpty()) actions.playQueueNoFlow(radio, 0)
                            else actions.toast("Radio is not available for $name yet")
                        }
                    },
                    Modifier.weight(1f).height(48.dp),
                ) { Text("Radio") }
                following?.let { isFollowing ->
                    OutlinedButton(onClick = {
                        following = !isFollowing
                        scope.launch {
                            runCatching { Api.toggleFollow(name) }
                                .onSuccess { following = it }
                                .onFailure { following = isFollowing }
                        }
                    }) { Text(if (isFollowing) "Following" else "Follow") }
                }
            }
        }
        bio?.let { b ->
            item {
                Text(b, color = Dim, modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
                    maxLines = 6, overflow = TextOverflow.Ellipsis)
            }
        }
        if (tracks.isNotEmpty()) {
            item { SectionHeader("Top songs") }
            itemsIndexed(tracks.take(15)) { i, t ->
                TrackRow(t, actions, onClick = { actions.playQueue(tracks, i) })
            }
        }
        for ((relName, relSub, relTracks) in releases) {
            item(key = "rel-$relName") {
                SectionHeader(relName)
                Text(relSub, color = Dim, fontSize = 13.sp,
                    modifier = Modifier.padding(horizontal = 20.dp))
            }
            itemsIndexed(relTracks) { i, t ->
                TrackRow(t, actions, onClick = { actions.playQueue(relTracks, i) })
            }
        }
        if (similar.isNotEmpty()) {
            item { SectionHeader("Similar artists") }
            item {
                LazyRow(contentPadding = PaddingValues(horizontal = 20.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    items(similar) { (n, img) ->
                        Column(Modifier.width(96.dp).clickable { actions.openArtist(n) },
                            horizontalAlignment = Alignment.CenterHorizontally) {
                            AsyncImage(img, n, Modifier.size(88.dp).clip(CircleShape).background(Card),
                                contentScale = ContentScale.Crop)
                            Spacer(Modifier.height(6.dp))
                            Text(n, color = Color.White, fontSize = 13.sp, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}


// ---------------------------------------------------------------- inbox / notes

@Composable
fun NoteAvatar(picture: String?, name: String, size: Int = 56) {
    if (!picture.isNullOrBlank()) {
        AsyncImage(picture, null,
            Modifier.size(size.dp).clip(CircleShape).background(Card),
            contentScale = ContentScale.Crop)
    } else {
        Box(Modifier.size(size.dp).clip(CircleShape).background(Card)
            .border(1.dp, Color(0xFF2A2A2E), CircleShape), Alignment.Center) {
            Text(name.trim().firstOrNull()?.uppercase() ?: "?",
                color = Color.White, fontWeight = FontWeight.Bold,
                fontSize = (size / 2.6).sp)
        }
    }
}

/** Notes tray: avatar + bubble (their line, or song title · artist),
 *  yours first. Shared by Inbox and the profile. Tapping your bubble
 *  sets/clears your 24h note. */
@Composable
fun NotesTray(notes: List<FriendNote>, loading: Boolean, social: SocialMe?,
              onChanged: () -> Unit) {
    val scope = rememberCoroutineScope()
    var editing by remember { mutableStateOf(false) }
    var draft by remember { mutableStateOf("") }
    val mine = notes.firstOrNull { it.isSelf }
    // Always show your slot first, even before you have a note.
    val shown = if (mine != null) notes else listOf(
        FriendNote(social?.handle ?: "", "Your note", social?.picture,
            "", "", "", "", true)
    ) + notes

    if (editing) {
        AlertDialog(containerColor = Card, titleContentColor = Color.White,
            textContentColor = Dim, onDismissRequest = { editing = false },
            title = { Text("Your note") },
            text = {
                Column {
                    Text("Shows above your profile for 24 hours.", color = Dim, fontSize = 13.sp)
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(draft, { draft = it.take(80) }, singleLine = true,
                        placeholder = { Text("Share a thought…") },
                        modifier = Modifier.testTag("note_field"))
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    editing = false
                    scope.launch {
                        runCatching { Api.setNote(draft) }.onSuccess { onChanged() }
                    }
                }) { Text("Share") }
            },
            dismissButton = {
                Row {
                    if (mine != null) TextButton(onClick = {
                        editing = false
                        scope.launch {
                            runCatching {
                                Api.post("social/notes",
                                    JSONObject().put("clear", true))
                            }.onSuccess { onChanged() }
                        }
                    }) { Text("Clear", color = Dim) }
                    TextButton(onClick = { editing = false }) { Text("Cancel", color = Dim) }
                }
            })
    }

    if (loading && notes.isEmpty()) {
        Box(Modifier.fillMaxWidth().padding(vertical = 18.dp), Alignment.Center) {
            WavyLoader()
        }
        return
    }
    LazyRow(
        Modifier.fillMaxWidth().testTag("notes_tray"),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        items(shown, key = { it.handle + it.isSelf }) { note ->
            Column(
                Modifier.width(78.dp)
                    .then(if (note.isSelf) Modifier.clickable {
                        draft = mine?.text ?: ""; editing = true
                    } else Modifier)
                    .testTag("note_${note.handle}"),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                // Bubble above the avatar, Instagram-notes style, B/W.
                Box(
                    Modifier.clip(RoundedCornerShape(14.dp)).background(Card)
                        .border(1.dp, Color(0xFF2A2A2E), RoundedCornerShape(14.dp))
                        .padding(horizontal = 9.dp, vertical = 6.dp),
                ) {
                    Text(
                        note.bubble.ifBlank {
                            if (note.isSelf) "Share a thought…" else "♪"
                        },
                        color = if (note.bubble.isBlank()) Dim else Color.White,
                        fontSize = 11.sp, lineHeight = 14.sp, maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Spacer(Modifier.height(7.dp))
                NoteAvatar(note.picture, note.displayName)
                Spacer(Modifier.height(5.dp))
                Text(if (note.isSelf) "Your note" else note.displayName,
                    color = Dim, fontSize = 11.sp, maxLines = 1,
                    overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
fun InboxScreen(social: SocialMe?, actions: Actions) {
    val scope = rememberCoroutineScope()
    var notes by remember { mutableStateOf<List<FriendNote>>(emptyList()) }
    var messages by remember { mutableStateOf<List<ChatMessage>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var draft by remember { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    val listState = rememberLazyListState()

    fun loadNotes() {
        scope.launch {
            runCatching { Api.friendNotes() }.onSuccess { notes = it }
        }
    }
    LaunchedEffect(Unit) {
        runCatching {
            notes = Api.friendNotes()
            messages = Api.chatMessages()
        }.onFailure { error = "Could not load your inbox." }
        loading = false
        // Keep the room fresh while the tab is open.
        while (true) {
            delay(20_000)
            runCatching { Api.chatMessages() }.onSuccess { messages = it }
        }
    }
    LaunchedEffect(messages.size) {
        if (messages.isNotEmpty())
            runCatching { listState.animateScrollToItem(messages.size - 1) }
    }

    fun send() {
        val text = draft.trim()
        if (text.isEmpty() || sending) return
        sending = true; draft = ""
        messages = messages + ChatMessage(social?.handle ?: "you", text, "")
        scope.launch {
            runCatching { Api.sendChat(text) }
                .onSuccess {
                    runCatching { Api.chatMessages() }.onSuccess { m -> messages = m }
                }
                .onFailure { actions.toast("Message did not send") }
            sending = false
        }
    }

    Column(Modifier.fillMaxSize().testTag("inbox_screen")) {
        Box(Modifier.testTag("inbox_title")) {
            ScreenTitle("Inbox", "Notes from people you follow")
        }
        NotesTray(notes, loading, social) { loadNotes() }
        Spacer(Modifier.height(8.dp))
        Box(Modifier.fillMaxWidth().height(1.dp).background(Color(0xFF232327)))
        when {
            loading -> Box(Modifier.weight(1f).fillMaxWidth(), Alignment.Center) {
                WavyLoader()
            }
            error.isNotBlank() && messages.isEmpty() ->
                Box(Modifier.weight(1f).fillMaxWidth().padding(24.dp), Alignment.Center) {
                    Text(error, color = Dim, fontSize = 14.sp)
                }
            messages.isEmpty() ->
                Box(Modifier.weight(1f).fillMaxWidth().padding(24.dp), Alignment.Center) {
                    Text("No messages yet. Say hello.", color = Dim, fontSize = 14.sp)
                }
            else -> LazyColumn(
                Modifier.weight(1f).fillMaxWidth().testTag("inbox_messages"),
                state = listState,
                contentPadding = PaddingValues(horizontal = 20.dp, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                items(messages) { msg ->
                    val isSelf = social != null && msg.from == social.handle
                    Row(verticalAlignment = Alignment.Top) {
                        NoteAvatar(
                            if (isSelf) social?.picture else null,
                            msg.from.ifBlank { "?" }, size = 36)
                        Spacer(Modifier.width(10.dp))
                        Column(Modifier.weight(1f)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(if (isSelf) "You" else "@${msg.from}",
                                    color = Color.White, fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold)
                                if (msg.ts.length >= 16) {
                                    Spacer(Modifier.width(8.dp))
                                    Text(msg.ts.substring(11, 16), color = Dim, fontSize = 11.sp)
                                }
                            }
                            Text(msg.text, color = Color.White, fontSize = 14.sp,
                                lineHeight = 19.sp)
                        }
                    }
                }
            }
        }
        Row(
            Modifier.fillMaxWidth().background(Color.Black)
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier.weight(1f).clip(RoundedCornerShape(22.dp)).background(Card)
                    .border(1.dp, Color(0xFF2A2A2E), RoundedCornerShape(22.dp))
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                if (draft.isEmpty())
                    Text("Message…", color = Dim, fontSize = 14.sp)
                BasicTextField(
                    value = draft, onValueChange = { draft = it.take(500) },
                    singleLine = true,
                    textStyle = TextStyle(color = Color.White, fontSize = 14.sp,
                        fontFamily = Inter),
                    cursorBrush = SolidColor(Color.White),
                    modifier = Modifier.fillMaxWidth().testTag("inbox_field"),
                )
            }
            Spacer(Modifier.width(10.dp))
            Box(
                Modifier.size(44.dp).clip(CircleShape)
                    .background(if (draft.isBlank()) Card else Color.White)
                    .clickable { send() }.testTag("inbox_send"),
                Alignment.Center,
            ) {
                Icon(Icons.Filled.Send, "Send",
                    tint = if (draft.isBlank() || sending) Dim else Color.Black,
                    modifier = Modifier.size(19.dp))
            }
        }
    }
}

// ---------------------------------------------------------------- you / settings

@Composable
fun YouScreen(me: JSONObject, actions: Actions, social: SocialMe? = null,
              socialRevealed: Boolean = false, player: PlayerUi? = null,
              onSignOut: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var displayName by remember { mutableStateOf(me.optString("display_name")) }
    var editingName by remember { mutableStateOf(false) }
    var nameDraft by remember { mutableStateOf(displayName) }
    var quality by remember { mutableStateOf(Api.quality) }
    var animated by remember { mutableStateOf(Api.animatedArt) }
    var history by remember { mutableStateOf<List<Pair<String, List<Track>>>>(emptyList()) }
    LaunchedEffect(Unit) {
        runCatching {
            val days = Api.get("history").optJSONArray("days")
            val out = mutableListOf<Pair<String, List<Track>>>()
            if (days != null) for (i in 0 until minOf(days.length(), 7)) {
                val d = days.optJSONObject(i) ?: continue
                val ts = mutableListOf<Track>()
                d.optJSONArray("tracks")?.let { arr ->
                    for (j in 0 until arr.length()) {
                        val row = arr.optJSONObject(j) ?: continue
                        val t = row.optJSONObject("track") ?: row
                        val track = Track.from(t)
                        if (track.playable) ts += track
                    }
                }
                if (ts.isNotEmpty()) out += d.optString("date") to ts
            }
            history = out
        }
    }

    if (editingName) {
        AlertDialog(containerColor = Card, titleContentColor = Color.White, textContentColor = Dim,
            onDismissRequest = { editingName = false },
            title = { Text("Display name") },
            text = { OutlinedTextField(nameDraft, { nameDraft = it }, singleLine = true) },
            confirmButton = {
                TextButton(onClick = {
                    editingName = false
                    scope.launch {
                        runCatching {
                            Api.patch("account", JSONObject().put("display_name", nameDraft.trim()))
                        }.onSuccess { displayName = it.optString("display_name").ifBlank { nameDraft } }
                            .onFailure { actions.toast("Could not save name") }
                    }
                }) { Text("Save") }
            },
            dismissButton = { TextButton(onClick = { editingName = false }) { Text("Cancel") } },
        )
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle("You") }
        // Profile bubble is Now Playing only, live with the song.
        // Notes live in the inbox, never here.
        val np = player?.current
        if (player?.playing == true && np != null) {
            item {
                Column(
                    Modifier.padding(horizontal = 20.dp, vertical = 6.dp)
                        .clip(RoundedCornerShape(18.dp)).background(Card)
                        .border(1.dp, Color(0xFF2A2A2E), RoundedCornerShape(18.dp))
                        .padding(horizontal = 16.dp, vertical = 12.dp)
                        .testTag("profile_now_playing"),
                ) {
                    Text("NOW PLAYING", color = Dim, fontSize = 10.sp,
                        fontWeight = FontWeight.Bold)
                    Text(np.title, color = Color.White, fontSize = 16.sp,
                        fontWeight = FontWeight.SemiBold, maxLines = 1)
                    Text(np.artist, color = Dim, fontSize = 13.sp, maxLines = 1)
                }
            }
        }
        item {
            Row(Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                AsyncImage(Api.mediaUrl(me.optString("picture").ifBlank { null }), null,
                    Modifier.size(64.dp).clip(CircleShape).background(Card),
                    contentScale = ContentScale.Crop)
                Spacer(Modifier.width(16.dp))
                Column(Modifier.weight(1f)) {
                    Text(displayName.ifBlank { me.optString("username") }, color = Color.White,
                        fontSize = 20.sp, fontWeight = FontWeight.Bold)
                    Text(me.optString("email").ifBlank { me.optString("username") },
                        color = Dim, fontSize = 13.sp)
                }
                TextButton(onClick = { nameDraft = displayName; editingName = true }) { Text("Edit") }
            }
        }
        if (social != null) {
            item {
                SocialCounts(
                    displayHandle = social.handle,
                    followers = social.followersCount,
                    following = social.followingCount,
                    onFollowers = {
                        actions.openDest(Dest.People(
                            "Followers", null, "followers", social.followersItems))
                    },
                    onFollowing = {
                        actions.openDest(Dest.People(
                            "Following", null, "following", social.followingItems))
                    },
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 4.dp)
                        .testTag("profile_social_counts"),
                )
            }
        }
        item {
            Column(Modifier.padding(horizontal = 20.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick = { actions.openDest(Dest.Recap) },
                    Modifier.fillMaxWidth().height(52.dp)) { Text("Your Recap") }
                OutlinedButton(onClick = { actions.openDest(Dest.Import) },
                    Modifier.fillMaxWidth().height(52.dp)) { Text("Import music") }
                OutlinedButton(onClick = {
                    scope.launch {
                        runCatching { Api.post("taste/link") }
                            .onSuccess {
                                val url = it.optString("url").ifBlank { BASE }
                                shareText(ctx, "Compare taste with me on THEMIS: $url")
                            }
                            .onFailure { actions.toast("Taste link is not available right now") }
                    }
                }, Modifier.fillMaxWidth().height(52.dp)) { Text("Share taste match") }
            }
        }
        item { SectionHeader("Settings") }
        item {
            Column(Modifier.padding(horizontal = 20.dp)) {
                Text("Audio quality", color = Color.White, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for ((value, label) in listOf("high" to "High", "low" to "Data saver")) {
                        FilterChip(
                            selected = quality == value,
                            onClick = { quality = value; Api.quality = value },
                            label = { Text(label) },
                        )
                    }
                }
                Spacer(Modifier.height(20.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Animated covers", color = Color.White, fontWeight = FontWeight.SemiBold)
                        Text("Moving artwork in the player", color = Dim, fontSize = 13.sp)
                    }
                    Switch(checked = animated, onCheckedChange = {
                        animated = it; Api.animatedArt = it
                    })
                }
                Spacer(Modifier.height(20.dp))
                                OutlinedButton(onClick = {
                    ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.youtube.com")))
                }, Modifier.fillMaxWidth().height(52.dp)) { Text("Connect YouTube") }
                Spacer(Modifier.height(10.dp))
                OutlinedButton(onClick = {
                    ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("$BASE/static/themis.apk")))
                }, Modifier.fillMaxWidth().height(52.dp)) { Text("Check for update") }
                Spacer(Modifier.height(10.dp))
                Text("THEMIS Android · Your chief music officer", color = Dim, fontSize = 13.sp)
                Spacer(Modifier.height(10.dp))
                OutlinedButton(onClick = {
                    scope.launch {
                        runCatching { Api.post("algorithm/reset") }
                            .onSuccess { actions.toast("Recommendations reset") }
                            .onFailure { actions.toast("Could not reset recommendations") }
                    }
                }) { Text("Reset recommendations") }
                Spacer(Modifier.height(12.dp))
                Text(
                    "If playback stops in the background, allow THEMIS to run " +
                        "unrestricted in your phone's battery settings (Tecno/Infinix/Xiaomi " +
                        "kill background apps aggressively).",
                    color = Dim, fontSize = 13.sp,
                )
            }
        }
        if (history.isNotEmpty()) {
            item { SectionHeader("Recently played") }
            for ((date, tracks) in history) {
                item(key = "hist-$date") {
                    Text(date, color = Dim, fontSize = 13.sp,
                        modifier = Modifier.padding(horizontal = 20.dp, vertical = 6.dp))
                }
                itemsIndexed(tracks.take(10)) { i, t ->
                    TrackRow(t, actions, onClick = { actions.playQueue(tracks, i) })
                }
            }
        }
        item {
            Spacer(Modifier.height(28.dp))
            OutlinedButton(
                onClick = onSignOut,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp).height(52.dp),
            ) { Text("Sign out") }
            Spacer(Modifier.height(24.dp))
        }
    }
}

// ------------------------------------------------- followers / following

/** "@handle · N followers · N following" with both counts tappable.
 *  Following includes followed artists (merged server-side), so there
 *  is no separate Artists count anywhere on the profile. */
@Composable
fun SocialCounts(displayHandle: String?, followers: Int, following: Int,
                 onFollowers: () -> Unit, onFollowing: () -> Unit,
                 modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        if (!displayHandle.isNullOrBlank()) {
            Text("@$displayHandle  \u00b7  ", color = Dim, fontSize = 13.sp)
        }
        Text("$followers followers", color = Dim, fontSize = 13.sp,
            modifier = Modifier.clickable { onFollowers() }
                .padding(vertical = 6.dp).testTag("profile_followers_count"))
        Text("  \u00b7  ", color = Dim, fontSize = 13.sp)
        Text("$following following", color = Dim, fontSize = 13.sp,
            modifier = Modifier.clickable { onFollowing() }
                .padding(vertical = 6.dp).testTag("profile_following_count"))
    }
}

/** Followers/Following list: users and (in Following) artists in one
 *  list. Seed items render instantly; the profile JSON is refetched
 *  so the list is never staler than the counts that opened it. */
@Composable
fun PeopleListScreen(dest: Dest.People, actions: Actions, onBack: () -> Unit) {
    var items by remember(dest) { mutableStateOf(dest.seed) }
    var loading by remember(dest) { mutableStateOf(dest.seed.isEmpty()) }
    var error by remember(dest) { mutableStateOf("") }
    val scope = rememberCoroutineScope()

    fun load() {
        if (items.isEmpty()) loading = true
        error = ""
        scope.launch {
            runCatching {
                if (dest.handle == null) {
                    val me = Api.socialMe()
                    if (dest.kind == "followers") me.followersItems else me.followingItems
                } else {
                    val o = Api.get("social/users/" + Uri.encode(dest.handle))
                    SocialPerson.list(o.optJSONArray(dest.kind + "_items"))
                }
            }.onSuccess { items = it }
                .onFailure {
                    if (items.isEmpty())
                        error = (it as? ApiException)?.message
                            ?: "Could not load ${dest.title.lowercase()}."
                }
            loading = false
        }
    }
    LaunchedEffect(dest) { load() }

    LazyColumn(Modifier.fillMaxSize().testTag("people_list")) {
        item { ScreenTitle(dest.title, onBack = onBack) }
        item { LoadingOrError(loading, error) { load() } }
        if (!loading && error.isBlank() && items.isEmpty()) {
            item {
                Text(
                    if (dest.kind == "followers") "No followers yet."
                    else "Not following anyone yet \u2014 artists you follow show up here too.",
                    color = Dim, fontSize = 14.sp,
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 16.dp),
                )
            }
        }
        items(items, key = { it.type + ":" + it.handle }) { person ->
            Row(
                Modifier.fillMaxWidth().clickable {
                    if (person.isArtist) actions.openArtist(person.name)
                    else actions.openDest(Dest.UserProfile(person.handle))
                }.padding(horizontal = 20.dp, vertical = 8.dp)
                    .testTag("person_${person.type}_${person.handle}"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                AsyncImage(person.picture, person.name,
                    Modifier.size(54.dp).clip(CircleShape).background(Card),
                    contentScale = ContentScale.Crop)
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(person.name, color = Color.White,
                        fontWeight = FontWeight.SemiBold, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Text(if (person.isArtist) "Artist" else "@${person.handle}",
                        color = Dim, fontSize = 13.sp, maxLines = 1)
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

/** Another user's profile (GET /social/users/{handle}): avatar, name,
 *  handle and the same tappable followers/following counts, whose
 *  lists open on top of this screen. */
@Composable
fun UserProfileScreen(handle: String, actions: Actions, onBack: () -> Unit) {
    var profile by remember(handle) { mutableStateOf<JSONObject?>(null) }
    var loading by remember(handle) { mutableStateOf(true) }
    var error by remember(handle) { mutableStateOf("") }
    val scope = rememberCoroutineScope()

    fun load() {
        loading = true; error = ""
        scope.launch {
            runCatching { Api.get("social/users/" + Uri.encode(handle)) }
                .onSuccess { profile = it }
                .onFailure {
                    error = (it as? ApiException)?.message ?: "Could not load this profile."
                }
            loading = false
        }
    }
    LaunchedEffect(handle) { load() }

    LazyColumn(Modifier.fillMaxSize().testTag("user_profile")) {
        item { ScreenTitle("Profile", onBack = onBack) }
        item { LoadingOrError(loading, error) { load() } }
        profile?.let { o ->
            val name = o.optString("display_name").ifBlank { o.optString("name") }
                .ifBlank { o.optString("handle").ifBlank { handle } }
            val pic = Api.mediaUrl(
                o.optString("picture").ifBlank { o.optString("image") }.ifBlank { null })
            item {
                Column(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    AsyncImage(pic, name,
                        Modifier.size(96.dp).clip(CircleShape).background(Card),
                        contentScale = ContentScale.Crop)
                    Spacer(Modifier.height(12.dp))
                    Text(name, color = Color.White, fontSize = 22.sp,
                        fontWeight = FontWeight.Bold, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.height(4.dp))
                    SocialCounts(
                        displayHandle = o.optString("handle").ifBlank { handle },
                        followers = o.optInt("followers_count"),
                        following = o.optInt("following_count"),
                        onFollowers = {
                            actions.openDest(Dest.People("Followers", handle, "followers",
                                SocialPerson.list(o.optJSONArray("followers_items"))))
                        },
                        onFollowing = {
                            actions.openDest(Dest.People("Following", handle, "following",
                                SocialPerson.list(o.optJSONArray("following_items"))))
                        },
                    )
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

// ---------------------------------------------------------------- recap

@Composable
fun RecapScreen(actions: Actions, onBack: () -> Unit) {
    var data by remember { mutableStateOf<JSONObject?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    var days by remember { mutableIntStateOf(30) }
    var page by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()

    fun load(d: Int) {
        loading = true; error = ""; page = 0
        scope.launch {
            runCatching { Api.get("wrapped", mapOf("days" to d.toString())) }
                .onSuccess { data = it }
                .onFailure { error = (it as? ApiException)?.message ?: "Could not load your Recap." }
            loading = false
        }
    }
    LaunchedEffect(days) { load(days) }

    val topArtists = remember(data) {
        val arr = data?.optJSONArray("top_artists")
        val out = mutableListOf<Triple<String, Int, String?>>()
        if (arr != null) for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            out += Triple(o.optString("name"), o.optInt("plays"),
                Api.mediaUrl(o.optString("thumbnail").ifBlank { null }))
        }
        out
    }
    val topTracks = remember(data) { data?.optJSONArray("top_tracks").tracks() }
    val topGenres = remember(data) {
        val arr = data?.optJSONArray("top_genres")
        val out = mutableListOf<Pair<String, Int>>()
        if (arr != null) for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            out += o.optString("label").ifBlank { o.optString("family") } to o.optInt("plays")
        }
        out
    }
    val pages = 4
    LaunchedEffect(page, data) {
        if (data != null) { delay(4500); if (page < pages - 1) page++ }
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle("Your Recap", "Last $days days", onBack) }
        item {
            Row(Modifier.padding(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                for (d in listOf(30, 90, 365)) {
                    FilterChip(selected = days == d, onClick = { days = d },
                        label = { Text(if (d == 365) "Year" else "${d}d") })
                }
            }
            Spacer(Modifier.height(16.dp))
        }
        item { LoadingOrError(loading, error) { load(days) } }
        data?.let { o ->
            item {
                // Slideshow card: auto-advances, tap to move on.
                Box(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp).aspectRatio(0.85f)
                        .clip(RoundedCornerShape(8.dp)).background(Card)
                        .clickable { page = (page + 1) % pages }
                        .padding(24.dp),
                ) {
                    Column(Modifier.fillMaxSize()) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            for (i in 0 until pages) {
                                Box(
                                    Modifier.weight(1f).height(3.dp).clip(RoundedCornerShape(2.dp))
                                        .background(if (i <= page) Color.White else Dim.copy(alpha = 0.4f))
                                )
                            }
                        }
                        Spacer(Modifier.height(28.dp))
                        when (page) {
                            0 -> {
                                Text("You listened for", color = Dim, fontSize = 16.sp)
                                Text("${o.optInt("minutes")} minutes", color = Color.White,
                                    fontSize = 42.sp, fontWeight = FontWeight.Black)
                                Spacer(Modifier.height(12.dp))
                                Text(
                                    "${o.optInt("plays")} plays · ${o.optInt("unique_tracks")} songs · " +
                                        "${o.optInt("unique_artists")} artists",
                                    color = Dim,
                                )
                            }
                            1 -> {
                                Text("Top artist", color = Dim, fontSize = 16.sp)
                                topArtists.firstOrNull()?.let { (name, plays, img) ->
                                    Spacer(Modifier.height(16.dp))
                                    AsyncImage(img, name,
                                        Modifier.size(140.dp).clip(CircleShape).background(Bg),
                                        contentScale = ContentScale.Crop)
                                    Spacer(Modifier.height(16.dp))
                                    Text(name, color = Color.White, fontSize = 34.sp,
                                        fontWeight = FontWeight.Black)
                                    Text("$plays plays", color = Dim)
                                } ?: Text("No plays yet", color = Color.White, fontSize = 28.sp)
                            }
                            2 -> {
                                Text("Top song", color = Dim, fontSize = 16.sp)
                                topTracks.firstOrNull()?.let { t ->
                                    Spacer(Modifier.height(16.dp))
                                    AsyncImage(t.art(720), t.title,
                                        Modifier.size(160.dp).clip(RoundedCornerShape(8.dp)).background(Bg),
                                        contentScale = ContentScale.Crop)
                                    Spacer(Modifier.height(16.dp))
                                    Text(t.title, color = Color.White, fontSize = 30.sp,
                                        fontWeight = FontWeight.Black, maxLines = 2)
                                    Text(t.artist, color = Dim, fontSize = 16.sp)
                                } ?: Text("No plays yet", color = Color.White, fontSize = 28.sp)
                            }
                            else -> {
                                Text("Your sound", color = Dim, fontSize = 16.sp)
                                Spacer(Modifier.height(16.dp))
                                for ((label, plays) in topGenres.take(5)) {
                                    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                                        Text(label, color = Color.White, fontSize = 22.sp,
                                            fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                                        Text("$plays", color = Dim, fontSize = 18.sp)
                                    }
                                }
                                if (topGenres.isEmpty()) Text("Still forming…", color = Color.White, fontSize = 24.sp)
                            }
                        }
                    }
                }
                Spacer(Modifier.height(20.dp))
            }
            if (topArtists.isNotEmpty()) {
                item { SectionHeader("Top artists") }
                items(topArtists) { (name, plays, img) ->
                    Row(
                        Modifier.fillMaxWidth().clickable { actions.openArtist(name) }
                            .padding(horizontal = 20.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        AsyncImage(img, name, Modifier.size(54.dp).clip(CircleShape).background(Card),
                            contentScale = ContentScale.Crop)
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(name, color = Color.White, fontWeight = FontWeight.SemiBold)
                            Text("$plays plays", color = Dim, fontSize = 13.sp)
                        }
                    }
                }
            }
            if (topTracks.isNotEmpty()) {
                item { SectionHeader("Top songs") }
                itemsIndexed(topTracks) { i, t ->
                    TrackRow(t, actions, onClick = { actions.playQueue(topTracks, i) })
                }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

// ---------------------------------------------------------------- import

@Composable
fun ImportScreen(actions: Actions, onBack: () -> Unit) {
    var link by remember { mutableStateOf("") }
    var status by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var deezerQuery by remember { mutableStateOf("") }
    var deezerResults by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    val scope = rememberCoroutineScope()

    fun pollJob(jobId: String?) {
        if (jobId.isNullOrBlank()) { status = "Import started."; busy = false; return }
        scope.launch {
            repeat(60) {
                delay(3000)
                val o = runCatching { Api.get("import/link/$jobId") }.getOrNull()
                if (o != null) {
                    val state = o.optString("state")
                    status = "Importing ${o.optString("title")}: " +
                        "${o.optInt("done")}/${o.optInt("total")} " +
                        "(${o.optInt("imported")} matched)"
                    if (state != "running") {
                        status = "Done: ${o.optInt("imported")} songs imported into " +
                            o.optString("title").ifBlank { "your library" } + "."
                        busy = false
                        return@launch
                    }
                }
            }
            busy = false
            status = "Import is still running on the server — check your library soon."
        }
    }

    LazyColumn(Modifier.fillMaxSize()) {
        item { ScreenTitle("Import music", "Spotify, Apple Music, Deezer, YouTube Music links", onBack) }
        item {
            Column(Modifier.padding(horizontal = 20.dp)) {
                OutlinedTextField(
                    link, { link = it }, label = { Text("Paste a playlist link") },
                    modifier = Modifier.fillMaxWidth(), singleLine = true,
                )
                Spacer(Modifier.height(12.dp))
                Button(
                    onClick = {
                        if (busy || link.isBlank()) return@Button
                        busy = true; status = "Starting import…"
                        scope.launch {
                            runCatching { Api.post("import/link", JSONObject().put("url", link.trim())) }
                                .onSuccess { pollJob(it.optString("job_id").ifBlank { null }) }
                                .onFailure {
                                    busy = false
                                    status = (it as? ApiException)?.message ?: "Import failed."
                                }
                        }
                    },
                    modifier = Modifier.fillMaxWidth().height(52.dp),
                ) { Text("Import from link") }
                if (status.isNotBlank()) {
                    Spacer(Modifier.height(14.dp))
                    Text(status, color = Dim)
                }
                if (busy) {
                    Spacer(Modifier.height(12.dp))
                    WavyLoader()
                }
            }
        }
        item { SectionHeader("Find on Deezer") }
        item {
            Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(
                    deezerQuery, { deezerQuery = it }, label = { Text("Playlist or album name") },
                    modifier = Modifier.weight(1f), singleLine = true,
                )
                Spacer(Modifier.width(10.dp))
                Button(onClick = {
                    scope.launch {
                        runCatching {
                            val arr = Api.get("import/deezer/search",
                                mapOf("q" to deezerQuery.trim(), "kind" to "playlist"))
                                .optJSONArray("results")
                            val out = mutableListOf<JSONObject>()
                            if (arr != null) for (i in 0 until arr.length()) {
                                arr.optJSONObject(i)?.let { out += it }
                            }
                            deezerResults = out
                            if (out.isEmpty()) status = "No Deezer playlists found for that."
                        }.onFailure { status = "Deezer search failed." }
                    }
                }) { Text("Search") }
            }
            Spacer(Modifier.height(8.dp))
        }
        items(deezerResults) { o ->
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                AsyncImage(Api.mediaUrl(o.optString("art").ifBlank { null }), null,
                    Modifier.size(54.dp).clip(RoundedCornerShape(10.dp)).background(Card),
                    contentScale = ContentScale.Crop)
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(o.optString("title"), color = Color.White, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(o.optString("subtitle"), color = Dim, fontSize = 13.sp, maxLines = 1)
                }
                TextButton(onClick = {
                    if (busy) return@TextButton
                    busy = true; status = "Starting import…"
                    scope.launch {
                        runCatching {
                            Api.post("import/deezer", JSONObject()
                                .put("kind", o.optString("kind").ifBlank { "playlist" })
                                .put("id", o.optString("id"))
                                .put("name", o.optString("title")))
                        }.onSuccess { pollJob(it.optString("job_id").ifBlank { null }) }
                            .onFailure { busy = false; status = "Import failed." }
                    }
                }) { Text("Import") }
            }
        }
        item { Spacer(Modifier.height(24.dp)) }
    }
}

// ---------------------------------------------------------------- now playing

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NowPlayingScreen(player: PlayerUi, actions: Actions, onClose: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val track = player.current
    var panel by remember { mutableStateOf("none") } // none | queue | lyrics
    var scrubbing by remember { mutableStateOf<Float?>(null) }
    var motionFailed by remember(track?.videoId) { mutableStateOf(false) }

    Surface(Modifier.fillMaxSize().testTag("now_playing"), color = Bg) {
        if (track == null) {
            Box(Modifier.fillMaxSize(), Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("Nothing playing", color = Dim)
                    TextButton(onClick = onClose) { Text("Close") }
                }
            }
            return@Surface
        }
        LazyColumn(Modifier.fillMaxSize()) {
            item {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = onClose) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, "Close", tint = Color.White)
                    }
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("NOW PLAYING", color = Dim, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        track.album?.let {
                            Text(it, color = Color.White, fontSize = 13.sp, maxLines = 1,
                                overflow = TextOverflow.Ellipsis)
                        }
                    }
                    IconButton(onClick = {
                        shareText(ctx, "${track.title} — ${track.artist}\n$BASE")
                    }) { Icon(Icons.Filled.Share, "Share", tint = Color.White) }
                }
            }
            item {
                Box(
                    Modifier.fillMaxWidth().padding(horizontal = 24.dp).aspectRatio(3f / 4f)
                        .clip(RoundedCornerShape(8.dp)).background(Card),
                ) {
                    AsyncImage(track.art(720), track.title, Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop)
                    if (Api.animatedArt && !motionFailed) {
                        // Animated (Apple motion) cover, muted loop over the still.
                        AndroidView(
                            factory = { c ->
                                VideoView(c).apply {
                                    setVideoURI(Uri.parse(Api.motionArtUrl(track)))
                                    setOnPreparedListener { mp ->
                                        mp.setVolume(0f, 0f)
                                        mp.isLooping = true
                                        start()
                                    }
                                    setOnErrorListener { _, _, _ -> motionFailed = true; true }
                                }
                            },
                            update = { view ->
                                val uri = Uri.parse(Api.motionArtUrl(track))
                                if (view.tag != uri.toString()) {
                                    view.tag = uri.toString()
                                    view.setVideoURI(uri)
                                    view.setOnPreparedListener { mp ->
                                        mp.setVolume(0f, 0f); mp.isLooping = true; view.start()
                                    }
                                    view.setOnErrorListener { _, _, _ -> motionFailed = true; true }
                                }
                            },
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
                Spacer(Modifier.height(22.dp))
            }
            item {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 24.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(track.title, color = Color.White, fontSize = 24.sp,
                            fontWeight = FontWeight.Bold, maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.testTag("np_title"))
                        Text(track.artist, color = Dim, fontSize = 16.sp, maxLines = 1,
                            modifier = Modifier.clickable {
                                onClose(); actions.openArtist(track.artist)
                            })
                    }
                    IconButton(onClick = { actions.toggleLike(track) },
                        Modifier.testTag("np_like")) {
                        Icon(
                            if (track.videoId in actions.likedIds) Icons.Filled.Favorite
                            else Icons.Filled.FavoriteBorder,
                            "Like", tint = Color.White,
                        )
                    }
                }
                Spacer(Modifier.height(10.dp))
            }
            item {
                val dur = player.duration.takeIf { it > 0 } ?: (track.durationMs ?: 0L)
                val pos = scrubbing?.let { (it * dur).toLong() } ?: player.position
                Column(Modifier.padding(horizontal = 24.dp)) {
                    Slider(
                        value = if (dur > 0) (pos.toFloat() / dur).coerceIn(0f, 1f) else 0f,
                        onValueChange = { scrubbing = it },
                        onValueChangeFinished = {
                            val target = ((scrubbing ?: 0f) * dur).toLong()
                            player.controller?.seekTo(target)
                            Api.logProof("seek to=$target dur=$dur")
                            scrubbing = null
                        },
                        modifier = Modifier.fillMaxWidth().testTag("np_seek"),
                    )
                    Row(Modifier.fillMaxWidth()) {
                        Text(fmtTime(pos), color = Dim, fontSize = 13.sp,
                            modifier = Modifier.testTag("np_position"))
                        Spacer(Modifier.weight(1f))
                        Text("-" + fmtTime((dur - pos).coerceAtLeast(0)), color = Dim, fontSize = 13.sp)
                    }
                }
                Spacer(Modifier.height(6.dp))
            }
            item {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 24.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    IconButton(onClick = {
                        val c = player.controller ?: return@IconButton
                        c.shuffleModeEnabled = !c.shuffleModeEnabled
                    }) {
                        Icon(Icons.Filled.Shuffle, "Shuffle",
                            tint = if (player.shuffle) Color.White else Dim)
                    }
                    IconButton(onClick = {
                        val c = player.controller ?: return@IconButton
                        if (c.currentPosition > 3000) c.seekTo(0) else c.seekToPreviousMediaItem()
                    }, Modifier.size(56.dp).testTag("np_prev")) {
                        Icon(Icons.Filled.SkipPrevious, "Previous", tint = Color.White,
                            modifier = Modifier.size(36.dp))
                    }
                    Button(
                        onClick = {
                            if (player.playing) player.controller?.pause()
                            else player.controller?.play()
                        },
                        modifier = Modifier.size(72.dp).testTag("np_play"),
                        shape = CircleShape,
                        contentPadding = PaddingValues(0.dp),
                    ) {
                        Icon(
                            if (player.playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                            "Play/Pause", modifier = Modifier.size(36.dp),
                        )
                    }
                    IconButton(onClick = { player.controller?.seekToNextMediaItem() },
                        Modifier.size(56.dp).testTag("np_next")) {
                        Icon(Icons.Filled.SkipNext, "Next", tint = Color.White,
                            modifier = Modifier.size(36.dp))
                    }
                    IconButton(onClick = {
                        val c = player.controller ?: return@IconButton
                        c.repeatMode = when (c.repeatMode) {
                            Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
                            Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
                            else -> Player.REPEAT_MODE_OFF
                        }
                    }) {
                        Icon(
                            if (player.repeat == Player.REPEAT_MODE_ONE) Icons.Filled.RepeatOne
                            else Icons.Filled.Repeat,
                            "Repeat",
                            tint = if (player.repeat == Player.REPEAT_MODE_OFF) Dim else Color.White,
                        )
                    }
                }
                Spacer(Modifier.height(14.dp))
            }
            item {
                val next = player.queue.getOrNull(player.index + 1)
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    FilterChip(
                        selected = panel == "queue",
                        onClick = { panel = if (panel == "queue") "none" else "queue" },
                        label = { Text("Queue") },
                        leadingIcon = {
                            Icon(Icons.AutoMirrored.Filled.QueueMusic, null, Modifier.size(16.dp))
                        },
                        modifier = Modifier.testTag("np_queue_btn"),
                    )
                    FilterChip(
                        selected = panel == "lyrics",
                        onClick = { panel = if (panel == "lyrics") "none" else "lyrics" },
                        label = { Text("Lyrics") },
                        modifier = Modifier.testTag("np_lyrics_btn"),
                    )
                }
                if (next != null && panel == "none") {
                    Spacer(Modifier.height(14.dp))
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 24.dp)
                            .clip(RoundedCornerShape(14.dp)).background(Card)
                            .clickable { player.controller?.seekToNextMediaItem() }
                            .padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        AsyncImage(next.art(240), null,
                            Modifier.size(44.dp).clip(RoundedCornerShape(8.dp)).background(Bg),
                            contentScale = ContentScale.Crop)
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text("Next up", color = Dim, fontSize = 12.sp)
                            Text("${next.title} — ${next.artist}", color = Color.White,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Icon(Icons.Filled.SkipNext, null, tint = Color.White)
                    }
                }
                Spacer(Modifier.height(18.dp))
            }
            when (panel) {
                "queue" -> {
                    item { SectionHeader("Queue") }
                    itemsIndexed(player.queue) { i, t ->
                        Row(
                            Modifier.fillMaxWidth()
                                .clickable { player.controller?.seekTo(i, 0L); player.controller?.play() }
                                .padding(horizontal = 20.dp, vertical = 8.dp)
                                .testTag("queue_$i"),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            AsyncImage(t.art(240), null,
                                Modifier.size(48.dp).clip(RoundedCornerShape(8.dp)).background(Card),
                                contentScale = ContentScale.Crop)
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(t.title,
                                    color = if (i == player.index) Color(0xFF7EE2A0) else Color.White,
                                    maxLines = 1, fontWeight = FontWeight.SemiBold,
                                    overflow = TextOverflow.Ellipsis)
                                Text(
                                    (if (i == player.index) "Now playing · " else "") + t.artist,
                                    color = Dim, fontSize = 13.sp, maxLines = 1,
                                )
                            }
                            if (i != player.index) {
                                IconButton(onClick = {
                                    player.queue = player.queue.toMutableList()
                                        .apply { removeAt(i) }
                                    player.controller?.removeMediaItem(i)
                                }) {
                                    Icon(Icons.Filled.Close, "Remove", tint = Dim,
                                        modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                    }
                }
                "lyrics" -> {
                    item { LyricsPanel(track, player.position) }
                }
            }
            item { Spacer(Modifier.height(32.dp)) }
        }
    }
}

@Composable
fun LyricsPanel(track: Track, positionMs: Long) {
    var lines by remember(track.videoId) { mutableStateOf<List<Pair<Long, String>>>(emptyList()) }
    var plain by remember(track.videoId) { mutableStateOf<String?>(null) }
    var status by remember(track.videoId) { mutableStateOf("Loading lyrics…") }
    val listState = rememberLazyListState()

    LaunchedEffect(track.videoId) {
        val vid = track.videoId ?: return@LaunchedEffect
        runCatching {
            Api.get("lyrics", mapOf(
                "video_id" to vid,
                "title" to track.title,
                "artist" to track.artist,
                "duration_ms" to (track.durationMs ?: 0L).toString(),
            ))
        }.onSuccess { o ->
            val arr = o.optJSONArray("lines")
            val out = mutableListOf<Pair<Long, String>>()
            if (arr != null) for (i in 0 until arr.length()) {
                val l = arr.optJSONObject(i) ?: continue
                val text = l.optString("text")
                if (text.isNotBlank()) out += l.optDouble("startMs", l.optDouble("start_ms", 0.0)).toLong() to text
            }
            lines = out
            plain = o.optString("plain").ifBlank { null }
            status = when {
                out.isNotEmpty() -> ""
                plain != null -> ""
                else -> "No lyrics for this one."
            }
        }.onFailure { status = "Lyrics could not load." }
    }

    val active = lines.indexOfLast { it.first <= positionMs }
    LaunchedEffect(active) {
        if (active > 2) runCatching { listState.animateScrollToItem(active - 2) }
    }

    Column(Modifier.padding(horizontal = 24.dp)) {
        SectionHeader("Lyrics")
        if (status.isNotBlank()) Text(status, color = Dim)
        if (lines.isNotEmpty()) {
            LazyColumn(state = listState, modifier = Modifier.height(420.dp)) {
                itemsIndexed(lines) { i, (_, text) ->
                    Text(
                        text,
                        color = if (i == active) Color.White else Dim.copy(alpha = 0.55f),
                        fontSize = if (i == active) 22.sp else 19.sp,
                        fontWeight = if (i == active) FontWeight.Bold else FontWeight.Normal,
                        modifier = Modifier.fillMaxWidth().padding(vertical = 7.dp),
                    )
                }
            }
        } else if (plain != null) {
            Text(plain!!, color = Color.White.copy(alpha = 0.85f), fontSize = 17.sp,
                lineHeight = 26.sp)
        }
    }
}
